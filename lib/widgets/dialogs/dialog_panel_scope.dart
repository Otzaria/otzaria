import 'package:flutter/widgets.dart';

/// מציג דיאלוג כתוכן של חלונית צד (כמו "כלים") ולא כ-route: `AppDialogFrame`
/// שמתחתיו מוותר על מעטפת ה-`Dialog`, והסגירה עוברת דרך [close].
class DialogPanelScope extends InheritedWidget {
  const DialogPanelScope({
    super.key,
    required this.close,
    required super.child,
    this.headerClose,
    this.showClose = true,
    this.compactList = false,
    this.shrinkToContent = false,
    this.headerActions = const [],
  });

  /// סגירה אחרי שהמשתמש בחר פריט (בחלונית נעוצה — לא עושה דבר).
  final VoidCallback close;

  /// כפתור ה-X של הכותרת; ברירת המחדל [close].
  final VoidCallback? headerClose;
  final bool showClose;

  /// רשימה צפופה של שורות, כמו בתפריט ההיסטוריה של דפדפן.
  final bool compactList;

  /// הגובה נקבע לפי התוכן (חלונית צפה), ולא ממלא את המקום.
  final bool shrinkToContent;

  /// כפתורים של המארח בכותרת (נעיצה), אחרי כפתורי התוכן.
  final List<Widget> headerActions;

  static DialogPanelScope? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<DialogPanelScope>();

  static bool isCompactList(BuildContext context) =>
      maybeOf(context)?.compactList ?? false;

  static bool isShrinkToContent(BuildContext context) =>
      maybeOf(context)?.shrinkToContent ?? false;

  /// סוגר אחרי פתיחת פריט, אם [context] מוצג בחלונית או בדיאלוג.
  static void dismissIfShown(BuildContext context) {
    final panel = maybeOf(context);
    if (panel != null) {
      panel.close();
    } else if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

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
      close != oldWidget.close ||
      showClose != oldWidget.showClose ||
      compactList != oldWidget.compactList ||
      shrinkToContent != oldWidget.shrinkToContent ||
      headerActions != oldWidget.headerActions;
}
