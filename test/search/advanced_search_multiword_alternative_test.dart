import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/saved_alternatives_store.dart';
import 'package:otzaria/search/view/advanced_search_controls.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';

import '../support/search_engine_test_init.dart';
import '../test_helpers/memory_cache_provider.dart';

const _message = 'מילה חילופית יכולה להיות מילה אחת בלבד';

/// #6351: חלופה של כמה מילים ("אחד עשר" כחלופה ל-'י"א') נשלחת למנוע כמונח
/// יחיד, והאינדקס מכיל מילים נפרדות — אין התאמה ואין הודעה.
Future<void> main() async {
  final engineReady = await tryInitSearchEngine();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  Future<SearchingTab> pumpControls(WidgetTester tester) async {
    final tab = SearchingTab('חיפוש', 'י"א');
    tab.useGlobalSearchOptions.value = false;
    tab.queryController.selection = const TextSelection.collapsed(offset: 1);
    addTearDown(tab.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(width: 900, child: AdvancedSearchControls(tab: tab)),
        ),
      ),
    );
    await tester.pump();
    return tab;
  }

  testWidgets('חלופה של כמה מילים אינה נוספת ומוצגת הודעה ליד השדה', (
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
}

final _alternativeField = find.byWidgetPredicate(
  (widget) =>
      widget is RtlTextField && widget.decoration?.labelText == 'מילה חילופית',
);
