import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:otzaria/settings/widgets/settings_card.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/dialogs/calendar_print_zmanim_picker.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_print_options.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/controls/segmented_control.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';

/// דיאלוג להגדרות ההדפסה של לוח השנה: תצוגה, טווח, אירועים וזמני יום.
class CalendarPrintDialog extends StatefulWidget {
  final CalendarView calendarView;
  final ShortcutActivator? closeShortcut;

  /// הזמנים שמופעלים בלוח (`CalendarState.enabledZmanim`): ברירת המחדל
  /// לרשימת הזמנים בהדפסת יום.
  final Set<String> enabledZmanim;

  const CalendarPrintDialog({
    super.key,
    required this.calendarView,
    this.closeShortcut,
    this.enabledZmanim = const {},
  });

  @override
  State<CalendarPrintDialog> createState() => _CalendarPrintDialogState();
}

class _CalendarPrintDialogState extends State<CalendarPrintDialog> {
  /// ברירת המחדל: התצוגה הנוכחית של הלוח.
  late CalendarPrintView _view = CalendarPrintView.fromCalendarView(
    widget.calendarView,
  );
  int _count = 1;
  bool _includeEvents = true;

  /// הבחירה השמורה מההדפסה הקודמת; מסומנת כשמדליקים את מתג זמני היום.
  /// בחירה ריקה אינה נחשבת: היא באה מחודש, שבו אין זמנים כברירת מחדל.
  final Set<String>? _savedZmanim = switch (CalendarPrintZmanimStore.load()) {
    final ids? when ids.isNotEmpty => ids,
    _ => null,
  };

  /// זמני היום שנבחרו להדפסה; `null` = המתג כבוי ולא מודפסים זמנים.
  Set<String>? _zmanim;

  bool get _supportsZmanim => _view != CalendarPrintView.year;

  bool get _selectionFits {
    final max = _view.maxZmanim;
    return !_supportsZmanim || max == null || (_zmanim?.length ?? 0) <= max;
  }

  Set<String> _defaultZmanim(CalendarPrintView view) =>
      _savedZmanim ?? view.defaultZmanim(widget.enabledZmanim);

  void _selectView(CalendarPrintView view) => setState(() {
    // בחירה שלא נגעו בה מתחלפת לברירת המחדל של התצוגה החדשה.
    if (setEquals(_zmanim, _defaultZmanim(_view))) {
      _zmanim = {..._defaultZmanim(view)};
    }
    _view = view;
    _count = _count.clamp(1, view.maxCount);
  });

  Future<void> _confirm() async {
    final route = ModalRoute.of(context);
    if (route?.isCurrent != true) return;

    final zmanim = _supportsZmanim ? _zmanim : null;
    final request = CalendarPrintRequest(
      view: _view,
      count: _count,
      includeEvents: _includeEvents,
      zmanim: zmanim ?? const {},
    );
    if (zmanim != null) await CalendarPrintZmanimStore.save(zmanim);
    if (mounted && route!.isCurrent) Navigator.of(context).pop(request);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final periodName = _view.singular;
    final periodNamePlural = _view.plural;
    final maxCount = _view.maxCount;

    Widget result = AppDialogFrame(
      size: AppDialogSize.medium,
      title: 'הגדרות הדפסה',
      icon: FluentIcons.print_24_regular,
      scrollable: true,
      onConfirm: _selectionFits ? _confirm : null,
      actions: [
        ActionButton.neutral(
          text: 'ביטול',
          onPressed: () => Navigator.of(context).pop(),
        ),
        ActionButton.recommended(
          text: 'הדפס',
          onPressed: _selectionFits ? _confirm : null,
        ),
      ],
      // סגנון הגוף של AlertDialog.
      child: DefaultTextStyle.merge(
        style:
            theme.dialogTheme.contentTextStyle ??
            theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('הדפס בתצוגת:'),
            const SizedBox(height: AppTokens.spaceSM),
            AppSegmentedControl<CalendarPrintView>(
              expandToFillWidth: true,
              options: [
                for (final view in CalendarPrintView.values)
                  SegmentOption(value: view, label: view.singular),
              ],
              currentValue: _view,
              onChanged: _selectView,
            ),
            const SizedBox(height: AppTokens.spaceMD),
            Text('בחר כמה $periodNamePlural להדפיס:'),
            const SizedBox(height: AppTokens.spaceSM),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTokens.spaceMD,
                vertical: AppTokens.spaceSM,
              ),
              decoration: BoxDecoration(
                color: AppSurfaces.card(context),
                borderRadius: AppTokens.borderRadiusAll,
                border: Border.all(color: cs.outlineVariant),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Slider(
                      autofocus: true,
                      value: _count.toDouble(),
                      min: 1,
                      max: maxCount.toDouble(),
                      divisions: maxCount - 1,
                      label: _count.toString(),
                      onChanged: (v) => setState(() => _count = v.round()),
                    ),
                  ),
                  const SizedBox(width: AppTokens.spaceSM),
                  // הערך הנבחר כתג קבוע ברוחבו: הטקסט משתנה בין "חודש" ל"חודשים".
                  Container(
                    constraints: const BoxConstraints(minWidth: 88),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppTokens.spaceMD,
                      vertical: AppTokens.spaceSM,
                    ),
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: AppTokens.borderRadiusAll,
                    ),
                    child: Text(
                      _count == 1
                          ? '$_count $periodName'
                          : '$_count $periodNamePlural',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: cs.onPrimaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppTokens.spaceSM),
            Row(
              children: [
                Icon(
                  FluentIcons.info_24_regular,
                  size: AppTokens.iconSM,
                  color: cs.onSurfaceVariant,
                ),
                const SizedBox(width: AppTokens.spaceSM),
                Expanded(
                  child: Text(
                    'טווח: ${_count == 1 ? periodName : '$_count $periodNamePlural'} החל מהתאריך הנוכחי',
                    style: TextStyle(
                      fontSize: AppTokens.fontSM,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppTokens.spaceMD),
            SettingsSwitchTile(
              icon: FluentIcons.calendar_24_regular,
              title: _includeEvents
                  ? 'מדפיס אירועים בלוח שנה'
                  : 'לא מדפיס אירועים בלוח שנה',
              value: _includeEvents,
              onChanged: (on) => setState(() => _includeEvents = on),
            ),
            if (_supportsZmanim)
              CalendarPrintZmanimPicker(
                view: _view,
                defaultSelection: _defaultZmanim(_view),
                selection: _zmanim,
                onChanged: (value) => setState(() => _zmanim = value),
              )
            else
              Padding(
                padding: const EdgeInsets.only(top: AppTokens.spaceSM),
                child: Text(
                  'דף שנה מציג את כל החודשים, ולכן בלי זמני יום.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
      ),
    );

    if (widget.closeShortcut != null) {
      result = CallbackShortcuts(
        bindings: {
          widget.closeShortcut!: () => Navigator.of(context).pop(),
        },
        child: result,
      );
    }

    return result;
  }
}

/// מציג את דיאלוג ההדפסה ומחזיר את בחירת המשתמש, או `null` בביטול.
Future<CalendarPrintRequest?> showCalendarPrintDialog({
  required BuildContext context,
  required CalendarView calendarView,
  ShortcutActivator? closeShortcut,
  Set<String> enabledZmanim = const {},
}) {
  return showDialogUntilTornDown<CalendarPrintRequest>(
    context: context,
    builder: (_) => CalendarPrintDialog(
      calendarView: calendarView,
      closeShortcut: closeShortcut,
      enabledZmanim: enabledZmanim,
    ),
  );
}
