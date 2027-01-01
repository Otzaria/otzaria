/// סטטיסטיקת הפריימים של מצב המפתחים: דגימות, חלון הסטטיסטיקה ורענוני
/// האומדנים של הרשימות.
library;

import 'package:flutter/foundation.dart';
import 'package:otzaria/core/diagnostics/developer_diagnostics.dart';
import 'package:otzaria/core/diagnostics/process_tree_sampler.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

/// One presented frame, in milliseconds.
@immutable
class FrameSample {
  const FrameSample(this.buildMs, this.rasterMs, this.totalMs);

  final double buildMs;
  final double rasterMs;
  final double totalMs;
}

/// Refreshes of estimated item extents during one tick, summed over lists.
@immutable
class EstimateRefreshWindow {
  const EstimateRefreshWindow({
    this.count = 0,
    this.totalMs,
    this.items = 0,
    this.deferred = 0,
    this.skipped = 0,
  });

  final int count;

  /// Null when a list refreshed more than once: only its last duration is known.
  final double? totalMs;
  final int items;
  final int deferred;
  final int skipped;

  bool get isEmpty => count == 0 && deferred == 0 && skipped == 0;

  Map<String, Object?> toJson() => {
    'count': count,
    if (totalMs != null) 'totalMs': totalMs,
    'items': items,
    'deferred': deferred,
    'skipped': skipped,
  };
}

/// Sums the change from each `before` (null for a new list) to its `after`.
EstimateRefreshWindow estimateRefreshDelta(
  Iterable<(EstimateRefreshStats?, EstimateRefreshStats)> lists,
) {
  var count = 0, items = 0, deferred = 0, skipped = 0;
  var totalMicros = 0;
  var exact = true;
  for (final (before, after) in lists) {
    final refreshes = after.refreshCount - (before?.refreshCount ?? 0);
    deferred += after.deferredResizeCount - (before?.deferredResizeCount ?? 0);
    skipped += after.skippedResizeCount - (before?.skippedResizeCount ?? 0);
    if (refreshes <= 0) continue;
    count += refreshes;
    items += refreshes * after.lastRefreshItemCount;
    if (refreshes > 1) exact = false;
    totalMicros += after.lastRefreshDuration.inMicroseconds;
  }
  return EstimateRefreshWindow(
    count: count,
    totalMs: exact && count > 0 ? roundToTenth(totalMicros / 1000) : null,
    items: items,
    deferred: deferred,
    skipped: skipped,
  );
}

/// Frame statistics over the sliding window shown in the panel and logged.
@immutable
class FrameStats {
  const FrameStats({
    this.framesPerSecond = 0,
    this.buildAvgMs,
    this.buildMaxMs,
    this.rasterAvgMs,
    this.rasterMaxMs,
    this.slowInWindow = 0,
    this.slowTotal = 0,
    this.rssMb = 0,
    this.peakRssMb = 0,
    this.topRebuilds = const [],
    this.processes,
    this.estimates,
    this.dbReads,
  });

  final int framesPerSecond;
  final double? buildAvgMs;
  final double? buildMaxMs;
  final double? rasterAvgMs;
  final double? rasterMaxMs;
  final int slowInWindow;
  final int slowTotal;
  final int rssMb;
  final int peakRssMb;

  /// Widget types rebuilt most often in the window. Debug builds only.
  final List<MapEntry<String, int>> topRebuilds;

  /// הדגימה האחרונה של עץ התהליכים, או null כשאין (כבוי, לפני reveal, או
  /// פלטפורמה בלי מימוש).
  final ProcessTreeSample? processes;

  /// Estimate refreshes of the reader lists since the previous tick, if any.
  final EstimateRefreshWindow? estimates;

  /// בייטים בתור הם אומדן תיאורי בקשות, ולא נפח תוצאות או זיכרון התהליך.
  final Map<String, int>? dbReads;

  Map<String, Object?> toJson({bool includeProcesses = true}) => {
    'fps': framesPerSecond,
    'buildAvgMs': buildAvgMs,
    'buildMaxMs': buildMaxMs,
    'rasterAvgMs': rasterAvgMs,
    'rasterMaxMs': rasterMaxMs,
    'slowInWindow': slowInWindow,
    'slowTotal': slowTotal,
    'rssMb': rssMb,
    'peakRssMb': peakRssMb,
    if (topRebuilds.isNotEmpty)
      'rebuilds': {for (final e in topRebuilds) e.key: e.value},
    if (includeProcesses && processes != null) 'processes': processes!.toJson(),
    if (estimates != null) 'estimates': estimates!.toJson(),
    if (dbReads != null) 'dbReads': dbReads,
  };
}

/// Computes window statistics from [samples] presented during [window].
FrameStats computeFrameStats(
  List<FrameSample> samples, {
  required Duration window,
  required int slowTotal,
  int rssMb = 0,
  int peakRssMb = 0,
  List<MapEntry<String, int>> topRebuilds = const [],
  ProcessTreeSample? processes,
  EstimateRefreshWindow? estimates,
  Map<String, int>? dbReads,
}) {
  double? avg(Iterable<double> v) =>
      v.isEmpty ? null : roundToTenth(v.reduce((a, b) => a + b) / v.length);
  double? max(Iterable<double> v) =>
      v.isEmpty ? null : roundToTenth(v.reduce((a, b) => a > b ? a : b));
  final build = samples.map((s) => s.buildMs);
  final raster = samples.map((s) => s.rasterMs);
  return FrameStats(
    framesPerSecond: (samples.length * 1000 / window.inMilliseconds).round(),
    buildAvgMs: avg(build),
    buildMaxMs: max(build),
    rasterAvgMs: avg(raster),
    rasterMaxMs: max(raster),
    slowInWindow: samples
        .where((s) => s.totalMs > DeveloperDiagnostics.frameBudgetMs)
        .length,
    slowTotal: slowTotal,
    rssMb: rssMb,
    peakRssMb: peakRssMb,
    topRebuilds: topRebuilds,
    processes: processes,
    estimates: estimates == null || estimates.isEmpty ? null : estimates,
    dbReads: dbReads,
  );
}

double roundToTenth(double v) => (v * 10).round() / 10;
