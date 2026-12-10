import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nativeapi/nativeapi.dart' as nativeapi;
import 'package:otzaria/core/window_listener.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/plugins/services/plugin_runtime_dispatcher.dart';
import 'package:window_manager/legacy.dart';

import '../test_helpers/fake_native_window.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final dispatcher = PluginRuntimeDispatcher.instance;
  const main = (pluginId: 'native-window', instanceId: 'main');
  const other = (pluginId: 'native-window', instanceId: 'other');
  const channel = RunnerWindowChannel.channel;
  late AppWindowListener listener;
  late FakeNativeWindow window;

  // הסתרה והצגה נייטיביות מגיעות מה-runner (0.7 מדווח רק על קריאות Dart);
  // שאר מצבי החלון — מ-nativeapi דרך window_manager.
  Future<void> nativeEvent(String event) async {
    final nativeapi.WindowEvent? windowEvent = switch (event) {
      'minimize' => const nativeapi.WindowMinimizedEvent(windowId: 0),
      'restore' => const nativeapi.WindowRestoredEvent(windowId: 0),
      'blur' => const nativeapi.WindowBlurredEvent(windowId: 0),
      _ => null,
    };
    if (windowEvent != null) {
      await window.fire(windowEvent);
      return;
    }
    final call = switch (event) {
      'show' || 'hide' => MethodCall('visibilityChanged', event == 'show'),
      _ => MethodCall(event),
    };
    final reply = await binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(call),
      null,
    );
    expect(reply, isNotNull);
    expect(channel.codec.decodeEnvelope(reply!), isNull);
  }

  setUp(() {
    dispatcher.resetVisibilityForTesting();
    dispatcher.setVisiblePluginInstances({main});
    dispatcher.setVisiblePluginInstances({other}, viewId: 7);
    window = bindFakeNativeWindow()..visible = true;
    listener = AppWindowListener()..listenToRunner();
    windowManager.addListener(listener);
  });

  tearDown(() {
    windowManager.removeListener(listener);
    channel.setMethodCallHandler(null);
    dispatcher.resetVisibilityForTesting();
  });

  test('native hide and show reach the app through the runner', () async {
    expect(dispatcher.isInstanceShown(main), isTrue);
    await nativeEvent('hide');
    expect(dispatcher.isInstanceShown(main), isFalse);
    expect(dispatcher.isInstanceVisible(main), isTrue);
    expect(dispatcher.isInstanceShown(other), isTrue);
    await nativeEvent('show');
    expect(dispatcher.isInstanceShown(main), isTrue);
    expect(dispatcher.isInstanceShown(other), isTrue);
  });

  test('native show restores a hidden window without a focus event', () async {
    dispatcher.setWindowShown(false);
    await nativeEvent('show');
    expect(dispatcher.isInstanceShown(main), isTrue);
  });

  test('repeated visibility events preserve the selected tab', () async {
    await nativeEvent('hide');
    await nativeEvent('hide');
    const replacement = (pluginId: 'native-window', instanceId: 'replacement');
    dispatcher.setVisiblePluginInstances({replacement});
    expect(dispatcher.isInstanceShown(replacement), isFalse);
    await nativeEvent('show');
    await nativeEvent('show');
    expect(dispatcher.isInstanceShown(replacement), isTrue);
    expect(dispatcher.isInstanceShown(main), isFalse);
  });

  test('show does not clear the separate minimized state', () async {
    await nativeEvent('minimize');
    await nativeEvent('hide');
    await nativeEvent('show');
    expect(dispatcher.isInstanceShown(main), isFalse);
    await nativeEvent('restore');
    expect(dispatcher.isInstanceShown(main), isTrue);
  });

  test('show keeps a hidden reader screen hidden', () async {
    dispatcher.setReaderScreenVisible(false);
    await nativeEvent('hide');
    await nativeEvent('show');
    expect(dispatcher.isInstanceShown(main), isFalse);
    expect(dispatcher.isInstanceShown(other), isTrue);
  });

  test(
    'blur and unrelated native events do not hide a visible window',
    () async {
      await nativeEvent('blur');
      await nativeEvent('unrelated-visibility-test-event');
      expect(dispatcher.isInstanceShown(main), isTrue);
    },
  );

  test(
    'removed listener no longer receives native visibility events',
    () async {
      windowManager.removeListener(listener);
      await nativeEvent('hide');
      expect(dispatcher.isInstanceShown(main), isTrue);
    },
  );
}
