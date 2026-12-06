import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/core/diagnostics/developer_diagnostics.dart';

abstract interface class ResultPaintTrace {
  void painted();
}

/// Follows one lexical request from submission to painting its first result.
/// The engine emits the same request ID. Never retain a query or result payload.
class SearchPaintTrace implements ResultPaintTrace {
  SearchPaintTrace(this.requestId, this._elapsed, this._session);

  final int requestId;
  final Stopwatch _elapsed;
  final int _session;
  int? firstCountsUs;
  int? firstChunkUs;
  bool _painted = false;

  void cancel() => _painted = true;

  void countsReceived() => firstCountsUs ??= _elapsed.elapsedMicroseconds;
  void chunkReceived() => firstChunkUs ??= _elapsed.elapsedMicroseconds;

  @override
  void painted() {
    if (_painted || firstChunkUs == null) return;
    _painted = true;
    final diagnostics = DeveloperDiagnostics.instance;
    if (_session != diagnostics.collectionSession) return;
    diagnostics.recordEvent('search_first_paint', {
      'request_id': requestId,
      'first_counts_us': firstCountsUs,
      'first_chunk_us': firstChunkUs,
      'first_paint_us': _elapsed.elapsedMicroseconds,
    });
  }
}

/// Unlike lexical traces, native semantic traces do not carry an application
/// request ID. Use response latency from this exact page for the correlation.
class SemanticSearchPaintTrace implements ResultPaintTrace {
  SemanticSearchPaintTrace(this.searchId, this._session);

  static int _nextId = 0;
  final int _id = ++_nextId;
  final int searchId;
  final int _session;
  final Stopwatch _elapsed = Stopwatch()..start();
  int? _fetchStartUs;
  int? _firstPageUs;
  int? _engineLatencyMs;
  bool _finished = false;

  void fetching() => _fetchStartUs = _elapsed.elapsedMicroseconds;
  void received({int? engineLatencyMs}) {
    _firstPageUs = _elapsed.elapsedMicroseconds;
    _engineLatencyMs = engineLatencyMs;
  }

  void cancel() => _finished = true;

  @override
  void painted() {
    if (_finished || _firstPageUs == null) return;
    _finished = true;
    final diagnostics = DeveloperDiagnostics.instance;
    if (diagnostics.collectionSession != _session) return;
    diagnostics.recordEvent('semantic_search_first_paint', {
      'app_request_id': _id,
      'search_generation': searchId,
      'fetch_start_us': _fetchStartUs,
      'first_page_us': _firstPageUs,
      'debug_preview': _engineLatencyMs == null,
      if (_engineLatencyMs != null) 'engine_latency_ms': _engineLatencyMs,
      'first_paint_us': _elapsed.elapsedMicroseconds,
    });
  }
}

/// Lazy list builders also build offstage items. Record only a real paint.
class SearchResultPaintProbe extends SingleChildRenderObjectWidget {
  const SearchResultPaintProbe({
    super.key,
    required this.trace,
    required super.child,
  });

  final ResultPaintTrace trace;

  @override
  RenderProxyBox createRenderObject(BuildContext context) => _PaintProbe(trace);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderProxyBox renderObject,
  ) {
    (renderObject as _PaintProbe).trace = trace;
  }
}

class _PaintProbe extends RenderProxyBox {
  _PaintProbe(this.trace);
  ResultPaintTrace trace;

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    trace.painted();
  }
}
