// שמירת הגדרה שאף ספר לא מציג אינה בונה מחדש את כרטיס המפרשים ואת עמודת
// הטקסט שלו בתצוגה המשולבת; גודל גופן המפרשים עדיין בונה אותו.
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';

import '../../test_helpers/fake_commentary_library_provider.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/reader_settings_rebuilds.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
    LibraryProviderManager.instance.resetForTesting();
    LibraryProviderManager.instance.seedMappingsForTesting(
      mapping: {
        BookCompositeKey.create(
          title: 'מפרש בדיקה',
          categoryId: 1,
          fileType: 'txt',
        ): FakeCommentaryLibraryProvider(),
      },
      providers: [FakeCommentaryLibraryProvider()],
    );
  });

  tearDown(LibraryProviderManager.instance.resetForTesting);

  testWidgets(
    'שמירת הגדרה שאף ספר לא מציג אינה בונה מחדש את כרטיס המפרשים',
    (
      tester,
    ) async {
      final links = [
        for (var i = 1; i <= 6; i++)
          Link(
            heRef: 'מפרש בדיקה, סימן $i',
            index1: 1,
            path2: 'מפרש בדיקה.txt',
            index2: i,
            connectionType: 'commentary',
            targetCategoryId: 1,
          ),
      ];
      final textBookBloc = StubTextBookBloc(_loadedState(links));
      final tab = TextBookTab(book: TextBook(title: 'ספר בדיקה'), index: 0);
      addTearDown(tab.dispose);
      final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
      final settings = EmittingSettingsBloc();
      addTearDown(textBookBloc.close);
      addTearDown(notes.close);
      addTearDown(settings.close);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 20));
      });
      await tester.pumpWidget(
        MaterialApp(
          home: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<PersonalNotesBloc>.value(value: notes),
              BlocProvider<SettingsBloc>.value(value: settings),
            ],
            child: Scaffold(
              body: CombinedView(
                data: const ['שורה א', 'שורה ב'],
                openBookCallback: (_) {},
                openLeftPaneTab: (_, {searchText}) {},
                textSize: 18,
                showCommentaryAsExpansionTiles: true,
                tab: tab,
              ),
            ),
          ),
        ),
      );
      await settle(tester);

      expect(find.byKey(const ValueKey('commentary_card_0')), findsOneWidget);

      final rebuilds = countRebuildsUnder('CombinedView');
      await saveSettingsNoReaderShows(tester, settings);
      expect(rebuilds(), 0);

      final grown = await saveSetting(
        tester,
        settings,
        rebuilds,
        (s) => s.copyWith(commentatorsFontSize: s.commentatorsFontSize + 2),
      );
      expect(grown, greaterThan(0));
    },
  );
}

TextBookLoaded _loadedState(List<Link> links) => TextBookLoaded(
  book: TextBook(title: 'ספר בדיקה'),
  showLeftPane: false,
  content: const ['שורה א', 'שורה ב'],
  fontSize: 18,
  showSplitView: false,
  activeCommentators: const ['מפרש בדיקה'],
  commentatorGroups: const [],
  availableCommentators: const ['מפרש בדיקה'],
  links: links,
  visibleLinks: const [],
  linksByLine: {1: links},
  tableOfContents: [TocEntry(text: 'ג ב', index: 0)],
  removeNikud: false,
  visibleIndices: const [0, 1],
  selectedIndex: 0,
  selectedIndices: const {0},
  searchText: '',
);
