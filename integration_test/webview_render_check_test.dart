// הרצה: flutter test integration_test/webview_render_check_test.dart -d windows
import 'dart:async';
import 'dart:convert';
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' show FrameTiming, PlatformDispatcher;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_inappwebview_windows/flutter_inappwebview_windows.dart'
    show WindowsWebViewCreationFailures;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:otzaria/app_report/services/app_report_screen_recorder.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/diagnostics/process_tree_sampler.dart';
import 'package:otzaria/plugins/services/plugin_asset_scheme.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/services/plugin_headless_shell.dart';
import 'package:otzaria/plugins/services/plugin_resource_usage.dart';
import 'package:otzaria/plugins/services/webview_backend_observation.dart';
import 'package:otzaria/plugins/view/webview_environment_holder.dart';
import 'package:path/path.dart' as p;
import 'package:win32/win32.dart';
import 'package:window_manager/window_manager.dart';

import 'support/webview_probe_window.dart';

const _nativeDeadline = Duration(seconds: 10);
const _loadDeadline = Duration(seconds: 30);
// הטעינה הראשונה מפעילה גם את תהליך הדפדפן של WebView2, ובמכונת CI טרייה זה לבד חורג מ-30 שניות.
const _firstLoadDeadline = Duration(seconds: 90);
const _probeHtml = '''
<!DOCTYPE html>
<html>
<head><meta charset="utf-8"><title>lifecycle-check</title></head>
<body><div id="marker">webview-alive</div><textarea id="draft"></textarea>
<script>
window.probeValue = 42;
window.probeState = {schemaVersion: 2, revision: 0};
window.probeTicks = 0;
setInterval(() => {
  window.probeTicks++;
  const until = performance.now() + 2;
  while (performance.now() < until) {}
}, 20);
</script>
</body>
</html>
''';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('WebView2 preserves legacy storage and isolates new installs', (
    tester,
  ) async {
    final dataDir = await Directory.systemTemp.createTemp('wv2_storage_check');
    AppPaths.debugOverrideDataRootPath(dataDir.path);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() async {
      await WebViewEnvironmentHolder.disposeForAppRestart();
      AppPaths.debugOverrideDataRootPath(null);
      debugDefaultTargetPlatformOverride = null;
      try {
        await dataDir.delete(recursive: true);
      } on FileSystemException {
        // WebView2 can briefly keep the test profile open during shutdown.
      }
    });
    await WebViewEnvironmentHolder.initialize();
    final environment = WebViewEnvironmentHolder.environment!;

    Future<InstalledPlugin> install(
      String id, {
      bool isolated = false,
      bool headless = false,
    }) async {
      final root = await dataDir.createTemp('plugin-');
      final manifest = PluginManifest.fromJson({
        'id': id,
        'name': 'Storage fixture',
        'version': '1.0.0',
        'entrypoint': headless ? 'index.js' : 'index.html',
        'headless': headless,
      });
      await File(p.join(root.path, manifest.entrypoint)).writeAsString(
        headless
            ? 'window.fixtureModuleLoaded = true;'
            : '<!doctype html><meta charset="utf-8">',
      );
      await File(p.join(root.path, 'background.html')).writeAsString(
        '<!doctype html><meta charset="utf-8">',
      );
      return InstalledPlugin(
        pluginId: id,
        name: manifest.name,
        version: manifest.version,
        installPath: root.path,
        entrypointPath: manifest.entrypoint,
        enabled: true,
        pinned: false,
        manifest: manifest,
        installedAt: DateTime(2026),
        updatedAt: DateTime(2026),
        windowsStorageOrigin: isolated
            ? PluginWindowsStorageOrigin.isolated
            : null,
      );
    }

    Future<Object?> run(
      InstalledPlugin plugin,
      String body, {
      bool background = false,
      Future<void> Function()? whileOpen,
    }) {
      final path = plugin.manifest.headless
          ? pluginHeadlessShellPath(plugin.resolvedRootPath)
          : p.join(
              plugin.resolvedRootPath,
              background ? 'background.html' : plugin.entrypointPath,
            );
      return _storagePage(
        environment,
        plugin,
        pluginEntrypointUriFor(plugin, path),
        body,
        whileOpen: whileOpen,
      );
    }

    String seed(String draft) =>
        '''
      localStorage.setItem('draft', ${jsonEncode(draft)});
      return new Promise((resolve, reject) => {
        const request = indexedDB.open('workspace', 1);
        request.onupgradeneeded = () => request.result.createObjectStore('notes');
        request.onerror = () => reject(request.error);
        request.onsuccess = () => {
          const db = request.result;
          const tx = db.transaction('notes', 'readwrite');
          tx.objectStore('notes').put(${jsonEncode(draft)}, 'first');
          tx.oncomplete = () => { db.close(); resolve(true); };
          tx.onabort = () => { db.close(); reject(tx.error); };
        };
      });
    ''';

    const read = '''
      const draft = localStorage.getItem('draft');
      const infos = await indexedDB.databases();
      if (!infos.some((db) => db.name === 'workspace')) return [draft, null];
      return new Promise((resolve, reject) => {
        const request = indexedDB.open('workspace');
        request.onerror = () => reject(request.error);
        request.onsuccess = () => {
          const db = request.result;
          const read = db.transaction('notes').objectStore('notes').get('first');
          read.onsuccess = () => { db.close(); resolve([draft, read.result]); };
          read.onerror = () => { db.close(); reject(read.error); };
        };
      });
    ''';

    final oldA = await install('com.example.legacy_a');
    final oldB = await install('com.example.legacy-b');
    final legacyHeadless = await install(
      'com.example.headless',
      headless: true,
    );
    final newA = await install(
      'com.example.notes_one',
      isolated: true,
    );
    final newB = await install(
      'com.example.notes-one',
      isolated: true,
    );
    expect(await run(oldA, seed('existing')), isTrue);
    expect(await run(oldB, read), ['existing', 'existing']);
    expect(await run(oldB, read, background: true), ['existing', 'existing']);
    expect(
      await run(legacyHeadless, '''
      localStorage.setItem('draft', 'legacy headless');
      return window.fixtureModuleLoaded === true;
    '''),
      isTrue,
    );
    expect(await run(newA, read), [null, null]);
    expect(await run(newB, read), [null, null]);
    expect(await run(newA, seed('new A')), isTrue);
    expect(await run(newA, read, background: true), ['new A', 'new A']);
    expect(await run(newB, seed('new B')), isTrue);
    expect(
      await run(newA, '''
      localStorage.clear();
      return new Promise((resolve, reject) => {
        const request = indexedDB.deleteDatabase('workspace');
        request.onsuccess = () => resolve(true);
        request.onerror = () => reject(request.error);
      });
    '''),
      isTrue,
    );
    expect(await run(newA, read), [null, null]);
    expect(await run(newB, read), ['new B', 'new B']);
    expect(await run(oldA, read), ['existing', 'existing']);
    expect(
      await run(legacyHeadless, "return localStorage.getItem('draft');"),
      'legacy headless',
    );

    // plugin.getResourceUsage: דפים פתוחים יחד משויכים כל אחד לתוסף שלו.
    final open = [oldA, newA, newB];
    late final Map<String, Object?> usage;
    Future<void> openAndMeasure(int index) async {
      if (index == open.length) {
        usage = await PluginResourceUsage().read(
          plugins: open,
          runningPluginIds: {for (final plugin in open) plugin.pluginId},
        );
        return;
      }
      await run(
        open[index],
        'return true;',
        whileOpen: () => openAndMeasure(index + 1),
      );
    }

    await openAndMeasure(0);
    _report({'phase': 'pluginResourceUsage', 'usage': usage});
    expect(usage['supported'], isTrue);
    final entries = (usage['plugins']! as List).cast<Map<String, Object?>>();
    expect(entries.map((entry) => entry['pluginId']), [
      for (final plugin in open) plugin.pluginId,
    ]);
    for (final entry in entries) {
      expect(entry['processCount'], 1, reason: '$entry');
      expect(entry['privateBytes'], greaterThan(1 << 20), reason: '$entry');
      expect(entry['workingSetBytes'], greaterThan(1 << 20), reason: '$entry');
      expect(entry['cpuTimeMs'], inInclusiveRange(1, 600000), reason: '$entry');
    }

    final reinstalledLegacy = await install(oldA.pluginId, isolated: true);
    expect(await run(reinstalledLegacy, read), [null, null]);
    final reinstalledIsolated = await install(newB.pluginId, isolated: true);
    expect(await run(reinstalledIsolated, read), ['new B', 'new B']);
  }, skip: !Platform.isWindows);

  testWidgets(
    'WebView2 confirms suspend, preserves drafts, and releases repeated hosts',
    (tester) async {
      final dataDir = await Directory.systemTemp.createTemp('wv2_render_check');
      AppPaths.debugOverrideDataRootPath(dataDir.path);
      final counts = <String, int>{
        'hostsCreated': 0,
        'nativeHostsClosed': 0,
        'pauseAttempts': 0,
        'pauseConfirmed': 0,
      };
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await WebViewEnvironmentHolder.disposeForAppRestart();
        AppPaths.debugOverrideDataRootPath(null);
        _report({'phase': 'summary', ...counts});
        try {
          await dataDir.delete(recursive: true);
        } catch (_) {}
      });

      final version = await WebViewEnvironment.getAvailableVersion();
      expect(version, isNotNull, reason: 'WebView2 Runtime חסר במחשב');
      _report({'phase': 'runtime', 'webView2Version': version});

      WebViewEnvironment? previousEnvironment;
      for (var cycle = 1; cycle <= 3; cycle++) {
        await Future.wait([
          WebViewEnvironmentHolder.initialize(),
          WebViewEnvironmentHolder.initialize(),
        ]);
        final environment = WebViewEnvironmentHolder.environment;
        expect(environment, isNotNull);
        expect(environment, isNot(same(previousEnvironment)));
        final probe = await _renderProbe(
          tester,
          environment!,
          cycle: cycle,
          onCreated: () => counts['hostsCreated'] = counts['hostsCreated']! + 1,
        );
        final controller = probe.controller;
        final draft = 'draft-$cycle: טיוטה שטרם נשמרה';
        await controller
            .evaluateJavascript(
              source:
                  '''
            window.probeState.revision = $cycle;
            document.getElementById('draft').value = ${jsonEncode(draft)};
          ''',
            )
            .timeout(_nativeDeadline);
        await _checkState(controller, cycle, draft);

        for (var sample = 0; sample < 2; sample++) {
          await _measureResources(environment, cycle, 'active', sample);
        }
        counts['pauseAttempts'] = counts['pauseAttempts']! + 1;
        final pauseWatch = Stopwatch()..start();
        final pauseError = await _pauseOutcome(controller);
        pauseWatch.stop();
        expect(pauseError, anyOf(isNull, 'WEBVIEW_SUSPEND_REJECTED'));
        if (pauseError == null) {
          counts['pauseConfirmed'] = counts['pauseConfirmed']! + 1;
        }
        _report({
          'cycle': cycle,
          'phase': 'pauseCompletion',
          'confirmed': pauseError == null,
          'error': pauseError,
          'awaitMicros': pauseWatch.elapsedMicroseconds,
        });

        // אין evaluateJavascript במופע המושהה: הוא עלול להעיר את WebView2.
        for (var sample = 0; sample < 2; sample++) {
          await _measureResources(
            environment,
            cycle,
            pauseError == null ? 'confirmedSuspended' : 'suspendRejected',
            sample,
          );
        }
        await _resumeAndCheck(controller, cycle, draft, phase: 'resume');

        // מחברים מטפל שגיאה לפני resume, שיכול לבטל את ה-pause הממתין.
        final rapidPause = _pauseOutcome(controller);
        await _resumeAndCheck(controller, cycle, draft, phase: 'rapidResume');
        final rapidError = await rapidPause;
        expect(
          rapidError,
          anyOf(
            isNull,
            'WEBVIEW_LIFECYCLE_CANCELLED',
            'WEBVIEW_SUSPEND_REJECTED',
          ),
        );
        _report({
          'cycle': cycle,
          'phase': 'rapidPauseCompletion',
          'confirmed': rapidError == null,
          'error': rapidError,
        });
        await _checkState(controller, cycle, draft);
        expect(probe.loadCount(), 1, reason: 'resume אינו אמור לטעון דף חדש');

        // שומרים handles בזמן שה-host חי; רשימת הסביבה יכולה להיעלם בסגירה.
        final tracked = await _captureTrackedProcesses(environment);
        try {
          await _closeProbe(tester, probe.nativeChannel);
          final closedAt = Stopwatch()..start();
          counts['nativeHostsClosed'] = counts['nativeHostsClosed']! + 1;
          await _measureResources(environment, cycle, 'afterHostClose', 0);
          await _measureTrackedProcesses(
            tracked,
            cycle,
            'trackedAfterHostClose',
            closedAt,
          );
          _report({'cycle': cycle, 'phase': 'hostClosed', ...counts});
          await WebViewEnvironmentHolder.disposeForAppRestart();
          final disposedAt = Stopwatch()..start();
          expect(WebViewEnvironmentHolder.environment, isNull);
          await _measureTrackedProcesses(
            tracked,
            cycle,
            'trackedAfterEnvironmentDispose',
            disposedAt,
          );
          previousEnvironment = environment;
        } finally {
          for (final process in tracked.entries) {
            process.close();
          }
        }
      }
      expect(counts['hostsCreated'], 3);
      expect(counts['nativeHostsClosed'], counts['hostsCreated']);
      expect(
        counts['pauseConfirmed'],
        greaterThan(0),
        reason: 'נדרש לפחות TrySuspend מוצלח אחד כדי לבדוק את מסלול ההשהיה',
      );
    },
    skip: !Platform.isWindows,
  );

  testWidgets(
    'WebView2 keeps a visible peer alive across suspend and disposal',
    (tester) async {
      final dataDir = await Directory.systemTemp.createTemp('wv2_pair_check');
      final first = _IsolationProbe('first', 101);
      final peer = _IsolationProbe('peer', 102);
      AppPaths.debugOverrideDataRootPath(dataDir.path);
      addTearDown(() async {
        try {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        } finally {
          try {
            await WebViewEnvironmentHolder.disposeForAppRestart().timeout(
              _nativeDeadline,
            );
          } finally {
            AppPaths.debugOverrideDataRootPath(null);
            try {
              await dataDir.delete(recursive: true);
            } catch (_) {}
          }
        }
      });

      await WebViewEnvironmentHolder.initialize().timeout(_nativeDeadline);
      final environment = WebViewEnvironmentHolder.environment!;
      final firstWidget = first.widget(environment);
      final peerWidget = peer.widget(environment);
      Future<void> mount({bool includeFirst = true}) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                Expanded(
                  key: const ValueKey('isolation-pane-first'),
                  child: includeFirst ? firstWidget : const SizedBox.shrink(),
                ),
                Expanded(
                  key: const ValueKey('isolation-pane-peer'),
                  child: peerWidget,
                ),
              ],
            ),
          ),
        ),
      );

      await mount();
      final firstView = await first.ready(tester);
      final peerView = await peer.ready(tester);
      expect(
        firstView.controller.getViewId(),
        isNot(peerView.controller.getViewId()),
      );
      final firstBounds = tester.getRect(find.byKey(first.key));
      final peerBounds = tester.getRect(find.byKey(peer.key));
      expect(firstBounds.isEmpty, isFalse);
      expect(peerBounds.isEmpty, isFalse);
      expect(firstBounds.overlaps(peerBounds), isFalse);
      final browsers = (await _processes(
        environment,
      )).values.where((process) => process.kind == 'BROWSER').toList();
      expect(
        browsers,
        hasLength(1),
        reason: 'שני המופעים חייבים לחלוק browser',
      );

      await first.initialize(firstView);
      await peer.initialize(peerView);
      for (final view in [firstView, peerView]) {
        await view.controller.resume().timeout(_nativeDeadline);
        expect(
          await view.controller
              .evaluateJavascript(
                source: '!document.hidden && document.visibilityState === "visible"',
              )
              .timeout(_nativeDeadline),
          isTrue,
        );
      }
      await _expectIsolationProgress(first, firstView);
      await _expectIsolationProgress(peer, peerView);

      expect(await _pauseOutcome(firstView.controller), isNull);
      await _expectIsolationProgress(peer, peerView);
      await firstView.controller.resume().timeout(_nativeDeadline);
      await _expectIsolationProgress(first, firstView);

      await mount(includeFirst: false);
      await tester.pump();
      expect(tester.getRect(find.byKey(peer.key)), peerBounds);
      await _waitForProbeClosed(tester, firstView.nativeChannel);
      await _expectIsolationProgress(peer, peerView);

      // pause/resume מפעילים את ה-browser gate גם אחרי סגירת הבעלים האחר.
      expect(await _pauseOutcome(peerView.controller), isNull);
      await peerView.controller.resume().timeout(_nativeDeadline);
      await _expectIsolationProgress(peer, peerView);
      await _closeProbe(tester, peerView.nativeChannel);
      await WebViewEnvironmentHolder.disposeForAppRestart().timeout(
        _nativeDeadline,
      );
      expect(WebViewEnvironmentHolder.environment, isNull);
      final summary = jsonEncode({
        'sharedBrowserProcessId': browsers.single.pid,
        'hostsCreated': first.creations + peer.creations,
        'nativeHostsClosed': 2,
        'initiallyVisibleViews': 2,
        'firstLoads': first.loads,
        'peerLoads': peer.loads,
        'peerProgressAfterFirstSuspend': true,
        'peerProgressAfterFirstClose': true,
        'peerPauseResumeAfterFirstClose': true,
      });
      debugPrint('[WebView2 isolation] $summary');
    },
    skip: !Platform.isWindows,
  );

  for (final forceHwnd in [false, true]) {
    testWidgets(
      'window capture includes live WebGL (${forceHwnd ? 'HWND' : 'automatic'})',
      (tester) async {
        final binding = IntegrationTestWidgetsFlutterBinding.instance;
        final previousPolicy = binding.framePolicy;
        // WebView2 publishes texture updates asynchronously, outside pump().
        binding.framePolicy =
            LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
        addTearDown(() => binding.framePolicy = previousPolicy);
        final originalMode = Platform.environment[_forceHwndVariable];
        // Automatic must preserve startup's RDP/old-Windows safety choice.
        if (forceHwnd) _setForceHwnd('1');
        addTearDown(() => _setForceHwnd(originalMode));
        final mode = forceHwnd ? 'hwnd' : 'automatic';
        final dataDir = await Directory.systemTemp.createTemp(
          'wv2_report_capture',
        );
        AppPaths.debugOverrideDataRootPath(dataDir.path);
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await WebViewEnvironmentHolder.disposeForAppRestart();
          AppPaths.debugOverrideDataRootPath(null);
          try {
            await dataDir.delete(recursive: true);
          } on FileSystemException catch (error) {
            final code = error.osError?.errorCode;
            // The closing WebView2 processes still hold, or delete, these files.
            if (code != ERROR_SHARING_VIOLATION.code &&
                code != ERROR_DIR_NOT_EMPTY.code &&
                code != ERROR_FILE_NOT_FOUND.code &&
                code != ERROR_PATH_NOT_FOUND.code) {
              rethrow;
            }
            _report({'phase': 'reportCaptureCleanup', 'errorCode': code});
          }
        });
        await tester.pumpWidget(const SizedBox.shrink());
        final window = await prepareWebViewProbeWindow(
          platform: Platform.operatingSystem,
          pumpFrame: tester.pump,
        );
        expect(window['ready'], isTrue, reason: 'Runner window: $window');
        _report({'phase': 'reportCaptureWindow', ...window});
        await WebViewEnvironmentHolder.initialize();
        final probe = await _renderProbe(
          tester,
          WebViewEnvironmentHolder.environment!,
          cycle: 1,
          onCreated: () {},
          captureMarker: true,
        );
        addTearDown(() => _closeProbe(tester, probe.nativeChannel));
        final hwnd = await windowManager.getId().timeout(_nativeDeadline);
        // An unattached key prevents Flutter capture from masking a native failure.
        final absentBoundary = GlobalKey();
        await expectLater(
          AppReportScreenRecorder.captureWindowFrame(
            boundaryKey: absentBoundary,
            hwnd: GetDesktopWindow().address,
            maxWidth: 16,
            maxHeight: 16,
          ),
          throwsStateError,
        );
        _report({
          'phase': 'reportCaptureBackend',
          'framePolicy': binding.framePolicy.name,
          'mode': mode,
          'startupForcedHwnd': originalMode,
          'remoteSession': GetSystemMetrics(SM_REMOTESESSION) != 0,
          'textureRect': find.byType(Texture).evaluate().isEmpty
              ? null
              : tester.getRect(find.byType(Texture)).toString(),
          ...observeWebViewBackend(probe.controller),
        });
        const points = [(0.25, 0.25), (0.5, 0.5), (0.75, 0.75)];
        for (final color in const [
          [17, 204, 68],
          [204, 17, 68],
        ]) {
          final painted = await probe.controller
              .callAsyncJavaScript(
                arguments: {'color': color},
                functionBody: r'''
      document.body.innerHTML = '<canvas id="capture"></canvas>';
      document.body.style.cssText = 'margin:0;overflow:hidden';
      const canvas = document.getElementById('capture');
      canvas.width = window.innerWidth;
      canvas.height = window.innerHeight;
      const gl = canvas.getContext('webgl', {preserveDrawingBuffer: true});
      if (!gl) return {available:false};
      gl.clearColor(color[0]/255,color[1]/255,color[2]/255,1);
      gl.clear(gl.COLOR_BUFFER_BIT);
      await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
      return {available:true, renderer:gl.getParameter(gl.RENDERER)};
    ''',
              )
              .timeout(_nativeDeadline);
          expect((painted!.value as Map)['available'], isTrue);
          final preview = await probe.controller.takeScreenshot().timeout(
            _nativeDeadline,
          );
          expect(
            preview,
            isNotNull,
            reason: 'Chromium must capture the source',
          );
          final source = img.decodePng(preview!);
          expect(source, isNotNull, reason: 'Chromium preview must be a PNG');
          await _saveCaptureDiagnostic('$mode-source-${color.first}', preview);
          final sourceImage = source!;
          final sourcePixels = points.map((point) {
            final (x, y) = point;
            final pixel = sourceImage.getPixel(
              (sourceImage.width * x).floor(),
              (sourceImage.height * y).floor(),
            );
            return [pixel.r, pixel.g, pixel.b, pixel.a];
          }).toList();
          _report({
            'phase': 'reportCaptureSource',
            'color': color,
            'width': sourceImage.width,
            'height': sourceImage.height,
            'samples': sourcePixels,
          });
          for (final pixel in sourcePixels) {
            _expectWebGlColor(pixel, color: color, source: 'Chromium preview');
          }
          await _pumpAndWaitForRaster(tester);
          final frame = await AppReportScreenRecorder.captureWindowFrame(
            boundaryKey: absentBoundary,
            hwnd: hwnd,
            maxWidth: 320,
            maxHeight: 240,
          ).timeout(_nativeDeadline);
          expect(
            frame,
            isNotNull,
            reason: 'Native window capture must produce a frame',
          );
          expect(frame!.width, lessThanOrEqualTo(320));
          expect(frame.height, lessThanOrEqualTo(240));
          await _saveCaptureDiagnostic(
            '$mode-window-${color.first}',
            img.encodePng(
              img.Image.fromBytes(
                width: frame.width,
                height: frame.height,
                bytes: frame.rgba.buffer,
                numChannels: 4,
              ),
            ),
          );
          final markerOffset =
              ((frame.height * 0.02).floor() * frame.width + frame.width ~/ 2) *
              4;
          final marker = frame.rgba.sublist(markerOffset, markerOffset + 4);
          final capturePixels = points.map((point) {
            final (x, y) = point;
            final offset =
                ((frame.height * y).floor() * frame.width +
                    (frame.width * x).floor()) *
                4;
            return frame.rgba.sublist(offset, offset + 4);
          }).toList();
          _report({
            'phase': 'reportCapture',
            'mode': mode,
            'flutterMarker': marker,
            'color': color,
            'width': frame.width,
            'height': frame.height,
            'samples': capturePixels,
            'webgl': painted.value,
          });
          expect(
            marker,
            [26, 60, 128, 255],
            reason: 'The current Flutter frame must be visible in the capture',
          );
          for (final pixel in capturePixels) {
            _expectWebGlColor(
              pixel,
              color: color,
              source: 'Application capture',
            );
          }
        }
        await _checkNativeRecordingResize(tester, absentBoundary, hwnd, mode);
      },
      skip: !Platform.isWindows,
    );
  }
}

Future<void> _checkNativeRecordingResize(
  WidgetTester tester,
  GlobalKey absentBoundary,
  int hwnd,
  String mode,
) async {
  final failed = Completer<void>();
  final sizes = <(int, int)>[];
  final sampleMilliseconds = <int>[];
  var skipped = 0;
  final rssBefore = ProcessInfo.currentRss;
  final session =
      AppReportScreenRecorder(
        maxGifWidth: 160,
        maxGifHeight: 120,
      ).startRecording(
        captureFrame: ({maxWidth, maxHeight}) async {
          final clock = Stopwatch()..start();
          final frame = await AppReportScreenRecorder.captureWindowFrame(
            boundaryKey: absentBoundary,
            hwnd: hwnd,
            maxWidth: maxWidth,
            maxHeight: maxHeight,
          );
          sampleMilliseconds.add(clock.elapsedMilliseconds);
          if (frame == null) {
            skipped++;
          } else {
            sizes.add((frame.width, frame.height));
          }
          return frame;
        },
        onCaptureFailed: () => failed.complete(),
      );
  Future<void> waitForFrames(int count) async {
    final clock = Stopwatch()..start();
    while (session.frameCount < count &&
        !failed.isCompleted &&
        clock.elapsed < _nativeDeadline) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      failed.isCompleted,
      isFalse,
      reason: 'Resize must preserve recording',
    );
    expect(session.frameCount, greaterThanOrEqualTo(count));
  }

  try {
    await waitForFrames(1);
    await windowManager.setSize(const Size(1280, 800));
    await tester.pump();
    await waitForFrames(3);
    final image = await session.stopAndEncode().timeout(_nativeDeadline);
    final gif = img.decodeGif(image.bytes)!;
    expect(gif.numFrames, greaterThanOrEqualTo(3));
    expect((gif.width, gif.height), sizes.first);
    expect(sizes.last, isNot(sizes.first), reason: 'Native bounds must change');
    for (final frame in gif.frames) {
      final pixel = frame.getPixel(frame.width ~/ 2, frame.height ~/ 2);
      _expectWebGlColor(
        [pixel.r, pixel.g, pixel.b, pixel.a],
        color: const [204, 17, 68],
        source: 'Native GIF across resize',
      );
    }
    _report({
      'phase': 'reportCaptureRecordingResize',
      'mode': mode,
      'frames': gif.numFrames,
      'sourceSizes': sizes.map((size) => [size.$1, size.$2]).toList(),
      'skippedSamples': skipped,
      'sampleMilliseconds': sampleMilliseconds,
      'rssBeforeBytes': rssBefore,
      'rssAfterBytes': ProcessInfo.currentRss,
    });
  } finally {
    session.cancel();
    await windowManager.setSize(const Size(1000, 700));
    await tester.pump();
  }
}

const _forceHwndVariable = 'FLUTTER_INAPPWEBVIEW_WINDOWS_FORCE_HWND';

void _setForceHwnd(String? value) {
  final setVariable = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<
        Int32 Function(Pointer<Utf16>, Pointer<Utf16>),
        int Function(Pointer<Utf16>, Pointer<Utf16>)
      >('SetEnvironmentVariableW');
  using((arena) {
    expect(
      setVariable(
        _forceHwndVariable.toNativeUtf16(allocator: arena),
        value == null ? nullptr : value.toNativeUtf16(allocator: arena),
      ),
      isNot(0),
    );
  });
}

Future<void> _saveCaptureDiagnostic(String name, List<int> png) async {
  final output = Platform.environment['OTZARIA_WEBVIEW_CAPTURE_DIAGNOSTICS'];
  if (output == null) return;
  await File(p.join(output, '$name.png')).writeAsBytes(png);
}

void _expectWebGlColor(
  List<num> rgba, {
  required List<int> color,
  required String source,
}) {
  final reason = '$source RGBA: $rgba, expected: $color';
  final high = color[0] > color[1] ? 0 : 1;
  expect(rgba[high], greaterThan(170), reason: reason);
  expect(rgba[1 - high], lessThan(70), reason: reason);
  expect(rgba[2], inInclusiveRange(35, 110), reason: reason);
  expect(rgba[3], 255, reason: reason);
}

Future<void> _pumpAndWaitForRaster(WidgetTester tester) async {
  final dispatcher = PlatformDispatcher.instance;
  final previousFrame = dispatcher.frameData.frameNumber;
  final rasterized = Completer<void>();
  var latestRaster = -1;
  int? requestedFrame;
  void onTimings(List<FrameTiming> timings) {
    for (final timing in timings) {
      if (timing.frameNumber > latestRaster) latestRaster = timing.frameNumber;
    }
    final target = requestedFrame;
    if (!rasterized.isCompleted && target != null && latestRaster >= target) {
      rasterized.complete();
    }
  }

  // pump מחכה ל-Dart; דיווח התזמון מגיע אחרי שלב הרסטר של המנוע.
  final binding = tester.binding;
  binding.addTimingsCallback(onTimings);
  try {
    await tester.pump().timeout(_nativeDeadline);
    requestedFrame = dispatcher.frameData.frameNumber;
    expect(requestedFrame, greaterThan(previousFrame));
    if (latestRaster < requestedFrame) {
      await rasterized.future.timeout(_nativeDeadline);
    }
  } finally {
    binding.removeTimingsCallback(onTimings);
  }
}

Future<String?> _pauseOutcome(InAppWebViewController controller) async {
  try {
    await controller.pause().timeout(_nativeDeadline);
    return null;
  } on PlatformException catch (error) {
    return error.code;
  }
}

Future<void> _resumeAndCheck(
  InAppWebViewController controller,
  int cycle,
  String draft, {
  required String phase,
}) async {
  final watch = Stopwatch()..start();
  await controller.resume().timeout(_nativeDeadline);
  final completionMicros = watch.elapsedMicroseconds;
  final state = await _checkState(controller, cycle, draft);
  final initialTicks = state['ticks'] as num;
  final deadline = Stopwatch()..start();
  num ticks = initialTicks;
  while (ticks <= initialTicks && deadline.elapsed < _nativeDeadline) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    ticks =
        await controller
                .evaluateJavascript(source: 'window.probeTicks')
                .timeout(_nativeDeadline)
            as num;
  }
  expect(ticks, greaterThan(initialTicks), reason: 'טיימר הדף לא חזר לפעול');
  watch.stop();
  _report({
    'cycle': cycle,
    'phase': phase,
    'resumeMicros': completionMicros,
    'resumeToPageProgressMicros': watch.elapsedMicroseconds,
  });
}

Future<Map<String, dynamic>> _checkState(
  InAppWebViewController controller,
  int cycle,
  String draft,
) async {
  final encoded = await controller
      .evaluateJavascript(
        source: '''JSON.stringify({
      value: window.probeValue,
      marker: document.getElementById('marker').textContent,
      draft: document.getElementById('draft').value,
      state: window.probeState,
      ticks: window.probeTicks
    })''',
      )
      .timeout(_nativeDeadline);
  final state = jsonDecode(encoded as String) as Map<String, dynamic>;
  expect(state['value'], 42);
  expect(state['marker'], 'webview-alive');
  expect(state['draft'], draft);
  expect(state['state'], {'schemaVersion': 2, 'revision': cycle});
  return state;
}

typedef _RenderedProbe = ({
  InAppWebViewController controller,
  MethodChannel nativeChannel,
  int Function() loadCount,
});

Future<_RenderedProbe> _renderProbe(
  WidgetTester tester,
  WebViewEnvironment environment, {
  required int cycle,
  required VoidCallback onCreated,
  bool captureMarker = false,
}) async {
  final controllerCompleter = Completer<InAppWebViewController>();
  final loadedCompleter = Completer<void>();
  final webViewKey = UniqueKey();
  final events = <String>[];
  final elapsed = Stopwatch();
  var loadDeadline = cycle == 1 ? _firstLoadDeadline : _loadDeadline;
  var creationFailed = false;
  var loadCount = 0;
  final creationFailures = WindowsWebViewCreationFailures.stream.listen((
    failure,
  ) {
    if (failure.creationKey == webViewKey) {
      creationFailed = true;
      events.add('creation failed: ${failure.error}');
    }
  });

  try {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: captureMarker
              ? const PreferredSize(
                  preferredSize: Size.fromHeight(48),
                  child: ColoredBox(
                    color: Color(0xff1a3c80),
                    child: SizedBox.expand(),
                  ),
                )
              : null,
          body: InAppWebView(
            key: webViewKey,
            webViewEnvironment: environment,
            initialData: InAppWebViewInitialData(data: _probeHtml),
            onWebViewCreated: (controller) {
              // ההארכה מיועדת ליצירה הקרה; לניווט אחריה נשארות עד 30 שניות.
              final navigationDeadline = elapsed.elapsed + _loadDeadline;
              if (navigationDeadline < loadDeadline) {
                loadDeadline = navigationDeadline;
              }
              onCreated();
              controllerCompleter.complete(controller);
            },
            onLoadStart: (controller, url) => events.add('load started: $url'),
            onLoadStop: (controller, url) {
              loadCount++;
              events.add('load stopped: $url');
              if (!loadedCompleter.isCompleted) loadedCompleter.complete();
            },
            onReceivedError: (controller, request, error) => events.add(
              'navigation failed: ${request.url}, '
              'mainFrame=${request.isForMainFrame}, '
              '${error.type}: ${error.description}',
            ),
            onReceivedHttpError: (controller, request, response) => events.add(
              'HTTP failed: ${request.url}, status=${response.statusCode}',
            ),
            onProcessFailed: (controller, detail) => events.add(
              'process failed: ${detail.kind}, reason=${detail.reason}, '
              'exitCode=${detail.exitCode}',
            ),
          ),
        ),
      ),
    );

    elapsed.start();
    while (!loadedCompleter.isCompleted &&
        !creationFailed &&
        elapsed.elapsed < loadDeadline) {
      await tester.pump(const Duration(milliseconds: 100));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(creationFailed, isFalse, reason: 'cycle=$cycle, events=$events');
    expect(
      loadedCompleter.isCompleted,
      isTrue,
      reason:
          'הדף לא סיים להיטען תוך ${loadDeadline.inSeconds} שניות — מסך ריק? '
          'cycle=$cycle, controllerCreated=${controllerCompleter.isCompleted}, '
          'events=$events',
    );

    final controller = await controllerCompleter.future;
    final nativeChannel = MethodChannel(
      'com.pichillilorenzo/flutter_inappwebview_${controller.getViewId()}',
    );
    await nativeChannel
        .invokeMethod<Object?>('getUrl', {})
        .timeout(
          _nativeDeadline,
        );
    return (
      controller: controller,
      nativeChannel: nativeChannel,
      loadCount: () => loadCount,
    );
  } finally {
    await creationFailures.cancel();
  }
}

Future<void> _closeProbe(WidgetTester tester, MethodChannel channel) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await _waitForProbeClosed(tester, channel);
}

Future<void> _waitForProbeClosed(
  WidgetTester tester,
  MethodChannel channel,
) async {
  final deadline = Stopwatch()..start();
  while (deadline.elapsed < _nativeDeadline) {
    try {
      await channel
          .invokeMethod<Object?>('getUrl', {})
          .timeout(_nativeDeadline);
    } on MissingPluginException {
      // ה-manager מסיר את ערוץ המופע ומוחק את ה-host באותה קריאת dispose.
      return;
    }
    await tester.pump(const Duration(milliseconds: 50));
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  fail('ערוץ המופע הנייטיבי נשאר רשום אחרי הסרת ה-widget');
}

class _IsolationProbe {
  _IsolationProbe(this.name, this.revision)
    : key = ValueKey('isolation-view-$name'),
      documentId = '$name-${DateTime.now().microsecondsSinceEpoch}';

  final String name;
  final int revision;
  final Key key;
  final String documentId;
  final created = Completer<InAppWebViewController>();
  final loaded = Completer<void>();
  final events = <String>[];
  InAppWebViewController? currentController;
  int creations = 0;
  int loads = 0;
  String get draft => 'draft-$name: טיוטה עצמאית';

  Widget widget(WebViewEnvironment environment) => InAppWebView(
    key: key,
    webViewEnvironment: environment,
    initialData: InAppWebViewInitialData(data: _probeHtml),
    onWebViewCreated: (controller) {
      creations++;
      currentController = controller;
      if (!created.isCompleted) created.complete(controller);
    },
    onLoadStop: (controller, url) {
      loads++;
      if (!loaded.isCompleted) loaded.complete();
    },
    onReceivedError: (controller, request, error) => events.add(
      '${request.url}: ${error.type}: ${error.description}',
    ),
    onProcessFailed: (controller, detail) => events.add(
      '${detail.kind}: ${detail.reason}, exitCode=${detail.exitCode}',
    ),
  );

  Future<_RenderedProbe> ready(WidgetTester tester) async {
    final deadline = Stopwatch()..start();
    while (!loaded.isCompleted &&
        deadline.elapsed < const Duration(seconds: 30)) {
      await tester.pump(const Duration(milliseconds: 100));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(
      loaded.isCompleted,
      isTrue,
      reason: 'מופע $name לא נטען תוך 30 שניות: $events',
    );
    final controller = await created.future.timeout(_nativeDeadline);
    final channel = MethodChannel(
      'com.pichillilorenzo/flutter_inappwebview_${controller.getViewId()}',
    );
    await channel.invokeMethod<Object?>('getUrl', {}).timeout(_nativeDeadline);
    return (
      controller: controller,
      nativeChannel: channel,
      loadCount: () => loads,
    );
  }

  Future<void> initialize(_RenderedProbe view) async {
    final values = jsonEncode({
      'revision': revision,
      'draft': draft,
      'documentId': documentId,
    });
    await view.controller
        .evaluateJavascript(
          source:
              '''(() => {
      const values = $values;
      window.probeState.revision = values.revision;
      document.getElementById('draft').value = values.draft;
      window.probeDocumentId = values.documentId;
      window.probeProgress = [];
      setInterval(() => {
        window.probeProgress.push({at: Date.now(), ticks: window.probeTicks});
        if (window.probeProgress.length > 100) window.probeProgress.shift();
      }, 50);
    })()''',
        )
        .timeout(_nativeDeadline);
  }
}

Future<void> _expectIsolationProgress(
  _IsolationProbe probe,
  _RenderedProbe view,
) async {
  // קריאת JS עלולה להעיר מופע מושהה; סופרים רק טיקים שקדמו לקריאה.
  final startMs = DateTime.now().millisecondsSinceEpoch;
  await Future<void>.delayed(const Duration(seconds: 1));
  final endMs = DateTime.now().millisecondsSinceEpoch;
  final encoded = await view.controller
      .evaluateJavascript(source: 'JSON.stringify(window.probeProgress)')
      .timeout(_nativeDeadline);
  final samples = (jsonDecode(encoded as String) as List)
      .cast<Map<String, dynamic>>()
      .where(
        (sample) =>
            (sample['at'] as num) > startMs && (sample['at'] as num) < endMs,
      )
      .toList();
  final midpointMs = startMs + (endMs - startMs) ~/ 2;
  for (final half in [
    samples.where((sample) => (sample['at'] as num) < midpointMs).toList(),
    samples.where((sample) => (sample['at'] as num) >= midpointMs).toList(),
  ]) {
    expect(
      half.length,
      greaterThanOrEqualTo(2),
      reason: 'מופע ${probe.name} לא דגם התקדמות בכל חצי של החלון השקט',
    );
    expect(
      half.last['ticks'],
      greaterThan(half.first['ticks'] as num),
      reason: 'טיימר ${probe.name} נעצר במהלך החלון השקט',
    );
  }
  await _checkState(view.controller, probe.revision, probe.draft);
  expect(
    await view.controller
        .evaluateJavascript(source: 'window.probeDocumentId')
        .timeout(_nativeDeadline),
    probe.documentId,
  );
  expect(probe.currentController, same(view.controller));
  expect(probe.creations, 1);
  expect(view.loadCount(), 1);
}

typedef _IdentifiedWebViewProcess = ({String kind, int pid, String? page});

typedef _ProcessPoint = ({
  int creation100ns,
  int? exit100ns,
  int cpu100ns,
  int? privateBytes,
});

typedef _ProcessInterval = ({
  Map<int, _ProcessPoint> before,
  Map<int, _ProcessPoint> after,
  int elapsedMicros,
});

Future<Map<int, _IdentifiedWebViewProcess>> _processes(
  WebViewEnvironment environment,
) async {
  final infos = await environment.getProcessInfos().timeout(_nativeDeadline);
  return {
    for (final info in infos)
      ?info.processId: (
        kind: info.kind.name(),
        pid: info.processId!,
        page: null,
      ),
  };
}

Map<int, _ProcessPoint> _processPoints(Set<int> ids) => {
  for (final id in ids) id: ?_processPoint(id),
};

_ProcessPoint? _processPoint(int id) {
  final handle = OpenProcess(
    PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_SYNCHRONIZE,
    false,
    id,
  );
  if (!handle.value.isValid) return null;
  try {
    final point = _readProcessPoint(handle.value);
    return point?.exit100ns == null ? point : null;
  } finally {
    handle.value.close();
  }
}

/// exitTime אינו מוגדר בתהליך חי. Wait(0) הוא בדיקת חיות שאינה חוסמת.
_ProcessPoint? _readProcessPoint(HANDLE handle) {
  final times = calloc<FILETIME>(4);
  final counters = calloc<PROCESS_MEMORY_COUNTERS>();
  try {
    for (var attempt = 0; attempt < 2; attempt++) {
      final before = WaitForSingleObject(handle, 0).value;
      if (before != WAIT_OBJECT_0 && before != WAIT_TIMEOUT) return null;
      final result = GetProcessTimes(
        handle,
        times,
        times + 1,
        times + 2,
        times + 3,
      );
      if (!result.value) return null;
      final creation = _fileTimeTicks(times[0]);
      final cpu = _fileTimeTicks(times[2]) + _fileTimeTicks(times[3]);
      if (before == WAIT_OBJECT_0) {
        final exit = _fileTimeTicks(times[1]);
        if (exit <= 0 || exit < creation) return null;
        return (
          creation100ns: creation,
          exit100ns: exit,
          cpu100ns: cpu,
          privateBytes: 0,
        );
      }
      final size = sizeOf<PROCESS_MEMORY_COUNTERS>();
      counters.ref.cb = size;
      final memory = GetProcessMemoryInfo(handle, counters, size);
      final after = WaitForSingleObject(handle, 0).value;
      if (after == WAIT_TIMEOUT) {
        return (
          creation100ns: creation,
          exit100ns: null,
          cpu100ns: cpu,
          privateBytes: memory.value ? counters.ref.PagefileUsage : null,
        );
      }
      if (after != WAIT_OBJECT_0) return null;
      // יצא במהלך הקריאה: קוראים שוב רק אחרי אישור היציאה, לקבלת מוני הסיום.
    }
    return null;
  } finally {
    calloc.free(times);
    calloc.free(counters);
  }
}

class _TrackedProcess {
  _TrackedProcess(this.info, this.creation100ns, this._handle);

  factory _TrackedProcess.capture(_IdentifiedWebViewProcess info) {
    final handle = OpenProcess(
      PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_SYNCHRONIZE,
      false,
      info.pid,
    ).value;
    if (!handle.isValid) return _TrackedProcess(info, null, null);
    var adopted = false;
    try {
      final point = _readProcessPoint(handle);
      if (point == null || point.exit100ns != null) {
        return _TrackedProcess(info, null, null);
      }
      final process = _TrackedProcess(info, point.creation100ns, handle);
      adopted = true;
      return process;
    } finally {
      if (!adopted) handle.close();
    }
  }

  final _IdentifiedWebViewProcess info;
  final int? creation100ns;
  HANDLE? _handle;

  _ProcessPoint? read() {
    final handle = _handle;
    if (handle == null) return null;
    final point = _readProcessPoint(handle);
    return point?.creation100ns == creation100ns ? point : null;
  }

  void close() {
    final handle = _handle;
    _handle = null;
    handle?.close();
  }
}

typedef _TrackedProcesses = ({
  List<_TrackedProcess> entries,
  bool captureListStable,
});

Future<_TrackedProcesses> _captureTrackedProcesses(
  WebViewEnvironment environment,
) async {
  final before = await _processes(environment);
  final tracked = <_TrackedProcess>[];
  try {
    for (final process in before.values) {
      tracked.add(_TrackedProcess.capture(process));
    }
    final after = await _processes(environment);
    // אותו PID חייב עדיין להשתייך לסביבה לפני הסגירה; ה-handle מכאן ואילך
    // מצביע לאותה זהות OS גם לאחר exit ושימוש חוזר ב-PID.
    for (final process in tracked) {
      if (after[process.info.pid]?.kind != process.info.kind) {
        process.close();
      }
    }
    return (
      entries: tracked,
      captureListStable:
          before.isNotEmpty &&
          setEquals(before.keys.toSet(), after.keys.toSet()) &&
          before.values.every((p) => after[p.pid]?.kind == p.kind),
    );
  } catch (_) {
    for (final process in tracked) {
      process.close();
    }
    rethrow;
  }
}

Future<void> _measureTrackedProcesses(
  _TrackedProcesses tracked,
  int cycle,
  String phase,
  Stopwatch boundaryClock,
) async {
  Map<int, _ProcessPoint> read() => {
    for (final process in tracked.entries) process.info.pid: ?process.read(),
  };

  // מספר קטן וקבוע של handles, ללא lookup נוסף לפי PID או המתנה חוסמת.
  final before = read();
  final clock = Stopwatch()..start();
  await Future<void>.delayed(const Duration(milliseconds: 750));
  final after = read();
  clock.stop();
  final delta = <int, int>{
    for (final process in tracked.entries)
      if (before[process.info.pid] case final previous?)
        if (after[process.info.pid] case final current?)
          if (current.cpu100ns >= previous.cpu100ns &&
              (previous.exit100ns == null ||
                  previous.exit100ns == current.exit100ns))
            process.info.pid: current.cpu100ns - previous.cpu100ns,
  };
  final unreadable = tracked.entries.length - after.length;
  final exited = after.values.where((point) => point.exit100ns != null).length;
  final alive = after.length - exited;
  // שלמות מתייחסת לזהויות שנלכדו בלבד, גם אם נוספו תהליכים בזמן הלכידה.
  final cpuComplete =
      tracked.entries.isNotEmpty && delta.length == tracked.entries.length;
  final memoryComplete =
      tracked.entries.isNotEmpty &&
      unreadable == 0 &&
      after.values.every((point) => point.privateBytes != null);
  _report({
    'cycle': cycle,
    'phase': phase,
    'processScope': 'fixed WebView2 identities captured before host close; host and later processes excluded',
    'captureListStable': tracked.captureListStable,
    'trackedProcesses': tracked.entries.length,
    'trackedAlive': alive,
    'trackedExited': exited,
    'trackedUnreadable': unreadable,
    'intervalMicros': clock.elapsedMicroseconds,
    'observedAfterBoundaryMicros': boundaryClock.elapsedMicroseconds,
    'trackedCpuComplete': cpuComplete,
    'trackedCpuPercentOfOneCore': cpuComplete
        ? 100 *
              delta.values.fold(0, (sum, ticks) => sum + ticks) /
              (clock.elapsedMicroseconds * 10)
        : null,
    'privateMemoryMetric': 'windowsPrivateCommit',
    'privateMemoryUnit': 'MiB',
    'trackedMemoryComplete': memoryComplete,
    'trackedAlivePrivateCommitMiB': memoryComplete
        ? (after.values.fold(0, (sum, point) => sum + point.privateBytes!) /
                  (1 << 20))
              .round()
        : null,
  });
}

int _fileTimeTicks(FILETIME time) =>
    (time.dwHighDateTime << 32) | time.dwLowDateTime;

Future<_ProcessInterval> _processInterval(Set<int> ids) async {
  final before = _processPoints(ids);
  final clock = Stopwatch()..start();
  await Future<void>.delayed(const Duration(milliseconds: 750));
  final after = _processPoints(ids);
  clock.stop();
  return (
    before: before,
    after: after,
    elapsedMicros: clock.elapsedMicroseconds,
  );
}

Future<void> _measureResources(
  WebViewEnvironment environment,
  int cycle,
  String phase,
  int sample,
) async {
  final beforeProcesses = await _processes(environment);
  final beforeIds = {pid, ...beforeProcesses.keys};
  final interval = await Isolate.run(() => _processInterval(beforeIds));
  final before = interval.before;
  final after = interval.after;
  final afterProcesses = await _processes(environment);
  final afterIds = {pid, ...afterProcesses.keys};
  final delta = <int, int>{
    for (final id in beforeIds.intersection(afterIds))
      if (before[id] case final previous?)
        if (after[id] case final current?)
          if (previous.creation100ns == current.creation100ns &&
              current.cpu100ns >= previous.cpu100ns)
            id: current.cpu100ns - previous.cpu100ns,
  };
  // getProcessInfos מחזיר רשימה ריקה גם כשהשאילתה הנייטיבית אינה זמינה.
  final webviewCpuComplete =
      beforeProcesses.isNotEmpty &&
      setEquals(beforeProcesses.keys.toSet(), afterProcesses.keys.toSet()) &&
      afterProcesses.keys.every(delta.containsKey);
  double percentOfOneCore(int ticks) =>
      100 * ticks / (interval.elapsedMicros * 10);
  final webviewTicks = webviewCpuComplete
      ? afterProcesses.keys.fold(0, (sum, id) => sum + delta[id]!)
      : null;
  final processes = afterProcesses.values.toList();
  final memoryComplete =
      webviewCpuComplete &&
      afterIds.every(
        (id) => delta.containsKey(id) && after[id]?.privateBytes != null,
      );
  // PID שהוחלף או קריאה שנכשלה אינם זיכרון אפס; אין סכום חלקי שנראה מלא.
  final memory = memoryComplete
      ? buildProcessTreeSample(
          metric: ProcessMemoryMetric.privateCommit,
          hostBytes: after[pid]!.privateBytes,
          processes: [
            for (final process in processes)
              (
                kind: process.kind,
                bytes: after[process.pid]!.privateBytes,
                page: null,
              ),
          ],
        )
      : null;
  _report({
    'cycle': cycle,
    'phase': phase,
    'sample': sample,
    'intervalMicros': interval.elapsedMicros,
    'logicalProcessors': Platform.numberOfProcessors,
    'hostCpuPercentOfOneCore': delta[pid] == null
        ? null
        : percentOfOneCore(delta[pid]!),
    'webviewCpuPercentOfOneCore': webviewTicks == null
        ? null
        : percentOfOneCore(webviewTicks),
    'webviewCpuComplete': webviewCpuComplete,
    'webviewProcessesBefore': beforeProcesses.length,
    'webviewProcessesAfter': afterProcesses.length,
    'webviewProcessListEmpty': afterProcesses.isEmpty,
    'browserChildrenAfter': processes.where((p) => p.kind != 'BROWSER').length,
    'privateMemoryMetric': 'windowsPrivateCommit',
    'privateMemoryUnit': 'MiB',
    'hostPrivateCommitMiB':
        delta.containsKey(pid) && after[pid]?.privateBytes != null
        ? (after[pid]!.privateBytes! / (1 << 20)).round()
        : null,
    'memoryComplete': memoryComplete,
    'memory': memory?.toJson(),
  });
}

void _report(Map<String, Object?> values) {
  debugPrint(
    '[WebView2 lifecycle] ${jsonEncode({
      'schemaVersion': 1,
      'source': 'synthetic CI/debug sample; not production savings evidence',
      'processScope': 'host plus WebView2 environment process list',
      ...values,
    })}',
  );
}

Future<Object?> _storagePage(
  WebViewEnvironment environment,
  InstalledPlugin plugin,
  WebUri url,
  String body, {
  Future<void> Function()? whileOpen,
}) async {
  final ready = Completer<InAppWebViewController>();
  final view = HeadlessInAppWebView(
    webViewEnvironment: environment,
    initialUrlRequest: URLRequest(url: url),
    initialSettings: InAppWebViewSettings(
      resourceCustomSchemes: isPluginAssetScheme(url.scheme)
          ? [url.scheme]
          : [],
    ),
    onLoadResourceWithCustomScheme: (_, request) => servePluginAsset(
      url: request.url,
      pluginId: plugin.pluginId,
      rootPath: plugin.resolvedRootPath,
      origin: pluginAssetOriginFor(plugin),
      headlessEntrypoint: plugin.manifest.headless
          ? plugin.entrypointPath
          : null,
    ),
    onLoadStop: (controller, loadedUrl) {
      if (!ready.isCompleted && loadedUrl?.uriValue == url.uriValue) {
        ready.complete(controller);
      }
    },
    onReceivedError: (_, request, error) {
      if (!ready.isCompleted && request.isForMainFrame != false) {
        ready.completeError(StateError(error.description));
      }
    },
  );
  try {
    await view.run();
    final controller = await ready.future.timeout(_firstLoadDeadline);
    final result = await controller
        .callAsyncJavaScript(functionBody: body)
        .timeout(_loadDeadline);
    expect(result?.error, isNull);
    await whileOpen?.call();
    return result?.value;
  } finally {
    await view.dispose();
  }
}
