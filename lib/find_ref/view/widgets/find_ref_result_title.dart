import 'package:flutter/material.dart';
import 'package:otzaria/book_common/view/partial_book_builder.dart';
import 'package:otzaria/find_ref/repository/db_reference_result.dart';
import 'package:otzaria/library/view/library_items.dart';
import 'package:otzaria/widgets/text/partial_book_mark.dart';

/// כותרת של תוצאת איתור, "שם, מיקום", עד שתי שורות. בספר חלקי הסימון צמוד
/// לסוף השם, ונשאר גלוי גם כשהכותרת נחתכת.
class FindRefResultTitle extends StatelessWidget {
  const FindRefResultTitle({
    super.key,
    required this.result,
    required this.style,
  });

  final DbReferenceResult result;
  final TextStyle? style;

  static const _maxLines = 2;
  static final _startsWithLetter = RegExp(r'^[\p{L}\p{M}\p{N}]', unicode: true);

  /// שם הספר שבתחילת ההפניה; הפניה בלי השם נחשבת כולה לשם.
  String get _name {
    final (:title, :reference) = (
      title: result.title,
      reference: result.reference,
    );
    return title.isNotEmpty &&
            reference.startsWith(title) &&
            !_startsWithLetter.hasMatch(reference.substring(title.length))
        ? title
        : reference;
  }

  Widget get _plain => LibraryOverflowTooltipText(
    text: result.reference,
    maxLines: _maxLines,
    style: style,
  );

  @override
  Widget build(BuildContext context) => PartialBookBuilder(
    isOfficialText: !result.isPdf && result.source.isOfficial,
    bookId: result.bookId,
    title: result.title,
    builder: (context, isPartial) => isPartial
        ? LayoutBuilder(
            builder: (context, constraints) =>
                _buildMarked(context, constraints.maxWidth),
          )
        : _plain,
  );

  Widget _buildMarked(BuildContext context, double maxWidth) {
    final name = _name;
    final text = TextSpan(
      children: [
        // U+2060: הסימון לא יורד לבדו לשורה הבאה.
        TextSpan(text: '$name\u2060', semanticsLabel: name),
        PartialBookMark.inline(context, style),
      ],
    );
    final rest = TextSpan(text: result.reference.substring(name.length));
    if (_overflows(context, text, maxWidth)) {
      return Row(
        children: [
          Flexible(child: _plain),
          PartialBookMark(style: style),
        ],
      );
    }
    final full = TextSpan(children: [text, rest]);
    final child = Text.rich(
      full,
      style: style,
      maxLines: _maxLines,
      overflow: TextOverflow.ellipsis,
    );
    return _overflows(context, full, maxWidth)
        ? Tooltip(message: result.reference, child: child)
        : child;
  }

  bool _overflows(BuildContext context, InlineSpan text, double maxWidth) {
    final painter =
        TextPainter(
            text: TextSpan(
              style: DefaultTextStyle.of(context).style.merge(style),
              children: [text],
            ),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: _maxLines,
            ellipsis: '…',
          )
          ..setPlaceholderDimensions([
            PartialBookMark.dimensionsOf(context, style),
          ])
          ..layout(maxWidth: maxWidth);
    final overflows = painter.didExceedMaxLines;
    painter.dispose();
    return overflows;
  }
}
