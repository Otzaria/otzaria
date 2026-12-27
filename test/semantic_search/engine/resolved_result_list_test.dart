import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/semantic_search/engine/resolved_result_list.dart';
import 'package:otzaria/semantic_search/engine/vector_line_resolver.dart';
import 'package:otzaria_search/semantic_search.dart';

HybridHit _hit(
  int book,
  int line, {
  double score = 0.01,
  String source = 'semantic',
  List<(int, int, int?)> merged = const [],
}) => HybridHit.fromJson({
  'book_id': book,
  'line_index': line,
  'line_id': source == 'semantic' ? null : book * 1000 + line,
  'source': source,
  'score': score,
  'lexical_score': source == 'semantic' ? null : 1.0,
  'semantic_score': source == 'lexical' ? null : 0.9,
  'window': source == 'lexical' ? null : 0,
  'merged_count': merged.length + 1,
  'merged': [
    for (final (book, line, window) in merged)
      {
        'book_id': book,
        'line_index': line,
        'semantic_score': window == null ? null : 0.8,
        'window': window,
      },
  ],
});

/// מנוע שמחזיר עמודים מתוך [list], ורושם כמה תוצאות התבקשו.
class _Engine {
  _Engine(this.list, {this.groupCount});

  final List<HybridHit> list;
  final int? groupCount;
  final asked = <(int, int)>[];

  Future<HybridSearchResult> page(int offset, int k) async {
    asked.add((offset, k));
    final end = (offset + k).clamp(0, list.length);
    final result = HybridSearchResult.fromJson({
      'hits': const <Object>[],
      'total': list.fold<int>(0, (sum, hit) => sum + hit.mergedCount),
      'group_count': groupCount,
      'mode': 'hybrid',
      'semantic_available': true,
      'semantic_skipped': false,
      'fallback_reason': null,
      'generation': 1,
      'fulltext_total': 0,
      'fulltext_candidates': 0,
      'truncated': false,
      'has_more': end < list.length,
      'latency_ms': 0,
    });
    result.hits.addAll(list.sublist(offset, end));
    return result;
  }
}

/// השורה `line` של ספר היא `line + shift` במסד; `null` — הטקסט נעלם.
Future<List<ResolvedPlace>> Function(List<HitPlace>) _library(
  int? Function(int book, int line) lineOf, {
  int Function(int book, int line)? keyOf,
}) =>
    (places) async => [
      for (final (:book, :line, :window) in places)
        () {
          LiveLine live(int at) => (
            id: book * 1000 + at,
            line: at,
            window: 0,
            key: keyOf?.call(book, at) ?? book * 1000 + at,
          );
          final at = window == null ? null : lineOf(book, line);
          return (here: live(line), match: at == null ? null : live(at));
        }(),
    ];

List<(int, int)> _places(ShownPage page) => [
  for (final hit in page.hits) (hit.at.book, hit.at.line),
];

void main() {
  test('dropped lines are replaced from the rest of the list', () async {
    final engine = _Engine([for (var i = 0; i < 40; i++) _hit(1, i)]);
    final list = ResolvedResultList(
      resolve: _library((_, line) => line.isEven ? line + 100 : null),
      grouping: HybridGrouping.none,
    );
    final first = await list.page(0, 5, engine.page);
    expect(_places(first), [for (var i = 0; i < 5; i++) (1, 100 + 2 * i)]);
    expect(first.hasMore, isTrue);
    final all = [...first.hits];
    for (var page = first; page.hasMore;) {
      page = await list.page(all.length, 5, engine.page);
      all.addAll(page.hits);
      expect(page.total, greaterThanOrEqualTo(20));
    }
    expect(
      [for (final hit in all) hit.at.line],
      [
        for (var i = 0; i < 20; i++) 100 + 2 * i,
      ],
    );
  });

  test('a line found by words stays although its vector is gone', () async {
    final list = ResolvedResultList(
      resolve: _library((_, _) => null),
      grouping: HybridGrouping.none,
    );
    final page = await list.page(
      0,
      5,
      _Engine([
        _hit(1, 3, source: 'both'),
        _hit(1, 4, source: 'lexical'),
        _hit(1, 5),
      ]).page,
    );
    expect(_places(page), [(1, 3), (1, 4)]);
    expect(page.hits.first.source, HybridSource.lexical);
    expect(page.hits.first.semanticScore, isNull);
    expect(page.total, 2);
  });

  test('two places that moved onto one line show it once', () async {
    final list = ResolvedResultList(
      resolve: _library((_, line) => 7),
      grouping: HybridGrouping.none,
    );
    final page = await list.page(
      0,
      5,
      _Engine([_hit(1, 3), _hit(1, 4)]).page,
    );
    expect(_places(page), [(1, 7)]);
  });

  test('lines whose texts are no longer the same leave their group', () async {
    final list = ResolvedResultList(
      resolve: _library(
        (book, line) => book == 4 ? null : line,
        keyOf: (book, line) => book < 3 ? 11 : book * 11,
      ),
      grouping: HybridGrouping.identicalText,
    );
    final page = await list.page(
      0,
      5,
      _Engine([
        _hit(1, 0, merged: [(2, 0, 0), (3, 0, 0), (4, 0, 0)]),
      ], groupCount: 1).page,
    );
    expect(_places(page), [(1, 0), (3, 0)]);
    expect(page.hits.first.count, 2);
    expect(page.hits.first.merged.map((m) => m.book), [2]);
    expect((page.groupCount, page.total), (2, 3));
  });

  group('lines of personal books', () {
    const mine = 1 << 51;
    ResolvedResultList list({
      required List<int> places,
    }) => ResolvedResultList(
      resolve: _library((_, line) => line),
      grouping: HybridGrouping.none,
      personal: [
        for (final (i, place) in places.indexed)
          (place: place, line: (book: mine, line: i, id: mine + i)),
      ],
    );
    final engine = [
      for (var i = 1; i <= 12; i++) _hit(1, i, score: 1 / (60 + i)),
    ];

    test('stand where their place in the word search puts them', () async {
      final shown = list(places: const [1, 7, 400]);
      final first = await shown.page(0, 5, _Engine(engine).page);
      expect(_places(first), [(1, 1), (1, 2), (mine, 0), (1, 3), (1, 4)]);
      expect((first.total, first.hasMore), (15, true));
      final rest = await shown.page(5, 20, _Engine(engine).page);
      expect(
        [
          for (final (book, line) in _places(rest))
            if (book == mine) line,
        ],
        [
          1,
          2,
        ],
      );
      expect(_places(rest).last, (mine, 2));
      expect((rest.hits.length, rest.hasMore), (10, false));
    });

    test('are the whole list when only they are searched', () async {
      final page = await list(
        places: const [0, 1],
      ).page(0, 5, _Engine(const []).page);
      expect(_places(page), [(mine, 0), (mine, 1)]);
      expect((page.total, page.hasMore), (2, false));
    });

    test('stand by their books when the list follows the books', () async {
      const last = mine + 1;
      final shown = ResolvedResultList(
        resolve: _library((_, line) => line),
        grouping: HybridGrouping.none,
        ranks: const {1: 1, mine: 2, 3: 3, last: 4},
        personal: const [
          (place: 0, line: (book: mine, line: 0, id: mine)),
          (place: 1, line: (book: mine, line: 1, id: mine + 1)),
          (place: 2, line: (book: last, line: 0, id: last)),
        ],
      );
      final engine = _Engine([
        for (final (i, book) in const [1, 1, 1, 3, 3].indexed) _hit(book, i),
      ]);
      final pages = [
        for (var at = 0; at < 9; at += 3) await shown.page(at, 3, engine.page),
      ];
      expect(
        [for (final page in pages) ..._places(page)],
        [
          (1, 0),
          (1, 1),
          (1, 2),
          (mine, 0),
          (mine, 1),
          (3, 3),
          (3, 4),
          (last, 0),
        ],
      );
      expect((pages.last.total, pages.last.hasMore), (8, false));
    });
  });

  group('foundational books', () {
    double score(int rank) => 1 / (60 + rank);

    test('rise by a small bonus, also from past the page', () async {
      final engine = _Engine([
        for (var i = 1; i <= 60; i++) _hit(i == 25 ? 9 : 1, i, score: score(i)),
      ]);
      final list = ResolvedResultList(
        resolve: _library((_, line) => line),
        grouping: HybridGrouping.none,
        foundational: const {9},
      );
      final pages = [
        for (var i = 0; i < 6; i++) await list.page(10 * i, 10, engine.page),
      ];
      final lines = [
        for (final page in pages)
          for (final hit in page.hits) hit.at.line,
      ];
      // 1/85 + 0.002 falls between ranks 12 and 13
      expect(lines.indexOf(25), 12);
      expect(lines.toSet(), {for (var i = 1; i <= 60; i++) i});
      expect(lines.length, 60);
      expect(pages.last.hasMore, isFalse);
    });

    test('come first among equal scores', () async {
      final list = ResolvedResultList(
        resolve: _library((_, line) => line),
        grouping: HybridGrouping.none,
        foundational: const {9},
      );
      final page = await list.page(
        0,
        3,
        _Engine([
          _hit(1, 1, score: 0.012),
          _hit(1, 2, score: 0.01),
          _hit(9, 3, score: 0.01),
        ]).page,
      );
      expect(_places(page), [(9, 3), (1, 1), (1, 2)]);
    });
  });

  test('a new ranking moves only what was not shown', () async {
    const mine = 1 << 51;
    double score(int rank) => 1 / (60 + rank);
    ResolvedResultList list([List<ShownHit> shown = const []]) =>
        ResolvedResultList(
          resolve: _library((_, line) => line == 7 ? null : line),
          grouping: HybridGrouping.none,
          foundational: const {9},
          personal: const [
            (place: 1, line: (book: mine, line: 0, id: mine)),
            (place: 15, line: (book: mine, line: 1, id: mine + 1)),
          ],
          shown: shown,
        );
    final before = list();
    final first = await before.page(
      0,
      5,
      _Engine([
        for (var i = 1; i <= 30; i++) _hit(i == 12 ? 9 : 1, i, score: score(i)),
      ]).page,
    );
    expect(_places(first), [(1, 1), (1, 2), (mine, 0), (9, 12), (1, 3)]);

    // the list turned over: line 30 is the best now
    final turned = _Engine([
      for (var i = 1; i <= 30; i++)
        _hit(31 - i == 12 ? 9 : 1, 31 - i, score: score(i)),
    ]);
    final after = list(before.shownBefore(5));
    final all = [...first.hits];
    late ShownPage page;
    do {
      page = await after.page(all.length, 5, turned.page);
      all.addAll(page.hits);
    } while (page.hasMore);
    final places = [for (final hit in all) (hit.at.book, hit.at.line)];
    expect(places.take(8), [..._places(first), (1, 30), (1, 29), (1, 28)]);
    expect(places.toSet(), hasLength(places.length));
    expect(places, hasLength(31));
    expect(places, containsAll([(mine, 1), (1, 4), (1, 6)]));
    expect(page.total, 31);
  });
}
