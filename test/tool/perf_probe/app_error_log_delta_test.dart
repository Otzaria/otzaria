import 'package:flutter_test/flutter_test.dart';

import '../../../integration_test/support/app_error_log_delta.dart';

void main() {
  const before = '=== FlutterError 2026-12-01T00:00:00Z ===\nold\n';
  const slow =
      '=== Slow startup 2026-12-06T14:00:00Z ===\n'
      'Version: 0.30.0\n'
      'Window shown after: 22773ms\n'
      'Measured from Dart main(); native/engine startup before it is not '
      'included. A gap between one phase end and the next start is time '
      'spent outside the measured phases.\n'
      'Phases (start → duration):\n'
      '  searchEngine: @0ms 10938ms\n\n';
  const error = '=== Unhandled Error 2026-12-06T14:01:00Z ===\nboom\n';

  test('a Slow startup record alone is not an app error', () {
    expect(appErrorsAddedDuringProbe(before, before + slow), isEmpty);
  });

  test('the diagnostic may include marks and Windows line endings', () {
    final marked = slow.replaceFirst(
      '10938ms\n\n',
      '10938ms\nMarks:\n  reveal: @22773ms\n\n',
    );
    expect(
      appErrorsAddedDuringProbe(
        before,
        before + marked.replaceAll('\n', '\r\n'),
      ),
      isEmpty,
    );
  });

  test('a real error is kept, also next to a Slow startup record', () {
    final added = appErrorsAddedDuringProbe(before, before + slow + error);
    expect(added, startsWith('=== Unhandled Error'));
    expect(added, contains('boom'));
    expect(added, isNot(contains('Slow startup')));
  });

  test('unknown or incomplete records still fail', () {
    for (final entry in [
      slow.replaceFirst('Slow startup ', 'Slow startup failure '),
      slow.replaceFirst('2026-12-06T14:00:00Z', 'missing-timestamp'),
      slow.trimRight(),
      slow.replaceFirst('searchEngine: @0ms 10938ms', 'Exception: failed'),
      slow.replaceFirst('Phases (start → duration):\n', ''),
      '=== Slow startup 2026-12-06T14:00:00Z ===\nException: failed\n\n',
    ]) {
      expect(appErrorsAddedDuringProbe(before, before + entry), isNotEmpty);
    }
  });

  test('unstructured text after a complete diagnostic is an error', () {
    expect(
      appErrorsAddedDuringProbe(before, '$before${slow}native failure'),
      'native failure',
    );
  });

  test('an unchanged log adds nothing', () {
    expect(appErrorsAddedDuringProbe(before, before), isEmpty);
  });

  test('a rewritten log is compared as a whole', () {
    expect(appErrorsAddedDuringProbe(before, error), contains('boom'));
    expect(appErrorsAddedDuringProbe(before, ''), contains('rewritten'));
  });
}
