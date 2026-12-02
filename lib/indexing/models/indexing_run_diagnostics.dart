import 'dart:io';

import 'package:equatable/equatable.dart';
import 'package:otzaria/indexing/models/indexing_resource_policy.dart';

enum IndexingStage {
  preparation,
  scan,
  sourceLoading,
  engine,
  pdfExtraction,
  commit,
  optimize,
}

enum IndexingCounter {
  // כתיבות שהמנוע אישר; ביטול או התאוששות עשויים להסירן בהמשך.
  documents,
  pdfPages,
  droppedPdfPages,
  prefetchedPdfBooks,
}

/// החלטת משאבים והדגימה שעליה היא מבוססת, ללא נתוני ספרים אישיים.
class IndexingResourceDecision extends Equatable {
  IndexingResourceDecision(IndexingResourcePolicy policy, this.mode)
    : reason = policy.reason(mode),
      cpuCount = policy.cpuCount,
      totalRamMb = policy.totalRamMb,
      availableRamMb = policy.availableRamMb;

  final IndexingResourceMode mode;
  final IndexingResourceReason reason;
  final int cpuCount;
  final int? totalRamMb;
  final int? availableRamMb;

  @override
  List<Object?> get props => [
    mode,
    reason,
    cpuCount,
    totalRamMb,
    availableRamMb,
  ];
}

/// זמני עבודה עשויים לחפוף בגלל חילוץ מוקדם; סכומם אינו זמן הריצה.
class IndexingRunDiagnostics extends Equatable {
  IndexingRunDiagnostics({
    Map<IndexingStage, Duration> stageTimes = const {},
    Map<IndexingCounter, int> counters = const {},
    List<IndexingResourceDecision> resourceDecisions = const [],
    this.recoveryStarted = false,
  }) : stageTimes = Map.unmodifiable(stageTimes),
       counters = Map.unmodifiable(counters),
       resourceDecisions = List.unmodifiable(resourceDecisions);

  final Map<IndexingStage, Duration> stageTimes;
  final Map<IndexingCounter, int> counters;
  final List<IndexingResourceDecision> resourceDecisions;
  final bool recoveryStarted;

  @override
  List<Object?> get props => [
    stageTimes,
    counters,
    resourceDecisions,
    recoveryStarted,
  ];
}

/// אוסף מקומי לריצה; תמונת מצב אינה משתנה כשעבודת רקע מסתיימת מאוחר.
class IndexingRunDiagnosticsCollector {
  final bool _measureEnabled =
      Platform.environment['OTZARIA_DIAGNOSTICS_MEASURE'] != 'off';
  final _stageTimes = <IndexingStage, Duration>{};
  final _counters = <IndexingCounter, int>{};
  final _resourceDecisions = <IndexingResourceDecision>[];
  IndexingResourcePolicy? _lastPolicy;
  bool recoveryStarted = false;

  void addTime(IndexingStage stage, Duration elapsed) {
    _stageTimes.update(
      stage,
      (value) => value + elapsed,
      ifAbsent: () => elapsed,
    );
  }

  Future<T> measure<T>(IndexingStage stage, Future<T> Function() action) =>
      _measureEnabled ? _measureTimed(stage, action) : action();

  Future<T> _measureTimed<T>(
    IndexingStage stage,
    Future<T> Function() action,
  ) async {
    final watch = Stopwatch()..start();
    try {
      return await action();
    } finally {
      addTime(stage, watch.elapsed);
    }
  }

  void increment(IndexingCounter counter, [int amount = 1]) {
    _counters.update(
      counter,
      (value) => value + amount,
      ifAbsent: () => amount,
    );
  }

  void recordResources(
    IndexingResourcePolicy policy,
    IndexingResourceMode mode,
  ) {
    if (identical(_lastPolicy, policy) &&
        _resourceDecisions.last.mode == mode) {
      return;
    }
    _lastPolicy = policy;
    final decision = IndexingResourceDecision(policy, mode);
    if (_resourceDecisions.isEmpty || _resourceDecisions.last != decision) {
      _resourceDecisions.add(decision);
    }
  }

  IndexingRunDiagnostics snapshot() => IndexingRunDiagnostics(
    stageTimes: _stageTimes,
    counters: _counters,
    resourceDecisions: _resourceDecisions,
    recoveryStarted: recoveryStarted,
  );
}
