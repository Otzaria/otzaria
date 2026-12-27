import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/app_report/repository/app_report_collector.dart';
import 'package:otzaria/app_report/services/session_context_snapshot.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/indexing/models/indexing_run_result.dart';
import 'package:otzaria/indexing/models/pdf_indexing_progress.dart';
import 'package:otzaria/indexing/services/indexing_diagnostics.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('דוח ותמונת הפעלה אינם פותחים את האינדקס או קוראים ממנו', () async {
    var reads = 0;
    final provider = TantivyDataProvider.forTesting(
      open: false,
      loadIndexed: () async {
        reads++;
        return const [];
      },
    );
    final previous = TantivyDataProvider.instance;
    TantivyDataProvider.instance = provider;
    addTearDown(() => TantivyDataProvider.instance = previous);
    final report = await AppReportCollector(
      appInfoLoader: () async => {},
    ).collectDiagnostics();
    final indexing = report['indexing'] as Map;
    expect(indexing['providerCreated'], true);
    expect(indexing['index'], containsPair('initialized', false));
    expect(indexing['work'], {'phase': 'notCreated'});
    final tmp = await Directory.systemTemp.createTemp('index_snapshot_');
    addTearDown(() => tmp.delete(recursive: true));
    final snapshot = SessionContextSnapshot(path: '${tmp.path}/context.json');
    await snapshot.record();
    final saved = jsonDecode(await File(snapshot.path).readAsString()) as Map;
    expect(saved['indexing'], report['indexing']);
    await pumpEventQueue();
    expect(reads, 0);
    expect(provider.isInitialized.value, isFalse);
  });

  test('דוח על הפעלה קודמת אינו מייחס לה את מצב האינדקס הנוכחי', () async {
    final report = await AppReportCollector(
      appInfoLoader: () async => {},
      includeCurrentContext: false,
      previousRunContext: () async => {
        'indexing': {
          'providerCreated': true,
          'work': {'phase': 'scanning'},
        },
      },
    ).collectDiagnostics();
    expect(report, isNot(contains('indexing')));
    expect((report['previousRun'] as Map)['indexing'], {
      'providerCreated': true,
      'work': {'phase': 'scanning'},
    });
  });

  test('צילום ספק שממתין לאתחול אינו ממתין לאינדקס או קורא ממנו', () async {
    final pending = Completer<List<String>>();
    var reads = 0;
    final provider = TantivyDataProvider.forTesting(
      loadIndexed: () {
        reads++;
        return pending.future;
      },
    );
    await pumpEventQueue();
    final before = reads;
    expect(provider.collectDiagnostics()['initialized'], false);
    provider.isInitialized.value = true;
    provider.indexedFilePaths.add('/private/book.txt');
    provider.activeIndexPath = '/private/index';
    final snapshot = provider.collectDiagnostics();
    expect(snapshot, containsPair('indexedBooks', 1));
    expect(jsonEncode(snapshot), isNot(contains('private')));
    expect(reads, before);
    pending.complete(const []);
    await pumpEventQueue();
    await provider.dispose();
  });

  test('מצבי עבודה, מוני אפס ו-PDF נשמרים בלי פרטי שגיאה', () {
    final owner = Object();
    final diagnostics = IndexingDiagnostics()..attach(owner, IndexingInitial());
    for (final state in <IndexingState>[
      const IndexingInProgress(
        isScanning: true,
        booksProcessed: 0,
        totalBooks: 9,
      ),
      const IndexingInProgress(
        isPaused: true,
        isEconomy: true,
        pdfPagesProcessed: 0,
        pdfTotalPages: 10,
        pdfPhase: PdfIndexingPhase.retry,
      ),
      const IndexingInProgress(isFinalizing: true),
      const IndexingComplete(),
      IndexingStopped(),
      const IndexingError('/private/path: error'),
    ]) {
      diagnostics.update(owner, state);
      final snapshot = diagnostics.collect();
      expect(jsonEncode(snapshot), isNot(contains('/private')));
      if (state is IndexingInProgress && state.isScanning) {
        expect(snapshot['phase'], 'scanning');
        expect(snapshot['booksProcessed'], 0);
      }
      if (state is IndexingInProgress && state.pdfTotalPages != null) {
        expect(snapshot, containsPair('paused', true));
        expect(snapshot, containsPair('economy', true));
        expect(snapshot, containsPair('pdfPagesProcessed', 0));
        expect(snapshot, containsPair('pdfPhase', 'retry'));
      }
    }
    final replacement = Object();
    diagnostics.attach(replacement, const IndexingComplete());
    diagnostics.update(owner, IndexingStopped());
    diagnostics.clear(owner);
    expect(diagnostics.collect()['phase'], 'complete');
    diagnostics.clear(replacement);
    expect(diagnostics.collect()['phase'], 'notCreated');
  });

  test('סיום חלקי נבדל מסיום מלא לפי סוגי הכשלים', () {
    final owner = Object();
    final diagnostics = IndexingDiagnostics()..attach(owner, IndexingInitial());
    diagnostics.update(
      owner,
      IndexingComplete(
        failures: [
          for (final kind in [
            IndexingFailureKind.partialPdf,
            IndexingFailureKind.timeout,
            IndexingFailureKind.unreadableDocument,
          ])
            IndexingFailure(
              bookTitle: 'Private book',
              bookPath: '/private/book',
              kind: kind,
              error: 'Private error',
            ),
        ],
      ),
    );
    final snapshot = diagnostics.collect();
    expect(snapshot['phase'], 'completeWithFailures');
    expect(snapshot['failureKinds'], {
      'partialPdf': 1,
      'timeout': 1,
      'unreadableDocument': 1,
    });
    expect(jsonEncode(snapshot).toLowerCase(), isNot(contains('private')));
  });

  test('שלב ממתין גלוי ונשמר עם סיום, והריצה הבאה מחליפה את הקודמת', () async {
    final load = IndexLoadDiagnostics();
    final gate = Completer<int>();
    final running = load.run(() => load.phase('openIndex', () => gate.future));
    final active = load.collect()['active'] as List;
    expect(active.map((item) => (item as Map)['phase']), [
      'initialize',
      'openIndex',
    ]);
    expect(active.last, containsPair('elapsedMs', isNonNegative));
    final periodicSnapshot = load.collect(includeActiveElapsed: false);
    expect(periodicSnapshot['active'], [
      {'phase': 'initialize'},
      {'phase': 'openIndex'},
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(
      (load.collect()['active'] as List).last['elapsedMs'],
      greaterThan(active.last['elapsedMs']),
    );
    expect(load.collect(includeActiveElapsed: false), periodicSnapshot);
    gate.complete(7);
    expect(await running, 7);
    final finished = load.collect();
    expect(finished['active'], isEmpty);
    expect(
      (finished['last'] as Map)['openIndex'],
      containsPair('outcome', 'completed'),
    );
    await load.run(() async => 8);
    expect((load.collect()['last'] as Map).keys, ['initialize']);
    expect((finished['last'] as Map).keys, contains('openIndex'));
  });

  test('כשל נשמר בלי לשנות את השגיאה או לשמור את תוכנה', () async {
    final load = IndexLoadDiagnostics();
    final error = StateError('/private/index');
    await expectLater(
      load.run(() => load.phase<void>('openIndex', () async => throw error)),
      throwsA(same(error)),
    );
    expect(load.collect()['active'], isEmpty);
    expect(
      (load.collect()['last'] as Map)['openIndex'],
      containsPair('outcome', 'failed'),
    );
    expect(jsonEncode(load.collect()), isNot(contains('/private')));
  });

  test('פעולה שבולעת כשל ומחזירה false עדיין מתועדת ככשל', () async {
    final load = IndexLoadDiagnostics();
    expect(
      await load.run(
        () => load.phase(
          'indexedBooks',
          () async => false,
          succeeded: (result) => result,
        ),
      ),
      false,
    );
    expect(
      (load.collect()['last'] as Map)['indexedBooks'],
      containsPair('outcome', 'failed'),
    );
  });
}
