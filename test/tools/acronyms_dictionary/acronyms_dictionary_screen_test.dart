import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart'
    show SuperListView;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/tools/acronyms_dictionary/acronyms_dictionary_screen.dart';
import 'package:otzaria/tools/acronyms_dictionary/widgets/acronym_result_card.dart';
import 'package:otzaria/tools/dictionary/repository/dictionary_lookup_repository.dart';

import '../../test_helpers/stub_settings_bloc.dart';

class _CountingRepository extends DictionaryLookupRepository {
  _CountingRepository(Map<String, List<String>> entries)
    : super(loadAcronyms: () async => entries);

  int normalizations = 0;
  int legacyMatches = 0;

  @override
  String normalizeAcronymQuery(String query) {
    normalizations++;
    return super.normalizeAcronymQuery(query);
  }

  @override
  bool acronymMatchesQuery({required String acronym, required String query}) {
    legacyMatches++;
    return super.acronymMatchesQuery(acronym: acronym, query: query);
  }
}

List<String> _legacyResults(DictionaryLookupRepository repository, String raw) {
  final query = raw.trim();
  if (query.isEmpty) return [];
  final results = repository
      .getAcronymSearchCatalog()
      .where(
        (entry) =>
            entry.displayAcronym.contains(query) ||
            repository.acronymMatchesQuery(
              acronym: entry.displayAcronym,
              query: query,
            ) ||
            entry.meanings.any((meaning) => meaning.contains(query)),
      )
      .toList();
  int rank(AcronymCatalogEntry entry) {
    final acronym = entry.displayAcronym;
    if (acronym == query) return 0;
    if (acronym.startsWith(query)) return 1;
    if (acronym.contains(query)) return 2;
    return repository.acronymMatchesQuery(acronym: acronym, query: query)
        ? 3
        : 4;
  }

  results.sort((a, b) {
    final byRank = rank(a).compareTo(rank(b));
    if (byRank != 0) return byRank;
    final byLength = a.displayAcronym.length.compareTo(b.displayAcronym.length);
    return byLength != 0
        ? byLength
        : a.displayAcronym.compareTo(b.displayAcronym);
  });
  return results.map((entry) => entry.displayAcronym).toList();
}

const _letters = 'אבגדהוזחטיכלמנסעפצקרשת';

void main() {
  testWidgets('מילון אמיתי: סדר שקול ונרמול יחיד לכל שאילתה', (tester) async {
    final raw = jsonDecode(
      File('assets/Acronyms.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final data = raw.map(
      (key, value) => MapEntry(key, (value as List).cast<String>()),
    );
    final repository = _CountingRepository(data);
    final oracle = DictionaryLookupRepository(loadAcronyms: () async => data);
    await repository.ensureAcronymsLoaded();
    await oracle.ensureAcronymsLoaded();
    final catalog = repository.getAcronymSearchCatalog();
    expect(catalog.length, greaterThan(12000));
    for (final entry in catalog) {
      expect(
        entry.normalizedKey,
        oracle.normalizeAcronymQuery(entry.displayAcronym),
      );
    }
    // one lookup table: a linear scan per result card is quadratic on the full dictionary
    final meaningsByAcronym = {
      for (final entry in catalog) entry.displayAcronym: entry.meanings,
    };
    final queries = [
      'א',
      'ש',
      'ר',
      'רמבם',
      'רמב״ם',
      ' רמב"ם ',
      'א׳א',
      'שוע',
      'בית',
      'דבר',
      'א״ב',
      '"',
      '׳',
      '!!!',
      '123',
      '',
      'א-ב',
      'א ב',
      'אַב',
    ];
    for (final entry
        in catalog.where((entry) => entry.displayAcronym.length > 1).take(80)) {
      queries.add(entry.displayAcronym);
      queries.add(entry.displayAcronym.substring(0, 2));
    }
    final expected = {
      for (final query in queries) query: _legacyResults(oracle, query),
    };
    final settings = StubSettingsBloc();
    addTearDown(settings.close);
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<SettingsBloc>.value(
          value: settings,
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: AcronymsDictionaryScreen(repository: repository),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final query in queries) {
      repository.normalizations = 0;
      repository.legacyMatches = 0;
      await tester.enterText(find.byType(TextField), query);
      await tester.pumpAndSettle();
      expect(
        repository.normalizations,
        query.trim().isEmpty ? 0 : 1,
        reason: query,
      );
      expect(repository.legacyMatches, 0, reason: query);
      final lists = tester
          .widgetList<SuperListView>(find.byType(SuperListView))
          .toList();
      final actual = <String>[];
      if (lists.isNotEmpty) {
        final delegate =
            lists.single.childrenDelegate as SliverChildBuilderDelegate;
        final context = tester.element(find.byType(SuperListView));
        for (var i = 0; i < delegate.childCount!; i++) {
          final card = delegate.builder(context, i)! as AcronymResultCard;
          actual.add(card.acronym);
          expect(
            card.meanings,
            meaningsByAcronym[card.acronym],
          );
        }
      }
      expect(actual, expected[query], reason: query);
      expect(tester.takeException(), isNull);
    }
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    expect(find.byType(AcronymResultCard), findsNothing);
  });

  Future<void> pumpScreen(
    WidgetTester tester,
    DictionaryLookupRepository repository,
  ) async {
    final settings = StubSettingsBloc();
    addTearDown(settings.close);
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<SettingsBloc>.value(
          value: settings,
          child: Scaffold(
            body: AcronymsDictionaryScreen(repository: repository),
          ),
        ),
      ),
    );
  }

  testWidgets('תרי"ד (issue #7125): המספר מוצג בכתיב אחד והפירוש האמיתי נשאר', (
    tester,
  ) async {
    final raw = jsonDecode(
      File('assets/Acronyms.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    await pumpScreen(
      tester,
      DictionaryLookupRepository(
        loadAcronyms: () async =>
            raw.map((k, v) => MapEntry(k, (v as List).cast<String>())),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'תרי"ד');
    await tester.pumpAndSettle();

    expect(find.text('שש מאות וארבעה עשר'), findsOneWidget);
    expect(find.text('שש מאות וארבע עשרה'), findsNothing);
    expect(find.text('תוספת רי"ד'), findsOneWidget);
  });

  testWidgets('חיפוש לפי כתיב מספר חלופי מציג את הפירוש פעם אחת', (
    tester,
  ) async {
    final repository = DictionaryLookupRepository();
    await tester.runAsync(repository.ensureAcronymsLoaded);
    await pumpScreen(tester, repository);
    await tester.pumpAndSettle();

    for (final query in ['שש מאות וארבע עשר', 'שש מאות וארבע עשרה']) {
      await tester.enterText(find.byType(TextField), query);
      await tester.pumpAndSettle();

      final result = find.byType(AcronymResultCard);
      expect(result, findsOneWidget);
      final card = tester.widget<AcronymResultCard>(result);
      expect(card.acronym, 'תרי"ד');
      expect(card.meanings, ['שש מאות וארבעה עשר', 'תוספת רי"ד']);
    }
  });

  testWidgets('כשל בטעינה מציג שגיאה עם ניסיון חוזר, והניסיון טוען', (
    tester,
  ) async {
    var calls = 0;
    final repository = DictionaryLookupRepository(
      loadAcronyms: () async {
        if (calls++ == 0) throw StateError('missing');
        return const {
          'רמב"ם': ['רבי משה בן מימון'],
        };
      },
    );
    await pumpScreen(tester, repository);
    await tester.pumpAndSettle();

    expect(find.text('טעינת המילון נכשלה'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);

    await tester.tap(find.text('נסה שוב'));
    await tester.pumpAndSettle();
    expect(find.text('טעינת המילון נכשלה'), findsNothing);

    await tester.enterText(find.byType(TextField), 'רמב');
    await tester.pumpAndSettle();
    expect(find.byType(AcronymResultCard), findsOneWidget);
  });

  testWidgets('מה שהוקלד בזמן הטעינה מחפש במילון אחרי שנטען', (tester) async {
    final load = Completer<Map<String, List<String>>>();
    await pumpScreen(
      tester,
      DictionaryLookupRepository(loadAcronyms: () => load.future),
    );
    await tester.pump();

    await tester.enterText(find.byType(TextField), 'רמב');
    await tester.pump();
    load.complete(const {
      'רמב"ם': ['רבי משה בן מימון'],
    });
    await tester.pumpAndSettle();

    expect(find.byType(AcronymResultCard), findsOneWidget);
  });

  testWidgets('קפיצה לסוף אלפי תוצאות בונה רק את כרטיסי היעד '
      '(issue #4766)', (tester) async {
    await pumpScreen(
      tester,
      DictionaryLookupRepository(
        loadAcronyms: () async => {
          for (var i = 0; i < 3000; i++)
            // מפתחות שונים אחרי נרמול (ספרות מוסרות): אחרת הכול מתמזג לערך אחד.
            'ש${_letters[i % 22]}${_letters[i ~/ 22 % 22]}${_letters[i ~/ 484]}':
                [
                  'פירוש ${'ארוך ' * (i % 9)}',
                ],
        },
      ),
    );
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'ש');
    await tester.pumpAndSettle();

    var cardBuilds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is AcronymResultCard) cardBuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);

    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).last)
        .position;
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();

    expect(cardBuilds, lessThan(200));
  });
}
