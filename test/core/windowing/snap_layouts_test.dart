import 'dart:async';
import 'dart:ui' show FlutterView;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/snap_layouts.dart';
import 'package:otzaria/core/windowing/app_virtual_window_frame.dart';
import 'package:otzaria/core/windowing/app_window_controller.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/core/windowing/window_manager_app_window_controller.dart';
import 'package:window_manager/window_manager.dart';
import 'package:otzaria/core/windowing/window_caption_hit_test.dart';

void main() {
  late List<Map<String, Object?>> sent;
  late bool supported;

  setUp(() {
    sent = [];
    supported = true;
    SnapLayoutsBridge.debugPlatformOverride = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SnapLayoutsBridge.channel, (call) async {
          sent.add((call.arguments as Map).cast<String, Object?>());
          return supported;
        });
  });

  tearDown(() {
    SnapLayoutsBridge.instance.debugReset();
    SnapLayoutsBridge.debugPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SnapLayoutsBridge.channel, null);
  });

  Future<void> nativeEvent(
    WidgetTester tester,
    Map<String, Object?> args,
  ) async {
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          SnapLayoutsBridge.channel.name,
          SnapLayoutsBridge.channel.codec.encodeMethodCall(
            MethodCall('maximizeButton', args),
          ),
          (_) {},
        );
    await tester.pump();
  }

  Widget app({
    int? window = 0,
    bool maximized = true,
    VoidCallback? onPressed,
    void Function(bool hovered, bool pressed)? onBuild,
    Widget? overlay,
  }) => Directionality(
    textDirection: TextDirection.ltr,
    child: Stack(
      children: [
        Positioned(
          left: 100,
          top: 0,
          width: 46,
          height: 32,
          child: SnapLayoutsMaximizeButton(
            window: window,
            maximized: maximized,
            onPressed: onPressed ?? () {},
            builder: (context, hovered, pressed) {
              onBuild?.call(hovered, pressed);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onPressed,
                child: const SizedBox.expand(),
              );
            },
          ),
        ),
        ?overlay,
      ],
    ),
  );

  for (final secondary in [false, true]) {
    for (final ratio in [1.0, 1.1, 1.5, 2.0]) {
      testWidgets(
        'restored ${secondary ? 'secondary' : 'main'} frame at $ratio preserves resize and Snap',
        (tester) async {
          tester.view.devicePixelRatio = ratio;
          addTearDown(tester.view.resetDevicePixelRatio);
          final window = _ResizeWindow();
          addTearDown(window.changes.dispose);
          Widget framed(Widget child) => secondary
              ? AppWindowScope(
                  controller: window,
                  geometry: const WindowManagerAppWindowController(),
                  child: AppVirtualWindowFrame(child: child),
                )
              : DragToResizeArea(
                  enableResizeEdges: const [
                    ResizeEdge.topLeft,
                    ResizeEdge.top,
                    ResizeEdge.topRight,
                  ],
                  child: child,
                );
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.rtl,
              child: framed(app(window: secondary ? 77 : 0, maximized: false)),
            ),
          );
          await tester.pump();
          expect(sent, isNotEmpty);
          expect(sent.last, {
            'hwnd': secondary ? 77 : 0,
            'left': (100 * ratio).round(),
            'top': (AppVirtualWindowFrame.edgeSize * ratio).ceil(),
            'right': (146 * ratio).round(),
            'bottom': (32 * ratio).round(),
          });

          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.rtl,
              child: framed(
                app(
                  window: secondary ? 77 : 0,
                  maximized: false,
                  overlay: Positioned(
                    left: 140,
                    top: 9,
                    width: 200,
                    height: 200,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {},
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(sent.last['right'], 0);
        },
      );
    }
  }

  testWidgets(
    'maximizing restores the full region and restoring reserves resize',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      final window = _ResizeWindow();
      addTearDown(window.changes.dispose);
      Future<void> show() async {
        await tester.pumpWidget(
          AppWindowScope(
            controller: window,
            geometry: const WindowManagerAppWindowController(),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: AppVirtualWindowFrame(
                child: app(maximized: window.maximized),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
      }

      await show();
      expect(sent.last['top'], AppVirtualWindowFrame.edgeSize);
      window.maximized = true;
      window.changes.notifyListeners();
      await show();
      expect(sent.last['top'], 0);
      expect(sent.last['right'], 146);
      window.maximized = false;
      window.changes.notifyListeners();
      await show();
      expect(sent.last['top'], AppVirtualWindowFrame.edgeSize);
      expect(sent.last['right'], 146);
    },
  );

  testWidgets('publishes the exposed button in physical pixels', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.5;
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(app());
    await tester.pump();

    expect(sent.last, {
      'hwnd': 0,
      'left': 150,
      'top': 0,
      'right': 219,
      'bottom': 48,
    });
  });

  testWidgets('a menu over one corner of the button disables Snap Layouts', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(app());
    await tester.pump();
    expect(sent.last['right'], 146);

    // מכסה רק את הפינה התחתונה הימנית; המרכז עדיין חשוף.
    await tester.pumpWidget(
      app(
        overlay: Positioned(
          left: 140,
          top: 28,
          width: 200,
          height: 200,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(sent.last, {
      'hwnd': 0,
      'left': 0,
      'top': 0,
      'right': 0,
      'bottom': 0,
    });

    await tester.pumpWidget(app());
    await tester.pump();
    expect(sent.last['right'], 146);
  });

  testWidgets('above a dialog barrier only content over the button disables', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => WindowCaptionHitTestScope(child: child!),
        home: Builder(
          builder: (c) {
            context = c;
            return Align(
              alignment: Alignment.topLeft,
              child: Padding(
                padding: const EdgeInsets.only(left: 100),
                child: SizedBox(
                  width: 46,
                  height: 32,
                  child: WindowCaptionRegion(
                    child: SnapLayoutsMaximizeButton(
                      window: 0,
                      maximized: true,
                      onPressed: () {},
                      builder: (context, hovered, pressed) => GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {},
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
    await tester.pump();
    expect(sent.last['right'], 146);

    // DD-16: שכבת ההחשכה אינה מכסה את הכפתור.
    showDialog<void>(
      context: context,
      builder: (_) => const Center(child: SizedBox(width: 50, height: 50)),
    );
    await tester.pumpAndSettle();
    expect(sent.last['right'], 146);
    Navigator.of(context).pop();
    await tester.pumpAndSettle();

    // תוכן הדיאלוג מעל הפינה התחתונה של הכפתור.
    showDialog<void>(
      context: context,
      builder: (_) => const Align(
        alignment: Alignment.topLeft,
        child: Padding(
          padding: EdgeInsets.only(left: 140, top: 28),
          child: Material(child: SizedBox(width: 200, height: 200)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(sent.last['right'], 0);
  });

  testWidgets('hover, press and click come from the runner', (tester) async {
    var clicks = 0;
    final states = <(bool, bool)>[];
    await tester.pumpWidget(
      app(onPressed: () => clicks++, onBuild: (h, p) => states.add((h, p))),
    );
    await tester.pump();

    await nativeEvent(tester, {'hwnd': 0, 'hovered': true, 'pressed': false});
    expect(states.last, (true, false));
    await nativeEvent(tester, {'hwnd': 0, 'hovered': true, 'pressed': true});
    expect(states.last, (true, true));
    await nativeEvent(tester, {
      'hwnd': 0,
      'hovered': true,
      'pressed': false,
      'clicked': true,
    });
    expect(states.last, (true, false));
    expect(clicks, 1);

    // אירוע של חלון אחר אינו נוגע בכפתור הזה.
    await nativeEvent(tester, {'hwnd': 77, 'clicked': true});
    expect(clicks, 1);
  });

  testWidgets('disposing the button clears the native rect', (tester) async {
    await tester.pumpWidget(app());
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(sent.last['right'], 0);
  });

  testWidgets('retries a failed registration without changing the rectangle', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SnapLayoutsBridge.channel, (call) async {
          sent.add((call.arguments as Map).cast<String, Object?>());
          return sent.length == 1 ? null : true;
        });

    await tester.pumpWidget(app());
    await tester.pump();
    expect(sent, hasLength(1));
    await tester.pump(const Duration(milliseconds: 100));
    expect(sent, hasLength(2));
    expect(sent.last, sent.first);
    await tester.pump(const Duration(seconds: 1));
    expect(sent, hasLength(2));
  });

  testWidgets(
    'bounds failed registration to three attempts including the first',
    (
      tester,
    ) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SnapLayoutsBridge.channel, (call) async {
            sent.add((call.arguments as Map).cast<String, Object?>());
            return null;
          });

      await tester.pumpWidget(app());
      await tester.pump();
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(sent, hasLength(3));
      expect(
        sent.every((request) => request['right'] == sent.first['right']),
        isTrue,
      );
    },
  );

  testWidgets('a failed registration does not disable another window', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SnapLayoutsBridge.channel, (call) async {
          final args = (call.arguments as Map).cast<String, Object?>();
          sent.add(args);
          return args['hwnd'] == 0 && args['right'] != 0 ? null : true;
        });

    await tester.pumpWidget(app());
    await tester.pump();
    await tester.pumpWidget(app(window: 77));
    await tester.pump(const Duration(milliseconds: 100));
    expect(sent.where((request) => request['hwnd'] == 77), hasLength(1));
    expect(sent.last['right'], isNot(0));
    expect(
      sent.where((request) => request['hwnd'] == 0 && request['right'] != 0),
      hasLength(1),
    );
  });

  testWidgets('a delayed registration failure cannot disable a newer window', (
    tester,
  ) async {
    final first = Completer<bool?>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SnapLayoutsBridge.channel, (call) async {
          final args = (call.arguments as Map).cast<String, Object?>();
          sent.add(args);
          return sent.length == 1 ? await first.future : true;
        });

    await tester.pumpWidget(app());
    await tester.pump();
    await tester.pumpWidget(app(window: 77));
    await tester.pump();
    first.complete(null);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(app(window: 88));
    await tester.pump();
    expect(sent.where((request) => request['hwnd'] == 88), hasLength(1));
    expect(sent.last['right'], isNot(0));
  });

  testWidgets(
    'an old registration cannot affect a replacement with the same key',
    (
      tester,
    ) async {
      final first = Completer<bool?>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SnapLayoutsBridge.channel, (call) async {
            sent.add((call.arguments as Map).cast<String, Object?>());
            return sent.length == 1 ? await first.future : true;
          });

      Widget replacement(String id, {double offset = 0}) => KeyedSubtree(
        key: ValueKey(id),
        child: Padding(
          padding: EdgeInsets.only(left: offset),
          child: app(),
        ),
      );
      await tester.pumpWidget(replacement('first'));
      await tester.pump();
      await tester.pumpWidget(replacement('second'));
      await tester.pump();
      first.complete(null);
      await tester.pump(const Duration(milliseconds: 100));
      expect(sent.where((request) => request['right'] != 0), hasLength(2));
      await tester.pumpWidget(replacement('second', offset: 20));
      await tester.pump();
      expect(sent.where((request) => request['right'] != 0), hasLength(3));
    },
  );

  testWidgets('a covered replacement clears the old native rectangle', (
    tester,
  ) async {
    await tester.pumpWidget(KeyedSubtree(key: const ValueKey(1), child: app()));
    expect(sent.single['right'], isNot(0));

    await tester.pumpWidget(
      KeyedSubtree(
        key: const ValueKey(2),
        child: app(
          overlay: const Positioned(
            left: 100,
            top: 0,
            width: 46,
            height: 32,
            child: AbsorbPointer(child: SizedBox.expand()),
          ),
        ),
      ),
    );

    expect(sent, hasLength(2));
    expect(sent.last['right'], 0);
  });

  testWidgets('a failed cleanup cannot reset another window', (tester) async {
    final cleanup = Completer<bool?>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SnapLayoutsBridge.channel, (call) async {
          final args = (call.arguments as Map).cast<String, Object?>();
          sent.add(args);
          return args['hwnd'] == 0 && args['right'] == 0
              ? await cleanup.future
              : true;
        });

    var hovered = false;
    await tester.pumpWidget(app());
    await tester.pumpWidget(app(window: 77, onBuild: (h, _) => hovered = h));
    await nativeEvent(tester, {'hwnd': 77, 'hovered': true});
    expect(hovered, isTrue);

    cleanup.completeError(PlatformException(code: 'window-closed'));
    await tester.pump();
    await tester.pump();
    expect(hovered, isTrue);
    await tester.pumpWidget(app(window: 88));
    expect(sent.where((request) => request['hwnd'] == 88), hasLength(1));
  });

  testWidgets('a removed view cannot retry before its widgets unmount', (
    tester,
  ) async {
    final dispatcher = _CloseableViewDispatcher(
      platformDispatcher: tester.platformDispatcher,
    );
    final view = TestFlutterView(
      view: tester.view,
      platformDispatcher: dispatcher,
      display: tester.view.display,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SnapLayoutsBridge.channel, (call) async {
          sent.add((call.arguments as Map).cast<String, Object?>());
          return sent.length == 1 ? null : true;
        });

    await tester.pumpWidget(
      View(view: view, child: app(window: 77)),
      wrapWithView: false,
    );
    await tester.pump();
    expect(sent.single['right'], isNot(0));

    dispatcher.closed = true;
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(SnapLayoutsMaximizeButton), findsOneWidget);
    expect(sent.where((request) => request['right'] != 0), hasLength(1));
  });

  testWidgets('an old registration cannot affect restored geometry', (
    tester,
  ) async {
    final first = Completer<bool?>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SnapLayoutsBridge.channel, (call) async {
          sent.add((call.arguments as Map).cast<String, Object?>());
          return sent.length == 1 ? await first.future : true;
        });

    Widget position(double offset) => Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        children: [
          Positioned(left: offset, top: 0, right: 0, bottom: 0, child: app()),
        ],
      ),
    );
    await tester.pumpWidget(position(0));
    await tester.pump();
    await tester.pumpWidget(position(20));
    await tester.pump();
    await tester.pumpWidget(position(0));
    await tester.pump();
    expect(sent, hasLength(3));
    expect(sent.last, sent.first);
    first.complete(null);
    await tester.pump(const Duration(milliseconds: 100));
    expect(sent, hasLength(3));
    await tester.pumpWidget(position(30));
    await tester.pump();
    expect(sent, hasLength(4));
  });

  testWidgets('a covered button cancels its scheduled registration retry', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SnapLayoutsBridge.channel, (call) async {
          final args = (call.arguments as Map).cast<String, Object?>();
          sent.add(args);
          return args['right'] == 0 ? true : null;
        });

    await tester.pumpWidget(app());
    await tester.pump();
    await tester.pumpWidget(
      app(
        overlay: Positioned(
          left: 140,
          top: 28,
          width: 200,
          height: 200,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {},
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(sent.where((request) => request['right'] != 0), hasLength(1));
    expect(sent.last['right'], 0);
  });

  testWidgets('removing a button cancels its scheduled registration retry', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SnapLayoutsBridge.channel, (call) async {
          final args = (call.arguments as Map).cast<String, Object?>();
          sent.add(args);
          return args['right'] == 0 ? true : null;
        });

    await tester.pumpWidget(app());
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    expect(sent.where((request) => request['right'] != 0), hasLength(1));
    expect(sent.last['right'], 0);
  });

  testWidgets('a runner without Snap Layouts stops the checks', (
    tester,
  ) async {
    supported = false;
    await tester.pumpWidget(app());
    await tester.pump();
    expect(sent, hasLength(1));

    await tester.pumpWidget(app(window: 0));
    await tester.pump();
    await tester.pump();
    expect(sent, hasLength(1));
  });

  testWidgets('no window key means no native calls', (tester) async {
    await tester.pumpWidget(app(window: null));
    await tester.pump();
    expect(sent, isEmpty);
  });
}

class _CloseableViewDispatcher extends TestPlatformDispatcher {
  _CloseableViewDispatcher({required super.platformDispatcher});

  bool closed = false;

  @override
  FlutterView? view({required int id}) => closed ? null : super.view(id: id);
}

class _ResizeWindow extends Fake
    implements AppWindowController, AppWindowResizing {
  final changes = ChangeNotifier();
  bool maximized = false;
  @override
  Listenable get stateChanges => changes;
  @override
  Future<bool> isMaximized() async => maximized;
  @override
  Future<bool> isFullScreen() async => false;
}
