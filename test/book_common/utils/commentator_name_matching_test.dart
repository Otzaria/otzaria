import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/utils/commentator_name_matching.dart';

void main() {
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

  group('commentaryGroupDisplayTitles', () {
    const book = 'משנה תורה, הלכות שבת';

    test('strips the exact suffix of the book being studied', () {
      expect(
        commentaryGroupDisplayTitles(const [
          'מגיד משנה על משנה תורה, הלכות שבת',
          'אור הישר',
        ], commentedBookTitle: book),
        {
          'מגיד משנה על משנה תורה, הלכות שבת': 'מגיד משנה',
          'אור הישר': 'אור הישר',
        },
      );
    });

    test('leaves a name that refers to another book untouched', () {
      expect(
        commentaryGroupDisplayTitles(const [
          'מגיד משנה על משנה תורה, הלכות שביתת יום טוב',
          'מעשה רקח על הלכות שבת',
        ], commentedBookTitle: book),
        {
          'מגיד משנה על משנה תורה, הלכות שביתת יום טוב':
              'מגיד משנה על משנה תורה, הלכות שביתת יום טוב',
          'מעשה רקח על הלכות שבת': 'מעשה רקח על הלכות שבת',
        },
      );
    });

    test('keeps the full name when stripping would collide with another', () {
      expect(
        commentaryGroupDisplayTitles(const [
          'אור שמח על משנה תורה, הלכות שבת',
          'אור שמח',
        ], commentedBookTitle: book),
        {
          'אור שמח על משנה תורה, הלכות שבת': 'אור שמח על משנה תורה, הלכות שבת',
          'אור שמח': 'אור שמח',
        },
      );
    });

    test('a name that is only the suffix, or an empty book, is unchanged', () {
      expect(
        commentaryGroupDisplayTitles(const [
          ' על משנה תורה, הלכות שבת',
        ], commentedBookTitle: book),
        {' על משנה תורה, הלכות שבת': ' על משנה תורה, הלכות שבת'},
      );
      expect(
        commentaryGroupDisplayTitles(const [
          'רש"י על בראשית',
        ], commentedBookTitle: ''),
        {'רש"י על בראשית': 'רש"י על בראשית'},
      );
    });
  });
}
