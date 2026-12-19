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
import 'package:otzaria/text_book/view/split_book_next_part_button.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_navigation_bloc.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_tabs_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

/// כפתור המעבר לחלק הבא בספר מקרא מחולק — במסך העיון ובצורת הדף (#2786, שלב 2).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final requested = <String>[];
  late SplitBookPartLoader originalLoader;
  late Future<int> Function(TextBook) originalLastLine;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    originalLoader = splitBookPartLoader;
    originalLastLine = splitBookPartLastLine;
    splitBookPartLastLine = (_) async => 842;
    requested.clear();
    splitBookPartLoader = (title, current) async {
      requested.add(title);
      return TextBook(title: title);
    };
  });

  tearDown(() {
    splitBookPartLoader = originalLoader;
    splitBookPartLastLine = originalLastLine;
  });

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
    int lineCount = 3,
  }) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final book = TextBook(title: title);
    final state = _loadedState(
      book,
      true,
      pageShape: false,
      lineCount: lineCount,
    );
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

  final nextButton = find.byKey(const ValueKey('split-book-next-part'));

  testWidgets('צורת הדף: בסוף שמואל א — כפתור לשמואל ב, ולחיצה פותחת אותו', (
    tester,
  ) async {
    final tabs = await pumpPageShape(tester, title: 'שמואל א');

    expect(nextButton, findsOneWidget);
    expect(find.text('המשך לשמואל ב'), findsOneWidget);
    await tester.tap(nextButton);
    await tester.pumpAndSettle();

    expect(requested, ['שמואל ב']);
    final replace = tabs.events.whereType<ReplaceTab>().single;
    final next = replace.newTab as TextBookTab;
    expect(next.book.title, 'שמואל ב');
    expect(next.index, 0);
    expect(next.toJson()['showPageShapeView'], isTrue);
  });

  testWidgets('צורת הדף: ספר שאינו חלק ראשון, או שאינו מקרא — אין כפתור', (
    tester,
  ) async {
    await pumpPageShape(tester, title: 'נחמיה');
    expect(nextButton, findsNothing);

    await pumpPageShape(tester, title: 'בראשית');
    expect(nextButton, findsNothing);

    await pumpPageShape(tester, title: 'שמואל א', isTanach: false);
    expect(nextButton, findsNothing);
  });

  testWidgets('מסך העיון: בסוף מלכים א — כפתור למלכים ב, באותה צורת תצוגה', (
    tester,
  ) async {
    final tabs = await pumpCombined(tester, title: 'מלכים א');

    expect(find.text('המשך למלכים ב'), findsOneWidget);
    await tester.tap(nextButton);
    await tester.pumpAndSettle();

    final next =
        tabs.events.whereType<ReplaceTab>().single.newTab as TextBookTab;
    expect(next.book.title, 'מלכים ב');
    expect(next.index, 0);
    expect(next.toJson()['showPageShapeView'], isFalse);
  });

  final previousButton = find.byKey(
    const ValueKey('split-book-previous-part'),
  );

  testWidgets('מסך העיון: בראש שמואל ב — חזרה אל סוף שמואל א', (tester) async {
    final tabs = await pumpCombined(tester, title: 'שמואל ב');

    expect(find.text('חזור לשמואל א'), findsOneWidget);
    expect(nextButton, findsNothing);
    await tester.tap(previousButton);
    await tester.pumpAndSettle();

    final previous =
        tabs.events.whereType<ReplaceTab>().single.newTab as TextBookTab;
    expect(previous.book.title, 'שמואל א');
    expect(previous.index, 842);
  });

  testWidgets('החזרה מופיעה רק בראש: אחרי גלילה פנימה — נעלמת', (tester) async {
    await pumpCombined(tester, title: 'שמואל ב', lineCount: 200);
    expect(previousButton, findsOneWidget);

    await tester.fling(find.byType(CombinedView), const Offset(0, -600), 2000);
    await tester.pumpAndSettle();
    expect(previousButton, findsNothing);
  });

  testWidgets('מסך העיון בתצוגה מקדימה — אין כפתור', (tester) async {
    await pumpCombined(tester, title: 'שמואל א', isPreviewMode: true);

    expect(nextButton, findsNothing);
    expect(requested, isEmpty);
  });

  testWidgets('הכפתור מופיע רק בקצה: ברשימה ארוכה — אחרי הגלילה לסוף', (
    tester,
  ) async {
    await pumpCombined(tester, title: 'שמואל א', lineCount: 200);
    expect(nextButton, findsNothing);

    await tester.fling(
      find.byType(CombinedView),
      const Offset(0, -20000),
      20000,
    );
    await tester.pumpAndSettle();
    expect(nextButton, findsOneWidget);

    await tester.fling(find.byType(CombinedView), const Offset(0, 400), 2000);
    await tester.pumpAndSettle();
    expect(nextButton, findsNothing);
  });

  testWidgets('הכפתור לא מסתיר את השורה האחרונה', (tester) async {
    await pumpCombined(tester, title: 'שמואל א', lineCount: 200);
    await tester.fling(
      find.byType(CombinedView),
      const Offset(0, -20000),
      20000,
    );
    await tester.pumpAndSettle();

    final lastLine = find.textContaining('פסוק 199');
    expect(nextButton, findsOneWidget);
    expect(lastLine, findsOneWidget);
    expect(
      tester.getRect(lastLine).bottom,
      lessThanOrEqualTo(tester.getRect(nextButton).top),
    );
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
  int lineCount = 3,
}) => TextBookLoaded(
  book: book,
  showLeftPane: false,
  content: List.generate(lineCount, (i) => 'פסוק $i'),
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
  visibleIndices: List.generate(lineCount, (i) => i),
  selectedIndex: 0,
  searchText: '',
  searchMode: SearchMode.exact,
  isTanach: isTanach,
);
