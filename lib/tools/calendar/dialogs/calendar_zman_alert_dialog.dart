import 'dart:math' show max, min;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_spinbox/flutter_spinbox.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';

class ZmanAlertDialogResult {
  final int minutesBefore;
  final bool cancelAlert;

  const ZmanAlertDialogResult({
    required this.minutesBefore,
    required this.cancelAlert,
  });
}

/// דיאלוג הגדרת התראה לזמן הלכתי
class ZmanAlertDialog extends StatefulWidget {
  final String zmanName;
  final String timeLabel;
  final int initialMinutesBefore;
  final bool isEnabled;

  const ZmanAlertDialog({
    super.key,
    required this.zmanName,
    required this.timeLabel,
    required this.initialMinutesBefore,
    required this.isEnabled,
  });

  @override
  State<ZmanAlertDialog> createState() => _ZmanAlertDialogState();
}

class _ZmanAlertDialogState extends State<ZmanAlertDialog> {
  late int hours;
  late int minutes;

  @override
  void initState() {
    super.initState();
    final total = widget.initialMinutesBefore;
    hours = total ~/ 60;
    minutes = total % 60;
  }

  int get totalMinutes => (hours * 60) + minutes;

  void _confirm() => Navigator.of(context).pop(
    ZmanAlertDialogResult(minutesBefore: totalMinutes, cancelAlert: false),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppDialogFrame(
      size: AppDialogSize.small,
      title: widget.zmanName,
      icon: FluentIcons.alert_24_regular,
      onConfirm: _confirm,
      actions: _actions(context),
      // סגנון הגוף של AlertDialog.
      child: DefaultTextStyle.merge(
        style:
            theme.dialogTheme.contentTextStyle ??
            theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'כמה זמן לפני זמן ${widget.zmanName} ברצונך לקבל התראה?',
            ),
            const SizedBox(height: AppTokens.spaceSM),
            Text(
              'הזמן: ${widget.timeLabel}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: AppTokens.spaceMD),
            Row(
              children: [
                // הדקות ראשונות — בצד ימין בעברית, השעות משמאלן
                Expanded(
                  // SpinBox needs value updates to keep its blur cache in sync.
                  child: StatefulBuilder(
                    builder: (context, setSpinBoxState) => SpinBox(
                      min: 0,
                      max: 59,
                      value: minutes.toDouble(),
                      emptyValue: 0,
                      decimals: 0,
                      step: 1,
                      decoration: const InputDecoration(labelText: 'דקות'),
                      onChanged: (v) =>
                          setSpinBoxState(() => minutes = v.toInt()),
                    ),
                  ),
                ),
                const SizedBox(width: AppTokens.spaceMD),
                Expanded(
                  child: StatefulBuilder(
                    builder: (context, setSpinBoxState) => SpinBox(
                      // שומרים ערך משוחזר גם מחוץ לטווח ברירת המחדל.
                      min: min(0, hours).toDouble(),
                      max: max(23, hours).toDouble(),
                      value: hours.toDouble(),
                      emptyValue: 0,
                      decimals: 0,
                      step: 1,
                      decoration: const InputDecoration(labelText: 'שעות'),
                      onChanged: (v) =>
                          setSpinBoxState(() => hours = v.toInt()),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _actions(BuildContext context) => [
    if (widget.isEnabled)
      ActionButton.neutral(
        errorText: true,
        text: 'בטל התראה',
        onPressed: () => Navigator.of(context).pop(
          const ZmanAlertDialogResult(minutesBefore: 0, cancelAlert: true),
        ),
      ),
    ActionButton.neutral(
      text: 'ביטול',
      onPressed: () => Navigator.of(context).pop(),
    ),
    ActionButton.recommended(
      text: widget.isEnabled ? 'עדכן' : 'הפעל',
      onPressed: _confirm,
    ),
  ];
}

/// עוזר להצגת הדיאלוג
Future<ZmanAlertDialogResult?> showZmanAlertDialog(
  BuildContext context, {
  required String zmanName,
  required String timeLabel,
  required int initialMinutesBefore,
  required bool isEnabled,
}) {
  return showDialogUntilTornDown<ZmanAlertDialogResult>(
    context: context,
    builder: (_) => ZmanAlertDialog(
      zmanName: zmanName,
      timeLabel: timeLabel,
      initialMinutesBefore: initialMinutesBefore,
      isEnabled: isEnabled,
    ),
  );
}
