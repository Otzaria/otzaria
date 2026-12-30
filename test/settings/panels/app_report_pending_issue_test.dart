import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/app_report/services/app_report_service.dart';
import 'package:otzaria/app_report/services/crash_report_decision.dart';
import 'package:otzaria/settings/engine/settings_engine_exports.dart';
import 'package:otzaria/settings/panels/app_reports_panel.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

const _pendingNote = 'הדיווח בבדיקה. אם ייפתח issue, הקישור יופיע כאן.';

Future<void> _openSentReports(
  WidgetTester tester,
  AppReportService service, {
  required bool isOfflineMode,
}) async {
  final bloc = _SettingsBloc();
  whenListen(
    bloc,
    const Stream<SettingsState>.empty(),
    initialState: SettingsState.initial(),
  );
  await tester.pumpWidget(
    MaterialApp(
      home: BlocProvider<SettingsBloc>.value(
        value: bloc,
        child: Scaffold(
          body: SingleChildScrollView(
            child: AppReportsPanel(
              isOfflineMode: isOfflineMode,
              crashReportMode: AppCrashReportMode.ask,
              onCrashReportModeChanged: (_) {},
              service: service,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('דיווחים שנשלחו'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('פתיחת הרשימה משלימה מהשרת קישור ותוצאת בדיקה (issue #8134)', (
    tester,
  ) async {
    await _openSentReports(
      tester,
      _RefreshingReportService(),
      isOfflineMode: false,
    );

    expect(
      find.byKey(const ValueKey('app-report-open-issue-pending')),
      findsOneWidget,
    );
    expect(
      find.textContaining('הבדיקה הסתיימה בלי לפתוח issue.'),
      findsOneWidget,
    );
    expect(find.textContaining(_pendingNote), findsNothing);
  });

  testWidgets('פתיחת הפאנל ללא רשת מציגה תוצאת בדיקה שנשמרה', (tester) async {
    final service = _RefreshingReportService();
    await service.refreshSentReportIssues();

    await _openSentReports(tester, service, isOfflineMode: true);

    expect(
      find.textContaining('הבדיקה הסתיימה בלי לפתוח issue.'),
      findsOneWidget,
    );
  });

  testWidgets('דיווח שה-issue שלו ממתין לבדיקה מסביר זאת במקום כפתור GitHub, '
      'ודיווח עם issue שומר על הכפתור (issue #7334)', (tester) async {
    await _openSentReports(tester, _ReportService(), isOfflineMode: true);

    expect(find.text('דיווח ממתין'), findsOneWidget);
    expect(find.textContaining(_pendingNote), findsOneWidget);
    expect(
      find.byKey(const ValueKey('app-report-open-issue-pending')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('app-report-open-issue-opened')),
      findsOneWidget,
    );
  });
}

class _SettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

AppReport _report(
  String id,
  String title, {
  String? issueUrl,
  int? issueNumber,
  bool issuePending = false,
  bool reviewedWithoutIssue = false,
}) => AppReport(
  reportId: id,
  type: AppReportType.bug,
  trigger: AppReportTrigger.manual,
  title: title,
  appVersion: 'test',
  platform: 'linux',
  createdAt: DateTime.utc(2026, 12, 14),
  issueUrl: issueUrl,
  issueNumber: issueNumber,
  issuePending: issuePending,
  reviewedWithoutIssue: reviewedWithoutIssue,
);

class _RefreshingReportService extends _ReportService {
  bool _refreshed = false;

  @override
  Future<void> refreshSentReportIssues() async {
    _refreshed = true;
  }

  @override
  Future<List<AppReport>> getSentReports() async => [
    _report(
      'pending',
      'דיווח ממתין',
      issuePending: !_refreshed,
      issueUrl: _refreshed
          ? 'https://github.com/Otzaria/otzaria/issues/2'
          : null,
      issueNumber: _refreshed ? 2 : null,
    ),
    _report(
      'closed',
      'דיווח שנסגר בבדיקה',
      issuePending: !_refreshed,
      reviewedWithoutIssue: _refreshed,
    ),
  ];
}

class _ReportService extends Fake implements AppReportService {
  @override
  Future<List<AppReport>> getPendingReports() async => [];

  @override
  Future<List<AppReport>> getSentReports() async => [
    _report('pending', 'דיווח ממתין', issuePending: true),
    _report(
      'opened',
      'דיווח שנפתח',
      issueUrl: 'https://github.com/Otzaria/otzaria/issues/1',
      issueNumber: 1,
    ),
  ];

  @override
  Future<int> getSentReportsTotal() async => 2;
}
