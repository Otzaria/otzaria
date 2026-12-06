import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/app_report/bloc/app_report_bloc.dart';
import 'package:otzaria/app_report/bloc/app_report_state.dart';

/// Advances both the widget test clock and real isolate or database work.
Future<void> pumpUntilReport(
  WidgetTester tester,
  bool Function() ready, {
  required String reason,
}) async {
  await tester.pump();
  for (var attempt = 0; attempt < 200 && !ready(); attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(ready(), isTrue, reason: reason);
}

Future<void> waitForAppReportForm(WidgetTester tester) async {
  final title = find.byKey(const ValueKey('app-report-title'));
  await pumpUntilReport(
    tester,
    () => title.evaluate().isNotEmpty,
    reason: 'The software report form must finish preparing its attachments.',
  );
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> waitForCrashReportForm(WidgetTester tester) async {
  final button = find.byKey(const ValueKey('crash-prompt-send'));
  await waitForReportDialog(tester, dialog: button);
  final bloc = tester.element(button).read<AppReportBloc>();
  await pumpUntilReport(
    tester,
    () => bloc.state is AppReportEditing,
    reason: 'The crash prompt must finish preparing its attachments.',
  );
}

Future<void> waitForReportSubmission(
  WidgetTester tester,
  AppReportBloc bloc,
) async {
  await pumpUntilReport(tester, () {
    final state = bloc.state;
    return state is AppReportEditing &&
        !state.isSending &&
        (state.result != null || state.invalidField != null);
  }, reason: 'Submission must finish redaction and report its result.');
  await tester.pump(const Duration(milliseconds: 350));
}

/// ממתין ל-I/O של פתיחת הדיווח ולהופעת הדיאלוג בפועל.
Future<void> waitForReportDialog(
  WidgetTester tester, {
  required Finder dialog,
}) async {
  await pumpUntilReport(
    tester,
    () => dialog.evaluate().isNotEmpty,
    reason: 'The report entry must finish I/O and display a dialog.',
  );
  expect(dialog, findsOneWidget);
  // משלימים את אנימציית פתיחת הדיאלוג.
  await tester.pump(const Duration(milliseconds: 350));
}

/// ממתין לכתיבת המסד תוך קידום השעון המדומה וה-I/O האמיתי.
Future<T> reportIo<T>(
  WidgetTester tester,
  Future<T> Function() operation,
) async {
  var completed = false;
  late T value;
  Object? failure;
  StackTrace? failureStack;
  await tester.runAsync(() async {
    Future<T>.sync(operation).then<void>(
      (result) {
        value = result;
        completed = true;
      },
      onError: (Object error, StackTrace stack) {
        failure = error;
        failureStack = stack;
        completed = true;
      },
    );
  });
  for (var attempt = 0; attempt < 200 && !completed; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(completed, isTrue, reason: 'The real report operation must finish.');
  if (failure != null) Error.throwWithStackTrace(failure!, failureStack!);
  return value;
}

/// סוגר את הדיווח לאחר השלמת ה-I/O והפריים שמסיר את הדיאלוג.
Future<void> finishReportDialog(
  WidgetTester tester, {
  required Finder dialog,
  required Future<dynamic> reporting,
}) async {
  for (
    var attempt = 0;
    attempt < 200 && dialog.evaluate().isNotEmpty;
    attempt++
  ) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(
    dialog,
    findsNothing,
    reason: 'The close action must complete and remove the report dialog.',
  );
  await tester.runAsync(
    () async => reporting.timeout(const Duration(seconds: 5)),
  );
}
