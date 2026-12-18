import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/tzurat_hadaf/utils/daf_page_text_profile.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

DafPage page(String stem, List<String> runs) => DafPage(
  tract: 'test',
  page: stem,
  width: 100,
  height: 150,
  boldEm: 1,
  leadEm: 1,
  elements: [
    DafElement(
      classes: ['line', 'g'],
      runs: [for (final text in runs) DafRun(text, const [])],
    ),
  ],
);
DafCoveredSource source(int id, int first, int last) =>
    DafCoveredSource(id, 'book$id', first, last, 'content');
DafSourceCoverage cover(
  List<DafPage> pages,
  List<List<DafCoveredSource?>> sources,
) => DafSourceCoverage({
  for (var p = 0; p < pages.length; p++)
    DafSourceCoverage.pageKey('test', pages[p].page): [
      for (var r = 0; r < pages[p].elements[0].runs.length; r++)
        DafCoveredRun(
          0,
          r,
          DafSourceCoverage.textHash(pages[p].elements[0].runs[r].text),
          source: sources[p][r],
          reviewedUnrestricted: sources[p][r] == null,
        ),
    ],
});
void main() {
  test('no public asset is implicitly approved', () {
    expect(approvedDafCoverage, isEmpty);
  });
  test('missing, duplicate, altered, and extra runs fail closed', () {
    final p = page('a', ['one', 'two']);
    final coverage = cover(
      [p],
      [
        [source(1, 0, 0), null],
      ],
    );
    expect(coverage.verify(p), hasLength(2));
    expect(
      () => coverage.verify(page('a', ['one', 'changed'])),
      throwsStateError,
    );
    expect(() => coverage.verify(page('a', ['one'])), throwsStateError);
    expect(
      () => coverage.verify(page('a', ['one', 'two', 'extra'])),
      throwsStateError,
    );
    final records = coverage.pages.values.single;
    expect(
      () => DafSourceCoverage({
        DafSourceCoverage.pageKey('test', 'a'): [...records, records.first],
      }).verify(p),
      throwsStateError,
    );
  });
  test('source-free v1 parses but missing coverage never authorizes', () {
    final p = page('a', ['plain']);
    expect(p.sourceDetails, isEmpty);
    expect(() => const DafSourceCoverage({}).verify(p), throwsStateError);
    expect(
      () => DafSourceCoverage({
        DafSourceCoverage.pageKey('test', 'a'): [
          DafCoveredRun(0, 0, DafSourceCoverage.textHash('plain')),
        ],
      }).verify(p),
      throwsStateError,
    );
  });
  test('source and unrestricted attestations cannot both apply', () {
    final p = page('a', ['plain']);
    expect(
      () => DafSourceCoverage({
        DafSourceCoverage.pageKey('test', 'a'): [
          DafCoveredRun(
            0,
            0,
            DafSourceCoverage.textHash('plain'),
            source: source(1, 0, 0),
            reviewedUnrestricted: true,
          ),
        ],
      }).verify(p),
      throwsStateError,
    );
  });
  group('anchored run forms', () {
    const srcs = [
      {'ref': 'א', 'title': 'ספר', 'lineIndex': 4},
      {'ref': 'ב', 'title': 'יעד'},
      {'ref': 'ג'},
      {'title': 'בלי כתובת', 'lineIndex': 1},
    ];
    void check(List<Object?> run) => DafSourceCoverage.requireAnchoredRuns({
      'srcs': srcs,
      'els': [
        {
          'runs': [run],
        },
      ],
    });

    for (final run in <List<Object?>>[
      [' ', []],
      ['', []],
      ['אב גד', [], null],
      [
        'אב גד',
        [],
        [0, 3, 2],
      ],
      [
        'אב גד',
        [],
        [0, 3, 5, 2],
      ],
      [
        'אב גד',
        [],
        [0, 0, 0, 2],
      ],
      [
        'אב',
        [],
        [0, 3, 1],
        0,
      ],
      [
        'אב',
        [],
        [0, 3, 0, 1],
        1,
      ],
      [
        'א',
        ['mk'],
        null,
        1,
      ],
    ]) {
      test('accepted: ${run.skip(2)}', () => check(run));
    }

    for (final (reason, run) in <(String, List<Object?>)>[
      ('text without a classification', ['אב', []]),
      ('a blank run with an anchor', [' ', [], null]),
      ('a blank run with a target', [' ', [], null, 1]),
      (
        'nText is not the printed words',
        [
          'אב גד',
          [],
          [0, 3, 2, 1],
        ],
      ),
      (
        'nText is zero',
        [
          'אב',
          [],
          [0, 3, 1, 0],
        ],
      ),
      (
        'an insertion without nText',
        [
          'אב',
          [],
          [0, 3, 0],
        ],
      ),
      (
        'negative nSource',
        [
          'אב',
          [],
          [0, 3, -1, 1],
        ],
      ),
      (
        'negative firstWord',
        [
          'אב',
          [],
          [0, -1, 1, 1],
        ],
      ),
      (
        'five numbers',
        [
          'אב',
          [],
          [0, 3, 1, 1, 1],
        ],
      ),
      (
        'a count that is not an integer',
        [
          'אב',
          [],
          [0, 3, 1.0, 1],
        ],
      ),
      (
        'an anchor to a source without a line',
        [
          'אב',
          [],
          [1, 3, 0, 1],
        ],
      ),
      (
        'an anchor outside srcs',
        [
          'אב',
          [],
          [4, 3, 1, 1],
        ],
      ),
      ('a null target', ['אב', [], null, null]),
      ('a target outside srcs', ['אב', [], null, 4]),
      ('a negative target', ['אב', [], null, -1]),
      ('a target without a title', ['אב', [], null, 2]),
      ('a target without a ref', ['אב', [], null, 3]),
      ('a target that is not an index', ['אב', [], null, 'יעד']),
      ('a fifth item', ['אב', [], null, 1, 1]),
    ]) {
      test('rejected: $reason', () {
        expect(() => check(run), throwsStateError);
      });
    }

    test('no target is valid without srcs', () {
      expect(
        () => DafSourceCoverage.requireAnchoredRuns({
          'els': [
            {
              'runs': [
                ['אב', [], null, 0],
              ],
            },
          ],
        }),
        throwsStateError,
      );
    });
  });

  test('copy and print count unique lines per book across pages', () async {
    final pages = [
      page('a', ['one', 'two']),
      page('b', ['three']),
    ];
    final c = cover(pages, [
      [source(1, 0, 19), source(2, 0, 39)],
      [source(1, 20, 39)],
    ]);
    final policy = DafOutputPolicy(
      c,
      resolve: (_) async => const BookProtection(level: 2),
    );
    for (final p in pages) {
      await policy.include(p);
    }
    policy.requireCopy();
    policy.requirePrint();
    expect(policy.protection.allowsPdfExport, isFalse);
    await policy.include(pages[0]);
    policy.requireCopy();
    policy.requirePrint();
  });
  test('41 lines of one book fails copy and print', () async {
    final p = page('a', ['one']);
    final policy = DafOutputPolicy(
      cover(
        [p],
        [
          [source(1, 0, 40)],
        ],
      ),
      resolve: (_) async => const BookProtection(level: 2),
    );
    await policy.include(p);
    expect(
      policy.requireCopy,
      throwsA(
        isA<DafCopyLimitError>().having(
          (e) => e.maxLines,
          'maxLines',
          BookProtection.copySegmentLimit,
        ),
      ),
    );
    expect(
      policy.requirePrint,
      throwsA(
        isA<DafPrintLimitError>().having(
          (e) => e.maxLines,
          'max',
          BookProtection.printSegmentLimit,
        ),
      ),
    );
    expect(
      () => policy.requirePrint(
        baseProtection: const BookProtection(level: 2),
      ),
      throwsA(isA<DafPrintLimitError>().having((e) => e.maxLines, 'max', null)),
    );
  });
  test(
    'base copy counts combined source lines and synthetic elements',
    () async {
      final p = page('a', ['one', 'two', 'synthetic']);
      final policy = DafOutputPolicy(
        cover(
          [p],
          [
            [source(1, 0, 19), source(2, 0, 18), null],
          ],
        ),
        resolve: (_) async => BookProtection.none,
      );
      await policy.include(p);
      expect(policy.baseCopySegments, 40);
      policy.requireCopy(baseProtection: const BookProtection(level: 1));
      final q = page('b', ['more']);
      final extra = DafOutputPolicy(
        cover(
          [p, q],
          [
            [source(1, 0, 19), source(2, 0, 18), null],
            [null],
          ],
        ),
        resolve: (_) async => BookProtection.none,
      );
      await extra.include(p);
      await extra.include(q);
      expect(
        () => extra.requireCopy(baseProtection: const BookProtection(level: 1)),
        throwsStateError,
      );
    },
  );
  test('partial selection checks only the selected source', () async {
    final p = page('a', ['allowed ', 'restricted']);
    final c = cover(
      [p],
      [
        [source(1, 0, 0), source(2, 0, 40)],
      ],
    );
    final calls = <int>[];
    final selection = DafSelectionController(length: 1, loader: (_) async => p);
    selection.register(0, p);
    selection.begin(0, 0, 0);
    selection.extend(0, 0, 7);
    final (
      :text,
      protection: _,
      exclusiveBookLines: _,
    ) = await coveredDafSelection(
      selection,
      (_) async => p,
      c,
      resolve: (s) async {
        calls.add(s.bookId);
        return const BookProtection(level: 2);
      },
    );
    expect(text, 'allowed');
    expect(calls, [1]);
    selection.dispose();
  });
  test('copy from a displayed profile verifies the stored runs', () async {
    final stored = page('a', ['אָמַר ', 'רָבָא ', 'אֱלֹהִים']);
    final c = cover(
      [stored],
      [
        [source(1, 0, 0), source(2, 0, 40), source(3, 0, 0)],
      ],
    );
    final shown = applyDafTextProfile(
      stored,
      const TextDisplayProfile(nikud: MarkVisibility.hide),
    );
    final calls = <int>[];
    final selection = DafSelectionController(
      length: 1,
      loader: (_) async => shown,
    );
    selection.register(0, shown);
    // "אלהים" במוצג: בהיסטים שלו בשמור נמצאת הריצה השנייה, והאישור חייב להיות לשלישית.
    selection.begin(0, 0, 8);
    selection.extend(0, 0, 13);
    final (
      :text,
      protection: _,
      exclusiveBookLines: _,
    ) = await coveredDafSelection(
      selection,
      (_) async => stored,
      c,
      resolve: (s) async {
        calls.add(s.bookId);
        return BookProtection.none;
      },
    );
    expect(text, 'אלהים');
    expect(calls, [3]);
  });
  group('reference marks in the copied text', () {
    const mark = ['mk'];
    DafPage marked(String stem, List<List<DafRun>> lines) => DafPage(
      tract: 'test',
      page: stem,
      width: 100,
      height: 150,
      boldEm: 1,
      leadEm: 1,
      elements: [
        for (final (i, runs) in lines.indexed)
          DafElement(classes: ['line', i == 2 ? 'r' : 'g'], runs: runs),
      ],
    );
    // ציון צמוד למילה, שני ציונים צמודים בין רווחים, ושורה וזרם שכולם ציון.
    final pages = [
      marked('a', const [
        [
          DafRun('א', mark),
          DafRun('מאימתי ', []),
          DafRun('ב', mark),
          DafRun('ג', mark),
          DafRun(' קורין', []),
        ],
        [DafRun('ד', mark)],
        [DafRun('ה', mark)],
      ]),
      marked('b', const [
        [DafRun('את ש', []), DafRun('ו', mark), DafRun('מע', [])],
      ]),
    ];
    final coverage = DafSourceCoverage({
      for (final p in pages)
        DafSourceCoverage.pageKey('test', p.page): [
          for (final (e, element) in p.elements.indexed)
            for (final (r, run) in element.runs.indexed)
              DafCoveredRun(
                e,
                r,
                DafSourceCoverage.textHash(run.text),
                source: run.flags.isEmpty ? source(r + 1, 0, 0) : null,
                reviewedUnrestricted: run.flags.isNotEmpty,
              ),
        ],
    });
    late DafSelectionController selection;
    late List<int> checked;
    setUp(() {
      checked = [];
      selection = DafSelectionController(
        length: 2,
        loader: (i) async => pages[i],
      );
      for (final (i, p) in pages.indexed) {
        selection.register(i, p);
      }
    });
    tearDown(() => selection.dispose());
    Future<String> copied() async => (await coveredDafSelection(
      selection,
      (i) async => pages[i],
      coverage,
      resolve: (s) async {
        checked.add(s.bookId);
        return BookProtection.none;
      },
    )).text;

    test(
      'are left out next to a word, between words and across pages',
      () async {
        selection
          ..begin(0, 0, 0)
          ..extend(0, 0, 7);
        expect(await selection.selectedText(includeMarks: true), 'אמאימתי');
        expect(await copied(), 'מאימתי');
        selection.extend(1, 0, pages[1].elements.single.text.length);
        expect(await copied(), 'מאימתי קורין את שמע');
        // המקורות נבדקים כמו קודם, לכל ריצה שנבחרה.
        expect(checked.toSet(), {1, 2, 3, 5});
        // חלק ממילה, מאמצע הטקסט: ההיסטים אינם זזים.
        selection
          ..begin(0, 0, 3)
          ..extend(0, 0, 13);
        expect(await copied(), 'ימתי קו');
      },
    );

    test(
      'are left out of a whole page, with streams made only of them',
      () async {
        selection.selectPage(0);
        expect(await copied(), 'מאימתי קורין');
      },
    );

    test('are copied when nothing else is selected', () async {
      selection
        ..begin(0, 0, 8)
        ..extend(0, 0, 10);
      expect(await copied(), 'בג');
    });
  });
  test('base book limits count only its own lines', () async {
    final p = page('a', ['base ', 'other']);
    final c = cover(
      [p],
      [
        [source(1, 0, 4), source(2, 0, 39)],
      ],
    );
    final policy = DafOutputPolicy(
      c,
      resolve: (_) async => BookProtection.none,
    );
    await policy.include(p);
    const base = BookProtection(level: 2);
    // 5 שורות בסיס ו-40 של ספר חופשי: יחד מעל 40, אך הבסיס לבדו בתוך המגבלה.
    final baseLines = policy.linesOf(1);
    expect(baseLines, 5);
    policy
      ..requireCopy(baseProtection: base, selectedBookSegments: baseLines)
      ..requirePrint(baseProtection: base, selectedBookSegments: baseLines);
    expect(
      () => policy.requireCopy(baseProtection: base),
      throwsA(isA<DafCopyLimitError>()),
    );
    expect(
      () => policy.requirePrint(
        baseProtection: base,
        selectedBookSegments: policy.baseCopySegments,
      ),
      throwsA(isA<DafPrintLimitError>()),
    );
  });
  test('covered selection carries the combined protection', () async {
    final p = page('a', ['base ', 'other']);
    final c = cover(
      [p],
      [
        [source(1, 0, 4), source(2, 0, 3)],
      ],
    );
    final selection = DafSelectionController(length: 1, loader: (_) async => p)
      ..register(0, p)
      ..begin(0, 0, 0)
      ..extend(0, 0, p.elements[0].text.length);
    addTearDown(selection.dispose);
    final covered = await coveredDafSelection(
      selection,
      (_) async => p,
      c,
      resolve: (s) async => s.bookId == 2
          ? const BookProtection(level: 1, bannerText: 'מו"ל')
          : BookProtection.none,
      baseProtection: const BookProtection(level: 2),
      forPrint: true,
    );
    expect(covered.text, 'base other');
    expect(covered.protection.effectiveLevel, 2);
    expect(covered.protection.bannerText, 'מו"ל');
  });
  test('a whole-page selection copies every stream', () async {
    final p = DafPage(
      tract: 'test',
      page: 'a',
      width: 100,
      height: 150,
      boldEm: 1,
      leadEm: 1,
      elements: [
        DafElement(classes: ['line', 'g'], runs: [DafRun('gemara', const [])]),
        DafElement(classes: ['line', 'r'], runs: [DafRun('rashi', const [])]),
      ],
    );
    final c = DafSourceCoverage({
      DafSourceCoverage.pageKey('test', 'a'): [
        for (final (e, text) in [(0, 'gemara'), (1, 'rashi')])
          DafCoveredRun(
            e,
            0,
            DafSourceCoverage.textHash(text),
            reviewedUnrestricted: true,
          ),
      ],
    });
    final selection = DafSelectionController(length: 1, loader: (_) async => p)
      ..register(0, p)
      ..selectPage(0);
    final (
      :text,
      protection: _,
      exclusiveBookLines: _,
    ) = await coveredDafSelection(
      selection,
      (_) async => p,
      c,
      resolve: (_) async => BookProtection.none,
    );
    expect(text, contains('gemara'));
    expect(text, contains('rashi'));
    selection.dispose();
  });
  test('selection mutation cannot change authorized copied snapshot', () async {
    final p = page('a', ['allowed ', 'restricted']);
    final c = cover(
      [p],
      [
        [source(1, 0, 0), source(2, 0, 40)],
      ],
    );
    final selection = DafSelectionController(length: 1, loader: (_) async => p);
    selection.register(0, p);
    selection.begin(0, 0, 0);
    selection.extend(0, 0, 7);
    var loads = 0;
    final (
      :text,
      protection: _,
      exclusiveBookLines: _,
    ) = await coveredDafSelection(
      selection,
      (_) async {
        loads++;
        selection.extend(0, 0, p.elements[0].text.length);
        return p;
      },
      c,
      resolve: (_) async => const BookProtection(level: 2),
    );
    expect(text, 'allowed');
    expect(loads, 1);
    selection.dispose();
  });
  test(
    'selection beyond 12-page cache uses verified captured objects',
    () async {
      final pages = [
        for (var i = 0; i < 15; i++) page('$i', ['word$i']),
      ];
      final c = cover(pages, [
        for (var i = 0; i < 15; i++) [source(1, i, i)],
      ]);
      final calls = <int, int>{};
      final selection = DafSelectionController(
        length: 15,
        loader: (i) async => pages[i],
      );
      selection.register(0, pages.first);
      selection.register(14, pages.last);
      selection.begin(0, 0, 0);
      selection.extend(14, 0, pages.last.elements[0].text.length);
      final (
        :text,
        protection: _,
        exclusiveBookLines: _,
      ) = await coveredDafSelection(
        selection,
        (i) async {
          calls[i] = (calls[i] ?? 0) + 1;
          return pages[i];
        },
        c,
        resolve: (_) async => const BookProtection(level: 2),
      );
      expect(text.split(' '), [for (var i = 0; i < 15; i++) 'word$i']);
      expect(calls.values, everyElement(1));
      selection.dispose();
    },
  );
  test('resolver errors do not grant output', () async {
    final p = page('a', ['one']);
    final policy = DafOutputPolicy(
      cover(
        [p],
        [
          [source(1, 0, 0)],
        ],
      ),
      resolve: (_) async => throw StateError('unavailable'),
    );
    await expectLater(policy.include(p), throwsStateError);
  });
}
