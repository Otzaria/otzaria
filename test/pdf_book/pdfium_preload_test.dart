import 'dart:async';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/pdf_book/utils/pdfium_preload.dart';
import 'package:pdfrx/pdfrx.dart';
// ignore: implementation_imports
import 'package:pdfrx_engine/src/native/worker.dart' show BackgroundWorker;

class _OpenReached implements Exception {}

class _FakeEntryFunctions implements PdfrxEntryFunctions {
  final calls = <String>[];

  @override
  Future<void> init() async => calls.add('init');

  @override
  Future<PdfDocument> openFile(
    String filePath, {
    PdfPasswordProvider? passwordProvider,
    bool firstAttemptByEmptyPassword = true,
    bool useProgressiveLoading = false,
  }) async {
    calls.add('openFile:$filePath');
    throw _OpenReached();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CooperativeEntryFunctions extends _FakeEntryFunctions
    implements PdfrxCooperativeTaskRunner {
  @override
  Future<R> computeCooperativeTask<M, R>(
    BackgroundWorkerTask<R> Function(M message, int? nativeDocumentHandle)
    createTask,
    M message, {
    PdfDocument? document,
    BackgroundWorkerPriority? priority,
  }) {
    calls.add('cooperative:$message');
    return BackgroundWorker.computeTask(
      (M message) => createTask(message, null),
      message,
    );
  }
}

class _WorkerTask extends BackgroundWorkerTask<String> {
  _WorkerTask(this.message, [int? _]);

  final String message;
  late final String _result;

  @override
  bool run() {
    _result = '${Isolate.current.debugName}:$message';
    return true;
  }

  @override
  String get result => _result;

  @override
  void dispose() {}
}

void main() {
  test(
    'cooperative work waits for preload and runs on the PDFium worker',
    () async {
      final inner = _CooperativeEntryFunctions();
      final preload = Completer<void>();
      final PdfrxEntryFunctions gate = PdfiumPreloadGate(
        inner,
        () => preload.future,
      );
      expect(gate, isA<PdfrxCooperativeTaskRunner>());
      final operation = (gate as PdfrxCooperativeTaskRunner)
          .computeCooperativeTask(_WorkerTask.new, 'export');
      await pumpEventQueue();
      expect(inner.calls, isEmpty);

      preload.complete();
      expect(await operation, 'PdfrxEngineWorker:export');
      expect(inner.calls, ['cooperative:export']);
    },
  );

  test('preload gate preserves a noncooperative backend', () {
    expect(
      PdfiumPreloadGate(_FakeEntryFunctions(), () async {}),
      isNot(isA<PdfrxCooperativeTaskRunner>()),
    );
  });

  test('open waits for the pdfium preload to finish', () async {
    final inner = _FakeEntryFunctions();
    final preload = Completer<void>();
    final gate = PdfiumPreloadGate(inner, () => preload.future);

    final open = gate.openFile('a.pdf');
    await pumpEventQueue();
    expect(inner.calls, isEmpty);

    preload.complete();
    await expectLater(open, throwsA(isA<_OpenReached>()));
    expect(inner.calls, ['openFile:a.pdf']);
  });

  test('a failed preload does not block the open', () async {
    final inner = _FakeEntryFunctions();
    final gate = PdfiumPreloadGate(
      inner,
      () => Future<void>.error(StateError('LoadLibraryW failed')),
    );

    await gate.init();
    expect(inner.calls, ['init']);
  });

  test('preload runs once for all calls', () async {
    final inner = _FakeEntryFunctions();
    var preloads = 0;
    final gate = PdfiumPreloadGate(inner, () async => preloads++);

    await Future.wait([gate.init(), gate.init()]);
    await expectLater(gate.openFile('b.pdf'), throwsA(isA<_OpenReached>()));
    expect(preloads, 1);
  });
}
