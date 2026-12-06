import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';
import 'package:otzaria/plugins/bridge/plugin_reference_resolver.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/utils/text/ref_key.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';

import '../test_helpers/memory_cache_provider.dart';

class _DataRepository extends Mock implements DataRepository {}

void main() {
  const titles = {
    330: 'משנה תורה, הלכות תרומות',
    331: 'משנה תורה, הלכות ביכורים',
    4222: 'כסף משנה על משנה תורה, הלכות תרומות',
    5305: 'סדר משנה על משנה תורה, הלכות תרומות',
  };
  const lineRefs = {
    330: 'משנה תורה, הלכות תרומות, ה, יח',
    331: 'משנה תורה, הלכות ביכורים, ה, יח',
    4222: 'כסף משנה על משנה תורה, הלכות תרומות, ה, יח',
    5305: 'סדר משנה על משנה תורה, הלכות תרומות, ה, יח',
  };
  const shortQuery = 'רמב"ם בפ"ה מהל\' תרומות הי"ח';
  final repositories = <FindRefRepository>[];
  final keys = <String>[];

  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Settings.init(cacheProvider: MemoryCacheProvider()));
  setUp(keys.clear);
  tearDown(() {
    for (final repository in repositories) {
      repository.disposeForTesting();
    }
    repositories.clear();
  });

  FindRefRepository repository({
    bool literalLine = false,
    bool literalToc = false,
    bool commentatorToc = false,
    bool ambiguousCommentator = false,
  }) {
    final instance = FindRefRepository(
      dataRepository: _DataRepository(),
      respectHiddenLibrary: false,
      isReferenceBooksCacheLoaded: () => true,
      warmUpReferenceBooksCache: () async {},
      searchReferenceBooks: (query, {int limit = 50}) => [
        for (final bookId in switch (query) {
          'רמבם' => [331, 330],
          'משנה תורה הלכות תרומות' => [331, 330],
          'רמבם הלכות תרומות' => [5305, 330],
          'רמבם תרומות' => [5305, 330],
          'כסף משנה הלכות תרומות' when ambiguousCommentator => [4222, 5305],
          'כסף משנה' || 'כסף משנה תרומות' => [4222],
          _ => <int>[],
        })
          ReferenceBookHit(
            bookId: bookId,
            title: titles[bookId]!,
            normalizedTitle: normalizeForFindRefMatch(titles[bookId]!),
            filePath: '',
            fileType: 'txt',
            matchRank: 3,
            matchedTerm: query,
            orderIndex: bookId.toDouble(),
          ),
      ],
      getAllUserBooks: () async => [
        (
          id: 330,
          title: titles[330]!,
          filePath: null,
          fileType: 'txt',
          orderIndex: 0,
          folderTitles: <String>[],
        ),
      ],
      getUserBookTocEntries: (_, title, {queryTokens}) async => [
        if (queryTokens?.join(' ') == 'פרק ה הלכה יח')
          {'reference': '$title פרק ה הלכה יח', 'segment': 17, 'level': 2},
      ],
      getAltStructureBookIds: () async => const [],
      getAllAltTocFlatEntries: () async => const [],
      getCategoryPath: (_) async => '',
      getCategoryPathSync: (_) => '',
      getTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async => [
        if (commentatorToc &&
            bookId == 4222 &&
            queryTokens?.firstOrNull == 'פרק') ...[
          {
            'reference': '$bookTitle פרק ב הלכה ה',
            'segment': 21,
            'level': 2,
            'dbLineId': 200001,
          },
          {
            'reference': '$bookTitle פרק ה',
            'segment': 50,
            'level': 1,
            'dbLineId': 200002,
            'partialMatch': true,
          },
          {
            'reference': '$bookTitle סימן ה סעיף ה',
            'segment': 51,
            'level': 2,
            'dbLineId': 200003,
          },
          {
            'reference': '$bookTitle פרק ה הלכה ה',
            'segment': 55,
            'level': 2,
            'dbLineId': 200004,
          },
        ],
        if (literalToc &&
            bookId == 330 &&
            queryTokens?.join(' ') == 'בפה מהל היח')
          {
            'reference': '$bookTitle בפה מהל היח',
            'segment': 913,
            'level': 2,
            'dbLineId': 90002,
          },
      ],
      resolveLineRefs: (bookIds, key) async {
        keys.add(key);
        return {
          for (final bookId in bookIds)
            if (literalLine && bookId == 330 && key == 'בפה מהל היח')
              bookId: (
                lineIndex: 913,
                lineId: 90001,
                heRef: '${titles[bookId]}, בפה, מהל, היח',
              )
            else if (!(commentatorToc && bookId == 4222))
              if (lineRefs[bookId] case final heRef?)
                if (buildLineRefKey(heRef, [titles[bookId]!]) == key)
                  bookId: (
                    lineIndex: 112,
                    lineId: 100000 + bookId,
                    heRef: heRef,
                  ),
        };
      },
    );
    repositories.add(instance);
    return instance;
  }

  test('6505 expands quoted chapter before named laws', () {
    expect(
      parseNamedLawsCitation(shortQuery),
      (book: 'רמב"ם', section: 'תרומות', chapter: 'ה', halakha: 'יח'),
      reason: '6505 reported chapter-before-section abbreviation',
    );
  });

  test('6505 keeps multiword laws and Hebrew quotation marks', () {
    expect(
      parseNamedLawsCitation('רמב״ם בפט״ז מהל׳ מאכלות אסורות ה״ג'),
      (book: 'רמב״ם', section: 'מאכלות אסורות', chapter: 'טז', halakha: 'ג'),
      reason: '6505 multiword section and quoted numeral',
    );
  });

  test('6505 accepts explicit laws markers without a bet prefix', () {
    for (final marker in ["הל'", 'הל׳', 'הלכות', 'מהלכות']) {
      expect(
        parseNamedLawsCitation('רמב"ם פ"ה $marker תרומות הי"ח'),
        (book: 'רמב"ם', section: 'תרומות', chapter: 'ה', halakha: 'יח'),
        reason: '6505 explicit named-laws marker: $marker',
      );
    }
  });

  test('6505 locates Rambam through the repository', () async {
    final results = await repository().findRefs(shortQuery);
    expect(results, isNotEmpty, reason: '6505 Rambam source must resolve');
    expect(results.first.bookId, 330);
    expect(results.first.sourceLineId, 100330);
    expect(results.first.segment, 112);
    expect(results.first.isSourceLine, isTrue);
    expect(results.first.reference, lineRefs[330]);
    expect(keys, contains('ה יח'));
    expect(results.map((result) => result.bookId), [330]);
  });

  test('6505 a Rambam citation ignores ambiguous catalog aliases', () async {
    for (final name in ['רמב״ם', 'הרמב״ם', 'משנה תורה']) {
      final results = await repository().findRefs(
        '$name בפ״ה מהל׳ תרומות הי״ח',
      );
      expect(results.map((ref) => ref.sourceLineId), [100330], reason: name);
    }
  });

  test('6505 locates a commentator through the repository', () async {
    final results = await repository().findRefs(
      'כסף משנה בפ"ה מהל\' תרומות הי"ח',
    );
    expect(results, isNotEmpty, reason: '6505 commentator source must resolve');
    expect(results.first.bookId, 4222);
    expect(results.first.sourceLineId, 104222);
    expect(results.first.reference, lineRefs[4222]);
  });

  test(
    '6505 concurrent plugin entry keeps both abbreviated searches',
    () async {
      final resolve = buildPluginReferenceResolver(repository());
      final results = await Future.wait([
        resolve(shortQuery),
        resolve('כסף משנה בפ"ה מהל\' תרומות הי"ח'),
      ]);
      expect(results[0], isNotEmpty, reason: '6505 concurrent Rambam source');
      expect(
        results[1],
        isNotEmpty,
        reason: '6505 concurrent commentator source',
      );
      expect(results[0].map((r) => (r.source.wireKey, r.bookId, r.index)), [
        ('o', 330, 112),
      ]);
      expect(results[1].map((r) => (r.source.wireKey, r.bookId, r.index)), [
        ('o', 4222, 112),
      ]);
    },
  );

  test('6505 leaves incomplete and invalid location forms literal', () {
    for (final query in [
      '',
      'רמבם בפה מהל תרומות היח',
      'רמב"ם בפ"ה תרומות הי"ח',
      'רמב"ם בפ"ה מהל\' הי"ח',
      'רמב"ם בפ"ה מהל\' תרומות',
      'רמב"ם תרומות הי"ח',
      'רמב"ם פא"ב מהל\' תרומות הי"ח',
      'רמב"ם בפ"ה מהל\' תרומות הי"י',
      'רמב"ם בפ"ה מהל\' תרומות מי"ח',
      'רמב"ם בפ"ה מהלך תרומות הי"ח',
      'תהלים פ"ה',
      'פ״ה מהל׳ תרומות הי״ח',
      'רמב״ם בפ״ה מהל׳ תרומות הי״ח בפ״א מהל׳ שבת ה״א',
      'רמב״ם בפ״ה מהל׳ תרומות הי״ח וכן בפ״א מהל׳ שבת ה״א',
      'רמב״ם xפ״ה מהל׳ תרומות הי״ח',
      'רמב״ם בפ״ה מהל׳ תרומות הי״חא',
      'תהלים קיט מ"ג',
    ]) {
      expect(parseNamedLawsCitation(query), isNull, reason: query);
    }
  });

  test(
    '6505 equivalent aliases for distinct commentators stay ambiguous',
    () async {
      final results = await repository(ambiguousCommentator: true).findRefs(
        'כסף משנה בפ״ה מהל׳ תרומות הי״ח',
      );
      expect(results, isEmpty);
    },
  );

  test('6505 chapter and halakha must both match their own position', () async {
    final results = await repository(commentatorToc: true).findRefs(
      'כסף משנה בפ״ה מהל׳ תרומות ה״ה',
    );
    expect(results.map((ref) => ref.sourceLineId), [200004]);
  });

  test(
    '6505 incomplete or unrelated TOC results cannot replace empty',
    () async {
      final repo = repository(commentatorToc: true);
      for (final query in [
        'כסף משנה בפ״ה מהל׳ תרומות הצ״ט',
        'כסף משנה בפ״ה מהל׳ תרומה ה״ה',
        'כסף משנה בפ״ה מהל׳ התרומות ה״ה',
        'תהלים פ״ה מהל׳ תרומות ה״ה',
        'משנה פ״ה מהל׳ תרומות ה״ה',
        'רמב״ם על משנה פ״ה מהל׳ תרומות ה״ה',
        'כסף משנה בפ״ה מהל׳ תרומות ה״ה בפ״א מהל׳ שבת ה״א',
        'כסף משנה בפ״ה מהל׳ תרומות ה״ה ד״ה וכתב',
      ]) {
        expect(await repo.findRefs(query), isEmpty, reason: query);
      }
    },
  );

  test('6505 a citation inside dibbur text stays literal', () async {
    final repo = repository(commentatorToc: true);
    final results = await repo.findRefs('כסף משנה ד״ה בפ״ה מהל׳ תרומות ה״ה');
    expect(results.map((ref) => ref.sourceLineId), [0]);
    expect(keys, isEmpty);
  });

  test('6505 exact literal line keeps precedence over expansion', () async {
    final results = await repository(literalLine: true).findRefs(shortQuery);
    expect(results.first.sourceLineId, 90001);
    expect(results.first.segment, 913);
    expect(keys, isNot(contains('ה יח')));
  });

  test('6505 complete literal TOC keeps precedence over expansion', () async {
    final results = await repository(literalToc: true).findRefs(shortQuery);
    expect(results.first.segment, 913);
    expect(results.first.isSourceLine, isFalse);
    expect(results.first.reference, '${titles[330]} בפה מהל היח');
    expect(keys, isNot(contains('ה יח')));
  });

  test(
    '6505 full-word chapter before section keeps its existing target',
    () async {
      final results = await repository().findRefs('רמבם פרק ה תרומות הלכה י"ח');
      expect(results.first.bookId, 330);
      expect(results.first.sourceLineId, 100330);
      expect(results.first.reference, lineRefs[330]);
    },
  );
}
