import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

/// פריים RGBA שטוח, בגודל `width * height * 4`.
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

/// מתאים פריים לתיבה תוך שמירת היחס וללא הגדלה.
({int width, int height}) fitCaptureSize(
  int width,
  int height, {
  int? maxWidth,
  int? maxHeight,
}) {
  final scale = math.min(
    1.0,
    math.min(
      maxWidth == null ? 1.0 : maxWidth / width,
      maxHeight == null ? 1.0 : maxHeight / height,
    ),
  );
  return (
    width: math.max(1, (width * scale).floor()),
    height: math.max(1, (height * scale).floor()),
  );
}

/// קריאה סינכרונית: יש להפעיל רק ב-isolate עובד, לעולם לא ב-isolate הממשק.
CapturedRgbaFrame? captureWin32WindowRgba(
  int hwnd, {
  int? maxWidth,
  int? maxHeight,
}) {
  if (!Platform.isWindows || hwnd == 0) return null;
  final handle = HWND(Pointer.fromAddress(hwnd));
  if (!IsWindow(handle) || IsIconic(handle)) return null;

  return using((arena) {
    final rect = arena<RECT>();
    if (!GetClientRect(handle, rect).value) return null;
    final width = rect.ref.right - rect.ref.left;
    final height = rect.ref.bottom - rect.ref.top;
    // גבול להקצאת ה-bitmap המקורי, עוד לפני ההקטנה ב-GDI.
    if (width <= 0 || height <= 0 || width * height > 32 * 1024 * 1024) {
      return null;
    }
    final size = fitCaptureSize(
      width,
      height,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
    );
    final windowDc = GetDC(handle);
    if (windowDc.isNull) return null;
    HDC? sourceDc;
    HDC? scaledDc;
    HBITMAP? sourceBitmap;
    HBITMAP? scaledBitmap;
    HGDIOBJ? sourcePrevious;
    HGDIOBJ? scaledPrevious;
    try {
      sourceDc = CreateCompatibleDC(windowDc);
      if (sourceDc.isNull) return null;
      sourceBitmap = CreateCompatibleBitmap(windowDc, width, height);
      if (sourceBitmap.isNull) return null;
      sourcePrevious = SelectObject(sourceDc, HGDIOBJ(sourceBitmap));
      if (sourcePrevious.isNull) return null;
      // PW_CLIENTONLY | PW_RENDERFULLCONTENT; התמיכה ב-WebView2 נבדקת ב-CI חי.
      if (!PrintWindow(handle, sourceDc, const PRINT_WINDOW_FLAGS(3))) {
        return null;
      }

      var readBitmap = sourceBitmap;
      if (size.width != width || size.height != height) {
        scaledDc = CreateCompatibleDC(windowDc);
        if (scaledDc.isNull) return null;
        scaledBitmap = CreateCompatibleBitmap(
          windowDc,
          size.width,
          size.height,
        );
        if (scaledBitmap.isNull) return null;
        scaledPrevious = SelectObject(scaledDc, HGDIOBJ(scaledBitmap));
        if (scaledPrevious.isNull) return null;
        if (!StretchBlt(
          scaledDc,
          0,
          0,
          size.width,
          size.height,
          sourceDc,
          0,
          0,
          width,
          height,
          SRCCOPY,
        )) {
          return null;
        }
        SelectObject(scaledDc, scaledPrevious);
        scaledPrevious = null;
        readBitmap = scaledBitmap;
      }
      // GetDIBits אוסרת bitmap שנבחר לתוך DC, גם כשה-DC משמש רק לקריאה.
      SelectObject(sourceDc, sourcePrevious);
      sourcePrevious = null;
      final bmi = arena<BITMAPINFO>();
      bmi.ref.bmiHeader.biSize = sizeOf<BITMAPINFOHEADER>();
      bmi.ref.bmiHeader.biWidth = size.width;
      bmi.ref.bmiHeader.biHeight = -size.height;
      bmi.ref.bmiHeader.biPlanes = 1;
      bmi.ref.bmiHeader.biBitCount = 32;
      bmi.ref.bmiHeader.biCompression = BI_RGB;
      final byteCount = size.width * size.height * 4;
      final buffer = arena<Uint8>(byteCount);
      final copied = GetDIBits(
        windowDc,
        readBitmap,
        0,
        size.height,
        buffer,
        bmi,
        DIB_RGB_COLORS,
      );
      if (copied != size.height) return null;
      final bgra = buffer.asTypedList(byteCount);
      final rgba = Uint8List(byteCount);
      for (var i = 0; i < byteCount; i += 4) {
        rgba[i] = bgra[i + 2];
        rgba[i + 1] = bgra[i + 1];
        rgba[i + 2] = bgra[i];
        rgba[i + 3] = 255;
      }
      return CapturedRgbaFrame(
        rgba: rgba,
        width: size.width,
        height: size.height,
      );
    } finally {
      if (sourceDc != null && !sourceDc.isNull) {
        if (sourcePrevious != null && !sourcePrevious.isNull) {
          SelectObject(sourceDc, sourcePrevious);
        }
        DeleteDC(sourceDc);
      }
      if (scaledDc != null && !scaledDc.isNull) {
        if (scaledPrevious != null && !scaledPrevious.isNull) {
          SelectObject(scaledDc, scaledPrevious);
        }
        DeleteDC(scaledDc);
      }
      if (scaledBitmap != null && !scaledBitmap.isNull) {
        DeleteObject(HGDIOBJ(scaledBitmap));
      }
      if (sourceBitmap != null && !sourceBitmap.isNull) {
        DeleteObject(HGDIOBJ(sourceBitmap));
      }
      ReleaseDC(handle, windowDc);
    }
  });
}
