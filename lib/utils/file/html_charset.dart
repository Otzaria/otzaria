import 'dart:typed_data';

import 'package:otzaria/utils/file/text_encoding.dart';

// ── קידוד ─────────────────────────────────────────────────────────────────

/// מפענח את בייטי המסמך לטקסט.
///
/// סדר ההכרעה זהה לזה של הדפדפן: BOM גובר על הכול, ואחריו הצהרת
/// `<meta charset>`. ההצהרה מתקבלת **רק** כשהיא וההכרעה האוטומטית שתיהן
/// קידוד עברי מדור קודם — שם הזיהוי בוחר בין Windows-1255, ISO-8859-8 ו-CP862
/// לפי ניקוד, וההצהרה היא עדות טובה יותר. הצהרה שסותרת UTF-8/16/32 שאומת
/// **אינה** מתקבלת: זו בדיוק המלכודת שהופכת ספר תקין לג'יבריש, שכן דפים ישנים
/// רבים נשמרו מחדש ב-UTF-8 בלי לעדכן את התגית.
String decodeHtmlBytes(Uint8List bytes) {
  final detected = decodeTextBytesSmartDetailed(bytes);
  if (detected.hadBom) return detected.text;

  final declared = _declaredCharset(bytes);
  if (declared == null || declared == detected.encoding) return detected.text;
  if (declared.isLegacyHebrew && detected.encoding.isLegacyHebrew) {
    return decodeTextBytesWith(bytes, declared);
  }
  return detected.text;
}

/// חלון הסריקה אחרי הצהרת הקידוד. לפי תקן ה-HTML היא חייבת לשבת ב-1024
/// הבתים הראשונים; החלון כאן רחב יותר כדי לסלוח למסמכים לא-תקניים.
const int _charsetSniffWindow = 8 * 1024;

final RegExp _metaCharsetPattern = RegExp(
  r'''<meta[^>]+charset\s*=\s*["'\s]?([a-zA-Z0-9_\-]+)''',
  caseSensitive: false,
);

/// שמות הקידודים שהצהרת המסמך יכולה לנקוב בהם, מנורמלים.
const Map<String, TextEncoding> _charsetAliases = {
  'utf-8': TextEncoding.utf8,
  'utf8': TextEncoding.utf8,
  'windows-1255': TextEncoding.windows1255,
  'cp1255': TextEncoding.windows1255,
  'x-cp1255': TextEncoding.windows1255,
  'iso-8859-8': TextEncoding.iso88598,
  'iso-8859-8-i': TextEncoding.iso88598,
  'iso8859-8': TextEncoding.iso88598,
  'ibm862': TextEncoding.cp862,
  'cp862': TextEncoding.cp862,
  'dos-862': TextEncoding.cp862,
  'utf-16': TextEncoding.utf16LE,
  'utf-16le': TextEncoding.utf16LE,
  'utf-16be': TextEncoding.utf16BE,
};

/// הקידוד שהמסמך מצהיר עליו, או `null` כשאין הצהרה מוכרת. הקריאה היא
/// כ-code units של ASCII: שם הקידוד הוא ASCII בכל הקידודים שמדובר בהם.
TextEncoding? _declaredCharset(Uint8List bytes) {
  final limit = bytes.length < _charsetSniffWindow
      ? bytes.length
      : _charsetSniffWindow;
  final head = String.fromCharCodes(bytes, 0, limit);
  final match = _metaCharsetPattern.firstMatch(head);
  if (match == null) return null;
  return _charsetAliases[match.group(1)!.toLowerCase()];
}
