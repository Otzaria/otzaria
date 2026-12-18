import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/view/widgets/selection_gutter_painter.dart';

void main() {
  test('סמן הבחירה מעוגל לגמרי בקצוותיו ושומר על מידות המלבן', () {
    final rect = selectionBarRect(200, kSelectionGutterWidth, 10, 50);
    final shape = selectionBarShape(rect);

    expect(shape.outerRect, rect);
    expect(shape.tlRadius.x, rect.width / 2);
    expect(shape.brRadius.x, rect.width / 2);
  });

  test('שורות סמוכות מתאחדות לפס אחד, ופער משאיר פסים נפרדים', () {
    Rect bar(double top, double bottom) =>
        selectionBarRect(200, kSelectionGutterWidth, top, bottom);

    final merged = mergeSelectionBars([
      bar(30, 50),
      bar(10, 30),
      bar(50, 70),
      bar(90, 110),
    ]);

    expect(merged, [bar(10, 70), bar(90, 110)]);
  });

  test('קצה שממשיך לפריט נבחר סמוך נשאר ישר', () {
    final rect = selectionBarRect(200, kSelectionGutterWidth, 10, 50);
    final shape = selectionBarShape(rect, roundBottom: false);

    expect(shape.tlRadius.x, rect.width / 2);
    expect(shape.blRadius, Radius.zero);
    expect(shape.brRadius, Radius.zero);
  });

  test('הסמן ממשיך לשכן רק כשהשורה הקיצונית והשכנה שלה נבחרות', () {
    ({bool top, bool bottom}) joins(Set<int> selected) => selectionBarJoins(
      selected.contains,
      firstLine: 5,
      lastLine: 6,
    );
    expect(joins({4, 5, 6, 7}), (
      top: true,
      bottom: true,
    ));
    expect(joins({5, 6}), (
      top: false,
      bottom: false,
    ));
    expect(joins({4, 5}), (
      top: true,
      bottom: false,
    ));
  });

  test('שני פריטים נבחרים סמוכים מצטרפים לפס רציף בלי פער בתפר', () async {
    const color = Color(0xFF0000FF);
    const height = 20.0;
    Future<int> seamAlpha({required bool joined}) async {
      final recorder = PictureRecorder();
      final canvas = Canvas(recorder);
      for (final top in [0.0, height]) {
        canvas.save();
        canvas.translate(0, top);
        SelectionGutterPainter(
          color,
          gutter: kSelectionGutterWidth,
          joinTop: joined && top > 0,
          joinBottom: joined && top == 0,
        ).paint(canvas, const Size(16, height));
        canvas.restore();
      }
      final image = await recorder.endRecording().toImage(30, 40);
      final bytes = (await image.toByteData())!;
      // עמודת מרכז הסמן, בשורה שמעל התפר ובשורה שמתחתיו.
      return [height - 1, height]
          .map((y) => bytes.getUint8(((y * 30 + 22) * 4 + 3).toInt()))
          .reduce((a, b) => a < b ? a : b);
    }

    expect(await seamAlpha(joined: false), lessThan(255));
    expect(await seamAlpha(joined: true), 255);
  });
}
