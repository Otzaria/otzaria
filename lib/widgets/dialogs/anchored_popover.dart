// lib/widgets/dialogs/anchored_popover.dart
// חלון מידע שצמוד לרכיב שפתח אותו (שורה ברשימה), במקום דיאלוג במרכז המסך.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_header.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';
import 'package:otzaria/widgets/misc/keyboard_dialog_navigation.dart';

/// פותח את [builder] בחלון צמוד ל-[anchor], ולא מכסה אותו כשיש מקום לצידו,
/// מתחתיו או מעליו. נסגר ב-X, ב-Escape ובלחיצה בחוץ, שלא מגיעה למה שמתחתיו.
Future<void> showAnchoredPopover({
  required BuildContext context,
  required BuildContext anchor,
  required String title,
  required IconData icon,
  required WidgetBuilder builder,
}) {
  final box = anchor.findRenderObject()! as RenderBox;
  final navigator = Navigator.of(context, rootNavigator: true).context;
  // ה-route נפרש בתוך SafeArea, ולכן הראשית שלו מוזזת מזו של ה-Navigator.
  final safeArea = MediaQuery.paddingOf(navigator);
  final anchorRect = MatrixUtils.transformRect(
    box.getTransformTo(navigator.findRenderObject()),
    Offset.zero & box.size,
  ).shift(-safeArea.topLeft);
  return showDialogUntilTornDown<void>(
    context: context,
    barrierColor: Colors.transparent,
    builder: (context) => CustomSingleChildLayout(
      delegate: AnchoredPopoverLayout(
        anchor: anchorRect,
        insets: MediaQuery.viewInsetsOf(context),
      ),
      child: _PopoverSurface(title: title, icon: icon, builder: builder),
    ),
  );
}

/// המיקום: לצד העוגן בצד המרווח, ואם אין שם רוחב מלא - מתחתיו או מעליו.
/// תמיד בתוך המסך.
class AnchoredPopoverLayout extends SingleChildLayoutDelegate {
  const AnchoredPopoverLayout({required this.anchor, required this.insets});

  static const double width = 420;
  static const double maxHeight = 480;

  /// כשאין ליד העוגן גם את זה (טלפון לרוחב), החלון מכסה חלק ממנו.
  static const double minAvailableHeight = 240;
  static const double _gap = AppTokens.spaceSM;

  final Rect anchor;

  /// המקלדת, שהחלון אינו נכנס אליה.
  final EdgeInsets insets;

  Rect _screen(Size size) =>
      insets.deflateRect(Offset.zero & size).deflate(_gap);

  bool _fitsBeside(Rect screen) =>
      math.max(anchor.left - screen.left, screen.right - anchor.right) >=
      width + _gap;

  bool _isBelow(Rect screen) =>
      screen.bottom - anchor.bottom >= anchor.top - screen.top;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final screen = _screen(constraints.biggest);
    final available = _fitsBeside(screen)
        ? screen.height
        : (_isBelow(screen)
                  ? screen.bottom - anchor.bottom
                  : anchor.top - screen.top) -
              _gap;
    return BoxConstraints.tightFor(
      width: math.max(0, math.min(width, screen.width)),
    ).copyWith(
      maxHeight: math.max(
        0,
        math.min(
          math.min(maxHeight, screen.height),
          math.max(minAvailableHeight, available),
        ),
      ),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final screen = _screen(size);
    double clampX(double x) => x.clamp(
      screen.left,
      math.max(screen.left, screen.right - childSize.width),
    );
    double clampY(double y) => y.clamp(
      screen.top,
      math.max(screen.top, screen.bottom - childSize.height),
    );
    if (_fitsBeside(screen)) {
      final onLeft = anchor.left - screen.left > screen.right - anchor.right;
      return Offset(
        onLeft ? anchor.left - _gap - childSize.width : anchor.right + _gap,
        clampY(anchor.top),
      );
    }
    return Offset(
      clampX(anchor.center.dx - childSize.width / 2),
      clampY(
        _isBelow(screen)
            ? anchor.bottom + _gap
            : anchor.top - _gap - childSize.height,
      ),
    );
  }

  @override
  bool shouldRelayout(AnchoredPopoverLayout oldDelegate) =>
      anchor != oldDelegate.anchor || insets != oldDelegate.insets;
}

class _PopoverSurface extends StatelessWidget {
  const _PopoverSurface({
    required this.title,
    required this.icon,
    required this.builder,
  });

  final String title;
  final IconData icon;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) => Semantics(
    scopesRoute: true,
    explicitChildNodes: true,
    namesRoute: true,
    label: title,
    child: Material(
      key: const ValueKey('anchored-popover'),
      color: AppSurfaces.cardDialogBackground(context),
      elevation: AppTokens.elevation2,
      shadowColor: AppShadows.color(Theme.of(context).colorScheme),
      shape: AppSurfaces.raisedShape(context),
      clipBehavior: Clip.antiAlias,
      child: DialogBodyKeyboardScroll(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppDialogHeader(
              icon: icon,
              title: title,
              titleMaxLines: 1,
              compact: true,
            ),
            Flexible(
              child: Padding(
                padding: const EdgeInsets.all(AppTokens.spaceMD),
                child: builder(context),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
