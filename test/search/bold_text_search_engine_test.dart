import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/in_book_search_settings.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import '../support/search_engine_test_init.dart';

Future<void> main() async {
  final ready = await tryInitSearchEngine();
  group('source-bold app requests against the native engine', () {
    late Directory directory;
    late SearchEngine native;
    late RustSearchEngineOperations engine;
    late SearchRepository repository;
    const gateway = SearchEngineGateway();
    const scopedQuery = 'לא נתכונו אצלי אותן הדברים שכתבת';
    const request = SearchEngineRequest(
      query: 'דין',
      facets: ['/bold'],
      limit: 100,
      order: ResultsOrder.catalogue,
      boldOnly: true,
    );

    setUpAll(() async {
      directory = Directory.systemTemp.createTempSync('app-bold-search-');
      native = await SearchEngine.newInstance(path: directory.path);
      await native.addTextBook(
        title: 'מעורב',
        topics: '/bold/mixed',
        filePath: '/mixed.txt',
        text: [
          'דין תורה',
          'דין רגיל <b>דין</b> אחרון',
          '<strong>דין תורה</strong>',
          '<h2>דין תורה</h2>',
          '<b>דין</b> ביניים <b>תורה</b>',
          '<b>דין <span style="font-weight:normal">תורה</span></b>',
          '<span style="font-weight:700">דין</span>',
        ].join('\n'),
        textStorage: TextStorage.inIndex,
      );
      await native.addTextBook(
        title: 'רגיל',
        topics: '/bold/plain',
        filePath: '/plain.txt',
        text: 'דין תורה',
        textStorage: TextStorage.inIndex,
      );
      for (final bold in [false, true]) {
        await native.addTextBook(
          title: 'מעבר $bold',
          topics: '/cross',
          filePath: '/cross-$bold.txt',
          text: bold ? '<b>אור\nעולם</b>' : 'אור\nעולם',
          textStorage: TextStorage.inIndex,
        );
      }
      await native.addDocument(
        ordinal: 50,
        title: 'PDF',
        reference: 'עמוד 1',
        topics: '/bold/pdf',
        text: '<b>דין</b>',
        segment: BigInt.zero,
        isPdf: true,
        filePath: '/pdf.pdf',
      );
      await native.addTextBook(
        title: 'תקציב נבחר',
        topics: '/budget/selected',
        filePath: '/budget-selected.txt',
        text:
            '<b>$scopedQuery</b>\n'
            '<b>תתתלא נתכוונו אצלי אותן הדברים שכתבת</b>\n'
            'תתשלא נתכוונו אצלי אותן הדברים שכתבת',
        textStorage: TextStorage.inIndex,
      );
      final letters = 'אבגדהוזחטיכלמנסעפצקרשת'.split('');
      final n = letters.length;
      final outside = [
        for (var i = 0; i < 9000; i++)
          '${letters[i ~/ (n * n)]}${letters[(i ~/ n) % n]}${letters[i % n]}לא',
      ].join(' ');
      await native.addTextBook(
        title: 'תקציב חיצוני',
        topics: '/budget/outside',
        filePath: '/budget-outside.txt',
        text: '<b>$outside</b>\n<b>$scopedQuery</b>',
        textStorage: TextStorage.inIndex,
      );
      await native.commit();
      engine = RustSearchEngineOperations(native);
      repository = SearchRepository(engineProvider: () async => engine);
    });

    tearDownAll(() async {
      native.dispose();
      try {
        await directory.delete(recursive: true);
      } on FileSystemException {
        // Windows may retain a mapped segment until the native handle closes.
      }
    });

    for (final mode in SearchMode.values) {
      test(
        '$mode keeps search, counts, facets and pages in the same scope',
        () async {
          final scoped = request.copyWith(searchMode: mode);
          final hits = await repository.searchTexts(scoped);
          expect(hits.map((hit) => hit.segment.toInt()), [1, 2, 3, 4, 5, 6]);
          expect(hits.every((hit) => hit.title == 'מעורב'), isTrue);
          expect(await gateway.count(engine, scoped), 6);
          expect(await gateway.countByBook(engine, scoped), {'/mixed.txt': 6});
          final facets = await gateway.getFacetCounts(
            engine,
            scoped,
            facetPrefix: '/bold',
          );
          expect(
            facets.fold<int>(0, (sum, facet) => sum + facet.count.toInt()),
            6,
          );
          final first = await repository.searchTextsAndCount(
            scoped.copyWith(limit: 2),
          );
          final next = await repository.searchTexts(
            scoped.copyWith(limit: 2, offset: 2),
          );
          expect(first.totalCount, 6);
          expect(
            [...first.results, ...next].map((hit) => hit.segment.toInt()),
            [1, 2, 3, 4],
          );
          final updates = await repository
              .searchTextsStreamWithCounts(scoped, chunkSize: 2)
              .toList();
          expect(
            updates
                .where((update) => update.totalCount != null)
                .last
                .totalCount,
            6,
          );
          expect(updates.expand((update) => update.results).length, 6);
          expect(
            await gateway.count(engine, scoped.copyWith(boldOnly: false)),
            9,
          );
        },
      );
    }

    test('phrase positions, normal overrides and later bold occurrences survive routing', () async {
      final result = await repository.searchTexts(
        request.copyWith(query: 'דין תורה'),
      );
      expect(result.map((hit) => hit.segment.toInt()), [2, 3]);
      final repeated = (await repository.searchTexts(request)).first;
      expect(repeated.text, startsWith('דין רגיל <font color=red>דין</font>'));
      final cross = await repository.searchTexts(
        request.copyWith(query: 'אור עולם', facets: ['/cross']),
      );
      expect(cross.map((hit) => hit.title).toSet(), {'מעבר true'});
    });

    test(
      'smart lexical routing retains source scope and excludes PDF text',
      () async {
        final hits = await repository.searchSmartLexical(request);
        expect(hits.map((hit) => hit.segment.toInt()), [1, 2, 3, 4, 5, 6]);
        expect(hits.every((hit) => !hit.isPdf), isTrue);
        final ordinary = await repository.searchTexts(
          request.copyWith(boldOnly: false),
        );
        expect(ordinary.any((hit) => hit.isPdf), isTrue);
      },
    );

    test('regex stream, counts and facets use source formatting', () async {
      final regex = request.copyWith(query: '/דין/');
      expect((await repository.searchTextsAndCount(regex)).totalCount, 6);
      expect(await gateway.count(engine, regex), 6);
      expect(await gateway.countByBook(engine, regex), {'/mixed.txt': 6});
      final facets = await gateway.getFacetCounts(
        engine,
        regex,
        facetPrefix: '/bold',
      );
      expect(facets.fold<int>(0, (sum, facet) => sum + facet.count.toInt()), 6);
      final updates = await repository
          .searchTextsStreamWithCounts(regex, chunkSize: 2)
          .toList();
      expect(updates.expand((update) => update.results).length, 6);
    });

    test(
      'combined engine preserves scoped expansion budgets through app requests',
      () async {
        final scoped = request.copyWith(
          query: scopedQuery,
          searchMode: SearchMode.advanced,
          facets: const ['/budget/selected'],
          distance: 7,
          searchOptions: {
            for (final (index, word) in scopedQuery.split(' ').indexed)
              '${word}_$index': const {
                'קידומות': true,
                'כתיב מלא/חסר': true,
              },
          },
        );
        for (final boldOnly in [true, false, true]) {
          final current = scoped.copyWith(boldOnly: boldOnly, limit: 1);
          final expected = boldOnly ? 2 : 3;
          final first = await repository.searchTextsAndCount(current);
          expect(first.totalCount, expected);
          expect(first.results.single.segment.toInt(), 0);
          expect(await gateway.count(engine, current), expected);
          expect(
            await gateway.countByBook(engine, current),
            {'/budget-selected.txt': expected},
          );
          final next = await repository.searchTexts(
            current.copyWith(offset: 1),
          );
          expect(next.single.segment.toInt(), 1);
        }
      },
    );

    test('grouping and in-book requests preserve the selected scope', () async {
      final grouped = await repository.searchTextsAndCount(
        request.copyWith(grouping: ResultGrouping.sameSection),
      );
      expect(grouped.totalCount, 6);
      final hits = await searchBookWithEngine(
        repository,
        query: 'דין',
        bookPath: '/bold/mixed',
        limit: 100,
        settings: const InBookSearchSettings(
          searchMode: SearchMode.exact,
          matchPolicy: SearchMatchPolicy(boldOnly: true),
        ),
      );
      expect(hits.map((hit) => hit.segment.toInt()), [1, 2, 3, 4, 5, 6]);
    });
  }, skip: !ready);
}
