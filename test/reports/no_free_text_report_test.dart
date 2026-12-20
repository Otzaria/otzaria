import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/reports/view_scope.dart';
import 'package:otzaria/search/library_line_source.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/text_book/view/error_report_dialog.dart';
import 'package:otzaria/text_book/view/text_correction_editor.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/controls/segmented_control.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

import '../helpers/report_source_library.dart';
import '../support/fake_line_source_engine.dart';
import '../test_helpers/memory_cache_provider.dart';

/// דיווח על טעות בספר נשלח רק כהצעת תיקון מובנית, בכל ספר.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// ממתין ל-I/O של פתיחת הדיווח עד שמופיע הטופס או ההודעה, ולא מספר צעדים
  /// קבוע (בעומס הקריאה מהמסד מתארכת).
  Future<void> waitForReportOutcome(
    WidgetTester tester,
    BuildContext context,
  ) async {
    final message = find.text(
      UiSnack.normalizeFinalPeriod(
        reportText(context, ReportMessages.correctionUnavailable),
      ),
    );
    for (var i = 0; i < 500; i++) {
      if (message.evaluate().isNotEmpty ||
          find.byType(RegularReportTab).evaluate().isNotEmpty) {
        return;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, false);
    await Settings.setValue<String>(
      SettingsRepository.keyErrorReportSenderEmail,
      'reader@example.com',
    );
  });

  Widget tab({
    bool isSefariaSource = false,
    TextCorrection? template,
    bool sourceChanged = false,
  }) => MaterialApp(
    home: Scaffold(
      body: RegularReportTab(
        selectedText: 'לבדיקה',
        fontSize: 18,
        directReportTargetLabel: isSefariaSource ? 'ספריא' : 'אוצריא',
        isSefariaSource: isSefariaSource,
        correctionTemplate: template,
        sourceChanged: sourceChanged,
        onActionSelected: (_, _) {},
        onCancel: () {},
      ),
    ),
  );

  VoidCallback? sendButton(WidgetTester tester, String target) => tester
      .widget<ActionButton>(
        find.widgetWithText(ActionButton, 'שלח ישירות ל$target'),
      )
      .onPressed;

  testWidgets('ספר שאינו מספריא: אין אפשרות "דיווח חופשי"', (tester) async {
    await tester.pumpWidget(
      tab(template: buildCorrectionTemplate('שורה לבדיקה', 'לבדיקה')),
    );
    await tester.pumpAndSettle();

    expect(find.byType(TextCorrectionEditor), findsOneWidget);
    expect(find.byType(AppSegmentedControl<Object?>), findsNothing);
    expect(find.textContaining('דיווח חופשי'), findsNothing);
  });

  testWidgets('ספריא, שורה ארוכה מהתקרה: אין דיווח חופשי ואין שליחה', (
    tester,
  ) async {
    final longLine = '${'א' * TextCorrection.maxTextLength} לבדיקה';
    await tester.pumpWidget(
      tab(
        isSefariaSource: true,
        template: buildCorrectionTemplate(longLine, 'לבדיקה'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('report-details-field')),
      'פירוט',
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('דיווח חופשי'), findsNothing);
    expect(sendButton(tester, 'ספריא'), isNull);
  });

  testWidgets('טיוטה שמקור הספר השתנה מאז שמירתה: לא מפנה לדיווח חופשי', (
    tester,
  ) async {
    await tester.pumpWidget(
      tab(
        template: buildCorrectionTemplate('שורה לבדיקה', 'לבדיקה'),
        sourceChanged: true,
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('report-details-field')),
      'פירוט',
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('דיווח חופשי'), findsNothing);
    expect(sendButton(tester, 'אוצריא'), isNull);
  });

  testWidgets('טיוטה ישנה בלי הצעת תיקון: פירוט לבדו אינו מאפשר שליחה', (
    tester,
  ) async {
    await tester.pumpWidget(tab());
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('report-details-field')),
      'פירוט הטעות',
    );
    await tester.pumpAndSettle();

    expect(sendButton(tester, 'אוצריא'), isNull);
    expect(
      find.text(ReportMessages.correctionUnavailableForDraft),
      findsOneWidget,
    );
  });

  test('הודעות העורך אינן מפנות לדיווח חופשי', () {
    for (final message in [
      ReportMessages.proposalIdentical,
      ReportMessages.originalTooLong(TextCorrection.maxTextLength),
      ReportMessages.invalidCharacters,
    ]) {
      expect(message, isNot(contains('דיווח חופשי')), reason: message);
    }
  });

  /// פותח דיווח כמו מהתפריט וממתין ל-I/O; מחזיר את ה-context של המסך.
  Future<BuildContext> report(
    WidgetTester tester, {
    required TextBook book,
    String? reportNote,
    String text = 'לבדיקה',
    String line = 'שורה לבדיקה',
  }) async {
    // תור מקור השורות הגלובלי נתקע כשפתיחת user_books.db רצה בזמן המדומה,
    // ואז סגירת המסד בניקוי של useReportSourceLibrary לא חוזרת.
    addTearDown(
      () => LibraryLineSource.debugReset(engine: FakeLineSourceEngine()),
    );
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: Scaffold(
          body: Builder(
            builder: (ctx) {
              context = ctx;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    // בלי await: כשהטופס נפתח, ה-Future מסתיים רק בסגירתו.
    unawaited(
      ErrorReportHelper.showErrorReportDialog(
        context: context,
        selectedText: text,
        state: null,
        fontSize: 18,
        bookTitle: book.title,
        savedSelectedIndex: 0,
        reportContent: [line],
        reportBook: book,
        reportNote: reportNote,
      ),
    );
    await waitForReportOutcome(tester, context);
    return context;
  }

  testWidgets('ספריא ממקדת בחירה יחידה שניתנת לאימות בלי טווח חי', (
    tester,
  ) async {
    const line = 'לפני <b>לבדיקה</b> אחרי';
    final book = await useReportSourceLibrary(tester, const [
      line,
    ], sourceName: 'SefariaToOtzaria');
    await report(tester, book: book, line: line);

    final dialog = tester.widget<TabbedReportDialog>(
      find.byType(TabbedReportDialog),
    );
    final editor = tester.widget<TextCorrectionEditor>(
      find.byType(TextCorrectionEditor),
    );
    expect(dialog.isSefariaSource, isTrue);
    expect(editor.original.originalLine, line);
    expect(editor.original.target, 'לבדיקה');
    final start = line.indexOf('לבדיקה');
    expect(editor.original.toApiPayload()['selection_offset'], {
      'unit': 'utf16_code_units',
      'start': start,
      'end': start + 'לבדיקה'.length,
    });
  });

  for (final (scenario, line) in const [
    ('מילה חוזרת', 'פעם לבדיקה ועוד לבדיקה בסוף'),
    ('בחירה חוצה תגית', 'לפני לב<b>די</b>קה אחרי'),
  ]) {
    testWidgets('ספריא פותחת את עורך השורה ללא טווח בחירה מאומת — $scenario', (
      tester,
    ) async {
      final book = await useReportSourceLibrary(tester, [
        line,
      ], sourceName: 'SefariaToOtzaria');
      await report(tester, book: book, line: line);
      final editor = tester.widget<TextCorrectionEditor>(
        find.byType(TextCorrectionEditor),
      );
      expect(editor.original.originalLine, line);
      expect(editor.original.hasSelection, isFalse);
    });
  }

  const selfEdit = 'לחץ כאן על מנת לתקן את הספר בעצמך';

  testWidgets('הערת שוליים בספר מדיקטה: מוצע תיקון עצמי באתר', (tester) async {
    final book = await useReportSourceLibrary(tester, const [
      'שורה לבדיקה',
    ], sourceName: 'Dicta');
    final context = await report(
      tester,
      book: book,
      reportNote: 'הערה: לבדיקה',
    );

    expect(find.byType(RegularReportTab), findsNothing);
    expect(find.text(reportText(context, selfEdit)), findsOneWidget);
    UiSnack.hide();
    await tester.pumpAndSettle();
  });

  testWidgets('הערת שוליים בספר שאינו מדיקטה: הודעה בלבד, בלי טופס', (
    tester,
  ) async {
    final book = await useReportSourceLibrary(tester, const ['שורה לבדיקה']);
    final context = await report(
      tester,
      book: book,
      reportNote: 'הערה: לבדיקה',
    );

    expect(find.byType(RegularReportTab), findsNothing);
    expect(find.text(reportText(context, selfEdit)), findsNothing);
    expect(
      find.text(
        UiSnack.normalizeFinalPeriod(
          reportText(context, ReportMessages.correctionUnavailable),
        ),
      ),
      findsOneWidget,
    );
    UiSnack.hide();
    await tester.pumpAndSettle();
  });

  testWidgets('ספר אישי (אין מקור רשמי להצעת תיקון): טופס הדיווח לא נפתח', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: Scaffold(
          body: Builder(
            builder: (ctx) {
              context = ctx;
              return const SizedBox();
            },
          ),
        ),
      ),
    );

    // בלי await: כשהטופס נפתח, ה-Future מסתיים רק בסגירתו.
    unawaited(
      ErrorReportHelper.showErrorReportDialog(
        context: context,
        selectedText: 'לבדיקה',
        state: null,
        fontSize: 18,
        bookTitle: 'ספר אישי',
        savedSelectedIndex: 0,
        reportContent: const ['שורה לבדיקה'],
        reportBook: TextBook(title: 'ספר אישי', source: BookSource.user),
      ),
    );
    await waitForReportOutcome(tester, context);
    await tester.pumpAndSettle();

    expect(find.byType(RegularReportTab), findsNothing);
    expect(
      find.text(
        UiSnack.normalizeFinalPeriod(
          reportText(context, ReportMessages.correctionUnavailable),
        ),
      ),
      findsOneWidget,
    );
    UiSnack.hide();
    await tester.pumpAndSettle();
  });
}
