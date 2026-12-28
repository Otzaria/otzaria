import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/app_report/bloc/app_report_bloc.dart';
import 'package:otzaria/app_report/view/app_report_dialog.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_editor.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_editor_dialog.dart';
import 'package:otzaria/settings/dialogs/books_list_dialog.dart';
import 'package:otzaria/settings/dialogs/hidden_books_picker_dialog.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/dialogs/calendar_event_dialog.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_header.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

import '../../app_report/app_report_test_fakes.dart';
import '../../reports/reporting_test_pump.dart';
import '../../test_helpers/memory_cache_provider.dart';
import 'density_harness.dart';

/// דיאלוגים שמעבירים ל-AppDialogFrame ריפוד משלהם: הגוף מיושר לכותרת בשתי
/// הצפיפויות (24 ברגיל, 16 במצומצם). ליקוי 6 בביקורת A1 של #8046.
void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  double badgeRight(WidgetTester tester) =>
      tester.getRect(find.byType(AppDialogIconBadge)).right;

  Future<void> open(
    WidgetTester tester,
    bool compact,
    void Function(BuildContext context) show, {
    Size size = const Size(1024, 700),
  }) async {
    await DensityHost(tester, size: size, compact: compact).pump(
      Builder(
        builder: (context) => TextButton(
          onPressed: () => show(context),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
  }

  for (final compact in [false, true]) {
    final mode = compact ? 'מצומצם' : 'רגיל';

    testWidgets('רשימת הספרים ($mode)', (tester) async {
      await open(
        tester,
        compact,
        (context) => showBooksListDialog(
          context: context,
          books: [TextBook(title: 'תניא')],
        ),
      );
      await tester.pumpAndSettle();
      final field = tester.getRect(find.byType(OtzariaSearchField));
      expect(field.right, badgeRight(tester));
    });

    testWidgets('בורר הספרים להסתרה ($mode)', (tester) async {
      await open(
        tester,
        compact,
        (context) => showHiddenBooksPickerDialog(
          context: context,
          library: Library(categories: []),
          hidden: HiddenLibrarySelection(
            bookKeys: const {},
            categoryPaths: const {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final field = tester.getRect(find.byType(OtzariaSearchField));
      expect(field.right, badgeRight(tester));
    });

    for (final height in [700.0, 420.0]) {
      testWidgets('עורך ההערה, חלון בגובה $height ($mode)', (tester) async {
        await open(
          tester,
          compact,
          size: Size(1024, height),
          (context) => showDialog<void>(
            context: context,
            builder: (_) => const PersonalNoteEditorDialog(),
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        final body = tester.getRect(find.byType(PersonalNoteEditorBody));
        expect(body.right, badgeRight(tester));
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 1));
      });
    }

    testWidgets('דיווח על תקלה ($mode)', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigatorKey,
          theme: DensityHost.theme(compact: compact),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showAppReportDialog(
                  context,
                  createBloc: () => AppReportBloc(
                    trigger: AppReportTrigger.manual,
                    service: FakeAppReportService(),
                    collector: FakeAppReportCollector(),
                    redactor: AppReportRedactor(environment: const {}),
                    appVersion: '0.9.98',
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await waitForAppReportForm(tester);
      final title = find.byKey(const ValueKey('app-report-title'));
      // הדיאלוג נפתח כאן ב-LTR (שפת ההגדרות בבדיקה), ולכן משווים את צד שמאל.
      expect(
        tester.getRect(title).left,
        tester.getRect(find.byType(AppDialogIconBadge)).left,
      );
    });

    testWidgets('אירוע בלוח השנה: השדות מיושרים לשורות הכרטיס ($mode)', (
      tester,
    ) async {
      await open(
        tester,
        compact,
        (context) => showCalendarEventDialog(
          context: context,
          state: CalendarState.initial(),
        ),
      );
      await tester.pumpAndSettle();
      final field = tester.getRect(find.byType(RtlTextField).first);
      final row = tester.getRect(
        find
            .ancestor(
              of: find.byIcon(FluentIcons.color_24_regular).first,
              matching: find.byType(ListTile),
            )
            .first,
      );
      final icon = tester.getRect(
        find.byIcon(FluentIcons.color_24_regular).first,
      );
      expect(row.right - field.right, compact ? 12 : 16);
      expect(field.right, icon.right);
    });
  }
}
