import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/app_report/bloc/app_report_bloc.dart';
import 'package:otzaria/app_report/services/app_report_service.dart';
import 'package:otzaria/app_report/view/app_report_dialog.dart';
import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

import '../../reports/reporting_test_pump.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../app_report_test_fakes.dart';

/// שירות שהשליחה בו נתקעת עד שהבדיקה משחררת אותה — כמו שרת איטי.
class _SlowAppReportService extends FakeAppReportService {
  _SlowAppReportService({this.fail = false, this.queue = false});

  final bool fail;

  /// כשל זמני (429/timeout): השירות האמיתי שומר את הדיווח בתור
  /// (app_report_service_test: '429 נשמר בתור', 'timeout נשמר בתור').
  final bool queue;
  final release = Completer<void>();

  @override
  Future<AppReportDeliveryResult> send(AppReport report) async {
    sent.add(report);
    await release.future;
    if (queue) {
      return AppReportDeliveryResult(
        status: AppReportDeliveryStatus.queued,
        report: report,
      );
    }
    return fail
        ? AppReportDeliveryResult(
            status: AppReportDeliveryStatus.failed,
            report: report,
            failureReason: AppReportFailureReason.rejected,
          )
        : AppReportDeliveryResult(
            status: AppReportDeliveryStatus.sent,
            report: report.copyWith(issueNumber: 42),
          );
  }
}

/// issue #7022: שליחה איטית לא נועלת את המשתמש. אפשר לסגור את הטופס בזמן
/// השליחה, והשליחה ממשיכה ברקע ומדווחת את התוצאה בהודעה.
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

  Future<void> openAndSend(
    WidgetTester tester,
    _SlowAppReportService service,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        locale: const Locale('he', 'IL'),
        supportedLocales: const [Locale('he', 'IL')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: const Scaffold(body: Text('root')),
        routes: {
          '/page': (_) => SettingsTextScope(
            language: SettingsLanguage.hebrew,
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Builder(
                builder: (context) => Center(
                  child: TextButton(
                    onPressed: () => showAppReportDialog(
                      context,
                      createBloc: () => AppReportBloc(
                        trigger: AppReportTrigger.manual,
                        service: service,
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
          ),
        },
      ),
    );
    navigatorKey.currentState!.pushNamed('/page');
    await tester.pumpAndSettle();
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
    final button = find.byKey(const ValueKey('app-report-send'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await pumpUntilReport(
      tester,
      () => service.sent.isNotEmpty,
      reason: 'The report must reach the (slow) service.',
    );
  }

  Future<void> closeWhileSending(WidgetTester tester) async {
    final close = find.byKey(const ValueKey('app-report-save-draft'));
    await tester.ensureVisible(close);
    await tester.tap(close);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> finish(
    WidgetTester tester,
    _SlowAppReportService service,
  ) async {
    service.release.complete();
    await pumpUntilReport(
      tester,
      () =>
          find.byType(SnackBar).evaluate().isNotEmpty ||
          find.textContaining('תודה').evaluate().isNotEmpty ||
          find.textContaining('נשמר בתור').evaluate().isNotEmpty ||
          find
              .text(ReportMessages.reportRejectedPreserved)
              .evaluate()
              .isNotEmpty,
      reason: 'The background send must report its result.',
    );
  }

  testWidgets('סגירה בזמן שליחה: הטופס נסגר, השליחה מסתיימת ברקע ומדווחת', (
    tester,
  ) async {
    final service = _SlowAppReportService();
    await openAndSend(tester, service);

    await closeWhileSending(tester);
    expect(
      find.byType(AppReportDialog),
      findsNothing,
      reason: 'השליחה לא אמורה לנעול את המשתמש בטופס',
    );

    await finish(tester, service);
    expect(service.sent, hasLength(1), reason: 'לא נשלח פעמיים');
    expect(find.textContaining('תודה'), findsOneWidget);
    expect(service.draft, isNull, reason: 'דיווח שנמסר אינו נשאר בטיוטה');

    UiSnack.hide();
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('כשל בשליחה ברקע: הודעת שגיאה, והתוכן נשאר בטיוטה', (
    tester,
  ) async {
    final service = _SlowAppReportService(fail: true);
    await openAndSend(tester, service);

    await closeWhileSending(tester);
    expect(find.byType(AppReportDialog), findsNothing);

    await finish(tester, service);
    expect(service.sent, hasLength(1));
    expect(find.text(ReportMessages.reportRejectedPreserved), findsOneWidget);
    expect(service.draft?.title, 'כותרת');

    UiSnack.hide();
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets(
    'השליחה מסתיימת בזמן אנימציית הסגירה: הודעה אחת, והמסך שמתחת לא נסגר',
    (tester) async {
      final service = _SlowAppReportService();
      await openAndSend(tester, service);
      final close = find.byKey(const ValueKey('app-report-save-draft'));
      await tester.ensureVisible(close);
      await tester.tap(close);
      // הסגירה התחילה, והטופס עוד בעץ בזמן האנימציה.
      await tester.pump();
      expect(find.byType(AppReportDialog), findsOneWidget);
      service.release.complete();
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 1));
      }
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(AppReportDialog), findsNothing);
      expect(find.text('open'), findsOneWidget, reason: 'רק הטופס נסגר');
      expect(find.textContaining('תודה'), findsOneWidget);
      UiSnack.hide();
      await tester.pump(const Duration(seconds: 5));
    },
  );

  testWidgets('כשל זמני בשליחה ברקע: הדיווח בתור, והודעה אחת על כך', (
    tester,
  ) async {
    final service = _SlowAppReportService(queue: true);
    await openAndSend(tester, service);

    await closeWhileSending(tester);
    expect(find.byType(AppReportDialog), findsNothing);

    await finish(tester, service);
    expect(service.sent, hasLength(1));
    expect(find.textContaining('נשמר בתור'), findsOneWidget);
    expect(find.text('open'), findsOneWidget);

    UiSnack.hide();
    await tester.pump(const Duration(seconds: 5));
  });
}
