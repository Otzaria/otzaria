import 'dart:collection';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/cache/acronyms_cache.dart';
import 'package:otzaria/library/hidden/hidden_library_filter.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_listing.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/utils/find_match_utils.dart';
import 'package:otzaria/search/utils/scope_tree.dart';

/// בונה ספריית בדיקה: תנ״ך, משנה, ותחת "מדרש" יש "הלכה" ו"אגדה".
/// תחת "תנ״ך" יש שני ספרים ("בראשית", "שמות").
Library _buildLibrary() {
  Category mkCat(
    String title, {
    List<Category> children = const [],
    List<Book> books = const [],
  }) {
    final cat = Category(
      title: title,
      description: '',
      shortDescription: '',
      order: 10,
      subCategories: List<Category>.from(children),
      books: List<Book>.from(books),
      parent: null,
    );
    for (final child in cat.subCategories) {
      child.parent = cat;
    }
    return cat;
  }

  final tanach = mkCat(
    'תנ״ך',
    books: [
      TextBook(title: 'בראשית'),
      TextBook(title: 'שמות'),
    ],
  );
  final mishna = mkCat('משנה');
  final halacha = mkCat('הלכה');
  final aggada = mkCat('אגדה');
  final midrash = mkCat('מדרש', children: [halacha, aggada]);

  final library = Library(categories: [tanach, mishna, midrash]);
  for (final cat in library.subCategories) {
    cat.parent = library;
  }
  return library;
}

Category _mkCat(
  String title, {
  List<Category> children = const [],
  List<Book> books = const [],
}) {
  final cat = Category(
    title: title,
    description: '',
    shortDescription: '',
    order: 10,
    subCategories: List<Category>.from(children),
    books: List<Book>.from(books),
    parent: null,
  );
  for (final child in cat.subCategories) {
    child.parent = cat;
  }
  return cat;
}

Library _lib(List<Category> categories) {
  final library = Library(categories: categories);
  for (final cat in library.subCategories) {
    cat.parent = library;
  }
  return library;
}

String _resultKey(ScopeSearchResultItem r) =>
    '${r.facet}|${r.title}|${r.subtitle}|${r.isBook}|${r.score}|${r.lengthDelta}';

/// יותר מ-32 תוצאות שוות בכל מפתחות המיון: List.sort אינו יציב בהן, ולכן גם
/// סדרן תלוי בסדר הסריקה.
Library _tiedLibrary() => _lib([
  for (var i = 0; i < 40; i++)
    _mkCat(
      'תיקייה $i',
      books: [
        TextBook(
          title: 'פירוש',
          categoryPath: '/תיקייה $i',
          author: i.isEven ? 'רש"י' : 'רבי עקיבא',
        ),
        TextBook(title: 'פֵּירוּשׁ רש"י על התורה'),
      ],
    ),
  _mkCat(
    'תורה',
    books: [
      TextBook(title: 'בראשית', categoryPath: '/תנ״ך/תורה'),
      TextBook(title: 'ספר', author: 'פירושים'),
    ],
  ),
]);

/// חיפוש ראשון בעץ חדש — אין בו התאמות קודמות לצמצם מהן.
List<String> _freshSearch(String query) => ScopeTree.fromLibrary(
  _tiedLibrary(),
).search(query).map(_resultKey).toList();

class _CountingSelection extends SetBase<String> {
  final Set<String> _values;
  int iterations = 0;
  int lookups = 0;

  _CountingSelection(this._values);

  @override
  bool add(String value) => _values.add(value);

  @override
  bool contains(Object? element) {
    lookups++;
    return _values.contains(element);
  }

  @override
  Iterator<String> get iterator {
    iterations++;
    return _values.iterator;
  }

  @override
  int get length => _values.length;

  @override
  String? lookup(Object? element) => _values.lookup(element);

  @override
  bool remove(Object? value) => _values.remove(value);

  @override
  Set<String> toSet() => Set<String>.of(_values);
}

void main() {
  late ScopeTree tree;

  setUp(() {
    tree = ScopeTree.fromLibrary(_buildLibrary());
  });

  group('ScopeTree — מצב בחירה', () {
    test('isAllSelected מזהה את "/"', () {
      expect(tree.isAllSelected({'/'}), isTrue);
      expect(tree.isAllSelected({'/תנ״ך'}), isFalse);
      expect(tree.isAllSelected(<String>{}), isFalse);
    });

    test('categoryCheckState: נבחר ישירות / אב נבחר / צאצא חלקי', () {
      expect(tree.categoryCheckState('/תנ״ך', {'/'}), isTrue);
      expect(tree.categoryCheckState('/תנ״ך', {'/תנ״ך'}), isTrue);
      expect(tree.categoryCheckState('/מדרש/הלכה', {'/מדרש'}), isTrue);
      // אב עם צאצא נבחר בלבד → מצב חלקי (null)
      expect(tree.categoryCheckState('/מדרש', {'/מדרש/הלכה'}), isNull);
      expect(tree.categoryCheckState('/משנה', {'/תנ״ך'}), isFalse);
    });

    test('בדיקת כיסוי אינה סורקת אלפי בחירות שאינן אבות', () {
      final selection = _CountingSelection({
        for (var i = 0; i < 5000; i++) '/תיקייה$i',
        '/מדרש',
      });
      expect(tree.isFacetCovered('/מדרש/הלכה/ספר', selection), isTrue);
      expect(tree.isFacetCovered('/אחר/הלכה/ספר', selection), isFalse);
      expect(selection.iterations, 0);
      expect(selection.lookups, lessThan(12));
    });

    test('אינדקס אבות שומר על הסימון בלי לסרוק שוב את הבחירה', () {
      final selection = _CountingSelection({
        for (var i = 0; i < 5000; i++) '/תיקייה$i/מדף/ספר',
        '/מדרש/הלכה',
        '/מדרש/אגדה',
        '/תנ״ך',
      });
      final ancestors = ScopeTree.ancestorsOfSelectedFacets(selection);
      final iterationsAfterIndex = selection.iterations;

      final expected = <String, bool?>{
        '/מדרש': null,
        '/מדרש/הלכה': true,
        '/מדרשים': false,
        '/תנ״ך/תורה': true,
        '/תיקייה4999/מדף': null,
        '/תיקייה5000': false,
      };
      for (final entry in expected.entries) {
        expect(
          tree.categoryCheckState(
            entry.key,
            selection,
            selectedAncestors: ancestors,
          ),
          entry.value,
        );
      }
      expect(iterationsAfterIndex, 1);
      expect(selection.iterations, iterationsAfterIndex);
    });

    test('כיסוי נעצר בגבול מקטע ומשמר תחום שורש', () {
      expect(tree.isFacetCovered('/מדרשים/הלכה', {'/מדרש'}), isFalse);
      expect(tree.isFacetCovered('/מדרש', {'/מדרש/הלכה'}), isFalse);
      expect(tree.isFacetCovered('/', {'/'}), isTrue);
      expect(tree.isFacetCovered('/מדרש/הלכה', {'/'}), isTrue);
      expect(tree.categoryCheckState('/מדרשים', {'/מדרש'}), isFalse);
    });

    test('ביטול מבחירת שורש מסיר גם אב כפול בכל סדר הכנסה', () {
      for (final selected in [
        {'/מדרש', '/'},
        {'/', '/מדרש'},
      ]) {
        final actual = tree.deselectFacet('/מדרש/הלכה', selected);
        expect(actual.contains('/'), isFalse);
        expect(tree.isFacetCovered('/מדרש/הלכה', actual), isFalse);
        expect(tree.isFacetCovered('/מדרש/אגדה', actual), isTrue);
        expect(tree.isFacetCovered('/תנ״ך', actual), isTrue);
      }
    });

    test('ביטול קטגוריה שנבחרה גם לצד השורש אינו משאיר אותה מכוסה', () {
      for (final selected in [
        {'/מדרש', '/'},
        {'/', '/מדרש'},
      ]) {
        final actual = tree.deselectFacet('/מדרש', selected);
        expect(actual, {'/תנ״ך', '/משנה'});
        expect(tree.isFacetCovered('/מדרש', actual), isFalse);
        expect(tree.isFacetCovered('/מדרש/הלכה', actual), isFalse);
      }
    });

    test('ביטול ספר שנבחר גם לצד השורש משאיר את שאר הספרייה', () {
      final tree = ScopeTree.fromLibrary(
        _lib([
          _mkCat(
            'תנ״ך',
            books: [
              TextBook(title: 'בראשית', categoryPath: '/תנ״ך'),
              TextBook(title: 'שמות', categoryPath: '/תנ״ך'),
            ],
          ),
          _mkCat('מדרש'),
          _mkCat('משנה'),
        ]),
      );
      final first = tree.allBookNodes().singleWhere(
        (node) => node.title == 'בראשית',
      );
      final other = tree.allBookNodes().singleWhere(
        (node) => node.title == 'שמות',
      );
      for (final selected in [
        {first.facet, '/'},
        {'/', first.facet},
      ]) {
        final actual = tree.deselectFacet(first.facet, selected);
        expect(tree.isFacetCovered(first.facet, actual), isFalse);
        expect(tree.isFacetCovered(other.facet, actual), isTrue);
        expect(tree.isFacetCovered('/מדרש', actual), isTrue);
        expect(tree.isFacetCovered('/משנה', actual), isTrue);
      }
    });

    test('ביטול תחת אבות חופפים בוחר באב הקרוב ללא תלות בסדר', () {
      for (final selected in [
        {'/מדרש', '/מדרש/הלכה'},
        {'/מדרש/הלכה', '/מדרש'},
      ]) {
        final actual = tree.deselectFacet('/מדרש/הלכה/לאקיים', selected);
        expect(actual, {'/מדרש'});
      }
    });

    test('isFacetCovered: נבחר ישירות או תחת אב נבחר', () {
      expect(tree.isFacetCovered('/מדרש/הלכה', {'/'}), isTrue);
      expect(tree.isFacetCovered('/מדרש/הלכה', {'/מדרש'}), isTrue);
      expect(tree.isFacetCovered('/מדרש/הלכה', {'/מדרש/אגדה'}), isFalse);
    });
  });

  group('ScopeTree — בחירה/ביטול', () {
    test('בחירת כל הקטגוריות העליונות מתמצה ל-"/"', () {
      var selection = <String>{};
      selection = tree.selectFacet('/תנ״ך', selection);
      selection = tree.selectFacet('/משנה', selection);
      selection = tree.selectFacet('/מדרש', selection);
      expect(selection, equals({'/'}));
    });

    test(
      'ביטול סימון תת-קטגוריה לא בוחר את הקטגוריות העליונות האחרות (רגרסיה)',
      () {
        // "מדרש" מסומן; ביטול "הלכה" משאיר רק "אגדה" — בלי לקפוץ לתנ״ך/משנה.
        final selection = tree.deselectFacet('/מדרש/הלכה', {'/מדרש'});
        expect(selection, equals({'/מדרש/אגדה'}));
        expect(selection.contains('/תנ״ך'), isFalse);
        expect(selection.contains('/משנה'), isFalse);
      },
    );

    test('ביטול קטגוריה שנבחרה ישירות מסיר אותה', () {
      final selection = tree.deselectFacet('/תנ״ך', {'/תנ״ך', '/משנה'});
      expect(selection, equals({'/משנה'}));
    });

    test('selectFacets זהה לסימון כל פסק לא מכוסה בנפרד, אב לפני צאצא '
        '(#6944)', () {
      final facets = tree.nodesByFacet.keys.toList();
      const starts = [
        <String>{},
        {'/מדרש/הלכה'},
        {'/תנ״ך', '/מדרש/אגדה'},
        {'/'},
      ];
      for (final start in starts) {
        for (var mask = 0; mask < 1 << facets.length; mask++) {
          final picks = [
            for (var i = 0; i < facets.length; i++)
              if (mask & (1 << i) != 0) facets[i],
          ];
          var expected = Set.of(start);
          final parentsFirst = [...picks]
            ..sort((a, b) => a.length.compareTo(b.length));
          for (final facet in parentsFirst) {
            if (!tree.isFacetCovered(facet, expected)) {
              expected = tree.selectFacet(facet, expected);
            }
          }
          expect(
            tree.selectFacets(picks, Set.of(start)),
            equals(expected),
            reason: '$start + $picks',
          );
        }
      }
    });

    test('deselectFacets מנקה רק את הפסקים ואת צאצאיהם, והשאר נשאר מסומן '
        '(#6944, Nathaniel-260)', () {
      // ספרים עם נתיב קטגוריה, כמו באפליקציה: פסק הספר נמצא תחת התיקייה.
      final tree = ScopeTree.fromLibrary(
        _lib([
          _mkCat(
            'תנ״ך',
            books: [
              TextBook(title: 'בראשית', categoryPath: '/תנ״ך'),
              TextBook(title: 'שמות', categoryPath: '/תנ״ך'),
            ],
          ),
          _mkCat(
            'מדרש',
            children: [
              _mkCat(
                'הלכה',
                books: [TextBook(title: 'מכילתא', categoryPath: '/מדרש/הלכה')],
              ),
              _mkCat(
                'אגדה',
                books: [TextBook(title: 'רבה', categoryPath: '/מדרש/אגדה')],
              ),
            ],
          ),
        ]),
      );
      final facets = tree.nodesByFacet.keys.toList();
      final book = facets.firstWhere((facet) => facet.startsWith('/תנ״ך/'));
      final starts = [
        <String>{},
        {'/'},
        {'/תנ״ך'},
        {book, '/מדרש/הלכה'},
        {'/תנ״ך', '/מדרש/אגדה'},
      ];
      bool under(String facet, String pick) =>
          facet == pick || facet.startsWith('$pick/');
      for (final start in starts) {
        for (var mask = 0; mask < 1 << facets.length; mask++) {
          final picks = [
            for (var i = 0; i < facets.length; i++)
              if (mask & (1 << i) != 0) facets[i],
          ];
          final result = tree.deselectFacets(picks, Set.of(start));
          final reason = '$start - $picks → $result';
          for (final facet in facets) {
            expect(
              tree.isFacetCovered(facet, result),
              tree.isFacetCovered(facet, start) &&
                  !picks.any(
                    (pick) => under(facet, pick) || under(pick, facet),
                  ),
              reason: '$reason ($facet)',
            );
          }
          for (final facet in result) {
            expect(
              result.any((other) => other != facet && under(facet, other)),
              isFalse,
              reason: reason,
            );
          }
        }
      }
    });
  });

  group('ScopeTree — ספרים שהספרייה הגדירה כלא מוצגים (book.unlisted)', () {
    TextBook book(int id, String shelf, [BookListing? listing]) => TextBook(
      id: id,
      title: 'ספר $id',
      categoryPath: shelf,
      listing: listing ?? BookListing.listed,
    );

    const a = '/מדף/א', b = '/מדף/ב', gone = '/מדף/הגהות/id:7';

    // מדף: {א: 1,2 ולא מוצגים 3,4(רמה 2)}, {ב: 5 ולא מוצג 6}, {הגהות: 7 לא מוצג}
    ScopeTree build() {
      final shelf = _mkCat(
        'מדף',
        children: [
          _mkCat(
            'א',
            books: [
              book(1, a),
              book(2, a),
              book(3, a, BookListing.unlisted),
              book(4, a, BookListing.unlistedUnsearchable),
            ],
          ),
          _mkCat('ב', books: [book(5, b), book(6, b, BookListing.unlisted)]),
          _mkCat('הגהות', books: [book(7, '/מדף/הגהות', BookListing.unlisted)]),
        ],
      );
      final library = _lib([
        shelf,
        _mkCat('תוספת', books: [book(8, '/תוספת')]),
        _mkCat('נעלם', books: [book(9, '/נעלם', BookListing.unlisted)]),
      ]);
      return ScopeTree.fromLibrary(
        filterHiddenFromLibrary(library, const HiddenLibrarySelection()),
      );
    }

    test('"מדף חוץ מספר" אינו מאבד אותם, וסימון חוזר מאחד הכול', () {
      final tree = build();
      final split = tree.deselectFacet('$a/id:1', {'/מדף'});
      expect(split, {b, '$a/id:2', '$a/id:3', gone});
      expect(tree.deselectFacets(['$a/id:1'], {'/מדף'}), split);
      expect(tree.selectFacet('$a/id:1', {...split}), {'/מדף'});

      final all = tree.deselectFacet('$a/id:1', {'/'});
      expect(all, {...split, '/תוספת', '/נעלם/id:9'});
      expect(tree.deselectFacets(['$a/id:1'], {'/'}), all);
      expect(tree.selectFacet('$a/id:1', {...all}), {'/'});
    });

    test('הם נשארים גם כשלא נותר ספר מוצג מסומן בתת-המדף שלהם', () {
      final tree = build();
      for (final (from, rest) in [
        ('/מדף', <String>{}),
        ('/', {'/תוספת', '/נעלם/id:9'}),
      ]) {
        final single = tree.deselectFacet('$b/id:5', {from});
        expect(single, {a, '$b/id:6', gone, ...rest});
        expect(tree.deselectFacets(['$b/id:5'], {from}), single);
        expect(tree.selectFacet('$b/id:5', {...single}), {from});

        const both = ['$a/id:1', '$a/id:2'];
        final kept = {b, '$a/id:3', gone, ...rest};
        expect(tree.deselectFacets(both, {from}), kept);
        expect(both.fold({from}, (s, f) => tree.deselectFacet(f, s)), kept);
      }
    });

    // בחירה ריקה פירושה "כל הספרייה", ולכן ביטול של ספר לא ירחיב את ההיקף.
    test('ביטול הספר המוצג היחיד משאיר אותם לבדם, בשמם', () {
      final tree = build();
      const left = {'$b/id:6'};
      expect(tree.deselectFacet('$b/id:5', {b}), left);
      expect(tree.deselectFacets(['$b/id:5'], {b}), left);
      expect(ScopeTree.facetDisplayName(left.single, tree: tree), 'ספר 6');
      expect(tree.categoryCheckState(b, left), isNull);
      expect(
        tree.selectFacets(
          ['$a/id:1', '$a/id:2'],
          tree.deselectFacets(['$a/id:1', '$a/id:2'], {a}),
        ),
        {a},
      );
      expect(tree.deselectFacet(b, tree.selectFacet(b, {...left})), isEmpty);
    });

    test('ביטול של מדף מבטל אותם איתו', () {
      final tree = build();
      expect(tree.deselectFacet(b, {'/מדף'}), {a, gone});
      expect(tree.deselectFacets([b], {'/מדף'}), {a, gone});
      expect(tree.deselectFacet('$b/id:5', {a, gone, '$b/id:5'}), {a, gone});
      expect(tree.deselectFacet(b, {b}), isEmpty);
      const both = [a, '$b/id:5'];
      expect(tree.deselectFacets(both, {'/מדף'}), {'$b/id:6', gone});
      expect(
        both.fold({'/מדף'}, (s, f) => tree.deselectFacet(f, s)),
        {'$b/id:6', gone},
      );
    });

    test('סימון של ספר אינו מוסיף אותם, וביטולו מחזיר למצב הקודם', () {
      final tree = build();
      final picked = tree.selectFacet('$b/id:5', {'/תוספת'});
      expect(picked, {'/תוספת', '$b/id:5'});
      expect(tree.deselectFacet('$b/id:5', {...picked}), {'/תוספת'});
      final shelf = tree.selectFacets(['$a/id:1', '$a/id:2'], {});
      expect(shelf, {'$a/id:1', '$a/id:2'});
      expect(tree.categoryCheckState(a, shelf), isNull);
      expect(tree.selectFacet(a, {...shelf}), {a});
    });

    test('אינם מוצגים בעץ ובחיפוש שבו, ועוברים לעצים המצומצמים', () {
      final tree = build();
      expect(tree.nodesByFacet.keys, isNot(contains('$a/id:3')));
      expect(tree.allBookNodes().map((n) => n.book.id), [1, 2, 5, 8]);
      expect(tree.search(normalizeFindText('ספר 3')), isEmpty);
      expect(tree.singleBookOf(tree.nodesByFacet[b]!)!.book.id, 5);

      final covered = tree.coveredOnly({'id:1', 'id:2', 'id:3', 'id:7'});
      expect(
        covered.deselectFacet('$a/id:1', {'/'}),
        {'$a/id:2', '$a/id:3', gone},
      );
    });
  });

  group('ScopeTree — ספרים וחיפוש', () {
    test('allBookNodes מחזיר את כל צמתי הספרים', () {
      final books = tree.allBookNodes();
      final titles = books.map((b) => b.title).toSet();
      expect(titles, equals({'בראשית', 'שמות'}));
    });

    test('search מוצא קטגוריות וספרים לפי מחרוזת מנורמלת', () {
      final results = tree.search('בראשית');
      expect(results.any((r) => r.title == 'בראשית' && r.isBook), isTrue);

      final catResults = tree.search('מדרש');
      expect(catResults.any((r) => r.title == 'מדרש' && !r.isBook), isTrue);
    });

    test('search על מחרוזת ריקה מחזיר רשימה ריקה', () {
      expect(tree.search(''), isEmpty);
    });

    test('שם חלופי מהקטלוג מוצא את הספר בהקלדה חלקית (#5502)', () {
      final cache = AcronymsCache.instance;
      addTearDown(cache.clear);
      final t = ScopeTree.fromLibrary(
        _lib([
          _mkCat(
            'ראשונים',
            books: [
              TextBook(
                id: 3560,
                title: 'רבנו בחיי',
                author: 'רבנו בחיי אבן חלאווה',
              ),
              TextBook(
                id: 3162,
                title: 'חובות הלבבות',
                author: 'רבינו בחיי אבן פקודה',
              ),
              TextBook(
                id: 3560,
                title: 'ספר מקטלוג חיצוני',
                externalLibraryId: 'other-catalog',
              ),
            ],
          ),
        ]),
      );

      expect(t.search('רבינו ב').map((result) => result.title), [
        'חובות הלבבות',
      ]);
      cache.setAcronymsForTesting({
        3560: ['רבינו בחיי'],
      });
      expect(t.search('רבינו בח').map((result) => result.title), [
        'חובות הלבבות',
        'רבנו בחיי',
      ]);
      expect(t.search('רבינו בחיי').map((result) => result.title), [
        'חובות הלבבות',
        'רבנו בחיי',
      ]);
    });

    test('הטקסט המנורמל של צומת מחושב פעם אחת ונשמר בין חיפושים', () {
      final t = ScopeTree.fromLibrary(
        _lib([
          _mkCat(
            'שו"ע',
            books: [TextBook(title: 'אֹרַח חַיִּים', author: "ר' יוסף קָארוֹ")],
          ),
        ]),
      );
      final node = t.nodesByFacet.values.firstWhere((n) => n.isBook);
      final title = node.normalizedTitle;
      final subtitle = node.normalizedSubtitle;
      // הנרמול חייב לשנות את הטקסט, אחרת identical מצליח גם בחישוב חוזר.
      expect(title, isNot(node.title));
      expect(subtitle, isNot(node.subtitle));
      t.search('אורח');
      t.search('קארו');
      expect(identical(node.normalizedTitle, title), isTrue);
      expect(identical(node.normalizedSubtitle, subtitle), isTrue);
    });

    test('search מחזיר תוצאות זהות לנרמול ישיר של הכותרות בכל קריאה', () {
      final t = ScopeTree.fromLibrary(
        _lib([
          _mkCat(
            'שו"ע',
            books: [
              TextBook(title: 'אורח־חיים', author: 'רבי יוסף קארו'),
              TextBook(title: 'אֹרַח חַיִּים', author: 'מחבר | אחר'),
              TextBook(title: 'יורה דעה'),
            ],
          ),
        ]),
      );
      for (final query in ['אורח', 'חיים', 'שוע', 'קארו', 'דעה', 'אחר']) {
        final expected = <String>{
          for (final node in t.nodesByFacet.values)
            if (normalizeFindText(node.title).contains(query) ||
                normalizeFindText(node.subtitle).contains(query))
              node.facet,
        };
        final actual = t.search(query).map((r) => r.facet).toSet();
        expect(actual, equals(expected), reason: query);
        expect(actual, isNotEmpty, reason: query);
      }
    });

    test('רצף הקלדה, מחיקה וקפיצה: ההתאמות לפי findNormalizedTextMatches, '
        'והתוצאות וסדרן כמו בחיפוש ראשון בעץ חדש', () {
      final t = ScopeTree.fromLibrary(_tiedLibrary());
      const queries = [
        'פ',
        'פי',
        'פיר',
        'פירו',
        'פירוש',
        'פירושי',
        'פיר',
        'פירוש ר',
        'רשי',
        'רשי ע',
        'רשי עק',
        'עקיבא',
        'תנך/ת',
        'תנך/תו',
        'ספ',
        'ספרז',
        'ספרזז',
        'ספר',
        'ש',
        'שי',
        'פירוש',
      ];
      for (final query in queries) {
        final results = t.search(query);
        expect(results.map((r) => r.facet).toSet(), {
          for (final node in t.nodesByFacet.values)
            if (findNormalizedTextMatches(
              normalizedQuery: query,
              normalizedPrimaryText: node.normalizedTitle,
              normalizedSecondaryText: node.normalizedSubtitle,
            ))
              node.facet,
        }, reason: query);
        expect(
          results.map(_resultKey).toList(),
          _freshSearch(query),
          reason: query,
        );
      }
    });

    test('שני תפריטים על אותו עץ מקלידים לסירוגין', () {
      final library = _tiedLibrary();
      final shared = ScopeTree.fromLibrary(library);
      expect(identical(ScopeTree.fromLibrary(library), shared), isTrue);
      const queries = ['פי', 'רש', 'פיר', 'רשי', 'פירו', 'רשי ע', 'פירוש'];
      for (final query in queries) {
        expect(
          shared.search(query).map(_resultKey).toList(),
          _freshSearch(query),
          reason: query,
        );
      }
    });
  });

  group('ScopeTree — סדר תיקיות ראשיות (כמו מסך הספרייה)', () {
    test('rootNodes ממויין לפי topCategoryOrder ולא לפי סדר ההכנסה', () {
      // הכנסה בסדר משנה→תנ״ך→מדרש; הצפי לפי הסדר הקטלוגי: תנ״ך, מדרש, משנה.
      final t = ScopeTree.fromLibrary(
        _lib([_mkCat('משנה'), _mkCat('תנ״ך'), _mkCat('מדרש')]),
      );
      expect(
        t.rootNodes.map((n) => n.title).toList(),
        equals(['תנ״ך', 'מדרש', 'משנה']),
      );
    });
  });

  group('ScopeTree — ספר מוביל לפני תתי-התיקיות (#6232)', () {
    const commentaryPath = '/חובות הלבבות/מפרשים';
    Library shelfLibrary({bool leads = true}) => _lib([
      _mkCat(
        'חובות הלבבות',
        children: [
          _mkCat(
            'מפרשים',
            books: [
              TextBook(id: 1, title: 'מרפא לנפש', categoryPath: commentaryPath),
              TextBook(id: 2, title: 'פתח השער', categoryPath: commentaryPath),
            ],
          ),
        ],
        books: [
          TextBook(title: 'ספר אחר', order: 1),
          TextBook(title: 'חובות הלבבות', order: 2, leadsShelf: leads),
        ],
      ),
    ]);

    List<String> childTitles(ScopeTree tree) =>
        tree.rootNodes.single.children.map((n) => n.title).toList();

    test('בנייה סינכרונית ואסינכרונית: המוביל, התיקיות, שאר הספרים', () async {
      const expected = ['חובות הלבבות', 'מפרשים', 'ספר אחר'];
      expect(childTitles(ScopeTree.fromLibrary(shelfLibrary())), expected);
      expect(
        childTitles(
          await ScopeTree.fromLibraryAsync(shelfLibrary(), batchSize: 1),
        ),
        expected,
      );
    });

    test('בלי ספר מוביל: תיקיות ואז ספרים, כמו קודם', () {
      expect(childTitles(ScopeTree.fromLibrary(shelfLibrary(leads: false))), [
        'מפרשים',
        'ספר אחר',
        'חובות הלבבות',
      ]);
    });

    for (final leads in [false, true]) {
      test('בחירת כל המפרשים מתאחדת לתיקייה (מוביל: $leads)', () {
        final tree = ScopeTree.fromLibrary(shelfLibrary(leads: leads));
        final commentary = tree.nodesByFacet[commentaryPath]!;
        var selection = <String>{};
        for (final book in commentary.children) {
          selection = tree.selectFacet(book.facet, selection);
        }
        expect(selection, {commentaryPath});
      });
    }
  });

  group('ScopeTree — ניווט אקורדיון וקיפול ילד-יחיד', () {
    late ScopeTree t;
    late String bookAFacet;

    setUp(() {
      // "יחיד" → "רק" → [ספר בודד]  (שרשרת ילד-יחיד שמסתיימת בספר)
      // "מרובה" → {"א"→[ספר א], "ב"→[ספר ב]}
      // "שרשרת" → "פנימי" → [x, y]  (שרשרת תת-תיקיה יחידה שמסתיימת ב-2 ספרים)
      final single = _mkCat(
        'יחיד',
        children: [
          _mkCat('רק', books: [TextBook(title: 'ספר בודד')]),
        ],
      );
      final many = _mkCat(
        'מרובה',
        children: [
          _mkCat('א', books: [TextBook(title: 'ספר א')]),
          _mkCat('ב', books: [TextBook(title: 'ספר ב')]),
        ],
      );
      final chain = _mkCat(
        'שרשרת',
        children: [
          _mkCat(
            'פנימי',
            books: [
              TextBook(title: 'x'),
              TextBook(title: 'y'),
            ],
          ),
        ],
      );
      t = ScopeTree.fromLibrary(_lib([single, many, chain]));
      bookAFacet = t.allBookNodes().firstWhere((b) => b.title == 'ספר א').facet;
    });

    ScopeNode top(String title) =>
        t.rootNodes.firstWhere((n) => n.title == title);

    test('singleBookOf מקפל שרשרת ילד-יחיד לספר בודד', () {
      final single = t.singleBookOf(top('יחיד'));
      expect(single, isNotNull);
      expect(single!.title, equals('ספר בודד'));
    });

    test('singleBookOf מחזיר null לתיקיה עם כמה ילדים', () {
      expect(t.singleBookOf(top('מרובה')), isNull);
      expect(t.singleBookOf(top('שרשרת')), isNull);
    });

    test('expandedChildren יורד בשרשרת תת-תיקיה-יחידה', () {
      final kids = t.expandedChildren(top('שרשרת'));
      expect(kids.map((n) => n.title).toList(), equals(['x', 'y']));
    });

    test('expandedChildren של תיקיה מרובה מחזיר את תתי-התיקיות', () {
      final kids = t.expandedChildren(top('מרובה'));
      expect(kids.map((n) => n.title).toList(), equals(['א', 'ב']));
    });

    test('visibleChildren מסנן לפי onlyBooks', () {
      final only = {bookAFacet};
      final roots = t.visibleChildren(null, onlyBooks: only);
      expect(roots.map((n) => n.title).toList(), equals(['מרובה']));

      final manyKids = t.visibleChildren(top('מרובה'), onlyBooks: only);
      expect(manyKids.map((n) => n.title).toList(), equals(['א']));
    });

    test('singleBookOf עם onlyBooks מקפל לפי הסינון', () {
      // תחת הסינון, ל"מרובה" יש רק את "א" עם "ספר א" → מתקפל לספר בודד.
      final single = t.singleBookOf(top('מרובה'), onlyBooks: {bookAFacet});
      expect(single?.title, equals('ספר א'));
    });
  });

  group('ScopeTree — מטמון חלש לפי זהות הספרייה', () {
    test('קריאה חוזרת על אותה ספרייה מחזירה את אותו מופע', () {
      final library = _buildLibrary();
      final first = ScopeTree.fromLibrary(library);
      final second = ScopeTree.fromLibrary(library);
      expect(identical(first, second), isTrue);
    });

    test('ספרייה אחרת בונה עץ חדש עם התוכן שלה', () {
      final first = ScopeTree.fromLibrary(_buildLibrary());
      final other = ScopeTree.fromLibrary(
        _lib([
          _mkCat('הלכה', books: [TextBook(title: 'שולחן ערוך')]),
        ]),
      );
      expect(identical(first, other), isFalse);
      expect(other.rootNodes.map((n) => n.title).toList(), equals(['הלכה']));
      expect(
        other.allBookNodes().map((b) => b.title).toList(),
        equals(['שולחן ערוך']),
      );
    });

    test('החלפת ספרייה ובחזרה אליה משתמשת שוב בעץ הנכון', () {
      final libraryA = _buildLibrary();
      final libraryB = _lib([
        _mkCat('קבלה', books: [TextBook(title: 'ספר הזהר')]),
      ]);

      final firstA = ScopeTree.fromLibrary(libraryA);
      ScopeTree.fromLibrary(libraryB);
      final secondA = ScopeTree.fromLibrary(libraryA);

      expect(identical(firstA, secondA), isTrue);
      expect(
        secondA.rootNodes.map((n) => n.title).toList(),
        equals(firstA.rootNodes.map((n) => n.title).toList()),
      );
      expect(
        secondA.allBookNodes().map((b) => b.facet).toSet(),
        equals(firstA.allBookNodes().map((b) => b.facet).toSet()),
      );
    });

    test('בנייה אסינכרונית מפנה את לולאת האירועים ושומרת את התוצאה', () async {
      final library = _lib([
        _mkCat(
          'הלכה',
          books: [
            TextBook(title: 'א'),
            TextBook(title: 'ב'),
            TextBook(title: 'ג'),
          ],
        ),
      ]);
      var completed = false;

      final future = ScopeTree.fromLibraryAsync(library, batchSize: 1).then((
        tree,
      ) {
        completed = true;
        return tree;
      });

      expect(completed, isFalse);
      final asyncTree = await future;
      expect(asyncTree.allBookNodes().length, 3);
      expect(identical(asyncTree, ScopeTree.fromLibrary(library)), isTrue);
    });
  });

  group('BookScopeNode — facet וכתובית מנתיב הקטגוריה', () {
    /// עוטף ספר בקטגוריה עם הנתיב הנתון, כפי שבונה אותה ספק הספרייה.
    Library libWithBook(Book book, String categoryTitle) => _lib([
      _mkCat(categoryTitle, books: [book]),
    ]);

    test('facet של ספר נבנה תחת נתיב הקטגוריה שלו', () {
      final node = ScopeTree.fromLibrary(
        libWithBook(
          TextBook(title: 'בראשית', id: 7, categoryPath: '/תנ״ך/תורה'),
          'תורה',
        ),
      ).allBookNodes().single;
      expect(node.facet, equals('/תנ״ך/תורה/id:7'));
    });

    test('הכתובית מציגה את נתיב הקטגוריה ואת המחבר', () {
      final node = ScopeTree.fromLibrary(
        libWithBook(
          TextBook(title: 'משנה תורה', author: 'הרמב״ם', categoryPath: '/הלכה'),
          'הלכה',
        ),
      ).allBookNodes().single;
      expect(node.subtitle, equals('הלכה • הרמב״ם'));
    });

    test('ספר בלי מחבר מציג את נתיב הקטגוריה בלבד', () {
      final node = ScopeTree.fromLibrary(
        libWithBook(
          TextBook(title: 'ילקוט שמעוני', categoryPath: '/מדרש/אגדה'),
          'אגדה',
        ),
      ).allBookNodes().single;
      expect(node.subtitle, equals('מדרש/אגדה'));
    });

    test('ספר בלי נתיב קטגוריה מציג את המחבר בלבד', () {
      final node = ScopeTree.fromLibrary(
        libWithBook(TextBook(title: 'ספר יתום', author: 'פלוני'), 'ריק'),
      ).allBookNodes().single;
      expect(node.subtitle, equals('פלוני'));
    });

    test('נתיב הקטגוריה נגזר מ-topics כשאין categoryPath', () {
      final node = ScopeTree.fromLibrary(
        libWithBook(
          TextBook(
            title: 'ברכות',
            topics: 'תלמוד בבלי, סדר זרעים',
            author: 'חז״ל',
          ),
          'סדר זרעים',
        ),
      ).allBookNodes().single;
      expect(node.subtitle, equals('תלמוד בבלי/סדר זרעים • חז״ל'));
      expect(node.facet, startsWith('/תלמוד בבלי/סדר זרעים/'));
    });
  });

  test('officialOnly משמיט ספרים אישיים ומצורפים וקטגוריות שהתרוקנו', () {
    Category cat(String title, List<Book> books) => Category(
      title: title,
      description: '',
      shortDescription: '',
      order: 10,
      subCategories: [],
      books: books,
      parent: null,
    );
    final library = Library(
      categories: [
        cat('תנ״ך', [
          TextBook(id: 1, title: 'בראשית'),
          TextBook(id: 2, title: 'שלי', source: BookSource.user),
        ]),
        cat('אישי', [TextBook(id: 3, title: 'עוד', source: BookSource.user)]),
        cat('מצורף', [
          TextBook(id: 4, title: 'זר', source: BookSource.attached('lib')),
        ]),
      ],
    );
    final tree = ScopeTree.fromLibrary(library).officialOnly();
    expect(tree.rootNodes.map((n) => n.title), ['תנ״ך']);
    expect(tree.allBookNodes().map((n) => n.title), ['בראשית']);
    expect(tree.nodesByFacet.keys, contains('/תנ״ך'));
    expect(tree.nodesByFacet.containsKey('/אישי'), isFalse);
    expect(
      identical(tree, ScopeTree.fromLibrary(library).officialOnly()),
      isTrue,
    );

    final noPersonal = ScopeTree.fromLibrary(library).withoutUserBooks();
    expect(noPersonal.rootNodes.map((n) => n.title), ['תנ״ך', 'מצורף']);
    expect(noPersonal.allBookNodes().map((n) => n.title), ['בראשית', 'זר']);
    expect(noPersonal.nodesByFacet.containsKey('/אישי'), isFalse);
  });

  test('coveredOnly משאיר רק ספרים עם וקטורים, מכל מקור (issue #1963)', () {
    Category cat(String title, List<Book> books) => Category(
      title: title,
      description: '',
      shortDescription: '',
      order: 10,
      subCategories: [],
      books: books,
      parent: null,
    );
    final library = Library(
      categories: [
        cat('תנ״ך', [
          TextBook(id: 1, title: 'בראשית'),
          TextBook(id: 2, title: 'שמות'),
        ]),
        cat('אישי', [TextBook(id: 3, title: 'עוד', source: BookSource.user)]),
      ],
    );
    final covered = {'id:1', 'uid:3'};
    final tree = ScopeTree.fromLibrary(library).coveredOnly(covered);
    expect(tree.allBookNodes().map((n) => n.title), ['בראשית', 'עוד']);
    expect(
      identical(tree, ScopeTree.fromLibrary(library).coveredOnly(covered)),
      isTrue,
    );
    expect(
      ScopeTree.fromLibrary(
        library,
      ).coveredOnly({'id:2'}).allBookNodes().map((n) => n.title),
      ['שמות'],
    );
  });
}
