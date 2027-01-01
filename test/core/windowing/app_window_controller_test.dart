import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nativeapi/nativeapi.dart' as nativeapi;
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/core/windowing/window_manager_app_window_controller.dart';
import 'package:window_manager/window_manager.dart' show TitleBarStyle;

import '../../test_helpers/fake_native_window.dart';

/// החלון הנייטיבי מדומה (`windowManager.debugBindWindow`), ומאמתים שהפעולה
/// מגיעה למימוש המתאים. רצף הקריאות הפנימי תלוי בפלטפורמה ובמצב החלון.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> runnerCalls;
  late FakeNativeWindow window;

  setUp(() {
    runnerCalls = [];
    // ברירת המחדל היא חלון רגיל: לא ממוזער ולא במסך מלא. שני אלה משנים
    // את מסלול הביצוע של show() ו-startDragging().
    window = bindFakeNativeWindow()
      ..visible = true
      ..maximized = true
      ..rect = const nativeapi.Rectangle(x: 1, y: 2, width: 3, height: 4);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(RunnerWindowChannel.channel, (call) async {
          runnerCalls.add(call.method);
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(RunnerWindowChannel.channel, null);
  });

  const controller = WindowManagerAppWindowController();

  Future<void> expectReaches(
    Future<void> Function() action,
    String method,
  ) async {
    runnerCalls.clear();
    window.calls.clear();
    await action();
    expect(
      [...runnerCalls, ...window.calls],
      contains(method),
      reason: 'הפעולה לא הגיעה לחלון כ-$method',
    );
  }

  test('כל פעולה מגיעה לחלון', () async {
    await expectReaches(controller.show, 'show');
    await expectReaches(controller.focus, 'focus');
    await expectReaches(controller.minimize, 'minimize');
    await expectReaches(controller.maximize, 'maximize');
    await expectReaches(controller.unmaximize, 'unmaximize');
    await expectReaches(controller.startDragging, 'startDragging');
    await expectReaches(controller.close, 'close');
    // מחוץ ל-macOS `destroy` של 0.7 סוגר את החלון גם כשהסגירה מוגנת.
    await expectReaches(controller.quitApplication, 'close');
  });

  // center שואל את המסכים האמיתיים, ובלינוקס בלי תצוגה gtk_init מסיים את התהליך.
  final noLinuxDisplay =
      Platform.isLinux &&
      (Platform.environment['DISPLAY'] ?? '').isEmpty &&
      (Platform.environment['WAYLAND_DISPLAY'] ?? '').isEmpty;
  test(
    'center מגיע לחלון',
    () async {
      // ב-Windows ה-runner ממרכז בפיקסלים פיזיים; בשאר המערכות הספרייה מטפלת בכך.
      await expectReaches(
        controller.center,
        Platform.isWindows ? 'centerMainWindow' : 'setPosition',
      );
    },
    skip: noLinuxDisplay ? 'אין תצוגה' : false,
  );

  test('quitApplication ב-macOS מסיים את האפליקציה ולא רק סוגר חלון', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final previous = WindowManagerAppWindowController.terminateMacOSApplication;
    var terminated = 0;
    WindowManagerAppWindowController.terminateMacOSApplication = () =>
        terminated++;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      WindowManagerAppWindowController.terminateMacOSApplication = previous;
    });
    window.calls.clear();

    await controller.quitApplication();

    expect(terminated, 1);
    expect(window.calls, isNot(contains('close')));
  });

  test('show משחזר חלון ממוזער לפני שהוא מציג אותו', () async {
    window
      ..minimized = true
      ..visible = false
      ..calls.clear();

    await controller.show();

    expect(window.calls, containsAllInOrder(['restore', 'show']));
  });

  test('startDragging במסך מלא מגיע לחלון', () async {
    // ב-0.5.x הספרייה בלעה ב-Windows גרירה במסך מלא; ב-0.7 ההחלטה נייטיבית.
    window
      ..fullScreen = true
      ..calls.clear();

    await controller.startDragging();

    expect(window.calls, contains('startDragging'));
  });

  test('השאילתות מחזירות את מצב החלון', () async {
    window
      ..minimized = true
      ..fullScreen = true;

    expect(await controller.isVisible(), isTrue);
    expect(await controller.isMaximized(), isTrue);
    expect(await controller.isMinimized(), isTrue);
    expect(await controller.isFullScreen(), isTrue);

    window.visible = false;
    expect(await controller.isVisible(), isFalse);
  });

  test('setTitleBarStyle מעביר את windowButtonVisibility הלאה', () async {
    // שלושת אתרי הקריאה באפליקציה מעבירים false; אילו הערך היה נבלע,
    // כפתורי המערכת היו חוזרים לצד הכפתורים המותאמים.
    window.calls.clear();
    await controller.setTitleBarStyle(
      TitleBarStyle.hidden,
      windowButtonVisibility: false,
    );

    expect(window.calls, ['setTitleBarStyle']);
    expect(window.lastTitleBarStyle, TitleBarStyle.hidden);
    expect(window.lastWindowButtonVisibility, isFalse);
  });

  test('הגאומטריה מגיעה לחלון', () async {
    await expectReaches(
      () => controller.setBounds(const Rect.fromLTWH(1, 2, 3, 4)),
      'setBounds',
    );
    await expectReaches(
      () => controller.setSize(const Size(300, 400)),
      'setSize',
    );
    await expectReaches(
      () => controller.setMinimumSize(const Size(100, 200)),
      'setMinimumSize',
    );
    await expectReaches(() => controller.setFullScreen(true), 'setFullScreen');
    window.rect = const nativeapi.Rectangle(x: 1, y: 2, width: 3, height: 4);
    expect(await controller.getBounds(), const Rect.fromLTWH(1, 2, 3, 4));
  });
}
