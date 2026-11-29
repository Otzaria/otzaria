import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/services/target_line_links_service.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';
import '../../test_helpers/stub_settings_bloc.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Settings.init(cacheProvider: MemoryCacheProvider()));
  tearDown(TargetLineLinksService.resetInstanceForTesting);

  for (final combined in [true, false]) {
    testWidgets(
      'איתור מבחירה זמין ב${combined ? 'קריאה רציפה' : 'צורת הדף'} ורק לטקסט לא ריק (4018, 3046)',
      (tester) async {
        const source = 'בְּרֵאשִׁית א א';
        final book = TextBook(title: 'ספר בדיקה');
        final bloc = _TextBookBloc(_loaded(book, source, combined));
        final settings = StubSettingsBloc(SettingsState.initial());
        final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
        final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
        final tabs = _TabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));
        final navigation = _NavigationBloc();
        addTearDown(() async {
          await tabs.close();
          await navigation.close();
          await settings.close();
          await notes.close();
          tab.dispose();
        });
        await tester.binding.setSurfaceSize(const Size(1000, 700));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final viewer = combined
            ? CombinedView(
                data: const [source],
                tab: tab,
                textSize: 18,
                showCommentaryAsExpansionTiles: true,
                openBookCallback: (_) {},
                openLeftPaneTab: (_, {searchText}) {},
              )
            : SimpleTextViewer(
                content: const [source],
                fontSize: 18,
                isMainText: true,
                tab: tab,
                openBookCallback: (_) {},
                onOpenSearch: (_) {},
              );
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('he', 'IL'),
            supportedLocales: const [Locale('he', 'IL')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: MultiBlocProvider(
              providers: [
                BlocProvider<TextBookBloc>.value(value: bloc),
                BlocProvider<SettingsBloc>.value(value: settings),
                BlocProvider<PersonalNotesBloc>.value(value: notes),
                BlocProvider<TabsBloc>.value(value: tabs),
                BlocProvider<NavigationBloc>.value(value: navigation),
              ],
              child: Scaffold(body: viewer),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final viewerFinder = find.byType(
          combined ? CombinedView : SimpleTextViewer,
        );
        final menuFinder = find
            .descendant(
              of: viewerFinder,
              matching: find.byType(AppContextMenuRegion),
            )
            .first;
        AppContextMenuEntry action() {
          final menu = tester.widget<AppContextMenuRegion>(menuFinder);
          return menu
              .menuBuilder(
                tester.element(menuFinder),
                tester.getCenter(menuFinder),
              )
              .singleWhere((entry) => entry.label == 'אתר מראה מקום');
        }

        expect(action().enabled, isFalse);
        expect(action().onTap, isNull);
        final selection = tester.widget<SelectableRegion>(
          find.descendant(
            of: viewerFinder,
            matching: find.byType(SelectableRegion),
          ),
        );
        selection.onSelectionChanged!(const SelectedContent(plainText: source));
        await tester.pump();
        expect(action().enabled, isTrue);
        expect(action().onTap, isNotNull);
        selection.onSelectionChanged!(const SelectedContent(plainText: ' \n '));
        await tester.pump();
        expect(action().enabled, isFalse);
        expect(action().onTap, isNull);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}

TextBookLoaded _loaded(TextBook book, String source, bool combined) =>
    TextBookLoaded(
      book: book,
      showLeftPane: false,
      content: [source],
      fontSize: 18,
      showSplitView: false,
      showPageShapeView: !combined,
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
    );

class _TextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TextBookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) {});
  }
  @override
  final TextBookRepository repository = _TextBookRepository();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TextBookRepository implements TextBookRepository {
  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => [];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TabsBloc extends Bloc<TabsEvent, TabsState> implements TabsBloc {
  _TabsBloc(super.initialState) {
    on<TabsEvent>((event, emit) {});
  }
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NavigationBloc extends Bloc<NavigationEvent, NavigationState>
    implements NavigationBloc {
  _NavigationBloc()
    : super(const NavigationState(currentScreen: Screen.reading)) {
    on<NavigationEvent>((event, emit) {});
  }
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
