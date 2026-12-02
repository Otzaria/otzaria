import 'package:otzaria/indexing/bloc/indexing_state.dart';

/// מצב העבודה האחרון, בלי שמות ספרים או תוכן שגיאות.
class IndexingDiagnostics {
  static final instance = IndexingDiagnostics();

  IndexingState? _state;

  void update(IndexingState state) => _state = state;

  void clear(IndexingState state) {
    if (identical(_state, state)) _state = null;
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
        IndexingComplete() => 'complete',
        IndexingStopped() => 'stopped',
        IndexingError() => 'error',
      },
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

  Map<String, Object?> collect() => {
    'active': [
      for (final phase in _active)
        {'phase': phase.name, 'elapsedMs': phase.clock.elapsedMilliseconds},
    ],
    'last': {
      for (final entry in _phases.entries) entry.key: {...entry.value},
    },
  };
}
