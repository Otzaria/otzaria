import 'package:flutter_test/flutter_test.dart';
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
