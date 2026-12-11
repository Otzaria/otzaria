import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';

import '../support/search_engine_test_init.dart';

/// מילים חלופיות ומרווחים שמורים לפי אינדקס המילה, וכששאילתת הטאב משתנה
/// (בשדה הראשי או בדיאלוג העריכה) הם חייבים לעבור עם המילה שלהם.
Future<void> main() async {
  final engineReady = await tryInitSearchEngine();
  final skip = engineReady ? false : searchEngineSkipReason;

  SearchingTab tabFor(String query) {
    final tab = SearchingTab('חיפוש', query);
    addTearDown(tab.dispose);
    return tab;
  }

  test('a NEW query drops the per-word options of the old words', () {
    final tab = tabFor('אבא בית')
      ..alternativeWords[1] = ['ביתא']
      ..spacingValues['0-1'] = '5';

    tab.queryController.text = 'גמל דלת הא';

    expect(tab.alternativeWords, isEmpty);
    expect(tab.spacingValues, isEmpty);
  }, skip: skip);

  test('replacing one word keeps the options of the words that stayed', () {
    final tab = tabFor('אבא בית גמל')
      ..alternativeWords[0] = ['אבה']
      ..alternativeWords[1] = ['ביתא']
      ..spacingValues['0-1'] = '3'
      ..spacingValues['1-2'] = '4';

    tab.queryController.text = 'אבא דלת גמל';

    expect(tab.alternativeWords, {
      0: ['אבה'],
    });
    expect(tab.spacingValues, isEmpty);
  }, skip: skip);

  test(
    'deleting a word in the middle moves the later options with their word',
    () {
      final tab = tabFor('אבא בית גמל דלת')
        ..alternativeWords[2] = ['גמלא']
        ..spacingValues['2-3'] = '7'
        ..spacingValues['0-1'] = '2';

      tab.queryController.text = 'אבא גמל דלת';

      expect(tab.alternativeWords, {
        1: ['גמלא'],
      });
      // אבא–בית נעלם עם "בית"; גמל–דלת נשאר צמוד ועבר לאינדקסים החדשים.
      expect(tab.spacingValues, {'1-2': '7'});
    },
    skip: skip,
  );

  test('inserting a word before keeps the option on the same word', () {
    final tab = tabFor('אבא בית')..alternativeWords[1] = ['ביתא'];

    tab.queryController.text = 'הא אבא בית';

    expect(tab.alternativeWords, {
      2: ['ביתא'],
    });
  }, skip: skip);

  test('the negative query keeps its own options the same way', () {
    final tab = tabFor('אבא')
      ..negativeQueryController.text = 'בית גמל'
      ..negativeAlternativeWords[1] = ['גמלא']
      ..negativeSpacingValues['0-1'] = '1';

    tab.negativeQueryController.text = 'דלת';

    expect(tab.negativeAlternativeWords, isEmpty);
    expect(tab.negativeSpacingValues, isEmpty);
  }, skip: skip);

  test('a cursor move or the same words do not touch the options', () {
    final tab = tabFor('אבא בית')..alternativeWords[1] = ['ביתא'];

    tab.queryController.text = 'אבא  בית ';

    expect(tab.alternativeWords, {
      1: ['ביתא'],
    });
  }, skip: skip);
  test('editing a word and restoring it keeps its options', () {
    final tab = tabFor('אבא בית')
      ..alternativeWords[1] = ['ביתא']
      ..spacingValues['0-1'] = '5';

    tab.queryController.text = 'אבא בי';
    tab.queryController.text = 'אבא בית';

    expect(tab.alternativeWords, {
      1: ['ביתא'],
    });
    expect(tab.spacingValues, {'0-1': '5'});
  }, skip: skip);

  test('emptying the field forgets the options of the old words', () {
    final tab = tabFor('אבא בית')..alternativeWords[1] = ['ביתא'];

    tab.queryController.text = '';
    tab.queryController.text = 'אבא בית';

    expect(tab.alternativeWords, isEmpty);
  }, skip: skip);

  test('options set after an edit stay with the edited query', () {
    final tab = tabFor('אבא בית')..alternativeWords[1] = ['ביתא'];

    tab.queryController.text = 'אבא גמל';
    tab.alternativeWords[0] = ['אבה'];
    tab.queryController.text = 'הא אבא גמל';

    expect(tab.alternativeWords, {
      1: ['אבה'],
    });
  }, skip: skip);

  test('a clone keeps the options of the negative query', () {
    final tab = tabFor('אבא')
      ..negativeQueryController.text = 'בית גמל'
      ..negativeAlternativeWords[1] = ['גמלא']
      ..negativeSpacingValues['0-1'] = '1';

    final clone = SearchingTab.clone(tab);
    addTearDown(clone.dispose);

    expect(clone.negativeAlternativeWords, {
      1: ['גמלא'],
    });
    expect(clone.negativeSpacingValues, {'0-1': '1'});
  }, skip: skip);
}
