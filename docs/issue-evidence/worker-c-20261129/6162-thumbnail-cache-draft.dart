import 'dart:collection';
import 'dart:ui' as ui;

/// צילומים בבעלות רצועת כרטיסיות אחת; העותק שנמסר לתצוגה הוא בבעלותה.
class TabThumbnailCache {
  TabThumbnailCache({
    required this.capture,
    this.maxEntries = 12,
    this.maxBytes = 8 * 1024 * 1024,
  }) : assert(maxEntries > 0),
       assert(maxBytes > 0);

  final Future<ui.Image?> Function(Object tab) capture;
  final int maxEntries;
  final int maxBytes;
  final _images = LinkedHashMap<Object, ui.Image>.identity();
  final _pending = Map<Object, Future<void>>.identity();
  final _requests = Map<Object, Object>.identity();
  Set<Object> _live = Set<Object>.identity();
  int _bytes = 0;
  bool _disposed = false;

  int get length => _images.length;
  int get bytes => _bytes;

  /// רשימת הכרטיסיות היא גם גבול הבעלות של צילום שמסתיים מאוחר.
  void retainOnly(Iterable<Object> tabs) {
    if (_disposed) return;
    _live = Set<Object>.identity()..addAll(tabs);
    for (final tab in _images.keys.toList()) {
      if (!_live.contains(tab)) _remove(tab);
    }
    _requests.removeWhere((tab, _) => !_live.contains(tab));
    _pending.removeWhere((tab, _) => !_live.contains(tab));
  }

  /// העותק שומר על התמונה גם כשהמטמון מפנה את המקור.
  ui.Image? cloneFor(Object tab) {
    if (_disposed) return null;
    final image = _images.remove(tab);
    if (image == null) return null;
    _images[tab] = image;
    return image.clone();
  }

  Future<void> refresh(Object tab) {
    if (_disposed || !_live.contains(tab)) return Future<void>.value();
    final pending = _pending[tab];
    if (pending != null) return pending;
    final request = Object();
    _requests[tab] = request;
    final future = _capture(tab, request);
    _pending[tab] = future;
    return future;
  }

  Future<void> _capture(Object tab, Object request) async {
    try {
      final image = await Future<ui.Image?>.sync(() => capture(tab));
      if (image == null) return;
      if (_disposed ||
          !_live.contains(tab) ||
          !identical(_requests[tab], request)) {
        image.dispose();
        return;
      }
      final size = _imageBytes(image);
      if (size > maxBytes) {
        image.dispose();
        return;
      }
      _remove(tab);
      _images[tab] = image;
      _bytes += size;
      while (_images.length > maxEntries || _bytes > maxBytes) {
        _remove(_images.keys.first);
      }
    } finally {
      if (identical(_requests[tab], request)) _pending.remove(tab);
    }
  }

  static int _imageBytes(ui.Image image) => image.width * image.height * 4;

  void _remove(Object tab) {
    final image = _images.remove(tab);
    if (image == null) return;
    _bytes -= _imageBytes(image);
    image.dispose();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final image in _images.values) {
      image.dispose();
    }
    _images.clear();
    _requests.clear();
    _pending.clear();
    _live.clear();
    _bytes = 0;
  }
}
