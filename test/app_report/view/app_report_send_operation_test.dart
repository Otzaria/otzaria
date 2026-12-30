import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/app_report/bloc/app_report_bloc.dart';
import 'package:otzaria/app_report/models/app_report_draft.dart';
import 'package:otzaria/app_report/services/app_report_service.dart';
import 'package:otzaria/app_report/view/app_report_dialog.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_controller.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

import '../../reports/reporting_test_pump.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../app_report_test_fakes.dart';

class _Window extends Fake implements AppWindowController, AppWindowGeometry {}

/// שרת איטי: השליחה ממתינה עד שהבדיקה משחררת אותה. אפשר לדמות גם כשל
/// בהסרת הטיוטה אחרי מסירה, ושמירת טיוטה איטית.
class _SlowService extends FakeAppReportService {
  _SlowService({this.failFirstCleanup = false});

  final bool failFirstCleanup;
  final release = Completer<void>();
  Completer<void>? slowSave;
  int saves = 0;
  int cleanups = 0;

  @override
  Future<AppReportDeliveryResult> send(AppReport report) async {
    sent.add(report);
    await release.future;
    return AppReportDeliveryResult(
      status: AppReportDeliveryStatus.sent,
      report: report.copyWith(issueNumber: 42),
    );
  }

  @override
  Future<void> saveDraft(AppReportDraft value) async {
    saves++;
    await slowSave?.future;
    await super.saveDraft(value);
  }

  @override
  Future<void> deleteDraft() async {
    cleanups++;
    if (failFirstCleanup && cleanups == 1) {
      throw StateError('disk is busy');
    }
    await super.deleteDraft();
  }
}

/// issue #7022, לפי הסקירה של #7439: השליחה שייכת לפעולה שמחוץ לטופס.
/// הטופס נסגר בזמן השליחה, והפעולה מסתיימת מול מי שפתח אותו ובחלון שלו.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() async {
    await Settings.setValue<String>(
      SettingsRepository.keySettingsLanguage,
      'he',
    );
    await Settings.setValue<String>(
      SettingsRepository.keyErrorReportSenderEmail,
      '',
    );
    await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, false);
  });

  final source = AppWindowKeys();
  final other = AppWindowKeys(id: const AppWindowId('window-view-2'));
  late Future<AppReportDeliveryResult?> opened;
  bool completed = false;

  Widget window(AppWindowKeys keys, String name, Widget home) => KeyedSubtree(
    key: ValueKey(name),
    child: AppWindowScope(
      controller: _Window(),
      geometry: _Window(),
      keys: keys,
      child: MaterialApp(
        navigatorKey: keys.navigator,
        locale: const Locale('he', 'IL'),
        supportedLocales: const [Locale('he', 'IL')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: SettingsTextScope(
          language: SettingsLanguage.hebrew,
          child: Directionality(textDirection: TextDirection.rtl, child: home),
        ),
      ),
    ),
  );

  Future<void> openAndFill(WidgetTester tester, _SlowService service) async {
    AppWindowKeys.register(source);
    AppWindowKeys.register(other);
    AppWindowKeys.activate(source);
    addTearDown(AppWindowKeys.resetForTest);
    completed = false;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.rtl,
        child: Row(
          children: [
            Expanded(
              child: window(
                source,
                'source',
                Builder(
                  builder: (context) => Center(
                    child: TextButton(
                      onPressed: () {
                        opened = showAppReportDialog(
                          context,
                          createBloc: () => AppReportBloc(
                            trigger: AppReportTrigger.manual,
                            service: service,
                            collector: FakeAppReportCollector(),
                            redactor: AppReportRedactor(environment: const {}),
                            appVersion: '0.9.98',
                          ),
                        )..whenComplete(() => completed = true);
                      },
                      child: const Text('open'),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: window(other, 'other', const Center(child: Text('שני'))),
            ),
          ],
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await waitForAppReportForm(tester);
    await tester.enterText(
      find.byKey(const ValueKey('app-report-title')),
      'כותרת',
    );
    await tester.enterText(
      find.byKey(const ValueKey('app-report-description')),
      'תיאור',
    );
    await tester.enterText(
      find.byKey(const ValueKey('app-report-email')),
      'me@x.com',
    );
    await tester.pump();
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final button = find.byKey(ValueKey(key));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();
  }

  Future<void> sendAndClose(WidgetTester tester, _SlowService service) async {
    await tapKey(tester, 'app-report-send');
    await pumpUntilReport(
      tester,
      () => service.sent.isNotEmpty,
      reason: 'The report must reach the slow service.',
    );
    await tapKey(tester, 'app-report-save-draft');
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.byType(AppReportDialog),
      findsNothing,
      reason: 'שליחה איטית לא נועלת את המשתמש בטופס',
    );
  }

  Finder inWindow(String name, Finder matching) =>
      find.descendant(of: find.byKey(ValueKey(name)), matching: matching);

  Future<void> clearSnack(WidgetTester tester) async {
    UiSnack.hide();
    await tester.pump(const Duration(seconds: 7));
  }

  testWidgets('ממצא 1: התוצאה מוצגת בחלון שפתח את הטופס, לא בחלון שבפוקוס', (
    tester,
  ) async {
    final service = _SlowService();
    await openAndFill(tester, service);
    await sendAndClose(tester, service);

    // המשתמש עבר לחלון השני לפני שהשליחה הסתיימה.
    AppWindowKeys.activateWindow(other.id);
    service.release.complete();
    await pumpUntilReport(
      tester,
      () => find.textContaining('תודה').evaluate().isNotEmpty,
      reason: 'The background send must report its result.',
    );
    expect(inWindow('source', find.textContaining('תודה')), findsOneWidget);
    expect(inWindow('other', find.textContaining('תודה')), findsNothing);
    expect(service.sent, hasLength(1), reason: 'לא נשלח פעמיים');
    await clearSnack(tester);
  });

  testWidgets('ממצא 3: מי שפתח את הטופס מקבל את התוצאה רק כשהשליחה הסתיימה', (
    tester,
  ) async {
    final service = _SlowService();
    await openAndFill(tester, service);
    await sendAndClose(tester, service);

    await tester.pump(const Duration(milliseconds: 500));
    expect(
      completed,
      isFalse,
      reason: 'רענון הספירות אחרי הסגירה יקרא תור והיסטוריה שעוד לא עודכנו',
    );

    service.release.complete();
    await pumpUntilReport(
      tester,
      () => completed,
      reason: 'The caller must hear about the send once it is over.',
    );
    final result = await opened;
    expect(result?.status, AppReportDeliveryStatus.sent);
    expect(result?.issueNumber, 42);
    expect(service.draft, isNull, reason: 'דיווח שנמסר אינו נשאר בטיוטה');
    await clearSnack(tester);
  });

  testWidgets(
    'ממצא 4: נמסר אך הסרת הטיוטה נכשלה — הטופס חוזר לסיום השמירה המקומית',
    (tester) async {
      final service = _SlowService(failFirstCleanup: true);
      await openAndFill(tester, service);
      await sendAndClose(tester, service);

      service.release.complete();
      await pumpUntilReport(
        tester,
        () => find.text('סיים שמירה מקומית').evaluate().isNotEmpty,
        reason: 'A failed local cleanup must stay retryable.',
      );
      expect(inWindow('source', find.byType(AppReportDialog)), findsOneWidget);
      expect(find.textContaining('תודה'), findsNothing);
      expect(completed, isFalse);
      expect(service.draft, isNotNull);
      expect(
        inWindow('source', find.textContaining('הסרת הטיוטה לא הושלמה')),
        findsOneWidget,
      );

      UiSnack.hide();
      await tester.pump(const Duration(milliseconds: 500));
      await tapKey(tester, 'app-report-send');
      await pumpUntilReport(
        tester,
        () => completed,
        reason: 'Finishing the local cleanup ends the operation.',
      );
      expect(service.sent, hasLength(1), reason: 'הסיום לא שולח שוב');
      expect(service.draft, isNull);
      expect((await opened)?.status, AppReportDeliveryStatus.sent);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(AppReportDialog), findsNothing);
      expect(inWindow('source', find.textContaining('תודה')), findsOneWidget);
      await clearSnack(tester);
    },
  );

  testWidgets('סיום דיווח סוגר את הטופס שלו מתחת לטופס ניקוי', (
    tester,
  ) async {
    final first = _SlowService(failFirstCleanup: true);
    await openAndFill(tester, first);
    await sendAndClose(tester, first);
    final firstResult = opened;

    final second = _SlowService();
    final secondResult = showAppReportDialog(
      source.navigator.currentContext!,
      createBloc: () => AppReportBloc(
        trigger: AppReportTrigger.manual,
        service: second,
        collector: FakeAppReportCollector(),
        redactor: AppReportRedactor(environment: const {}),
        appVersion: '0.9.98',
      ),
    );
    var secondFinished = false;
    unawaited(secondResult.then((_) => secondFinished = true));
    await waitForAppReportForm(tester);
    await tester.enterText(
      find.byKey(const ValueKey('app-report-title')),
      'דיווח שני',
    );
    await tester.enterText(
      find.byKey(const ValueKey('app-report-description')),
      'תיאור שני',
    );
    await tester.enterText(
      find.byKey(const ValueKey('app-report-email')),
      'me@x.com',
    );
    await tester.pump();
    await tapKey(tester, 'app-report-send');
    await pumpUntilReport(
      tester,
      () => second.sent.isNotEmpty,
      reason: 'השליחה השנייה צריכה להיות בתהליך.',
    );

    first.release.complete();
    await pumpUntilReport(
      tester,
      () => find.text('סיים שמירה מקומית').evaluate().isNotEmpty,
      reason: 'טופס הניקוי נפתח מעל הטופס השני.',
    );
    second.release.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('סיים שמירה מקומית'), findsOneWidget);
    expect(find.byType(AppReportDialog), findsOneWidget);
    expect(completed, isFalse);
    expect(secondFinished, isTrue);
    expect((await secondResult)?.status, AppReportDeliveryStatus.sent);

    await clearSnack(tester);
    await tapKey(tester, 'app-report-send');
    await pumpUntilReport(
      tester,
      () => completed,
      reason: 'סיום מקומי עדיין אפשרי בטופס הראשון.',
    );
    expect((await firstResult)?.status, AppReportDeliveryStatus.sent);
    expect(first.sent, hasLength(1));
    expect(first.draft, isNull);
    await clearSnack(tester);
  });

  for (final recordingStarted in [false, true]) {
    testWidgets(
      'טופס ניקוי של דיווח קודם אינו מצולם (התחיל: $recordingStarted)',
      (
        tester,
      ) async {
        final first = _SlowService(failFirstCleanup: true);
        await openAndFill(tester, first);
        await sendAndClose(tester, first);

        final cleanup = find.text('סיים שמירה מקומית', skipOffstage: false);
        var samples = 0;
        var cleanupSamples = 0;
        Future<AppReportDeliveryResult?> openReport() => showAppReportDialog(
          source.navigator.currentContext!,
          createBloc: () => AppReportBloc(
            trigger: AppReportTrigger.manual,
            service: _SlowService(),
            collector: FakeAppReportCollector(),
            redactor: AppReportRedactor(environment: const {}),
          ),
          captureFrameOverride: ({maxWidth, maxHeight}) async {
            samples++;
            if (cleanup.evaluate().isNotEmpty) cleanupSamples++;
            return null;
          },
        );
        final secondResult = openReport();
        await waitForAppReportForm(tester);
        await tapKey(tester, 'app-report-record-gif');
        if (recordingStarted) {
          await tester.pump(const Duration(milliseconds: 350));
          expect(samples, 1);
        }

        first.release.complete();
        await tester.pump();
        expect(cleanup, findsOneWidget);
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 250));

        final captureStayedActive = source.cancelReportCapture();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(cleanupSamples, 0);
        expect(captureStayedActive, isFalse);
        expect(samples, recordingStarted ? 1 : 0);
        expect(
          find.byType(AppReportDialog, skipOffstage: false),
          findsNWidgets(2),
        );

        source.navigator.currentState!.pop();
        await tester.pumpAndSettle();
        await secondResult;
        await clearSnack(tester);
        await tapKey(tester, 'app-report-send');
        await pumpUntilReport(
          tester,
          () => completed,
          reason: 'הניקוי מסתיים.',
        );
        await clearSnack(tester);
        await tester.pumpAndSettle();

        final freshReport = openReport();
        await waitForAppReportForm(tester);
        await tapKey(tester, 'app-report-capture-screenshot');
        await tester.pump(const Duration(milliseconds: 350));
        expect(source.captureOverlay.value, isNotNull);
        expect(source.cancelReportCapture(), isTrue);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(AppReportDialog), findsOneWidget);
        expect(source.cancelReportCapture(), isFalse);
        source.navigator.currentState!.pop();
        await tester.pumpAndSettle();
        await freshReport;
      },
    );
  }

  testWidgets('ממצא 4: שמירת טיוטה איטית אינה עוברת לרקע — הטופס נשאר', (
    tester,
  ) async {
    final service = _SlowService()..slowSave = Completer<void>();
    await openAndFill(tester, service);

    await tapKey(tester, 'app-report-save-draft');
    await tester.pump(const Duration(milliseconds: 100));
    await tapKey(tester, 'app-report-save-draft');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.byType(AppReportDialog),
      findsOneWidget,
      reason: 'רק שליחה ממשיכה ברקע; שמירה מקומית נגמרת בטופס',
    );

    service.slowSave!.complete();
    await pumpUntilReport(
      tester,
      () => completed,
      reason: 'The draft save closes the form itself.',
    );
    expect(service.draft?.title, 'כותרת');
    expect(service.sent, isEmpty);
    await clearSnack(tester);
  });

  testWidgets('כשל בשמירה לפני שליחה משאיר את התוכן בטופס', (
    tester,
  ) async {
    final service = _SlowService()..slowSave = Completer<void>();
    await openAndFill(tester, service);
    await tapKey(tester, 'app-report-send');
    await pumpUntilReport(
      tester,
      () => service.saves > 0,
      reason: 'The draft write must start before the report is sent.',
    );

    await tapKey(tester, 'app-report-save-draft');
    service.slowSave!.completeError(StateError('disk is full'));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(AppReportDialog), findsOneWidget);
    final title = tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(const ValueKey('app-report-title')),
        matching: find.byType(EditableText),
      ),
    );
    expect(title.controller.text, 'כותרת');
    expect(service.draft, isNull);
    expect(service.sent, isEmpty);
    expect(completed, isFalse);

    service.slowSave = null;
    await clearSnack(tester);
    await tapKey(tester, 'app-report-save-draft');
    await pumpUntilReport(
      tester,
      () => completed,
      reason: 'The user must be able to save the remaining edits.',
    );
    expect(service.draft?.title, 'כותרת');
    await clearSnack(tester);
  });

  testWidgets('Escape סוגר את הטופס בזמן שליחה', (tester) async {
    final service = _SlowService();
    await openAndFill(tester, service);
    await tapKey(tester, 'app-report-send');
    await pumpUntilReport(
      tester,
      () => service.sent.isNotEmpty,
      reason: 'The slow send must be in progress.',
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    final closed = find.byType(AppReportDialog).evaluate().isEmpty;
    service.release.complete();
    await pumpUntilReport(
      tester,
      () => completed,
      reason: 'The report must finish.',
    );
    await clearSnack(tester);
    expect(closed, isTrue);
  });

  testWidgets('השליחה מסתיימת בזמן אנימציית הסגירה: רק הטופס נסגר', (
    tester,
  ) async {
    final service = _SlowService();
    await openAndFill(tester, service);
    await tapKey(tester, 'app-report-send');
    await pumpUntilReport(
      tester,
      () => service.sent.isNotEmpty,
      reason: 'The report must reach the slow service.',
    );
    await tapKey(tester, 'app-report-save-draft');
    expect(find.byType(AppReportDialog), findsOneWidget);
    service.release.complete();
    await pumpUntilReport(
      tester,
      () => completed,
      reason: 'The operation must end.',
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(AppReportDialog), findsNothing);
    expect(find.text('open'), findsOneWidget, reason: 'המסך שמתחת לא נסגר');
    expect(find.textContaining('תודה'), findsOneWidget);
    await clearSnack(tester);
  });
}
