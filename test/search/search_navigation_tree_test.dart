import 'dart:collection';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/search/view/search_navigation_tree.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria/widgets/navigation/nav_tree_collapse_all_button.dart';

void main() {
  Category makeCategory(
    String title, {
    List<Category> subCategories = const [],
    List<Book> books = const [],
  }) => Category(
    title: title,
    description: '',
    shortDescription: '',
    order: 1,
    subCategories: subCategories,
    books: books,
    parent: null,
  );

  /// מחבר את ההורים בעץ — [Category.path] נבנה מהשרשרת הזו.
  Library makeLibraryFrom(List<Category> topLevel) {
    final library = Library(categories: topLevel);
    void link(Category parent) {
      for (final sub in parent.subCategories) {
        sub.parent = parent;
        link(sub);
      }
    }

    for (final cat in topLevel) {
      cat.parent = library;
    }
    link(library);
    return library;
  }

  Library makeLibrary() => makeLibraryFrom([makeCategory('תנ"ך')]);

  /// ספר עם id — מפתח ה-facet שלו הוא `id:<id>`, ו-[categoryPath] קובע את
  /// הנתיב שרשימת הסינון השטוחה בונה ממנו את ה-facet.
  TextBook makeBook(int id, String title, String categoryPath) =>
      TextBook(id: id, title: title, categoryPath: categoryPath);

  Future<void> pumpTree(
    WidgetTester tester, {
    required Library library,
    Map<String, int> facetCounts = const {'/': 3, '/תנ"ך': 3},
    Set<String> selectedFacets = const {},
    Map<String, bool> expansion = const {},
    String filterQuery = '',
    bool isLoading = false,
    bool hasResults = true,
    void Function(String facet)? onSetFacet,
    void Function(String facet)? onToggleFacet,
    void Function(String path, bool isExpanded)? onToggleExpand,
    VoidCallback? onClearAll,
    List<SearchTreeExtraCategory> extraRootCategories = const [],
    bool extraCategoriesFirst = false,
    SettingsLanguage language = SettingsLanguage.hebrew,
    Iterable<String> scopeFacets = const [],
  }) {
    return tester.pumpWidget(
      MaterialApp(
        builder: (_, child) =>
            SettingsTextScope(language: language, child: child!),
        home: Scaffold(
          body: SizedBox(
            width: 320,
            height: 600,
            child: SearchNavigationTree(
              library: library,
              facetCounts: facetCounts,
              selectedFacets: selectedFacets,
              expansion: expansion,
              filterQuery: filterQuery,
              isLoading: isLoading,
              hasResults: hasResults,
              onSetFacet: onSetFacet ?? (_) {},
              onToggleFacet: onToggleFacet ?? (_) {},
              onToggleExpand: onToggleExpand ?? (_, _) {},
              onClearAll: onClearAll ?? () {},
              extraRootCategories: extraRootCategories,
              extraCategoriesFirst: extraCategoriesFirst,
              scopeFacets: scopeFacets,
            ),
          ),
        ),
      ),
    );
  }

  group('עץ הניווט — ספר מוביל לפני תתי-התיקיות (#6232)', () {
    for (final leads in [true, false]) {
      testWidgets('סדר השורות בתיקייה פתוחה (leads=$leads)', (tester) async {
        final library = makeLibraryFrom([
          makeCategory(
            'מחשבה',
            subCategories: [
              makeCategory(
                'מפרשים',
                books: [makeBook(31, 'מרפא לנפש', '/מחשבה/מפרשים')],
              ),
            ],
            books: [
              makeBook(11, 'ספר אחר', '/מחשבה')..order = 1,
              TextBook(
                id: 10,
                title: 'חובות הלבבות',
                categoryPath: '/מחשבה',
                order: 2,
                leadsShelf: leads,
              ),
            ],
          ),
        ]);
        await pumpTree(
          tester,
          library: library,
          facetCounts: const {
            '/': 3,
            '/מחשבה': 3,
            '/מחשבה/מפרשים': 1,
            '/מחשבה/id:10': 1,
            '/מחשבה/id:11': 1,
          },
          expansion: const {'/מחשבה': true},
        );
        final titles = [
          for (final tile in tester.widgetList<NavTreeTile>(
            find.byType(NavTreeTile),
          ))
            tile.title,
        ];
        final shown = titles
            .where((t) => {'חובות הלבבות', 'מפרשים', 'ספר אחר'}.contains(t))
            .toList();
        expect(
          shown,
          leads
              ? ['חובות הלבבות', 'מפרשים', 'ספר אחר']
              : ['מפרשים', 'ספר אחר', 'חובות הלבבות'],
        );
      });
    }
  });

  group('עץ הניווט — קטגוריות סינתטיות (ספק חיצוני)', () {
    SearchTreeExtraCategory extra({
      int count = 12,
      List<SearchTreeExtraBook> books = const [],
    }) => SearchTreeExtraCategory(
      title: 'עוד מהיברובוקס',
      facet: '/עוד מהיברובוקס',
      count: count,
      books: books,
    );

    const twoBooks = [
      SearchTreeExtraBook(
        title: 'שו"ת מהרש"ם',
        facet: '/עוד מהיברובוקס/#42',
        hits: 7,
      ),
      SearchTreeExtraBook(
        title: 'דרשות הר"ן',
        facet: '/עוד מהיברובוקס/#43',
        hits: 2,
      ),
    ];

    Finder chevron(String title) => find.descendant(
      of: find.ancestor(
        of: find.text(title),
        matching: find.byType(NavTreeTile),
      ),
      matching: find.byType(IconButton),
    );

    testWidgets('קטגוריה סינתטית מוצגת אחרי הקטגוריות ולחיצה בוחרת אותה', (
      tester,
    ) async {
      String? selected;
      await pumpTree(
        tester,
        library: makeLibrary(),
        extraRootCategories: [extra()],
        onSetFacet: (facet) => selected = facet,
      );

      expect(find.text('עוד מהיברובוקס'), findsOneWidget);
      expect(find.text('(12)'), findsOneWidget);
      // ברירת המחדל: הדלי אחרי קטגוריות הספרייה.
      expect(
        tester.getTopLeft(find.text('עוד מהיברובוקס')).dy,
        greaterThan(tester.getTopLeft(find.text('תנ"ך')).dy),
      );
      await tester.tap(find.text('עוד מהיברובוקס'));
      expect(selected, '/עוד מהיברובוקס');
    });

    testWidgets('extraCategoriesFirst מציב את הדלי לפני קטגוריות הספרייה', (
      tester,
    ) async {
      await pumpTree(
        tester,
        library: makeLibrary(),
        extraRootCategories: [extra()],
        extraCategoriesFirst: true,
      );

      expect(
        tester.getTopLeft(find.text('עוד מהיברובוקס')).dy,
        lessThan(tester.getTopLeft(find.text('תנ"ך')).dy),
      );
    });

    testWidgets('קטגוריה סינתטית בספירה 0 מוסתרת אלא אם היא נבחרה', (
      tester,
    ) async {
      await pumpTree(
        tester,
        library: makeLibrary(),
        extraRootCategories: [extra(count: 0)],
      );
      expect(find.text('עוד מהיברובוקס'), findsNothing);

      await pumpTree(
        tester,
        library: makeLibrary(),
        extraRootCategories: [extra(count: 0)],
        selectedFacets: {'/עוד מהיברובוקס'},
      );
      expect(find.text('עוד מהיברובוקס'), findsOneWidget);
    });

    testWidgets('בלי ספרים מהספק אין חץ הרחבה', (tester) async {
      await pumpTree(
        tester,
        library: makeLibrary(),
        extraRootCategories: [extra()],
        expansion: const {'/עוד מהיברובוקס': true},
      );

      expect(chevron('עוד מהיברובוקס'), findsNothing);
    });

    testWidgets('פתיחה מציגה את ספרי הספק עם מספר המופעים בכל אחד', (
      tester,
    ) async {
      await pumpTree(
        tester,
        library: makeLibrary(),
        extraRootCategories: [extra(books: twoBooks)],
        expansion: const {'/עוד מהיברובוקס': true},
      );

      expect(find.text('שו"ת מהרש"ם'), findsOneWidget);
      expect(find.text('דרשות הר"ן'), findsOneWidget);
      expect(find.text('(7)'), findsOneWidget);
      expect(find.text('(2)'), findsOneWidget);
    });

    testWidgets('סגורה כברירת מחדל, והחץ מדווח על מצבה', (tester) async {
      final toggles = <(String, bool)>[];
      await pumpTree(
        tester,
        library: makeLibrary(),
        extraRootCategories: [extra(books: twoBooks)],
        onToggleExpand: (path, isExpanded) => toggles.add((path, isExpanded)),
      );

      expect(find.text('שו"ת מהרש"ם'), findsNothing);
      await tester.tap(chevron('עוד מהיברובוקס'));
      await tester.pump();
      expect(toggles, [('/עוד מהיברובוקס', false)]);
    });

    testWidgets('לחיצה על ספר של הספק בוחרת את ה-facet שלו', (tester) async {
      String? selected;
      await pumpTree(
        tester,
        library: makeLibrary(),
        extraRootCategories: [extra(books: twoBooks)],
        expansion: const {'/עוד מהיברובוקס': true},
        onSetFacet: (facet) => selected = facet,
      );

      await tester.tap(find.text('שו"ת מהרש"ם'));
      await tester.pump();
      expect(selected, '/עוד מהיברובוקס/#42');
    });

    testWidgets('ספר נבחר פותח את הדלי אוטומטית, וכיווץ ידני גובר', (
      tester,
    ) async {
      await pumpTree(
        tester,
        library: makeLibrary(),
        extraRootCategories: [extra(books: twoBooks)],
        selectedFacets: {'/עוד מהיברובוקס/#42'},
      );
      expect(find.text('שו"ת מהרש"ם'), findsOneWidget);

      await pumpTree(
        tester,
        library: makeLibrary(),
        extraRootCategories: [extra(books: twoBooks)],
        selectedFacets: {'/עוד מהיברובוקס/#42'},
        expansion: const {'/עוד מהיברובוקס': false},
      );
      expect(find.text('שו"ת מהרש"ם'), findsNothing);
    });
  });

  group('עץ הניווט — התנהגות בסיסית', () {
    testWidgets('ללא סינון: כותרת השורש היא "ספריית אוצריא" והקטגוריה מוצגת', (
      tester,
    ) async {
      await pumpTree(tester, library: makeLibrary());

      expect(find.text('ספריית אוצריא'), findsOneWidget);
      expect(find.text('תנ"ך'), findsOneWidget);
      expect(find.text('נקה סינון'), findsNothing);
    });

    testWidgets(
      'סינון ממד: כותרת השורש מציגה את שם הממד במקום "ספריית אוצריא"',
      (tester) async {
        await pumpTree(
          tester,
          library: makeLibrary(),
          selectedFacets: {'/era/ראשונים'},
        );

        expect(find.text('ראשונים'), findsOneWidget);
        expect(find.text('ספריית אוצריא'), findsNothing);
        expect(find.text('נקה סינון'), findsOneWidget);
      },
    );

    testWidgets('לחיצה על "נקה סינון" בשורש מפעילה onClearAll', (tester) async {
      var cleared = false;
      await pumpTree(
        tester,
        library: makeLibrary(),
        selectedFacets: {'/era/ראשונים'},
        onClearAll: () => cleared = true,
      );

      await tester.tap(find.text('נקה סינון'));
      await tester.pump();
      expect(cleared, isTrue);
    });

    testWidgets('לחיצה על קטגוריה מפעילה onSetFacet עם הנתיב שלה', (
      tester,
    ) async {
      String? facet;
      await pumpTree(
        tester,
        library: makeLibrary(),
        onSetFacet: (f) => facet = f,
      );

      await tester.tap(find.text('תנ"ך'));
      await tester.pump();
      expect(facet, '/תנ"ך');
    });

    testWidgets('קטגוריה ללא תוצאות אינה מוצגת', (tester) async {
      await pumpTree(
        tester,
        library: makeLibraryFrom([makeCategory('תנ"ך'), makeCategory('משנה')]),
        facetCounts: const {'/': 3, '/תנ"ך': 3},
      );

      expect(find.text('תנ"ך'), findsOneWidget);
      expect(find.text('משנה'), findsNothing);
    });
  });

  group('רשימת הסינון השטוחה — רק ספרים עם תוצאות', () {
    Library libraryWithBooks() => makeLibraryFrom([
      makeCategory(
        'תנ"ך',
        books: [
          makeBook(1, 'ויקרא', '/תנ"ך'),
          makeBook(2, 'רש"י על ויקרא', '/תנ"ך'),
          makeBook(3, 'תהילים', '/תנ"ך'),
        ],
      ),
    ]);

    testWidgets('ספר תואם ללא תוצאות אינו מוצג ברשימה', (tester) async {
      await pumpTree(
        tester,
        library: libraryWithBooks(),
        // רק לרש"י על ויקרא יש תוצאות; ל"ויקרא" עצמו אין.
        facetCounts: const {'/': 4, '/תנ"ך': 4, '/תנ"ך/id:2': 4},
        filterQuery: 'ויקרא',
      );

      expect(find.text('רש"י על ויקרא'), findsOneWidget);
      expect(find.text('ויקרא'), findsNothing);
      expect(find.text('תהילים'), findsNothing);
    });

    testWidgets(
      'כשלאף ספר תואם אין תוצאות מוצגת ההודעה "לא נמצאו ספרים עם תוצאות"',
      (tester) async {
        await pumpTree(
          tester,
          library: libraryWithBooks(),
          facetCounts: const {'/': 4, '/תנ"ך': 4, '/תנ"ך/id:3': 4},
          filterQuery: 'ויקרא',
        );

        expect(find.text('לא נמצאו ספרים עם תוצאות'), findsOneWidget);
        expect(find.byType(NavTreeTile), findsNothing);
      },
    );

    testWidgets('אין התאמת שם כלל — אותה הודעה', (tester) async {
      await pumpTree(
        tester,
        library: libraryWithBooks(),
        facetCounts: const {'/': 4, '/תנ"ך': 4, '/תנ"ך/id:1': 4},
        filterQuery: 'זוהר',
      );

      expect(find.text('לא נמצאו ספרים עם תוצאות'), findsOneWidget);
    });

    testWidgets('לחיצה על ספר ברשימה מפעילה onSetFacet עם facet הספר', (
      tester,
    ) async {
      String? facet;
      await pumpTree(
        tester,
        library: libraryWithBooks(),
        facetCounts: const {'/': 4, '/תנ"ך': 4, '/תנ"ך/id:1': 4},
        filterQuery: 'ויקרא',
        onSetFacet: (f) => facet = f,
      );

      await tester.tap(find.text('ויקרא'));
      await tester.pump();
      expect(facet, '/תנ"ך/id:1');
    });

    testWidgets('הרשימה השמורה מתחלפת יחד עם הספרייה (perf)', (tester) async {
      Library withTitles(String first, String second) => makeLibraryFrom([
        makeCategory(
          'תנ"ך',
          books: [makeBook(1, first, '/תנ"ך'), makeBook(2, second, '/תנ"ך')],
        ),
      ]);
      final before = withTitles('ויקרא', 'במדבר');
      final after = withTitles('ויקרא רבה', 'ויקרא');

      for (final (library, expected) in [
        (before, ['ויקרא']),
        (after, ['ויקרא', 'ויקרא רבה']),
        (before, ['ויקרא']),
      ]) {
        await pumpTree(
          tester,
          library: library,
          facetCounts: const {'/תנ"ך/id:1': 1, '/תנ"ך/id:2': 1},
          filterQuery: 'ויקרא',
        );
        expect([
          for (final tile in tester.widgetList<NavTreeTile>(
            find.byType(NavTreeTile),
          ))
            tile.title,
        ], expected);
      }
    });

    testWidgets('סינון דליל ניגש רק למועמדים ושומר את סדר הקטלוג', (
      tester,
    ) async {
      const path = '/תנ"ך';
      final library = makeLibraryFrom([
        makeCategory(
          'תנ"ך',
          books: [
            makeBook(1, 'ספר ראשון', path)..order = 1,
            makeBook(2, 'ספר שני', path)..order = 2,
            for (var id = 3; id <= 2000; id++) makeBook(id, 'ספר $id', path),
          ],
        ),
        makeCategory('משנה', books: [makeBook(1, 'ספר משנה', path)]),
      ]);
      final counts = _CountingFacetCounts({
        '$path/id:2': -1,
        '$path/id:3': 0,
        '$path/id:1': 3,
        '/': 3,
      });
      List<String> shownTitles() => [
        for (final tile in tester.widgetList<NavTreeTile>(
          find.byType(NavTreeTile),
        ))
          tile.title,
      ];

      await pumpTree(
        tester,
        library: library,
        facetCounts: counts,
        filterQuery: 'ספר',
      );
      expect(shownTitles(), ['ספר ראשון', 'ספר שני', 'ספר משנה']);
      expect(counts.lookups, lessThan(32));

      counts['$path/id:1'] = 0;
      counts['$path/id:3'] = 3;
      counts.lookups = 0;
      await pumpTree(
        tester,
        library: library,
        facetCounts: counts,
        filterQuery: 'ספר',
      );
      expect(shownTitles(), ['ספר שני', 'ספר 3']);
      expect(counts.lookups, lessThan(32));
    });

    testWidgets(
      'סינון בשתי מילים אינו תלוי בסדר או במילת ביניים (#4464)',
      (tester) async {
        final library = makeLibraryFrom([
          makeCategory(
            'תנ"ך',
            books: [
              makeBook(1, 'רשב״א על ברכות', '/תנ"ך'),
              makeBook(2, 'רשב"א על שבת', '/תנ"ך'),
              makeBook(3, 'פירוש על ברכות', '/תנ"ך'),
            ],
          ),
        ]);
        const counts = {
          '/תנ"ך/id:1': 2,
          '/תנ"ך/id:2': 2,
          '/תנ"ך/id:3': 2,
        };
        for (final query in [
          'רשב"א ברכות',
          'ברכות רשב"א',
          'רשבא ברכות',
          'רשב"א על ברכות',
        ]) {
          await pumpTree(
            tester,
            library: library,
            facetCounts: counts,
            filterQuery: query,
          );
          expect(find.text('רשב״א על ברכות'), findsOneWidget, reason: query);
          expect(find.text('רשב"א על שבת'), findsNothing, reason: query);
          expect(find.text('פירוש על ברכות'), findsNothing, reason: query);
        }
      },
    );

    testWidgets('סינון רב־מילי מחייב כל מילה ומכבד ספירות תוצאות', (
      tester,
    ) async {
      final library = makeLibraryFrom([
        makeCategory(
          'תנ"ך',
          books: [
            makeBook(1, 'רשב״א על ברכות', '/תנ"ך'),
            makeBook(2, 'רשב"א על ברכות מבואר', '/תנ"ך'),
            makeBook(3, 'רשב"א על שבת', '/תנ"ך'),
          ],
        ),
      ]);
      const counts = {'/תנ"ך/id:1': 3, '/תנ"ך/id:3': 1};
      await pumpTree(
        tester,
        library: library,
        facetCounts: counts,
        filterQuery: 'ברכ רשב',
      );
      expect(find.text('רשב״א על ברכות'), findsOneWidget);
      // התאמת שם בלבד אינה מספיקה — אין תוצאות בספר.
      expect(find.text('רשב"א על ברכות מבואר'), findsNothing);
      expect(find.text('רשב"א על שבת'), findsNothing);

      await pumpTree(
        tester,
        library: library,
        facetCounts: counts,
        filterQuery: 'רשב"א בבא',
      );
      expect(find.text('לא נמצאו ספרים עם תוצאות'), findsOneWidget);
    });

    testWidgets('גרשיים בשאילתה מוצאים כותרת עם ״ (issue #2031)', (
      tester,
    ) async {
      await pumpTree(
        tester,
        library: makeLibraryFrom([
          makeCategory(
            'תנ"ך',
            books: [
              makeBook(1, 'רשב״א על ברכות', '/תנ"ך'),
              makeBook(2, 'רשב"א על בבא קמא', '/תנ"ך'),
            ],
          ),
        ]),
        facetCounts: const {
          '/': 4,
          '/תנ"ך': 4,
          '/תנ"ך/id:1': 2,
          '/תנ"ך/id:2': 2,
        },
        filterQuery: 'רשב"א',
      );

      expect(find.text('רשב״א על ברכות'), findsOneWidget);
      expect(find.text('רשב"א על בבא קמא'), findsOneWidget);
    });

    testWidgets('בטעינה ראשונית ללא תוצאות מוצג ספינר ולא ההודעה', (
      tester,
    ) async {
      await pumpTree(
        tester,
        library: libraryWithBooks(),
        facetCounts: const {},
        filterQuery: 'ויקרא',
        isLoading: true,
        hasResults: false,
      );

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('לא נמצאו ספרים עם תוצאות'), findsNothing);
    });

    testWidgets('הסינון זהה לנרמול הכותרת בכל הקשה (perf)', (tester) async {
      const alphabet = [
        'א',
        'ב',
        'ש',
        '"',
        '״',
        "'",
        '׳',
        '<',
        '>',
        ' ',
        '	',
        'A',
        'a',
      ];
      final random = Random(5);
      String randomText(int maxLength) => [
        for (var i = random.nextInt(maxLength) + 1; i > 0; i--)
          alphabet[random.nextInt(alphabet.length)],
      ].join();
      final books = [
        for (var id = 1; id <= 150; id++) makeBook(id, randomText(8), '/תנ"ך'),
      ];
      final library = makeLibraryFrom([makeCategory('תנ"ך', books: books)]);
      final counts = <String, int>{
        for (final book in books)
          FacetHelper.buildBookFacet(
            FacetHelper.resolveCategoryPath(book),
            book,
          ): book.id! % 5,
      };
      String oracle(String text) => normalizeBookTitle(text).toLowerCase();
      bool matchesQuery(String title, String query) {
        final haystack = oracle(title);
        final needle = oracle(query);
        if (haystack.contains(needle)) return true;
        final words = needle.trim().split(RegExp(r'\s+'));
        return words.length > 1 && words.every(haystack.contains);
      }

      for (var i = 0; i < 80; i++) {
        final query = randomText(3) + alphabet[random.nextInt(3)];
        final expected = [
          for (final book in books)
            if (book.id! % 5 != 0 && matchesQuery(book.title, query))
              book.title,
        ]..sort();
        // פעמיים: הראשונה ממלאת את המטמון והשנייה קוראת ממנו.
        for (var pass = 0; pass < 2; pass++) {
          await tester.pumpWidget(
            MaterialApp(
              // גובה שבו כל הספרים המסוננים נבנים, ולא רק הנראים במסך.
              home: OverflowBox(
                maxHeight: 100000,
                alignment: Alignment.topCenter,
                child: SearchNavigationTree(
                  library: library,
                  facetCounts: counts,
                  selectedFacets: const {},
                  expansion: const {},
                  filterQuery: query,
                  isLoading: false,
                  hasResults: true,
                  onSetFacet: (_) {},
                  onToggleFacet: (_) {},
                  onToggleExpand: (_, _) {},
                  onClearAll: () {},
                ),
              ),
            ),
          );
          final shown = [
            for (final tile in tester.widgetList<NavTreeTile>(
              find.byType(NavTreeTile),
            ))
              tile.title,
          ]..sort();
          expect(shown, expected, reason: 'query "$query" pass $pass');
        }
      }
    });
  });

  testWidgets('עדכון ספירות וסינון חולקים את סדר הקטלוג', (tester) async {
    const categoryPath = '/תנ"ך';
    final books = List.generate(
      192,
      (i) => _OrderCountingBook(i + 1, 'ספר ${i + 1}', 192 - i, categoryPath),
    );
    final library = makeLibraryFrom([
      makeCategory(
        'תנ"ך',
        books: [...books, makeBook(192, 'כפול', categoryPath)],
      ),
    ]);
    int orderReads() => books.fold(0, (total, book) => total + book.orderReads);

    for (var count = 1; count <= 10; count++) {
      final readsBefore = orderReads();
      await pumpTree(
        tester,
        library: library,
        expansion: const {categoryPath: true},
        facetCounts: {
          '/': count,
          categoryPath: count,
          '$categoryPath/id:192': count,
        },
      );
      expect(find.text('ספר 192'), findsOneWidget);
      expect(find.text('כפול'), findsNothing);
      expect(find.text('($count)'), findsWidgets);
      if (count == 1) {
        expect(orderReads(), greaterThan(readsBefore));
      } else {
        expect(orderReads(), readsBefore);
      }
    }

    final readsBeforeFilter = orderReads();
    await pumpTree(
      tester,
      library: library,
      filterQuery: 'ספר 192',
      facetCounts: const {'$categoryPath/id:192': 3},
    );
    expect(find.text('ספר 192'), findsOneWidget);
    expect(orderReads(), readsBeforeFilter);

    final replacement = makeLibraryFrom([
      makeCategory('תנ"ך', books: [makeBook(192, 'מהדורה אחרת', categoryPath)]),
    ]);
    await pumpTree(
      tester,
      library: replacement,
      expansion: const {categoryPath: true},
      facetCounts: const {'/': 1, categoryPath: 1, '$categoryPath/id:192': 1},
    );
    expect(find.text('מהדורה אחרת'), findsOneWidget);
    expect(find.text('ספר 192'), findsNothing);
  });

  group('הסינון הפעיל חייב להישאר גלוי בעץ', () {
    Library nestedLibrary() => makeLibraryFrom([
      makeCategory(
        'תנ"ך',
        subCategories: [
          makeCategory(
            'כתובים',
            books: [makeBook(7, 'תהילים', '/תנ"ך/כתובים')],
          ),
        ],
      ),
      makeCategory('משנה'),
    ]);

    const nestedCounts = {
      '/': 5,
      '/תנ"ך': 5,
      '/תנ"ך/כתובים': 5,
      '/תנ"ך/כתובים/id:7': 5,
      '/משנה': 2,
    };

    testWidgets('ללא בחירה הענפים סגורים — הספר הפנימי אינו מוצג', (
      tester,
    ) async {
      await pumpTree(
        tester,
        library: nestedLibrary(),
        facetCounts: nestedCounts,
      );

      expect(find.text('תנ"ך'), findsOneWidget);
      expect(find.text('כתובים'), findsNothing);
      expect(find.text('תהילים'), findsNothing);
    });

    testWidgets('בחירת ספר פותחת אוטומטית את ענף האבות עד אליו', (
      tester,
    ) async {
      await pumpTree(
        tester,
        library: nestedLibrary(),
        facetCounts: nestedCounts,
        selectedFacets: {'/תנ"ך/כתובים/id:7'},
      );

      expect(find.text('תנ"ך'), findsOneWidget);
      expect(find.text('כתובים'), findsOneWidget);
      expect(find.text('תהילים'), findsOneWidget);
      // ענף שאינו בדרך אל הבחירה נשאר סגור.
      expect(find.text('משנה'), findsOneWidget);
    });

    testWidgets('פתיחת ענפים עוקבת אחרי נתיב הבחירה באותו אוסף בחירות', (
      tester,
    ) async {
      final library = makeLibraryFrom([
        makeCategory(
          'תורה',
          subCategories: [
            makeCategory(
              'פירוש',
              books: [makeBook(7, 'ספר ראשון', '/תורה/פירוש')],
            ),
            makeCategory(
              'פירושים',
              books: [makeBook(8, 'ספר שני', '/תורה/פירושים')],
            ),
          ],
        ),
      ]);
      final selected = {
        for (var i = 0; i < 2000; i++) '/ארכיון/ענף$i/id:$i',
        '/תורה/פירושים/id:8',
      };
      const counts = {
        '/': 2,
        '/תורה': 2,
        '/תורה/פירוש': 1,
        '/תורה/פירוש/id:7': 1,
        '/תורה/פירושים': 1,
        '/תורה/פירושים/id:8': 1,
      };
      await pumpTree(
        tester,
        library: library,
        facetCounts: counts,
        selectedFacets: selected,
      );
      expect(find.text('ספר ראשון'), findsNothing);
      expect(find.text('ספר שני'), findsOneWidget);

      selected
        ..remove('/תורה/פירושים/id:8')
        ..add('/תורה/פירוש/id:7');
      await pumpTree(
        tester,
        library: library,
        facetCounts: counts,
        selectedFacets: selected,
      );
      expect(find.text('ספר ראשון'), findsOneWidget);
      expect(find.text('ספר שני'), findsNothing);
    });

    testWidgets('כיווץ ידני גובר על הפתיחה האוטומטית', (tester) async {
      await pumpTree(
        tester,
        library: nestedLibrary(),
        facetCounts: nestedCounts,
        selectedFacets: {'/תנ"ך/כתובים/id:7'},
        expansion: const {'/תנ"ך': false},
      );

      expect(find.text('כתובים'), findsNothing);
      expect(find.text('תהילים'), findsNothing);
    });

    testWidgets(
      'לחיצה על החץ בענף שנפתח אוטומטית מדווחת isExpanded=true (ולכן מכווצת)',
      (tester) async {
        final toggles = <(String, bool)>[];
        await pumpTree(
          tester,
          library: nestedLibrary(),
          facetCounts: nestedCounts,
          selectedFacets: {'/תנ"ך/כתובים/id:7'},
          onToggleExpand: (path, isExpanded) => toggles.add((path, isExpanded)),
        );

        final chevron = find.descendant(
          of: find.ancestor(
            of: find.text('תנ"ך'),
            matching: find.byType(NavTreeTile),
          ),
          matching: find.byType(IconButton),
        );
        await tester.tap(chevron);
        await tester.pump();

        expect(toggles, [('/תנ"ך', true)]);
      },
    );

    testWidgets('החץ בענף סגור מדווח isExpanded=false', (tester) async {
      final toggles = <(String, bool)>[];
      await pumpTree(
        tester,
        library: nestedLibrary(),
        facetCounts: nestedCounts,
        onToggleExpand: (path, isExpanded) => toggles.add((path, isExpanded)),
      );

      final chevron = find.descendant(
        of: find.ancestor(
          of: find.text('תנ"ך'),
          matching: find.byType(NavTreeTile),
        ),
        matching: find.byType(IconButton),
      );
      await tester.tap(chevron);
      await tester.pump();

      // לתנ"ך ילד גלוי יחיד (כתובים) — הפתיחה ממשיכה אליו.
      expect(toggles, [('/תנ"ך', false), ('/תנ"ך/כתובים', false)]);
    });

    testWidgets('פתיחה בשרשרת נעצרת ברמה שבה התוצאות מתפצלות', (tester) async {
      final toggles = <(String, bool)>[];
      await pumpTree(
        tester,
        library: makeLibraryFrom([
          makeCategory(
            'תנ"ך',
            subCategories: [
              makeCategory(
                'כתובים',
                subCategories: [
                  makeCategory(
                    'חמש מגילות',
                    books: [makeBook(8, 'רות', '/תנ"ך/כתובים/חמש מגילות')],
                  ),
                ],
                books: [makeBook(7, 'תהילים', '/תנ"ך/כתובים')],
              ),
            ],
          ),
        ]),
        facetCounts: const {
          '/': 5,
          '/תנ"ך': 5,
          '/תנ"ך/כתובים': 5,
          '/תנ"ך/כתובים/id:7': 3,
          '/תנ"ך/כתובים/חמש מגילות': 2,
          '/תנ"ך/כתובים/חמש מגילות/id:8': 2,
        },
        onToggleExpand: (path, isExpanded) => toggles.add((path, isExpanded)),
      );

      final chevron = find.descendant(
        of: find.ancestor(
          of: find.text('תנ"ך'),
          matching: find.byType(NavTreeTile),
        ),
        matching: find.byType(IconButton),
      );
      await tester.tap(chevron);
      await tester.pump();

      // בכתובים יש גם ספר וגם תת-קטגוריה — לא ממשיכים ל"חמש מגילות".
      expect(toggles, [('/תנ"ך', false), ('/תנ"ך/כתובים', false)]);
    });

    testWidgets('ספר נבחר שספירתו 0 עדיין מוצג יחד עם ענף האבות שלו', (
      tester,
    ) async {
      await pumpTree(
        tester,
        library: nestedLibrary(),
        // הבחירה כבר לא מחזירה תוצאות — ובכל זאת חייבת להיראות בעץ.
        facetCounts: const {'/': 2, '/משנה': 2},
        selectedFacets: {'/תנ"ך/כתובים/id:7'},
      );

      expect(find.text('תנ"ך'), findsOneWidget);
      expect(find.text('כתובים'), findsOneWidget);
      expect(find.text('תהילים'), findsOneWidget);
    });

    testWidgets('קטגוריה נבחרת שספירתה 0 עדיין מוצגת', (tester) async {
      await pumpTree(
        tester,
        library: nestedLibrary(),
        facetCounts: const {'/': 2, '/משנה': 2},
        selectedFacets: {'/תנ"ך'},
      );

      expect(find.text('תנ"ך'), findsOneWidget);
    });

    Library ketuvimLibrary() => makeLibraryFrom([
      makeCategory(
        'תנ"ך',
        subCategories: [
          makeCategory(
            'כתובים',
            books: [
              makeBook(7, 'תהילים', '/תנ"ך/כתובים'),
              makeBook(8, 'משלי', '/תנ"ך/כתובים'),
              makeBook(9, 'איוב', '/תנ"ך/כתובים'),
            ],
          ),
        ],
      ),
      makeCategory('משנה'),
    ]);

    const ketuvimCounts = {
      '/': 5,
      '/תנ"ך': 5,
      '/תנ"ך/כתובים': 5,
      '/תנ"ך/כתובים/id:7': 5,
    };

    testWidgets('היקף מ-@ אינו מציג ספרים וקטגוריות בספירה 0 (issue #3690)', (
      tester,
    ) async {
      const scope = {'/תנ"ך/כתובים/id:7', '/תנ"ך/כתובים/id:8', '/משנה'};
      await pumpTree(
        tester,
        library: ketuvimLibrary(),
        facetCounts: ketuvimCounts,
        selectedFacets: scope,
        scopeFacets: scope,
      );

      expect(find.text('תהילים'), findsOneWidget);
      expect(find.text('משלי'), findsNothing);
      expect(find.text('משנה'), findsNothing);
    });

    testWidgets('היקף גדול אינו מצמיד ספרים בספירה אפס', (tester) async {
      final scope = {
        for (var i = 0; i < 2000; i++) '/ארכיון/ענף$i/id:$i',
        '/תנ"ך/כתובים/id:7',
        '/תנ"ך/כתובים/id:8',
        '/משנה',
      };
      await pumpTree(
        tester,
        library: ketuvimLibrary(),
        facetCounts: ketuvimCounts,
        selectedFacets: scope,
        scopeFacets: scope,
      );

      expect(find.text('תהילים'), findsOneWidget);
      expect(find.text('משלי'), findsNothing);
      expect(find.text('משנה'), findsNothing);
    });

    testWidgets('ספר שנבחר בתוך היקף מ-@ נשאר גלוי בספירה 0', (tester) async {
      await pumpTree(
        tester,
        library: ketuvimLibrary(),
        facetCounts: ketuvimCounts,
        selectedFacets: {'/תנ"ך/כתובים/id:8'},
        scopeFacets: const {'/תנ"ך/כתובים/id:7', '/תנ"ך/כתובים/id:8'},
      );

      expect(find.text('משלי'), findsOneWidget);
    });

    const ketuvimScope = {
      '/תנ"ך/כתובים/id:7',
      '/תנ"ך/כתובים/id:8',
      '/תנ"ך/כתובים/id:9',
      '/משנה',
    };

    testWidgets('לחיצה על תיקייה בהיקף מ-@ אינה מציגה ספרים בספירה 0', (
      tester,
    ) async {
      // SetFacet על תיקייה מחזיר את ספרי ההיקף שבה, לא את התיקייה עצמה.
      await pumpTree(
        tester,
        library: ketuvimLibrary(),
        facetCounts: ketuvimCounts,
        selectedFacets: {'/תנ"ך/כתובים/id:7', '/תנ"ך/כתובים/id:9'},
        scopeFacets: ketuvimScope,
      );

      expect(find.text('תהילים'), findsOneWidget);
      expect(find.text('איוב'), findsNothing);
      expect(find.text('משלי'), findsNothing);
    });

    testWidgets('ביטול ספר מהיקף מ-@ ב-Ctrl אינו מציג ספרים בספירה 0', (
      tester,
    ) async {
      await pumpTree(
        tester,
        library: ketuvimLibrary(),
        facetCounts: ketuvimCounts,
        selectedFacets: {
          '/תנ"ך/כתובים/id:7',
          '/תנ"ך/כתובים/id:8',
          '/משנה',
        },
        scopeFacets: ketuvimScope,
      );

      expect(find.text('תהילים'), findsOneWidget);
      expect(find.text('משלי'), findsNothing);
      expect(find.text('משנה'), findsNothing);
    });

    for (final (isMac, modifier, toggles) in const [
      (false, LogicalKeyboardKey.controlLeft, true),
      (false, LogicalKeyboardKey.metaLeft, false),
      (true, LogicalKeyboardKey.metaLeft, true),
    ]) {
      testWidgets(
        'לחיצה עם ${modifier.debugName} (Mac=$isMac): בחירה מרובה=$toggles',
        (tester) async {
          ShortcutHelper.isMacForTesting = isMac;
          addTearDown(() => ShortcutHelper.isMacForTesting = null);
          final set = <String>[];
          final toggled = <String>[];
          await pumpTree(
            tester,
            library: nestedLibrary(),
            facetCounts: const {'/': 2, '/משנה': 2},
            onSetFacet: set.add,
            onToggleFacet: toggled.add,
          );

          await tester.sendKeyDownEvent(modifier);
          await tester.tap(find.text('משנה'));
          await tester.sendKeyUpEvent(modifier);
          await tester.pumpAndSettle();

          expect(toggled, toggles ? ['/משנה'] : isEmpty);
          expect(set, toggles ? isEmpty : ['/משנה']);
        },
      );
    }

    testWidgets('בחירת ספר מציגה "נקה סינון" בכותרת השורש', (tester) async {
      await pumpTree(
        tester,
        library: nestedLibrary(),
        facetCounts: nestedCounts,
        selectedFacets: {'/תנ"ך/כתובים/id:7'},
      );

      expect(find.text('נקה סינון'), findsOneWidget);
    });

    // #3103 (q12 Q4): כמו בתוכן העניינים. כשהכל מכווץ הכפתור הוא "הרחב הכל",
    // וכשמשהו פתוח הוא "כווץ הכל".
    testWidgets('כשאין ענף פתוח הכפתור הוא "הרחב הכל"', (tester) async {
      await pumpTree(
        tester,
        library: nestedLibrary(),
        facetCounts: nestedCounts,
      );

      expect(find.byType(NavTreeCollapseAllButton), findsOneWidget);
      expect(find.byTooltip('הרחב הכל'), findsOneWidget);
      expect(find.byTooltip('כווץ הכל'), findsNothing);
    });

    testWidgets('כשאין ענף שאפשר לפתוח אין כפתור', (tester) async {
      await pumpTree(
        tester,
        library: nestedLibrary(),
        facetCounts: const {'/': 2, '/משנה': 2},
      );

      expect(find.text('משנה'), findsOneWidget);
      expect(find.byType(NavTreeCollapseAllButton), findsNothing);
    });

    for (final (language, expanded, tooltip) in [
      (SettingsLanguage.hebrew, true, 'כווץ הכל'),
      (SettingsLanguage.english, true, 'Collapse all'),
      (SettingsLanguage.hebrew, false, 'הרחב הכל'),
      (SettingsLanguage.english, false, 'Expand all'),
    ]) {
      testWidgets(
        'תיאור הכפתור בשפת הממשק: ${language.code}, ${expanded ? 'פתוח' : 'מכווץ'}',
        (tester) async {
          await pumpTree(
            tester,
            library: nestedLibrary(),
            facetCounts: nestedCounts,
            expansion: {'/תנ"ך': expanded},
            language: language,
          );

          expect(find.byTooltip(tooltip), findsOneWidget);
        },
      );
    }

    testWidgets('"הרחב הכל" פותח כל ענף, גם ענפים מתחת להורה סגור', (
      tester,
    ) async {
      final toggles = <(String, bool)>[];
      await pumpTree(
        tester,
        library: nestedLibrary(),
        facetCounts: nestedCounts,
        onToggleExpand: (path, isExpanded) => toggles.add((path, isExpanded)),
      );

      await tester.tap(find.byTooltip('הרחב הכל'));
      await tester.pump();

      // משנה בלי ילדים, ולכן אין לה מה לפתוח.
      expect(toggles.toSet(), {('/תנ"ך', false), ('/תנ"ך/כתובים', false)});
    });

    testWidgets('"כווץ הכל" סוגר גם ענפים שנפתחו אוטומטית וגם מוסתרים', (
      tester,
    ) async {
      final toggles = <(String, bool)>[];
      await pumpTree(
        tester,
        library: nestedLibrary(),
        facetCounts: nestedCounts,
        selectedFacets: {'/תנ"ך/כתובים/id:7'},
        expansion: const {'/משנה': true},
        onToggleExpand: (path, isExpanded) => toggles.add((path, isExpanded)),
      );

      await tester.tap(find.byTooltip('כווץ הכל'));
      await tester.pump();

      expect(toggles.toSet(), {
        ('/תנ"ך', true),
        ('/תנ"ך/כתובים', true),
        ('/משנה', true),
      });
    });

    // #3103: כמו בעץ האמיתי (FullTextFacetFiltering), מפת הפתיחה נשמרת מעל
    // העץ ומתעדכנת ב־onToggleExpand. הכפתור הולך לפי מצב העץ אחרי כל שינוי.
    Future<void> pumpLiveTree(
      WidgetTester tester, {
      Set<String> selectedFacets = const {},
    }) {
      final expansion = <String, bool>{};
      final library = nestedLibrary();
      return tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => SettingsTextScope(
            language: SettingsLanguage.hebrew,
            child: child!,
          ),
          home: Scaffold(
            body: SizedBox(
              width: 320,
              height: 600,
              child: StatefulBuilder(
                builder: (context, setState) => SearchNavigationTree(
                  library: library,
                  facetCounts: nestedCounts,
                  selectedFacets: selectedFacets,
                  expansion: expansion,
                  filterQuery: '',
                  isLoading: false,
                  hasResults: true,
                  onSetFacet: (_) {},
                  onToggleFacet: (_) {},
                  onToggleExpand: (path, isExpanded) =>
                      setState(() => expansion[path] = !isExpanded),
                  onClearAll: () {},
                ),
              ),
            ),
          ),
        ),
      );
    }

    Future<void> tapChevron(WidgetTester tester, String title) async {
      await tester.tap(
        find.descendant(
          of: find.ancestor(
            of: find.text(title),
            matching: find.byType(NavTreeTile),
          ),
          matching: find.byType(IconButton),
        ),
      );
      await tester.pumpAndSettle();
    }

    void expectButton(String tooltip) {
      const other = {'כווץ הכל': 'הרחב הכל', 'הרחב הכל': 'כווץ הכל'};
      expect(find.byTooltip(tooltip), findsOneWidget);
      expect(find.byTooltip(other[tooltip]!), findsNothing);
      expect(
        find.byIcon(
          tooltip == 'כווץ הכל'
              ? NavTreeCollapseAllButton.collapseIcon
              : NavTreeCollapseAllButton.expandIcon,
        ),
        findsOneWidget,
      );
    }

    testWidgets('פתיחה ידנית: "כווץ הכל"; סגירה ידנית: שוב "הרחב הכל"', (
      tester,
    ) async {
      await pumpLiveTree(tester);
      expectButton('הרחב הכל');

      await tapChevron(tester, 'תנ"ך');
      expect(find.text('תהילים'), findsOneWidget);
      expectButton('כווץ הכל');

      await tapChevron(tester, 'תנ"ך');
      expect(find.text('כתובים'), findsNothing);
      expectButton('הרחב הכל');
    });

    testWidgets('נפתח עם ענף הבחירה פתוח: "כווץ הכל"; סגירתו: "הרחב הכל"', (
      tester,
    ) async {
      await pumpLiveTree(tester, selectedFacets: {'/תנ"ך/כתובים/id:7'});
      expect(find.text('תהילים'), findsOneWidget);
      expectButton('כווץ הכל');

      await tapChevron(tester, 'תנ"ך');
      expect(find.text('כתובים'), findsNothing);
      expectButton('הרחב הכל');

      await tester.tap(find.byTooltip('הרחב הכל'));
      await tester.pumpAndSettle();
      expect(find.text('תהילים'), findsOneWidget);
      expectButton('כווץ הכל');

      await tester.tap(find.byTooltip('כווץ הכל'));
      await tester.pumpAndSettle();
      expect(find.text('כתובים'), findsNothing);
      expectButton('הרחב הכל');
    });
  });

  group('קטגוריה עם ספירה חיצונית בלבד — בלי חץ הרחבה', () {
    // ספירת היברובוקס יכולה לשבת על קטגוריה שאין תחתיה שום שורה נראית
    // (הענף העמוק לא בקטלוג, או שהספר אינו ספר ספרייה). חץ שנפתח לריק
    // מבלבל — לכן הוא מוצג רק כשיש ילד נראה; הלחיצה על השורה מסננת.
    Library twoBranchLibrary() => makeLibraryFrom([
      makeCategory(
        'תלמוד ירושלמי',
        subCategories: [makeCategory('סדר זרעים')],
      ),
      makeCategory(
        'תנ"ך',
        subCategories: [makeCategory('כתובים')],
      ),
    ]);

    Finder chevronOf(String title) => find.descendant(
      of: find.ancestor(
        of: find.text(title),
        matching: find.byType(NavTreeTile),
      ),
      matching: find.byType(IconButton),
    );

    testWidgets('ספירה על הקטגוריה בלבד — אין חץ; עם ילד בעל ספירה — יש', (
      tester,
    ) async {
      await pumpTree(
        tester,
        library: twoBranchLibrary(),
        facetCounts: const {
          '/': 3,
          // רק האב קיבל ספירה (הזרקת ספק חיצוני) — תת-הקטגוריה בספירה 0.
          '/תלמוד ירושלמי': 1,
          // ענף רגיל: גם הילד נספר.
          '/תנ"ך': 2,
          '/תנ"ך/כתובים': 2,
        },
      );

      expect(chevronOf('תלמוד ירושלמי'), findsNothing);
      expect(chevronOf('תנ"ך'), findsOneWidget);
    });

    testWidgets('קטגוריה בלי חץ אינה נפתחת גם כשהיא מסומנת כפתוחה', (
      tester,
    ) async {
      await pumpTree(
        tester,
        library: twoBranchLibrary(),
        facetCounts: const {'/': 1, '/תלמוד ירושלמי': 1},
        expansion: const {'/תלמוד ירושלמי': true},
      );

      expect(find.text('סדר זרעים'), findsNothing);
    });
  });
  // #6821: בעץ תוצאות החיפוש ספר שבתת-תיקייה זז הרבה הצידה ושמו נחתך.
  // ההזחה לכל רמה בעץ החיפוש צריכה להיות קטנה מזו של שאר עצי הניווט.
  testWidgets('ספר בתת-תיקייה מוזח פחות מהזחת עצי הניווט הרגילה (#6821)', (
    tester,
  ) async {
    final library = makeLibraryFrom([
      makeCategory(
        'תנ"ך',
        subCategories: [
          makeCategory(
            'ראשונים',
            books: [makeBook(5, 'אברבנאל', '/תנ"ך/ראשונים')],
          ),
        ],
      ),
    ]);

    await pumpTree(
      tester,
      library: library,
      facetCounts: const {
        '/': 3,
        '/תנ"ך': 3,
        '/תנ"ך/ראשונים': 3,
        '/תנ"ך/ראשונים/id:5': 3,
      },
      expansion: const {'/תנ"ך': true, '/תנ"ך/ראשונים': true},
    );

    double startOf(String text) {
      final rect = tester.getRect(find.text(text));
      final rtl =
          Directionality.of(tester.element(find.text(text))) ==
          TextDirection.rtl;
      return rtl ? -rect.right : rect.left;
    }

    final top = startOf('תנ"ך');
    final sub = startOf('ראשונים');
    final book = startOf('אברבנאל');

    // ההזחה הרגילה של NavTreeTile היא 12 לרמה (+12 לספר): ספר ברמה 2 זז 36.
    // בעץ החיפוש כל רמה זזה פחות, כך שנשאר יותר מקום לשם הספר.
    expect(sub - top, lessThan(12));
    expect(book - top, lessThan(36));
    // ועדיין נראה מבנה עץ: כל רמה מוזחת יותר מקודמתה.
    expect(sub, greaterThan(top));
    expect(book, greaterThan(sub));
  });
}

class _OrderCountingBook extends TextBook {
  _OrderCountingBook(int id, String title, int order, String categoryPath)
    : super(id: id, title: title, order: order, categoryPath: categoryPath);

  int orderReads = 0;

  @override
  int get order {
    orderReads++;
    return super.order;
  }
}

class _CountingFacetCounts extends MapView<String, int> {
  _CountingFacetCounts(super.map);

  int lookups = 0;

  @override
  int? operator [](Object? key) {
    lookups++;
    return super[key];
  }
}
