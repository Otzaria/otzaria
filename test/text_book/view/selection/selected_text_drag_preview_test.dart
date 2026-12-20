import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/view/selection/selected_text_drag.dart';
import 'package:super_native_extensions/raw_drag_drop.dart';

void main() {
  const style = TextStyle(fontSize: 16, color: Colors.black);
  const selection = Color(0x663F51B5);
  const background = Color(0xD9FFFFFF);

  Future<SelectedTextDragPreview> build(
    String text, {
    double devicePixelRatio = 1,
    TextDirection textDirection = TextDirection.rtl,
  }) => buildSelectedTextDragPreview(
    text: text,
    style: style,
    selectionColor: selection,
    backgroundColor: background,
    devicePixelRatio: devicePixelRatio,
    textDirection: textDirection,
  );

  test('the length cap keeps surrogate pairs and grapheme clusters whole', () {
    final prefix = 'א' * 999;
    expect(selectedTextDragPreviewText('$prefix🙂ב'), prefix);
    expect(selectedTextDragPreviewText('$prefixבּג'), prefix);
    expect(selectedTextDragPreviewText('$prefixבג'), '$prefixב');
  });

  test('the preview shows the selected lines, up to the line cap', () async {
    final one = await build('שורה אחת');
    final three = await build('ראשונה\nשנייה\nשלישית');
    final many = await build(List.generate(12, (i) => 'שורה $i').join('\n'));
    addTearDown(() {
      one.image.dispose();
      three.image.dispose();
      many.image.dispose();
    });

    expect(three.size.height, greaterThan(one.size.height * 2));
    final lineCap = await build(
      List.generate(
        selectedTextDragPreviewMaxLines,
        (i) => 'שורה $i',
      ).join('\n'),
    );
    addTearDown(lineCap.image.dispose);
    expect(many.size.height, lineCap.size.height);
    expect(
      many.size.width,
      lessThanOrEqualTo(selectedTextDragPreviewMaxWidth),
    );
  });

  test('a short selection gets a tight preview, not a fixed card', () async {
    final short = await build('אב');
    final long = await build('מילה ' * 40);
    addTearDown(() {
      short.image.dispose();
      long.image.dispose();
    });
    expect(short.size.width, lessThan(long.size.width));
    expect(long.size.width, greaterThan(selectedTextDragPreviewMaxWidth * 0.8));
    expect(long.size.width, lessThanOrEqualTo(selectedTextDragPreviewMaxWidth));
  });

  test('the image is rendered at the device pixel ratio', () async {
    final x1 = await build('בראשית ברא', devicePixelRatio: 1);
    final x2 = await build('בראשית ברא', devicePixelRatio: 2);
    addTearDown(() {
      x1.image.dispose();
      x2.image.dispose();
    });
    expect(x2.size, x1.size);
    expect(x2.image.width, (x2.size.width * 2).ceil());
    expect(x2.image.height, (x2.size.height * 2).ceil());
    // super_native_extensions reads this to size the native drag image.
    expect(x2.image.devicePixelRatio, 2);
  });

  test('the cursor sits at the start of the text', () async {
    final rtl = await build('בראשית ברא');
    final ltr = await build('Genesis', textDirection: TextDirection.ltr);
    addTearDown(() {
      rtl.image.dispose();
      ltr.image.dispose();
    });
    expect(rtl.anchor.dx, greaterThan(rtl.size.width / 2));
    expect(ltr.anchor.dx, lessThan(ltr.size.width / 2));
    for (final p in [rtl, ltr]) {
      expect(p.anchor.dy, greaterThan(0));
      expect(p.anchor.dy, lessThan(p.size.height / 2 + 1));
    }
  });
}
