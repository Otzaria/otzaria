import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/personal_notes/utils/personal_notes_book_key.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/page_shape/page_shape_screen.dart';
import 'package:otzaria/text_book/view/tabbed_commentary_panel.dart';
import 'package:otzaria/widgets/layout/adaptive_side_pane.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_navigation_bloc.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_tabs_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

/// ה-listenWhen של חלונית ההערות ב-page_shape_screen.dart: טיוטה חדשה של
/// הספר הפתוח פותחת את החלונית על לשונית ההערות — גם במעבר מטיוטה לטיוטה.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const bookTitle = 'ספר א';
  final book = TextBook(title: bookTitle);

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    // קונפיגורציה ריקה + טורים מוסתרים → אין טורי מפרשים ואין גישה ל-DB.
    await Settings.setValue<String>(
      'page_shape_book_$bookTitle',
      'left|null||right|null||bottom|null||bottomRight|null',
    );
    await Settings.setValue<bool>('page_shape_global_visibility_left', false);
    await Settings.setValue<bool>('page_shape_global_visibility_right', false);
    await Settings.setValue<bool>('page_shape_global_visibility_bottom', false);
  });

  Future<({_EmittingNotesBloc notes, TextBookTab tab})> pumpScreen(
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(2000, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final textBookBloc = StubTextBookBloc(_loadedState(book));
    final notes = _EmittingNotesBloc();
    final settings = StubSettingsBloc(SettingsState.initial());
    final tab = TextBookTab(book: book, index: 0, blocOverride: textBookBloc);
    final navigation = StubNavigationBloc(
      const NavigationState(currentScreen: Screen.reading),
    );
    final tabs = StubTabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await textBookBloc.close();
      await notes.close();
      await settings.close();
      await navigation.close();
      await tabs.close();
      tab.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<PersonalNotesBloc>.value(value: notes),
              BlocProvider<SettingsBloc>.value(value: settings),
              BlocProvider<NavigationBloc>.value(value: navigation),
              BlocProvider<TabsBloc>.value(value: tabs),
            ],
            child: PageShapeScreen(openBookCallback: (_) {}, tab: tab),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<AdaptiveSidePane>(
            find.byWidgetPredicate(
              (w) =>
                  w is AdaptiveSidePane &&
                  w.alignment == AlignmentDirectional.centerStart,
            ),
          )
          .isOpen,
      isFalse,
    );
    return (notes: notes, tab: tab);
  }

  PersonalNotesState draft(String bookId, int line) =>
      const PersonalNotesState.initial().copyWith(
        isCreatingNewNote: true,
        newNoteBookId: bookId,
        newNoteLineNumber: line,
      );

  Future<void> emit(
    WidgetTester tester,
    _EmittingNotesBloc notes,
    PersonalNotesState state,
  ) async {
    notes.emitState(state);
    await tester.pumpAndSettle();
  }

  int activeTabIndex(WidgetTester tester) =>
      tester.widget<TabBar>(find.byType(TabBar)).controller!.index;

  AdaptiveSidePane sidebar(WidgetTester tester) =>
      tester.widget<AdaptiveSidePane>(
        find.byWidgetPredicate(
          (w) =>
              w is AdaptiveSidePane &&
              w.alignment == AlignmentDirectional.centerStart,
        ),
      );

  /// חלונית ההערות פתוחה: החלונית הצדדית פתוחה על לשונית ההערות.
  bool notesOpen(WidgetTester tester) =>
      sidebar(tester).isOpen && activeTabIndex(tester) == kNotesTabIndex;

  /// סגירת חלונית הצד בכפתור הסגירה שלה.
  Future<void> closePane(WidgetTester tester) async {
    sidebar(tester).onClose();
    await tester.pumpAndSettle();
    expect(sidebar(tester).isOpen, isFalse);
  }

  group('page_shape listener predicate', () {
    testWidgets('פותח כשמתחילים יצירת טיוטה (false -> true)', (tester) async {
      final screen = await pumpScreen(tester);
      await emit(tester, screen.notes, draft(personalNotesBookKey(book), 5));
      expect(notesOpen(tester), isTrue);
    });

    testWidgets('פותח כשעוברים מטיוטה של ספר אחד לטיוטה של ספר אחר', (
      tester,
    ) async {
      final screen = await pumpScreen(tester);
      // טיוטה של ספר אחר אינה פותחת את החלונית של הספר הזה.
      await emit(tester, screen.notes, draft('ספר ב', 5));
      expect(sidebar(tester).isOpen, isFalse);
      await emit(tester, screen.notes, draft(personalNotesBookKey(book), 5));
      expect(notesOpen(tester), isTrue);
    });

    testWidgets('רגרסיה: פותח כשעוברים משורה לשורה באותו ספר '
        '(מקש ימני "הוסף הערה" כשיש כבר טיוטה פתוחה)', (tester) async {
      final screen = await pumpScreen(tester);
      final key = personalNotesBookKey(book);
      await emit(tester, screen.notes, draft(key, 5));
      expect(notesOpen(tester), isTrue);
      await closePane(tester);
      await emit(tester, screen.notes, draft(key, 10));
      expect(
        notesOpen(tester),
        isTrue,
        reason: 'שינוי שורה באותו ספר חייב להפעיל את ה-listener',
      );
    });

    testWidgets('לא פותח כששום דבר רלוונטי לא השתנה', (tester) async {
      final screen = await pumpScreen(tester);
      await emit(
        tester,
        screen.notes,
        const PersonalNotesState.initial().copyWith(
          isLoading: true,
          bookId: bookTitle,
        ),
      );
      expect(sidebar(tester).isOpen, isFalse);
    });

    testWidgets('ביטול יצירת טיוטה (true -> false) אינו פותח את החלונית', (
      tester,
    ) async {
      final screen = await pumpScreen(tester);
      await emit(tester, screen.notes, draft(personalNotesBookKey(book), 5));
      await closePane(tester);
      await emit(tester, screen.notes, const PersonalNotesState.initial());
      expect(sidebar(tester).isOpen, isFalse);
    });
  });
}

class _EmittingNotesBloc extends StubPersonalNotesBloc {
  void emitState(PersonalNotesState state) => emit(state);
}

TextBookLoaded _loadedState(TextBook book) => TextBookLoaded(
  book: book,
  showLeftPane: false,
  content: const ['שורה א'],
  fontSize: 18,
  showSplitView: false,
  showPageShapeView: true,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const <Link>[],
  visibleLinks: const <Link>[],
  linksByLine: const {},
  tableOfContents: const [],
  visibleIndices: const [0],
  selectedIndex: 0,
  searchText: '',
);
