import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_book/view/toc_filter.dart';

import '../support/search_engine_test_init.dart';

TocEntry _entry({
  required String text,
  required int index,
  required int level,
  TocEntry? parent,
  List<TocEntry> children = const [],
}) {
  final entry = TocEntry(
    text: text,
    index: index,
    level: level,
    parent: parent,
  );
  entry.children = children;
  return entry;
}

Future<void> main() async {
  // הקוד הנבדק קורא ל-sanitizeQuery/splitQueryWords שמאצילים למנוע ה-Rust;
  // הטסטים המסומנים מדולגים כשאין build נייטיבי זמין.
  final engineReady = await tryInitSearchEngine();

  test(
    'filterTocEntriesForSearch keeps only matching branches',
    () {
      final root = _entry(text: 'Book', index: 0, level: 1);
      final chapterA = _entry(
        text: 'Chapter A',
        index: 1,
        level: 2,
        parent: root,
      );
      final chapterB = _entry(
        text: 'Chapter B',
        index: 2,
        level: 2,
        parent: root,
      );
      root.children = [chapterA, chapterB];

      final appendixRoot = _entry(text: 'Appendix', index: 3, level: 1);
      final appendixA = _entry(
        text: 'Appendix A',
        index: 4,
        level: 2,
        parent: appendixRoot,
      );
      appendixRoot.children = [appendixA];

      final entries = [root, appendixRoot];

      final filtered = filterTocEntriesForSearch(entries, 'Chapter');

      expect(filtered.length, 1);
      expect(filtered.first.text, 'Book');
      expect(filtered.first.children.length, 2);
      expect(filtered.first.children[0].text, 'Chapter A');
      expect(filtered.first.children[1].text, 'Chapter B');
    },
    skip: engineReady ? false : searchEngineSkipReason,
  );

  test('retained descendants point to cloned ancestors without changing the source', () {
    final title = _entry(text: 'ספר', index: 0, level: 1);
    final chapter = _entry(text: 'פרק ב', index: 1, level: 2, parent: title);
    final rejected = _entry(text: 'פרק ג', index: 4, level: 2, parent: title);
    final leaf = _entry(text: 'הלכה א', index: 2, level: 3, parent: chapter);
    final other = _entry(text: 'הלכה ב', index: 3, level: 3, parent: chapter);
    chapter.children = [leaf, other];
    rejected.children = [
      _entry(text: 'הלכה ג', index: 5, level: 3, parent: rejected),
    ];
    title.children = [chapter, rejected];

    final filteredTitle = filterTocEntriesForSearch([title], 'הלכה א').single;
    final filteredChapter = filteredTitle.children.single;
    final filteredLeaf = filteredChapter.children.single;

    expect(filteredTitle, isNot(same(title)));
    expect(filteredChapter.parent, same(filteredTitle));
    expect(filteredLeaf.parent, same(filteredChapter));
    expect(filteredLeaf.fullText, leaf.fullText);
    expect(title.children, [chapter, rejected]);
    expect(chapter.children, [leaf, other]);
    expect(leaf.parent, same(chapter));
    expect(filterTocEntriesForSearch([title], 'ספר'), isEmpty);
  }, skip: engineReady ? false : searchEngineSkipReason);

  test(
    'filterTocEntriesForSearch returns empty list for empty query',
    () {
      final root = _entry(text: 'Book', index: 0, level: 1);
      final entries = [root];

      final filtered = filterTocEntriesForSearch(entries, '   ');

      expect(filtered, isEmpty);
    },
    skip: engineReady ? false : searchEngineSkipReason,
  );

  test(
    'search results prefer more relevant exact entries first',
    () {
      final root = _entry(text: 'ספר', index: 0, level: 1);
      final commentaryMatch = _entry(
        text: 'מאירי על שבת דף ע',
        index: 2,
        level: 2,
        parent: root,
      );
      final exactMatch = _entry(
        text: 'שבת דף ע',
        index: 1,
        level: 2,
        parent: root,
      );
      root.children = [commentaryMatch, exactMatch];

      final filtered = filterTocEntriesForSearch([root], 'שבת דף ע');

      expect(filtered.single.children.map((entry) => entry.text).toList(), [
        'שבת דף ע',
        'מאירי על שבת דף ע',
      ]);
    },
    skip: engineReady ? false : searchEngineSkipReason,
  );

  test(
    'container parents keep book order when only descendants match',
    () {
      TocEntry section(String title, int index, String childTitle) {
        final parent = _entry(text: title, index: index, level: 1);
        parent.children = [
          _entry(text: childTitle, index: index + 1, level: 2, parent: parent),
        ];
        return parent;
      }

      final entries = [
        section('אורח חיים', 0, 'סימן א'),
        section('יורה דעה', 2, 'סימן א'),
        section('אבן העזר', 4, 'סימן א'),
        section('חושן משפט', 6, 'סימן א'),
      ];

      final filtered = filterTocEntriesForSearch(entries, 'סימן א');

      expect(filtered.map((entry) => entry.text).toList(), [
        'אורח חיים',
        'יורה דעה',
        'אבן העזר',
        'חושן משפט',
      ]);
    },
    skip: engineReady ? false : searchEngineSkipReason,
  );

  test(
    'a container keeps its relevance rank only when the query is a whole word',
    () {
      final root = _entry(text: 'ספר', index: 0, level: 1);
      TocEntry chapter(String title, int index) {
        final entry = _entry(text: title, index: index, level: 2, parent: root);
        entry.children = [
          _entry(text: 'הלכה ח', index: index + 1, level: 3, parent: entry),
        ];
        return entry;
      }

      root.children = [
        chapter('פרק ז', 1),
        chapter('פרק ח', 3),
        _entry(text: 'פרק יח', index: 5, level: 2, parent: root),
      ];

      final filtered = filterTocEntriesForSearch([root], 'ח');

      expect(filtered.single.children.map((entry) => entry.text).toList(), [
        'פרק ח',
        'פרק יח',
        'פרק ז',
      ]);
    },
    skip: engineReady ? false : searchEngineSkipReason,
  );

  group('issue #8327 — heading and sub-heading separated by a comma', () {
    test(
      'comma matching preserves a literal comma without substring matches',
      () {
        final root = _entry(text: 'ספר', index: 0, level: 0);
        final chapter = _entry(
          text: 'פרק כא',
          index: 1,
          level: 1,
          parent: root,
        );
        final division = _entry(
          text: 'פסוקים',
          index: 2,
          level: 2,
          parent: chapter,
        );
        final verse = _entry(
          text: 'פסוק ב',
          index: 3,
          level: 3,
          parent: division,
        );
        chapter.children = [division];
        division.children = [verse];
        root.children = [
          chapter,
          _entry(
            text: 'חדר קכא בדין תרומת חוצה לארץ',
            index: 4,
            level: 1,
            parent: root,
          ),
        ];

        expect(
          flattenToc(filterTocEntriesForSearch(root.children, 'כא, ב'))
              .map((entry) => entry.index),
          [1, 2, 3],
        );

        final literal = _entry(text: 'כא, ב', index: 5, level: 1, parent: root);
        expect(filterTocEntriesForSearch([literal], 'כא, ב').single.index, 5);
      },
      skip: engineReady ? false : searchEngineSkipReason,
    );

    TocEntry book() {
      final root = _entry(text: 'ספר', index: 0, level: 1);
      TocEntry chapter(String title, int index, List<String> verses) {
        final entry = _entry(text: title, index: index, level: 2, parent: root);
        entry.children = [
          for (var i = 0; i < verses.length; i++)
            _entry(
              text: verses[i],
              index: index + i + 1,
              level: 3,
              parent: entry,
            ),
        ];
        return entry;
      }

      root.children = [
        chapter('סימן כא', 1, ['סעיף א', 'סעיף ב', 'סעיף ג']),
        chapter('סימן כב', 5, ['סעיף א', 'סעיף ב']),
        chapter('סימן קכא', 8, ['סעיף א', 'סעיף ב']),
      ];
      return root;
    }

    List<String> paths(List<TocEntry> roots) => [
      for (final entry in flattenToc(roots))
        if (entry.children.isEmpty && entry.level > 1) entry.fullText,
    ];

    test(
      '"כא, ב" finds the sub-heading ב under the heading כא only',
      () {
        for (final query in ['כא, ב', 'כא,ב', 'סימן כא, סעיף ב', ' כ״א , ב ']) {
          expect(
            paths(filterTocEntriesForSearch([book()], query)),
            ['סימן כא, סעיף ב'],
            reason: query,
          );
        }
      },
      skip: engineReady ? false : searchEngineSkipReason,
    );

    // פרק > הלכה > קטע: "א, ב" הוא הלכה ב, ולא קטע ב של כל הלכה בפרק א.
    TocEntry commentary() {
      final root = _entry(text: 'ספר', index: 0, level: 1);
      final chapter = _entry(text: 'פרק א', index: 1, level: 2, parent: root);
      root.children = [chapter];
      chapter.children = [
        for (final (i, halacha) in ['הלכה א', 'הלכה ב', 'הלכה ג'].indexed)
          _entry(
            text: halacha,
            index: 2 + i * 10,
            level: 3,
            parent: chapter,
          ),
      ];
      for (final halacha in chapter.children) {
        halacha.children = [
          for (final (i, text) in ['קטע א', 'קטע ב', 'קטע ד'].indexed)
            _entry(
              text: text,
              index: halacha.index + i + 1,
              level: 4,
              parent: halacha,
            ),
        ];
      }
      return root;
    }

    test(
      'a direct sub-heading wins over deeper headings with the same number',
      () {
        final chapter = filterTocEntriesForSearch(
          [commentary()],
          'פרק א, ב',
        ).single.children.single;
        expect(chapter.children.map((e) => e.text), ['הלכה ב']);
        expect(chapter.children.single.children, isEmpty);
      },
      skip: engineReady ? false : searchEngineSkipReason,
    );

    test(
      'a middle level may be skipped only when nothing matches directly',
      () {
        expect(
          paths(filterTocEntriesForSearch([commentary()], 'פרק א, ד')),
          [
            'פרק א, הלכה א, קטע ד',
            'פרק א, הלכה ב, קטע ד',
            'פרק א, הלכה ג, קטע ד',
          ],
        );
      },
      skip: engineReady ? false : searchEngineSkipReason,
    );

    test(
      'a query without a comma keeps its former results',
      () {
        expect(paths(filterTocEntriesForSearch([book()], 'כא')), [
          'סימן כא',
          'סימן קכא',
        ]);
        expect(paths(filterTocEntriesForSearch([book()], 'כא ב')), isEmpty);
      },
      skip: engineReady ? false : searchEngineSkipReason,
    );

    test(
      'a comma query still finds a heading that holds the words in order',
      () {
        final root = _entry(text: 'ספר', index: 0, level: 1);
        root.children = [
          _entry(text: 'הלכות שבת פרק א', index: 1, level: 2, parent: root),
          _entry(text: 'בראשית, פרק א', index: 2, level: 2, parent: root),
          _entry(text: 'חדר קכא בדין', index: 3, level: 2, parent: root),
        ];
        List<int> found(String query) => [
          for (final entry in flattenToc(
            filterTocEntriesForSearch([root], query),
          ))
            if (entry.level > 1) entry.index,
        ];

        expect(found('הלכות שבת, פרק א'), [1]);
        // בזמן ההקלדה המילה האחרונה עוד חלקית.
        expect(found('בראשית, פר'), [2]);
        expect(found('כא, ב'), isEmpty);
      },
      skip: engineReady ? false : searchEngineSkipReason,
    );

    test(
      'a comma query that matches title and subtitle adds no loose headings',
      () {
        final root = _entry(text: 'ספר', index: 0, level: 1);
        final chapter = _entry(text: 'פרק א', index: 1, level: 2, parent: root);
        chapter.children = [
          _entry(text: 'הלכה ב', index: 2, level: 3, parent: chapter),
        ];
        root.children = [
          chapter,
          _entry(text: 'סימן א בדין המים', index: 3, level: 2, parent: root),
        ];

        expect(
          [
            for (final entry in flattenToc(
              filterTocEntriesForSearch([root], 'א, ב'),
            ))
              entry.index,
          ],
          [0, 1, 2],
        );
      },
      skip: engineReady ? false : searchEngineSkipReason,
    );
  });
}
