import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

/// תוצאה גולמית של לכידת חלון: מערך RGBA שטוח בגודל `width * height * 4`.
class CapturedRgbaFrame {
  const CapturedRgbaFrame({
    required this.rgba,
    required this.width,
    required this.height,
  });

  final Uint8List rgba;
  final int width;
  final int height;
}

const int _pwClientOnly = 1;
const int _pwRenderFullContent = 2;

/// לוכד את תוכן החלון [hwnd] ב-Windows באמצעות `PrintWindow`
/// (כולל WebView2 ורכיבי D3D), או מחזיר `null` אם הלכידה לא הצליחה.
CapturedRgbaFrame? captureWin32WindowRgba(int hwnd) {
  if (!Platform.isWindows || hwnd == 0) return null;
  final handle = HWND(Pointer.fromAddress(hwnd));
  if (!IsWindow(handle) || IsIconic(handle)) return null;

  return using((arena) {
    final rect = arena<RECT>();
    if (!GetClientRect(handle, rect).value) return null;
    final width = rect.ref.right - rect.ref.left;
    final height = rect.ref.bottom - rect.ref.top;
    if (width <= 0 || height <= 0) return null;

    final windowDc = GetDC(handle);
    if (windowDc.isNull) return null;
    HDC? memDc;
    HBITMAP? bitmap;
    HGDIOBJ? previous;
    try {
      memDc = CreateCompatibleDC(windowDc);
      if (memDc.isNull) return null;
      bitmap = CreateCompatibleBitmap(windowDc, width, height);
      if (bitmap.isNull) return null;
      previous = SelectObject(memDc, HGDIOBJ(bitmap));

      final printed = PrintWindow(
        handle,
        memDc,
        const PRINT_WINDOW_FLAGS(_pwClientOnly | _pwRenderFullContent),
      );
      if (!printed) return null;

      final bmi = arena<BITMAPINFO>();
      bmi.ref.bmiHeader.biSize = sizeOf<BITMAPINFOHEADER>();
      bmi.ref.bmiHeader.biWidth = width;
      // שלילי = top-down (שורה ראשונה היא החלק העליון של התמונה).
      bmi.ref.bmiHeader.biHeight = -height;
      bmi.ref.bmiHeader.biPlanes = 1;
      bmi.ref.bmiHeader.biBitCount = 32;
      bmi.ref.bmiHeader.biCompression = BI_RGB;

      final byteCount = width * height * 4;
      final buffer = arena<Uint8>(byteCount);
      final copied = GetDIBits(
        memDc,
        bitmap,
        0,
        height,
        buffer,
        bmi,
        DIB_RGB_COLORS,
      );
      if (copied == 0) return null;

      final bgra = buffer.asTypedList(byteCount);
      final rgba = Uint8List(byteCount);
      for (var i = 0; i < byteCount; i += 4) {
        rgba[i] = bgra[i + 2];
        rgba[i + 1] = bgra[i + 1];
        rgba[i + 2] = bgra[i];
        rgba[i + 3] = 255;
      }
      return CapturedRgbaFrame(rgba: rgba, width: width, height: height);
    } finally {
      if (memDc != null && !memDc.isNull) {
        if (previous != null && !previous.isNull) {
          SelectObject(memDc, previous);
        }
        DeleteDC(memDc);
      }
      if (bitmap != null && !bitmap.isNull) {
        DeleteObject(HGDIOBJ(bitmap));
      }
      ReleaseDC(handle, windowDc);
    }
  });
}
