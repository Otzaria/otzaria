import 'dart:async';

import 'package:flutter/material.dart';
import 'package:otzaria/core/windowing/dialog_owner.dart';
import 'package:otzaria/theme/app_surfaces.dart';

/// פותח דיאלוג (UIL-028) ומשלים `null` גם אם ה-Navigator פורק בזמן הפתיחה.
/// הדיאלוג יורש Theme חי כדי להתעדכן כאשר ערכת הנושא משתנה בעודו פתוח.
Future<T?> showDialogUntilTornDown<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color? barrierColor,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<T>(
    context: context,
    builder: builder,
    barrierDismissible: barrierDismissible,
    barrierColor:
        barrierColor ??
        DialogTheme.of(context).barrierColor ??
        Theme.of(context).dialogTheme.barrierColor ??
        AppSurfaces.scrim(Theme.of(context).colorScheme),
    traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
  );
  final result = navigator.push<T>(route);
  DialogOwner.reclaimWebViewKeyboard(navigator.context, route);
  return Future.any([result, route.completed]);
}
