// ב-Windows גופן עם טבלת gasp ישנה מצויר באותיות קטנות בלי החלקה לגובה.
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_fonts.dart';

/// היחס בין מעברים חדים לרכים בין פיקסלים שזה מעל זה.
Future<double> _hardEdges(String family) async {
  const width = 260, height = 40;
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)
    ..drawColor(const Color(0xFFFFFFFF), BlendMode.src);
  final painter = TextPainter(
    textDirection: TextDirection.rtl,
    text: TextSpan(
      text: 'בריאת שמים וארץ היה ביום ראשון פירוש שהיו רפויין',
      style: TextStyle(
        fontFamily: family,
        fontSize: 9,
        color: const Color(0xFF000000),
      ),
    ),
  )..layout(maxWidth: width.toDouble());
  painter.paint(canvas, const Offset(0, 4));
  painter.dispose();
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final data = (await image.toByteData())!;
  picture.dispose();
  image.dispose();
  int at(int x, int y) => data.getUint8((y * width + x) * 4);
  var hard = 0, soft = 0;
  for (var y = 1; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final step = (at(x, y) - at(x, y - 1)).abs();
      if (step > 150) {
        hard++;
      } else if (step > 40) {
        soft++;
      }
    }
  }
  expect(soft, greaterThan(100));
  return hard / soft;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('small Frank Ruehl text of a page is smoothed vertically', () async {
    final set = await TalmudDafFontLoader.load(face: DafSquareFace.frankRuehl);
    expect(await _hardEdges(set.fonts.square), lessThan(0.35));
  });
}
