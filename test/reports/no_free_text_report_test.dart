import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/text_book/view/error_report_dialog.dart';
import 'package:otzaria/text_book/view/text_correction_editor.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

import '../test_helpers/memory_cache_provider.dart';

/// issue #7003 — בקשת המתחזק: אין יותר "דיווח חופשי" בדיווח טעויות, בשום ספר.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
      find.text(
        'טיוטה זו נשמרה בלי הצעת תיקון, ולכן אי אפשר לשלוח אותה. אפשר להעתיק ממנה את הפירוט ולהשליך אותה.',
      ),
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
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();

    expect(find.byType(RegularReportTab), findsNothing);
    expect(
      find.text(
        'לא ניתן לדווח על קטע זה: אין לו שורת מקור מאומתת במאגר הספרייה, ודיווח על טעות נשלח רק כהצעת תיקון מדויקת.',
      ),
      findsOneWidget,
    );
    UiSnack.hide();
    await tester.pumpAndSettle();
  });
}
