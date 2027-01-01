/// מסיר הערות ו-regex literals מקוד של תוסף לפני סריקת הקריאות ל-API.
abstract final class PluginScriptCommentStripper {
  /// בטקסט HTML גרשיים (רמב"ם) אינם מחרוזת JS, ולכן הערות HTML מוסרות לפני
  /// הסריקה, שאחרת הייתה רואה את ההערה כחלק ממחרוזת.
  static String withoutHtmlComments(String text) {
    final out = StringBuffer();
    var from = 0;
    while (true) {
      final open = text.indexOf('<!--', from);
      final close = open < 0 ? -1 : text.indexOf('-->', open + 4);
      if (close < 0) break;
      out.write(text.substring(from, open));
      from = close + 3;
    }
    out.write(text.substring(from));
    return out.toString();
  }

  static const int _slash = 0x2F; // /
  static const int _star = 0x2A; // *
  static const int _backslash = 0x5C; // \
  static const int _lineFeed = 0x0A;
  static const int _carriageReturn = 0x0D;

  /// `/` אחרי אחד מאלה פותח regex literal ולא חלוקה. `]` לא ברשימה: `e[t]/2`.
  static final Set<int> _regexContextChars = r'=(,;:!?~&|+-*/%<>{}['.codeUnits
      .toSet();

  static const int _regexLookaheadLimit = 4096;
  static const Set<String> _regexContextKeywords = {
    'return',
    'throw',
    'in',
    'of',
    'typeof',
    'delete',
    'void',
    'instanceof',
    'new',
  };

  /// מסיר הערות ו-regex literals ומשאיר מחרוזות. לולאה ולא ריגקס: ריגקס על קובץ
  /// של מגה-בתים לא מגיע ל-safepoint ועוצר את ה-GC של כל ה-isolates, כולל ה-UI.
  static String stripComments(String text) {
    final n = text.length;
    final out = StringBuffer();
    var copyFrom = 0;
    void drop(int start, int end) {
      out.write(text.substring(copyFrom, start));
      copyFrom = end;
    }

    final longLineRegexEnds = <int, int>{};

    // מצב התו המשמעותי האחרון, לזיהוי regex מול חלוקה.
    var regexAllowed = true;
    var lastSignificant = -1;
    var wordStart = -1;
    // אחרי חיפוש כושל אין סוגר בהמשך, וחיפוש חוזר היה ריבועי.
    var noBlockEnd = false;
    var noHtmlEnd = false;
    final unterminatedQuotes = <int>{};

    var i = 0;
    while (i < n) {
      final c = text.codeUnitAt(i);
      final next = i + 1 < n ? text.codeUnitAt(i + 1) : -1;

      if (c == _slash && next == _slash) {
        var end = i + 2;
        while (end < n && !_isLineBreak(text.codeUnitAt(end))) {
          end++;
        }
        drop(i, end);
        i = end;
        continue;
      }
      if (c == _slash && next == _star && !noBlockEnd) {
        final close = text.indexOf('*/', i + 2);
        if (close >= 0) {
          drop(i, close + 2);
          i = close + 2;
          continue;
        }
        noBlockEnd = true;
      }
      if (c == 0x3C && !noHtmlEnd && text.startsWith('<!--', i)) {
        final close = text.indexOf('-->', i + 4);
        if (close >= 0) {
          drop(i, close + 3);
          i = close + 3;
          continue;
        }
        noHtmlEnd = true;
      }
      if ((c == 0x27 || c == 0x22 || c == 0x60) &&
          !unterminatedQuotes.contains(c)) {
        final end = _stringLiteralEnd(text, i);
        if (end > 0) {
          lastSignificant = end - 1;
          regexAllowed = false;
          wordStart = -1;
          i = end;
          continue;
        }
        unterminatedQuotes.add(c);
      }
      if (c == _slash &&
          (regexAllowed ||
              _endsWithRegexKeyword(text, wordStart, lastSignificant))) {
        final end = _regexLiteralEnd(text, i, longLineRegexEnds);
        if (end > 0) {
          drop(i, end);
          out.write(' ');
          lastSignificant = end - 1;
          regexAllowed = false;
          wordStart = -1;
          i = end;
          continue;
        }
      }

      if (!_isWhitespace(c)) {
        if (_isWordChar(c)) {
          if (wordStart < 0 || lastSignificant != i - 1) wordStart = i;
          regexAllowed = false;
        } else {
          wordStart = -1;
          // `i++ / 2` הוא חלוקה, אבל ב־`i+++ /x/` הפלוס השלישי פותח ביטוי.
          final isIncrement =
              (c == 0x2B || c == 0x2D) &&
              regexAllowed &&
              i > 0 &&
              lastSignificant == i - 1 &&
              text.codeUnitAt(i - 1) == c;
          regexAllowed = _regexContextChars.contains(c) && !isIncrement;
        }
        lastSignificant = i;
      }
      i++;
    }
    out.write(text.substring(copyFrom));
    return out.toString();
  }

  /// המיקום שאחרי המרכאה הסוגרת, או -1 אם המחרוזת לא נסגרת עד סוף הטקסט.
  static int _stringLiteralEnd(String text, int start) {
    final quote = text.codeUnitAt(start);
    var i = start + 1;
    while (i < text.length) {
      final c = text.codeUnitAt(i);
      if (c == _backslash) {
        i += 2;
      } else if (c == quote) {
        return i + 1;
      } else {
        i++;
      }
    }
    return -1;
  }

  /// המיקום שאחרי ה-flags של regex literal שמתחיל ב-[start], או -1 אם
  /// אין `/` סוגר באותה שורה. ב-character class מותר `/` לא בורח.
  static int _regexLiteralEnd(
    String text,
    int start,
    Map<int, int> longLineEnds,
  ) {
    if (longLineEnds.isNotEmpty) {
      final cached = longLineEnds[start];
      if (cached != null) return _afterRegexFlags(text, cached);
    }
    final n = text.length;
    var i = start + 1;
    var inClass = false;
    final limit = start + _regexLookaheadLimit;
    while (i < n) {
      final c = text.codeUnitAt(i);
      if (_isLineBreak(c)) return -1;
      if (i > limit) {
        _cacheLongLineRegexEnds(text, start, i, longLineEnds);
        return _afterRegexFlags(text, longLineEnds[start]!);
      }
      if (c == _backslash) {
        if (i + 1 >= n || _isLineBreak(text.codeUnitAt(i + 1))) return -1;
        i += 2;
        continue;
      }
      if (inClass) {
        if (c == 0x5D) inClass = false; // ]
      } else if (c == 0x5B) {
        inClass = true; // [
      } else if (c == _slash) {
        if (i == start + 1) return -1;
        return _afterRegexFlags(text, i + 1);
      }
      i++;
    }
    return -1;
  }

  static int _afterRegexFlags(String text, int end) {
    if (end < 0) return -1;
    while (end < text.length && 'dgimsuvy'.contains(text[end])) {
      end++;
    }
    return end;
  }

  // מעבר לאחור מחשב את הסוגר מכל לוכסן לפי המצב בתוך ומחוץ למחלקת תווים.
  // כך ניסיונות נוספים באותה שורה אינם חוזרים על החיפוש הארוך.
  static void _cacheLongLineRegexEnds(
    String text,
    int start,
    int lineEnd,
    Map<int, int> ends,
  ) {
    ends.clear();
    while (lineEnd < text.length && !_isLineBreak(text.codeUnitAt(lineEnd))) {
      lineEnd++;
    }
    var patternEnd = -1;
    var classEnd = -1;
    var afterEscape = (patternEnd, classEnd);
    for (var i = lineEnd - 1; i >= start; i--) {
      final c = text.codeUnitAt(i);
      if (c == _slash) ends[i] = patternEnd;
      final next = (patternEnd, classEnd);
      (patternEnd, classEnd) = switch (c) {
        _backslash => afterEscape,
        _slash => (i + 1, classEnd),
        0x5B => (classEnd, classEnd),
        0x5D => (patternEnd, patternEnd),
        _ => next,
      };
      afterEscape = next;
    }
  }

  static bool _endsWithRegexKeyword(String text, int wordStart, int wordEnd) {
    if (wordStart < 0 || wordEnd - wordStart >= 10) return false;
    return _regexContextKeywords.contains(
      text.substring(wordStart, wordEnd + 1),
    );
  }

  static bool _isLineBreak(int c) => c == _lineFeed || c == _carriageReturn;

  static bool _isWhitespace(int c) =>
      c == 0x20 ||
      c == 0x09 ||
      c == 0x0B ||
      c == 0x0C ||
      _isLineBreak(c) ||
      c == 0xA0 ||
      c == 0x1680 ||
      (c >= 0x2000 && c <= 0x200A) ||
      c == 0x2028 ||
      c == 0x2029 ||
      c == 0x202F ||
      c == 0x205F ||
      c == 0x3000 ||
      c == 0xFEFF;

  static bool _isWordChar(int c) =>
      (c >= 0x30 && c <= 0x39) ||
      (c >= 0x41 && c <= 0x5A) ||
      (c >= 0x61 && c <= 0x7A) ||
      c == 0x5F;
}
