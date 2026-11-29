import 'package:flutter/widgets.dart';
import 'package:otzaria/tabs/models/tab_commentary_font_sizes.dart';

/// The font choices of the exact reading tab that owns this subtree.
class TabCommentaryFontSizeScope
    extends InheritedNotifier<TabCommentaryFontSizes> {
  const TabCommentaryFontSizeScope({
    super.key,
    required TabCommentaryFontSizes sizes,
    required super.child,
  }) : super(notifier: sizes);

  static TabCommentaryFontSizes? maybeOf(
    BuildContext context, {
    bool listen = true,
  }) =>
      (listen
              ? context
                    .dependOnInheritedWidgetOfExactType<
                      TabCommentaryFontSizeScope
                    >()
              : context
                    .getInheritedWidgetOfExactType<
                      TabCommentaryFontSizeScope
                    >())
          ?.notifier;

  static double regularOf(
    BuildContext context,
    double inheritedSize, {
    bool listen = true,
  }) =>
      maybeOf(context, listen: listen)?.regularSize(inheritedSize) ??
      inheritedSize;

  static double pageShapeOf(BuildContext context, double inheritedSize) =>
      maybeOf(context)?.pageShapeSize(inheritedSize) ?? inheritedSize;
}
