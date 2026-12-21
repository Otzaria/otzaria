import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:path/path.dart' as p;

import 'package:otzaria/utils/file/cfb_reader.dart';
import 'package:otzaria/utils/file/docx_cache.dart';
import 'package:otzaria/utils/file/docx_to_otzaria.dart';
import 'package:otzaria/utils/file/document_conversion_exceptions.dart';
import 'package:otzaria/utils/file/document_format.dart';
import 'package:otzaria/utils/file/epub_to_otzaria.dart';
import 'package:otzaria/utils/file/html_to_otzaria.dart';
import 'package:otzaria/utils/file/legacy_word_to_otzaria.dart';
import 'package:otzaria/utils/file/markdown_to_otzaria.dart';
import 'package:otzaria/utils/file/odt_to_otzaria.dart';
import 'package:otzaria/utils/file/rtf_to_otzaria.dart';
import 'package:otzaria/utils/file/text_encoding.dart';
import 'package:otzaria/utils/file/word_xml_to_otzaria.dart';

/// נקודת ה-dispatch **היחידה** בין פורמט מסמך למנוע ההמרה שלו.
///
/// כל שכבה אחרת (סורק, generator, provider, אינדוקס, UI) שואלת את
/// [DocumentFormat] על תכונות סמנטיות ומגיעה לכאן — אין שרשראות
/// `if (ext == 'docx')` מחוץ לקובץ הזה.

/// ממיר בייטים של מסמך לטקסט אוצריא (HTML קל).
///
/// סינכרוני בכוונה — מיועד לריצה בתוך `Isolate.run`. זורק
/// [UnsupportedDocumentFormatException] לפורמט שאין לו מנוע, ולעולם אינו
/// נופל לקריאה כטקסט: פירוש ZIP/OLE כטקסט מייצר ג'יבריש שנראה כספר תקין.
String convertDocumentBytesSync(
  Uint8List bytes,
  String title, {
  required DocumentFormat format,
  bool embedImages = true,
  String? path,
}) {
  // WBK הוא גיבוי של Word ויכול להיות OOXML או בינארי ישן. היישוב נעשה כאן
  // ולא מוטל על הקורא: הבייטים כבר בידינו, וקורא שישכח ליישב יקבל כשל על
  // כל קובץ .wbk תקין.
  final resolved = format.needsContentSniffing
      ? (resolveDocumentFormat(format, bytes) ?? format)
      : format;

  if (resolved.isOoxmlWord) {
    return ooxmlWordToText(
      bytes,
      title,
      format: resolved,
      embedImages: embedImages,
    );
  }
  if (resolved.isLegacyWord) {
    return legacyWordToText(
      bytes,
      title,
      format: resolved,
      path: path,
      embedImages: embedImages,
    );
  }
  if (resolved.isHtmlDocument) {
    return htmlToText(
      bytes,
      title,
      format: resolved,
      embedImages: embedImages,
      baseDirectory: path == null ? null : p.dirname(path),
    );
  }
  return switch (resolved) {
    DocumentFormat.txt || DocumentFormat.text => _decodeTextBytes(bytes, path),
    DocumentFormat.epub => epubToText(bytes, title, embedImages: embedImages),
    DocumentFormat.md ||
    DocumentFormat.markdown => markdownBytesToHtml(bytes, title),
    DocumentFormat.odt => odtToText(bytes, title, embedImages: embedImages),
    DocumentFormat.rtf => rtfToText(bytes, title, embedImages: embedImages),
    DocumentFormat.xml => wordXmlToText(bytes, title, embedImages: embedImages),
    // PDF, ו-WBK שתוכנו אינו Word: אין להם מנוע ואין לנחש.
    _ => throw UnsupportedDocumentFormatException(path: path, format: resolved),
  };
}

/// ממיר קובץ מסמך מנתיב. קורא את הבייטים בעצמו כדי שאפשר יהיה להריץ את
/// כולה בתוך `Isolate.run` בלי להעביר buffer של עשרות MB בין isolates.
///
/// [format] ריק — נגזר מהסיומת. פורמט שדורש זיהוי-תוכן ([DocumentFormat
/// .needsContentSniffing]) מיושב מול הבייטים בפועל.
Future<String> convertDocumentFile(
  String filePath, {
  DocumentFormat? format,
  bool embedImages = true,
}) async {
  // קריאה סינכרונית מחזיקה את ה-buffer לכל אורך הגישה לדיסק ומעכבת את ה-GC
  // של כל ה-isolates, כולל ה-UI (#4532).
  final bytes = await File(filePath).readAsBytes();
  final declared = format ?? documentFormatFromExtension(filePath);
  final resolved = declared != null && declared.needsContentSniffing
      ? resolveDocumentFormat(declared, bytes)
      : declared;
  if (resolved == null) {
    throw UnsupportedDocumentFormatException(path: filePath, format: declared);
  }
  final title = _titleFromPath(filePath);
  return convertDocumentBytesSync(
    bytes,
    title,
    format: resolved,
    embedImages: embedImages,
    path: filePath,
  );
}

/// ממיר קובץ מסמך דרך מטמון ההמרות המתמשך.
///
/// זהו הנתיב שכל קריאה ב-runtime עוברת בו (פתיחת ספר, TOC, אינדוקס), ולכן
/// כאן מרוכזת גם ההחלטה איזה וריאנט מטמון משמש כל פורמט.
Future<String> convertDocumentWithCache(
  File file,
  String title,
  DocumentFormat format, {
  bool embedImages = true,
  bool background = false,
}) async {
  // WBK הוא גיבוי של Word ויכול להיות OOXML או בינארי ישן — רק התוכן מכריע.
  // אותו יישוב בדיוק כמו ב-[convertDocumentFile]: בלעדיו שני מסלולי
  // הכניסה מתנהגים הפוך זה מזה על אותו קובץ.
  final resolved = format.needsContentSniffing
      ? resolveDocumentFormat(format, await _readSniffWindow(file))
      : format;
  if (resolved == null) {
    throw UnsupportedDocumentFormatException(path: file.path, format: format);
  }

  if (resolved.isOoxmlWord) {
    return convertOoxmlWordWithCache(
      file,
      title,
      resolved,
      embedImages: embedImages,
    );
  }
  if (resolved.isLegacyWord) {
    return convertLegacyWordWithCache(
      file,
      title,
      resolved,
      embedImages: embedImages,
    );
  }
  if (resolved.isHtmlDocument) {
    return convertHtmlWithCache(
      file,
      title,
      resolved,
      embedImages: embedImages,
    );
  }
  return switch (resolved) {
    DocumentFormat.txt || DocumentFormat.text => _readPlainTextFile(
      file,
      background: background,
    ),
    DocumentFormat.epub =>
      embedImages
          ? convertEpubWithCache(file, title)
          : convertEpubWithoutEmbeddedImages(file, title),
    DocumentFormat.md ||
    DocumentFormat.markdown => convertMarkdownWithCache(file, title),
    DocumentFormat.odt => convertOdtWithCache(
      file,
      title,
      embedImages: embedImages,
    ),
    DocumentFormat.rtf => convertRtfWithCache(
      file,
      title,
      embedImages: embedImages,
    ),
    DocumentFormat.xml => convertWordXmlWithCache(
      file,
      title,
      embedImages: embedImages,
    ),
    _ => throw UnsupportedDocumentFormatException(
      path: file.path,
      format: format,
    ),
  };
}

/// גודל חלון זיהוי-התוכן. נקראים ראש הקובץ *וזנבו*: החתימות יושבות בראש,
/// אבל שמות הרשומות של חבילת ZIP מרוכזים ב-central directory שבסוף.
const int _sniffWindowBytes = 256 * 1024;

/// האם הקובץ נאסף כספר בסריקת תיקייה.
///
/// מרחיב את [isSupportedBookFile] בשער תוכן לפורמטים שסיומתם אינה מספיקה
/// (.xml, .wbk): .xml היא סיומת גנרית, ובלי השער כל קובץ הגדרות בתיקייה
/// שנסרקת היה נאסף כ"ספר" ונכשל בפתיחה.
///
/// שגיאת קריאה מחזירה `false` — קובץ שאי אפשר לקרוא אינו ספר, וסריקה אינה
/// נופלת בגללו (§76).
Future<bool> isSupportedBookFileByContent(String filePath) async {
  final format = documentFormatFromExtension(filePath);
  if (format == null || !format.isProductionSupported) return false;
  if (!format.needsContentSniffing) return true;
  try {
    final file = File(filePath);
    final window = await _readSniffWindow(file);
    final resolved = resolveDocumentFormat(format, window);
    if (resolved == null) return false;
    if (format != DocumentFormat.wbk || !resolved.isLegacyWord) return true;

    // חתימת OLE משותפת גם ל-Excel ול-Outlook; רק זרם WordDocument מאשר WBK.
    return isLegacyWordContainer(await file.readAsBytes(), path: filePath);
  } catch (_) {
    return false;
  }
}

/// קורא את הטקסט של ספר שתוכנו יושב בקובץ חיצוני.
///
/// מחזיר `null` עבור PDF — הוא file-backed אך אינו טקסט, והקוראים שלו
/// עוברים בצנרת נפרדת.
///
/// כששם הקובץ אינו מזהה פורמט, ההכרעה נעשית לפי תוכנו ולא בקריאה עיוורת
/// כטקסט: מכולה בינארית (ZIP/OLE) שנקראת כטקסט מייצרת ג'יבריש שנראה
/// כספר תקין.
///
/// [background] מציב את פענוח ה-txt אחרי קריאות של ספרים שהמשתמש פותח.
Future<String?> readFileBackedBookText(
  File file,
  String? fileType,
  String title, {
  bool embedImages = true,
  bool background = false,
}) async {
  final format =
      documentFormatOf(fileType: fileType, path: file.path) ??
      await _sniffFormat(file);
  if (format == null) {
    throw UnsupportedDocumentFormatException(path: file.path);
  }
  if (!format.isTextual) return null;
  return convertDocumentWithCache(
    file,
    title,
    format,
    embedImages: embedImages,
    background: background,
  );
}

/// מזהה פורמט לפי תוכן הקובץ.
///
/// קובץ שאינו מכולה בינארית מוכרת נחשב לטקסט רגיל — כך קובץ ללא סיומת ממשיך
/// להיקרא כמקודם. מכולה בינארית שלא זוהתה מחזירה `null` ולא `txt`: פירושה
/// כטקסט מייצר ג'יבריש שנראה כספר תקין.
Future<DocumentFormat?> _sniffFormat(File file) async {
  final window = await _readSniffWindow(file);
  return detectDocumentFormatFromContentSync(window) ??
      (isBinaryContainerHeader(window) ? null : DocumentFormat.txt);
}

/// קריאות txt פעילות לפי נתיב וחותמת הקובץ: כל קישור קורא את הקובץ כולו,
/// ולכן קישורים לאותה גרסה חולקים קריאה ופענוח.
final Map<(String, int, DateTime, DateTime), (Future<String>, _DecodeTicket)>
_plainTextReadsInFlight = {};

Future<String> _readPlainTextFile(File file, {bool background = false}) async {
  final path = await file.resolveSymbolicLinks();
  final resolvedFile = File(path);
  final stat = await resolvedFile.stat();
  final key = (path, stat.size, stat.modified, stat.changed);
  final shared = _plainTextReadsInFlight[key];
  if (shared != null) {
    if (!background) _promotePlainTextDecode(shared.$2);
    return shared.$1;
  }
  final ticket = _DecodeTicket(background: background);
  // גוף בלוק: remove מחזיר את הרשומה, ו-whenComplete היה ממתין לה.
  final read = _readPlainTextFileOnce(resolvedFile, ticket).whenComplete(() {
    _plainTextReadsInFlight.remove(key);
  });
  _plainTextReadsInFlight[key] = (read, ticket);
  return read;
}

/// קורא קובץ טקסט, אחרי שאימת שאינו מכולה בינארית. נקראים 8 בתים בלבד,
/// כדי לא לטעון קובץ שלם רק לצורך הבדיקה.
Future<String> _readPlainTextFileOnce(File file, _DecodeTicket ticket) async {
  _assertNotBinaryContainer(await _readFileHead(file, 8), file.path);
  final path = file.path;
  // קריאה אסינכרונית ב-worker מאפשרת safepoint בלי להעתיק את הקובץ מה-UI (#6137).
  final result = await _withPlainTextDecodeSlot(
    ticket,
    () => Isolate.run(() async {
      final bytes = await File(path).readAsBytes();
      return decodeTextBytesSmartDetailed(bytes);
    }),
  );
  return _textOf(result, path);
}

/// כל פענוח מחזיק את הקובץ ואת הטקסט; מפרשים רבים בקבצים שונים פוענחו יחד,
/// ניפחו את ה-heap לעשרות GB ותקעו את כניסת ה-UI ל-isolate (#7971).
const int kMaxConcurrentPlainTextDecodes = 2;

int _plainTextDecodesRunning = 0;
final Queue<_DecodeTicket> _foregroundDecodeWaiters = Queue();
final Queue<_DecodeTicket> _backgroundDecodeWaiters = Queue();

class _DecodeTicket {
  _DecodeTicket({required this.background});

  bool background;
  final Completer<void> turn = Completer<void>();
}

/// קריאת רקע שקורא מצטרף אליה עוברת לתור הקדמי.
void _promotePlainTextDecode(_DecodeTicket ticket) {
  if (!ticket.background) return;
  ticket.background = false;
  if (_backgroundDecodeWaiters.remove(ticket)) {
    _foregroundDecodeWaiters.add(ticket);
  }
}

/// מספר הפענוחים המרבי שרצו יחד.
@visibleForTesting
int debugPlainTextDecodesPeak = 0;

@visibleForTesting
int get debugBackgroundPlainTextDecodesWaiting =>
    _backgroundDecodeWaiters.length;

Future<T> _withPlainTextDecodeSlot<T>(
  _DecodeTicket ticket,
  Future<T> Function() run,
) async {
  if (_plainTextDecodesRunning < kMaxConcurrentPlainTextDecodes) {
    _plainTextDecodesRunning++;
  } else {
    // המקום עובר ישירות מהמשחרר, בלי שהמונה יורד ביניהם.
    (ticket.background ? _backgroundDecodeWaiters : _foregroundDecodeWaiters)
        .add(ticket);
    await ticket.turn.future;
  }
  if (_plainTextDecodesRunning > debugPlainTextDecodesPeak) {
    debugPlainTextDecodesPeak = _plainTextDecodesRunning;
  }
  try {
    return await run();
  } finally {
    if (_foregroundDecodeWaiters.isNotEmpty) {
      _foregroundDecodeWaiters.removeFirst().turn.complete();
    } else if (_backgroundDecodeWaiters.isNotEmpty) {
      _backgroundDecodeWaiters.removeFirst().turn.complete();
    } else {
      _plainTextDecodesRunning--;
    }
  }
}

String _decodeTextBytes(Uint8List bytes, String? path) {
  _assertNotBinaryContainer(bytes, path);
  return _textOf(decodeTextBytesSmartDetailed(bytes), path);
}

/// זיהוי קידוד לא-ודאי נרשם ללוג: הסימפטום שלו — ספר שנראה ג'יבריש — אינו
/// מבחין את עצמו בשום שכבה אחרת, ובלי הרישום אין דרך לאבחן דיווח כזה.
String _textOf(TextDecodingResult result, String? path) {
  if (result.lowConfidence) {
    debugPrint(
      '⚠️ זיהוי קידוד בוודאות נמוכה ל-$path: ${result.encoding.label} '
      '(${result.confidence.toStringAsFixed(2)}) — ${result.detectionReason}',
    );
  }
  return result.text;
}

/// שכבת ההגנה האחרונה לפני פענוח כטקסט: הפענוח אינו זורק לעולם — כל בית
/// מתפרש כ-Windows-1255 — ולכן ZIP/OLE שהגיע לכאן בטעות היה נשמר כספר
/// ג'יבריש במטמון ובאינדקס, בלי שום סימן לתקלה.
void _assertNotBinaryContainer(Uint8List head, String? path) {
  if (!isBinaryContainerHeader(head)) return;
  throw UnsupportedDocumentFormatException(
    path: path,
    format: DocumentFormat.txt,
    cause: 'הקובץ הוא מכולה בינארית ואינו טקסט',
  );
}

Future<Uint8List> _readFileHead(File file, int length) async {
  final handle = await file.open();
  try {
    return await handle.read(length);
  } finally {
    await handle.close();
  }
}

/// קורא את ראש הקובץ ואת זנבו כבלוק אחד רצוף, לצורכי זיהוי-תוכן.
Future<Uint8List> _readSniffWindow(File file) async {
  final handle = await file.open();
  try {
    final head = await handle.read(_sniffWindowBytes);
    final length = await file.length();
    if (length <= _sniffWindowBytes) return head;

    await handle.setPosition(length - _sniffWindowBytes);
    final tail = await handle.read(_sniffWindowBytes);
    return Uint8List(head.length + tail.length)
      ..setRange(0, head.length, head)
      ..setRange(head.length, head.length + tail.length, tail);
  } finally {
    await handle.close();
  }
}

/// ממיר לצורכי אינדוקס ו-TOC — בלי להטמיע תמונות. חוסך הקצאת מחרוזות
/// base64 של עשרות MB בזיכרון עבור תוכן שאיש אינו רואה.
///
/// הווריאנט חסר-התמונות משמר את **מספר השורות** בדיוק (התג נשאר, רק ה-URI
/// מתרוקן) — בלי זה אינדקסי ה-TOC היו זזים מול התוכן שהקורא רואה.
Future<String> convertDocumentForIndex(
  File file,
  String title,
  DocumentFormat format,
) {
  // לפורמט שאין לו וריאנט חסר-תמונות אין ברירה אלא הפלט המלא; ניקוי ה-data
  // URI נעשה אז אצל הקורא (`stripDataUrisForIndex`).
  return convertDocumentWithCache(
    file,
    title,
    format,
    embedImages: !format.supportsImageFreeConversion,
  );
}

/// גרסת הממיר שמטפל בפורמט. חלק ממפתח-התוקף של המטמון, ולכן נדרשת בכל
/// דיווח כשל — בלעדיה אי אפשר לדעת איזו גרסת קוד ייצרה את הפלט.
///
/// לפורמט שמנועו נקבע לפי תוכן (.wbk) אין גרסה משל עצמו — יש להעביר את
/// הפורמט **שזוהה**, זה שנשמר בחריגה.
int? converterVersionFor(DocumentFormat? format) {
  if (format == null) return null;
  if (format.isOoxmlWord) return kOoxmlWordConverterVersion;
  if (format.isLegacyWord) return kLegacyWordConverterVersion;
  if (format.isHtmlDocument) return kHtmlConverterVersion;
  return switch (format) {
    DocumentFormat.epub => kEpubConverterVersion,
    DocumentFormat.md || DocumentFormat.markdown => kMarkdownConverterVersion,
    DocumentFormat.odt => kOdtConverterVersion,
    DocumentFormat.rtf => kRtfConverterVersion,
    DocumentFormat.xml => kWordXmlConverterVersion,
    _ => null,
  };
}

String _titleFromPath(String filePath) {
  final sep = filePath.lastIndexOf(RegExp(r'[/\\]'));
  final name = sep < 0 ? filePath : filePath.substring(sep + 1);
  final dot = name.lastIndexOf('.');
  return dot <= 0 ? name : name.substring(0, dot);
}
