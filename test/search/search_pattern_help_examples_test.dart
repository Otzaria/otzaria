import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/utils/user_regex_query.dart';
import 'package:otzaria/search/view/search_pattern_help_dialog.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import '../support/search_engine_test_init.dart';

Future<void> main() async {
  final ready = await tryInitSearchEngine();
  const cases = {
    '/מש.ה/': (yes: ['משנה', 'משתה'], no: ['משה', 'המשנה']),
    '/תור.*/': (yes: ['תור', 'תורה', 'תורות'], no: ['התורה', 'משה']),
    '/מו?שה/': (yes: ['משה', 'מושה'], no: ['מוששה', 'ומשה']),
    '/תורה|משה/': (yes: ['תורה', 'משה'], no: ['תורות', 'ומשה']),
    '/שמע .* ישראל/': (yes: ['שמע בני ישראל'], no: ['שמע בני יהודה']),
  };

  group('דוגמאות העזרה מול מנוע החיפוש האמיתי', () {
    test('כל דוגמה שמוצגת מכוסה בהתאמות ובבקרות', () {
      expect(
        searchPatternExamples.map((e) => e.query).toSet(),
        cases.keys.toSet(),
      );
    });
    for (final entry in cases.entries) {
      test(entry.key, () {
        expect(UserRegexQuery.isValid(entry.key), isTrue);
        expect(SearchQueryBuilder.engineQuery(entry.key), entry.key);
        final matcher = UserRegexQuery.matcher(entry.key)!;
        for (final text in entry.value.yes) {
          expect(matcher.findMatches(data: text), isNotEmpty, reason: text);
        }
        for (final text in entry.value.no) {
          expect(matcher.findMatches(data: text), isEmpty, reason: text);
        }
      });
    }
    test('תבנית מילה שלמה אינה מוסיפה קידומת', () {
      final matcher = UserRegexQuery.matcher('/תורה/')!;
      expect(matcher.findMatches(data: 'תורה'), isNotEmpty);
      expect(matcher.findMatches(data: 'התורה'), isEmpty);
    });
    test('חיפוש באינדקס מחזיר את ההתאמות המתוארות לכל דוגמה', () async {
      final directory = await Directory.systemTemp.createTemp('pattern-help-');
      final engine = await SearchEngine.newInstance(path: directory.path);
      try {
        final texts = {
          for (final sample in cases.values) ...sample.yes,
          for (final sample in cases.values) ...sample.no,
        }.toList();
        for (var i = 0; i < texts.length; i++) {
          await engine.addDocument(
            ordinal: i,
            title: 'דוגמאות העזרה',
            reference: 'שורה $i',
            topics: '/help/examples',
            text: texts[i],
            segment: BigInt.from(i),
            isPdf: false,
            filePath: 'id:1',
          );
        }
        await engine.commit();
        final repository = SearchRepository(
          engineProvider: () async => RustSearchEngineOperations(engine),
        );
        for (final sample in cases.entries) {
          final results = await repository.searchTexts(
            SearchEngineRequest(
              query: sample.key,
              facets: const ['/help/examples'],
              limit: 100,
            ),
          );
          expect(
            results.map((r) => texts[r.segment.toInt()]),
            unorderedEquals(sample.value.yes),
            reason: sample.key,
          );
        }
      } finally {
        engine.dispose();
        if (!Platform.isWindows) await directory.delete(recursive: true);
      }
    });
    test('שאילתה רגילה וביטוי לא תקין נשארים במסלול הטקסט הרגיל', () {
      for (final query in ['תורה', 'תור*', 'מו?שה', '/(/', '/משה(?= רבנו)/']) {
        expect(UserRegexQuery.plan(query), isNull);
        expect(
          SearchQueryBuilder.engineQuery(query),
          SearchQueryBuilder.sanitizeQuery(query),
        );
      }
    });
  }, skip: ready ? false : searchEngineSkipReason);
}
