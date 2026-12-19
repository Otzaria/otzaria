import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';

/// מצב פס הבקרה הצף ללכידת צילום מסך או הסרטת GIF לדיווח.
enum AppReportCaptureOverlayMode {
  screenshotReady,
  recording,
  processing,
}

/// פס בקרה צף הניתן לגרירה, המוצג מעל החלון בזמן ניווט לצילום או בזמן
/// הסרטת מסך. אינו חוסם אינטראקציה עם שאר התוכנה.
class AppReportRecordingOverlay extends StatefulWidget {
  const AppReportRecordingOverlay({
    super.key,
    required this.mode,
    required this.elapsed,
    required this.maxDuration,
    required this.onConfirm,
    required this.onCancel,
  });

  final AppReportCaptureOverlayMode mode;
  final Duration elapsed;
  final Duration maxDuration;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  @override
  State<AppReportRecordingOverlay> createState() =>
      _AppReportRecordingOverlayState();
}

class _AppReportRecordingOverlayState extends State<AppReportRecordingOverlay> {
  // מיקום יחסי בתוך החלון (left, top), מאותחל בפעם הראשונה לפי גודל החלון.
  Offset? _offset;

  static String _formatClock(Duration d) {
    final total = math.max(0, d.inSeconds);
    final minutes = (total ~/ 60).toString().padLeft(2, '0');
    final seconds = (total % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final busy = widget.mode == AppReportCaptureOverlayMode.processing;
    final isRecording = widget.mode == AppReportCaptureOverlayMode.recording;

    return LayoutBuilder(
      builder: (context, constraints) {
        final safeArea = MediaQuery.paddingOf(context);
        final maxW = math.max(240.0, constraints.maxWidth - 24);
        final cardMaxWidth = math.min(460.0, maxW);
        final defaultLeft = math.max(
          12.0,
          (constraints.maxWidth - cardMaxWidth) / 2,
        );
        final defaultTop = safeArea.top + 16.0;
        final current = _offset ?? Offset(defaultLeft, defaultTop);
        final clampedLeft = current.dx
            .clamp(
              12.0,
              math.max(12.0, constraints.maxWidth - cardMaxWidth - 12.0),
            )
            .toDouble();
        final minBottomMargin = cardMaxWidth < 380 ? 140.0 : 88.0;
        final clampedTop = current.dy
            .clamp(
              safeArea.top + 8.0,
              math.max(
                safeArea.top + 8.0,
                constraints.maxHeight - minBottomMargin,
              ),
            )
            .toDouble();

        return Stack(
          children: [
            Positioned.directional(
              textDirection: TextDirection.ltr,
              start: clampedLeft,
              top: clampedTop,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: cardMaxWidth),
                child: GestureDetector(
                  onPanUpdate: (details) {
                    setState(() {
                      _offset = Offset(
                        clampedLeft + details.delta.dx,
                        clampedTop + details.delta.dy,
                      );
                    });
                  },
                  child: Material(
                    key: const ValueKey('app-report-capture-overlay'),
                    elevation: AppTokens.elevation2,
                    color: colorScheme.surfaceContainerHigh,
                    shape: RoundedRectangleBorder(
                      borderRadius: AppTokens.borderRadiusAll,
                      side: BorderSide(
                        color: isRecording
                            ? colorScheme.error
                            : colorScheme.outlineVariant,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppTokens.spaceMD,
                        vertical: AppTokens.spaceSM,
                      ),
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: AppTokens.spaceSM,
                        runSpacing: AppTokens.spaceXS,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (busy)
                                const SizedBox.square(
                                  dimension: 16,
                                  child: LoadingIndicator(strokeWidth: 2),
                                )
                              else if (isRecording)
                                Icon(
                                  FluentIcons.record_24_filled,
                                  size: AppTokens.iconSM,
                                  color: colorScheme.error,
                                )
                              else
                                Icon(
                                  FluentIcons.screenshot_24_regular,
                                  size: AppTokens.iconSM,
                                  color: colorScheme.primary,
                                ),
                              const SizedBox(width: AppTokens.spaceSM),
                              Flexible(
                                child: Text(
                                  _statusText(context),
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ),
                            ],
                          ),
                          if (!busy)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ActionButton.ghost(
                                  key: const ValueKey(
                                    'app-report-capture-cancel',
                                  ),
                                  text: context.settingsText('ביטול'),
                                  onPressed: widget.onCancel,
                                ),
                                const SizedBox(width: AppTokens.spaceXS),
                                ActionButton.recommended(
                                  key: const ValueKey(
                                    'app-report-capture-confirm',
                                  ),
                                  text: context.settingsText(
                                    isRecording ? 'עצור וצרף' : 'צלם מסך',
                                  ),
                                  icon: isRecording
                                      ? FluentIcons.stop_24_regular
                                      : FluentIcons.camera_24_regular,
                                  onPressed: widget.onConfirm,
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  String _statusText(BuildContext context) {
    switch (widget.mode) {
      case AppReportCaptureOverlayMode.screenshotReady:
        return context.settingsText('נווטו למסך הרצוי ולחצו לצילום');
      case AppReportCaptureOverlayMode.recording:
        return context.settingsText(
          'מקליט מסך {elapsed} / {max}',
          args: {
            'elapsed': _formatClock(widget.elapsed),
            'max': _formatClock(widget.maxDuration),
          },
        );
      case AppReportCaptureOverlayMode.processing:
        return context.settingsText('מעבד את ההקלטה…');
    }
  }
}
