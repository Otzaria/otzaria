import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_inked_page.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';
import 'package:win32/win32.dart';

/// החלקת טקסט לפי תת־הפיקסלים של המסך, כמו ClearType. ב-Flutter יש רק גווני אפור.
class DafSubpixels {
  const DafSubpixels(this.program, {this.bgr = false});

  static const shaderAsset = 'shaders/daf_subpixel_text.frag';

  final ui.FragmentProgram program;

  /// סדר תת־הפיקסלים במסך הוא כחול־ירוק־אדום.
  final bool bgr;

  /// null כשההחלקה הזו לא מתאימה: לא Windows, או ש-ClearType כבוי בהגדרותיו.
  static Future<DafSubpixels?> load() => (debugLoad ?? _load)();

  @visibleForTesting
  static Future<DafSubpixels?> Function()? debugLoad;

  static Future<DafSubpixels?> _load() async {
    if (!Platform.isWindows) return null;
    try {
      final bgr = _clearTypeIsBgr();
      if (bgr == null) return null;
      return DafSubpixels(
        await ui.FragmentProgram.fromAsset(shaderAsset),
        bgr: bgr,
      );
    } catch (error) {
      debugPrint('[TalmudDaf] subpixel text unavailable: $error');
      return null;
    }
  }

  // FE_FONTSMOOTHINGCLEARTYPE, FE_FONTSMOOTHINGORIENTATIONBGR.
  static const _clearType = 2, _bgrOrientation = 0;

  static bool? _clearTypeIsBgr() => using((arena) {
    final value = arena<Uint32>();
    int? read(SYSTEM_PARAMETERS_INFO_ACTION action) =>
        SystemParametersInfo(
          action,
          0,
          value,
          const SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0),
        ).value
        ? value.value
        : null;
    if (read(SPI_GETFONTSMOOTHING) != 1 ||
        read(SPI_GETFONTSMOOTHINGTYPE) != _clearType) {
      return null;
    }
    return read(SPI_GETFONTSMOOTHINGORIENTATION) == _bgrOrientation;
  });
}

/// [source] כשהציור שלו הוא תמונה מוכנה ברוחב [pixelWidth] פיקסלים פיזיים.
class DafSubpixelPage extends DafPageWrapper {
  DafSubpixelPage(super.source, this.pixelWidth, this.subpixels);

  final double pixelWidth;
  final DafSubpixels subpixels;

  /// היסט קטן שמרחיק את הדגימה מגבול בין פיקסלים כשהעמוד מוצג בחצי פיקסל;
  /// בלעדיו שורת פיקסלים עלולה להיכפל או להיעלם.
  static const _tieBreak = Offset(1 / 16, 1 / 16);

  ui.Image? _image;
  List<DafDecoration> _decorations = const [];

  @visibleForTesting
  ui.Image? get debugImage => _image;

  @override
  void paintPage(
    Canvas canvas,
    Rect dst, {
    Rect? visible,
    List<DafDecoration> decorations = const [],
  }) {
    if (_image == null || !listEquals(decorations, _decorations)) {
      _image?.dispose();
      _image = _render(decorations);
      _decorations = decorations;
    }
    final image = _image!;
    final pixel = dst.width / pixelWidth;
    final size = Size(image.width.toDouble(), image.height.toDouble());
    canvas
      ..save()
      ..clipRect(dst)
      // FilterQuality.none: בקנה מידה 1:1 הזזה של שבר פיקסל מתעגלת לפיקסל שלם.
      ..drawImageRect(
        image,
        Offset.zero & size,
        (dst.topLeft + _tieBreak * pixel) & size * pixel,
        Paint(),
      )
      ..restore();
  }

  ui.Image _render(List<DafDecoration> decorations) {
    final page = Offset.zero & source.size * (pixelWidth / source.size.width);
    final width = page.width.ceil(), height = page.height.ceil();
    final wide = _toImage(3 * width, height, (canvas) {
      canvas
        ..drawColor(source.style.paper, BlendMode.src)
        ..scale(3, 1);
      final inked = dafNeedsSecondInk(source.style)
          ? DafInkedPage(source)
          : source;
      inked.paintPage(canvas, page, decorations: decorations);
    });
    final shader = subpixels.program.fragmentShader()
      ..setFloat(0, width.toDouble())
      ..setFloat(1, height.toDouble())
      ..setFloat(2, subpixels.bgr ? -1 : 1)
      ..setImageSampler(0, wide);
    final image = _toImage(
      width,
      height,
      (canvas) => canvas.drawPaint(Paint()..shader = shader),
    );
    shader.dispose();
    wide.dispose();
    return image;
  }

  static ui.Image _toImage(
    int width,
    int height,
    void Function(Canvas canvas) paint,
  ) {
    final recorder = ui.PictureRecorder();
    paint(Canvas(recorder));
    final picture = recorder.endRecording();
    final image = picture.toImageSync(width, height);
    picture.dispose();
    return image;
  }

  /// משחרר את התמונה בלבד; [source] שייך למטמון העמודים.
  @override
  void dispose() {
    _image?.dispose();
    _image = null;
  }
}
