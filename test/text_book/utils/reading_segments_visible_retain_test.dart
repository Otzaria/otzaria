import 'dart:collection';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/reading_segments.dart';

/// רשימה שסופרת קריאות של איברים.
class _CountingList extends ListBase<int> {
  _CountingList(this._items);

  final List<int> _items;
  int reads = 0;

  @override
  int get length => _items.length;

  @override
  set length(int value) => throw UnsupportedError('read only');

  @override
  int operator [](int index) {
    reads++;
    return _items[index];
  }

  @override
  void operator []=(int index, int value) =>
      throw UnsupportedError('read only');
}

TextBookLoaded _state(List<String> content, List<int> visible) =>
    TextBookLoaded(
      book: TextBook(title: 'ספר בדיקה'),
      showLeftPane: false,
      content: content,
      fontSize: 18,
      showSplitView: false,
      activeCommentators: const [],
      commentatorGroups: const [],
      availableCommentators: const [],
      links: const [],
      linksByLine: const {},
      tableOfContents: const [],
      visibleIndices: visible,
      searchText: '',
    );

void main() {
  test('בנייה חוזרת של פריטים לא עוברת שוב על השורות הגלויות', () {
    final content = List.generate(500, (index) => 'שורה $index');
    final visible = _CountingList(List.generate(200, (index) => index + 100));
    final state = _state(content, visible);

    final segments = readingSegmentsOf(state);
    final readsAfterFirst = visible.reads;
    expect(readsAfterFirst, greaterThanOrEqualTo(200));

    for (var item = 0; item < 300; item++) {
      expect(readingSegmentsOf(state), same(segments));
    }
    expect(visible.reads, readsAfterFirst);
  });

  test('רשימה גלויה חדשה מתעדכנת ושומרת את פריטיה במטמון', () {
    final content = List.generate(600, (index) => 'מילה' * 1000);
    final state = _state(content, const [0]);
    final segments = readingSegmentsOf(state);
    for (var item = 0; item < 300; item++) {
      segments[item];
    }

    final moved = state.copyWith(visibleIndices: const [599]);
    expect(readingSegmentsOf(moved), same(segments));
    final visible = segments[599];
    for (var item = 0; item < 300; item++) {
      segments[item];
    }
    expect(segments[599], same(visible));
  });
}
