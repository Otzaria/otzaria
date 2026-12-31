import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/saved_alternatives_store.dart';
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria/search/view/advanced_search_controls.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';

import '../support/search_engine_test_init.dart';
import '../test_helpers/memory_cache_provider.dart';

const _message = 'מילה חילופית יכולה להיות מילה אחת בלבד';
const _settingsMessage =
    'חלופה של כמה מילים נמצאת רק כשכל המילים נדרשות, לפי הסדר שהוקלד ובמרווח מוגדר';

/// #6351: חלופה של כמה מילים ("אחד עשר" כחלופה ל-'י"א'). המנוע מחפש אותה
/// כביטוי צמוד במקום המילה, אבל רק בהגדרות שבהן הוא יכול להציב אותה; בשאר
/// המקומות היא נשמטת, ולכן שם היא אינה נוספת ומוצגת הודעה.
Future<void> main() async {
  final engineReady = await tryInitSearchEngine();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  Future<SearchingTab> pumpControls(
    WidgetTester tester, {
    PhraseAlternativesRule? rule,
  }) async {
    final tab = SearchingTab('חיפוש', 'י"א');
    tab.useGlobalSearchOptions.value = false;
    tab.queryController.selection = const TextSelection.collapsed(offset: 1);
    addTearDown(tab.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 900,
            child: AdvancedSearchControls(
              tab: tab,
              takesPhraseAlternatives: rule,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return tab;
  }

  testWidgets('בלי כלל (מילים מוחרגות): אינה נוספת ומוצגת הודעה ליד השדה', (
    tester,
  ) async {
    final tab = await pumpControls(tester);

    await tester.enterText(_alternativeField, 'אחד עשר');
    await tester.tap(find.byTooltip('הוסף מילה חלופית'));
    await tester.pump();

    expect(find.text(_message), findsOneWidget);
    expect(tab.alternativeWords, isEmpty);
    expect(SavedAlternativesStore.alternativesFor('י"א'), isEmpty);
    // הטקסט נשאר בשדה כדי שאפשר יהיה לתקן אותו.
    expect(
      tester.widget<RtlTextField>(_alternativeField).controller!.text,
      'אחד עשר',
    );

    // גם Enter בשדה אינו מוסיף.
    await tester.showKeyboard(_alternativeField);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(tab.alternativeWords, isEmpty);

    // עריכה מנקה את ההודעה, ומילה אחת נוספת כרגיל.
    await tester.enterText(_alternativeField, 'אחת');
    await tester.pump();
    expect(find.text(_message), findsNothing);
    await tester.tap(find.byTooltip('הוסף מילה חלופית'));
    await tester.pump();
    expect(tab.alternativeWords, {
      0: ['אחת'],
    });
    expect(find.text(_message), findsNothing);
  }, skip: !engineReady);

  testWidgets('במקום שהמנוע מחפש ביטוי: "אחד עשר" נוסף ונשמר', (tester) async {
    var takes = true;
    final tab = await pumpControls(tester, rule: (_) => takes);

    await tester.enterText(_alternativeField, 'אחד עשר');
    await tester.tap(find.byTooltip('הוסף מילה חלופית'));
    await tester.pump();

    expect(find.text(_message), findsNothing);
    expect(find.text(_settingsMessage), findsNothing);
    expect(tab.alternativeWords, {
      0: ['אחד עשר'],
    });
    expect(SavedAlternativesStore.alternativesFor('י"א'), contains('אחד עשר'));

    // ההגדרות השתנו ואינן מחפשות אותה עוד: ההודעה מוצגת ליד השדה.
    takes = false;
    await tester.enterText(_alternativeField, 'שתים עשרה');
    await tester.tap(find.byTooltip('הוסף מילה חלופית'));
    await tester.pump();
    expect(find.text(_settingsMessage), findsOneWidget);
    expect(tab.alternativeWords, {
      0: ['אחד עשר'],
    });
    await tester.enterText(_alternativeField, '');
    await tester.pump();
    expect(find.text(_settingsMessage), findsOneWidget);
    SavedAlternativesStore.removeAlternative('י"א', 'אחד עשר');
  }, skip: !engineReady);

  group('SearchQueryBuilder.takesPhraseAlternatives', () {
    bool takes(
      SearchConfiguration c, {
      int words = 2,
      bool spacing = false,
      List<List<String>> alternatives = const [
        ['אחד עשר'],
      ],
    }) => SearchQueryBuilder.takesPhraseAlternatives(
      c,
      wordCount: words,
      customSpacing: spacing,
      alternatives: alternatives,
    );

    const ordered = SearchConfiguration();
    const anyOrder = SearchConfiguration(anyOrder: true);
    const paragraph = SearchConfiguration(
      proximityScope: SearchScope.sameParagraph,
    );
    const section = SearchConfiguration(
      proximityScope: SearchScope.sameSection,
    );

    test('מילה אחת, או מילים לפי הסדר במרווח מוגדר', () {
      expect(takes(ordered), isTrue);
      expect(takes(anyOrder, words: 1), isTrue);
      expect(takes(paragraph, words: 1), isTrue);
      // מרווח מיוחד מחייב את הסדר גם כש"בכל סדר" מסומן
      expect(takes(anyOrder, spacing: true), isTrue);
    }, skip: !engineReady);

    test('בכל סדר, פסקה, כותרת, התאמה חלקית ומקורב: לא', () {
      expect(takes(anyOrder), isFalse);
      expect(takes(paragraph), isFalse);
      expect(takes(section, words: 1), isFalse);
      for (final mode in [
        WordMatchMode.anyWord,
        WordMatchMode.mostWords,
        WordMatchMode.atLeast,
      ]) {
        expect(takes(SearchConfiguration(wordMatchMode: mode)), isFalse);
      }
      expect(
        takes(const SearchConfiguration(searchMode: SearchMode.fuzzy)),
        isFalse,
      );
    }, skip: !engineReady);

    test('עד 64 צירופים של חלופות בנות כמה מילים', () {
      List<String> phrases(int n) => [
        for (var i = 0; i < n; i++) 'א$i ב$i',
        'מילה',
      ];
      // (1 + 7) * (1 + 7) = 64 צירופים
      expect(takes(ordered, alternatives: [phrases(7), phrases(7)]), isTrue);
      expect(takes(ordered, alternatives: [phrases(8), phrases(7)]), isFalse);
    }, skip: !engineReady);
  });
}

final _alternativeField = find.byWidgetPredicate(
  (widget) =>
      widget is RtlTextField && widget.decoration?.labelText == 'מילה חילופית',
);
