import 'package:flutter/material.dart';
import 'package:otzaria/settings/search/settings_search_models.dart';
import 'package:otzaria/theme/app_surfaces.dart';

/// טקסט עם הדגשה של חלקי השאילתה (כתום-עיצוב כרום).
class SettingsHighlightedText extends StatelessWidget {
  final String text;
  final String query;
  final TextStyle? style;
  final int maxLines;

  const SettingsHighlightedText({
    super.key,
    required this.text,
    required this.query,
    this.style,
    this.maxLines = 2,
  });

  @override
  Widget build(BuildContext context) {
    final highlightColor = AppSurfaces.settingsSearchMatch(
      Theme.of(context).colorScheme,
    );
    final spans = _buildSpans(text, query, highlightColor);

    return Text.rich(
      TextSpan(children: spans),
      style: style,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
    );
  }

  List<TextSpan> _buildSpans(String text, String query, Color highlightColor) {
    if (query.trim().isEmpty) {
      return [TextSpan(text: text)];
    }
    final normalizedQuery = SettingsSearchEntry.normalize(query);
    if (normalizedQuery.isEmpty) {
      return [TextSpan(text: text)];
    }

    // נרמול הטקסט עם שמירת מיפוי ל-text המקורי. בשונה מ-`normalize()`
    // הכללי, פה שומרים על רווחים פנימיים (לא trim) כדי ששאילתות רב-
    // מיליות יודלקו נכון.
    final mapped = _normalizeWithMapping(text);
    final normalizedText = mapped.text;
    final origIndexFor = mapped.indexMap;
    if (normalizedText.isEmpty) {
      return [TextSpan(text: text)];
    }

    final spans = <TextSpan>[];
    var origCursor = 0;
    var searchFrom = 0;
    while (searchFrom < normalizedText.length) {
      final hit = normalizedText.indexOf(normalizedQuery, searchFrom);
      if (hit < 0) break;
      final hitEndExclusive = hit + normalizedQuery.length;
      // מיפוי הגבולות חזרה לטקסט המקורי
      final origStart = origIndexFor[hit];
      final origEnd = hitEndExclusive < origIndexFor.length
          ? origIndexFor[hitEndExclusive]
          : text.length;
      if (origStart > origCursor) {
        spans.add(TextSpan(text: text.substring(origCursor, origStart)));
      }
      spans.add(
        TextSpan(
          text: text.substring(origStart, origEnd),
          style: TextStyle(
            backgroundColor: highlightColor,
            fontWeight: FontWeight.w700,
          ),
        ),
      );
      origCursor = origEnd;
      searchFrom = hitEndExclusive;
    }
    if (origCursor < text.length) {
      spans.add(TextSpan(text: text.substring(origCursor)));
    }
    return spans.isEmpty ? [TextSpan(text: text)] : spans;
  }

  /// נרמול טקסט עם מיפוי לאינדקסי המקור. שומר על רווחים פנימיים
  /// (חוסך trim) כך שחיפוש רב-מילי כמו "מצב כהה" יתאים לטקסט מקור
  /// "מצב כהה" עם רווחים מקוריים.
  ({String text, List<int> indexMap}) _normalizeWithMapping(String src) {
    final buf = StringBuffer();
    final mapping = <int>[];
    var prevWasSpace = true; // כדי שרווחים בהתחלה ייבלעו

    for (var i = 0; i < src.length; i++) {
      final ch = src[i];
      final code = src.codeUnitAt(i);

      // ניקוד עברי
      if (code >= 0x0591 && code <= 0x05C7) continue;

      // גרשיים
      if (ch == '"' || ch == "'" || ch == '׳' || ch == '״') continue;

      final lower = ch.toLowerCase();

      // איחוד רצף רווחים לרווח אחד
      if (lower == ' ' || lower == '\t' || lower == '\n' || lower == '\r') {
        if (prevWasSpace) continue;
        buf.write(' ');
        mapping.add(i);
        prevWasSpace = true;
      } else {
        buf.write(lower);
        mapping.add(i);
        prevWasSpace = false;
      }
    }

    return (text: buf.toString(), indexMap: mapping);
  }
}
