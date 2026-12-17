import 'dart:collection';
import 'dart:ui' as ui;

/// המדדים שמשפיעים על פריסת הצילום ורזולוצייתו.
typedef TabThumbnailWindowMetrics = (ui.Size, double);

/// צילומים בבעלות חלון אחד; כל עותק לתצוגה מועבר לבעלות המבקש.
class TabThumbnailCache {
  TabThumbnailCache({
    required this.capture,
    this.windowMetrics,
    this.maxEntries = 12,
    this.maxBytes = 8 * 1024 * 1024,
  }) : assert(maxEntries > 0),
       assert(maxBytes > 0);

  static const _maxConcurrentCaptures = 2;

  final Future<ui.Image?> Function(Object tab) capture;

  /// מדדי החלון הנוכחיים, אם כבר זוהה חלון לצילום.
  final TabThumbnailWindowMetrics? Function()? windowMetrics;
  final int maxEntries;
  final int maxBytes;
  final _images = LinkedHashMap<Object, ui.Image>.identity();
  final _metrics = Map<Object, TabThumbnailWindowMetrics?>.identity();
  final _pending = Map<Object, Future<void>>.identity();
  final _requests = Map<Object, Object>.identity();
  Set<Object> _live = Set<Object>.identity();
  int _bytes = 0;
  int _capturesInFlight = 0;
  bool _disposed = false;

  int get length => _images.length;
  int get bytes => _bytes;

  void retainOnly(Iterable<Object> tabs) {
    if (_disposed) return;
    _live = Set<Object>.identity()..addAll(tabs);
    _requests.removeWhere((tab, _) => !_live.contains(tab));
    _pending.removeWhere((tab, _) => !_live.contains(tab));
    for (final tab in _images.keys.toList()) {
      if (!_live.contains(tab)) _remove(tab);
    }
  }

  ui.Image? cloneFor(Object tab) {
    if (_disposed) return null;
    if (_metrics[tab] != windowMetrics?.call()) _remove(tab);
    final image = _images.remove(tab);
    if (image == null) return null;
    _images[tab] = image;
    return image.clone();
  }

  Future<void> refresh(Object tab) {
    if (_disposed || !_live.contains(tab)) return Future<void>.value();
    final pending = _pending[tab];
    if (pending != null) return pending;
    if (_capturesInFlight >= _maxConcurrentCaptures) {
      return Future<void>.value();
    }
    _capturesInFlight++;
    final request = Object();
    _requests[tab] = request;
    final future = _capture(tab, request);
    _pending[tab] = future;
    return future;
  }

  Future<void> _capture(Object tab, Object request) async {
    try {
      final captured = Future<ui.Image?>.sync(() => capture(tab));
      final metrics = windowMetrics?.call();
      final image = await captured;
      if (image == null) return;
      if (_disposed ||
          !_live.contains(tab) ||
          !identical(_requests[tab], request) ||
          metrics != windowMetrics?.call()) {
        image.dispose();
        return;
      }
      final size = image.width * image.height * 4;
      if (size > maxBytes) {
        image.dispose();
        return;
      }
      _remove(tab);
      _images[tab] = image;
      _metrics[tab] = metrics;
      _bytes += size;
      while (_images.length > maxEntries || _bytes > maxBytes) {
        _remove(_images.keys.first);
      }
    } finally {
      _capturesInFlight--;
      if (identical(_requests[tab], request)) {
        _pending.remove(tab);
        _requests.remove(tab);
      }
    }
  }

  void _remove(Object tab) {
    _metrics.remove(tab);
    final image = _images.remove(tab);
    if (image == null) return;
    _bytes -= image.width * image.height * 4;
    image.dispose();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final image in _images.values) {
      image.dispose();
    }
    _images.clear();
    _metrics.clear();
    _requests.clear();
    _pending.clear();
    _live.clear();
    _bytes = 0;
  }
}
