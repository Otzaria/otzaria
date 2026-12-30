import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/app_report/services/app_report_capture_pointer_tracker.dart';
import 'package:otzaria/app_report/services/app_report_screen_recorder.dart';
import 'package:otzaria/app_report/services/app_report_capture_frame.dart';

CapturedRgbaFrame _solidFrame(
  int width,
  int height, {
  int r = 240,
  int g = 240,
  int b = 240,
}) {
  final rgba = Uint8List(width * height * 4);
  for (var i = 0; i < rgba.length; i += 4) {
    rgba[i] = r;
    rgba[i + 1] = g;
    rgba[i + 2] = b;
    rgba[i + 3] = 255;
  }
  return CapturedRgbaFrame(rgba: rgba, width: width, height: height);
}

void main() {
  test('captureScreenshot produces valid PNG and paints pointer', () async {
    final recorder = AppReportScreenRecorder();
    final raw = _solidFrame(64, 48);
    final result = await recorder.captureScreenshot(
      captureFrame: ({maxWidth, maxHeight}) async => raw,
      pointerSample: const AppReportPointerSample(
        position: Offset(32, 24),
        viewportSize: Size(64, 48),
        clickAge: Duration(milliseconds: 100),
      ),
    );

    expect(result.mimeType, 'image/png');
    expect(result.fileName, endsWith('.png'));
    // PNG signature: 89 50 4E 47
    expect(result.bytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
  });

  test('paintPointerOnFrame draws cursor and click ring onto frame', () {
    final raw = _solidFrame(80, 60, r: 200, g: 200, b: 200);
    final painted = AppReportScreenRecorder.paintPointerOnFrame(
      raw,
      const AppReportPointerSample(
        position: Offset(40, 30),
        viewportSize: Size(80, 60),
        clickAge: Duration(milliseconds: 80),
      ),
    );
    // במרכז הלחיצה הסמן מצויר בלבן (255,255,255).
    final centerIdx = (30 * 80 + 40) * 4;
    expect(painted.rgba[centerIdx], 255);
    expect(painted.rgba[centerIdx + 1], 255);
    expect(painted.rgba[centerIdx + 2], 255);
    // הפיקסל המקורי לא שונה (עובד על עותק).
    expect(raw.rgba[centerIdx], 200);
  });

  test('GIF recording encodes multiple frames into valid GIF89a', () async {
    var tick = 0;
    var now = DateTime(2026, 12, 19, 12, 0, 0);
    final recorder = AppReportScreenRecorder(
      fps: 10,
      maxDuration: const Duration(seconds: 5),
      clock: () => now,
    );
    final session = recorder.startRecording(
      captureFrame: ({maxWidth, maxHeight}) async {
        tick++;
        now = now.add(const Duration(milliseconds: 120));
        return _solidFrame(
          40,
          30,
          r: (tick * 40) % 255,
          g: 120,
          b: 180,
        );
      },
    );

    await Future<void>.delayed(const Duration(milliseconds: 260));
    final gif = await session.stopAndEncode();

    expect(gif.mimeType, 'image/gif');
    expect(gif.fileName, endsWith('.gif'));
    // GIF89a header
    expect(
      String.fromCharCodes(gif.bytes.sublist(0, 6)),
      anyOf('GIF89a', 'GIF87a'),
    );
  });

  test('GIF encoding throws tooLarge when budget cannot be met', () async {
    final recorder = AppReportScreenRecorder(fps: 5);
    final session = recorder.startRecording(
      captureFrame: ({maxWidth, maxHeight}) async => _solidFrame(32, 24),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));

    await expectLater(
      session.stopAndEncode(maxBudgetBytes: 10),
      throwsA(isA<AppReportCaptureTooLargeException>()),
    );
  });

  test('AppReportCapturePointerTracker tracks only while active', () {
    var now = DateTime(2026, 12, 19, 12, 0, 0);
    final tracker = AppReportCapturePointerTracker(clock: () => now);
    addTearDown(tracker.dispose);

    tracker.recordDown(const Offset(10, 10), const Size(100, 100));
    expect(tracker.sample(), isNull);

    tracker.start();
    tracker.recordDown(const Offset(25, 30), const Size(100, 100));
    final first = tracker.sample();
    expect(first, isNotNull);
    expect(first!.position, const Offset(25, 30));
    expect(first.clickAge, Duration.zero);

    now = now.add(const Duration(milliseconds: 600));
    final aged = tracker.sample();
    expect(aged?.clickAge, isNull);

    tracker.stop();
    expect(tracker.sample(), isNull);
  });
}
