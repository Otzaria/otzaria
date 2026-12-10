import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/window_listener.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:window_manager/legacy.dart';

import '../test_helpers/fake_native_window.dart';

/// ב-Windows nativeapi אינו מאפשר לבטל WM_CLOSE ישיר, ומדווח כסגירה גם על סיום
/// סשן. לכן ה-runner מחזיק את הסגירה ומדווח `closeRequested`, ו-Dart מחליט.
void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = RunnerWindowChannel.channel;
  late _RecordingListener listener;
  late List<MethodCall> runnerCalls;

  setUp(() {
    bindFakeNativeWindow();
    listener = _RecordingListener()..listenToRunner();
    runnerCalls = [];
    RunnerWindowChannel.debugSupportedOverride = true;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      runnerCalls.add(call);
      return null;
    });
  });

  tearDown(() async {
    AppWindowListener.debugCloseFromRunnerOverride = null;
    RunnerWindowChannel.debugSupportedOverride = null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    channel.setMethodCallHandler(null);
    await windowManager.setPreventClose(false);
  });

  Future<void> fromRunner(String method) async {
    await binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall(method)),
      null,
    );
  }

  test('WM_CLOSE שה-runner החזיק מתחיל את מסלול הסגירה של Dart', () async {
    await fromRunner('closeRequested');
    expect(listener.closes, 1);
  });

  test('ב-Windows הסגירה של window_manager אינה מתחילה סגירה נוספת', () {
    AppWindowListener.debugCloseFromRunnerOverride = true;
    listener.onWindowClose();
    expect(listener.closes, 0);
  });

  test('מחוץ ל-Windows הסגירה של window_manager היא המסלול', () {
    AppWindowListener.debugCloseFromRunnerOverride = false;
    listener.onWindowClose();
    expect(listener.closes, 1);
  });

  test('ב-Windows הסגירה מוחזקת ב-runner ולא ב-window_manager', () async {
    AppWindowListener.debugCloseFromRunnerOverride = true;

    await AppWindowListener.enableCloseHandling();

    final guard = runnerCalls.singleWhere((c) => c.method == 'setCloseGuard');
    expect(guard.arguments, isTrue);
    expect(await windowManager.isPreventClose(), isFalse);
  });

  test('מחוץ ל-Windows window_manager מבטל את בקשות הסגירה', () async {
    AppWindowListener.debugCloseFromRunnerOverride = false;

    await AppWindowListener.enableCloseHandling();

    expect(runnerCalls.where((c) => c.method == 'setCloseGuard'), isEmpty);
    expect(await windowManager.isPreventClose(), isTrue);
  });
}

class _RecordingListener extends AppWindowListener {
  int closes = 0;

  @override
  Future<void> handleWindowClose({
    bool Function()? canClose,
    bool quit = false,
  }) async {
    closes++;
  }
}
