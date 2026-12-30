import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/pdf_book/utils/pdf_book_layout.dart';

/// issue #7986: בתצוגת ספר, עמודים בגדלים שונים חפפו זה את זה או השאירו חלל
/// בשדרה, כי העמוד הימני מוקם לפי רוחבו שלו ולא לפי רוחב העמוד השמאלי.
void main() {
  const gap = kBookViewSpineGap;
  const a4 = Size(595, 842);
  const a5 = Size(420, 595);
  const landscape = Size(842, 595);

  List<Rect> layoutOf(List<Size> sizes, {bool hasCover = false}) =>
      buildBookViewPageLayout(
        pageSizes: sizes,
        hasCover: hasCover,
        verticalMargin: 16,
      ).pageLayouts;

  void expectMeetAtSpine(Rect right, Rect left) {
    expect(
      left.right + gap,
      closeTo(right.left, 1e-9),
      reason: 'השמאלי $left והימני $right צריכים להיפגש בשדרה',
    );
    expect(left.overlaps(right), isFalse);
  }

  void expectSameRowTop(Rect right, Rect left) {
    expect(left.top, right.top, reason: 'איתור העמוד הנוכחי מזהה שורה לפי top');
  }

  test('עמוד שמאלי רחב מהימני אינו חופף לו', () {
    final rects = layoutOf(const [a5, a4]);
    expectMeetAtSpine(rects[0], rects[1]);
  });

  test('עמוד שמאלי צר מהימני אינו משאיר חלל בשדרה', () {
    final rects = layoutOf(const [a4, a5]);
    expectMeetAtSpine(rects[0], rects[1]);
  });

  test('עמוד לרוחב בכפולה נפגש בשדרה ומיושר לראש השורה', () {
    final rects = layoutOf(const [a4, landscape, landscape, a5]);
    expectMeetAtSpine(rects[0], rects[1]);
    expectMeetAtSpine(rects[2], rects[3]);
    expectSameRowTop(rects[0], rects[1]);
    expectSameRowTop(rects[2], rects[3]);
  });

  test('השדרה באותו מקום בכל הכפולות, כמו בספר פתוח', () {
    final rects = layoutOf(const [a5, a5, a4, landscape, a5]);
    final spine = rects[0].left;
    expect(rects[2].left, spine);
    expect(rects[4].left, spine, reason: 'עמוד אחרון בודד נשאר מימין לשדרה');
    expect(rects[1].right + gap, spine);
    expect(rects[3].right + gap, spine);
  });

  test('עמוד שער בודד ועמודים בגדלים שונים — בלי חפיפה, השדרה משותפת', () {
    final rects = layoutOf(const [a4, landscape, a5, a5, a4], hasCover: true);
    final spine = rects[1].left;
    expect(rects[0].right + gap, spine, reason: 'השער משמאל לשדרה כמו היום');
    expectMeetAtSpine(rects[1], rects[2]);
    expectMeetAtSpine(rects[3], rects[4]);
    for (var i = 0; i < rects.length; i++) {
      for (var j = i + 1; j < rects.length; j++) {
        expect(rects[i].overlaps(rects[j]), isFalse, reason: 'עמודים $i,$j');
      }
    }
  });
}
