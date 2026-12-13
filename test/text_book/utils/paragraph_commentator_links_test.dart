import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_book/utils/commentators_context_menu.dart';

Link _link(
  String path2,
  int index2, {
  int index1 = 1,
  int? index2End,
  String type = 'commentary',
}) => Link(
  heRef: 'א',
  index1: index1,
  path2: path2,
  index2: index2,
  index2End: index2End,
  connectionType: type,
);

void main() {
  test('קישור טווח מתחיל לפני היחידה ומוצג כשהוא מכסה אותה', () async {
    final link = Link(
      heRef: 'אדרת אליהו',
      index1: 2,
      index1End: 152,
      path2: 'אדרת אליהו',
      index2: 5,
      index2End: 9,
      connectionType: 'commentary',
    );
    final cache = ParagraphCommentatorsCache();
    addTearDown(cache.dispose);
    final book = TextBook(title: 'בראשית');
    await cache.prefetch(
      repository: _ParagraphLinkRepository(link),
      book: book,
      paragraphIndex: 100,
      endIndex: 120,
    );
    expect(cache.value(book, 100, endIndex: 120), ['אדרת אליהו']);
    expect(cache.firstSourceIndex(book, 100, 'אדרת אליהו', endIndex: 120), 100);
    expect(cache.commentaryLinks(book, 100, endIndex: 120), [link]);
  });

  group('paragraphCommentatorLinks', () {
    test('מקבצת לפי מפרש וממיינת לפי שורת המקור ואז מיקום היעד', () {
      final result = paragraphCommentatorLinks(
        linksByLine: {
          2: [
            _link('רש"י.txt', 9, index1: 2),
            _link('רמב"ן.txt', 4, index1: 2),
          ],
          3: [_link('רש"י.txt', 3, index1: 3)],
        },
        paragraphIndex: 1,
        endIndex: 2,
        queriedLinks: [_link('רש"י.txt', 5, index1: 2)],
      );

      expect(result.keys, unorderedEquals(['רש"י', 'רמב"ן']));
      expect([for (final l in result['רש"י']!) l.index2], [5, 9, 3]);
      expect(result['רמב"ן']!.single.index2, 4);
    });

    test('יעד זהה מחלון הטעינה ומהשאילתה נספר פעם אחת, וטווח נפרד נשמר', () {
      final result = paragraphCommentatorLinks(
        linksByLine: {
          1: [_link('רש"י.txt', 5)],
        },
        paragraphIndex: 0,
        queriedLinks: [
          _link('רש"י.txt', 5),
          _link('רש"י.txt', 5, index2End: 7),
          _link('רש"י.txt', 8),
        ],
      );

      expect(
        [for (final l in result['רש"י']!) (l.index2, l.index2End)],
        [(5, null), (5, 7), (8, null)],
      );
    });

    test('קישור חופף מופיע פעם אחת לפי מיקומו הראשון ביחידה', () {
      final range = Link(
        heRef: 'א',
        index1: 1,
        index1End: 4,
        path2: 'מפרש',
        index2: 9,
        connectionType: 'commentary',
      );
      final result = paragraphCommentatorLinks(
        linksByLine: {
          2: [range],
          3: [range, _link('מפרש', 2, index1: 3)],
        },
        paragraphIndex: 1,
        endIndex: 2,
        queriedLinks: [range, _link('מפרש', 9, index1: 3)],
      );
      expect(result['מפרש']!.map((link) => link.index2), [9, 2]);
    });

    test('מתעלמת מקישורים שאינם מפרשים ומשורות מחוץ לטווח', () {
      final result = paragraphCommentatorLinks(
        linksByLine: {
          1: [_link('מקור.txt', 1, type: 'reference')],
          2: [_link('רש"י.txt', 2)],
          5: [_link('רמב"ן.txt', 2)],
        },
        paragraphIndex: 0,
      );

      expect(result, isEmpty);
    });
  });
}

class _ParagraphLinkRepository extends Fake implements TextBookRepository {
  _ParagraphLinkRepository(this.link);

  final Link link;

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => [link];
}
