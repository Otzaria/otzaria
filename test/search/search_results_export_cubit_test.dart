import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/search/bloc/search_results_export_cubit.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/utils/search_result_book_display.dart';
import 'package:otzaria/search/utils/search_results_export_formatter.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import 'search_results_export_test_support.dart';

void main() {
  const request = SearchEngineRequest(
    query: 'אור עולם',
    facets: ['/הלכה/id:5'],
    limit: 50,
    order: ResultsOrder.catalogue,
    searchMode: SearchMode.advanced,
    distance: 4,
    negativeQuery: 'חשך',
    negativeDistance: 3,
    scope: SearchScope.sameSection,
    negativeScope: SearchScope.sameParagraph,
    wordMatchMode: WordMatchMode.atLeast,
    wordMatchCount: 2,
    customSpacing: {'0-1': '2'},
    negativeCustomSpacing: {'0-1': '1'},
    alternativeWords: {
      0: ['אורה'],
    },
    negativeAlternativeWords: {
      0: ['חושך'],
    },
    searchOptions: {
      'אור_0': {'קידומות': true},
    },
    negativeSearchOptions: {
      'חשך_0': {'סיומות': true},
    },
    matchNikud: true,
    matchTaamim: true,
    grouping: ResultGrouping.identicalText,
    anyOrder: true,
    cancelRequestId: -100,
    expectedSnapshot: 'original-index',
  );

  SearchResultsExportCubit create(
    ExportTestRepository repository, {
    int total = 3,
    int pageSize = 2,
    int maxResults = 50000,
    int maxCharacters = 5 * 1024 * 1024,
    bool truncated = false,
    Future<String?> Function(SearchResult)? format,
  }) {
    final export = SearchResultsExportCubit(
      query: request.query,
      total: total,
      request: request,
      repository: repository,
      formatResult: format ?? (result) async => result.reference,
      pageSize: pageSize,
      maxResults: maxResults,
      maxCharacters: maxCharacters,
      truncated: truncated,
    );
    addTearDown(export.close);
    return export;
  }

  test('כל 451 המופעים נשמרים לפי הסדר גם אחרי העמוד הראשון', () async {
    final all = List.generate(451, exportResult);
    final repository = ExportTestRepository(
      (request) async => all.skip(request.offset).take(request.limit).toList(),
    );
    final export = create(repository, total: all.length, pageSize: 200);

    await export.load();

    expect(repository.pages.map((page) => page.offset), [0, 200, 400]);
    expect(repository.pages.map((page) => page.limit), [200, 200, 51]);
    expect(export.state.collected, all.length);
    expect(export.state.isLoading, isFalse);
    expect(export.state.isPartial, isFalse);
    expect(
      export.state.text.split('\n\n'),
      List.generate(451, (number) => 'סימן $number'),
    );
    // קריאה חוזרת אינה משכפלת את התוכן או פותחת שוב את העמודים.
    await export.load();
    expect(repository.pages, hasLength(3));
  });

  test('צילום האפשרויות נשמר, איחוד מורחב וביטול מקבל מזהה נפרד', () async {
    final repository = ExportTestRepository((_) async => [exportResult(1)]);
    await create(repository, total: 1).load();
    final page = repository.pages.single;
    expect(page.query, request.query);
    expect(page.facets, request.facets);
    expect(page.order, request.order);
    expect(page.searchMode, request.searchMode);
    expect(page.distance, request.distance);
    expect(page.negativeQuery, request.negativeQuery);
    expect(page.negativeDistance, request.negativeDistance);
    expect(page.scope, request.scope);
    expect(page.negativeScope, request.negativeScope);
    expect(page.wordMatchMode, request.wordMatchMode);
    expect(page.wordMatchCount, request.wordMatchCount);
    expect(page.customSpacing, request.customSpacing);
    expect(page.negativeCustomSpacing, request.negativeCustomSpacing);
    expect(page.alternativeWords, request.alternativeWords);
    expect(page.negativeAlternativeWords, request.negativeAlternativeWords);
    expect(page.searchOptions, request.searchOptions);
    expect(page.negativeSearchOptions, request.negativeSearchOptions);
    expect(page.matchNikud, isTrue);
    expect(page.matchTaamim, isTrue);
    expect(page.anyOrder, isTrue);
    expect(page.expectedSnapshot, 'original-index');
    expect(page.grouping, isNull);
    expect(page.cancelRequestId, isNotNull);
    expect(page.cancelRequestId, isNot(request.cancelRequestId));
    expect(request.grouping, ResultGrouping.identicalText);
  });

  test('כפילות בין עמודים מוסרת ומסומנת בלי להזיז את ה-offset לאחור', () async {
    final pages = [
      [exportResult(1), exportResult(2)],
      [exportResult(2), exportResult(3)],
      [exportResult(4)],
    ];
    final repository = ExportTestRepository((r) async => pages[r.offset ~/ 2]);
    final export = create(repository, total: 5);
    await export.load();
    expect(repository.pages.map((r) => r.offset), [0, 2, 4]);
    expect(export.state.text.split('\n\n'), [
      'סימן 1',
      'סימן 2',
      'סימן 3',
      'סימן 4',
    ]);
    expect(export.state.collected, 4);
    expect(export.state.warnings, {SearchResultsExportWarning.missingResults});
  });

  test('אותה שורה בשני ספרים נשמרת כשני מקורות', () async {
    final repository = ExportTestRepository(
      (_) async => [
        exportResult(1, filePath: 'id:1'),
        exportResult(1, filePath: 'id:2'),
      ],
    );
    final export = create(repository, total: 2);
    await export.load();
    expect(export.state.collected, 2);
    expect(export.state.isPartial, isFalse);
  });

  for (final remaining in [
    <SearchResult>[],
    [exportResult(3)],
  ]) {
    test(
      'עמוד קצר מסמן את הפלט החסר ולא מציג הצלחה מלאה: ${remaining.length}',
      () async {
        final repository = ExportTestRepository(
          (r) async =>
              r.offset == 0 ? [exportResult(1), exportResult(2)] : remaining,
        );
        final export = create(repository, total: 5);
        await export.load();
        expect(export.state.collected, 2 + remaining.length);
        expect(export.state.warnings, {
          SearchResultsExportWarning.missingResults,
        });
        expect(repository.pages, hasLength(2));
      },
    );
  }

  test('שינוי דור משאיר רק את העמוד המאומת ומסמן ייצוא חלקי', () async {
    final repository = ExportTestRepository((r) async {
      if (r.offset > 0) throw const SearchSnapshotChanged();
      return [exportResult(1), exportResult(2)];
    });
    final export = create(repository);
    await export.load();
    expect(export.state.text, 'סימן 1\n\nסימן 2');
    expect(export.state.warnings, {SearchResultsExportWarning.indexChanged});
    expect(export.state.isLoading, isFalse);
  });

  test('החלפת מקור בזמן בדיקת הגנת הספר משמיטה את העמוד האחרון', () async {
    var sourceChanged = false;
    final protectionRequested = Completer<void>();
    final protection = Completer<BookProtection>();
    final results = List.generate(3, (i) => exportResult(i + 1));
    final repository =
        ExportTestRepository(
            (r) async => results.skip(r.offset).take(r.limit).toList(),
          )
          ..onVerifySnapshot = (expected) async {
            expect(expected, request.expectedSnapshot);
            if (sourceChanged) throw const SearchSnapshotChanged();
          };
    final formatter = SearchResultsExportFormatter(
      settings: SettingsState.initial(),
      unavailableText: 'טקסט לא זמין',
      loadDisplay: (_) async => SearchResultBookDisplay.general,
      loadProtection: (result) async {
        if (result.segment != BigInt.from(3)) return BookProtection.none;
        protectionRequested.complete();
        return protection.future;
      },
    );
    final export = create(repository, format: formatter.format);

    final loading = export.load();
    await protectionRequested.future;
    sourceChanged = true;
    protection.complete(BookProtection.none);
    await loading;

    expect(export.state.collected, 2);
    expect(export.state.text, contains('תוכן 1'));
    expect(export.state.text, contains('תוכן 2'));
    expect(export.state.text, isNot(contains('תוכן 3')));
    expect(export.state.warnings, {SearchResultsExportWarning.indexChanged});
  });

  test('ביטול בעת אימות העמוד משאיר רק עמודים שאומתו', () async {
    final verificationStarted = Completer<void>();
    final verification = Completer<void>();
    var checked = 0;
    final results = List.generate(3, (i) => exportResult(i + 1));
    final repository =
        ExportTestRepository(
            (r) async => results.skip(r.offset).take(r.limit).toList(),
          )
          ..onVerifySnapshot = (_) async {
            if (++checked == 1) return;
            verificationStarted.complete();
            await verification.future;
          };
    final export = create(repository);
    final loading = export.load();
    await verificationStarted.future;
    await export.cancel();
    verification.complete();
    await loading;

    expect(export.state.collected, 2);
    expect(export.state.text, 'סימן 1\n\nסימן 2');
    expect(export.state.warnings, {SearchResultsExportWarning.cancelled});
  });

  test('כשל אחרי עמוד ראשון שומר את מה שנאסף עם סיבת החלקיות', () async {
    final repository = ExportTestRepository((r) async {
      if (r.offset > 0) throw StateError('read failed');
      return [exportResult(1), exportResult(2)];
    });
    final export = create(repository);
    await export.load();
    expect(export.state.collected, 2);
    expect(export.state.warnings, {SearchResultsExportWarning.failed});
  });

  test('ביטול בזמן שליפת עמוד מיידי ואינו מבטל את החיפוש המוצג', () async {
    final pending = Completer<List<SearchResult>>();
    final started = Completer<void>();
    final repository = ExportTestRepository((r) async {
      if (r.offset == 0) return [exportResult(1), exportResult(2)];
      started.complete();
      return pending.future;
    });
    final export = create(repository);
    final loading = export.load();
    await started.future;
    await export.cancel();
    expect(export.state.isLoading, isFalse);
    expect(export.state.text, 'סימן 1\n\nסימן 2');
    expect(export.state.warnings, {SearchResultsExportWarning.cancelled});
    expect(repository.cancelled, [repository.pages.first.cancelRequestId]);
    expect(repository.cancelled, isNot(contains(request.cancelRequestId)));

    pending.complete([exportResult(3)]);
    await loading;
    expect(export.state.collected, 2);
    expect(export.state.text, isNot(contains('סימן 3')));
  });

  test('ביטול בזמן פורמט אינו מצרף תוצאה מאוחרת', () async {
    final formatting = Completer<String>();
    final started = Completer<void>();
    final repository = ExportTestRepository((_) async => [exportResult(1)]);
    final export = create(
      repository,
      total: 1,
      format: (_) {
        started.complete();
        return formatting.future;
      },
    );
    final loading = export.load();
    await started.future;
    await export.cancel();
    formatting.complete('late');
    await loading;
    expect(export.state.collected, 0);
    expect(export.state.text, isEmpty);
    expect(export.state.warnings, {SearchResultsExportWarning.cancelled});
  });

  test('סגירה מבטלת את הבקשה ועמוד מאוחר אינו פולט state אחרי close', () async {
    final pending = Completer<List<SearchResult>>();
    final repository = ExportTestRepository((_) => pending.future);
    final export = create(repository);
    final loading = export.load();
    await export.close();
    expect(repository.cancelled, hasLength(1));
    pending.complete([exportResult(1)]);
    await loading;
    expect(export.isClosed, isTrue);
    expect(export.state.collected, 0);
  });

  test('טקסט חסר, טקסט מיושן וספירה חלקית אינם נעלמים מהדיווח', () async {
    final repository = ExportTestRepository(
      (_) async => [
        exportResult(1, text: '', status: TextStatus.unavailable),
        exportResult(2, status: TextStatus.stale),
      ],
    );
    final export = create(repository, total: 2, truncated: true);
    await export.load();
    expect(export.state.collected, 2);
    expect(export.state.text, contains('סימן 1'));
    expect(export.state.warnings, {
      SearchResultsExportWarning.truncated,
      SearchResultsExportWarning.unavailableText,
    });
  });

  test('תקציב הטקסט נעצר בגבול מופע ומסמן פלט חלקי בלי לחתוך אותו', () async {
    final repository = ExportTestRepository(
      (r) async => List.generate(
        3,
        (i) => exportResult(i + 1),
      ).skip(r.offset).take(r.limit).toList(),
    );
    final export = create(repository, maxCharacters: 14);
    await export.load();
    expect(export.state.text, 'סימן 1\n\nסימן 2');
    expect(export.state.collected, 2);
    expect(export.state.warnings, {SearchResultsExportWarning.sizeLimit});
  });

  test('תקציב המופעים עוצר לפני עוד שליפה כשהטקסט עדיין קצר', () async {
    final repository = ExportTestRepository(
      (r) async =>
          List.generate(r.limit, (i) => exportResult(r.offset + i + 1)),
    );
    final export = create(repository, total: 100, maxResults: 3);
    await export.load();
    expect(repository.pages.map((r) => (r.offset, r.limit)), [(0, 2), (2, 1)]);
    expect(export.state.collected, 3);
    expect(export.state.warnings, {SearchResultsExportWarning.sizeLimit});
  });

  test(
    'ספרים מוגבלים אינם נספרים בפלט והדפדוף ממשיך לפי תוצאות המנוע',
    () async {
      final all = List.generate(5, exportResult);
      final repository = ExportTestRepository(
        (r) async => all.skip(r.offset).take(r.limit).toList(),
      );
      final export = create(
        repository,
        total: all.length,
        format: (r) async => r.segment.isEven ? null : r.reference,
      );
      await export.load();
      expect(repository.pages.map((r) => r.offset), [0, 2, 4]);
      expect(export.state.collected, 2);
      expect(export.state.text, 'סימן 1\n\nסימן 3');
      expect(export.state.warnings, {
        SearchResultsExportWarning.restrictedBook,
      });
    },
  );

  test(
    'תקרת האיסוף מגבילה גם מופעים שהושמטו כדי לא לצבור מטמונים בלי גבול',
    () async {
      final all = List.generate(7, exportResult);
      final repository = ExportTestRepository(
        (r) async => all.skip(r.offset).take(r.limit).toList(),
      );
      final export = create(
        repository,
        total: all.length,
        maxResults: 3,
        format: (_) async => null,
      );
      await export.load();
      expect(repository.pages.map((r) => (r.offset, r.limit)), [
        (0, 2),
        (2, 1),
      ]);
      expect(export.state.collected, 0);
      expect(export.state.text, isEmpty);
      expect(export.state.warnings, {
        SearchResultsExportWarning.restrictedBook,
        SearchResultsExportWarning.sizeLimit,
      });
    },
  );

  test('copyWith שומר snapshot ומזהה ביטול ויכול גם להחליפם או לנקותם', () {
    final original = request.copyWith(limit: 3);
    expect(original.cancelRequestId, -100);
    expect(original.expectedSnapshot, 'original-index');
    final replaced = original.copyWith(
      cancelRequestId: 42,
      expectedSnapshot: 'new',
    );
    expect(replaced.cancelRequestId, 42);
    expect(replaced.expectedSnapshot, 'new');
    final cleared = replaced.copyWith(
      cancelRequestId: null,
      expectedSnapshot: null,
    );
    expect(cleared.cancelRequestId, isNull);
    expect(cleared.expectedSnapshot, isNull);
  });
}
