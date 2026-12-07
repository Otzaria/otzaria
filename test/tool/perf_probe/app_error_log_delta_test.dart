import 'package:flutter_test/flutter_test.dart';

import '../../../integration_test/support/app_error_log_delta.dart';

void main() {
  const before = '=== FlutterError 2026-12-01T00:00:00Z ===\nold\n';
  const slow =
      '=== Slow startup 2026-12-06T14:00:00Z ===\nWindow shown after: 22773ms\n';
  const error = '=== Unhandled Error 2026-12-06T14:01:00Z ===\nboom\n';

  test('a Slow startup record alone is not an app error', () {
    expect(appErrorsAddedDuringProbe(before, before + slow), isEmpty);
  });

  test('a real error is kept, also next to a Slow startup record', () {
    final added = appErrorsAddedDuringProbe(before, before + slow + error);
    expect(added, startsWith('=== Unhandled Error'));
    expect(added, contains('boom'));
    expect(added, isNot(contains('Slow startup')));
  });

  test('an unchanged log adds nothing', () {
    expect(appErrorsAddedDuringProbe(before, before), isEmpty);
  });

  test('a rewritten log is compared as a whole', () {
    expect(appErrorsAddedDuringProbe(before, error), contains('boom'));
  });
}
