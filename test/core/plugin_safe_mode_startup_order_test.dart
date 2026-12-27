import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'crash detection does not block reveal and plugin work waits for it',
    () {
      final source = File('lib/main.dart').readAsStringSync();
      final bootstrapStart = source.indexOf(
        'Future<void> _initializeRestartableRuntime()',
      );
      final bootstrap = source.substring(
        bootstrapStart,
        source.indexOf(
          'Future<void> _logJobObjectContainmentFailure()',
          bootstrapStart,
        ),
      );
      expect(
        bootstrap,
        contains(
          'PluginSafeMode.ready = _runDeferredPluginSafeMode(previousPluginDecision);',
        ),
      );
      expect(bootstrap, isNot(contains('StartupCrashCounter.recordLaunch()')));
      expect(bootstrap, isNot(contains('await PluginSafeMode.ready')));
      final tasks = File(
        'lib/startup/deferred_startup_tasks.dart',
      ).readAsStringSync();
      final deferred = tasks.substring(
        tasks.indexOf('Future<void> _runDeferredPluginSafeMode('),
        tasks.indexOf('Future<void> _runDeferredStartupStability()'),
      );
      expect(
        deferred.indexOf('_mainWindowRevealedCompleter.future.timeout'),
        lessThan(deferred.indexOf('PluginSafeMode.initializeSession(')),
      );
      expect(deferred, contains("'pluginSafeMode'"));
      expect(deferred, contains('_logNonFatalInitializationError'));
    },
  );
}
