import 'dart:math' as math;
import 'dart:typed_data';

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
