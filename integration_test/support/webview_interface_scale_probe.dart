import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_inappwebview_windows/flutter_inappwebview_windows.dart'
    show WindowsWebViewCreationFailures, WindowsWebViewHwndFallbacks;
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/plugins/view/webview_environment_holder.dart';
import 'package:otzaria/theme/app_display_scale.dart';
import 'package:win32/win32.dart' as win;

const _forceHwnd = 'FLUTTER_INAPPWEBVIEW_WINDOWS_FORCE_HWND';
const _nativeLimit = Duration(seconds: 10);
const _html = '''<!DOCTYPE html><html><head><meta charset="utf-8">
<style>
html, body { margin: 0; width: 100%; height: 100%; overflow: hidden; }
#corner { position: absolute; right: 8px; bottom: 8px; width: 32px;
  height: 32px; padding: 0; border: 0; background: #ff00ff; }
</style></head><body><input id="draft"><button id="corner">ok</button>
<script>
window.hits = 0;
window.lastHit = null;
window.lastMove = null;
document.addEventListener('mousemove', e => {
  window.lastMove = {x: e.clientX, y: e.clientY};
});
document.getElementById('corner').addEventListener('click', e => {
  window.hits++;
  window.lastHit = {x: e.clientX, y: e.clientY, id: e.target.id};
});
</script></body></html>''';

win.HWND _child(win.HWND? parent, String name, [win.HWND? after]) => using(
  (arena) => win.FindWindowEx(
    parent,
    after,
    win.PCWSTR(name.toNativeUtf16(allocator: arena)),
    null,
  ).value,
);

({win.HWND runner, win.HWND view}) _showOwnWindow() => using((arena) {
  final process = arena<Uint32>();
  win.HWND? previous;
  for (var index = 0; index < 100; index++) {
    final runner = _child(null, 'FLUTTER_RUNNER_WIN32_WINDOW', previous);
    if (runner.isNull) break;
    win.GetWindowThreadProcessId(runner, process);
    if (process.value == pid) {
      expect(
        win.SetWindowPos(
          runner,
          null,
          40,
          40,
          1100,
          850,
          win.SWP_NOZORDER,
        ).value,
        isTrue,
      );
      win.ShowWindow(runner, win.SW_SHOW);
      win.SetForegroundWindow(runner);
      final view = _child(runner, 'FLUTTERVIEW');
      expect(view.isNull, isFalse);
      return (runner: runner, view: view);
    }
    previous = runner;
  }
  throw StateError('No Flutter runner belongs to process $pid.');
});

Rect _bounds(win.HWND window) => using((arena) {
  final rect = arena<win.RECT>();
  expect(win.GetWindowRect(window, rect).value, isTrue);
  return Rect.fromLTRB(
    rect.ref.left.toDouble(),
    rect.ref.top.toDouble(),
    rect.ref.right.toDouble(),
    rect.ref.bottom.toDouble(),
  );
});

List<win.HWND> _visibleHosts(win.HWND view) {
  final hosts = <win.HWND>[];
  win.HWND? previous;
  for (var index = 0; index < 100; index++) {
    final host = _child(view, 'CustomPlatformView', previous);
    if (host.isNull) break;
    if (win.IsWindowVisible(host)) hosts.add(host);
    previous = host;
  }
  return hosts;
}

void _force(String? value) => using((arena) {
  expect(
    win.SetEnvironmentVariable(
      win.PCWSTR(_forceHwnd.toNativeUtf16(allocator: arena)),
      value == null ? null : win.PCWSTR(value.toNativeUtf16(allocator: arena)),
    ).value,
    isTrue,
  );
});

Future<void> _until(
  WidgetTester tester,
  FutureOr<bool> Function() condition,
  String reason, {
  Duration timeout = _nativeLimit,
  FutureOr<Object?> Function()? diagnostics,
}) async {
  final end = DateTime.now().add(timeout);
  while (true) {
    if (await condition()) return;
    if (DateTime.now().isAfter(end)) {
      Object? detail;
      try {
        detail = diagnostics == null ? null : await diagnostics();
      } catch (error) {
        detail = {'diagnosticsError': error.toString()};
      }
      fail([reason, if (detail != null) jsonEncode(detail)].join('\n'));
    }
    await tester.pump(const Duration(milliseconds: 50));
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

Map<String, Object?> _nativePointerState() => using((arena) {
  final point = arena<win.POINT>();
  if (!win.GetCursorPos(point).value) return {'cursorAvailable': false};
  final hit = win.WindowFromPoint(point.ref);
  final process = arena<Uint32>();
  final hitThread = hit.isNull ? 0 : win.GetWindowThreadProcessId(hit, process);
  final foreground = win.GetForegroundWindow();
  final foregroundThread = foreground.isNull
      ? 0
      : win.GetWindowThreadProcessId(foreground, null);
  final parents = <Map<String, Object?>>[];
  var window = hit;
  for (var index = 0; index < 8 && !window.isNull; index++) {
    final name = arena<Uint16>(256).cast<Utf16>();
    final length = win.GetClassName(window, win.PWSTR(name), 256).value;
    parents.add({
      'window': window.address,
      'class': length > 0 ? name.toDartString(length: length) : null,
    });
    window = win.GetParent(window).value;
  }
  final threads = <Map<String, Object?>>[];
  for (final thread in {hitThread, foregroundThread}.where((id) => id != 0)) {
    final info = arena<win.GUITHREADINFO>()
      ..ref.cbSize = sizeOf<win.GUITHREADINFO>();
    final available = win.GetGUIThreadInfo(thread, info).value;
    threads.add({
      'thread': thread,
      'available': available,
      if (available) ...{
        'active': info.ref.hwndActive.address,
        'focus': info.ref.hwndFocus.address,
        'capture': info.ref.hwndCapture.address,
      },
    });
  }
  return {
    'cursor': {'x': point.ref.x, 'y': point.ref.y},
    'windowAtCursor': hit.address,
    'processAtCursor': process.value,
    'testProcess': pid,
    'foreground': foreground.address,
    'parents': parents,
    'threads': threads,
  };
});

bool _cursorNear(Offset point) => using((arena) {
  final cursor = arena<win.POINT>();
  return win.GetCursorPos(cursor).value &&
      (cursor.ref.x - point.dx).abs() <= 1 &&
      (cursor.ref.y - point.dy).abs() <= 1;
});

int _moveMouseTo(Offset point) => using((arena) {
  final left = win.GetSystemMetrics(win.SM_XVIRTUALSCREEN);
  final top = win.GetSystemMetrics(win.SM_YVIRTUALSCREEN);
  final width = win.GetSystemMetrics(win.SM_CXVIRTUALSCREEN);
  final height = win.GetSystemMetrics(win.SM_CYVIRTUALSCREEN);
  expect(width, greaterThan(1));
  expect(height, greaterThan(1));
  expect(
    Rect.fromLTWH(
      left.toDouble(),
      top.toDouble(),
      width.toDouble(),
      height.toDouble(),
    ).contains(point),
    isTrue,
    reason: 'The native pointer target must be on the virtual desktop.',
  );
  final input = arena<win.INPUT>();
  input.ref.type = win.INPUT_MOUSE;
  input.ref.mi
    ..dx = ((point.dx - left) * 65535 / (width - 1)).round()
    ..dy = ((point.dy - top) * 65535 / (height - 1)).round()
    ..dwFlags =
        win.MOUSEEVENTF_MOVE |
        win.MOUSEEVENTF_ABSOLUTE |
        win.MOUSEEVENTF_VIRTUALDESK |
        win.MOUSEEVENTF_MOVE_NOCOALESCE;
  return win.SendInput(1, input, sizeOf<win.INPUT>()).value;
});

int _mouseButton(win.MOUSE_EVENT_FLAGS flag) => using((arena) {
  final input = arena<win.INPUT>();
  input.ref.type = win.INPUT_MOUSE;
  input.ref.mi.dwFlags = flag;
  return win.SendInput(1, input, sizeOf<win.INPUT>()).value;
});

/// Uses actual Win32 input and a real WebView2 page. The existing smoke supplies
/// its bounded native-host close barrier; no lifecycle assertion is replaced.
void registerWebViewInterfaceScaleTests({
  required Future<void> Function(WidgetTester, MethodChannel) closeProbe,
}) {
  for (final hwnd in [false, true]) {
    testWidgets(
      'WebView2 ${hwnd ? 'HWND' : 'composition'}: runtime UI scale, DOM and native corner click',
      (tester) async {
        final root = await Directory.systemTemp.createTemp('wv2_scale_');
        AppPaths.debugOverrideDataRootPath(root.path);
        final oldForce = Platform.environment[_forceHwnd];
        _force(hwnd ? '1' : null);
        MethodChannel? channel;
        final scale = ValueNotifier(1.0);
        final key = UniqueKey();
        final viewportKey = GlobalKey();
        final fallbacks = <String>[];
        final failures = <String>[];
        final fallback = WindowsWebViewHwndFallbacks.stream.listen((event) {
          if (event.creationKey == key) fallbacks.add(event.stage);
        });
        final failure = WindowsWebViewCreationFailures.stream.listen((event) {
          if (event.creationKey == key) failures.add(event.error.toString());
        });
        addTearDown(() async {
          try {
            if (channel != null) {
              await closeProbe(tester, channel!);
            } else {
              await tester.pumpWidget(const SizedBox.shrink());
              await tester.pump();
            }
          } finally {
            try {
              await WebViewEnvironmentHolder.disposeForAppRestart().timeout(
                _nativeLimit,
              );
            } finally {
              await fallback.cancel();
              await failure.cancel();
              scale.dispose();
              _force(oldForce);
              AppPaths.debugOverrideDataRootPath(null);
              try {
                await root.delete(recursive: true);
              } on FileSystemException {
                // Windows may still hold the browser cache during process exit.
              }
            }
          }
        });
        final window = _showOwnWindow();
        await _until(
          tester,
          () => win.GetForegroundWindow().address == window.runner.address,
          'The native test window must be in the foreground.',
        );
        await WebViewEnvironmentHolder.initialize().timeout(_nativeLimit);
        InAppWebViewController? controller;
        var creations = 0;
        var loads = 0;
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => ValueListenableBuilder<double>(
              valueListenable: scale,
              builder: (context, factor, _) =>
                  AppDisplayScale(factor: factor, child: child!),
            ),
            home: Align(
              alignment: Alignment.topLeft,
              child: Padding(
                padding: const EdgeInsets.only(left: 20, top: 24),
                child: SizedBox(
                  key: viewportKey,
                  width: 300,
                  height: 220,
                  child: InAppWebView(
                    key: key,
                    webViewEnvironment: WebViewEnvironmentHolder.environment,
                    initialData: InAppWebViewInitialData(data: _html),
                    onWebViewCreated: (value) {
                      creations++;
                      controller = value;
                      channel = MethodChannel(
                        'com.pichillilorenzo/flutter_inappwebview_${value.getViewId()}',
                      );
                    },
                    onLoadStop: (_, _) => loads++,
                  ),
                ),
              ),
            ),
          ),
        );
        await _until(
          tester,
          () => loads > 0 || failures.isNotEmpty,
          'The scaled WebView did not load.',
          timeout: const Duration(seconds: 90),
        );
        expect(failures, isEmpty);
        expect(controller, isNotNull);
        expect(fallbacks, hwnd ? ['forced'] : isEmpty);
        await controller!
            .evaluateJavascript(
              source:
                  "document.getElementById('draft').value = 'unsaved draft';",
            )
            .timeout(_nativeLimit);
        Future<Map<String, dynamic>> state() async {
          final result = await controller!
              .evaluateJavascript(
                source: '''JSON.stringify({
          width: innerWidth, height: innerHeight, ratio: devicePixelRatio,
          draft: document.getElementById('draft').value,
          hits: window.hits, hit: window.lastHit, move: window.lastMove
        })''',
              )
              .timeout(_nativeLimit);
          return jsonDecode(result as String) as Map<String, dynamic>;
        }

        // LiveTestWidgetsFlutterBinding drops actual device pointer events
        // unless explicitly enabled. The composition backend receives its
        // native mouse movement through Flutter's pointer route.
        final binding = tester.binding;
        final previousPropagation = binding.shouldPropagateDevicePointerEvents;
        binding.shouldPropagateDevicePointerEvents = true;
        try {
          var clicks = 0;
          for (final factor in [1.0, 1.5, 1.25, 1.0]) {
            scale.value = factor;
            await tester.pump();
            final dpi = tester.view.devicePixelRatio;
            await _until(tester, () async {
              final data = await state();
              return data['width'] == 300 &&
                  data['height'] == 220 &&
                  ((data['ratio'] as num).toDouble() - dpi * factor).abs() <
                      .01;
            }, 'DOM viewport and rasterization must match UI scale $factor.');
            final box = tester.renderObject<RenderBox>(find.byKey(viewportKey));
            final flutterBounds = MatrixUtils.transformRect(
              box.getTransformTo(null),
              Offset.zero & box.size,
            );
            final origin = _bounds(window.view).topLeft;
            if (hwnd) {
              await _until(tester, () {
                final hosts = _visibleHosts(window.view);
                return hosts.length == 1 &&
                    (_bounds(hosts.single).width - flutterBounds.width * dpi)
                            .abs() <=
                        1;
              }, 'HWND bounds must follow the painted WebView.');
              final host = _bounds(_visibleHosts(window.view).single);
              expect(
                host.left,
                closeTo(origin.dx + flutterBounds.left * dpi, 1),
              );
              expect(host.top, closeTo(origin.dy + flutterBounds.top * dpi, 1));
              expect(host.height, closeTo(flutterBounds.height * dpi, 1));
            } else {
              expect(find.byType(Texture), findsOneWidget);
              expect(_visibleHosts(window.view), isEmpty);
            }
            const corner = Offset(276, 196);
            Future<void> moveTo(Offset local, String stage) async {
              final point = origin + box.localToGlobal(local) * dpi;
              await controller!
                  .evaluateJavascript(source: 'window.lastMove = null;')
                  .timeout(_nativeLimit);
              expect(_moveMouseTo(point), 1);
              await _until(
                tester,
                () async {
                  final move = (await state())['move'] as Map?;
                  return _cursorNear(point) &&
                      move != null &&
                      ((move['x'] as num) - local.dx).abs() <= 1 &&
                      ((move['y'] as num) - local.dy).abs() <= 1;
                },
                'Native mouse movement must reach the $stage DOM point.',
                diagnostics: () async => {
                  'backend': hwnd ? 'hwnd' : 'composition',
                  'factor': factor,
                  'dpi': dpi,
                  'expectedScreen': {'x': point.dx, 'y': point.dy},
                  'expectedDom': {'x': local.dx, 'y': local.dy},
                  'flutterBounds': flutterBounds.toString(),
                  'runner': window.runner.address,
                  'view': window.view.address,
                  'native': _nativePointerState(),
                  'dom': await state(),
                },
              );
            }

            // Send actual motion through the input queue, without coalescing.
            // The preceding backend may leave the cursor at the final corner;
            // observe a distinct DOM point before returning there, so neither
            // an old event nor a cursor-position update alone can pass.
            await moveTo(const Offset(40, 60), 'intermediate');
            await moveTo(corner, 'bottom-right');
            try {
              expect(_mouseButton(win.MOUSEEVENTF_LEFTDOWN), 1);
              await tester.pump();
            } finally {
              expect(_mouseButton(win.MOUSEEVENTF_LEFTUP), 1);
            }
            clicks++;
            await _until(
              tester,
              () async => (await state())['hits'] == clicks,
              'The native click must activate the corner button exactly once.',
            );
            final data = await state();
            expect(data['hit']['id'], 'corner');
            expect(data['hit']['x'], closeTo(corner.dx, 1));
            expect(data['hit']['y'], closeTo(corner.dy, 1));
            expect(data['draft'], 'unsaved draft');
            expect(creations, 1);
            expect(loads, 1);
            expect(tester.takeException(), isNull);
          }
        } finally {
          // Restore before the binding checks invariants, including on failure.
          binding.shouldPropagateDevicePointerEvents = previousPropagation;
        }
      },
      skip: !Platform.isWindows,
    );
  }
}
