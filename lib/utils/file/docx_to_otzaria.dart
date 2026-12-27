import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:otzaria/utils/file/document_conversion_exceptions.dart';
import 'package:otzaria/utils/file/document_format.dart';
import 'package:otzaria/utils/file/embedded_media.dart';
import 'package:otzaria/utils/file/word_number_format.dart';
import 'package:otzaria/utils/file/zip_limits.dart';
import 'package:otzaria/utils/text/html_escape.dart';
import 'package:otzaria/utils/text/inline_style.dart';
import 'package:otzaria/utils/text/otzaria_markup.dart';
import 'package:xml/xml.dart' as xml;

part 'docx_blocks.dart';
part 'docx_inline.dart';
part 'docx_wordml.dart';

/// גרסת מנוע ה-OOXML. **חובה להעלות ערך זה בכל שינוי שמשפיע על הפלט**
/// (עיצוב, כותרות, תמונות, טבלאות…). מטמון התוכן (`convertOoxmlWordWithCache`)
/// כולל את הגרסה במפתח-התוקף: העלאה כאן פוסלת אוטומטית את כל הרשומות שנוצרו
/// ע"י גרסה ישנה, וגורמת להמרה מחדש — כך משתמש שכבר פתח ספר יקבל את התצוגה
/// המשופרת בלי לגעת בקובץ.
/// v2: תמונות מוטמעות (data URI) וטבלאות עשירות. v3: רשימות ממוספרות
/// מקוננות (decimal/רומי/אותיות לטיניות/עבריות/multilevel) לפי numbering.xml.
/// v4: בקרות-תוכן (`w:sdt`) וטבלאות מקוננות בתאים — מניעת אובדן תוכן.
/// v5: תגיות אוצריא מילוליות בטקסט (`<b>`, `<big>`, `<h1>`–`<h6>`…) מזוהות
/// ומופעלות כעיצוב אמיתי במקום להיות מוצגות כטקסט (escape).
/// v6: תיבות-טקסט (`w:txbxContent`) — טקסט בתוך מסגרת, אולי על תמונת-רקע.
/// v7: דילוג על מסגרות-רקע דקורטיביות (`behindDoc`) שאינן ניתנות לרינדור.
/// v8: תמונות inline בתוך תיבת-טקסט אינן מזוהות בטעות כתמונת-רקע של התיבה.
/// v9: כותרות עם styleId מספרי (Word בעברית / המרה מ-HTML) לפי styles.xml
/// כולל ירושת `w:basedOn`, ו-`outlineLvl=9` ("Body Text") אינו נחשב לכותרת.
/// v10: מסמך שגופו אינו קריא זורק חריגה במקום להחזיר כותרת בלבד, ותמונות
/// SVG מוטמעות (המפה המשותפת ב-`embedded_media.dart` הכירה בהן; זו לא).
/// v11: `w:jc` לוגי (`start`/`end`) נפתר לפי `w:bidi`, תיבות-טקסט מזוהות לפי
/// שם מקומי (קידומת namespace אחרת שכפלה את תוכנן), ומילוי-תמונה של VML
/// (`v:fill type="frame"`) הוא תמונת הרקע של התיבה.
/// v12: יישור לוגי בפסקה RTL מדולג — מפיקי המסמכים חלוקים בפירושו, והכרעה
/// שגויה מיישרת קטע עברי שלם לצד ההפוך.
/// v13: ערכי צבע ויישור מהמסמך מסוננים לפני שהם נכנסים ל-`style` (מנע
/// הזרקת תגיות לגוף הספר), גוף הערת שוליים רב-פסקתית מופרד ברווח,
/// `w:customXml` שקוף, כל תיבות הטקסט בשייף מקובץ מרונדרות, `w:vMerge` בלי
/// תא פותח אינו נמחק, וכותרת עוברת trim.
/// v15: קישורי OOXML ו-WordML 2003 נשמרים כ-`<a href="…">` מאומתים,
/// וסימניות יעד הופכות לעוגנים באותה שורת פלט — גם כשאינן כותרות.
/// v16: גוף הערת שוליים שומר הדגשה, ומעבר פסקה/שורה בו הוא `<br>`.
/// v19: נרמול רווחי XML מילוליים במאפיינים, כולל יעדי קישורים.
const int kOoxmlWordConverterVersion = 19;

// Windows-1255 Hebrew range: 0xC0–0xD8 and 0xE0–0xFA map to Unicode with offset 1264.
// 0xE0 (224) + 1264 = 1488 = U+05D0 = א, ... 0xFA (250) + 1264 = 1514 = U+05EA = ת
const _cp1255Offset = 1264;

String _decodeXmlBytes(List<int> bytes) {
  try {
    return utf8.decode(bytes);
  } on FormatException {
    final buf = StringBuffer();
    for (final b in bytes) {
      if (b < 0x80) {
        buf.writeCharCode(b);
      } else if ((b >= 0xC0 && b <= 0xD8) || (b >= 0xE0 && b <= 0xFA)) {
        buf.writeCharCode(b + _cp1255Offset);
      } else {
        buf.writeCharCode(b); // latin-1 fallback for other bytes
      }
    }
    return buf.toString();
  }
}

/// מונה רץ לסימוני הערות שוליים (משותף לגוף ולתאי טבלה),
/// בפורמט שהמסמך הגדיר (issue #1239) — ספרות, אותיות עבריות, רומיות.
class _FootnoteCounter {
  _FootnoteCounter(this.numFmt);

  /// שם `w:numFmt` של המסמך (`decimal` כברירת מחדל).
  final String numFmt;

  int _value = 1;

  /// הסימון הבא. `numFmt` שמבטל מספור (`none`) חוזר לספרות:
  /// סימון ריק היה מנתק את גוף ההערה מהעוגן שלו בשכבת התצוגה.
  String next() {
    final value = _value++;
    final label = formatWordNumber(value, numFmt);
    return label.isEmpty ? '$value' : label;
  }
}

/// הגדרת רמה אחת ברשימה ממוספרת (`w:lvl` ב-numbering.xml).
class _NumLevel {
  /// `decimal` / `lowerRoman` / `upperLetter` / `hebrew1` / `bullet` …
  final String numFmt;

  /// תבנית התצוגה, למשל `%1.` או `%1.%2.` (multilevel).
  final String lvlText;

  /// ערך התחלה (`w:start`, ברירת מחדל 1).
  final int start;

  const _NumLevel(this.numFmt, this.lvlText, this.start);
}

/// משאבי המסמך המשותפים לכל פונקציות העיבוד: הערות שוליים, תמונות מוטמעות,
/// הגדרות רשימות, ומונים. מועבר במקום שורת פרמטרים ארוכה.
class _DocxContext {
  final Map<String, String> footnotes;

  /// `r:embed`/`r:id` → `data:image/...;base64,...` מוכן להטמעה (offline).
  final Map<String, String> images;

  /// `numId` → (`ilvl` → הגדרת הרמה). מקובץ numbering.xml.
  final Map<String, Map<int, _NumLevel>> numbering;

  /// `styleId` → רמת כותרת 1–6, מקובץ styles.xml.
  final Map<String, int> headingStyles;
  final _CharacterBoldStyles boldStyles;

  /// `rId` → כתובת יעד, מיחסי `hyperlink` ב-document.xml.rels.
  final Map<String, String> hyperlinkRels;

  /// שמות הסימניות שקישור פנימי במסמך מפנה אליהן. רק אלה יוצאים כעוגנים,
  /// כדי לא להוסיף markup חסר שימוש לכל שורה.
  final Set<String> referencedAnchors;

  /// עוגן מסוים נכתב פעם אחת בלבד, גם אם המסמך הפגום מכיל סימנייה כפולה.
  final Set<String> emittedAnchors = {};

  final _FootnoteCounter footnoteCounter;

  /// מונים רצים לרשימות: `numId` → (`ilvl` → הערך הנוכחי).
  final Map<String, Map<int, int>> _listCounters = {};

  _DocxContext(
    this.footnotes,
    this.images,
    this.numbering,
    this.headingStyles,
    this.boldStyles, {
    String footnoteNumFmt = 'decimal',
    this.hyperlinkRels = const {},
    this.referencedAnchors = const {},
  }) : footnoteCounter = _FootnoteCounter(footnoteNumFmt);

  /// מחזיר את תווית המספור/תבליט לפריט רשימה (למשל `1.`, `1.1.`, `א.`, `•`).
  /// מקדם את המונה המתאים ומאפס רמות עמוקות יותר (מבנה multilevel תקין).
  String listLabel(String? numId, int ilvl) {
    final levels = numId != null ? numbering[numId] : null;
    final lvl = levels?[ilvl];
    if (lvl == null) return '•'; // אין הגדרה — תבליט ברירת מחדל
    if (lvl.numFmt == 'bullet') return '•';

    final counters = _listCounters.putIfAbsent(numId!, () => {});
    counters[ilvl] = (counters[ilvl] ?? (lvl.start - 1)) + 1;
    counters.removeWhere((k, _) => k > ilvl); // איפוס רמות עמוקות יותר

    var label = lvl.lvlText;
    for (var k = 0; k <= ilvl; k++) {
      final kLvl = levels![k];
      if (kLvl == null) continue;
      final count = counters[k] ?? kLvl.start;
      label = label.replaceAll(
        '%${k + 1}',
        formatWordNumber(count, kLvl.numFmt),
      );
    }
    return label.isEmpty ? '•' : label;
  }
}

final _footnoteWhitespace = RegExp(r'\s+');

/// גוף הערה בשורת HTML אחת. עטיפת ההערה מסתיימת ב-</i> הראשון, לכן נשמרת
/// כאן רק הדגשה. מפרידים בין מקטעי טקסט לפני שמוסיפים את תגי ההדגשה.
String _footnoteHtml(xml.XmlElement footnote, _CharacterBoldStyles boldStyles) {
  final segs = <_Seg>[];
  var pendingBreaks = 0;
  var pendingSpace = false;
  for (final node in footnote.descendantElements) {
    if (node.name.qualified == 'w:p') {
      pendingBreaks++;
      continue;
    }
    if (node.name.qualified != 'w:r') continue;
    final rPr = node.getElement('w:rPr');
    final bold = boldStyles.forRun(rPr);
    for (final child in node.childElements) {
      switch (child.name.qualified) {
        case 'w:br':
          pendingBreaks++;
        case 'w:tab':
          pendingSpace = true;
        case 'w:t':
          final text = child.innerText.replaceAll(_footnoteWhitespace, ' ');
          if (text.isEmpty) continue;
          final trimmed = text.trim();
          if (trimmed.isEmpty) {
            pendingSpace = true;
            continue;
          }
          final segment = _boldSegment(escapeHtmlText(trimmed), bold);
          if (segs.isNotEmpty) {
            if (pendingBreaks > 0) {
              segs.add(_Seg.raw('<br>' * pendingBreaks));
            } else if (pendingSpace || text.startsWith(' ')) {
              segs.add(
                segs.last.open == segment.open
                    ? _Seg(segment.open, segment.close, ' ')
                    : const _Seg('', '', ' '),
              );
            }
          }
          segs.add(segment);
          pendingBreaks = 0;
          pendingSpace = text.endsWith(' ');
      }
    }
  }
  return _renderSegs(segs);
}

/// Extracts footnotes from the document
Map<String, String> _extractFootnotes(
  Archive archive,
  _CharacterBoldStyles boldStyles,
) {
  final footnotes = <String, String>{};

  for (final file in archive) {
    if (file.isFile && file.name == 'word/footnotes.xml') {
      try {
        // הערות השוליים הן תוכן הספר, ולכן הן עוברות את אימות הגודל בפועל
        // כמו גוף המסמך; styles/numbering הם מטא-דאטה ונסבלים.
        final content = _decodeXmlBytes(
          readArchiveEntry(file, format: DocumentFormat.docx),
        );
        final document = xml.XmlDocument.parse(content);

        final footnoteNodes = document.findAllElements('w:footnote');
        for (final footnote in footnoteNodes) {
          final id = footnote.getAttribute('w:id');
          if (id != null && id != '-1' && id != '0') {
            // Skip automatic footnotes
            footnotes[id] = _footnoteHtml(footnote, boldStyles);
          }
        }
      } catch (_) {
        // footnotes.xml פגום — ממשיכים בלי הערות במקום לקרוס.
      }
      break;
    }
  }

  return footnotes;
}

/// ממיר מסמך Word מבוסס OOXML (DOCX/DOCM/DOTX/DOTM) לטקסט של אוצריא.
/// מסמן כותרות, רשימות ועיצוב, ומשלב הערות שוליים inline.
///
/// כל ארבעת הפורמטים חולקים את אותו מבנה חבילה (`word/document.xml`,
/// `styles.xml`, `numbering.xml`) ולכן את אותו מנוע. [format] נשמר בחוזה כדי
/// שההבחנה תישמר בשגיאות ובמטמון — ולא כדי לגזור ממנו התנהגות המרה.
///
/// [embedImages] כבוי משמיט את ה-base64 ומשאיר את תגי התמונה — ראו
/// [_extractImages].
String ooxmlWordToText(
  Uint8List bytes,
  String title, {
  required DocumentFormat format,
  bool embedImages = true,
}) {
  assert(
    format.isOoxmlWord,
    'ooxmlWordToText נקרא עם ${format.extension} שאינו OOXML Word',
  );
  // מופע מקומי ולא מודולרי: `ZipDecoder` שומר מצב ומחזיק את חוצץ הבייטים של
  // המסמך האחרון לכל אורך חיי ה-isolate. גם התועלת אפסית — כל המרה רצה
  // ב-`Isolate.run` נפרד, וסטטיקה היא פר-isolate.
  // חבילת OOXML מוצפנת אינה ZIP אלא מכולת OLE. בלעדי הבדיקה היא נדחית
  // כ"קובץ פגום", והמשתמש מחפש שיבוש שאינו קיים.
  if (hasOleContainerSignature(bytes)) {
    throw EncryptedDocumentException(
      format: format,
      cause: 'החבילה מוצפנת (מכולת OLE במקום ZIP)',
    );
  }
  // ה-decode על ZIP פגום זורק `RangeError` — חריגה שאינה
  // [DocumentConversionException] ולכן בורחת מכל מטפל בצנרת ומפילה סריקה
  // שלמה בגלל ספר אחד.
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (e) {
    throw CorruptedDocumentException(format: format, cause: e);
  }
  // מפענח ה-ZIP סובלני ומחזיר ארכיון ריק על קלט שאינו ZIP כלל. בלי הבדיקה
  // הזו קובץ טקסט ששמו .docx היה נפתח כספר ריק במקום לדווח על שגיאה.
  if (archive.isEmpty) {
    throw CorruptedDocumentException(
      format: format,
      cause: 'החבילה אינה ארכיון ZIP תקין',
    );
  }
  assertSafeArchive(archive, format: format);
  return ooxmlWordArchiveToText(
    archive,
    title,
    format: format,
    embedImages: embedImages,
  );
}

/// ממיר חבילת OOXML **שכבר נפרסה** לטקסט של אוצריא.
///
/// נקודת הכניסה של פורמט Flat OPC (.xml), שאין לו ZIP לפרוס: הוא בונה את
/// אותה [Archive] מתוך רשומות ה-XML ומגיע לאותו מנוע בדיוק.
String ooxmlWordArchiveToText(
  Archive archive,
  String title, {
  required DocumentFormat format,
  bool embedImages = true,
}) {
  final List<String> list = [
    otzariaInlineText('<h1>${escapeHtmlText(title)}</h1>'),
  ];

  // גוף המסמך חסר או אינו קריא = כשל מפורש. פלט "כותרת בלבד" נראה כמו ספר
  // תקין וריק: הוא נשמר במטמון, מאונדקס, ומסמן כל הערה אישית כחסרה.
  final entry = archive.files.firstWhere(
    (file) => file.isFile && file.name == 'word/document.xml',
    orElse: () => throw CorruptedDocumentException(
      format: format,
      cause: 'אין word/document.xml בחבילה',
    ),
  );

  final xml.XmlDocument document;
  try {
    document = xml.XmlDocument.parse(
      _decodeXmlBytes(readArchiveEntry(entry, format: format)),
    );
  } catch (e) {
    if (e is DocumentConversionException) rethrow;
    throw CorruptedDocumentException(
      format: format,
      cause: 'word/document.xml אינו קריא: $e',
    );
  }

  final body = document.rootElement.getElement('w:body');
  if (body == null) {
    throw CorruptedDocumentException(
      format: format,
      cause: 'ל-word/document.xml אין w:body',
    );
  }

  final styles = _archiveXmlRoot(archive, 'word/styles.xml');
  final boldStyles = _CharacterBoldStyles(styles);
  final ctx = _DocxContext(
    _extractFootnotes(archive, boldStyles),
    _extractImages(archive, embedImages: embedImages),
    _extractNumbering(archive),
    _headingStylesFrom(styles),
    boldStyles,
    // ברירת המחדל יושבת ב-settings.xml, וסקציה יכולה לעקוף אותה; הספר
    // מוצג כרצף אחד, ולכן העקיפה הראשונה קובעת לכולו.
    footnoteNumFmt:
        _sectionFootnoteNumFmt(body) ??
        _footnoteNumFmtIn(_archiveXmlRoot(archive, 'word/settings.xml')) ??
        'decimal',
    hyperlinkRels: _extractHyperlinkRels(archive),
    referencedAnchors: _collectReferencedAnchors(body),
  );
  _processBlockChildren(body.childElements, ctx, list);

  return list.join('\n');
}

/// ממיר DOCX. wrapper דק מעל [ooxmlWordToText] — קיים כדי שקוראים ותיקים
/// (וטסטים) לא ישתנו.
String docxToText(Uint8List bytes, String title) =>
    ooxmlWordToText(bytes, title, format: DocumentFormat.docx);

// ── WordML 2003 ───────────────────────────────────────────────────────────

/// פורמט מספור הערות השוליים מתוך ה-`w:footnotePr` הראשון שב-[scope],
/// או null כשאינו מוגדר שם.
///
/// OOXML כותב שם (`w:numFmt`) ו-WordML 2003 כותב קוד MSONFC
/// (`w:nfcFtnRef`) — שניהם נקראים כדי שלא לנחש באיזה דיאלקט המסמך.
String? _footnoteNumFmtIn(xml.XmlElement? scope) {
  if (scope == null) return null;
  for (final pr in scope.findAllElements('w:footnotePr')) {
    final name = pr.getElement('w:numFmt')?.getAttribute('w:val');
    if (name != null && name.isNotEmpty) return name;
    final nfc = pr.getElement('w:nfcFtnRef')?.getAttribute('w:val');
    if (nfc != null) return wordNumFmtForMsonfc(int.tryParse(nfc));
  }
  return null;
}

/// פורמט מספור ההערות של `w:sectPr` שיושב ישירות תחת `w:body`.
///
/// רק הרמה הזו נסרקת: `w:sectPr` של מעבר-סקציה יושב בתוך `w:pPr` ואינו
/// רלוונטי כשהספר מוצג כרצף אחד, וסריקת כל הגוף הייתה מעבר נוסף על העץ.
String? _sectionFootnoteNumFmt(xml.XmlElement body) {
  for (final child in body.childElements) {
    if (child.name.qualified != 'w:sectPr') continue;
    final fmt = _footnoteNumFmtIn(child);
    if (fmt != null) return fmt;
  }
  return null;
}

/// שורש ה-XML של [name] בחבילה, או null אם חסר/פגום.
xml.XmlElement? _archiveXmlRoot(Archive archive, String name) {
  for (final file in archive) {
    if (!file.isFile || file.name != name) continue;
    try {
      return xml.XmlDocument.parse(
        _decodeXmlBytes(readArchiveEntry(file, format: DocumentFormat.docx)),
      ).rootElement;
    } catch (_) {
      return null;
    }
  }
  return null;
}

/// מעבד רצף אלמנטי-בלוק (ילדי body / sdtContent) *לפי הסדר*: פסקאות,
/// טבלאות, ובקרות-תוכן (`w:sdt`). ה-sdt עטיפה שקופה — יורדים ל-`w:sdtContent`
/// ומעבדים את ילדיו רקורסיבית, כדי לא לאבד תוכן שעטוף בבקרת-תוכן (טפסים).
void _processBlockChildren(
  Iterable<xml.XmlElement> children,
  _DocxContext ctx,
  List<String> output,
) {
  for (final element in children) {
    switch (element.name.qualified) {
      case 'w:p':
        _processParagraph(element, ctx, output);
      case 'w:tbl':
        _processTable(element, ctx, output);
      case 'w:sdt':
        final content = element.getElement('w:sdtContent');
        if (content != null) {
          _processBlockChildren(content.childElements, ctx, output);
        }
      // עטיפות שקופות: `w:customXml` מגיע ממסמכי Word 2003, מטפסים וממערכות
      // DMS, ו-`wx:sect` מ-WordML 2003. בלי הירידה דרכן תוכנן נמחק בשקט.
      case 'w:customXml':
      case 'wx:sect':
      case 'wx:sub-section':
        _processBlockChildren(element.childElements, ctx, output);
    }
  }
}
