import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/page_shape/page_shape_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/text_book/view/split_book_edge_scroll.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_navigation_bloc.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_tabs_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

/// רצף הגלילה בין חלקי ספר מקרא מחולק — במסך העיון ובצורת הדף (#2786, שלב 2).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const totalLines = 25;
  final requested = <String>[];
  late SplitBookPartLoader originalLoader;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    originalLoader = splitBookPartLoader;
    requested.clear();
    splitBookPartLoader = (title, current) async {
      requested.add(title);
      return (book: TextBook(title: title), totalLines: totalLines);
    };
  });

  tearDown(() => splitBookPartLoader = originalLoader);

  Future<_RecordingTabsBloc> pumpPageShape(
    WidgetTester tester, {
    required String title,
    bool isTanach = true,
  }) async {
    // אין טורי מפרשים — אין גישה למסד.
    await Settings.setValue<String>(
      'page_shape_book_$title',
      'left|null||right|null||bottom|null||bottomRight|null',
    );
    for (final side in ['left', 'right', 'bottom']) {
      await Settings.setValue<bool>(
        'page_shape_global_visibility_$side',
        false,
      );
    }
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final book = TextBook(title: title);
    final textBookBloc = StubTextBookBloc(_loadedState(book, isTanach));
    final personalNotesBloc = StubPersonalNotesBloc(
      const PersonalNotesState.initial(),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final tab = TextBookTab(book: book, index: 0, blocOverride: textBookBloc);
    final navigationBloc = StubNavigationBloc(
      const NavigationState(currentScreen: Screen.reading),
    );
    final tabsBloc = _RecordingTabsBloc(
      const TabsState(tabs: [], currentTabIndex: 0).copyWith(tabs: [tab]),
    );

    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await textBookBloc.close();
      await personalNotesBloc.close();
      await settingsBloc.close();
      await navigationBloc.close();
      await tabsBloc.close();
      tab.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
              BlocProvider<NavigationBloc>.value(value: navigationBloc),
              BlocProvider<TabsBloc>.value(value: tabsBloc),
            ],
            child: PageShapeScreen(openBookCallback: (_) {}, tab: tab),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tabsBloc;
  }

  /// מסך העיון (לא צורת הדף).
  Future<_RecordingTabsBloc> pumpCombined(
    WidgetTester tester, {
    required String title,
    bool isPreviewMode = false,
  }) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final book = TextBook(title: title);
    final state = _loadedState(book, true, pageShape: false);
    final textBookBloc = StubTextBookBloc(state);
    final personalNotesBloc = StubPersonalNotesBloc(
      const PersonalNotesState.initial(),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final tab = TextBookTab(book: book, index: 0, blocOverride: textBookBloc);
    final tabsBloc = _RecordingTabsBloc(
      const TabsState(tabs: [], currentTabIndex: 0).copyWith(tabs: [tab]),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await textBookBloc.close();
      await personalNotesBloc.close();
      await settingsBloc.close();
      await tabsBloc.close();
      tab.dispose();
    });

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
            BlocProvider<TabsBloc>.value(value: tabsBloc),
          ],
          child: Scaffold(
            body: CombinedView(
              data: state.content,
              openBookCallback: (_) {},
              openLeftPaneTab: (_, {searchText}) {},
              textSize: 18,
              showCommentaryAsExpansionTiles: false,
              tab: tab,
              isPreviewMode: isPreviewMode,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    return tabsBloc;
  }

  /// גלגלת מעל הטקסט הראשי; [dy] חיובי — למטה.
  Future<void> wheel(WidgetTester tester, double dy, {Finder? over}) async {
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    final center = tester.getCenter(over ?? find.byType(SimpleTextViewer));
    await tester.sendEventToBinding(pointer.hover(center));
    await tester.sendEventToBinding(pointer.scroll(Offset(0, dy)));
    await tester.pump();
    await tester.pump();
  }

  testWidgets('צורת הדף: מעבר לסוף שמואל א — שמואל ב, בצורת הדף', (
    tester,
  ) async {
    final tabs = await pumpPageShape(tester, title: 'שמואל א');
    await wheel(tester, 200);

    expect(requested, ['שמואל ב']);
    final replace = tabs.events.whereType<ReplaceTab>().single;
    final next = replace.newTab as TextBookTab;
    expect(next.book.title, 'שמואל ב');
    expect(next.index, 0);
    expect(next.toJson()['showPageShapeView'], isTrue);
  });

  testWidgets('צורת הדף: מעבר לתחילת נחמיה — סוף עזרא', (tester) async {
    final tabs = await pumpPageShape(tester, title: 'נחמיה');
    await wheel(tester, -200);

    final next =
        tabs.events.whereType<ReplaceTab>().single.newTab as TextBookTab;
    expect(next.book.title, 'עזרא');
    expect(next.index, totalLines - 1);
  });

  testWidgets('צורת הדף: דחיפה קצרה מן הסף — אין מעבר', (tester) async {
    final tabs = await pumpPageShape(tester, title: 'מלכים א');
    await wheel(tester, 60);

    expect(requested, isEmpty);
    expect(tabs.events.whereType<ReplaceTab>(), isEmpty);
  });

  testWidgets('צורת הדף: ספר שאינו מחולק, או שאינו מקרא — אין מעבר', (
    tester,
  ) async {
    var tabs = await pumpPageShape(tester, title: 'בראשית');
    await wheel(tester, 200);
    expect(tabs.events.whereType<ReplaceTab>(), isEmpty);

    tabs = await pumpPageShape(tester, title: 'שמואל א', isTanach: false);
    await wheel(tester, 200);
    expect(tabs.events.whereType<ReplaceTab>(), isEmpty);
    expect(requested, isEmpty);
  });

  testWidgets('מסך העיון: מעבר לסוף מלכים א — מלכים ב', (tester) async {
    final tabs = await pumpCombined(tester, title: 'מלכים א');
    await wheel(tester, 200, over: find.byType(CombinedView));

    final next =
        tabs.events.whereType<ReplaceTab>().single.newTab as TextBookTab;
    expect(next.book.title, 'מלכים ב');
    expect(next.index, 0);
    expect(next.toJson()['showPageShapeView'], isFalse);
  });

  testWidgets('מסך העיון: מעבר לתחילת דברי הימים ב — סוף דברי הימים א', (
    tester,
  ) async {
    final tabs = await pumpCombined(tester, title: 'דברי הימים ב');
    await wheel(tester, -200, over: find.byType(CombinedView));

    final next =
        tabs.events.whereType<ReplaceTab>().single.newTab as TextBookTab;
    expect(next.book.title, 'דברי הימים א');
    expect(next.index, totalLines - 1);
  });

  testWidgets('מסך העיון בתצוגה מקדימה — אין מעבר', (tester) async {
    final tabs = await pumpCombined(
      tester,
      title: 'שמואל א',
      isPreviewMode: true,
    );
    await wheel(tester, 200, over: find.byType(CombinedView));

    expect(requested, isEmpty);
    expect(tabs.events.whereType<ReplaceTab>(), isEmpty);
  });
}

class _RecordingTabsBloc extends StubTabsBloc {
  _RecordingTabsBloc(super.initialState);

  final List<TabsEvent> events = [];

  @override
  void add(TabsEvent event) {
    events.add(event);
    super.add(event);
  }
}

TextBookLoaded _loadedState(
  TextBook book,
  bool isTanach, {
  bool pageShape = true,
}) => TextBookLoaded(
  book: book,
  showLeftPane: false,
  content: const ['פסוק א', 'פסוק ב', 'פסוק ג'],
  fontSize: 18,
  showSplitView: false,
  showPageShapeView: pageShape,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const <Link>[],
  visibleLinks: const <Link>[],
  linksByLine: const {},
  tableOfContents: const [],
  removeNikud: false,
  removePunctuation: false,
  visibleIndices: const [0, 1, 2],
  selectedIndex: 0,
  searchText: '',
  searchMode: SearchMode.exact,
  isTanach: isTanach,
);
