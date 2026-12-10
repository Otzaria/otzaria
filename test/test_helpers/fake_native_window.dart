import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nativeapi/nativeapi.dart' as nativeapi;
import 'package:window_manager/legacy.dart';

/// חלון nativeapi מדומה ב-Dart, ש-`windowManager` (0.7) נקשר אליו בבדיקות.
/// [calls] רושם כל פעולה בשם המתודה של ערוץ 0.5.x, כמו שהבדיקות אימתו קודם.
class FakeNativeWindow extends nativeapi.Window {
  /// [calls] משותף כשהבדיקה רושמת יחד גם ערוצים אחרים, לפי הסדר.
  FakeNativeWindow({List<String>? calls})
    : calls = calls ?? [],
      super.borrowed(0);

  final List<String> calls;

  bool visible = false;
  bool maximized = false;
  bool minimized = false;
  bool fullScreen = false;
  bool focused = false;
  bool resizable = true;
  bool frameless = false;
  bool? lastWindowButtonVisibility;
  nativeapi.TitleBarStyle? lastTitleBarStyle;
  nativeapi.Rectangle rect = const nativeapi.Rectangle(
    x: 0,
    y: 0,
    width: 800,
    height: 600,
  );

  FutureOr<void> Function(nativeapi.WindowEvent)? _listener;

  @override
  nativeapi.WindowId get id => 0;

  /// מוסר אירוע נייטיבי ל-`windowManager`, כמו שהמערכת הייתה מוסרת.
  Future<void> fire(nativeapi.WindowEvent event) async {
    await _listener?.call(event);
  }

  @override
  nativeapi.ListenerId addListener(
    FutureOr<void> Function(nativeapi.WindowEvent) callback,
  ) {
    _listener = callback;
    return 1;
  }

  @override
  bool removeListener(nativeapi.ListenerId listenerId) {
    _listener = null;
    return true;
  }

  @override
  bool get isVisible => visible;

  /// כמה פעמים נשאל מצב המיקסום.
  int maximizedReads = 0;

  @override
  bool get isMaximized {
    maximizedReads++;
    return maximized;
  }

  @override
  bool get isMaximizedVertically => false;
  @override
  bool get isMinimized => minimized;
  @override
  bool get isFullScreen => fullScreen;
  @override
  bool get isFocused => focused;
  @override
  bool get isResizable => resizable;
  @override
  bool get isFrameless => frameless;
  @override
  nativeapi.Rectangle get bounds => rect;
  @override
  nativeapi.Size get size =>
      nativeapi.Size(width: rect.width, height: rect.height);
  @override
  nativeapi.Point get position => nativeapi.Point(x: rect.x, y: rect.y);

  @override
  void show() {
    calls.add('show');
    visible = true;
  }

  @override
  void showInactive() {
    calls.add('showInactive');
    visible = true;
  }

  @override
  void hide() {
    calls.add('hide');
    visible = false;
  }

  @override
  void focus() => calls.add('focus');
  @override
  void blur() => calls.add('blur');

  @override
  void minimize() {
    calls.add('minimize');
    minimized = true;
  }

  @override
  void maximize() {
    calls.add('maximize');
    maximized = true;
  }

  @override
  void unmaximize() {
    calls.add('unmaximize');
    maximized = false;
  }

  @override
  void restore() {
    calls.add('restore');
    minimized = false;
  }

  @override
  set isFullScreen(bool value) {
    calls.add('setFullScreen');
    fullScreen = value;
  }

  @override
  set bounds(nativeapi.Rectangle value) {
    calls.add('setBounds');
    rect = value;
  }

  @override
  bool animateBounds(nativeapi.Rectangle bounds) => false;

  @override
  void setSize(nativeapi.Size size, bool animate) {
    calls.add('setSize');
    rect = nativeapi.Rectangle(
      x: rect.x,
      y: rect.y,
      width: size.width,
      height: size.height,
    );
  }

  @override
  set position(nativeapi.Point value) {
    calls.add('setPosition');
    rect = nativeapi.Rectangle(
      x: value.x,
      y: value.y,
      width: rect.width,
      height: rect.height,
    );
  }

  @override
  set minimumSize(nativeapi.Size value) => calls.add('setMinimumSize');
  @override
  set maximumSize(nativeapi.Size value) => calls.add('setMaximumSize');
  @override
  set isResizable(bool value) {
    calls.add('setResizable');
    resizable = value;
  }

  @override
  set title(String value) => calls.add('setTitle');

  @override
  set titleBarStyle(nativeapi.TitleBarStyle value) {
    calls.add('setTitleBarStyle');
    lastTitleBarStyle = value;
  }

  @override
  set isWindowControlButtonsVisible(bool value) =>
      lastWindowButtonVisibility = value;

  @override
  void startDragging() => calls.add('startDragging');

  final List<nativeapi.ResizeEdge> resizeEdges = [];

  @override
  void startResizing(nativeapi.ResizeEdge edge) {
    calls.add('startResizing');
    resizeEdges.add(edge);
  }

  @override
  bool close() {
    calls.add('close');
    return true;
  }
}

/// קושר את `windowManager` ל-[window] עד סוף הבדיקה.
FakeNativeWindow bindFakeNativeWindow([FakeNativeWindow? window]) {
  final fake = window ?? FakeNativeWindow();
  windowManager.debugBindWindow(fake);
  addTearDown(() => windowManager.debugBindWindow(null));
  return fake;
}
