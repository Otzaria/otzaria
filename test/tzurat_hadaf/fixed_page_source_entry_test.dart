import 'dart:collection';
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_view.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_fonts.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tzurat_hadaf/models/talmud_daf_ref.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/tzurat_hadaf/repository/fixed_page_preferences.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_availability.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:otzaria/tzurat_hadaf/utils/fixed_page_source_index.dart';
import 'package:otzaria/tzurat_hadaf/utils/talmud_daf_locator.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_highlights.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_strategy.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../test_helpers/memory_cache_provider.dart';
import 'talmud_daf_test_support.dart';

const rashi = 'רש"י על ברכות';
const tosafot = 'תוספות על ברכות';
const futureCommentary = 'כסף משנה על משנה תורה';
TextBook book(
  int id,
  String title, {
  BookSource source = BookSource.official,
}) => TextBook(
  id: id,
  title: title,
  categoryPath: 'מפרשים/מקור כללי',
  source: source,
);
DafCoveredSource span(int id, String title, int first, int last) =>
    DafCoveredSource(id, title, first, last, 'reviewed-source-content');

class IndexedFixture implements TalmudDafPageSource, DafSourceIndexedPages {
  IndexedFixture(Map<String, Map<String, List<DafCoveredSource>>> definitions) {
    for (final volume in definitions.entries) {
      final refs = <DafPageRef>[];
      for (final page in volume.value.entries) {
        refs.add(DafPageRef(volume.key, page.key, refs.length));
        final runs = [
          for (var i = 0; i < page.value.length; i++) DafRun('run$i', const []),
        ];
        data[(volume.key, page.key)] = DafPage(
          tract: volume.key,
          page: page.key,
          width: 100,
          height: 150,
          boldEm: 1,
          leadEm: 1,
          elements: [
            DafElement(classes: ['line', 't'], runs: runs),
          ],
        );
        records[DafSourceCoverage.pageKey(volume.key, page.key)] = [
          for (var i = 0; i < runs.length; i++)
            DafCoveredRun(
              0,
              i,
              DafSourceCoverage.textHash(runs[i].text),
              source: page.value[i],
            ),
        ];
      }
      _pages[volume.key] = refs;
    }
    coverage = DafSourceCoverage(records);
    sourceIndex = FixedPageSourceIndex(coverage, allPages);
  }
  final data = <(String, String), DafPage>{};
  final records = <String, List<DafCoveredRun>>{};
  final _pages = <String, List<DafPageRef>>{};
  @override
  late final DafSourceCoverage coverage;
  @override
  late final FixedPageSourceIndex sourceIndex;
  List<DafPageRef> get allPages => [for (final refs in _pages.values) ...refs];
  @override
  List<DafTract> get tracts => [
    for (final entry in _pages.entries.indexed)
      DafTract(entry.$2.key, entry.$1, entry.$2.value.length),
  ];
  @override
  List<DafPageRef> pages(String tract) => _pages[tract] ?? const [];
  @override
  Future<DafPage> load(DafPageRef ref) async => data[(ref.tract, ref.page)]!;
}

Future<BookProtection> verified(DafCoveredSource source) async =>
    BookProtection.none;

class CountedCoverage extends MapBase<String, List<DafCoveredRun>> {
  CountedCoverage(this.inner);
  final Map<String, List<DafCoveredRun>> inner;
  var reads = 0;
  @override
  List<DafCoveredRun>? operator [](Object? key) {
    reads++;
    return inner[key];
  }

  @override
  void operator []=(String key, List<DafCoveredRun> value) =>
      inner[key] = value;
  @override
  Iterable<String> get keys => inner.keys;
  @override
  void clear() => inner.clear();
  @override
  List<DafCoveredRun>? remove(Object? key) => inner.remove(key);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async => Settings.init(cacheProvider: MemoryCacheProvider()));
  tearDown(() async {
    await TalmudDafRepository.debugCloseAll();
    TalmudDafAvailability.invalidate();
    AppPaths.debugOverrideDataRootPath(null);
  });
  test('copy keeps the captured volume when navigation changes during source verification', () async {
    final source = FakeDafSource({
      'volume-a': ['page-a'],
      'volume-b': ['page-b'],
    });
    final refs = source.pages('volume-a');
    final loader = fixedPageSnapshotLoader(source, refs);
    final page = await loader(0);
    final coverage = DafSourceCoverage({
      DafSourceCoverage.pageKey(page.tract, page.page): [
        DafCoveredRun(
          0,
          0,
          DafSourceCoverage.textHash(page.elements[0].text),
          source: span(11, rashi, 1, 1),
        ),
      ],
    });
    final selection = DafSelectionController(length: 1, loader: loader);
    addTearDown(selection.dispose);
    selection.register(0, page);
    selection.begin(0, 0, 0);
    selection.extend(0, 0, page.elements[0].text.length);
    final verifying = Completer<void>(), release = Completer<void>();
    final copied = coveredDafSelection(
      selection,
      loader,
      coverage,
      resolve: (_) async {
        verifying.complete();
        await release.future;
        return BookProtection.none;
      },
    );
    await verifying.future;
    refs[0] = source.pages('volume-b').first;
    release.complete();
    expect((await copied).text, page.elements[0].text);
    expect(source.loads.every((ref) => ref.tract == 'volume-a'), isTrue);
  });

  testWidgets(
    'a mapped source can replace the live reader with another volume',
    (tester) async {
      final dir = tempDir();
      final path = '${dir.path}/volumes.db';
      writeTestDb(path, {
        'volume-a': ['page-a'],
        'volume-b': ['page-b'],
      });
      TalmudDafFontLoader.debugReset();
      await tester.runAsync(() => trustTestDb(path));
      final held = await tester.runAsync(
        () => TalmudDafRepository.acquire(
          path,
        ),
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() async {
          await held!.release();
          await TalmudDafRepository.debugCloseAll();
        });
        dir.deleteSync(recursive: true);
      });
      final mapped = IndexedFixture({
        testTract('volume-a'): {
          'page-a': [span(11, rashi, 5, 10)],
        },
        testTract('volume-b'): {
          'page-b': [span(11, rashi, 50, 60)],
        },
      });
      Future<void> show(int line) async {
        final location = await locateTalmudDaf(
          book(11, rashi),
          line,
          mapped,
          verifySource: verified,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: AppThemeData.light(
              AppThemeData.createColorScheme(
                AppSeedColors.defaultLight,
                Brightness.light,
              ),
              compactMenuMode: false,
            ),
            home: Scaffold(
              body: Directionality(
                textDirection: TextDirection.rtl,
                child: TalmudDafView(
                  dbPath: path,
                  tract: location!.tract,
                  initialStem: location.ref.stem,
                ),
              ),
            ),
          ),
        );
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 200)),
          );
          await tester.pump();
        }
      }

      await show(5);
      final first = tester.state<TalmudDafPagerState>(
        find.byType(TalmudDafPager),
      );
      expect(
        first.cache.peek(first.cache.current)!.page.tract,
        testTract('volume-a'),
      );
      await show(55);
      final second = tester.state<TalmudDafPagerState>(
        find.byType(TalmudDafPager),
      );
      expect(identical(first, second), isFalse);
      expect(
        second.cache.peek(second.cache.current)!.page.tract,
        testTract('volume-b'),
      );
      expect(second.cache.peek(second.cache.current)!.page.page, 'page-b');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
    },
  );

  test(
    'mixed output retains selected and every embedded source credit',
    () async {
      final fixture = IndexedFixture({
        'volume': {
          'page': [span(11, rashi, 1, 1), span(12, tosafot, 1, 1)],
        },
      });
      final policy = DafOutputPolicy(
        fixture.coverage,
        resolve: (source) async => BookProtection(
          level: source.bookId == 12 ? 2 : 0,
          bannerText: source.bookId == 12 ? 'Embedded B' : 'Embedded A',
        ),
      );
      await policy.include(fixture.data[('volume', 'page')]!);
      final combined = combineDafOutputProtection(
        const BookProtection(bannerText: 'Selected'),
        policy.protection,
      );
      expect(combined.level, 2);
      expect(combined.bannerText, 'Selected\nEmbedded A\nEmbedded B');
      expect(
        combineDafOutputProtection(
          combined,
          const BookProtection(bannerText: 'Embedded B'),
        ).bannerText,
        'Selected\nEmbedded A\nEmbedded B',
      );
    },
  );

  test('all represented commentary identities locate without title or Bavli category heuristics', () async {
    for (final entry in [
      (11, rashi),
      (12, tosafot),
      (13, futureCommentary),
      (14, 'מפרש עתידי ללא שם מוכר'),
    ]) {
      final source = IndexedFixture({
        'מהדורה כללית': {
          'פרק א עמוד ראשון': [span(entry.$1, entry.$2, 5, 6)],
        },
      });
      final location = await locateTalmudDaf(
        book(entry.$1, entry.$2),
        6,
        source,
        verifySource: verified,
      );
      expect(location?.tract, 'מהדורה כללית');
      expect(location?.ref.stem, 'פרק א עמוד ראשון');
      expect(location?.sourceLine, 6);
      expect(talmudDafPageLines(location!.map, 0, lineCount: 100), [5, 6]);
    }
  });
  test('uncovered introduction opens nearest verified line without mapping the introduction', () async {
    final source = IndexedFixture({
      'volume': {
        'page-one': [span(11, rashi, 10, 12)],
      },
    });
    final location = await locateTalmudDaf(
      book(11, rashi),
      0,
      source,
      verifySource: verified,
      toc: [TocEntry(text: 'ביאור הפרק הראשון', index: 10, level: 0)],
    );
    expect(location?.sourceLine, 10);
    expect(location?.map.pageAt(0), isNull);
    expect(location?.map.pageAt(10), 0);
    expect(location?.map.labelForPage(0), 'ביאור הפרק הראשון · page-one');
  });
  test('a search result line split over pages lands on the page of its first match', () async {
    final source = IndexedFixture({
      'volume-a': {
        'page-one': [span(11, rashi, 5, 10)],
        'page-two': [span(11, rashi, 10, 10)],
        'page-three': [span(11, rashi, 10, 20)],
      },
    });
    final checked = <String>[];
    Future<TalmudDafLocation?> locate(
      int line,
      Set<String> hits, {
      DafSourceProtectionResolver? verifySource,
    }) => locateTalmudDaf(
      book(11, rashi),
      line,
      source,
      verifySource: verifySource ?? verified,
      landsOn: (page) {
        checked.add(page.page);
        return hits.contains(page.page);
      },
    );
    expect(
      (await locate(10, {'page-two', 'page-three'}))?.ref.stem,
      'page-two',
    );
    expect(checked, ['page-one', 'page-two']);
    expect((await locate(10, {'page-three'}))?.sourceLine, 10);
    expect((await locate(10, {'page-three'}))?.ref.stem, 'page-three');
    expect((await locate(10, {}))?.ref.stem, 'page-one');
    checked.clear();
    expect((await locate(7, {'page-three'}))?.ref.stem, 'page-one');
    expect(checked, isEmpty);
    final unverified = await locate(
      10,
      {'page-three'},
      verifySource: (entry) async {
        if (entry.lastLine == 20) throw StateError('Source changed');
        return verified(entry);
      },
    );
    expect(unverified?.ref.stem, 'page-one');
  });
  test(
    'prev/next between two matches of one line lands on the page of each match',
    () async {
      final source = IndexedFixture({
        'volume': {
          'page-one': [span(11, rashi, 5, 10)],
          'page-two': [span(11, rashi, 10, 20)],
        },
      });
      // כל עמוד מחזיק חצי משורה 10, מעוגן למילה הראשונה שלו.
      for (final (stem, text, first) in [
        ('page-one', 'אלף בית גימל', 0),
        ('page-two', 'דלת הא ווו', 3),
      ]) {
        final json = pageJson('volume', stem);
        json['srcs'] = [
          {'ref': 'רש"י', 'title': rashi, 'lineIndex': 10},
        ];
        final line = (json['els']! as List).single as Map<String, Object?>;
        line['runs'] = [
          [
            text,
            <String>[],
            [0, first],
          ],
        ];
        final key = DafSourceCoverage.pageKey('volume', stem);
        final covered = source.records[key]!.single;
        source.records[key] = [
          DafCoveredRun(
            0,
            0,
            DafSourceCoverage.textHash(text),
            source: covered.source,
          ),
        ];
        source.data[('volume', stem)] = DafPage.fromJson(json);
      }
      const stored = 'אָלֶף בֵּית גִּימֶל דָּלֶת הֵא וָוו';
      final controller = DafHighlightController();
      addTearDown(controller.dispose);
      Future<String?> land(String match) async {
        final clean = cleanLineForSearch(stored);
        final fraction = matchFractionInLine(
          stored,
          match,
          matchOffset: clean.indexOf(match),
        );
        final word = dafWordAtFraction(stored, fraction)!;
        final location = await locateTalmudDaf(
          book(11, rashi),
          10,
          source,
          verifySource: verified,
          landsOn: (page) =>
              controller.landsOn(page, rashi, 10, [(word, word + 1)]),
        );
        return location?.ref.stem;
      }

      expect(await land('הא'), 'page-two');
      expect(await land('בית'), 'page-one');
      expect(await land('הא'), 'page-two');
    },
  );
  test('one source line split over pages selects first stable page and navigates between volumes', () async {
    final source = IndexedFixture({
      'volume-a': {
        'page-one': [
          span(11, rashi, 5, 10),
          span(11, rashi, 8, 10),
          span(11, rashi, 9, 11),
        ],
        'page-two': [span(11, rashi, 10, 20)],
      },
      'volume-b': {
        'arbitrary-page': [span(11, rashi, 50, 60)],
      },
    });
    final overlap = await locateTalmudDaf(
      book(11, rashi),
      10,
      source,
      verifySource: verified,
    );
    expect(overlap?.ref.stem, 'page-one');
    const saved = TalmudDafRef('volume-a', 'page-two');
    final restored = await locateTalmudDaf(
      book(11, rashi),
      10,
      source,
      preferredPage: saved,
      verifySource: verified,
    );
    expect(restored?.ref, saved);
    expect(restored?.sourceLine, 10);
    for (final (fraction, stem) in [(0.2, 'page-one'), (0.6, 'page-two')]) {
      final within = await locateTalmudDaf(
        book(11, rashi),
        10,
        source,
        intraLineFraction: fraction,
        verifySource: verified,
      );
      expect(within?.ref.stem, stem, reason: 'fraction $fraction of line 10');
    }
    final staleHint = await locateTalmudDaf(
      book(11, rashi),
      10,
      source,
      preferredPage: const TalmudDafRef('missing', 'page'),
      intraLineFraction: 0.8,
      verifySource: verified,
    );
    expect(staleHint?.ref, saved);
    for (final invalid in [
      const TalmudDafRef('missing', 'page-two'),
      const TalmudDafRef('volume-a', 'missing'),
      const TalmudDafRef('volume-b', 'arbitrary-page'),
      saved,
    ]) {
      final fallback = await locateTalmudDaf(
        book(11, rashi),
        10,
        source,
        preferredPage: invalid,
        verifySource: (entry) async {
          if (entry.firstLine == 10) throw StateError('Source changed');
          return verified(entry);
        },
      );
      expect(fallback?.ref, overlap?.ref);
    }
    final other = await locateTalmudDaf(
      book(11, rashi),
      55,
      source,
      verifySource: verified,
    );
    expect(other?.tract, 'volume-b');
    expect(other?.sourceLine, 55);
    final gap = await locateTalmudDaf(
      book(11, rashi),
      40,
      source,
      verifySource: verified,
    );
    expect(gap?.tract, 'volume-b');
    expect(gap?.sourceLine, 50);
  });
  test(
    'fractional navigation does not switch editions sharing a source line',
    () async {
      final source = IndexedFixture({
        '["edition-a","volume-1"]': {
          'first': [span(11, rashi, 5, 10)],
        },
        '["edition-a","volume-2"]': {
          'second': [span(11, rashi, 10, 20)],
        },
        '["edition-b","volume-1"]': {
          'other': [span(11, rashi, 5, 20)],
        },
      });
      final location = await locateTalmudDaf(
        book(11, rashi),
        10,
        source,
        intraLineFraction: 0.9,
        verifySource: verified,
      );
      expect(location?.ref.stem, 'second');
    },
  );
  test('exact source identity and alternate editions cannot fall back to matching tract title', () async {
    final source = IndexedFixture({
      'ברכות': {
        'ב-א': [span(11, 'ברכות', 5, 6)],
      },
    });
    final toc = [TocEntry(text: 'דף ב.', index: 0, level: 0)];
    expect(
      await locateTalmudDaf(
        book(12, 'ברכות'),
        5,
        source,
        toc: toc,
        verifySource: verified,
      ),
      isNull,
    );
    expect(
      await locateTalmudDaf(
        book(11, 'ברכות', source: BookSource.user),
        5,
        source,
        toc: toc,
        verifySource: verified,
      ),
      isNull,
    );
    expect(
      await locateTalmudDaf(
        book(11, 'ברכות').copyWith(versionTitle: 'other'),
        5,
        source,
        toc: toc,
        verifySource: verified,
      ),
      isNull,
    );
  });
  test(
    'stale source content or unavailable library cannot produce a source jump',
    () async {
      final source = IndexedFixture({
        'volume': {
          'page': [span(11, rashi, 5, 6)],
        },
      });
      var checks = 0;
      expect(
        await locateTalmudDaf(
          book(11, rashi),
          5,
          source,
          verifySource: (_) async {
            checks++;
            throw StateError('stale source or unavailable library');
          },
        ),
        isNull,
      );
      expect(checks, 1);
      await expectLater(
        verifiedFixedPageSourceLines(
          book(11, rashi),
          source.allPages.single,
          source,
          verifySource: (_) async => throw StateError('changed library'),
        ),
        throwsStateError,
      );
    },
  );
  test('visible source lines are verified for the selected commentary and changed page bytes fail', () async {
    final source = IndexedFixture({
      'volume': {
        'page': [span(11, rashi, 5, 6), span(12, tosafot, 50, 90)],
      },
    });
    final ids = <int>[];
    final lines = await verifiedFixedPageSourceLines(
      book(11, rashi),
      source.allPages.single,
      source,
      verifySource: (s) async {
        ids.add(s.bookId);
        return BookProtection.none;
      },
    );
    expect(lines, [5, 6]);
    expect(ids, [11]);
    source.data[('volume', 'page')] = DafPage(
      tract: 'volume',
      page: 'page',
      width: 100,
      height: 150,
      boldEm: 1,
      leadEm: 1,
      elements: [
        DafElement(classes: ['line', 't'], runs: [const DafRun('changed', [])]),
      ],
    );
    expect(
      await locateTalmudDaf(book(11, rashi), 5, source, verifySource: verified),
      isNull,
    );
  });
  test(
    'inverse index scans once and cached book/page lookups are immutable',
    () {
      final source = IndexedFixture({
        'volume': {
          'page-one': [span(11, rashi, 5, 6)],
          'page-two': [span(11, rashi, 7, 8)],
        },
      });
      final counted = CountedCoverage(source.records);
      final index = FixedPageSourceIndex(
        DafSourceCoverage(counted),
        source.allPages,
      );
      final reads = counted.reads, entries = index.forBook(book(11, rashi));
      for (var i = 0; i < 100; i++) {
        expect(identical(index.forBook(book(11, rashi)), entries), isTrue);
        index.onPage(book(11, rashi), source.allPages.first);
      }
      expect(counted.reads, reads);
      expect(() => entries.clear(), throwsUnsupportedError);
    },
  );
  test(
    'selected-book print limits count unique mapped lines across pages',
    () async {
      final source = IndexedFixture({
        'volume': {
          'page-one': [span(11, rashi, 0, 20)],
          'page-two': [span(11, rashi, 20, 39)],
          'page-three': [span(11, rashi, 40, 40)],
        },
      });
      final location = await locateTalmudDaf(
        book(11, rashi),
        0,
        source,
        verifySource: verified,
      );
      expect(
        talmudDafPrintRangeFitsLimit(location!.map, [0, 1], 100, 40),
        isTrue,
      );
      expect(
        talmudDafPrintRangeFitsLimit(location.map, [0, 1, 2], 100, 40),
        isFalse,
      );
    },
  );
  test(
    'entry book cannot exempt protected secondary content from output guards',
    () async {
      final source = IndexedFixture({
        'volume': {
          'page': [span(11, rashi, 0, 1), span(12, tosafot, 0, 40)],
        },
      });
      expect(
        await locateTalmudDaf(
          book(11, rashi),
          0,
          source,
          verifySource: verified,
        ),
        isNotNull,
      );
      final policy = DafOutputPolicy(
        source.coverage,
        resolve: (s) async => BookProtection(level: s.bookId == 12 ? 2 : 0),
      );
      await policy.include(await source.load(source.allPages.single));
      expect(policy.requireCopy, throwsStateError);
      expect(policy.requirePrint, throwsStateError);
      expect(policy.protection.allowsPdfExport, isFalse);
    },
  );
  test('commentary display preference stays independent from base and other commentaries', () async {
    final a = book(11, rashi), b = book(12, tosafot), base = book(10, 'ברכות');
    await FixedPagePreferences.save(a, true);
    await FixedPagePreferences.save(b, false);
    expect(FixedPagePreferences.get(a), isTrue);
    expect(FixedPagePreferences.get(b), isFalse);
    expect(FixedPagePreferences.get(base), isNull);
  });
}
