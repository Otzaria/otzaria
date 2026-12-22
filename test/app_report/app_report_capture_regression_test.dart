import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:otzaria/app_report/services/app_report_capture_coordinator.dart';
import 'package:otzaria/app_report/services/app_report_capture_encoder.dart';
import 'package:otzaria/app_report/services/app_report_screen_recorder.dart';
import 'package:otzaria/app_report/services/app_report_capture_frame.dart';
import 'package:otzaria/app_report/services/app_report_native_capture.dart';
import 'package:otzaria/app_report/services/app_report_capture_pointer_tracker.dart';
import 'package:otzaria/app_report/view/widgets/app_report_recording_overlay.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';

import '../support/force_gc.dart';

CapturedRgbaFrame _frame(int width, int height, {required bool red}) {
  final bytes = Uint8List(width * height * 4);
  for (var i = 0; i < bytes.length; i += 4) {
    bytes[i] = red ? 255 : 0;
    bytes[i + 2] = red ? 0 : 255;
    bytes[i + 3] = 255;
  }
  return CapturedRgbaFrame(rgba: bytes, width: width, height: height);
}

int? _nullableResult(bool omit) => omit ? null : 42;

int _slowEncode(SendPort started) {
  started.send(null);
  final watch = Stopwatch()..start();
  while (watch.elapsed < const Duration(seconds: 5)) {}
  return 42;
}

class _HeldEncoder extends AppReportCaptureEncoder {
  final exit = Completer<void>();
  var started = false;

  @override
  Future<R> run<M, R>(R Function(M) encode, M message) async {
    started = true;
    await exit.future;
    throw StateError('Capture cancelled');
  }

  @override
  Future<void>? cancel() => started ? exit.future : null;
}

class _DelayedBoundary extends SingleChildRenderObjectWidget {
  const _DelayedBoundary({
    required super.key,
    required this.image,
    required super.child,
  });

  final Future<ui.Image> image;

  @override
  RenderRepaintBoundary createRenderObject(BuildContext context) =>
      _DelayedRenderBoundary(image);
}

class _DelayedRenderBoundary extends RenderRepaintBoundary {
  _DelayedRenderBoundary(this.image);

  final Future<ui.Image> image;

  @override
  Future<ui.Image> toImage({double pixelRatio = 1}) => image;
}

void main() {
  testWidgets(
    'a 4K screenshot is bounded before pointer painting and encoding',
    (
      tester,
    ) async {
      tester.view.physicalSize = const Size(3840, 2160);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: const ColoredBox(color: Color(0xffcc1144)),
        ),
      );
      final image = await tester.runAsync(
        () => AppReportScreenRecorder().captureScreenshot(
          captureFrame: ({maxWidth, maxHeight}) =>
              AppReportScreenRecorder.captureWindowFrame(
                boundaryKey: boundary,
                maxWidth: maxWidth,
                maxHeight: maxHeight,
              ),
          pointerSample: const AppReportPointerSample(
            position: Offset(1920, 1080),
            viewportSize: Size(3840, 2160),
            clickAge: null,
          ),
        ),
      );
      final png = img.decodePng(image!.bytes)!;
      expect((png.width, png.height), (1920, 1080));
      final pointer = png.getPixel(960, 540);
      expect([pointer.r, pointer.g, pointer.b], [255, 255, 255]);
    },
  );

  test('native capture keeps genuine HRESULT failures fatal', () {
    expect(nativeReportFrameAvailable(0, 8), isTrue);
    expect(
      () => nativeReportFrameAvailable(0x80070005.toSigned(32), 1),
      throwsStateError,
    );
  });

  test(
    'a native resize retry preserves frames and recording continues',
    () async {
      final sampled = Completer<void>();
      final failed = Completer<void>();
      var calls = 0;
      final session = AppReportScreenRecorder(fps: 20).startRecording(
        captureFrame: ({maxWidth, maxHeight}) async {
          calls++;
          if (calls == 2 &&
              !nativeReportFrameAvailable(0x800704d5.toSigned(32), 7)) {
            return null;
          }
          if (calls >= 4) {
            if (!sampled.isCompleted) sampled.complete();
            return null;
          }
          return _frame(calls == 1 ? 32 : 16, 24, red: calls == 1);
        },
        onCaptureFailed: () => failed.complete(),
      );
      addTearDown(session.cancel);
      await Future.any([
        sampled.future,
        failed.future.then((_) => throw StateError('Resize aborted recording')),
      ]).timeout(const Duration(seconds: 5));
      final image = await session.stopAndEncode();
      final gif = img.decodeGif(image.bytes)!;
      expect(failed.isCompleted, isFalse);
      expect(gif.numFrames, 2);
      expect((gif.width, gif.height), (32, 24));
      expect(gif.frames.first.getPixel(16, 12).r, greaterThan(200));
      expect(gif.frames.last.getPixel(16, 12).b, greaterThan(200));
    },
  );

  test(
    'encoder waits for exit on success and error, then accepts another job',
    () async {
      final encoder = AppReportCaptureEncoder();
      addTearDown(encoder.cancel);
      expect(await encoder.run(_nullableResult, true), isNull);
      await expectLater(
        encoder.run(int.parse, 'invalid'),
        throwsA(isA<RemoteError>()),
      );
      expect(await encoder.run(_nullableResult, false), 42);
      expect(encoder.cancel(), isNull);
    },
  );

  test('spawn failure releases encoder ownership', () async {
    final encoder = AppReportCaptureEncoder();
    addTearDown(encoder.cancel);
    final unsendable = ReceivePort();
    addTearDown(unsendable.close);
    await expectLater(
      encoder.run(identityHashCode, unsendable),
      throwsArgumentError,
    );
    expect(await encoder.run(_nullableResult, false), 42);
  });

  test('a fast result still drains on cancellation during spawn', () async {
    final encoder = AppReportCaptureEncoder();
    addTearDown(encoder.cancel);
    final rejected = expectLater(
      encoder.run(_nullableResult, true),
      throwsStateError,
    );
    await encoder.cancel()!.timeout(const Duration(seconds: 2));
    await rejected;
    expect(encoder.cancel(), isNull);
  });

  test('cancelling during spawn waits for worker exit', () async {
    final encoder = AppReportCaptureEncoder();
    final started = ReceivePort();
    addTearDown(started.close);
    addTearDown(encoder.cancel);
    final rejected = expectLater(
      encoder.run(_slowEncode, started.sendPort),
      throwsStateError,
    );
    final exit = encoder.cancel();
    expect(exit, isNotNull);
    expect(encoder.cancel(), same(exit));
    await exit!.timeout(const Duration(seconds: 2));
    await rejected;
    expect(encoder.cancel(), isNull);
  });

  test(
    'active encoding is stopped without blocking another recording',
    () async {
      final encoder = AppReportCaptureEncoder();
      final started = ReceivePort();
      addTearDown(started.close);
      addTearDown(encoder.cancel);
      var finished = false;
      final rejected = expectLater(
        encoder.run(_slowEncode, started.sendPort),
        throwsStateError,
      ).whenComplete(() => finished = true);
      await started.first.timeout(const Duration(seconds: 2));

      await expectLater(encoder.run(_nullableResult, false), throwsStateError);
      final stopped = Completer<void>();
      final recording =
          AppReportScreenRecorder(
            maxDuration: const Duration(milliseconds: 150),
          ).startRecording(
            captureFrame: ({maxWidth, maxHeight}) async =>
                _frame(32, 24, red: true),
            onAutoStopReached: stopped.complete,
          );
      addTearDown(recording.cancel);
      await stopped.future.timeout(const Duration(seconds: 2));
      expect((await recording.stopAndEncode()).mimeType, 'image/gif');
      expect(finished, isFalse);

      await encoder.cancel()!.timeout(const Duration(seconds: 2));
      await rejected;
      expect(encoder.cancel(), isNull);
      await expectLater(encoder.run(_nullableResult, false), throwsStateError);
    },
  );

  testWidgets('a pending Flutter capture owns only its original boundary', (
    tester,
  ) async {
    final a = GlobalKey();
    final b = GlobalKey();
    final firstImage = Completer<ui.Image>();
    final secondImage = Completer<ui.Image>();
    await tester.pumpWidget(
      Row(
        textDirection: TextDirection.ltr,
        children: [
          _DelayedBoundary(
            key: a,
            image: firstImage.future,
            child: const SizedBox.square(dimension: 32),
          ),
          _DelayedBoundary(
            key: b,
            image: secondImage.future,
            child: const SizedBox.square(dimension: 32),
          ),
        ],
      ),
    );
    final source = AppReportScreenRecorder.captureWindowFrame(boundaryKey: a);
    final first = expectLater(source, throwsStateError);
    final timedOut = expectLater(
      source.timeout(const Duration(milliseconds: 10)),
      throwsA(isA<TimeoutException>()),
    );
    await tester.pump(const Duration(milliseconds: 10));
    await timedOut;
    expect(
      await AppReportScreenRecorder.captureWindowFrame(boundaryKey: a),
      isNull,
    );

    final second = expectLater(
      AppReportScreenRecorder.captureWindowFrame(boundaryKey: b),
      throwsStateError,
    );
    secondImage.completeError(StateError('second boundary completed'));
    await second;
    expect(
      await AppReportScreenRecorder.captureWindowFrame(boundaryKey: a),
      isNull,
    );
    firstImage.completeError(StateError('first boundary completed'));
    await first;
    await expectLater(
      AppReportScreenRecorder.captureWindowFrame(boundaryKey: a),
      throwsStateError,
    );
  });

  testWidgets('only the same window awaits a cancelled encoder', (
    tester,
  ) async {
    final firstKeys = AppWindowKeys(id: const AppWindowId('encoder-drain'));
    final secondKeys = AppWindowKeys(id: const AppWindowId('encoder-peer'));
    AppWindowKeys.register(firstKeys);
    AppWindowKeys.register(secondKeys);
    addTearDown(() {
      AppWindowKeys.unregister(firstKeys);
      AppWindowKeys.unregister(secondKeys);
    });

    final held = _HeldEncoder();
    Future<Object?> start(
      AppWindowKeys keys, {
      AppReportCaptureEncoder? encoder,
    }) => runAppReportScreenCapture(
      windowKeys: keys,
      mode: AppReportCaptureMode.screenshot,
      maxBudgetBytes: 1024 * 1024,
      captureFrameOverride: ({maxWidth, maxHeight}) async =>
          _frame(32, 24, red: true),
      encoderOverride: encoder,
    );

    final first = start(firstKeys, encoder: held);
    (firstKeys.captureOverlay.value! as AppReportRecordingOverlay).onConfirm();
    await tester.pump();
    await tester.pump();
    expect(held.started, isTrue);

    firstKeys.cancelReportCapture();
    await tester.pump();
    expect(await first, isNull);

    final restarted = start(firstKeys);
    final peer = start(secondKeys);
    await tester.pump();
    expect(firstKeys.captureOverlay.value, isNull);
    expect(secondKeys.captureOverlay.value, isA<AppReportRecordingOverlay>());

    held.exit.complete();
    await tester.pump();
    expect(firstKeys.captureOverlay.value, isA<AppReportRecordingOverlay>());
    firstKeys.cancelReportCapture();
    secondKeys.cancelReportCapture();
    await tester.pump();
    expect(await restarted, isNull);
    expect(await peer, isNull);
  });

  testWidgets('closing a window completes a pending screenshot', (
    tester,
  ) async {
    final keys = AppWindowKeys(id: const AppWindowId('capture-close'));
    AppWindowKeys.register(keys);
    addTearDown(() => AppWindowKeys.unregister(keys));
    var completed = false;
    final capture =
        runAppReportScreenCapture(
          windowKeys: keys,
          mode: AppReportCaptureMode.screenshot,
          maxBudgetBytes: 1024 * 1024,
        ).then((value) {
          completed = true;
          return value;
        });
    await tester.pump();
    expect(completed, isFalse);

    AppWindowKeys.unregister(keys);
    await tester.pump();
    expect(completed, isTrue);
    expect(await capture, isNull);
  });

  testWidgets('a second capture cannot replace the active overlay', (
    tester,
  ) async {
    final keys = AppWindowKeys(id: const AppWindowId('capture-owner'));
    AppWindowKeys.register(keys);
    addTearDown(() => AppWindowKeys.unregister(keys));
    final first = runAppReportScreenCapture(
      windowKeys: keys,
      mode: AppReportCaptureMode.screenshot,
      maxBudgetBytes: 1024 * 1024,
    );
    final overlay = keys.captureOverlay.value! as AppReportRecordingOverlay;
    var rejected = false;
    final second =
        runAppReportScreenCapture(
          windowKeys: keys,
          mode: AppReportCaptureMode.screenshot,
          maxBudgetBytes: 1024 * 1024,
        ).then((value) {
          rejected = true;
          return value;
        });
    try {
      await tester.pump();
      expect(keys.captureOverlay.value, same(overlay));
      expect(rejected, isTrue);
    } finally {
      final current = keys.captureOverlay.value as AppReportRecordingOverlay?;
      current?.onCancel();
      overlay.onCancel();
      await tester.pump();
    }
    expect(await first, isNull);
    expect(await second, isNull);
  });

  test(
    'a failed sample is reported at stop without an uncaught zone error',
    () async {
      final uncaught = <Object>[];
      await runZonedGuarded<Future<void>>(() async {
        final session = AppReportScreenRecorder().startRecording(
          captureFrame: ({maxWidth, maxHeight}) async =>
              throw StateError('sample failed'),
        );
        addTearDown(session.cancel);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        await expectLater(session.stopAndEncode(), throwsStateError);
      }, (error, _) => uncaught.add(error));
      expect(uncaught, isEmpty);
    },
  );

  test(
    'resizing a recorded window preserves the entire next GIF frame',
    () async {
      var captures = 0;
      final secondSample = Completer<void>();
      final session = AppReportScreenRecorder(fps: 20).startRecording(
        captureFrame: ({maxWidth, maxHeight}) async {
          captures++;
          if (captures == 1) return _frame(80, 60, red: false);
          if (!secondSample.isCompleted) secondSample.complete();
          return _frame(40, 30, red: true);
        },
      );
      addTearDown(session.cancel);
      await secondSample.future.timeout(const Duration(seconds: 5));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final result = await session.stopAndEncode();
      final gif = img.decodeGif(result.bytes)!;
      expect(gif.numFrames, greaterThanOrEqualTo(2));
      final last = gif.frames.last;
      expect((last.width, last.height), (80, 60));
      final outsideOldFrame = last.getPixel(70, 50);
      expect(outsideOldFrame.r, greaterThan(230));
      expect(outsideOldFrame.b, lessThan(25));
    },
  );
  testWidgets(
    'closing during a screenshot releases the pending native result',
    (tester) async {
      final keys = AppWindowKeys(id: const AppWindowId('capture-in-flight'));
      AppWindowKeys.register(keys);
      addTearDown(() => AppWindowKeys.unregister(keys));
      final pending = Completer<CapturedRgbaFrame?>();
      var requested = false;
      var completed = false;
      final capture =
          runAppReportScreenCapture(
            windowKeys: keys,
            mode: AppReportCaptureMode.screenshot,
            maxBudgetBytes: 1024 * 1024,
            captureFrameOverride: ({maxWidth, maxHeight}) {
              requested = true;
              return pending.future;
            },
          ).then((value) {
            completed = true;
            return value;
          });
      (keys.captureOverlay.value! as AppReportRecordingOverlay).onConfirm();
      await tester.pump();
      await tester.pump();
      expect(requested, isTrue);
      AppWindowKeys.unregister(keys);
      await tester.pump();
      expect(completed, isTrue);
      expect(await capture, isNull);
      pending.complete(_frame(32, 24, red: true));
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('closing one window leaves the other capture running', (
    tester,
  ) async {
    final first = AppWindowKeys(id: const AppWindowId('independent-first'));
    final second = AppWindowKeys(id: const AppWindowId('independent-second'));
    AppWindowKeys.register(first);
    AppWindowKeys.register(second);
    addTearDown(() {
      AppWindowKeys.unregister(first);
      AppWindowKeys.unregister(second);
    });
    Future<Object?> capture(AppWindowKeys keys) => runAppReportScreenCapture(
      windowKeys: keys,
      mode: AppReportCaptureMode.screenshot,
      maxBudgetBytes: 1024 * 1024,
    );
    final a = capture(first);
    final b = capture(second);
    final overlay = second.captureOverlay.value! as AppReportRecordingOverlay;
    AppWindowKeys.unregister(first);
    await tester.pump();
    expect(await a, isNull);
    expect(second.captureOverlay.value, same(overlay));
    overlay.onCancel();
    await tester.pump();
    expect(await b, isNull);
    expect(second.captureOverlay.value, isNull);
  });

  test('a cancelled in-flight sample ignores a late error', () async {
    final errors = <Object>[];
    await runZonedGuarded<Future<void>>(() async {
      final pending = Completer<CapturedRgbaFrame?>();
      final started = Completer<void>();
      final session =
          AppReportScreenRecorder(
            captureTimeout: const Duration(hours: 1),
          ).startRecording(
            captureFrame: ({maxWidth, maxHeight}) {
              started.complete();
              return pending.future;
            },
          );
      addTearDown(session.cancel);
      await started.future;
      session.cancel();
      await expectLater(
        session.stopAndEncode().timeout(const Duration(seconds: 1)),
        throwsA(isA<AppReportCaptureFailedException>()),
      );
      pending.completeError(StateError('late native failure'));
      await Future<void>.delayed(Duration.zero);
      expect(session.bufferedBytes, 0);
    }, (error, _) => errors.add(error));
    expect(errors, isEmpty);
  });

  test('recording stops at its deadline when the wall clock stalls', () async {
    final stopped = Completer<void>();
    final session =
        AppReportScreenRecorder(
          maxDuration: const Duration(milliseconds: 80),
          clock: () => DateTime.utc(2026),
        ).startRecording(
          captureFrame: ({maxWidth, maxHeight}) async => null,
          onAutoStopReached: stopped.complete,
        );
    addTearDown(session.cancel);
    await stopped.future.timeout(const Duration(seconds: 1));
  });

  test('a stalled sample stops and reports its timeout once', () async {
    final failed = Completer<void>();
    var failures = 0;
    final pending = Completer<CapturedRgbaFrame?>();
    final session =
        AppReportScreenRecorder(
          captureTimeout: const Duration(milliseconds: 25),
        ).startRecording(
          captureFrame: ({maxWidth, maxHeight}) => pending.future,
          onCaptureFailed: () {
            failures++;
            failed.complete();
          },
        );
    addTearDown(session.cancel);
    await failed.future.timeout(const Duration(seconds: 5));
    await expectLater(
      session.stopAndEncode(),
      throwsA(isA<TimeoutException>()),
    );
    expect(failures, 1);
    pending.complete(null);
  });

  test(
    'compressed frame memory is bounded and a full buffer stops sampling',
    () async {
      final stopped = Completer<void>();
      var stops = 0;
      final session =
          AppReportScreenRecorder(
            fps: 20,
            maxBufferedBytes: 1024,
          ).startRecording(
            captureFrame: ({maxWidth, maxHeight}) async =>
                _frame(64, 48, red: true),
            onAutoStopReached: () {
              stops++;
              stopped.complete();
            },
          );
      addTearDown(session.cancel);
      await stopped.future.timeout(const Duration(seconds: 10));
      final frames = session.frameCount;
      expect(frames, greaterThan(0));
      expect(session.bufferedBytes, inInclusiveRange(1, 1024));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(session.frameCount, frames);
      expect(stops, 1);
      final image = await session.stopAndEncode();
      expect(img.decodeGif(image.bytes)!.numFrames, frames);
      expect(session.bufferedBytes, 0);
    },
  );

  test('completed raw samples are released during recording', () async {
    final frames = <WeakReference<CapturedRgbaFrame>>[];
    final fourthSample = Completer<void>();
    final session = AppReportScreenRecorder(fps: 20).startRecording(
      captureFrame: ({maxWidth, maxHeight}) async {
        final frame = _frame(96, 54, red: true);
        frames.add(WeakReference(frame));
        if (frames.length == 4) fourthSample.complete();
        return frame;
      },
    );
    addTearDown(session.cancel);
    await fourthSample.future.timeout(const Duration(seconds: 5));
    session.stopSampling();

    await forceGc();

    expect(session.frameCount, greaterThanOrEqualTo(3));
    expect(frames.take(3).map((ref) => ref.target), everyElement(isNull));
  });

  test('a first frame exceeding the memory budget fails cleanly', () async {
    final failed = Completer<void>();
    final session = AppReportScreenRecorder(maxBufferedBytes: 1).startRecording(
      captureFrame: ({maxWidth, maxHeight}) async => _frame(32, 24, red: true),
      onCaptureFailed: () => failed.complete(),
    );
    addTearDown(session.cancel);
    await failed.future.timeout(const Duration(seconds: 5));
    await expectLater(
      session.stopAndEncode(),
      throwsA(isA<AppReportCaptureTooLargeException>()),
    );
    expect(session.bufferedBytes, 0);
  });

  test(
    'portrait capture is limited in both dimensions before buffering',
    () async {
      final source = _frame(108, 240, red: true);
      final started = Completer<void>();
      final session = AppReportScreenRecorder(maxGifWidth: 96, maxGifHeight: 54)
          .startRecording(
            captureFrame: ({maxWidth, maxHeight}) async {
              expect((maxWidth, maxHeight), (96, 54));
              if (!started.isCompleted) started.complete();
              return source;
            },
          );
      addTearDown(session.cancel);
      await started.future;
      final result = await session.stopAndEncode();
      final decoded = img.decodeGif(result.bytes)!;
      expect((decoded.width, decoded.height), (24, 54));
      expect(fitCaptureSize(1080, 2400, maxWidth: 960, maxHeight: 540), (
        width: 243,
        height: 540,
      ));
      expect(fitCaptureSize(3840, 2160, maxWidth: 960, maxHeight: 540), (
        width: 960,
        height: 540,
      ));
    },
  );
}
