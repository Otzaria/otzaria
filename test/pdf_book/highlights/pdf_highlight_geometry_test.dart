import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/pdf_book/highlights/pdf_highlight_geometry.dart';
import 'package:pdfrx/pdfrx.dart';

void main() {
  group('graphemeRangeCovering', () {
    test('היסטי UTF-16 של טקסט העמוד מתורגמים ל-graphemes', () {
      expect(graphemeRangeCovering('אב גד', 3, 5), (start: 3, end: 5));
    });

    test('אות שנבחרה בלי הניקוד שלה נכללת כולה', () {
      // "בְּ" היא grapheme אחד של שלוש יחידות קוד.
      const text = 'א בְּרֵאשִׁית';
      expect(graphemeRangeCovering(text, 2, 3), (start: 2, end: 3));
      expect(graphemeRangeCovering(text, 3, 4), (start: 2, end: 3));
    });

    test('טווח ריק או הפוך אינו נותן דבר', () {
      expect(graphemeRangeCovering('אב', 1, 1), isNull);
      expect(graphemeRangeCovering('אב', 2, 1), isNull);
    });
  });

  group('joinedLineRects', () {
    // בקואורדינטות התצוגה: y גדל כלפי מטה.
    Rect word(double left, double right, {double top = 100}) =>
        Rect.fromLTRB(left, top, right, top + 10);

    test('מילים של שורה אחת הן מלבן אחד, כולל הרווחים', () {
      expect(
        joinedLineRects([word(100, 130), word(135, 160), word(166, 200)]),
        [const Rect.fromLTRB(100, 100, 200, 110)],
      );
    });

    test('שורות, טורים ומילה גבוהה ביניהן נשארים נפרדים', () {
      expect(
        joinedLineRects([word(100, 200), word(100, 180, top: 115)]),
        hasLength(2),
      );
      expect(joinedLineRects([word(50, 150), word(300, 400)]), hasLength(2));
      expect(joinedLineRects([word(50, 150), word(170, 250)]), hasLength(2));
      expect(
        joinedLineRects([
          word(100, 150),
          const Rect.fromLTRB(155, 100, 175, 125),
          word(100, 150, top: 115),
        ]),
        hasLength(3),
      );
    });

    test('שברים ריקים נשמטים', () {
      expect(joinedLineRects([Rect.zero]), isEmpty);
    });
  });

  test('טווח שנמשך לטור הסמוך באותו גובה אינו צובע את הרווח שביניהם', () {
    // שני טורים במרחק של גובה שורה אחת; כל תו ברוחב 5 ובגובה 10.
    PdfPageText page(String full, List<(double left, double top)> starts) {
      final rects = <PdfRect>[];
      final parts = full.split('\n');
      for (final (i, part) in parts.indexed) {
        final (left, top) = starts[i];
        for (var c = 0; c < part.length; c++) {
          final x = left + c * 5;
          rects.add(PdfRect(x, top, x + 5, top - 10));
        }
        if (i < parts.length - 1) {
          rects.add(PdfRect(rects.last.right, top, rects.last.right, top - 10));
        }
      }
      final fragments = <PdfPageTextFragment>[];
      final text = PdfPageText(
        pageNumber: 1,
        fullText: full,
        charRects: rects,
        fragments: fragments,
      );
      var index = 0;
      for (final part in parts) {
        final length =
            part.length + (index + part.length < full.length ? 1 : 0);
        fragments.add(
          PdfPageTextFragment(
            pageText: text,
            index: index,
            length: length,
            bounds: rects.boundingRect(start: index, end: index + part.length),
            charRects: rects.sublist(index, index + length),
            direction: PdfTextDirection.ltr,
          ),
        );
        index += length;
      }
      return text;
    }

    final text = page('aaaa\nbbbb\ncccc', [(100, 700), (100, 680), (130, 700)]);
    final lines = pdfRangeLines(
      PdfPageTextRange(pageText: text, start: 0, end: text.fullText.length),
    );
    expect(lines, hasLength(3));
    bool hit(double x, double y) => lines.any(
      (line) =>
          x > line.left && x < line.right && y < line.top && y > line.bottom,
    );
    expect(hit(110, 695), isTrue);
    expect(hit(140, 695), isTrue);
    expect(hit(125, 695), isFalse, reason: 'הרווח בין הטורים');
  });

  test('בעמוד מסובב השורה מאוחדת לפני הסיבוב, ולחיצה בתוכה פוגעת', () {
    // בקואורדינטות העמוד: y גדל כלפי מעלה.
    PdfRect word(double left, double right) => PdfRect(left, 700, right, 690);
    final words = [word(100, 130), word(135, 160), word(166, 200)];
    for (final rotation in PdfPageRotation.values) {
      final page = _TurnedPage(rotation);
      final line = pdfHighlightLines(words).single.toRect(page: page);
      final turned = rotation.index.isOdd;
      expect(turned ? line.width : line.height, closeTo(10, 0.001));
      expect(turned ? line.height : line.width, closeTo(100, 0.001));
      for (final word in words) {
        final shown = word.toRect(page: page);
        for (final point in [
          shown.center,
          shown.topLeft,
          shown.bottomRight,
        ]) {
          expect(line.inflate(1).contains(point), isTrue, reason: '$rotation');
        }
      }
    }
  });

  test('רדיוס הפינות: גם שורה נמוכה מאוד מצוירת בלי להיכשל', () {
    for (final height in [0.0, 0.5, 2.0, 2.9, 3.0]) {
      expect(
        pdfHighlightRadius(8, height),
        inInclusiveRange(0, height / 3),
        reason: '$height',
      );
    }
    expect(pdfHighlightRadius(9, 18), 6);
    expect(pdfHighlightRadius(4, 18), 4);
  });
}

/// עמוד בגודל A4 בנקודות, מסובב ב-[rotation].
class _TurnedPage extends Fake implements PdfPage {
  _TurnedPage(this.rotation);

  @override
  final PdfPageRotation rotation;

  @override
  double get width => rotation.index.isOdd ? 842 : 595;

  @override
  double get height => rotation.index.isOdd ? 595 : 842;
}
