import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';

TextBookLoaded _state(List<String> content, {List<bool>? loadedLineFlags}) {
  return TextBookLoaded.initial(
    book: TextBook(title: 'ספר בדיקה'),
    index: 0,
    showLeftPane: false,
    splitView: false,
  ).copyWith(content: content, loadedLineFlags: loadedLineFlags);
}

void main() {
  group('TextBookLoaded.contentHasNikud', () {
    test('ספר בלי ניקוד', () {
      expect(_state(['בראשית ברא', 'שורה ב']).contentHasNikud, isFalse);
    });

    test('ספר ריק', () {
      expect(_state(const []).contentHasNikud, isFalse);
    });

    test('ניקוד בשורה אחת מספיק', () {
      expect(_state(['שורה', 'בְּרֵאשִׁית']).contentHasNikud, isTrue);
    });

    test('טעמים בלבד נחשבים', () {
      expect(_state(['א֑']).contentHasNikud, isTrue);
    });

    test('הסתרת ניקוד בתצוגה אינה משנה את התוצאה', () {
      final state = _state(['בְּרֵאשִׁית']).copyWith(removeNikud: true);
      expect(state.contentHasNikud, isTrue);
    });

    test('שורה שלא נטענה אינה נספרת', () {
      final state = _state(
        ['', 'בְּרֵאשִׁית'],
        loadedLineFlags: [true, false],
      );
      expect(state.contentHasNikud, isFalse);
    });
  });
}
