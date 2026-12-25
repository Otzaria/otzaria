import 'package:flutter/widgets.dart';

/// מציג דיאלוג כתוכן של חלונית צד (כמו "כלים") ולא כ-route: `AppDialogFrame`
/// שמתחתיו מוותר על מעטפת ה-`Dialog`, והסגירה עוברת דרך [close].
class DialogPanelScope extends InheritedWidget {
  const DialogPanelScope({
    super.key,
    required this.close,
    required super.child,
  });

  final VoidCallback close;

  static DialogPanelScope? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<DialogPanelScope>();

  /// סגירה של מה שמציג את [context]: החלונית, או ה-route של הדיאלוג. נלכדת
  /// מראש, כדי שאפשר לקרוא לה גם אחרי `await`.
  static VoidCallback dismisserOf(BuildContext context) {
    final panel = maybeOf(context);
    if (panel != null) return panel.close;
    final navigator = Navigator.of(context);
    return () => navigator.pop();
  }

  @override
  bool updateShouldNotify(DialogPanelScope oldWidget) =>
      close != oldWidget.close;
}
