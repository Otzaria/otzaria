import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/app_report/services/app_report_service.dart';
import 'package:otzaria/app_report/services/crash_report_decision.dart';
import 'package:otzaria/settings/engine/settings_engine_exports.dart';
import 'package:otzaria/settings/panels/app_reports_panel.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

const _pendingNote = 'הדיווח בבדיקה. ה-issue ייפתח אחרי הבדיקה.';

void main() {
  testWidgets('דיווח שה-issue שלו ממתין לבדיקה מסביר זאת במקום כפתור GitHub, '
      'ודיווח עם issue שומר על הכפתור (issue #7334)', (tester) async {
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
                isOfflineMode: true,
                crashReportMode: AppCrashReportMode.ask,
                onCrashReportModeChanged: (_) {},
                service: _ReportService(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('דיווחים שנשלחו'));
    await tester.pumpAndSettle();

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
);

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
