
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/view/in_book_advanced_search_dialog.dart';
import 'package:otzaria/tabs/models/reading_tab_search_state.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;

import '../support/search_engine_test_init.dart';

Future<void> main() async {
  final ready = await tryInitSearchEngine();

  test('מדיניות חכמה נשמרת ומשוחזרת; JSON ישן נשאר רגיל', () {
    expect(
      SearchMatchPolicy.fromJson(SearchMatchPolicy.smart.toJson()),
      SearchMatchPolicy.smart,
    );
    expect(
      SearchMatchPolicy.fromJson({'proximityScope': 'wordDistance'}),
      SearchMatchPolicy.standard,
    );
    expect(
      SearchMatchPolicy.fromJson({'querySemantics': 'future'}),
      SearchMatchPolicy.standard,
    );
  });

  test('עריכת ההגדרות בדיאלוג מחזירה את משמעות המצב שנבחר', () {
    final tab = createInBookSearchDialogTab(
      query: '"ברא אלהים" ארץ',
      searchMode: SearchMode.fuzzy,
      distance: 0,
      matchPolicy: SearchMatchPolicy.smart,
      searchOptions: const {},
      alternativeWords: const {},
      spacingValues: const {},
    );
    addTearDown(tab.dispose);
    expect(
      tab.searchBloc.state.configuration.matchPolicy.querySemantics,
      SearchQuerySemantics.regular,
    );
  }, skip: !ready);

  test('טאב קריאה משמר את המדיניות החכמה בשמירה ושחזור', () {
    const original = ReadingTabSearchState(
      searchText: '"ברא אלהים" ארץ',
      searchMode: SearchMode.fuzzy,
      matchPolicy: SearchMatchPolicy.smart,
    );
    final restored = ReadingTabSearchState.fromJson(original.toJson());
    expect(restored.matchPolicy, SearchMatchPolicy.smart);
    expect(restored.searchText, original.searchText);
    expect(restored.searchMode, SearchMode.fuzzy);
  });

  test('רק ציטוט חכם מלא שומר הדגשה שחוצה שורות', () {
    for (final query in ['ברא אלהים', '"ברא אלהים"']) {
      for (final sample in [
        (line: 'ברא אלהים הארץ', next: ''),
        (line: 'שם ברא', next: 'אלהים הארץ'),
      ]) {
        final regular = utils.highLight(
          sample.line,
          query,
          isFuzzy: true,
          nextLine: sample.next,
        );
        final smart = utils.highLight(
          sample.line,
          query,
          isFuzzy: true,
          nextLine: sample.next,
          matchPolicy: SearchMatchPolicy.smart,
        );
        expect(regular, contains('color: otzaria-search-hit'));
        if (sample.next.isNotEmpty && query == 'ברא אלהים') {
          expect(smart, isNot(contains('color: otzaria-search-hit')));
        } else {
          expect(smart, regular);
        }
      }
    }
  }, skip: !ready);

}

