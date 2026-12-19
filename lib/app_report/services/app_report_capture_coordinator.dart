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

/// מצב הלכידה המבוקש מתוך טופס הדיווח.
enum AppReportCaptureMode { screenshot, recordGif }

/// בקר מתאם ללכידת צילום מסך או הסרטת GIF מעל החלון [windowKeys].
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

  Future<CapturedRgbaFrame?> captureFrame({int? maxWidth}) {
    if (captureFrameOverride != null) {
      return captureFrameOverride(maxWidth: maxWidth);
    }
    return AppReportScreenRecorder.captureWindowFrame(
      boundaryKey: windowKeys.captureBoundary,
      hwnd: hwnd,
      maxWidth: maxWidth,
    );
  }

  pointerTracker.start();
  Timer? ticker;
  AppReportGifRecordingSession? session;
  var overlayMode = mode == AppReportCaptureMode.screenshot
      ? AppReportCaptureOverlayMode.screenshotReady
      : AppReportCaptureOverlayMode.recording;
  var elapsed = Duration.zero;
  var finished = false;

  void cleanup() {
    ticker?.cancel();
    session?.cancel();
    if (!windowKeys.isDisposed) {
      pointerTracker.stop();
      windowKeys.captureOverlay.value = null;
    }
  }

  Future<void> finishWith(Future<AppReportImage?> Function() action) async {
    if (finished) return;
    finished = true;
    ticker?.cancel();
    session?.stopSampling();
    if (windowKeys.isDisposed) {
      cleanup();
      if (!completer.isCompleted) completer.complete(null);
      return;
    }
    overlayMode = AppReportCaptureOverlayMode.processing;
    // מסתיר את סרגל הבקרה בצילום בודד (חשוב ב-Windows כשלוכדים את ה-HWND).
    if (mode == AppReportCaptureMode.screenshot) {
      windowKeys.captureOverlay.value = null;
    } else {
      windowKeys.captureOverlay.value = AppReportRecordingOverlay(
        mode: overlayMode,
        elapsed: elapsed,
        maxDuration: screenRecorder.maxDuration,
        onConfirm: () {},
        onCancel: () {},
      );
    }
    await SchedulerBinding.instance.endOfFrame;
    if (windowKeys.isDisposed) {
      cleanup();
      if (!completer.isCompleted) completer.complete(null);
      return;
    }
    try {
      final image = await action();
      cleanup();
      if (!completer.isCompleted) completer.complete(image);
    } on AppReportCaptureTooLargeException {
      cleanup();
      _showCaptureError(
        windowKeys,
        (context) => context != null
            ? context.settingsText(ReportMessages.appReportCaptureTooLarge)
            : ReportMessages.appReportCaptureTooLarge,
      );
      if (!completer.isCompleted) completer.complete(null);
    } catch (error, stackTrace) {
      debugPrint('App report screen capture failed: $error\n$stackTrace');
      cleanup();
      _showCaptureError(
        windowKeys,
        (context) => context != null
            ? context.settingsText(ReportMessages.appReportCaptureFailed)
            : ReportMessages.appReportCaptureFailed,
      );
      if (!completer.isCompleted) completer.complete(null);
    }
  }

  void cancel() {
    if (finished) return;
    finished = true;
    cleanup();
    if (!completer.isCompleted) completer.complete(null);
  }

  void renderOverlay() {
    if (finished || windowKeys.isDisposed) return;
    windowKeys.captureOverlay.value = AppReportRecordingOverlay(
      mode: overlayMode,
      elapsed: elapsed,
      maxDuration: screenRecorder.maxDuration,
      onConfirm: () {
        if (mode == AppReportCaptureMode.screenshot) {
          unawaited(
            finishWith(
              () => screenRecorder.captureScreenshot(
                captureFrame: captureFrame,
                pointerSample: pointerTracker.sample(),
                maxBudgetBytes: maxBudgetBytes,
              ),
            ),
          );
        } else {
          final activeSession = session;
          if (activeSession == null) return;
          unawaited(
            finishWith(
              () => activeSession.stopAndEncode(maxBudgetBytes: maxBudgetBytes),
            ),
          );
        }
      },
      onCancel: cancel,
    );
  }

  if (mode == AppReportCaptureMode.recordGif) {
    session = screenRecorder.startRecording(
      captureFrame: captureFrame,
      readPointer: pointerTracker.sample,
      onAutoStopReached: () {
        final activeSession = session;
        if (activeSession == null) return;
        unawaited(
          finishWith(
            () => activeSession.stopAndEncode(maxBudgetBytes: maxBudgetBytes),
          ),
        );
      },
    );
    ticker = Timer.periodic(const Duration(milliseconds: 250), (_) {
      final activeSession = session;
      if (activeSession == null || finished) return;
      if (windowKeys.isDisposed) {
        cancel();
        return;
      }
      elapsed = activeSession.elapsed;
      renderOverlay();
    });
  }

  renderOverlay();
  return completer.future;
}

void _showCaptureError(
  AppWindowKeys windowKeys,
  String Function(BuildContext? context) resolve,
) {
  if (windowKeys.isDisposed) return;
  final context = windowKeys.navigator.currentContext;
  UiSnack.showError(resolve(context));
}
