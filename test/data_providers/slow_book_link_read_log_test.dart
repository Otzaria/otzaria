import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/slow_book_link_read_log.dart';

void main() {
  final reports = <Map<String, String?>>[];
  const arguments = <String, Object?>{
    'title': 'שבת',
    'startLineIndex': 300,
    'endLineIndex': 340,
  };
  setUp(() {
    reports.clear();
    SlowBookLinkReadLog.resetForTesting();
    SlowBookLinkReadLog.reportForTesting = reports.add;
  });
  tearDown(SlowBookLinkReadLog.resetForTesting);

  test('fast reads are silent and slow worker reads retain their context', () {
    SlowBookLinkReadLog.record(
      arguments: arguments,
      elapsed: const Duration(milliseconds: 1999),
      completed: true,
    );
    expect(reports, isEmpty);
    SlowBookLinkReadLog.record(
      arguments: arguments,
      elapsed: const Duration(seconds: 3),
      completed: true,
    );
    expect(reports.single, containsPair('Book', 'שבת'));
    expect(reports.single, containsPair('StartLine', '300'));
    expect(reports.single, containsPair('EndLine', '340'));
    expect(reports.single, containsPair('ReadPath', 'worker'));
    expect(reports.single, containsPair('TotalMs', '3000'));
    expect(reports.single, containsPair('WorkerWaitMs', '3000'));
    expect(reports.single, containsPair('FallbackMs', '0'));
    expect(reports.single, containsPair('Completed', 'true'));
  });

  test('fallback time is separated from worker wait, including failures', () {
    SlowBookLinkReadLog.record(
      arguments: arguments,
      elapsed: const Duration(seconds: 13),
      completed: false,
      fallbackAfter: const Duration(seconds: 10),
    );
    expect(reports.single, containsPair('ReadPath', 'fallback'));
    expect(reports.single, containsPair('WorkerWaitMs', '10000'));
    expect(reports.single, containsPair('FallbackMs', '3000'));
    expect(reports.single, containsPair('TotalMs', '13000'));
    expect(reports.single, containsPair('Completed', 'false'));
  });

  test('repeated slow reads produce at most twenty records per process', () {
    for (var i = 0; i < 30; i++) {
      SlowBookLinkReadLog.record(
        arguments: arguments,
        elapsed: const Duration(seconds: 3),
        completed: true,
      );
    }
    expect(reports, hasLength(20));
  });
}
