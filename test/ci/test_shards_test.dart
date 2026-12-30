import 'package:flutter_test/flutter_test.dart';

import '../../tool/ci/test_shards.dart';

void main() {
  List<List<String>> split(
    List<String> files,
    Map<String, double> timings,
    int total,
  ) => [for (var i = 0; i < total; i++) shardFiles(files, timings, i, total)];

  test('every file lands in exactly one shard', () {
    final files = [for (var i = 0; i < 23; i++) 'test/f${i}_test.dart'];
    final shards = split(files, {}, 5);
    expect(shards.expand((s) => s).toList()..sort(), files..sort());
  });

  test('balances by recorded time, not by file count', () {
    final files = ['test/a', 'test/b', 'test/c', 'test/d'];
    final shards = split(files, {
      'test/a': 30,
      'test/b': 10,
      'test/c': 10,
      'test/d': 10,
    }, 2);
    expect(shards, [
      ['test/a'],
      ['test/b', 'test/c', 'test/d'],
    ]);
  });

  test('a file without a recorded time weighs the median', () {
    final files = ['test/a', 'test/b', 'test/c', 'test/new'];
    final shards = split(files, {'test/a': 1, 'test/b': 5, 'test/c': 9}, 2);
    expect(shards, [
      ['test/a', 'test/c'],
      ['test/b', 'test/new'],
    ]);
  });

  test('files that finish below timing precision still have a cost', () {
    final files = [for (var i = 0; i < 10; i++) 'test/f${i}_test.dart'];
    final shards = split(files, {for (final file in files) file: 0}, 5);
    expect(shards.map((shard) => shard.length), everyElement(2));
  });

  test('goldens are not sharded: they run in goldens_windows', () {
    expect(isShardedTestFile('test/widgets/foo_test.dart'), isTrue);
    expect(
      isShardedTestFile('test/goldens/app_dialog/app_dialog_golden_test.dart'),
      isFalse,
    );
    expect(
      isShardedTestFile('test/goldens/golden_comparator_test.dart'),
      isFalse,
    );
    expect(isShardedTestFile('test/widgets/helpers.dart'), isFalse);
  });

  test('responsive tests are not sharded: they run in responsive_ui', () {
    expect(
      isShardedTestFile(
        'test/design_system/responsive/responsive_dialogs_test.dart',
      ),
      isFalse,
    );
    expect(
      isShardedTestFile(
        'test/design_system/responsive/responsive_harness.dart',
      ),
      isFalse,
    );
    expect(isShardedTestFile('test/design_system/ui_lint_test.dart'), isTrue);
    expect(
      isShardedTestFile(
        'test/tools/calendar/calendar_screen_responsive_test.dart',
      ),
      isTrue,
    );
  });
}
