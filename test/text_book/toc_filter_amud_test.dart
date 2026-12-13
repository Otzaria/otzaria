import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_book/view/toc_filter.dart';
import 'package:otzaria/text_book/view/toc_navigator_internals.dart';

import '../support/search_engine_test_init.dart';

TocEntry _book(List<(String, int)> titles, {int rootLevel = 1}) {
  final root = TocEntry(text: 'ריטב״א על עירובין', index: 0, level: rootLevel);
  root.children = [
    for (final (text, index) in titles)
      TocEntry(text: text, index: index, level: 2, parent: root),
  ];
  return root;
}

List<int> _indices(TocEntry book, String query) => [
  for (final entry in flattenToc(filterTocEntriesForSearch([book], query)))
    if (entry.level > 1) entry.index,
];

class _CountingTocEntry extends TocEntry {
  _CountingTocEntry(String label, int index, TocEntry parent)
    : _label = label,
      super(text: label, index: index, level: 2, parent: parent);

  final String _label;
  int reads = 0;

  @override
  String get text {
    reads++;
    return _label;
  }
}

Future<void> main() async {
  final engineReady = await tryInitSearchEngine();

  group('issue #6457', () {
    test('amud letters match the two photographed daf headings', () {
      final book = _book([('דף לה.', 34), ('דף לה:', 35)]);
      expect(_indices(book, 'לה א'), [34]);
      expect(_indices(book, 'לה ב'), [35]);
      expect(book.children.map((entry) => entry.text), ['דף לה.', 'דף לה:']);
    });

    test('explicit amud spellings share the same daf identity', () {
      final book = _book([('דף לה.', 34), ('דף לה:', 35)]);
      for (final query in [
        'לה ב',
        'דף לה ב',
        'לה ע"ב',
        'לה ע״ב',
        'דף ל״ה עמוד ב',
        'דף לה-ב',
        'לה־ב',
        '  דַּף   ל״ה   ע״ב  ',
      ]) {
        expect(_indices(book, query), [35], reason: query);
      }
      for (final query in ['לה א', 'דף לה ע״א', 'לה עמוד א']) {
        expect(_indices(book, query), [34], reason: query);
      }
    });

    test('aliases match the exact numeral including a one-letter daf', () {
      final book = _book([
        ('דף א.', 1),
        ('דף א:', 2),
        ('דף לה.', 34),
        ('דף ל״ה:', 35),
        ('דף קלה:', 135),
        ('דף ל:', 30),
        ('דף אי:', 999),
      ]);
      expect(_indices(book, 'לה ב'), [35]);
      expect(_indices(book, 'א א'), [1]);
      expect(_indices(book, 'א ב'), [2]);
      expect(_indices(book, 'אי ב'), isEmpty);
    });

    test('literal relevance remains ahead of additional daf aliases', () {
      final book = _book([
        ('דף לה:', 1),
        ('ביאור לה ב', 2),
        ('לה ב', 3),
        ('לה*ב', 4),
      ]);
      expect(_indices(book, 'לה ב'), [3, 2, 4, 1]);
    });

    test('aliases retain cloned ancestors and original navigation indices', () {
      final book = _book([]);
      final first = TocEntry(
        text: 'פרק ראשון',
        index: 10,
        level: 2,
        parent: book,
      );
      final second = TocEntry(
        text: 'פרק שני',
        index: 20,
        level: 2,
        parent: book,
      );
      final firstDaf = TocEntry(
        text: 'דף לה:',
        index: 12,
        level: 3,
        parent: first,
      );
      final secondDaf = TocEntry(
        text: 'דף לה:',
        index: 22,
        level: 3,
        parent: second,
      );
      first.children = [firstDaf];
      second.children = [secondDaf];
      book.children = [first, second];

      final result = filterTocEntriesForSearch([book], 'לה ב');
      expect(result, hasLength(1));
      final filtered = result.single;
      expect(filtered.children.map((entry) => entry.index), [10, 20]);
      for (var index = 0; index < 2; index++) {
        final branch = filtered.children[index];
        final leaf = branch.children.single;
        expect(branch.parent, same(filtered));
        expect(leaf.parent, same(branch));
        expect(leaf.index, [12, 22][index]);
        expect(leaf.fullText, [firstDaf, secondDaf][index].fullText);
      }
      expect(book.children, [first, second]);
      expect(first.children.single, same(firstDaf));
      expect(firstDaf.parent, same(first));
    });

    test('control: missing sides are never inferred as bet', () {
      final unmarked = _book([('דף לה', 10), ('דף לו', 11)]);
      expect(_indices(unmarked, 'לה ב'), isEmpty);
      expect(_indices(unmarked, 'דף לה ב'), isEmpty);
      final allSides = _book([('דף לה', 10), ('דף לה.', 20), ('דף לה:', 30)]);
      expect(_indices(allSides, 'לה'), [10, 20, 30]);
      expect(_indices(allSides, 'דף לה'), [10, 20, 30]);
    });

    test('control: free headings and incomplete queries stay literal', () {
      final book = _book([
        ('לה.', 1),
        ('לה:', 2),
        ('סימן לה:', 3),
        ('פרק לה:', 4),
        ('א', 5),
        ('ב', 6),
        ('הקדמה ב', 7),
      ]);
      for (final query in ['לה ב', 'לה א', 'א ב', 'פרק לה ב', 'לה ב נוסף']) {
        expect(_indices(book, query), isEmpty, reason: query);
      }
      expect(_indices(book, 'הקדמה ב'), [7]);
    });

    test('cached aliases remain independent of query and book identity', () {
      final first = _book([('דף לה.', 34), ('דף לה:', 35)]);
      expect(_indices(first, 'לה ב'), [35]);
      expect(_indices(first, 'לה א'), [34]);
      expect(_indices(first, 'לה ב'), [35]);
      final replacement = _book([('דף לו.', 34), ('דף לו:', 35)]);
      expect(_indices(replacement, 'לה ב'), isEmpty);
      expect(_indices(replacement, 'לו ב'), [35]);
      expect(_indices(first, 'לה ב'), [35]);
    });

    test('mixed amud punctuation and letters stay literal', () {
      final book = _book([('דף לה.', 34), ('דף לה:', 35)]);
      for (final query in ['לה: א', 'לה. ב', 'דף לה. ע״ב', 'לה. א', 'לה: ב']) {
        expect(_indices(book, query), isEmpty, reason: query);
      }

      final withSection = _book([('דף לה.', 34), ('דף לה: א', 36)]);
      expect(_indices(withSection, 'לה: א'), [36]);
    });

    test('control: punctuation-only queries never return the whole tree', () {
      final book = _book([('דף לה.', 34), ('דף לה:', 35)]);
      for (final query in ['', '  ', '"\'׳״', '.', ':', '[]', '*']) {
        expect(_indices(book, query), isEmpty, reason: query);
      }
    });

    test('control: repeated searches do not reread 5000 rejected titles', () {
      final book = _book([]);
      final entries = [
        for (var index = 1; index <= 5000; index++)
          _CountingTocEntry(index.isEven ? 'דף לו:' : 'סימן לו', index, book),
      ];
      book.children = entries;
      expect(_indices(book, 'לה ב'), isEmpty);
      final firstReads = entries.fold<int>(
        0,
        (sum, entry) => sum + entry.reads,
      );
      expect(firstReads, greaterThanOrEqualTo(entries.length));
      for (final query in ['לה א', 'לה ב', 'כותרת חסרה']) {
        expect(_indices(book, query), isEmpty);
        expect(
          entries.fold<int>(0, (sum, entry) => sum + entry.reads),
          firstReads,
        );
      }
    });

    test(
      'the first real heading remains searchable after removing the book root',
      () {
        for (final level in [0, 1]) {
          final book = _book([
            ('דף לה.', 34),
            ('דף לה:', 35),
          ], rootLevel: level);
          final roots = tocRootsBelowTitle([book], book.text);
          final filtered = filterTocEntriesForSearch(roots, 'לה');
          expect(filtered.map((entry) => entry.index), [34, 35]);
          expect(filterTocEntriesForSearch([book], book.text), isEmpty);
          expect(book.children, roots);
        }
      },
    );
  }, skip: engineReady ? false : searchEngineSkipReason);
}
