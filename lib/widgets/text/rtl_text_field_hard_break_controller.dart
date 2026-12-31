part of 'rtl_text_field.dart';

/// מציג את העיצוב של ה-controller של הקורא כשהעוקף לא הוסיף לטקסט CR.
class _HardBreakController extends TextEditingController {
  final TextEditingController source;
  final HardBreakValueMapper _collapseMapper;

  _HardBreakController(
    this.source,
    TextEditingValue initial,
    this._collapseMapper,
  ) : super.fromValue(initial);

  @override
  TextEditingValue get value {
    final raw = super.value;
    final clean = source.value;
    // גם מטא-נתונים של בקר הקורא צריכים להגיע להיסטוריית הביטול של השדה.
    return raw == clean ? clean : HardBreakValue(raw, clean);
  }

  /// הערך כפי שהוצב, בלי העטיפה של הערך הנקי.
  TextEditingValue get stored => super.value;

  /// הערך הנקי שנושא הערך שמוצב כרגע, רק בזמן ההצבה (ביטול/ביצוע חוזר).
  TextEditingValue? restoredClean;

  @override
  set value(TextEditingValue value) {
    restoredClean = value is HardBreakValue ? value.clean : null;
    var raw = value is HardBreakValue ? value.plain : value;
    // לחיצה בסוף שורה נוחתת בין \r ל-\n, ושם הסמן מצויר ומקליד בשורה הבאה.
    final selection = raw.selection;
    final base = snapOffsetOutOfCrlf(raw.text, selection.baseOffset);
    final extent = snapOffsetOutOfCrlf(raw.text, selection.extentOffset);
    if (base != selection.baseOffset || extent != selection.extentOffset) {
      raw = raw.copyWith(
        selection: selection.copyWith(baseOffset: base, extentOffset: extent),
      );
    }
    try {
      super.value = raw;
    } finally {
      restoredClean = null;
    }
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (source.text == text) {
      return source.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    // אם ההיסטים הנקיים של ההרכבה תואמים, אפשר להרחיב גם את העלים שלה.
    final composing = withComposing && stored.isComposingRangeValid;
    final sameComposing =
        !composing ||
        _collapseMapper.map(stored, matchingText: source.text).composing ==
            source.value.composing;
    final span = sameComposing
        ? source.buildTextSpan(
            context: context,
            style: style,
            withComposing: composing,
          )
        : null;
    final expanded = span?.children == null ? null : _expandSpan(span!);
    if (expanded != null &&
        expanded.toPlainText(includeSemanticsLabels: false) == text) {
      return expanded;
    }
    return super.buildTextSpan(
      context: context,
      style: style,
      withComposing: withComposing,
    );
  }

  static final RegExp _newline = RegExp(r'\r\n|\n');

  /// null כשיש בעץ משהו שאינו טקסט, ואז אי אפשר להבטיח שההרחבה מדויקת.
  static TextSpan? _expandSpan(TextSpan span) {
    final children = <InlineSpan>[];
    for (final child in span.children ?? const <InlineSpan>[]) {
      if (child is! TextSpan) return null;
      final expanded = _expandSpan(child);
      if (expanded == null) return null;
      children.add(expanded);
    }
    return TextSpan(
      text: span.text?.replaceAll(_newline, '\r\n'),
      children: children.isEmpty ? null : children,
      style: span.style,
    );
  }
}
