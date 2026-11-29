import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/in_book_range_search.dart';
import 'package:otzaria/search/in_book_search_settings.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import '../support/search_engine_test_init.dart';

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();

  group('חיפוש מנוע בטווח כותרות', () {
    for (final settings in [
      const InBookSearchSettings(searchMode: SearchMode.advanced, distance: 3),
      const InBookSearchSettings(searchMode: SearchMode.fuzzy),
      const InBookSearchSettings(
        searchMode: SearchMode.fuzzy,
        matchPolicy: SearchMatchPolicy.smart,
      ),
    ]) {
      test('מדפדף מעבר לעמוד מחוץ לטווח: ${settings.searchMode}, '
          '${settings.matchPolicy.querySemantics}', () async {
        final repository = _PagedRepository([
          for (var i = 0; i < kInBookEngineFetchLimit; i++) _result(i),
          _result(10000),
          _result(10001),
          _result(10002),
          _result(10000, title: 'ספר אחר'),
          _result(10000, isPdf: true),
        ]);

        final found = await searchBookRangeWithEngine(
          repository,
          query: 'שלום עולם',
          bookPath: '/ספר',
          bookTitle: 'ספר',
          range: (start: 10000, end: 10002),
          settings: settings,
          cancelRequestId: 42,
          isCurrent: () => true,
        );

        expect(found!.results.map((r) => r.segment.toInt()), [10000, 10001]);
        expect(found.truncated, isFalse);
        expect(repository.requests.map((r) => r.offset), [0, 5000]);
        expect(repository.snapshotCalls, 1);
        for (final request in repository.requests) {
          expect(request.expectedSnapshot, 'one');
          expect(request.cancelRequestId, 42);
          expect(request.facets, ['/ספר']);
          expect(request.order, ResultsOrder.catalogue);
          expect(request.distance, settings.distance);
        }
        expect(
          repository.smartCalls,
          settings.matchPolicy.querySemantics == SearchQuerySemantics.smart
              ? 2
              : 0,
        );
      });
    }

    test('סוף הספר פתוח, אך התאמה שחוצה כותרת סיום אינה נכללת', () async {
      final repository = _PagedRepository([
        _result(5),
        _result(6, continuesToNextLine: true),
        _result(7),
      ]);
      final bounded = await _search(repository, (start: 5, end: 7));
      expect(bounded!.results.map((r) => r.segment.toInt()), [5]);
      final open = await _search(repository, (start: 5, end: null));
      expect(open!.results.map((r) => r.segment.toInt()), [5, 6, 7]);
    });

    test('מגבלת התצוגה סופרת רק תוצאות בטווח ומדווחת חיתוך', () async {
      final repository = _PagedRepository([
        for (var i = 0; i < 2000; i++) _result(i),
      ]);
      final found = await _search(repository, (start: 500, end: null));
      expect(found!.results, hasLength(kInBookResultsShown));
      expect(found.results.first.segment.toInt(), 500);
      expect(found.results.last.segment.toInt(), 1499);
      expect(found.truncated, isTrue);
      expect(repository.requests, hasLength(1));
    });

    test('אלף תוצאות בדיוק אינן מסומנות כחיתוך, גם עם עמוד מלא', () async {
      final repository = _PagedRepository([
        for (var i = 0; i < kInBookEngineFetchLimit; i++) _result(i),
      ]);
      final found = await _search(repository, (start: 0, end: 1000));
      expect(found!.results, hasLength(kInBookResultsShown));
      expect(found.truncated, isFalse);
      expect(repository.requests.map((r) => r.offset), [0, 5000]);
    });

    test('ביטול בזמן טעינת עמוד מונע פרסום ודפדוף נוסף', () async {
      final repository = _PagedRepository([])..pending = Completer();
      var current = true;
      final search = _search(
        repository,
        (start: 0, end: null),
        isCurrent: () => current,
      );
      await Future<void>.delayed(Duration.zero);
      expect(repository.requests, hasLength(1));
      current = false;
      repository.pending!.complete([
        for (var i = 0; i < kInBookEngineFetchLimit; i++) _result(i),
      ]);
      expect(await search, isNull);
      expect(repository.requests, hasLength(1));
    });

    test('ביטול לפני לכידת הדור אינו פותח חיפוש', () async {
      final repository = _PagedRepository([]);
      expect(
        await _search(repository, (
          start: 0,
          end: null,
        ), isCurrent: () => false),
        isNull,
      );
      expect(repository.snapshotCalls, 0);
      expect(repository.requests, isEmpty);
    });

    test('טווח ריק, הפוך או שלילי נדחה לפני פנייה למנוע', () async {
      final repository = _PagedRepository([]);
      for (final range in [
        (start: 5, end: 5),
        (start: 6, end: 5),
        (start: -1, end: 5),
      ]) {
        await expectLater(_search(repository, range), throwsArgumentError);
      }
      expect(repository.snapshotCalls, 0);
      expect(repository.requests, isEmpty);
    });
  }, skip: ready ? false : searchEngineSkipReason);
}

Future<({List<SearchResult> results, bool truncated})?> _search(
  _PagedRepository repository,
  ({int start, int? end}) range, {
  bool Function()? isCurrent,
}) => searchBookRangeWithEngine(
  repository,
  query: 'שלום עולם',
  bookPath: '/ספר',
  bookTitle: 'ספר',
  range: range,
  settings: const InBookSearchSettings(distance: 2),
  cancelRequestId: 42,
  isCurrent: isCurrent ?? () => true,
);

class _PagedRepository extends SearchRepository {
  _PagedRepository(this.results);
  final List<SearchResult> results;
  final requests = <SearchEngineRequest>[];
  int snapshotCalls = 0;
  int smartCalls = 0;
  Completer<List<SearchResult>>? pending;

  @override
  Future<String> searchSnapshot() async {
    snapshotCalls++;
    return 'one';
  }

  @override
  Future<List<SearchResult>> searchTexts(SearchEngineRequest request) async {
    requests.add(request);
    return pending?.future ??
        results.skip(request.offset).take(request.limit).toList();
  }

  @override
  Future<List<SearchResult>> searchSmartLexical(SearchEngineRequest request) {
    smartCalls++;
    return searchTexts(request);
  }
}

SearchResult _result(
  int line, {
  String title = 'ספר',
  bool isPdf = false,
  bool continuesToNextLine = false,
}) => SearchResult(
  id: BigInt.from(line),
  title: title,
  reference: 'שורה $line',
  text: 'שלום עולם',
  segment: BigInt.from(line),
  isPdf: isPdf,
  filePath: 'book.txt',
  mergedCount: 1,
  merged: const [],
  textStatus: TextStatus.ok,
  continuesToNextLine: continuesToNextLine,
);
