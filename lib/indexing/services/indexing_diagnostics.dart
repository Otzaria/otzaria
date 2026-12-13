import 'package:otzaria/indexing/bloc/indexing_state.dart';

/// מצב העבודה של אינדקס החיפוש המשותף לכל החלונות בתהליך.
class IndexingDiagnostics {
  static final instance = IndexingDiagnostics();

  Object? _owner;
  IndexingState? _state;
  Map<String, int> _failureKinds = const {};

  void attach(Object owner, IndexingState state) {
    _owner = owner;
    update(owner, state);
  }

  void update(Object owner, IndexingState state) {
    if (!identical(_owner, owner)) return;
    _state = state;
    _failureKinds = const {};
    if (state is IndexingComplete && !state.isClean) {
      final counts = <String, int>{};
      for (final failure in state.failures) {
        final kind = failure.kind.name;
        counts[kind] = (counts[kind] ?? 0) + 1;
      }
      _failureKinds = Map.unmodifiable(counts);
    }
  }

  void clear(Object owner) {
    if (!identical(_owner, owner)) return;
    _owner = null;
    _state = null;
    _failureKinds = const {};
  }

  Map<String, Object?> collect() {
    final state = _state;
    return {
      'phase': switch (state) {
        null => 'notCreated',
        IndexingInitial() => 'initial',
        IndexingInProgress(isFinalizing: true) => 'finalizing',
        IndexingInProgress(isScanning: true) => 'scanning',
        IndexingInProgress() => 'indexing',
        IndexingComplete(isClean: false) => 'completeWithFailures',
        IndexingComplete() => 'complete',
        IndexingStopped() => 'stopped',
        IndexingError() => 'error',
      },
      if (_failureKinds.isNotEmpty) 'failureKinds': _failureKinds,
      if (state != null) ...{
        'booksProcessed': ?state.booksProcessed,
        'totalBooks': ?state.totalBooks,
        'creatingIndex': state.isCreatingIndex,
      },
      if (state is IndexingInProgress) ...{
        'paused': state.isPaused,
        'economy': state.isEconomy,
        'pdfPagesProcessed': ?state.pdfPagesProcessed,
        'pdfTotalPages': ?state.pdfTotalPages,
        if (state.pdfTotalPages != null) 'pdfPhase': state.pdfPhase.name,
      },
    };
  }
}

/// זמני פעולות האתחול הקיימות; נשמרת רק הריצה האחרונה וללא טיימר או IO.
class IndexLoadDiagnostics {
  final _phases = <String, Map<String, Object>>{};
  final _active = <({String name, Stopwatch clock})>[];

  Future<T> run<T>(Future<T> Function() action) {
    _phases.clear();
    return phase('initialize', action);
  }

  Future<T> phase<T>(
    String name,
    Future<T> Function() action, {
    bool Function(T value)? succeeded,
  }) async {
    final clock = Stopwatch()..start();
    final active = (name: name, clock: clock);
    _active.add(active);
    var completed = false;
    try {
      final result = await action();
      completed = succeeded?.call(result) ?? true;
      return result;
    } finally {
      clock.stop();
      _active.remove(active);
      _phases[name] = {
        'durationMs': clock.elapsedMilliseconds,
        'outcome': completed ? 'completed' : 'failed',
      };
    }
  }

  Map<String, Object?> collect({bool includeActiveElapsed = true}) => {
    'active': [
      for (final phase in _active)
        {
          'phase': phase.name,
          if (includeActiveElapsed)
            'elapsedMs': phase.clock.elapsedMilliseconds,
        },
    ],
    'last': {
      for (final entry in _phases.entries) entry.key: {...entry.value},
    },
  };
}
