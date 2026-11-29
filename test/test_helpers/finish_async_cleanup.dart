import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

/// ניקוי יכול לעבור בין Future אמיתי (למשל StreamSubscription.cancel) לבין
/// אירועים באזור השעון המדומה. ממתינים לשניהם בלי להשאיר close פתוח, בלי
/// לבלוע שגיאות ובלי להמתין עד timeout של קובץ הבדיקות כולו.
Future<void> finishAsyncCleanup(
  WidgetTester tester,
  Future<void> cleanup, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  var completed = false;
  Object? failure;
  StackTrace? failureStack;
  final observed = cleanup.then<void>(
    (_) => completed = true,
    onError: (Object error, StackTrace stack) {
      failure = error;
      failureStack = stack;
      completed = true;
    },
  );
  final elapsed = Stopwatch()..start();
  while (!completed && elapsed.elapsed < timeout) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  if (!completed) {
    throw TimeoutException('הניקוי האסינכרוני לא הושלם', timeout);
  }
  if (failure != null) Error.throwWithStackTrace(failure!, failureStack!);
  await observed;
}
