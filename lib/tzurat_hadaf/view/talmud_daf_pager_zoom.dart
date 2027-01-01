part of 'talmud_daf_pager.dart';

extension _DafPagerZoom on TalmudDafPagerState {
  /// `width`, `page` או קנה מידה ידני, לפי ספר.
  String? get _zoomKey =>
      widget.settingsKey == null ? null : 'key-daf-zoom-${widget.settingsKey}';

  void _restoreZoom() {
    final key = _zoomKey;
    final saved = key == null ? null : Settings.getValue<String>(key);
    if (saved == 'page') _fitPageMode = true;
    final scale = double.tryParse(saved ?? '');
    if (scale != null && scale.isFinite && scale > 0) {
      _manualZoom = true;
      _restoreScale = scale;
    }
  }

  void _scheduleZoomSave() {
    if (!mounted || _zoomKey == null || !Settings.isInitialized) return;
    _zoomSaveTimer?.cancel();
    _zoomSaveTimer = Timer(const Duration(milliseconds: 500), _saveZoom);
  }

  void _saveZoom() {
    _zoomSaveTimer?.cancel();
    _zoomSaveTimer = null;
    final key = _zoomKey;
    if (key == null || !Settings.isInitialized) return;
    final value = _manualZoom
        ? _scale.toStringAsFixed(3)
        : (_fitPageMode ? 'page' : 'width');
    unawaited(Settings.setValue<String>(key, value));
  }

  double get _scale {
    final m = _transform.value.storage;
    return math.sqrt(m[0] * m[0] + m[1] * m[1]);
  }

  void _setTransform(double scale, Offset translation) {
    final g = _geometry;
    if (g == null) return;
    final t = g.constrain(translation, scale);
    _transform.value = Matrix4.identity()
      ..setTranslationRaw(t.dx, _mode == DafBookLayout.single ? 0 : t.dy, 0)
      ..scaleByDouble(scale, scale, scale, 1);
  }

  void _applyFit() {
    final g = _geometry;
    if (g == null) return;
    _fitPending = false;
    if (_manualZoom) {
      final t = _transform.value.getTranslation();
      final scale = _restoreScale ?? _scale;
      _restoreScale = null;
      _setTransform(
        scale.clamp(_minimumScale(g), TalmudDafPagerState.maxScale),
        Offset(t.x, t.y),
      );
      return;
    }
    final target = math.max(
      _minimumScale(g),
      _fitPageMode ? g.fitPage : g.fitWidth,
    );
    _setTransform(target, Offset(0, _transform.value.getTranslation().y));
  }

  void _fit(bool page) {
    _manualZoom = false;
    _restoreScale = null;
    _fitPageMode = page;
    _applyFit();
    _requestFocus();
    _scheduleZoomSave();
  }

  double _minimumScale(DafReaderGeometry g) => _mode == DafBookLayout.single
      ? math.max(
          math.min(.1, g.fitPage),
          _viewport.height / (g.scene.height * (continuousBudget - 2)),
        )
      : math.min(.1, g.fitPage);

  void _zoomBy(double factor) =>
      _zoomAt(_transform.toScene(_viewport.center(Offset.zero)), factor);

  void _zoomAt(Offset scenePoint, double factor) {
    final g = _geometry;
    if (g == null) return;
    _manualZoom = true;
    _restoreScale = null;
    _scheduleZoomSave();
    final s = _scale,
        next = (_scale * factor)
            .clamp(_minimumScale(g), TalmudDafPagerState.maxScale)
            .toDouble();
    final t = _transform.value.getTranslation();
    final screen = Offset(t.x, t.y) + scenePoint * s;
    if (_mode == DafBookLayout.single && next != s) {
      _continuous.anchorResizeAt(screen.dy.clamp(0, _viewport.height));
    }
    _setTransform(next, screen - scenePoint * next);
  }

  void _panBy(Offset delta) {
    if (_mode == DafBookLayout.single) _continuous.scrollBy(-delta.dy);
    final t = _transform.value.getTranslation();
    _setTransform(_scale, Offset(t.x, t.y) + delta);
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent ||
        event.kind == PointerDeviceKind.trackpad) {
      return;
    }
    if (_mode == DafBookLayout.single &&
        !HardwareKeyboard.instance.isControlPressed) {
      return;
    }
    GestureBinding.instance.pointerSignalResolver.register(event, (e) {
      final scroll = e as PointerScrollEvent;
      if (HardwareKeyboard.instance.isControlPressed) {
        _zoomAt(
          _transform.toScene(scroll.localPosition),
          math.exp(-scroll.scrollDelta.dy / 200),
        );
      } else {
        _panBy(-scroll.scrollDelta);
      }
    });
  }
}
