import 'package:flutter/widgets.dart';

/// Limits one commentary list item to [maxWidth], centered like the reader's
/// text column. The list itself stays full width, so wheel, touchpad and
/// touch scrolling also work in the side margins (#6779).
Widget constrainToContentWidth(Widget item, double? maxWidth) {
  if (maxWidth == null || maxWidth <= 0) return item;
  return Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: item,
    ),
  );
}
