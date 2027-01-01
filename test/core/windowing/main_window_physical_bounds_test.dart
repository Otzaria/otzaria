import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nativeapi/nativeapi.dart' as nativeapi;
import 'package:otzaria/core/windowing/multiview/view_window_native.dart';
import 'package:otzaria/core/windowing/window_manager_app_window_controller.dart';

import '../../test_helpers/fake_native_window.dart';

/// ב-Windows הראשי מטופל דרך ה-HWND שנקשר: גבולות פיזי חלקי DPR (ולא המרחב
/// הלוגי של nativeapi), וסגירה כ-WM_CLOSE שה-runner מחזיק.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final previousDpr = WindowManagerAppWindowController.devicePixelRatio;
  const controller = WindowManagerAppWindowController();
  late _PhysicalWindows physical;
  late FakeNativeWindow nativeWindow;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    physical = _PhysicalWindows();
    WindowManagerAppWindowController.physicalNative = physical;
    WindowManagerAppWindowController.debugHwndOverride = 0x1234;
    WindowManagerAppWindowController.devicePixelRatio = () => 1.5;
    // מה ש-nativeapi היה מחזיר לאותו חלון על משני 150% שמימין לראשי 100%.
    nativeWindow = bindFakeNativeWindow()
      ..rect = const nativeapi.Rectangle(
        x: 2106.67,
        y: 66.67,
        width: 800,
        height: 600,
      );
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    WindowManagerAppWindowController.physicalNative =
        const Win32ViewWindowNative();
    WindowManagerAppWindowController.debugHwndOverride = null;
    WindowManagerAppWindowController.devicePixelRatio = previousDpr;
  });

  test('getBounds מחזיר פיזי חלקי DPR ולא את המרחב של nativeapi', () async {
    physical.rect = const Rect.fromLTWH(2200, 100, 1200, 900);

    final bounds = await controller.getBounds();

    expect(bounds.left, closeTo(2200 / 1.5, 1e-9));
    expect(bounds.top, closeTo(100 / 1.5, 1e-9));
    expect(bounds.width, closeTo(800, 1e-9));
    expect(bounds.height, closeTo(600, 1e-9));
    expect(physical.hwnds, everyElement(0x1234));
  });

  test('setBounds מציב בפיקסלים פיזיים ולא דרך nativeapi', () async {
    await controller.setBounds(Rect.fromLTWH(2200 / 1.5, 100 / 1.5, 800, 600));

    expect(physical.writes, [const Rect.fromLTWH(2200, 100, 1200, 900)]);
    expect(nativeWindow.calls, isNot(contains('setBounds')));
  });

  test('מעבר ל-DPI אחר ששינה את הגודל מוחל שוב', () async {
    // WM_DPICHANGED של ה-runner מחיל את המלבן שהמערכת מציעה, לפי היחס בין ה-DPI.
    physical.afterFirstWrite = const Rect.fromLTWH(2200, 100, 1800, 1350);

    await controller.setBounds(Rect.fromLTWH(2200 / 1.5, 100 / 1.5, 800, 600));

    expect(physical.writes, [
      const Rect.fromLTWH(2200, 100, 1200, 900),
      const Rect.fromLTWH(2200, 100, 1200, 900),
    ]);
  });

  test('close שולח WM_CLOSE ל-runner ולא בקשת סגירה של nativeapi', () async {
    // בקשה של nativeapi שנכשלת מסתיימת ב-Application.quit, בלי מסלול הסגירה.
    final previous = WindowManagerAppWindowController.postWindowClose;
    final posted = <int>[];
    WindowManagerAppWindowController.postWindowClose = posted.add;
    addTearDown(
      () => WindowManagerAppWindowController.postWindowClose = previous,
    );

    await controller.close();

    expect(posted, [0x1234]);
    expect(nativeWindow.calls, isNot(contains('close')));
  });

  test('בלי חלון קשור נשאר המסלול של window_manager', () async {
    WindowManagerAppWindowController.debugHwndOverride = null;

    await controller.setBounds(const Rect.fromLTWH(1, 2, 3, 4));

    expect(physical.writes, isEmpty);
    expect(nativeWindow.calls, contains('setBounds'));
  });
}

class _PhysicalWindows implements ViewWindowNative {
  Rect? rect;
  Rect? afterFirstWrite;
  final List<Rect> writes = [];
  final List<int> hwnds = [];

  @override
  Rect? windowRect(int hwnd) {
    hwnds.add(hwnd);
    return rect;
  }

  // כמו SetWindowPos: פיקסלים שלמים.
  @override
  void setWindowRect(int hwnd, Rect value) {
    hwnds.add(hwnd);
    final placed = Rect.fromLTWH(
      value.left.roundToDouble(),
      value.top.roundToDouble(),
      value.width.roundToDouble(),
      value.height.roundToDouble(),
    );
    writes.add(placed);
    rect = writes.length == 1 ? afterFirstWrite ?? placed : placed;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
