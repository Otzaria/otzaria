/// קורא את מצב הטורים רק בהכנת דוח, בלי דגימה בזמן גלילה.
class PageShapeSyncDiagnostics {
  static const maxPanes = 4;
  static const maxPositions = 8;
  static const maxRanges = 4;

  final _panes = <Object, Map<String, Object?> Function()>{};

  void register(Object owner, Map<String, Object?> Function() capture) {
    _panes[owner] = capture;
  }

  void unregister(Object owner) => _panes.remove(owner);

  Map<String, Object?> collect() => {
    'paneCount': _panes.length,
    'truncated': _panes.length > maxPanes,
    'panes': [
      for (final capture in _panes.values.take(maxPanes)) _capture(capture),
    ],
  };

  Map<String, Object?> _capture(Map<String, Object?> Function() capture) {
    try {
      return capture();
    } catch (error) {
      // הודעת החריגה עלולה להכיל טקסט מהספר.
      return {'error': error.runtimeType.toString()};
    }
  }
}
