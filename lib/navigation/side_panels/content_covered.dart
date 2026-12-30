import 'package:flutter/widgets.dart';
import 'package:otzaria/navigation/side_panels/side_panels_controller.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_controller.dart';

/// מקום שכבר תלוי במצב ה-Route (מסך הקריאה). [isContentCovered] שואל דרכו, כדי
/// שלא כל ספר פתוח יירשם כתלוי: אחרת כל דיאלוג שנפתח או נסגר בונה מחדש את
/// כל הספרים, גם בטאבי הרקע (#8418).
class RouteStatusAnchor extends InheritedWidget {
  const RouteStatusAnchor({
    super.key,
    required this.routeContext,
    required super.child,
  });

  /// context שתלוי ב-[ModalRoute.isCurrentOf] בכל מקרה.
  final BuildContext routeContext;

  @override
  bool updateShouldNotify(RouteStatusAnchor oldWidget) => false;
}

/// [ModalRoute.isCurrentOf] בלי לרשום את [context] כתלוי: בתוך מסך הקריאה
/// שואלים דרך [RouteStatusAnchor].
bool? isRouteCurrent(BuildContext context) => ModalRoute.isCurrentOf(
  context.getInheritedWidgetOfExactType<RouteStatusAnchor>()?.routeContext ??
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
