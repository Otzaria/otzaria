import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_page_wrapper.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_subpixels.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_text_canvas.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

/// טקסט כהה על נייר בהיר יוצא חיוור בגודל קטן; בהיר על כהה יוצא עבה גם כך.
bool dafNeedsSecondInk(DafStyle style) =>
    style.ink.computeLuminance() < style.paper.computeLuminance();

/// [source] שהטקסט שלו הוא תמונה ברוחב [pixelWidth] פיקסלים פיזיים, ובדיו מחוזק
/// אם הוא כהה. הנייר, הקווים, התרשימים והסימונים מצוירים כמו ב-[source].
class DafTextImagePage extends DafPageWrapper {
  DafTextImagePage(super.source, this.pixelWidth, {this.subpixels});

  final double pixelWidth;

  /// null: החלקה בגווני אפור.
  final DafSubpixels? subpixels;

  /// היסט קטן שמרחיק את הדגימה מגבול בין פיקסלים כשהעמוד מוצג בחצי פיקסל;
  /// בלעדיו שורת פיקסלים עלולה להיכפל או להיעלם.
  static const _tieBreak = 1 / 16;

  /// הטקסט בצבע הדיו, או עם [subpixels] כמה דיו מכסה כל תת־פיקסל.
  ui.Image? _image;

  @visibleForTesting
  ui.Image? get debugImage => _image;

  @override
  void paintPage(
    Canvas canvas,
    Rect dst, {
    Rect? visible,
    List<DafDecoration> decorations = const [],
  }) => source.paintPage(
    DafTextReplacingCanvas(canvas, _paintText),
    dst,
    visible: visible,
    decorations: decorations,
  );

  /// מצייר את הטקסט בקואורדינטות העמוד.
  void _paintText(Canvas canvas) {
    final image = _image ??= _render();
    final pixel = source.layoutWidth / pixelWidth;
    final from = Offset.zero & Size(image.width * 1.0, image.height * 1.0);
    final to = const Offset(_tieBreak, _tieBreak) * pixel & from.size * pixel;
    for (final paint in _paints) {
      canvas.drawImageRect(image, from, to, paint);
    }
  }

  // FilterQuality.none: בקנה מידה 1:1 הזזה של שבר פיקסל מתעגלת לפיקסל שלם.
  late final List<Paint> _paints = () {
    if (subpixels == null) {
      // ציור התמונה פעמיים מחזק את הדיו בלי לצייר את האותיות שוב.
      return [Paint(), if (dafNeedsSecondInk(style)) Paint()];
    }
    final ink = style.ink;
    // לכל ערוץ כיסוי משלו: מחסירים ממנו את מה שמתחת, ומוסיפים את הדיו.
    return [
      Paint()
        ..blendMode = BlendMode.modulate
        ..colorFilter = _channels(-1, -1, -1, 255),
      Paint()
        ..blendMode = BlendMode.plus
        ..colorFilter = _channels(ink.r, ink.g, ink.b, 0),
    ];
  }();

  static ColorFilter _channels(double r, double g, double b, double add) =>
      ColorFilter.matrix([
        r, 0, 0, 0, add, //
        0, g, 0, 0, add,
        0, 0, b, 0, add,
        0, 0, 0, 1, 0,
      ]);

  ui.Image _render() {
    final scale = pixelWidth / source.layoutWidth;
    final size = source.size * scale;
    final width = size.width.ceil(), height = size.height.ceil();
    ui.Image text(int across) => _toImage(across * width, height, (canvas) {
      canvas.scale(across * scale, scale);
      source.paintContent(DafTextOnlyCanvas(canvas));
    });
    final subpixels = this.subpixels;
    if (subpixels == null) return text(1);
    final wide = text(3);
    final shader = subpixels.program.fragmentShader()
      ..setFloat(0, width.toDouble())
      ..setFloat(1, height.toDouble())
      ..setFloat(2, subpixels.bgr ? -1 : 1)
      ..setFloat(3, dafNeedsSecondInk(style) ? 2 : 1)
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
