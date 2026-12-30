import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';

void main() {
  test('shelf priority requires a word start', () {
    expect(bookSearchTitleStartsQueryWords('פלא יועץ', 'פלא'), isTrue);
    expect(bookSearchTitleStartsQueryWords('ספר הפלאה', 'פלא'), isFalse);
  });

  test('spelling variants must also start the word', () {
    expect(bookSearchTitleStartsQueryWords('זהר', 'זוהר'), isTrue);
    expect(bookSearchTitleStartsQueryWords('ספר הזהר', 'זוהר'), isFalse);
  });

  test('fuzzy retrieval does not grant shelf priority', () {
    expect(bookSearchWordPairMatches('משניות', 'משנתות'), isTrue);
    expect(bookSearchTitleStartsQueryWords('משנתות', 'משניות'), isFalse);
  });
}
