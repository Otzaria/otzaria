// "עבור למפרש" בכרטיסיית המפרשים (#8126): רשימת הבחירה שבצד נשארת פתוחה,
// הכפתור פעיל רק למפרש שיש לו קטע בשורות שהרשימה מציגה — גם בספר בלי תוכן
// עניינים, שבו הרשימה מציגה את השורה הנבחרת.
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/tabs/models/commentators_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/commentators_tab_screen.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../test_helpers/fake_commentary_library_provider.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';
import '../../unit/mocks/mock_settings_repository.mocks.dart';

const _withText = 'מפרש בדיקה';
const _withoutText = 'מפרש בלי קטע';

class _LoadingTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _LoadingTextBookBloc(super.initialState, TextBookLoaded loaded) {
    on<TextBookEvent>((event, emit) {
      if (event is LoadContent) emit(loaded);
    });
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

TextBookLoaded _loaded(TextBook book) {
  final link = Link(
    heRef: 'ספר בדיקה ב',
    index1: 2,
    path2: '$_withText.txt',
    index2: 1,
    connectionType: 'COMMENTARY',
    targetCategoryId: 1,
    targetFileType: 'txt',
  );
  final elsewhere = Link(
    heRef: 'ספר בדיקה ה',
    index1: 5,
    path2: '$_withoutText.txt',
    index2: 1,
    connectionType: 'COMMENTARY',
  );
  return TextBookLoaded(
    book: book,
    showLeftPane: false,
    content: List.generate(8, (i) => 'שורה $i'),
    fontSize: 18,
    showSplitView: false,
    activeCommentators: const [_withText, _withoutText],
    commentatorGroups: const [
      CommentatorGroup(
        title: 'שאר מפרשים',
        commentators: [_withText, _withoutText],
      ),
    ],
    availableCommentators: const [_withText, _withoutText],
    links: [link, elsewhere],
    visibleLinks: const [],
    linksByLine: {
      2: [link],
      5: [elsewhere],
    },
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: const [1],
    selectedIndex: 1,
    searchText: '',
  );
}

void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  setUp(() {
    LibraryProviderManager.instance.resetForTesting();
    LibraryProviderManager.instance.seedMappingsForTesting(
      mapping: {
        BookCompositeKey.create(
          title: _withText,
          categoryId: 1,
          fileType: 'txt',
        ): FakeCommentaryLibraryProvider(),
      },
      providers: [FakeCommentaryLibraryProvider()],
    );
  });

  tearDown(LibraryProviderManager.instance.resetForTesting);

  testWidgets('הבחירה נשארת פתוחה והכפתור פעיל רק למפרש עם קטע', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final book = TextBook(title: 'ספר בדיקה');
    final source = TextBookTab(
      book: book,
      index: 1,
      blocOverride: StubTextBookBloc(_loaded(book)),
    );
    addTearDown(source.dispose);
    final tab = CommentatorsTab(
      sourceTab: source,
      blocOverride: _LoadingTextBookBloc(
        TextBookInitial.named(book, 1, false, const []),
        _loaded(book),
      ),
    );
    addTearDown(tab.dispose);
    final settings = SettingsBloc(repository: MockSettingsRepository());
    final notes = StubPersonalNotesBloc();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await settings.close();
      await notes.close();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
          ],
          child: Scaffold(
            body: CommentatorsTabScreen(tab: tab, openBookCallback: (_) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(NavPanelToggleButton).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('סינון מפרשים'));
    await tester.pumpAndSettle();

    IconButton button(String tooltip) => tester.widget(
      find.ancestor(
        of: find.byTooltip(tooltip),
        matching: find.byType(IconButton),
      ),
    );
    expect(button('אין ל$_withoutText קטע בפסקה זו').onPressed, isNull);
    final jump = find.ancestor(
      of: find.byTooltip('עבור ל$_withText'),
      matching: find.byType(IconButton),
    );
    expect(tester.widget<IconButton>(jump).onPressed, isNotNull);

    await tester.tap(jump);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // הבחירה יושבת לצד הרשימה ולכן לא נסגרת.
    expect(find.byTooltip('עבור ל$_withText'), findsOneWidget);
  });
}
