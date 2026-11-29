import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/app_report/bloc/app_report_bloc.dart';
import 'package:otzaria/app_report/models/app_report_draft.dart';
import 'package:otzaria/app_report/view/app_report_dialog.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/find_ref/view/find_ref_report_dialog.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

import '../app_report/app_report_test_fakes.dart';
import '../test_helpers/memory_cache_provider.dart';

void reportTest(String description, WidgetTesterCallback body) {
  testWidgets(description, (tester) async {
    try {
      await body(tester);
    } finally {
      UiSnack.hide();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    }
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  late FakeAppReportService service;
  var input = '';
  var query = '';

  Future<void> pumpOpener(
    WidgetTester tester, {
    AppReportDraft? draft,
    SettingsLanguage language = SettingsLanguage.hebrew,
  }) async {
    service = FakeAppReportService(draft: draft);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: SettingsTextScope(
          language: language,
          child: Directionality(
            textDirection: language.textDirection,
            child: Builder(
              builder: (context) => Center(
                child: TextButton(
                  key: const ValueKey('open-reference-report'),
                  onPressed: () => showFindRefReportDialog(
                    context,
                    input: input,
                    query: query,
                    createBloc: (title, description) => AppReportBloc(
                      trigger: AppReportTrigger.manual,
                      initialTitle: title,
                      initialDescription: description,
                      service: service,
                      collector: FakeAppReportCollector(),
                      redactor: AppReportRedactor(environment: const {}),
                      appVersion: 'test',
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('open-reference-report')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  String field(WidgetTester tester, String key) => tester
      .widget<EditableText>(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(EditableText),
        ),
      )
      .controller
      .text
      .replaceAll('\r\n', '\n');

  reportTest('מכין דיווח לעריכה עם הקלט המדויק והשאילתה המלאה', (
    tester,
  ) async {
    input = 'רמב"ם תפילה ב';
    query = 'רמבם תפילה ב';
    await pumpOpener(tester);
    await open(tester);
    expect(find.byType(AppReportDialog), findsOneWidget);
    expect(field(tester, 'app-report-title'), 'בעיה באיתור מראה מקום');
    expect(
      field(tester, 'app-report-description'),
      'מה שהוקלד:\nרמב"ם תפילה ב\n\nהשאילתה המלאה:\nרמבם תפילה ב\n\n'
      'מראה המקום שציפיתי למצוא:\n\nמה חסר או לא מדויק בתוצאות:',
    );
    expect(service.sent, isEmpty);
    expect(service.queued, isEmpty);
    expect(tester.takeException(), isNull);
  });

  reportTest('אין כפילות כשהקלט והשאילתה זהים', (tester) async {
    input = query = 'בראשית א';
    await pumpOpener(tester);
    await open(tester);
    expect(
      field(tester, 'app-report-description'),
      isNot(contains('השאילתה המלאה')),
    );
    expect(
      'בראשית א'.allMatches(field(tester, 'app-report-description')),
      hasLength(1),
    );
  });

  reportTest('טיוטה קיימת גוברת גם כששדה התיאור שלה ריק', (tester) async {
    input = query = 'מקור חדש';
    await pumpOpener(
      tester,
      draft: const AppReportDraft(
        reportId: 'existing-report',
        type: AppReportType.suggestion,
        title: 'טיוטה קודמת',
        description: '',
        steps: 'שלבים שכתבתי',
        email: 'me@example.com',
        includeDiagnostics: false,
      ),
    );
    await open(tester);
    expect(field(tester, 'app-report-title'), 'טיוטה קודמת');
    expect(field(tester, 'app-report-description'), isEmpty);
    expect(field(tester, 'app-report-steps'), 'שלבים שכתבתי');
    expect(field(tester, 'app-report-email'), 'me@example.com');
    expect(find.text('הטופס נטען מטיוטה שמורה'), findsOneWidget);
    expect(service.sent, isEmpty);
  });

  reportTest('Escape שומר עריכה ופתיחה מחדש אינה מחליפה אותה בשאילתה אחרת', (
    tester,
  ) async {
    input = query = 'בראשית א';
    await pumpOpener(tester);
    await open(tester);
    final description = find.byKey(const ValueKey('app-report-description'));
    await tester.ensureVisible(description);
    await tester.enterText(description, 'המקור שאני מחפש הוא בראשית א, א');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(AppReportDialog), findsNothing);
    expect(service.draft?.description, 'המקור שאני מחפש הוא בראשית א, א');
    final reportId = service.draft?.reportId;
    input = query = 'שמות ב';
    await open(tester);
    expect(
      field(tester, 'app-report-description'),
      'המקור שאני מחפש הוא בראשית א, א',
    );
    expect(service.draft?.reportId, reportId);
    expect(service.sent, isEmpty);
    expect(service.queued, isEmpty);
  });

  reportTest('מעטפת באנגלית משאירה את המקור העברי ללא שינוי', (tester) async {
    input = query = 'שו"ע או"ח יב';
    await pumpOpener(tester, language: SettingsLanguage.english);
    await open(tester);
    expect(field(tester, 'app-report-title'), 'Problem locating a reference');
    expect(
      field(tester, 'app-report-description'),
      contains('Text entered:\nשו"ע או"ח יב'),
    );
    expect(
      field(tester, 'app-report-description'),
      contains('Reference I expected to find:'),
    );
  });

  reportTest('שאילתה ריקה אינה פותחת טופס', (tester) async {
    input = query = '  ';
    await pumpOpener(tester);
    await open(tester);
    expect(find.byType(AppReportDialog), findsNothing);
    expect(service.draft, isNull);
    expect(service.sent, isEmpty);
  });
}
