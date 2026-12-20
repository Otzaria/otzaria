import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:image/image.dart' as img;
import 'package:otzaria/app_report/services/app_report_capture_encoder.dart';
import 'package:otzaria/app_report/services/app_report_capture_pointer_tracker.dart';
import 'package:otzaria/app_report/services/app_report_win32_capture.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

/// חריגה כאשר הקלטה או צילום חורגים ממגבלת המשקל המותרת גם לאחר כיווץ.
class AppReportCaptureTooLargeException implements Exception {
  const AppReportCaptureTooLargeException();
}

/// חריגה כאשר לא ניתן ללכוד פריים מהחלון.
class AppReportCaptureFailedException implements Exception {
  const AppReportCaptureFailedException();
}

typedef RgbaWindowCapturer = Future<CapturedRgbaFrame?> Function({
  int? maxWidth,
  int? maxHeight,
});

class _RecordedFrame {
  const _RecordedFrame({
    required this.png,
    required this.width,
    required this.height,
    required this.timestampMs,
  });

  final Uint8List png;
  final int width;
  final int height;
  final int timestampMs;
}

/// שירות לכידת צילום מסך (PNG) והסרטת מסך (GIF) מתוך חלון התוכנה.
class AppReportScreenRecorder {
  AppReportScreenRecorder({
    this.maxDuration = defaultMaxDuration,
    this.fps = defaultFps,
    this.maxGifWidth = defaultMaxGifWidth,
    this.maxGifHeight = defaultMaxGifHeight,
    this.maxBufferedBytes = defaultMaxBufferedBytes,
    this.captureTimeout = const Duration(seconds: 3),
    this.maxGifColors = defaultMaxGifColors,
    this._clock,
  }) : assert(fps > 0),
       assert(maxGifWidth > 0 && maxGifHeight > 0),
       assert(maxBufferedBytes > 0);

  static const Duration defaultMaxDuration = Duration(seconds: 15);
  static const int defaultFps = 5;
  static const int defaultMaxGifWidth = 960;
  static const int defaultMaxGifColors = 128;
  static const int defaultMaxGifHeight = 540;
  static const int defaultMaxBufferedBytes = 16 * 1024 * 1024;

  final Duration maxDuration;
  final int fps;
  final int maxGifWidth;
  final int maxGifColors;
  final int maxGifHeight;
  final int maxBufferedBytes;
  final Duration captureTimeout;
  final DateTime Function()? _clock;

  // נשאר תפוס עד שהקריאה המקורית חוזרת, גם אם הממתין בוטל או חרג בזמן.
  static Future<CapturedRgbaFrame?>? _pendingNativeCapture;
  static final _pendingBoundaries = Expando<Future<CapturedRgbaFrame?>>();

  /// Win32 רץ בעובד רקע יחיד; בשאר המערכות מצלם את עץ Flutter.
  static Future<CapturedRgbaFrame?> captureWindowFrame({
    required GlobalKey boundaryKey,
    int? hwnd,
    int? maxWidth,
    int? maxHeight,
  }) async {
    if (!kIsWeb && Platform.isWindows && hwnd != null) {
      if (_pendingNativeCapture != null) return null;
      final pending = Isolate.run(
        () => captureWin32WindowRgba(
          hwnd,
          maxWidth: maxWidth,
          maxHeight: maxHeight,
        ),
      );
      _pendingNativeCapture = pending;
      unawaited(
        pending.then<void>(
          (_) => _pendingNativeCapture = null,
          onError: (Object _, StackTrace _) => _pendingNativeCapture = null,
        ),
      );
      return pending;
    }
    // גם לאחר timeout, toImage של אותו חלון נשאר בבעלות הקריאה המקורית.
    if (_pendingBoundaries[boundaryKey] != null) return null;
    final pending = _captureBoundaryRgba(
      boundaryKey,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
    );
    _pendingBoundaries[boundaryKey] = pending;
    try {
      return await pending;
    } finally {
      _pendingBoundaries[boundaryKey] = null;
    }
  }

  static Future<CapturedRgbaFrame?> _captureBoundaryRgba(
    GlobalKey boundaryKey, {
    int? maxWidth,
    int? maxHeight,
  }) async {
    final boundary =
        boundaryKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (boundary == null || !boundary.hasSize || boundary.size.isEmpty) {
      return null;
    }
    var pixelRatio = 1.0;
    final context = boundaryKey.currentContext;
    if (context != null) {
      pixelRatio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    }
    if (kDebugMode && boundary.debugNeedsPaint) {
      await SchedulerBinding.instance.endOfFrame;
      if (!boundary.attached ||
          boundary.debugNeedsPaint ||
          !boundary.hasSize ||
          boundary.size.isEmpty) {
        return null;
      }
    }
    final logicalWidth = boundary.size.width;
    if (maxWidth != null && logicalWidth * pixelRatio > maxWidth) {
      pixelRatio = maxWidth / logicalWidth;
    }
    if (maxHeight != null && boundary.size.height * pixelRatio > maxHeight) {
      pixelRatio = maxHeight / boundary.size.height;
    }
    pixelRatio = math.min(pixelRatio, 2.0);

    final ui.Image image = await boundary.toImage(pixelRatio: pixelRatio);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return null;
      return CapturedRgbaFrame(
        rgba: Uint8List.fromList(data.buffer.asUint8List()),
        width: image.width,
        height: image.height,
      );
    } finally {
      image.dispose();
    }
  }

  /// מצלם תמונת PNG בודדת ומחזיר [AppReportImage] שנכנס בתקציב [maxBudgetBytes].
  Future<AppReportImage> captureScreenshot({
    required RgbaWindowCapturer captureFrame,
    AppReportPointerSample? pointerSample,
    int maxBudgetBytes = AppReportImage.maxBytes,
    String? fileName,
    AppReportCaptureEncoder? encoder,
  }) async {
    final captureEncoder = encoder ?? AppReportCaptureEncoder();
    final raw = await captureFrame().timeout(captureTimeout);
    if (raw == null || captureEncoder.isCancelled) {
      throw const AppReportCaptureFailedException();
    }

    final withPointer = pointerSample == null
        ? raw
        : paintPointerOnFrame(raw, pointerSample);
    final limit = math.min(maxBudgetBytes, AppReportImage.maxBytes);
    final pngBytes = await captureEncoder.run(
      _encodePngWithinLimit,
      (withPointer, limit),
    );
    if (pngBytes == null) throw const AppReportCaptureTooLargeException();

    return AppReportImage(
      bytes: pngBytes,
      fileName: fileName ?? _timestampedName('screenshot', 'png'),
      mimeType: 'image/png',
    );
  }

  /// מתחיל סשן הסרטת מסך ומחזיר בקר לניהול הדגימה, העצירה והקידוד.
  AppReportGifRecordingSession startRecording({
    required RgbaWindowCapturer captureFrame,
    AppReportPointerSample? Function()? readPointer,
    VoidCallback? onAutoStopReached,
    VoidCallback? onCaptureFailed,
    AppReportCaptureEncoder? encoder,
  }) {
    return AppReportGifRecordingSession._(
      recorder: this,
      encoder: encoder ?? AppReportCaptureEncoder(),
      captureFrame: captureFrame,
      readPointer: readPointer,
      onAutoStopReached: onAutoStopReached,
      onCaptureFailed: onCaptureFailed,
      clock: _clock,
    );
  }

  /// מצייר סמן ולחיצה על עותק של הפריים (משמש גם בבדיקות יחידה).
  @visibleForTesting
  static CapturedRgbaFrame paintPointerOnFrame(
    CapturedRgbaFrame frame,
    AppReportPointerSample sample,
  ) {
    if (sample.viewportSize.isEmpty) return frame;
    final scaleX = frame.width / sample.viewportSize.width;
    final scaleY = frame.height / sample.viewportSize.height;
    final cx = (sample.position.dx * scaleX).round();
    final cy = (sample.position.dy * scaleY).round();
    if (cx < 0 || cy < 0 || cx >= frame.width || cy >= frame.height) {
      return frame;
    }

    final out = Uint8List.fromList(frame.rgba);
    final scale = math.min(scaleX, scaleY).clamp(0.5, 2.0);

    // טבעת לחיצה אדומה מתרחבת כאשר נרשמה לחיצה לאחרונה.
    final clickAge = sample.clickAge;
    if (clickAge != null) {
      final t =
          (clickAge.inMilliseconds /
                  AppReportCapturePointerTracker
                      .clickHighlightDuration
                      .inMilliseconds)
              .clamp(0.0, 1.0);
      final ringRadius = (10 + t * 14) * scale;
      final ringAlpha = ((1.0 - t) * 220).round().clamp(0, 255);
      _drawRing(
        out,
        frame.width,
        frame.height,
        cx,
        cy,
        ringRadius,
        thickness: 2.5 * scale,
        r: 229,
        g: 57,
        b: 53,
        a: ringAlpha,
      );
    }

    // סמן עגול ברור: מילוי לבן ומסגרת כהה.
    final outerR = 6.0 * scale;
    final innerR = 4.0 * scale;
    _drawDisc(
      out,
      frame.width,
      frame.height,
      cx,
      cy,
      outerR,
      r: 30,
      g: 30,
      b: 30,
    );
    _drawDisc(
      out,
      frame.width,
      frame.height,
      cx,
      cy,
      innerR,
      r: 255,
      g: 255,
      b: 255,
    );
    return CapturedRgbaFrame(
      rgba: out,
      width: frame.width,
      height: frame.height,
    );
  }

  static void _drawDisc(
    Uint8List rgba,
    int width,
    int height,
    int cx,
    int cy,
    double radius, {
    required int r,
    required int g,
    required int b,
  }) {
    final ri = radius.ceil();
    final r2 = radius * radius;
    final minX = math.max(0, cx - ri);
    final maxX = math.min(width - 1, cx + ri);
    final minY = math.max(0, cy - ri);
    final maxY = math.min(height - 1, cy + ri);
    for (var y = minY; y <= maxY; y++) {
      final dy = y - cy;
      for (var x = minX; x <= maxX; x++) {
        final dx = x - cx;
        if (dx * dx + dy * dy <= r2) {
          final idx = (y * width + x) * 4;
          rgba[idx] = r;
          rgba[idx + 1] = g;
          rgba[idx + 2] = b;
          rgba[idx + 3] = 255;
        }
      }
    }
  }

  static void _drawRing(
    Uint8List rgba,
    int width,
    int height,
    int cx,
    int cy,
    double radius, {
    required double thickness,
    required int r,
    required int g,
    required int b,
    required int a,
  }) {
    if (a <= 0) return;
    final outer = radius + thickness / 2;
    final inner = math.max(0.0, radius - thickness / 2);
    final outer2 = outer * outer;
    final inner2 = inner * inner;
    final ri = outer.ceil();
    final minX = math.max(0, cx - ri);
    final maxX = math.min(width - 1, cx + ri);
    final minY = math.max(0, cy - ri);
    final maxY = math.min(height - 1, cy + ri);
    final alpha = a / 255.0;
    final inv = 1.0 - alpha;
    for (var y = minY; y <= maxY; y++) {
      final dy = y - cy;
      for (var x = minX; x <= maxX; x++) {
        final dx = x - cx;
        final d2 = dx * dx + dy * dy;
        if (d2 >= inner2 && d2 <= outer2) {
          final idx = (y * width + x) * 4;
          rgba[idx] = (rgba[idx] * inv + r * alpha).round();
          rgba[idx + 1] = (rgba[idx + 1] * inv + g * alpha).round();
          rgba[idx + 2] = (rgba[idx + 2] * inv + b * alpha).round();
          rgba[idx + 3] = 255;
        }
      }
    }
  }

  static CapturedRgbaFrame _downsampleRgba(
    CapturedRgbaFrame src,
    int targetMaxWidth, {
    int? maxHeight,
  }) {
    final size = fitCaptureSize(
      src.width,
      src.height,
      maxWidth: targetMaxWidth,
      maxHeight: maxHeight,
    );
    if (size.width == src.width && size.height == src.height) return src;
    final dst = Uint8List(size.width * size.height * 4);
    for (var y = 0; y < size.height; y++) {
      final srcRow = (y * src.height ~/ size.height) * src.width;
      for (var x = 0; x < size.width; x++) {
        final sIdx = (srcRow + x * src.width ~/ size.width) * 4;
        final dIdx = (y * size.width + x) * 4;
        dst.setRange(dIdx, dIdx + 4, src.rgba, sIdx);
      }
    }
    return CapturedRgbaFrame(rgba: dst, width: size.width, height: size.height);
  }

  static _RecordedFrame _prepareRecordedFrame(
    (CapturedRgbaFrame, AppReportPointerSample?, int, int, int) request,
  ) {
    final (raw, pointer, maxWidth, maxHeight, timestampMs) = request;
    final scaled = _downsampleRgba(raw, maxWidth, maxHeight: maxHeight);
    final painted = pointer == null
        ? scaled
        : paintPointerOnFrame(scaled, pointer);
    final image = img.Image.fromBytes(
      width: painted.width,
      height: painted.height,
      bytes: painted.rgba.buffer,
      numChannels: 4,
    );
    return _RecordedFrame(
      png: Uint8List.fromList(img.encodePng(image, level: 1)),
      width: painted.width,
      height: painted.height,
      timestampMs: timestampMs,
    );
  }

  static Uint8List? _encodePngWithinLimit(
    (CapturedRgbaFrame, int) request,
  ) {
    final (frame, maxBytes) = request;
    var current = frame;
    for (final scale in const [1.0, 0.75, 0.5]) {
      if (scale < 1.0) {
        current = _downsampleRgba(
          frame,
          math.max(320, (frame.width * scale).round()),
        );
      }
      final image = img.Image.fromBytes(
        width: current.width,
        height: current.height,
        bytes: current.rgba.buffer,
        numChannels: 4,
      );
      final encoded = Uint8List.fromList(img.encodePng(image, level: 6));
      if (encoded.length <= maxBytes) return encoded;
    }
    return null;
  }

  static Uint8List? _encodeGifWithinLimit(
    ({
      List<_RecordedFrame> frames,
      int maxBytes,
      int initialMaxWidth,
      int initialColors,
      int defaultDelayMs,
    })
    request,
  ) {
    final (
      :frames,
      :maxBytes,
      :initialMaxWidth,
      :initialColors,
      :defaultDelayMs,
    ) = request;
    if (frames.isEmpty) return null;
    final tiers = <(int width, int colors)>[
      (initialMaxWidth, initialColors),
      (math.min(initialMaxWidth, 720), math.min(initialColors, 64)),
      (math.min(initialMaxWidth, 540), math.min(initialColors, 32)),
    ];

    for (final (tierWidth, tierColors) in tiers) {
      final encoder = img.GifEncoder(
        repeat: 0,
        samplingFactor: 20,
      );
      final canvas = fitCaptureSize(
        frames.first.width,
        frames.first.height,
        maxWidth: tierWidth,
      );
      var overBudget = false;
      for (var i = 0; i < frames.length; i++) {
        final item = frames[i];
        final decoded = img.decodePng(item.png)!;
        final rawImage = img.copyResize(
          decoded,
          width: canvas.width,
          height: canvas.height,
          maintainAspect: true,
          backgroundColor: img.ColorRgb8(0, 0, 0),
        );
        final quantized = img.quantize(
          rawImage,
          numberOfColors: tierColors,
          dither: img.DitherKernel.none,
        );
        final delayMs = i + 1 < frames.length
            ? math.max(40, frames[i + 1].timestampMs - item.timestampMs)
            : defaultDelayMs;
        // GIF delay נמדד במאיות שנייה (10ms ליחידה).
        encoder.addFrame(
          quantized,
          duration: math.max(4, (delayMs / 10).round()),
        );
        if ((encoder.output?.length ?? 0) > maxBytes) {
          overBudget = true;
          break;
        }
      }
      if (overBudget) continue;
      final encoded = encoder.finish();
      if (encoded != null && encoded.length <= maxBytes) {
        return Uint8List.fromList(encoded);
      }
    }
    return null;
  }

  static String _timestampedName(String prefix, String extension) {
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    return '$prefix-${now.year}${two(now.month)}${two(now.day)}-'
        '${two(now.hour)}${two(now.minute)}${two(now.second)}.$extension';
  }
}

/// דוגם פריים יחיד בכל פעם ושומר PNG דחוסים עד לתקרת הזיכרון.
class AppReportGifRecordingSession {
  AppReportGifRecordingSession._({
    required AppReportScreenRecorder recorder,
    required this._encoder,
    required this._captureFrame,
    required this._readPointer,
    required this._onAutoStopReached,
    required this._onCaptureFailed,
    required DateTime Function()? clock,
  }) : _recorder = recorder,
       _elapsed = _startElapsedClock(clock) {
    final intervalMs = math.max(50, (1000 / recorder.fps).round());
    // מאפשר למתאם לרשום את הסשן לפני שכשל בדגימה הראשונה מדווח אליו.
    scheduleMicrotask(_sample);
    _timer = Timer.periodic(
      Duration(milliseconds: intervalMs),
      (_) => _sample(),
    );
    _deadline = Timer(recorder.maxDuration, () {
      stopSampling();
      _onAutoStopReached?.call();
    });
  }

  static Duration Function() _startElapsedClock(DateTime Function()? clock) {
    if (clock == null) {
      final stopwatch = Stopwatch()..start();
      return () => stopwatch.elapsed;
    }
    final startedAt = clock();
    return () => clock().difference(startedAt);
  }

  final AppReportScreenRecorder _recorder;
  final AppReportCaptureEncoder _encoder;
  final RgbaWindowCapturer _captureFrame;
  final AppReportPointerSample? Function()? _readPointer;
  final VoidCallback? _onAutoStopReached;
  final VoidCallback? _onCaptureFailed;
  final Duration Function() _elapsed;
  final List<_RecordedFrame> _frames = [];
  Timer? _timer;
  Timer? _deadline;
  Future<void>? _pendingCapture;
  Completer<CapturedRgbaFrame?>? _cancelSample;
  bool _capturing = false;
  bool _stopped = false;
  bool _disposed = false;
  int _bufferedBytes = 0;
  Object? _captureError;
  StackTrace? _captureStack;

  Duration get elapsed => _elapsed();
  int get frameCount => _frames.length;
  int get bufferedBytes => _bufferedBytes;

  void _sample() {
    if (_capturing || _stopped || _disposed) return;
    _pendingCapture = _captureTick();
  }

  Future<void> _captureTick() async {
    _capturing = true;
    final cancelled = Completer<CapturedRgbaFrame?>();
    _cancelSample = cancelled;
    try {
      final maxWidth = math.min(
        _recorder.maxGifWidth,
        AppReportScreenRecorder.defaultMaxGifWidth,
      );
      final maxHeight = math.min(
        _recorder.maxGifHeight,
        AppReportScreenRecorder.defaultMaxGifHeight,
      );
      final raw = await Future.any([
        _captureFrame(maxWidth: maxWidth, maxHeight: maxHeight),
        cancelled.future,
      ]).timeout(_recorder.captureTimeout);
      if (raw == null || _disposed) return;
      final pointer = _readPointer?.call();
      final timestampMs = math.max(0, elapsed.inMilliseconds);
      final frame = await _encoder.run(
        AppReportScreenRecorder._prepareRecordedFrame,
        (raw, pointer, maxWidth, maxHeight, timestampMs),
      );
      if (_disposed) return;
      if (_bufferedBytes + frame.png.length > _recorder.maxBufferedBytes) {
        if (_frames.isEmpty) throw const AppReportCaptureTooLargeException();
        stopSampling();
        _onAutoStopReached?.call();
        return;
      }
      _frames.add(frame);
      _bufferedBytes += frame.png.length;
    } catch (error, stackTrace) {
      if (_disposed) return;
      _captureError = error;
      _captureStack = stackTrace;
      stopSampling();
      _onCaptureFailed?.call();
    } finally {
      _cancelSample = null;
      _capturing = false;
    }
  }

  /// מפסיק דגימות חדשות; דגימה שכבר התחילה יכולה להסתיים לפני הקידוד.
  void stopSampling() {
    _stopped = true;
    _timer?.cancel();
    _deadline?.cancel();
  }

  Future<AppReportImage> stopAndEncode({
    int maxBudgetBytes = AppReportImage.maxBytes,
    String? fileName,
  }) async {
    stopSampling();
    await _pendingCapture;
    if (_disposed) throw const AppReportCaptureFailedException();
    final failure = _captureError;
    if (failure != null) Error.throwWithStackTrace(failure, _captureStack!);
    if (_frames.isEmpty) throw const AppReportCaptureFailedException();
    final framesSnapshot = List<_RecordedFrame>.from(_frames);
    _frames.clear();
    _bufferedBytes = 0;
    final limit = math.min(maxBudgetBytes, AppReportImage.maxBytes);
    final defaultDelayMs = math.max(50, (1000 / _recorder.fps).round());
    final maxWidth = _recorder.maxGifWidth;
    final maxColors = _recorder.maxGifColors;
    final gifBytes = await _encoder.run(
      AppReportScreenRecorder._encodeGifWithinLimit,
      (
        frames: framesSnapshot,
        maxBytes: limit,
        initialMaxWidth: maxWidth,
        initialColors: maxColors,
        defaultDelayMs: defaultDelayMs,
      ),
    );
    if (gifBytes == null) throw const AppReportCaptureTooLargeException();
    return AppReportImage(
      bytes: gifBytes,
      fileName:
          fileName ??
          AppReportScreenRecorder._timestampedName('recording', 'gif'),
      mimeType: 'image/gif',
    );
  }

  void cancel() {
    _cancelSample?.complete(null);
    _cancelSample = null;
    _disposed = true;
    unawaited(_encoder.cancel());
    stopSampling();
    _frames.clear();
    _bufferedBytes = 0;
  }
}
