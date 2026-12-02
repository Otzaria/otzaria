import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/slow_book_link_read_log.dart';
import 'package:otzaria/migration/database/untrusted_database.dart';

void _failWorkerStartup() => throw StateError('worker startup failure');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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

  test('a synchronous report failure does not escape the logger', () {
    SlowBookLinkReadLog.reportForTesting = (_) =>
        throw StateError('log failed');
    expect(
      () => SlowBookLinkReadLog.record(
        arguments: arguments,
        elapsed: const Duration(seconds: 2),
        completed: true,
      ),
      returnsNormally,
    );
  });

  test('a report failure preserves the original fallback error', () async {
    final readError = StateError('read failed');
    DbReadWorker.workerSetUpForTesting = _failWorkerStartup;
    addTearDown(() => DbReadWorker.workerSetUpForTesting = null);
    addTearDown(DbReadWorker.disposeForTesting);
    SlowBookLinkReadLog.reportForTesting = (details) {
      reports.add(details);
      throw StateError('log failed');
    };

    await expectLater(
      DatabaseLibraryProvider.loadOnReadWorkerForTesting<int>(
        trustedDbTarget('unused'),
        'linksRange',
        arguments,
        () async {
          await Future<void>.delayed(const Duration(seconds: 2));
          throw readError;
        },
      ),
      throwsA(same(readError)),
    );
    expect(reports.single, containsPair('ReadPath', 'fallback'));
    expect(reports.single, containsPair('Completed', 'false'));
  });

  test('repeated slow reads produce at most twenty records per isolate', () {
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
