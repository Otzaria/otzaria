import 'dart:collection';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/content_line_changes.dart';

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

    test('אחרי סריקה שלילית קוראים רק את טווח התוכן שהשתנה', () {
      final previous = _state(['שורה א', 'שורה ב']);
      expect(previous.contentHasNikud, isFalse);
      final content = _TrackedLines(['שורה א', 'שׁוּרָה ב']);
      final current = previous.copyWith(
        content: content,
        contentVersion: previous.contentVersion + 1,
        contentChanges: ContentLineChanges(
          fromVersion: previous.contentVersion,
          ranges: [(first: 1, last: 1)],
        ),
      )..reuseNegativeNikudScan(previous);

      expect(content.readIndices, isEmpty);
      expect(current.contentChanges?.previousContent, isNull);
      expect(current.contentHasNikud, isTrue);
      expect(content.readIndices, [1]);
    });

    test('שינוי בדגל טעינה נספר והסרת ההתאמה מעדכנת את התוצאה', () {
      final previous = _state(
        ['שורה א', 'שׁוּרָה ב'],
        loadedLineFlags: [true, false],
      );
      expect(previous.contentHasNikud, isFalse);
      final loaded = previous.copyWith(
        content: [...previous.content],
        contentVersion: previous.contentVersion + 1,
        loadedLineFlags: [true, true],
        contentChanges: _lastLineChanged(previous),
      )..reuseNegativeNikudScan(previous);
      expect(loaded.contentHasNikud, isTrue);
      final removed = loaded.copyWith(
        content: ['שורה א', 'שורה ב'],
        contentVersion: loaded.contentVersion + 1,
        contentChanges: _lastLineChanged(loaded),
      )..reuseNegativeNikudScan(loaded);
      expect(removed.contentHasNikud, isFalse);
    });

    test('גרסת תוכן שאינה עוקבת מחייבת סריקה מלאה', () {
      final previous = _state(['שורה א', 'שורה ב']);
      expect(previous.contentHasNikud, isFalse);
      final current = previous.copyWith(
        content: ['שׁוּרָה א', 'שורה ב'],
        contentVersion: previous.contentVersion + 2,
        contentChanges: _lastLineChanged(previous),
      )..reuseNegativeNikudScan(previous);

      expect(current.contentHasNikud, isTrue);
    });

    test('דגלי טעינה קודמים שאינם תואמים מחייבים סריקה מלאה', () {
      final previous = _state(
        ['שׁוּרָה א', 'שורה ב'],
        loadedLineFlags: [false, true],
      );
      expect(previous.contentHasNikud, isFalse);
      final current =
          previous.copyWith(
            content: [...previous.content],
            contentVersion: previous.contentVersion + 1,
            loadedLineFlags: [true, true],
            contentChanges: _lastLineChanged(previous),
          )..reuseNegativeNikudScan(
            previous.copyWith(loadedLineFlags: [true, true]),
          );

      expect(current.contentHasNikud, isTrue);
    });
  });
}

ContentLineChanges _lastLineChanged(TextBookLoaded previous) =>
    ContentLineChanges(
      fromVersion: previous.contentVersion,
      ranges: [(first: 1, last: 1)],
    );

class _TrackedLines extends ListBase<String> {
  _TrackedLines(this._lines);

  final List<String> _lines;
  final List<int> readIndices = [];

  @override
  int get length => _lines.length;

  @override
  set length(int value) => throw UnsupportedError('fixed length');

  @override
  String operator [](int index) {
    readIndices.add(index);
    return _lines[index];
  }

  @override
  void operator []=(int index, String value) =>
      throw UnsupportedError('read only');
}
