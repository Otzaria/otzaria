import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/app_report/services/app_report_screen_recorder.dart';
import 'package:otzaria/app_report/services/app_report_win32_capture.dart';
import 'package:otzaria/app_report/view/widgets/app_report_recording_overlay.dart';
import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

enum AppReportCaptureMode { screenshot, recordGif }

/// מפעיל לכידה יחידה בחלון; סגירת החלון מבטלת אותה גם בזמן עיבוד.
Future<AppReportImage?> runAppReportScreenCapture({
  required AppWindowKeys windowKeys,
  required int? hwnd,
  required AppReportCaptureMode mode,
  required int maxBudgetBytes,
  AppReportScreenRecorder? recorder,
  RgbaWindowCapturer? captureFrameOverride,
}) async {
  final screenRecorder = recorder ?? AppReportScreenRecorder();
  final pointerTracker = windowKeys.capturePointerTracker;
  final completer = Completer<AppReportImage?>();
  Timer? ticker;
  AppReportGifRecordingSession? session;
  var finishing = false;
  var elapsed = Duration.zero;

  Future<CapturedRgbaFrame?> captureFrame({int? maxWidth, int? maxHeight}) {
    final source = captureFrameOverride != null
        ? captureFrameOverride(maxWidth: maxWidth, maxHeight: maxHeight)
        : AppReportScreenRecorder.captureWindowFrame(
            boundaryKey: windowKeys.captureBoundary,
            hwnd: hwnd,
            maxWidth: maxWidth,
            maxHeight: maxHeight,
          );
    // ה-GIF מנהל ביטול לדגימה פעילה, כדי לשחרר פריימים שכבר עובדו.
    if (mode == AppReportCaptureMode.recordGif) return source;
    return Future.any([
      source,
      completer.future.then<CapturedRgbaFrame?>((_) => null),
    ]);
  }

  void cancel() {
    if (!completer.isCompleted) completer.complete(null);
  }

  Future<void> finishWith(Future<AppReportImage> Function() action) async {
    if (finishing || completer.isCompleted) return;
    finishing = true;
    ticker?.cancel();
    session?.stopSampling();
    try {
      if (mode == AppReportCaptureMode.screenshot) {
        windowKeys.captureOverlay.value = null;
      } else {
        windowKeys.captureOverlay.value = AppReportRecordingOverlay(
          mode: AppReportCaptureOverlayMode.processing,
          elapsed: elapsed,
          maxDuration: screenRecorder.maxDuration,
          onConfirm: () {},
          onCancel: cancel,
        );
      }
      await Future.any([
        SchedulerBinding.instance.endOfFrame,
        completer.future,
      ]);
      if (completer.isCompleted) return;
      final image = await action();
      if (!completer.isCompleted) completer.complete(image);
    } catch (error, stackTrace) {
      // ביטול כבר שחרר את הבעלות; תוצאה מאוחרת אינה נוגעת בלכידה הבאה.
      if (completer.isCompleted) return;
      debugPrint('App report screen capture failed: $error\n$stackTrace');
      _showCaptureError(windowKeys, error);
      completer.complete(null);
    }
  }

  void stopRecording() {
    final activeSession = session;
    if (activeSession == null) return;
    unawaited(
      finishWith(
        () => activeSession.stopAndEncode(maxBudgetBytes: maxBudgetBytes),
      ),
    );
  }

  void renderOverlay() {
    if (finishing || completer.isCompleted) return;
    windowKeys.captureOverlay.value = AppReportRecordingOverlay(
      mode: mode == AppReportCaptureMode.screenshot
          ? AppReportCaptureOverlayMode.screenshotReady
          : AppReportCaptureOverlayMode.recording,
      elapsed: elapsed,
      maxDuration: screenRecorder.maxDuration,
      onConfirm: mode == AppReportCaptureMode.screenshot
          ? () => unawaited(
              finishWith(
                () => screenRecorder.captureScreenshot(
                  captureFrame: captureFrame,
                  pointerSample: pointerTracker.sample(),
                  maxBudgetBytes: maxBudgetBytes,
                ),
              ),
            )
          : stopRecording,
      onCancel: cancel,
    );
  }

  if (!windowKeys.beginReportCapture(cancel)) return null;
  try {
    pointerTracker.start();
    if (mode == AppReportCaptureMode.recordGif) {
      session = screenRecorder.startRecording(
        captureFrame: captureFrame,
        readPointer: pointerTracker.sample,
        onAutoStopReached: stopRecording,
        onCaptureFailed: stopRecording,
      );
      ticker = Timer.periodic(const Duration(milliseconds: 250), (_) {
        elapsed = session!.elapsed;
        renderOverlay();
      });
    }
    renderOverlay();
    return await completer.future;
  } finally {
    ticker?.cancel();
    session?.cancel();
    if (!windowKeys.isDisposed) {
      pointerTracker.stop();
      windowKeys.captureOverlay.value = null;
    }
    windowKeys.endReportCapture(cancel);
  }
}

void _showCaptureError(AppWindowKeys windowKeys, Object error) {
  final context = windowKeys.navigator.currentContext;
  final message = error is AppReportCaptureTooLargeException
      ? ReportMessages.appReportCaptureTooLarge
      : ReportMessages.appReportCaptureFailed;
  UiSnack.showError(
    context == null ? message : context.settingsText(message),
    window: windowKeys,
  );
}
