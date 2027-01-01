import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('WebView prewarm starts once per process and waits for reveal', () {
    final source = File(
      'lib/main.dart',
    ).readAsStringSync().replaceAll('\r\n', '\n');
    final tasks = File(
      'lib/startup/deferred_startup_tasks.dart',
    ).readAsStringSync().replaceAll('\r\n', '\n');
    final singletonsStart = source.indexOf(
      'Future<void> _initializeProcessSingletons()',
    );
    final singletons = source.substring(
      singletonsStart,
      source.indexOf('\n}\n', singletonsStart),
    );
    const invocation = 'unawaited(_runDeferredWebViewPrewarm());';
    expect(singletons, contains(invocation));
    expect(invocation.allMatches('$source$tasks'), hasLength(1));

    final start = tasks.indexOf('Future<void> _runDeferredWebViewPrewarm()');
    final deferred = tasks.substring(start, tasks.indexOf('\n}\n', start));
    expect(deferred, contains('!WebViewEnvironmentHolder.supportsPrewarm'));
    expect(deferred, isNot(contains('!Platform.isWindows')));
    final reveal = deferred.indexOf(
      '_mainWindowRevealedCompleter.future.timeout',
    );
    final prewarm = deferred.indexOf('WebViewEnvironmentHolder.prewarm(');
    expect(reveal, greaterThanOrEqualTo(0));
    expect(prewarm, greaterThan(reveal));
    expect(deferred, contains('hasEnabledPlugin'));
    expect(deferred, contains('_logNonFatalInitializationError'));
  });
}
