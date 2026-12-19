/// החלק הבא בספרי המקרא המחולקים (#2786, שלב 2).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/utils/split_book_parts.dart';

void main() {
  test('החלק הבא — רק בארבעת הספרים המחולקים, ורק מן הראשון', () {
    expect(splitBookNextPart('שמואל א'), 'שמואל ב');
    expect(splitBookNextPart('מלכים א'), 'מלכים ב');
    expect(splitBookNextPart('דברי הימים א'), 'דברי הימים ב');
    expect(splitBookNextPart('עזרא'), 'נחמיה');
    expect(splitBookNextPart('שמואל ב'), isNull);
    expect(splitBookNextPart('נחמיה'), isNull);
    expect(splitBookNextPart('בראשית'), isNull);
    expect(splitBookNextPart('ישעיהו'), isNull);
  });

  test('החלק הקודם — רק מן החלק השני', () {
    expect(splitBookPreviousPart('שמואל ב'), 'שמואל א');
    expect(splitBookPreviousPart('נחמיה'), 'עזרא');
    expect(splitBookPreviousPart('שמואל א'), isNull);
    expect(splitBookPreviousPart('בראשית'), isNull);
  });
}
