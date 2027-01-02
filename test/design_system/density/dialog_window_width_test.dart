// רוחב הדיאלוגים במצומצם לפי רוחב החלון: צרים בחלון צר, כמעט ללא שינוי בחלון
// בינוני, וכמו ברגיל מ-1200. דיאלוגים מייצגים מכל גודל, כולל אלה שיש להם
// פריסה משלהם, בלי גלישה, בלי תווית חתוכה ובלי יעד לחיצה קטן יותר.
import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/app_report/bloc/app_report_bloc.dart';
import 'package:otzaria/app_report/services/unclean_exit_detector.dart';
import 'package:otzaria/app_report/view/app_report_dialog.dart';
import 'package:otzaria/app_report/view/crash_prompt_dialog.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_editor_dialog.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_link_dialog.dart';
import 'package:otzaria/personal_notes/widgets/personal_notes_export_dialog.dart';
import 'package:otzaria/settings/dialogs/color_picker_dialog.dart';
import 'package:otzaria/settings/dialogs/safer_mode_password_dialog.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart'
    show CalendarType;
import 'package:otzaria/tools/calendar/widgets/calendar_date_picker_panel.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/controls/bar_button.dart';
import 'package:otzaria/widgets/controls/segmented_control.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/dialogs/app_dialogs.dart';
import 'package:otzaria/widgets/dialogs/input_dialog.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

import '../../app_report/app_report_test_fakes.dart';
import '../../reports/reporting_test_pump.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../responsive/responsive_harness.dart';

const _englishKey = 'en';

/// דיאלוג אחד: איך פותחים אותו, ומה הרוחב המזערי שלו כשיש לו חריג.
class _Case {
  const _Case(
    this.name,
    this.size,
    this.open, {
    this.minWidth,
    this.english = false,
    this.waitForForm,
    this.check,
  });

  final String name;
  final AppDialogSize size;
  final void Function(BuildContext context) open;
  final double? minWidth;
  final bool english;
  final Future<void> Function(WidgetTester tester)? waitForForm;
  final void Function(WidgetTester tester, ResponsiveRun run)? check;
}

AppReportBloc _reportBloc([CrashSignature? signature]) => AppReportBloc(
  trigger: signature == null
      ? AppReportTrigger.manual
      : AppReportTrigger.crashPrompt,
  signature: signature,
  service: FakeAppReportService(),
  collector: FakeAppReportCollector(),
  redactor: AppReportRedactor(environment: const {}),
  appVersion: '0.9.98',
);

const _signature = CrashSignature(
  exceptionType: 'StateError',
  frames: ['main.dart'],
);

void _openReport(BuildContext context) =>
    showAppReportDialog(context, createBloc: _reportBloc);

void _openCrash(BuildContext context) => showCrashPromptDialog(
  context,
  candidate: CrashCandidate(
    previousSession: SessionLock(
      pid: 1,
      version: '0.9.97',
      startedAt: DateTime.utc(2026, 9, 16),
    ),
    entries: const [],
    signature: _signature,
    hasStartupStall: false,
    hasMinidump: false,
  ),
  saveMode: (_) async {},
  createBloc: () => _reportBloc(_signature),
);

void _show(BuildContext context, Widget dialog) =>
    showDialog<void>(context: context, builder: (_) => dialog);

/// 7 עמודות ימים של 40 והריפוד הצר של הדיאלוג.
const double _datePickerMin = 7 * 40 + 2 * 16;

/// 13 כלי העיצוב בשורה אחת: העורך נשאר ברוחב הרגיל.
const double _noteEditorMin = 560;

final _cases = <_Case>[
  _Case(
    'אישור',
    AppDialogSize.small,
    (context) => showTwoActionsDialog(
      context: context,
      title: 'קביעת מצב ברירת המחדל',
      content: 'כל חיפוש חדש ייפתח מעכשיו במצב "מקורב".',
      cancelText: 'ביטול',
      confirmText: 'קבע כברירת מחדל',
    ),
  ),
  _Case(
    'קלט',
    AppDialogSize.small,
    (context) => showInputDialog(
      context: context,
      title: 'שינוי שם',
      labelText: 'שם התיקייה',
    ),
  ),
  _Case(
    'בחירת צבע',
    AppDialogSize.small,
    (context) => tapColorPicker(context),
  ),
  _Case(
    'סיסמה',
    AppDialogSize.small,
    (context) => _show(
      context,
      SaferModePasswordDialog(onVerify: (_) async => false),
    ),
  ),
  _Case(
    'בחירת תאריך',
    AppDialogSize.small,
    (context) => showCalendarDatePickerDialog(
      context: context,
      initialDate: DateTime(2026, 12, 24),
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
      calendarType: CalendarType.gregorian,
    ),
    minWidth: _datePickerMin,
    check: (tester, run) {
      final day = find.ancestor(
        of: find.text('15'),
        matching: find.byType(Expanded),
      );
      if (tester.getSize(day.first).width < 40) {
        run.add(const ResponsiveIssue('tap-target', 'יום בלוח צר מ-40'));
      }
    },
  ),
  _Case(
    'ייצוא הערות',
    AppDialogSize.medium,
    (context) => _show(context, const PersonalNotesExportDialog(allNotes: [])),
  ),
  _Case(
    'קישור בהערה',
    AppDialogSize.medium,
    (context) => _show(
      context,
      const PersonalNoteLinkDialog(notes: [], bookId: 'ספר'),
    ),
  ),
  _Case(
    'עורך הערה',
    AppDialogSize.medium,
    (context) => _show(
      context,
      const PersonalNoteEditorDialog(
        initialContent: 'שלום',
        title: 'עריכת הערה',
      ),
    ),
    minWidth: _noteEditorMin,
    check: (tester, run) {
      // בטקסט רגיל כל הכלים בשורה, בלי "עוד" (q12 Q6).
      final more = find.byWidgetPredicate(
        (w) => w is BarButton && w.tooltip == 'עוד פעולות',
      );
      if (more.hitTestable().evaluate().isNotEmpty) {
        run.add(const ResponsiveIssue('not-visible', 'כלים עברו ל"עוד"'));
      }
    },
  ),
  const _Case(
    'קריסה',
    AppDialogSize.medium,
    _openCrash,
    waitForForm: waitForCrashReportForm,
  ),
  const _Case(
    'קריסה, אנגלית',
    AppDialogSize.medium,
    _openCrash,
    english: true,
    waitForForm: waitForCrashReportForm,
  ),
  const _Case(
    'דיווח על תקלה',
    AppDialogSize.large,
    _openReport,
    waitForForm: waitForAppReportForm,
  ),
  const _Case(
    'דיווח על תקלה, אנגלית',
    AppDialogSize.large,
    _openReport,
    english: true,
    waitForForm: waitForAppReportForm,
  ),
  _Case(
    'טופס גדול',
    AppDialogSize.large,
    (context) => _show(
      context,
      AppDialogFrame(
        title: 'טופס',
        icon: FluentIcons.settings_24_regular,
        size: AppDialogSize.large,
        actions: [ActionButton.recommended(text: 'שמור', onPressed: () {})],
        child: const TextField(decoration: InputDecoration(labelText: 'שדה')),
      ),
    ),
  ),
];

/// בוחר הצבע נפתח רק מהאריח שלו.
void tapColorPicker(BuildContext context) => _show(
  context,
  Dialog(
    child: ColorPickerTile(
      currentColor: Colors.brown,
      defaultColor: Colors.brown,
      onChanged: (_) {},
    ),
  ),
);

/// הרוחב הצפוי: 0.75 מתחת ל-840, עולה בקו ישר עד 1 ב-1200, גדל עם הטקסט, עם
/// הרצפה של הדיאלוג, ולא מעבר לחלון.
double _expectedWidth(_Case c, ResponsiveViewport v) {
  final regular = c.size.width!;
  final factor = !v.compact || v.width >= 1200
      ? 1.0
      : v.width < 840
      ? 0.75
      : 0.75 + 0.25 * (v.width - 840) / (1200 - 840);
  final scaled = (regular * math.min(1, factor * v.textScale)).roundToDouble();
  final width = factor == 1
      ? regular
      : math.min(regular, math.max(scaled, c.minWidth ?? 0));
  return math.min(width, v.width - 2 * AppDialogSize.inset.left);
}

const _viewports = [
  ResponsiveViewport(640, 700, compact: true),
  ResponsiveViewport(700, 700, compact: true, textScale: 1.3),
  ResponsiveViewport(800, 700, compact: true),
  ResponsiveViewport(800, 700, compact: true, textScale: 2),
  ResponsiveViewport(1000, 700, compact: true),
  ResponsiveViewport(1000, 700, compact: true, textScale: 1.3),
  ResponsiveViewport(1280, 700, compact: true),
  ResponsiveViewport(800, 700),
];

void main() {
  setUpAll(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  for (final c in _cases) {
    testResponsive(
      'רוחב לפי החלון: ${c.name}',
      viewports: _viewports,
      build: (_) => Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => c.open(context),
            child: const Text('פתח'),
          ),
        ),
      ),
      act: (tester, run) async {
        await Settings.setValue<String>(
          SettingsRepository.keySettingsLanguage,
          c.english ? _englishKey : 'he',
        );
        await tester.tap(find.text('פתח'));
        if (c.waitForForm case final wait?) {
          await wait(tester);
        } else {
          await tester.pumpAndSettle();
        }
        if (find.byType(ColorPickerTile).evaluate().isNotEmpty) {
          await tester.tap(find.byType(ActionButton));
          await tester.pumpAndSettle();
        }
      },
      verify: (tester, run) async {
        final frame = find.byType(AppDialogFrame).last;
        final surface = find.descendant(
          of: find.descendant(of: frame, matching: find.byType(Dialog)),
          matching: find.byType(Material),
        );
        final width = tester.getSize(surface.first).width;
        final expected = _expectedWidth(c, run.viewport);
        if ((width - expected).abs() > 0.5) {
          run.add(ResponsiveIssue('width', 'רוחב $width, נדרש $expected'));
        }
        expectInsideViewport(tester, run, surface, name: 'הדיאלוג');
        // כל תווית של בורר, כפתור ולוח מוצגת במלואה.
        for (final part in [AppSegmentedControl, ActionButton]) {
          for (final e
              in find
                  .descendant(
                    of: frame,
                    matching: find.byWidgetPredicate(
                      (w) =>
                          w.runtimeType == part ||
                          (part == AppSegmentedControl &&
                              w is AppSegmentedControl),
                    ),
                  )
                  .evaluate()) {
            expectNoClippedText(
              tester,
              run,
              within: find.byWidget(e.widget),
            );
          }
        }
        if (run.viewport.compact && run.viewport.textScale == 1) {
          c.check?.call(tester, run);
        }
        await Settings.setValue<String>(
          SettingsRepository.keySettingsLanguage,
          'he',
        );
      },
    );
  }
}
