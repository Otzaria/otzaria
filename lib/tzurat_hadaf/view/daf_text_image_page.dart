import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_page_wrapper.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_text_canvas.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

/// טקסט כהה על נייר בהיר יוצא חיוור בגודל קטן; בהיר על כהה יוצא עבה גם כך.
bool dafNeedsSecondInk(DafStyle style) =>
    style.ink.computeLuminance() < style.paper.computeLuminance();

/// [source] שהטקסט שלו הוא תמונה ברוחב [pixelWidth] פיקסלים פיזיים, ובדיו מחוזק
/// אם הוא כהה. הנייר, הקווים, התרשימים והסימונים מצוירים כמו ב-[source].
class DafTextImagePage extends DafPageWrapper {
  DafTextImagePage(super.source, this.pixelWidth);

  final double pixelWidth;

  /// היסט קטן שמרחיק את הדגימה מגבול בין פיקסלים כשהעמוד מוצג בחצי פיקסל;
  /// בלעדיו שורת פיקסלים עלולה להיכפל או להיעלם.
  static const _tieBreak = 1 / 16;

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
  // ציור התמונה פעמיים מחזק את הדיו בלי לצייר את האותיות שוב.
  late final List<Paint> _paints = [
    Paint(),
    if (dafNeedsSecondInk(style)) Paint(),
  ];

  ui.Image _render() {
    final scale = pixelWidth / source.layoutWidth;
    final size = source.size * scale;
    return _toImage(size.width.ceil(), size.height.ceil(), (canvas) {
      canvas.scale(scale);
      source.paintContent(DafTextOnlyCanvas(canvas));
    });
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
