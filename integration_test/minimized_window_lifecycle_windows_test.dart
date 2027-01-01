import 'dart:io';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:window_manager/window_manager.dart';

/// רץ באפליקציית Windows האמיתית (`flutter test <file> -d windows`), עם ה-runner
/// ו-window_manager האמיתיים: חלון ממוזער חייב להיות מוסתר בעיני המנוע, אחרת
/// כל אנימציה שרצה ממשיכה לצייר פריימים בחלון שאיש אינו רואה.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<void> waitFor(bool Function() done, String what) async {
    final clock = Stopwatch()..start();
    while (!done()) {
      if (clock.elapsed > const Duration(seconds: 10)) {
        fail('$what: lifecycle=${SchedulerBinding.instance.lifecycleState}');
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  testWidgets('a minimised window hides the app, so animations stop drawing', (
    tester,
  ) async {
    expect(Platform.isWindows, isTrue, reason: 'Run with -d windows.');
    await windowManager.ensureInitialized();
    await tester.pumpWidget(const SizedBox());
    await windowManager.show();
    await windowManager.focus();
    final binding = SchedulerBinding.instance;
    await waitFor(
      () => binding.lifecycleState != AppLifecycleState.hidden,
      'shown window is visible',
    );

    await windowManager.minimize();
    await waitFor(
      () => binding.lifecycleState == AppLifecycleState.hidden,
      'minimised window is hidden',
    );
    // בלי framesEnabled אנימציה אינה מבקשת פריימים (SchedulerBinding.scheduleFrame).
    expect(binding.framesEnabled, isFalse);

    await windowManager.restore();
    await windowManager.focus();
    await waitFor(
      () => binding.lifecycleState != AppLifecycleState.hidden,
      'restored window is visible',
    );
    expect(binding.framesEnabled, isTrue);
  });
}
