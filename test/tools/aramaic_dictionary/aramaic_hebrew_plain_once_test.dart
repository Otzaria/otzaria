// חיפוש עברית→ארמית צריך את הפירושים העבריים של כל הערכים בלי ניקוד. הם
// מחושבים פעם אחת לכל טעינה של המילון, ולא מחדש בכל פתיחה של הכלי.
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/tools/aramaic_dictionary/aramaic_dictionary_screen.dart';
import 'package:otzaria/tools/aramaic_dictionary/widgets/aramaic_result_card.dart';
import 'package:otzaria/tools/dictionary/repository/dictionary_lookup_repository.dart';

import '../../test_helpers/stub_settings_bloc.dart';

void main() {
  testWidgets('פתיחה שנייה: האות העברית הראשונה אינה מפרקת את כל המילון', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repository = DictionaryLookupRepository();
    await tester.runAsync(repository.ensureAramaicLoaded);
    expect(repository.getAllAramaicEntries().length, greaterThan(10000));
    final bloc = StubSettingsBloc();
    addTearDown(bloc.close);
    var parses = 0;
    addTearDown(
      () => DictionaryLookupRepository.debugOnHebrewMeaningParse = null,
    );

    Future<List<String>> openAndType(Key key) async {
      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider<SettingsBloc>.value(
            value: bloc,
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(
                body: AramaicDictionaryScreen(key: key, repository: repository),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('עברית לארמית'));
      await tester.pumpAndSettle();
      parses = 0;
      DictionaryLookupRepository.debugOnHebrewMeaningParse = () => parses++;
      await tester.enterText(find.byType(TextField), 'עץ');
      await tester.pumpAndSettle();
      DictionaryLookupRepository.debugOnHebrewMeaningParse = null;
      return [
        for (final card in tester.widgetList<AramaicResultCard>(
          find.byType(AramaicResultCard),
        ))
          card.aramaic,
      ];
    }

    final first = await openAndType(const ValueKey('first'));
    expect(first, isNotEmpty);
    final second = await openAndType(const ValueKey('second'));

    // אותן תוצאות, ובפתיחה השנייה אף ערך אינו מפורק שוב.
    // dev: כל 11,356 הערכים מפורקים שוב בכל פתיחה.
    expect(second, first);
    expect(parses, 0);
  });
}
