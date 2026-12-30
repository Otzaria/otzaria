part of 'calendar_print_helpers.dart';

/// טקסט מעוצב (OpenType) — ניקוד, גרשיים וספרות יוצאים במקומם ובטקסט וקטורי.
class _CalendarText {
  _CalendarText(this.fonts);

  final List<PdfShapedFont> fonts;

  /// תוצאות המדידה: אותם שמות וזמנים נמדדים שוב ושוב בכל תא ובכל קנה מידה.
  final Map<(String, double, double), String> _wrapped = {};
  final Map<(String, double, double), int> _lineCounts = {};
  final Map<String, double> _unitWidths = {};

  ShapedTextLayout _layout(double fontSize) => ShapedTextLayout(
    fonts: [for (final font in fonts) font.shaper],
    fontSize: fontSize,
  );

  late final double _unitLineHeight = _layout(1).lineHeight;

  /// גובה שורה בגודל [fontSize], לחישוב מה נכנס בתא.
  double lineHeight(double fontSize) => _unitLineHeight * fontSize;

  /// כמה שורות תופס [text] ברוחב [maxWidth], כפי ש-[call] ישבור אותו.
  int lineCount(
    String text,
    double fontSize,
    double maxWidth,
  ) => _lineCounts[(text, fontSize, maxWidth)] ??= _layout(
    fontSize,
  ).layout(_wrap(text, fontSize, maxWidth), maxWidth: maxWidth).lines.length;

  double textHeight(String text, double fontSize, double maxWidth) =>
      lineCount(text, fontSize, maxWidth) * lineHeight(fontSize);

  /// רוחב [text] בשורה אחת. נמדד מול רוחב סופי: מיקום RTL מול אינסוף הוא NaN.
  double textWidth(String text, double fontSize) =>
      fontSize *
      (_unitWidths[text] ??=
          _layout(100)
              .layout(_printable(text), maxWidth: 1e6)
              .lines
              .fold<double>(0, (widest, line) => max(widest, line.width)) /
          100);

  /// רוחב המילה הארוכה ב-[text]: רוחב שבו שום מילה לא נשברת.
  double widestWord(String text, double fontSize) => _words(
    _printable(text),
  ).fold<double>(0, (widest, word) => max(widest, textWidth(word, fontSize)));

  // מנוע ה-bidi של ההדפסה מכיר embedding אך לא isolate.
  static String _printable(String text) =>
      text.replaceAll('\u2066', '\u202a').replaceAll('\u2069', '\u202c');

  static final RegExp _whitespace = RegExp(r'\s+');

  static Iterable<String> _words(String text) =>
      text.split(_whitespace).where((word) => word.isNotEmpty);

  /// [text] עם השבירות שמנוע השורות אינו עושה: שעה שאינה נכנסת בשורה של
  /// הטקסט שלפניה יורדת שלמה (עם ה-AM/PM), ומילה רחבה מהתא (כתובת אינטרנט)
  /// נשברת במקום לגלוש אל התא השכן.
  String _wrap(String text, double fontSize, double maxWidth) =>
      _wrapped[(text, fontSize, maxWidth)] ??= () {
        final result = _printable(text);
        if (!maxWidth.isFinite || textWidth(text, fontSize) <= maxWidth) {
          return result;
        }
        return [
          for (final line
              in result.replaceAll(' \u202a', '\n\u202a').split('\n'))
            [
              for (final word in _words(line))
                textWidth(word, fontSize) <= maxWidth
                    ? word
                    : _breakWord(word, fontSize, maxWidth),
            ].join(' '),
        ].join('\n');
      }();

  String _breakWord(String word, double fontSize, double maxWidth) {
    final parts = <String>[];
    var part = '';
    for (final char in word.characters) {
      if (part.isNotEmpty && textWidth('$part$char', fontSize) > maxWidth) {
        parts.add(part);
        part = '';
      }
      part += char;
    }
    return [...parts, part].join('\n');
  }

  /// [maxLines] חותך למספר שורות; טקסט שנחתך מסתיים ב-"…", כדי שלא ייראה שלם.
  pw.Widget call(
    String text,
    double fontSize, {
    PdfColor color = PdfColors.black,
    ShapedTextAlign align = ShapedTextAlign.start,
    int? maxLines,
  }) => pw.LayoutBuilder(
    builder: (context, constraints) {
      final maxWidth = constraints!.maxWidth;
      final shown = maxLines == null
          ? text
          : ellipsized(text, fontSize, maxWidth, maxLines);
      return ShapedText(
        _wrap(shown, fontSize, maxWidth),
        fonts: fonts,
        fontSize: fontSize,
        color: color,
        align: align,
      );
    },
  );

  /// [text] כפי שנכנס ב-[maxLines] שורות ברוחב [maxWidth]: שלם אם נכנס, ואחרת
  /// מקוצר עד מילה שלמה ומסתיים ב-"…".
  String ellipsized(
    String text,
    double fontSize,
    double maxWidth,
    int maxLines,
  ) {
    bool fits(String t) => lineCount(t, fontSize, maxWidth) <= maxLines;
    if (!maxWidth.isFinite || fits(text)) return text;
    // רווח לפני "…": כך הוא מילה נפרדת, בגופן שיש בו את הסימן.
    String cut(List<String> parts, int n, String sep) =>
        '${parts.take(n).join(sep)} …';
    int longest(List<String> parts, String sep) {
      var lo = 0, hi = parts.length - 1;
      while (lo < hi) {
        final mid = (lo + hi + 1) >> 1;
        if (fits(cut(parts, mid, sep))) {
          lo = mid;
        } else {
          hi = mid - 1;
        }
      }
      return lo;
    }

    final words = _words(text).toList();
    final kept = longest(words, ' ');
    if (kept > 0) return cut(words, kept, ' ');
    final chars = words.first.characters.toList();
    return cut(chars, max(1, longest(chars, '')), '');
  }
}
