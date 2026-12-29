import 'package:flutter/material.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/navigation/side_panels/side_panel_host.dart';
import 'package:otzaria/navigation/side_panels/side_panels_controller.dart';

/// הבקר של החלון שהבדיקה רצה בו.
SidePanelsController get testSidePanels =>
    SidePanelsController.forWindow(AppWindowKeys.current);

/// סוגר חלונית שנשארה פתוחה מבדיקה קודמת: הבקר חי לכל אורך התהליך.
void resetTestSidePanels() => testSidePanels
  ..beforeOpen = null
  ..close();

/// אזור תוכן עם [SidePanelHost] מעליו, כמו במסך הראשי.
class SidePanelTestArea extends StatelessWidget {
  const SidePanelTestArea({super.key, this.child = const SizedBox.expand()});

  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Stack(
      children: [
        Positioned.fill(child: child),
        SidePanelHost(controller: SidePanelsController.of(context)),
      ],
    ),
  );
}

/// מציג את [child] כתוכן של החלונית הפתוחה, ומסיר אותו כשהיא נסגרת. לתוכן
/// שהבדיקה בונה בעצמה, ולא דרך [SidePanelHost].
class SidePanelTestSurface extends StatelessWidget {
  const SidePanelTestSurface({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final controller = SidePanelsController.of(context);
    return Scaffold(
      body: Align(
        alignment: AlignmentDirectional.centerStart,
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) => controller.isOpen
              ? SidePanelScope(
                  controller: controller,
                  session: controller.session,
                  child: SizedBox(width: SidePanelHost.width, child: child),
                )
              : const SizedBox.shrink(),
        ),
      ),
    );
  }
}
