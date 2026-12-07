import 'dart:io';

/// מסתיר מידע אישי בדיווח לפני שהוא יוצא מהמחשב: תיקיית הפרופיל, שם המשתמש
/// במערכת וכתובות מייל. פונקציה טהורה — הסביבה מוזרקת.
class AppReportRedactor {
  AppReportRedactor({required Map<String, String> environment})
    : _profileVariants = _buildProfileVariants(environment),
      _userNames = _buildUserNames(environment);

  /// לפי משתני הסביבה של התהליך הנוכחי.
  factory AppReportRedactor.fromPlatform() {
    try {
      return AppReportRedactor(environment: Platform.environment);
    } catch (_) {
      return AppReportRedactor(environment: const {});
    }
  }

  static const String profilePlaceholder = '%USERPROFILE%';
  static const String userPlaceholder = '<user>';
  static const String emailPlaceholder = '<email>';
  static const int minUserNameLength = 3;

  /// סורק ליניארי: ביטוי רגולרי עם backtracking איטי ריבועית בטוקן ארוך
  /// (base64, `a.b.c.`). אותה משמעות בדיוק, בלי גבולות אורך.
  static String _redactEmails(String text) {
    var at = text.indexOf('@');
    if (at < 0) return text;
    final out = StringBuffer();
    var copied = 0; // כל מה שלפניו כבר הועתק או הוחלף
    while (at >= 0) {
      // החלק המקומי: הרצף שלפני ה-@, מהתו האלפאנומרי הראשון בו.
      var start = at;
      while (start > copied && _isLocal(text.codeUnitAt(start - 1))) {
        start--;
      }
      while (start < at && !_isAlnum(text.codeUnitAt(start))) {
        start++;
      }
      final end = start < at ? _domainEnd(text, at + 1) : -1;
      if (end < 0) {
        at = text.indexOf('@', at + 1);
        continue;
      }
      out
        ..write(text.substring(copied, start))
        ..write(emailPlaceholder);
      copied = end;
      at = text.indexOf('@', end);
    }
    return (out..write(text.substring(copied))).toString();
  }

  /// סוף הדומיין שמתחיל ב-[from]: תוויות לא ריקות מופרדות בנקודה ואחריהן
  /// סיומת של 2 אותיות לפחות; הסיומת המאוחרת ביותר מנצחת. -1 אם אין.
  static int _domainEnd(String text, int from) {
    var end = -1;
    var pos = from;
    while (true) {
      final labelStart = pos;
      while (pos < text.length && _isLabel(text.codeUnitAt(pos))) {
        pos++;
      }
      if (pos == labelStart || pos >= text.length) break;
      if (text.codeUnitAt(pos) != 0x2E) break;
      var tld = pos + 1;
      while (tld < text.length && _isLetter(text.codeUnitAt(tld))) {
        tld++;
      }
      if (tld - pos - 1 >= 2) end = tld;
      pos++;
    }
    return end;
  }

  static bool _isLetter(int c) =>
      (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);

  static bool _isAlnum(int c) => _isLetter(c) || (c >= 0x30 && c <= 0x39);

  /// תו של תווית דומיין: אלפאנומרי או `-`.
  static bool _isLabel(int c) => _isAlnum(c) || c == 0x2D;

  /// תו של החלק המקומי: תו תווית או `.` `_` `%` `+`.
  static bool _isLocal(int c) =>
      _isLabel(c) || c == 0x2E || c == 0x5F || c == 0x25 || c == 0x2B;

  final List<String> _profileVariants;
  final List<String> _userNames;

  String redactText(String text) {
    if (text.isEmpty) return text;
    var result = _redactEmails(text);
    for (final variant in _profileVariants) {
      result = _replaceWords(
        result,
        [variant],
        profilePlaceholder,
        after: _endsProfile,
      );
    }
    if (_userNames.isNotEmpty) {
      result = _replaceWords(
        result,
        _userNames,
        userPlaceholder,
        before: _startsUserName,
        after: _endsUserName,
      );
    }
    return result;
  }

  /// מחיל את ההסתרה על כל מחרוזת במבנה JSON, כולל מפתחות של מפות.
  Object? redactJson(Object? value) {
    if (value is String) return redactText(value);
    if (value is Map) {
      return <String, dynamic>{
        for (final entry in value.entries)
          redactText('${entry.key}'): redactJson(entry.value),
      };
    }
    if (value is List) return value.map(redactJson).toList();
    return value;
  }

  /// כל צורות הנתיב: שני סוגי הלוכסנים, וגם `\\` כפי שנכתב בתוך JSON.
  static List<String> _buildProfileVariants(Map<String, String> env) {
    final variants = <String>{};
    for (final key in const ['USERPROFILE', 'HOME']) {
      var path = env[key]?.trim() ?? '';
      while (path.length > 1 && (path.endsWith('/') || path.endsWith('\\'))) {
        path = path.substring(0, path.length - 1);
      }
      // נתיב קצר מדי (`/`, `C:`) היה מוחק חלקים לא אישיים מכל הדוח.
      if (path.length < 4) continue;
      final segments = path.split(RegExp(r'[\\/]+'));
      variants
        ..add(segments.join('\\'))
        ..add(segments.join('/'))
        ..add(segments.join(r'\\'));
    }
    return variants.toList()..sort((a, b) => b.length.compareTo(a.length));
  }

  static List<String> _buildUserNames(Map<String, String> env) {
    final names = <String>{
      for (final key in const ['USERNAME', 'USER'])
        if ((env[key]?.trim() ?? '').length >= minUserNameLength)
          env[key]!.trim(),
    };
    return names.toList()..sort((a, b) => b.length.compareTo(a.length));
  }

  /// מחליף כל מופע של אחת מ-[words] בלי תלות ברישיות, משמאל לימין, כשהראשונה
  /// שמתאימה במקום נבחרת. בלי RegExp: הידור בלי רישיות מאתחל את טבלאות ICU (#6820).
  static String _replaceWords(
    String text,
    List<String> words,
    String placeholder, {
    bool Function(String text, int index)? before,
    required bool Function(String text, int end) after,
  }) {
    StringBuffer? out;
    var copied = 0;
    var i = 0;
    while (i < text.length) {
      String? hit;
      if (before == null || before(text, i)) {
        for (final word in words) {
          if (_matchesAt(text, i, word) && after(text, i + word.length)) {
            hit = word;
            break;
          }
        }
      }
      if (hit == null) {
        i++;
        continue;
      }
      (out ??= StringBuffer())
        ..write(text.substring(copied, i))
        ..write(placeholder);
      i += hit.length;
      copied = i;
    }
    return out == null ? text : (out..write(text.substring(copied))).toString();
  }

  static bool _matchesAt(String text, int index, String word) {
    if (index + word.length > text.length) return false;
    for (var k = 0; k < word.length; k++) {
      final a = text.codeUnitAt(index + k);
      final b = word.codeUnitAt(k);
      if (a == b) continue;
      if (b < 0x80) {
        if (_asciiLower(a) != _asciiLower(b) || a >= 0x80) return false;
      } else if (_lower(a) != _lower(b)) {
        return false;
      }
    }
    return true;
  }

  static int _asciiLower(int c) => c >= 0x41 && c <= 0x5A ? c + 0x20 : c;

  /// קיפול רישיות לתו יחיד: lower ואז upper, כך ש-ς/σ/Σ ו-µ/μ/Μ שווים.
  /// תו שאינו ASCII לעולם אינו מתקפל ל-ASCII (ı, ſ, סימן קלווין).
  static int _lower(int c) {
    if (c < 0x80) return _asciiLower(c);
    final lower = String.fromCharCode(c).toLowerCase();
    if (lower.length != 1 || lower.codeUnitAt(0) < 0x80) return c;
    final upper = lower.toUpperCase();
    if (upper.length == 1 && upper.codeUnitAt(0) >= 0x80) {
      return upper.codeUnitAt(0);
    }
    return lower.codeUnitAt(0);
  }

  /// סוף נתיב הפרופיל: אחריו אין המשך של שם תיקייה (`[A-Za-z0-9_\-.]`).
  static bool _endsProfile(String text, int end) {
    if (end >= text.length) return true;
    final c = text.codeUnitAt(end);
    return !(_isAlnum(c) || c == 0x5F || c == 0x2D || c == 0x2E);
  }

  /// `<` / `>`: הסתרה חוזרת לא תהפוך את `<user>` של שם המשתמש User ל-`<<user>>`.
  static bool _startsUserName(String text, int index) {
    if (index == 0) return true;
    final c = text.codeUnitAt(index - 1);
    return c != 0x3C && !_isWordUnit(c);
  }

  static bool _endsUserName(String text, int end) {
    if (end >= text.length) return true;
    final c = text.codeUnitAt(end);
    return c != 0x3E && !_isWordUnit(c);
  }

  /// אות, ספרה או `_`. מחוץ ל-ASCII זה קירוב בלי ICU: פיסוק, רווחים, סימנים
  /// וניקוד הם גבול מילה, וכל תו אחר נחשב אות.
  static bool _isWordUnit(int c) {
    if (c < 0x80) return _isAlnum(c) || c == 0x5F;
    for (final (first, last) in _nonWordRanges) {
      if (c < first) return true;
      if (c <= last) return false;
    }
    return true;
  }

  /// טווחים ממוינים של תווים שאינם אות או ספרה.
  static const List<(int, int)> _nonWordRanges = [
    (0x80, 0xA9),
    (0xAB, 0xB1),
    (0xB4, 0xB4),
    (0xB6, 0xB8),
    (0xBB, 0xBB),
    (0xBF, 0xBF),
    (0xD7, 0xD7),
    (0xF7, 0xF7),
    (0x02C2, 0x02C5),
    (0x02D2, 0x02DF),
    (0x0300, 0x036F), // סימנים מצטרפים
    (0x037E, 0x037E),
    (0x0384, 0x0385),
    (0x0387, 0x0387),
    (0x0591, 0x05CF), // ניקוד, טעמים ופיסוק עברי
    (0x05F3, 0x061F),
    (0x064B, 0x065F),
    (0x066A, 0x066D),
    (0x06D4, 0x06D4),
    (0x06DD, 0x06DE),
    (0x06E9, 0x06E9),
    (0x06FD, 0x06FE),
    (0x0964, 0x0965),
    (0x1680, 0x1680),
    (0x180E, 0x180E),
    (0x2000, 0x206F), // רווחים, פיסוק ותווי כיווניות
    (0x20A0, 0x214F),
    (0x2190, 0x245F),
    (0x2500, 0x2775),
    (0x2794, 0x2BFF),
    (0x2E00, 0x2E7F),
    (0x3000, 0x3004),
    (0x3008, 0x3020),
    (0x3030, 0x3030),
    (0x303D, 0x303D),
    (0xD800, 0xF8FF), // surrogates ושימוש פרטי
    (0xFE00, 0xFE6F),
    (0xFEFF, 0xFEFF),
    (0xFF01, 0xFF0F),
    (0xFF1A, 0xFF20),
    (0xFF3B, 0xFF40),
    (0xFF5B, 0xFF65),
    (0xFFE0, 0xFFEE),
    (0xFFF0, 0xFFFF),
  ];
}
