import 'package:flutter/widgets.dart';

/// מסיר את סרגל הבחירה של Flutter כשהעמוד ([child]) יוצא מהמסך.
///
/// יש למקם בתוך ה־[ExcludeFocus] של העמוד. בלי הסרה, בניית הסרגל מחדש
/// כשהעמוד שמור מחוץ למסך עלולה לתת לו היסט NaN (issue #7959).
class OffscreenSelectionToolbarGuard extends StatefulWidget {
  const OffscreenSelectionToolbarGuard({
    super.key,
    required this.offscreen,
    required this.child,
  });

  final bool offscreen;
  final Widget child;

  @override
  State<OffscreenSelectionToolbarGuard> createState() =>
      _OffscreenSelectionToolbarGuardState();
}

class _OffscreenSelectionToolbarGuardState
    extends State<OffscreenSelectionToolbarGuard> {
  @override
  void didUpdateWidget(OffscreenSelectionToolbarGuard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.offscreen || oldWidget.offscreen) return;

    final scope = Focus.maybeOf(context, createDependency: false);
    final owners = Set<TextSelectionDelegate>.identity();
    for (final node in scope?.descendants ?? const <FocusNode>[]) {
      TextSelectionDelegate? owner;
      node.context?.visitAncestorElements((element) {
        if (identical(element, context)) {
          if (owner case final delegate?) owners.add(delegate);
          return false;
        }
        if (element case StatefulElement(
          state: final TextSelectionDelegate delegate,
        )) {
          owner ??= delegate;
        }
        return true;
      });
    }
    for (final owner in owners) {
      owner.hideToolbar(false);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
