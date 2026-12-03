import 'dart:async';

import 'package:flutter/material.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/widgets/dialogs/app_dialogs.dart';

/// דיאלוג אישור יחיד שחי רק כל עוד מופע התוסף שפתח אותו חי.
class PluginConfirmationDialog {
  DialogRoute<bool>? _route;
  bool _disposed = false;

  Future<bool> show({
    required BuildContext context,
    required String title,
    required String content,
    Widget? footer,
    bool Function()? onConfirm,
  }) async {
    if (_disposed) return false;
    final direction = Directionality.of(context);
    return showCustom(
      context: context,
      builder: (_) => Directionality(
        textDirection: direction,
        child: footer == null
            ? AppDialog.twoActions(title: title, content: content)
            : AppDialog.twoActions(
                title: title,
                size: AppDialogSize.medium,
                onConfirm: onConfirm,
                customContent: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(content),
                      const SizedBox(height: 16),
                      footer,
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  /// מציג דיאלוג מותאם יחיד שקשור למחזור החיים של מופע התוסף (למשל אימות
  /// מצב סייפר). קריאה מקבילה נדחית ב-`error.conflict`, וסגירת ה-host מסירה אותו.
  Future<bool> showCustom({
    required BuildContext context,
    required WidgetBuilder builder,
  }) async {
    if (_disposed) return false;
    if (_route != null) {
      throw Exception('error.conflict: כבר פתוח דיאלוג אישור של מופע התוסף.');
    }
    final navigator = Navigator.maybeOf(context, rootNavigator: true);
    if (navigator == null) return false;
    final route = DialogRoute<bool>(
      context: context,
      barrierColor:
          DialogTheme.of(context).barrierColor ??
          Theme.of(context).dialogTheme.barrierColor ??
          AppSurfaces.scrim(Theme.of(context).colorScheme),
      traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
      builder: builder,
    );
    _route = route;
    try {
      // השמדת החלון משלימה את completed גם כשה-Future של push נשאר ממתין.
      return await Future.any<bool?>([
            navigator.push(route),
            route.completed,
          ]) ==
          true;
    } finally {
      if (identical(_route, route)) _route = null;
    }
  }

  void dispose() {
    _disposed = true;
    dismiss();
  }

  /// מסיים את האישור של הדף היוצא ומאפשר לדף הבא להציג אישור משלו.
  void dismiss() {
    final route = _route;
    if (route == null) return;
    _route = null;
    // הסרת route בזמן dispose של ה-host תיגע ב-Navigator כשהעץ נעול.
    scheduleMicrotask(() {
      final navigator = route.navigator;
      if (route.isActive && navigator != null && navigator.mounted) {
        navigator.removeRoute(route, false);
      }
    });
  }
}
