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

  test('רוב שטח לעמוד הבא אינו מחליף עמוד שעדיין קוראים בו (#4859)', () {
    expect(pageAt(700, currentPage: 1), 1);
    expect(pageAt(700, currentPage: 2), 1);
  });

  test('עוברים רק כשנותרת לכל היותר עשירית מגובה החלון', () {
    expect(pageAt(739), 1);
    expect(pageAt(740), 2);
    expect(pageAt(741), 2);
  });

  test('מעבר בפס צר וחזרה לעמוד הקודם בגלילה לשני הכיוונים', () {
    var current = 1;
    final actual = <int>[];
    for (final top in [400.0, 700.0, 760.0, 804.0, 760.0, 700.0, 400.0]) {
      current = pageAt(top, currentPage: current)!;
      actual.add(current);
    }
    expect(actual, [1, 1, 2, 2, 2, 1, 1]);
  });

  test('בשוויון קוראים את העמוד העליון גם אחרי ניווט מעמוד אחר', () {
    for (final current in [1, 2, 3]) {
      expect(pageAt(502, currentPage: current), 1);
    }
    expect(pageAt(502), 1);
  });

  test('עמוד רחב יותר אינו גורם למעבר מוקדם', () {
    expect(
      calculate(
        const Rect.fromLTWH(0, 600, 500, 400),
        const [
          Rect.fromLTWH(0, 0, 200, 800),
          Rect.fromLTWH(0, 804, 500, 800),
        ],
        _PageController(1),
      ),
      1,
    );
  });

  test('עמוד צר שנחתך אופקית אינו מסתיר את העמוד הבא שנראה בחלון', () {
    expect(
      calculate(
        const Rect.fromLTWH(0, 650, 200, 300),
        const [
          Rect.fromLTWH(250, 0, 500, 800),
          Rect.fromLTWH(0, 808, 1000, 800),
        ],
        _PageController(1),
      ),
      2,
    );
  });

  test('שינוי zoom מחשב מחדש את גובה הפס ביחס לחלון הנראה', () {
    var current = 1;
    final actual = <int>[];
    for (final height in [600.0, 300.0, 600.0]) {
      current = calculate(
        Rect.fromLTWH(0, 760, 500, height),
        pages,
        _PageController(current),
      )!;
      actual.add(current);
    }
    expect(actual, [2, 1, 2]);
  });

  test('עמוד גבוה בזום נשאר פעיל כל עוד חלק ניכר ממנו בחלון', () {
    const tallPages = [
      Rect.fromLTWH(0, 0, 500, 8000),
      Rect.fromLTWH(0, 8008, 500, 800),
    ];
    for (final (top, page) in [(7700.0, 1), (7900.0, 1), (7980.0, 2)]) {
      expect(
        calculate(
          Rect.fromLTWH(0, top, 500, 200),
          tallPages,
          _PageController(1),
        ),
        page,
      );
    }
  });

  test('עמוד קצר אינו נחשב לפס צר עד שנקראו תשע עשיריות ממנו', () {
    const mixedHeights = [
      Rect.fromLTWH(0, 0, 500, 800),
      Rect.fromLTWH(0, 804, 500, 100),
      Rect.fromLTWH(0, 908, 500, 800),
    ];
    for (final (top, page) in [(850.0, 2), (893.0, 2), (894.0, 3)]) {
      expect(
        calculate(viewportAt(top), mixedHeights, _PageController(1)),
        page,
      );
    }
    expect(calculate(viewportAt(760), mixedHeights, _PageController(1)), 2);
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

  test('לא עוברים לעמוד הבא לפני שהוא נראה', () {
    expect(
      calculate(
        viewportAt(760),
        const [
          Rect.fromLTWH(0, 0, 500, 800),
          Rect.fromLTWH(0, 1400, 500, 800),
        ],
        _PageController(1),
      ),
      1,
    );
  });

  test('פס דק נשאר פעיל כשעמוד ההמשך חתוך כולו אופקית', () {
    expect(
      calculate(
        const Rect.fromLTWH(0, 799.75, 200, 300),
        const [
          Rect.fromLTWH(0, 0, 1000, 800),
          Rect.fromLTWH(250, 808, 500, 800),
        ],
        _PageController(1),
      ),
      1,
    );
  });

  test('חישוב בכל פריים אינו סורק את כל הספר', () {
    final manyPages = _CountingPages([
      for (var i = 0; i < 10000; i++) Rect.fromLTWH(0, i * 804.0, 500, 800),
    ]);
    expect(
      calculate(
        viewportAt(5000 * 804.0 + 760),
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
