import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/app_report/bloc/app_report_bloc.dart';
import 'package:otzaria/app_report/bloc/app_report_event.dart';
import 'package:otzaria/app_report/bloc/app_report_state.dart';
import 'package:otzaria/app_report/services/app_report_service.dart';
import 'package:otzaria/core/user_state/pending_report_store.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/reports/repository/report_draft_store.dart';
import 'package:otzaria/services/sent_reports_counter.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

import '../test_helpers/memory_cache_provider.dart';
import 'app_report_test_fakes.dart';

/// issue #7022, ממצא 2 בסקירה של #7439: טופס שנפתח בזמן שליחה ברקע לא
/// מאמץ את הטיוטה שהשליחה עומדת למחוק, ולכן השמירה שלו לא נכשלת.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  late Directory tmp;
  late UserStateDatabase db;
  late PendingReportStore store;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('otzaria_app_report_drafts_');
    db = UserStateDatabase.openAt(
      '${tmp.path}${Platform.pathSeparator}user_state.db',
    );
    store = PendingReportStore(database: db);
    await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, false);
    await Settings.setValue<String>(
      SettingsRepository.keyErrorReportSenderEmail,
      '',
    );
  });

  tearDown(() async {
    await AppReportService.suspendAutomaticFlush();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  AppReportBloc form(AppReportService service) => AppReportBloc(
    trigger: AppReportTrigger.manual,
    service: service,
    collector: FakeAppReportCollector(),
    redactor: AppReportRedactor(environment: const {}),
    appVersion: '0.9.98',
    autosaveDelay: const Duration(milliseconds: 1),
  )..add(const AppReportAttachmentsRequested());

  Future<AppReportEditing> editing(AppReportBloc bloc) async =>
      (bloc.state is AppReportEditing
              ? bloc.state
              : await bloc.stream.firstWhere((s) => s is AppReportEditing))
          as AppReportEditing;

  Future<List<String>> draftTitles() async => [
    for (final row in await ReportDraftStore.forDatabase(
      db,
    ).list(kind: ReportDraftStore.appKind))
      row.title,
  ];

  test(
    'טופס שנפתח בזמן שליחה מתחיל ריק, והטיוטה שלו נשמרת גם אחרי המסירה',
    () async {
      final server = Completer<void>();
      final requested = Completer<void>();
      AppReportService service() => AppReportService(
        client: MockClient((_) async {
          if (!requested.isCompleted) requested.complete();
          await server.future;
          return http.Response(
            jsonEncode({'ok': true, 'issueNumber': 7}),
            201,
            headers: const {'content-type': 'application/json'},
          );
        }),
        reportStore: store,
        sentCounter: SentReportsCounter.inMemory(),
      );

      final first = form(service());
      await editing(first);
      first
        ..add(const AppReportTitleChanged('הדיווח שנשלח'))
        ..add(const AppReportDescriptionChanged('תיאור'))
        ..add(const AppReportEmailChanged('me@x.com'))
        ..add(const AppReportSubmitted());
      await requested.future.timeout(const Duration(seconds: 10));
      expect(await draftTitles(), ['הדיווח שנשלח']);

      // הטופס הראשון נסגר והשליחה ממשיכה; המשתמש פותח טופס חדש.
      final second = form(service());
      final opened = await editing(second);
      expect(
        opened.title,
        isEmpty,
        reason: 'השליחה תמחק את הטיוטה הזאת; טופס חדש לא טוען אותה',
      );
      expect(opened.hasDraft, isFalse);

      server.complete();
      await first.stream
          .firstWhere((s) => s is AppReportEditing && s.isFinished)
          .timeout(const Duration(seconds: 10));
      expect(await draftTitles(), isEmpty);

      second.add(const AppReportTitleChanged('דיווח חדש'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(
        (second.state as AppReportEditing).invalidField,
        isNull,
        reason: 'השמירה האוטומטית של הטופס החדש לא נכשלת על גרסה שנמחקה',
      );
      expect(await draftTitles(), ['דיווח חדש']);

      await first.close();
      await second.close();
      expect(await draftTitles(), ['דיווח חדש']);
    },
  );
}
