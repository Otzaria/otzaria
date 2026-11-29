import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/tools/dictionary/widgets/laaz_commentary_subblock.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';
import '../../../test_helpers/stub_text_book_bloc.dart';

const _rashiTitle = 'רש"י על כתובות';
const _content = [
  'נחש מכישו - והארס שורפו:',
  'סרונכי - אסכרא והוא בגרון מלנ"ט:',
  'מן האיש ההוא - שהוא חייב מיתת ב"ד:',
];

void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  for (final scenario in [
    (
      name: 'רוחב כללי — בקרת issue #1627',
      width: null,
      enabled: false,
      preview: false,
      expectedWidth: 540.0,
    ),
    (
      name: 'רוחב שנשמר לספר',
      width: 360.0,
      enabled: true,
      preview: false,
      expectedWidth: 360.0,
    ),
    (
      name: 'שמירה כבויה משעה את רוחב הספר',
      width: 360.0,
      enabled: false,
      preview: false,
      expectedWidth: 540.0,
    ),
    (
      name: 'רוחב מלא מפורש לספר',
      width: 0.0,
      enabled: true,
      preview: false,
      expectedWidth: null,
    ),
    (
      name: 'תצוגה מקדימה נשארת ברוחב מלא',
      width: 360.0,
      enabled: true,
      preview: true,
      expectedWidth: null,
    ),
  ]) {
    testWidgets('לעז רש"י ועמודת הטקסט: ${scenario.name}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final book = TextBook(title: _rashiTitle);
      final textBookBloc = StubTextBookBloc(
        TextBookLoaded(
          book: book,
          showLeftPane: false,
          content: _content,
          fontSize: 18,
          textMaxWidth: scenario.width,
          showSplitView: false,
          showPageShapeView: false,
          activeCommentators: const [],
          commentatorGroups: const [],
          availableCommentators: const [],
          links: const [],
          visibleLinks: const [],
          linksByLine: const {},
          tableOfContents: const [],
          removeNikud: false,
          visibleIndices: const [0],
          selectedIndex: null,
          searchText: '',
        ),
      );
      final personalNotesBloc = StubPersonalNotesBloc(
        const PersonalNotesState.initial(),
      );
      final settingsBloc = StubSettingsBloc(
        SettingsState.initial().copyWith(
          textMaxWidth: 540,
          enablePerBookSettings: scenario.enabled,
        ),
      );
      final tab = TextBookTab(book: book, index: 0);
      addTearDown(textBookBloc.close);
      addTearDown(personalNotesBloc.close);
      addTearDown(settingsBloc.close);
      addTearDown(tab.dispose);

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('he', 'IL'),
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [Locale('he', 'IL')],
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: CombinedView(
                data: _content,
                isPreviewMode: scenario.preview,
                openBookCallback: (_) {},
                openLeftPaneTab: (_, {searchText}) {},
                textSize: 18,
                showCommentaryAsExpansionTiles: false,
                tab: tab,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final line = tester.getRect(find.byType(SmartTextWidget).at(1));
      final laaz = tester.getRect(find.byType(LaazCommentarySubBlock).at(1));
      expect(laaz.left, greaterThanOrEqualTo(line.left - 0.5));
      expect(laaz.right, lessThanOrEqualTo(line.right + 0.5));
      if (scenario.expectedWidth == null) {
        expect(line.width, greaterThan(1000));
        expect(laaz.width, greaterThan(1000));
      } else {
        expect(line.width, closeTo(scenario.expectedWidth!, 1));
        expect(laaz.width, closeTo(scenario.expectedWidth!, 1));
      }
      expect(tester.takeException(), isNull);
    });
  }
}
