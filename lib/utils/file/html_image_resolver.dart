import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'package:otzaria/utils/file/embedded_media.dart';

/// טיפוסי התמונה שמותר להטמיע ממסמך HTML.
///
/// SVG **אינו** ברשימה, בשונה מ-EPUB ו-ODT: הוא מסמך XML שיכול לשאת
/// `<script>`, וקובץ HTML מגיע לרוב מהאינטרנט ולא ממפיק מסמכים. מנוע התצוגה
/// אינו מרנדר SVG בלאו הכי, כך שהאיסור אינו עולה דבר — אבל הוא מונע מהמטמון
/// ומהאינדקס להחזיק סקריפט חי.
const Set<String> _embeddableImageMimes = {
  'image/png',
  'image/jpeg',
  'image/gif',
  'image/bmp',
  'image/webp',
};

/// `data:<mime>;base64,<payload>` — הצורה היחידה שמתקבלת. data URI שאינו
/// base64 (`data:image/svg+xml,<svg …>`) נדחה: הוא נושא markup חי.
final RegExp _dataUriPattern = RegExp(
  r'^data:([a-zA-Z0-9./+-]+)\s*;\s*base64\s*,',
  caseSensitive: false,
);

/// תוצאת פתרון תמונה: האם יש בכלל מה להציג, ומה ה-URI.
///
/// ההפרדה חיונית: ההחלטה **האם** לפלוט `<img>` חייבת להיות זהה בשני מצבי
/// [htmlToText] — אחרת מספר השורות משתנה בין הווריאנט המוצג לזה שמאונדקס.
class ResolvedImage {
  const ResolvedImage(this.uri);
  const ResolvedImage.missing() : uri = null;

  final String? uri;
  bool get exists => uri != null;
}

class HtmlImageResolver {
  HtmlImageResolver({
    required this.baseDirectory,
    required this.embedImages,
    required this.maxTotalBytes,
  });

  final String? baseDirectory;
  final bool embedImages;
  final int maxTotalBytes;

  int _embeddedBytes = 0;
  final Map<String, ResolvedImage> _cache = {};

  /// פותר `src` של תמונה. מחזיר [ResolvedImage.missing] כשאין מה להציג —
  /// ואז התג עצמו אינו נפלט כלל.
  ResolvedImage resolve(String? src) {
    final value = src?.trim();
    if (value == null || value.isEmpty) return const ResolvedImage.missing();
    final cached = _cache[value];
    if (cached != null) return cached;
    return _cache[value] = _resolveUncached(value);
  }

  ResolvedImage _resolveUncached(String src) {
    if (_dataUriPattern.hasMatch(src)) return _resolveDataUri(src);
    return _resolveLocalFile(src);
  }

  ResolvedImage _resolveDataUri(String src) {
    final match = _dataUriPattern.firstMatch(src)!;
    final mime = match.group(1)!.toLowerCase();
    if (!_embeddableImageMimes.contains(mime)) {
      return const ResolvedImage.missing();
    }
    final Uint8List data;
    try {
      data = base64Decode(
        src.substring(match.end).replaceAll(_base64Whitespace, ''),
      );
    } catch (_) {
      return const ResolvedImage.missing();
    }
    if (!_reserve(data.length)) return const ResolvedImage.missing();
    // הקידוד מחדש מהבייטים המפוענחים הוא מה שמבטיח שהמחרוזת שנכנסת לגוף
    // הספר היא base64 תקין ולא טקסט שרירותי שהמסמך שתל אחרי הפסיק.
    return ResolvedImage(
      embedImages ? 'data:$mime;base64,${base64Encode(data)}' : '',
    );
  }

  /// תמונה שיושבת לצד קובץ ה-HTML. כתובת רשת, `file:` ו-`//host/x` נופלות
  /// כאן: אין להן נתיב מקומי בתוך תיקיית הספר, וטעינה מהרשת אסורה בהמרה
  /// ובקורא כאחד.
  ResolvedImage _resolveLocalFile(String src) {
    final base = baseDirectory;
    if (base == null) return const ResolvedImage.missing();
    if (src.startsWith('//') || src.startsWith('/')) {
      return const ResolvedImage.missing();
    }
    if (_schemePattern.hasMatch(src)) return const ResolvedImage.missing();

    var relative = src.split('#').first.split('?').first;
    if (relative.isEmpty) return const ResolvedImage.missing();
    try {
      relative = Uri.decodeComponent(relative);
    } catch (_) {}

    final resolved = p.normalize(p.join(base, relative));
    final String realBase;
    final String realResolved;
    try {
      realBase = Directory(base).resolveSymbolicLinksSync();
      realResolved = File(resolved).resolveSymbolicLinksSync();
    } catch (_) {
      return const ResolvedImage.missing();
    }
    // מסמך זדוני יכול לבקש `../../` — התמונה נקראת רק מתוך תיקיית הספר.
    if (!p.isWithin(realBase, realResolved)) {
      return const ResolvedImage.missing();
    }

    final mime = imageMimeForPath(realResolved);
    if (mime == null || !_embeddableImageMimes.contains(mime)) {
      return const ResolvedImage.missing();
    }

    final file = File(realResolved);
    final FileStat stat;
    try {
      stat = file.statSync();
    } catch (_) {
      return const ResolvedImage.missing();
    }
    if (stat.type != FileSystemEntityType.file) {
      return const ResolvedImage.missing();
    }
    if (!_reserve(stat.size)) return const ResolvedImage.missing();

    // הקריאה מתבצעת בשני המצבים, גם כשהתוכן אינו נדרש. `statSync` יכול
    // להצליח בזמן ש-`readAsBytesSync` נכשל (הרשאות, כונן רשת מנותק,
    // OneDrive "files on demand") — ואז רק אחד משני הווריאנטים היה מגלה
    // זאת, ומספר השורות שלהם היה נבדל. האינדקס ותוכן העניינים היו זזים
    // בשורה מול מה שהקורא מציג.
    final Uint8List bytes;
    try {
      bytes = file.readAsBytesSync();
    } catch (_) {
      return const ResolvedImage.missing();
    }
    if (!embedImages) return const ResolvedImage('');
    return ResolvedImage('data:$mime;base64,${base64Encode(bytes)}');
  }

  /// גובה מהתקציב המצטבר. חורג — התמונה אינה מוצגת, בשני המצבים כאחד.
  bool _reserve(int size) {
    if (size <= 0 || size > EmbeddedMediaLimits.maxImageBytes) return false;
    if (_embeddedBytes + size > maxTotalBytes) return false;
    _embeddedBytes += size;
    return true;
  }
}

final RegExp _base64Whitespace = RegExp(r'\s');
final RegExp _schemePattern = RegExp('^[a-zA-Z][a-zA-Z0-9+.-]*:');
