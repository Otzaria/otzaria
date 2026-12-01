/// רצף הגלילה בספרי המקרא המחולקים (#2786, שלב 2).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/utils/split_book_parts.dart';

void main() {
  test('החלק הבא והקודם — רק בארבעת הספרים המחולקים', () {
    expect(splitBookNextPart('שמואל א'), 'שמואל ב');
    expect(splitBookNextPart('מלכים א'), 'מלכים ב');
    expect(splitBookNextPart('דברי הימים א'), 'דברי הימים ב');
    expect(splitBookNextPart('עזרא'), 'נחמיה');
    expect(splitBookPreviousPart('נחמיה'), 'עזרא');
    expect(splitBookPreviousPart('שמואל ב'), 'שמואל א');
    expect(splitBookNextPart('שמואל ב'), isNull);
    expect(splitBookPreviousPart('שמואל א'), isNull);
    expect(splitBookNextPart('בראשית'), isNull);
    expect(splitBookNextPart('ישעיהו'), isNull);
  });

  group('SplitBookEdgeTracker', () {
    test('דחיפה מצטברת בקצה — מעבר אחד, ואחריו מתחילים מחדש', () {
      final edge = SplitBookEdgeTracker(threshold: 100);
      expect(edge.push(60, atStart: false, atEnd: true), isNull);
      expect(edge.push(60, atStart: false, atEnd: true), SplitBookStep.next);
      expect(edge.push(60, atStart: false, atEnd: true), isNull);
    });

    test('למעלה בתחילת הספר — החלק הקודם', () {
      final edge = SplitBookEdgeTracker(threshold: 100);
      expect(
        edge.push(-120, atStart: true, atEnd: false),
        SplitBookStep.previous,
      );
    });

    test('לא בקצה, או כיוון הפוך — מאפס', () {
      final edge = SplitBookEdgeTracker(threshold: 100);
      expect(edge.push(90, atStart: false, atEnd: true), isNull);
      expect(edge.push(-5, atStart: false, atEnd: true), isNull);
      expect(edge.push(90, atStart: false, atEnd: true), isNull);
      expect(edge.push(90, atStart: false, atEnd: false), isNull);
      expect(edge.push(90, atStart: false, atEnd: true), isNull);
    });
  });
}
