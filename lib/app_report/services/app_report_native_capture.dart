import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:otzaria/app_report/services/app_report_capture_frame.dart';

typedef _CaptureNative = Int32 Function(
  IntPtr,
  Int32,
  Int32,
  Pointer<Uint8>,
  Uint32,
  Pointer<Int32>,
);
typedef _CaptureDart = int Function(
  int,
  int,
  int,
  Pointer<Uint8>,
  int,
  Pointer<Int32>,
);

final _pending = <int, Future<CapturedRgbaFrame>>{};

/// לכידה ילידית אחת לכל חלון, גם כשהממתין בוטל או חרג בזמן.
Future<CapturedRgbaFrame?> captureNativeReportFrame(
  int hwnd, {
  int? maxWidth,
  int? maxHeight,
}) async {
  if (_pending.containsKey(hwnd)) return null;
  final width = (maxWidth ?? 1920).clamp(1, 1920);
  final height = (maxHeight ?? 1080).clamp(1, 1080);
  final pending = Isolate.run(() => _captureOnWorker(hwnd, width, height));
  _pending[hwnd] = pending;
  try {
    return await pending;
  } finally {
    _pending.remove(hwnd);
  }
}

CapturedRgbaFrame _captureOnWorker(int hwnd, int width, int height) {
  final capture = DynamicLibrary.executable()
      .lookupFunction<_CaptureNative, _CaptureDart>('OtzariaCaptureWindowRgba');
  return using((arena) {
    final capacity = width * height * 4;
    final pixels = arena<Uint8>(capacity);
    final result = arena<Int32>(3);
    final status = capture(hwnd, width, height, pixels, capacity, result);
    if (status < 0) {
      throw StateError(
        'Windows window capture failed at stage ${result[2]}: '
        '0x${status.toUnsigned(32).toRadixString(16)}',
      );
    }
    final actualWidth = result[0];
    final actualHeight = result[1];
    if (actualWidth <= 0 ||
        actualWidth > width ||
        actualHeight <= 0 ||
        actualHeight > height) {
      throw StateError('Invalid native window capture dimensions');
    }
    return CapturedRgbaFrame(
      rgba: Uint8List.fromList(
        pixels.asTypedList(actualWidth * actualHeight * 4),
      ),
      width: actualWidth,
      height: actualHeight,
    );
  });
}
