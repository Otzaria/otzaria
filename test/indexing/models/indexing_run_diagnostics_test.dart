import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/indexing/models/indexing_resource_policy.dart';
import 'package:otzaria/indexing/models/indexing_run_diagnostics.dart';
import 'package:otzaria/indexing/models/indexing_run_result.dart';

void main() {
  const policy = IndexingResourcePolicy(
    cpuCount: 8,
    mobile: false,
    totalRamMb: 16000,
    availableRamMb: 6000,
  );

  test('snapshots retain their values when late background work finishes', () {
    final collector = IndexingRunDiagnosticsCollector()
      ..recoveryStarted = true
      ..addTime(IndexingStage.engine, const Duration(microseconds: 1500))
      ..increment(IndexingCounter.documents, 20)
      ..recordResources(policy, IndexingResourceMode.automatic);
    final first = collector.snapshot();
    collector
      ..addTime(IndexingStage.engine, const Duration(microseconds: 500))
      ..increment(IndexingCounter.documents, 3)
      ..recordResources(policy, IndexingResourceMode.economy);
    final last = collector.snapshot();
    expect(first.stageTimes[IndexingStage.engine]!.inMicroseconds, 1500);
    expect(first.counters[IndexingCounter.documents], 20);
    expect(first.resourceDecisions, hasLength(1));
    expect(last.stageTimes[IndexingStage.engine]!.inMicroseconds, 2000);
    expect(last.counters[IndexingCounter.documents], 23);
    expect(last.resourceDecisions, hasLength(2));
    expect(first.recoveryStarted, isTrue);
    expect(() => first.counters.clear(), throwsUnsupportedError);
    expect(() => first.stageTimes.clear(), throwsUnsupportedError);
    expect(() => first.resourceDecisions.clear(), throwsUnsupportedError);
  });

  test(
    'resource decisions suppress repeated samples but retain mode changes',
    () {
      final collector = IndexingRunDiagnosticsCollector()
        ..recordResources(policy, IndexingResourceMode.automatic)
        ..recordResources(policy, IndexingResourceMode.automatic)
        ..recordResources(policy, IndexingResourceMode.normal)
        ..recordResources(policy, IndexingResourceMode.automatic);
      expect(collector.snapshot().resourceDecisions, hasLength(3));
      expect(IndexingRunDiagnosticsCollector().snapshot().counters, isEmpty);
    },
  );

  test(
    'a failed measured operation keeps its elapsed work and original error',
    () async {
      final collector = IndexingRunDiagnosticsCollector();
      final error = StateError('source failure');
      await expectLater(
        collector.measure<void>(IndexingStage.sourceLoading, () async {
          throw error;
        }),
        throwsA(same(error)),
      );
      expect(
        collector.snapshot().stageTimes,
        contains(IndexingStage.sourceLoading),
      );
      expect(await collector.measure(IndexingStage.engine, () async => 42), 42);
    },
  );

  test(
    'cancelled results preserve diagnostics and include them in equality',
    () {
      IndexingRunResult result(int docs) => IndexingRunResult.cancelled(
        processedBooks: 1,
        totalBooks: 3,
        indexedBooks: 1,
        diagnostics: IndexingRunDiagnostics(
          counters: {IndexingCounter.documents: docs},
        ),
      );
      expect(result(3), result(3));
      expect(result(3), isNot(result(4)));
      expect(result(3).diagnostics!.counters[IndexingCounter.documents], 3);
      expect(result(3).completed, isFalse);
    },
  );
}
