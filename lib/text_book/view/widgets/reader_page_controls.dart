import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/misc/progressive_scrolling.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

/// דפדוף מיידי במסכי מגע, מחוץ לתוכן כדי להשאיר את מחוות הבחירה והקישורים.
class ReaderPageControls extends StatelessWidget {
  const ReaderPageControls({
    super.key,
    required this.scrollController,
    required this.child,
    this.onNavigationStart,
  });

  final ItemScrollController scrollController;
  final VoidCallback? onNavigationStart;
  final Widget child;

  void _turn({required bool forward}) {
    final scroll = scrollController.scrollController;
    if (scroll == null ||
        scroll.positions.length != 1 ||
        !scroll.position.hasContentDimensions) {
      return;
    }
    final position = scroll.position;
    final target = pageScrollTarget(position, forward: forward);
    if (target == position.pixels) return;
    onNavigationStart?.call();
    scrollController.listController?.cancelPositioning();
    position.jumpTo(target);
  }

  @override
  Widget build(BuildContext context) {
    if (!DeviceChrome.isMobile) return child;
    return LayoutBuilder(
      builder: (context, _) => Column(
        children: [
          Expanded(child: child),
          // Scaffold מסיר viewInsets מהגוף; שינוי גובה מפעיל כאן פריסה מחדש.
          if (MediaQuery.viewInsetsOf(context).bottom == 0 &&
              View.of(context).viewInsets.bottom == 0)
            SafeArea(
              top: false,
              child: ChromeDirectionality(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    AppIconButton(
                      icon: const Icon(FluentIcons.arrow_up_24_regular),
                      tooltip: context.settingsText('המסך הקודם'),
                      tapTargetSize: MaterialTapTargetSize.padded,
                      onPressed: () => _turn(forward: false),
                    ),
                    AppIconButton(
                      icon: const Icon(FluentIcons.arrow_down_24_regular),
                      tooltip: context.settingsText('המסך הבא'),
                      tapTargetSize: MaterialTapTargetSize.padded,
                      onPressed: () => _turn(forward: true),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
