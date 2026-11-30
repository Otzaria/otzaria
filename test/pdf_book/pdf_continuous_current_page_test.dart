import 'dart:collection';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/pdf_book/utils/pdf_rendering_policy.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:pdfrx/pdfrx.dart';

class _PageController extends PdfViewerController {
  _PageController(this.currentPage);

  final int? currentPage;

  @override
  int? get pageNumber => currentPage;
}

class _CountingPages extends ListBase<Rect> {
  _CountingPages(this.pages);

  final List<Rect> pages;
  var reads = 0;

  @override
  int get length => pages.length;

  @override
  set length(int value) => throw UnsupportedError('read only');

  @override
  Rect operator [](int index) {
    reads++;
    return pages[index];
  }

  @override
  void operator []=(int index, Rect value) =>
      throw UnsupportedError('read only');
}

void main() {
  final pages = [
    const Rect.fromLTWH(0, 0, 500, 800),
    const Rect.fromLTWH(0, 804, 500, 800),
    const Rect.fromLTWH(0, 1608, 500, 800),
  ];
  Rect viewportAt(double top) => Rect.fromLTWH(0, top, 500, 600);
  final calculate = pdfCurrentPageCalculatorFor(PdfLayoutMode.regularView);

  int? pageAt(double top, {int? currentPage}) =>
      calculate(viewportAt(top), pages, _PageController(currentPage));

  test('רצועת העמוד הקודם אינה משאירה את מפרשיו פעילים (#4859)', () {
    expect(pageAt(700, currentPage: 1), 2);
  });

  test('העמוד הדומיננטי מתחלף בגלילה לשני הכיוונים', () {
    var current = 1;
    final actual = <int>[];
    for (final top in [400.0, 700.0, 700.0, 400.0]) {
      current = pageAt(top, currentPage: current)!;
      actual.add(current);
    }
    expect(actual, [1, 2, 2, 1]);
  });

  test('בשוויון שומרים על העמוד הנוכחי מבין השניים', () {
    expect(pageAt(502, currentPage: 1), 1);
    expect(pageAt(502, currentPage: 2), 2);
    expect(pageAt(502, currentPage: 3), 1);
    expect(pageAt(502), 1);
  });

  test('השטח הנראה קובע גם כשהעמודים ברוחב שונה', () {
    expect(
      calculate(
        const Rect.fromLTWH(0, 600, 500, 400),
        const [
          Rect.fromLTWH(0, 0, 200, 800),
          Rect.fromLTWH(0, 804, 500, 800),
        ],
        _PageController(1),
      ),
      2,
    );
  });

  test('עיגון לראש עמוד קצר שומר על יעד הניווט', () {
    expect(
      calculate(
        viewportAt(804),
        const [
          Rect.fromLTWH(0, 0, 500, 800),
          Rect.fromLTWH(0, 804, 500, 100),
          Rect.fromLTWH(0, 908, 500, 800),
        ],
        _PageController(3),
      ),
      2,
    );
    expect(pageAt(804, currentPage: 1), 2);
  });

  test('רווח בין עמודים, קצוות המסמך ומסמך ריק', () {
    expect(pageAt(802), 2);
    expect(pageAt(-50), 1);
    expect(pageAt(5000), 3);
    expect(calculate(viewportAt(0), const [], _PageController(null)), isNull);
  });

  test('חישוב בכל פריים אינו סורק את כל הספר', () {
    final manyPages = _CountingPages([
      for (var i = 0; i < 10000; i++) Rect.fromLTWH(0, i * 804.0, 500, 800),
    ]);
    expect(
      calculate(
        viewportAt(5000 * 804.0 + 700),
        manyPages,
        _PageController(5001),
      ),
      5002,
    );
    expect(manyPages.reads, lessThan(64));
  });

  for (final mode in [PdfLayoutMode.bookView, PdfLayoutMode.bookViewNoCover]) {
    test('תצוגת ספר נשארת בכפולה שבמרכז החלון: ${mode.name}', () {
      expect(
        pdfCurrentPageCalculatorFor(mode)(
          const Rect.fromLTWH(0, 550, 1004, 1000),
          const [
            Rect.fromLTWH(0, 0, 500, 800),
            Rect.fromLTWH(504, 804, 500, 800),
            Rect.fromLTWH(0, 804, 500, 600),
            Rect.fromLTWH(504, 1608, 500, 800),
            Rect.fromLTWH(0, 1608, 500, 800),
          ],
          _PageController(1),
        ),
        2,
      );
    });
  }
}
