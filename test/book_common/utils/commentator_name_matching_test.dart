import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/utils/commentator_name_matching.dart';

void main() {
  group(
    'findMatchingCommentator with a stray link from another book (#7255)',
    () {
      const shabbatCommentators = [
        'גליון הש"ס על שבת',
        'רש"י על בבא קמא',
        'רש"י על שבת',
        'תוספות על בבא בתרא',
        'תוספות על שבת',
      ];

      test('a category base name picks the commentary on the open book', () {
        expect(
          findMatchingCommentator(
            'רש"י',
            shabbatCommentators,
            commentedBookTitle: 'שבת',
          ),
          'רש"י על שבת',
        );
        expect(
          findMatchingCommentator(
            'תוספות',
            shabbatCommentators,
            commentedBookTitle: 'שבת',
          ),
          'תוספות על שבת',
        );
      });

      test('the choice does not depend on the order of the list', () {
        expect(
          findMatchingCommentator(
            'רש"י',
            shabbatCommentators.reversed.toList(),
            commentedBookTitle: 'שבת',
          ),
          'רש"י על שבת',
        );
      });

      test('the entire title after על must match the open book', () {
        const expected = 'ביאור על שבת';
        const candidates = [
          'ביאור על משנה שבת',
          'ביאור על פירוש על שבת',
          expected,
        ];

        for (final available in [candidates, candidates.reversed.toList()]) {
          expect(
            findMatchingCommentator(
              'ביאור',
              available,
              commentedBookTitle: 'שבת',
            ),
            expected,
          );
        }
      });

      test('commentary titles without על can match the open book', () {
        expect(
          findMatchingCommentator('ביאור', const [
            'ביאור על משנה שבת',
            'ביאור שבת',
          ], commentedBookTitle: 'שבת'),
          'ביאור שבת',
        );
      });

      test(
        'without a commentary on the open book the first base match stays',
        () {
          expect(
            findMatchingCommentator('רש"י', const [
              'רש"י על בבא קמא',
            ], commentedBookTitle: 'שבת'),
            'רש"י על בבא קמא',
          );
        },
      );
    },
  );

  group('findMatchingCommentator without a commented book', () {
    test('a missing name matches nothing', () {
      expect(findMatchingCommentator(null, const ['רש"י על בראשית']), isNull);
    });

    test('an exact match wins over a longer name', () {
      expect(
        findMatchingCommentator('רש"י', const ['רש"י על בראשית', 'רש"י']),
        'רש"י',
      );
    });

    test('a prefix match wins over a containing name', () {
      expect(
        findMatchingCommentator('אבן עזרא', const [
          'פירוש אבן עזרא',
          'אבן עזרא על בראשית',
        ]),
        'אבן עזרא על בראשית',
      );
    });

    test('a containing name is matched', () {
      expect(
        findMatchingCommentator('אבן עזרא', const ['פירוש אבן עזרא']),
        'פירוש אבן עזרא',
      );
    });

    test('a name that contains an available one is matched last', () {
      expect(
        findMatchingCommentator('רמב"ן על בראשית', const ['רמב"ן']),
        'רמב"ן',
      );
    });

    test('a name with no match returns null', () {
      expect(findMatchingCommentator('ספורנו', const ['רש"י']), isNull);
    });
  });
}
