import 'package:flutter/widgets.dart';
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

  test('deleting the selected occurrence keeps the other one', () {
    final tab = tabFor('בית בית שלום')
      ..alternativeWords[0] = ['הראשון']
      ..alternativeWords[1] = ['השני']
      ..spacingValues['1-2'] = '4';
    tab.queryController.selection = const TextSelection(
      baseOffset: 0,
      extentOffset: 4,
    );
    tab.queryController.value = const TextEditingValue(
      text: 'בית שלום',
      selection: TextSelection.collapsed(offset: 0),
    );
    expect(tab.alternativeWords, {
      0: ['השני'],
    });
    expect(tab.spacingValues, {'0-1': '4'});
  }, skip: skip);

  test('inserting a repeated word leaves the option on the original one', () {
    final tab = tabFor('בית שלום')..alternativeWords[0] = ['ביתא'];
    tab.queryController.selection = const TextSelection.collapsed(offset: 0);
    tab.queryController.value = const TextEditingValue(
      text: 'בית בית שלום',
      selection: TextSelection.collapsed(offset: 4),
    );
    expect(tab.alternativeWords, {
      1: ['ביתא'],
    });
  }, skip: skip);

  test('a replacement without a selection drops ambiguous word options', () {
    final tab = tabFor('בית בית שלום')
      ..alternativeWords[0] = ['הראשון']
      ..alternativeWords[1] = ['השני']
      ..alternativeWords[2] = ['שלמא']
      ..spacingValues['1-2'] = '4';
    tab.queryController.text = 'בית שלום';

    expect(tab.alternativeWords, {
      1: ['שלמא'],
    });
    expect(tab.spacingValues, isEmpty);
  }, skip: skip);

  test('a category suffix cannot inherit word options', () {
    final tab = tabFor('שלום בית@בית')
      ..alternativeWords[1] = ['ביתא']
      ..spacingValues['0-1'] = '4';
    tab.queryController.text = 'שלום@בית';
    expect(tab.alternativeWords, isEmpty);
    expect(tab.spacingValues, isEmpty);
  }, skip: skip);

  test('words after @ are tracked in queries without category syntax', () {
    final tab = SearchingTab('חיפוש', 'שלום@בית', supportsCategorySyntax: false)
      ..alternativeWords[1] = ['ביתא']
      ..negativeQueryController.text = 'שלום@בית'
      ..negativeAlternativeWords[1] = ['ביתא'];
    addTearDown(tab.dispose);

    tab.queryController.text = 'בוקר שלום@בית';
    tab.negativeQueryController.text = 'בוקר שלום@בית';

    expect(tab.alternativeWords, {
      2: ['ביתא'],
    });
    expect(tab.negativeAlternativeWords, {
      2: ['ביתא'],
    });
  }, skip: skip);

  test('replacing the query and settings clears dormant settings', () {
    final tab = tabFor('אבא בית')..alternativeWords[1] = ['ביתא'];
    tab.queryController.text = 'אבא בי';
    expect(tab.alternativeWords, isEmpty);

    tab.replaceQueryWordSettings(
      'אבא בי',
      alternatives: const {},
      spacing: const {},
    );
    tab.queryController.text = 'אבא בית';

    expect(tab.alternativeWords, isEmpty);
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
