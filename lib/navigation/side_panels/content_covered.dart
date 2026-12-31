import 'package:flutter/widgets.dart';
import 'package:otzaria/navigation/side_panels/side_panels_controller.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_controller.dart';

/// המקום היחיד במסך שנרשם כתלוי במצב ה-Route. כשדיאלוג או תפריט נפתח או
/// נסגר נבנה מחדש רק הוא, ולא [child]: אחרת כל המסך, כולל כל ספר פתוח וכל
/// טאב ברקע, נבנה מחדש (#8418). [isContentCovered] בתוך [child] שואל דרכו.
class RouteStatusScope extends StatefulWidget {
  const RouteStatusScope({super.key, this.onChanged, required this.child});

  /// נקרא עם `isCurrent` בבנייה הראשונה ובכל שינוי שלו.
  final ValueChanged<bool>? onChanged;
  final Widget child;

  @override
  State<RouteStatusScope> createState() => _RouteStatusScopeState();
}

class _RouteStatusScopeState extends State<RouteStatusScope> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    widget.onChanged?.call(ModalRoute.isCurrentOf(context) ?? true);
  }

  @override
  Widget build(BuildContext context) =>
      _RouteStatusAnchor(routeContext: context, child: widget.child);
}

class _RouteStatusAnchor extends InheritedWidget {
  const _RouteStatusAnchor({required this.routeContext, required super.child});

  /// context שתלוי ב-[ModalRoute.isCurrentOf] בכל מקרה.
  final BuildContext routeContext;

  @override
  bool updateShouldNotify(_RouteStatusAnchor oldWidget) => false;
}

/// [ModalRoute.isCurrentOf] בלי לרשום את [context] כתלוי: בתוך
/// [RouteStatusScope] שואלים דרכו.
bool? isRouteCurrent(BuildContext context) => ModalRoute.isCurrentOf(
  context.getInheritedWidgetOfExactType<_RouteStatusAnchor>()?.routeContext ??
      context,
);

/// האם משהו פתוח מעל הספר: דיאלוג, חלונית מסרגל הניווט או תפריט כותרת צף.
/// מיקוד יזום של תוכן הספר היה חוטף ממנו את המקלדת. החלונית והתפריט אינם
/// Route, ולכן בדיקת `isCurrent` לבדה אינה רואה אותם.
bool isContentCovered(BuildContext context) {
  if (isRouteCurrent(context) == false) return true;
  if (SidePanelsController.of(context).isOpen) return true;
  final flyouts = TitleBarFlyoutController.of(context);
  return flyouts.flyout != null && !flyouts.isDocked;
}
