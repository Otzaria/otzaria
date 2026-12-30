import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/book_version.dart';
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
import 'package:otzaria/tabs/models/tab_page_shape_layout.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/page_shape/page_shape_screen.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_commentary_selection.dart';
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
  late Future<List<BookVersionInfo>> Function(TextBook) originalVersions;
  late Future<List<String>> Function(TextBook, TextBookBloc)
  originalCommentators;
  late void Function(String) originalOpenFailed;
  final failures = <String>[];

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    originalLoader = splitBookPartLoader;
    originalLastLine = splitBookPartLastLine;
    originalVersions = splitBookPartVersions;
    originalCommentators = splitBookPartCommentators;
    originalOpenFailed = splitBookPartOpenFailed;
    failures.clear();
    splitBookPartOpenFailed = failures.add;
    splitBookPartCommentators = (book, _) async => [
      'רש"י על ${book.title}',
      'מצודת דוד על ${book.title}',
      'הערות',
    ];
    splitBookPartLastLine = (_) async => 842;
    splitBookPartVersions = (_) async => const [];
    requested.clear();
    splitBookPartLoader = (title, current) async {
      requested.add(title);
      return TextBook(title: title);
    };
  });

  tearDown(() {
    splitBookPartLoader = originalLoader;
    splitBookPartLastLine = originalLastLine;
    splitBookPartVersions = originalVersions;
    splitBookPartCommentators = originalCommentators;
    splitBookPartOpenFailed = originalOpenFailed;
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
    TextBook? book,
    List<String> activeCommentators = const [],
  }) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    book ??= TextBook(title: title);
    final state = _loadedState(
      book,
      true,
      pageShape: false,
      lineCount: lineCount,
      activeCommentators: activeCommentators,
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
    expect(
      tester.getSemantics(find.bySemanticsLabel('המשך למלכים ב')),
      containsSemantics(
        isButton: true,
        hasTapAction: true,
        label: 'המשך למלכים ב',
      ),
    );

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

  for (final (title, target, index, backwards) in [
    ('שמואל א', 'שמואל ב', 106, false),
    ('שמואל ב', 'שמואל א', 190, true),
  ]) {
    testWidgets('מהדורה חלקית עם שם זהה נפתחת בקצה הנכון: $title', (
      tester,
    ) async {
      const versionTitle = 'Miqra according to the Masorah';
      splitBookPartVersions = (book) async {
        expect(book.title, target);
        return const [
          BookVersionInfo(
            versionTitle: versionTitle,
            heVersionTitle: 'מקרא על פי המסורה',
            hasContent: true,
            startLine: 106,
            endLine: 190,
          ),
        ];
      };
      final tabs = await pumpCombined(
        tester,
        title: title,
        book: TextBook(title: title, versionTitle: versionTitle),
      );

      await tester.tap(backwards ? previousButton : nextButton);
      await tester.pumpAndSettle();

      final next =
          tabs.events.whereType<ReplaceTab>().single.newTab as TextBookTab;
      addTearDown(next.dispose);
      expect(next.index, index);
      expect(next.book.versionTitle, versionTitle);
      expect(next.book.heVersionTitle, 'מקרא על פי המסורה');
    });
  }

  testWidgets('כשאין מהדורה תואמת עם תוכן נפתח הנוסח הממוזג', (tester) async {
    const versionTitle = 'Miqra according to the Masorah';
    splitBookPartVersions = (_) async => const [
      BookVersionInfo(versionTitle: versionTitle, hasContent: false),
      BookVersionInfo(
        versionTitle: 'Another version',
        heVersionTitle: 'מקרא על פי המסורה',
        hasContent: true,
      ),
    ];
    final tabs = await pumpCombined(
      tester,
      title: 'שמואל א',
      book: TextBook(
        title: 'שמואל א',
        versionTitle: versionTitle,
        heVersionTitle: 'מקרא על פי המסורה',
      ),
    );

    await tester.tap(nextButton);
    await tester.pumpAndSettle();

    final next =
        tabs.events.whereType<ReplaceTab>().single.newTab as TextBookTab;
    addTearDown(next.dispose);
    expect(next.index, 0);
    expect(next.book.versionTitle, isNull);
  });

  testWidgets('החזרה מופיעה רק בראש: אחרי גלילה פנימה — נעלמת', (tester) async {
    await pumpCombined(tester, title: 'שמואל ב', lineCount: 200);
    expect(previousButton, findsOneWidget);

    await tester.fling(find.byType(CombinedView), const Offset(0, -600), 2000);
    await tester.pumpAndSettle();
    expect(previousButton, findsNothing);
  });

  testWidgets('חלק באותו מזהה קטגוריה נפתח מהמסד של הספר הנוכחי', (
    tester,
  ) async {
    final source = BookSource.attached('alternative');
    final current = TextBook(title: 'שמואל א', categoryId: 3, source: source);
    final official = TextBook(title: 'שמואל ב', categoryId: 3);
    final sameSource = TextBook(
      title: 'שמואל ב',
      categoryId: 3,
      source: source,
    );
    final library = Library(categories: [])
      ..books = [official, current]
      ..offTreeBooks = [sameSource];
    DataRepository.instance.library = Future.value(library);
    addTearDown(DataRepository.instance.invalidateLibraryCache);
    splitBookPartLoader = originalLoader;

    final tabs = await pumpCombined(
      tester,
      title: current.title,
      book: current,
    );
    await tester.tap(nextButton);
    await tester.pumpAndSettle();

    final next =
        tabs.events.whereType<ReplaceTab>().single.newTab as TextBookTab;
    addTearDown(next.dispose);
    expect(next.book.source, source);
  });

  testWidgets('לחיצה כפולה בזמן טעינה מבקשת מעבר אחד', (tester) async {
    final result = Completer<TextBook?>();
    splitBookPartLoader = (title, _) {
      requested.add(title);
      return result.future;
    };
    final tabs = await pumpCombined(tester, title: 'שמואל א');
    await tester.tap(nextButton);
    await tester.tap(nextButton);
    expect(requested, ['שמואל ב']);

    result.complete(TextBook(title: 'שמואל ב'));
    await tester.pumpAndSettle();

    final next =
        tabs.events.whereType<ReplaceTab>().single.newTab as TextBookTab;
    addTearDown(next.dispose);
  });

  testWidgets('סגירת העיון בזמן טעינה מבטלת את החלפת הלשונית', (tester) async {
    final result = Completer<TextBook?>();
    splitBookPartLoader = (_, _) => result.future;
    final tabs = await pumpCombined(tester, title: 'שמואל א');
    await tester.tap(nextButton);
    await tester.pumpWidget(const SizedBox.shrink());

    result.complete(TextBook(title: 'שמואל ב'));
    await tester.pumpAndSettle();

    expect(tabs.events.whereType<ReplaceTab>(), isEmpty);
    expect(failures, isEmpty);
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

  testWidgets('המפרשים עוברים לפי משפחה: רש"י על שמואל א ← רש"י על שמואל ב', (
    tester,
  ) async {
    final tabs = await pumpCombined(
      tester,
      title: 'שמואל א',
      activeCommentators: const [
        'רש"י על שמואל א',
        'הערות',
        'מלבי"ם על שמואל א',
      ],
    );

    await tester.tap(nextButton);
    await tester.pumpAndSettle();

    final next =
        tabs.events.whereType<ReplaceTab>().single.newTab as TextBookTab;
    // מלבי"ם אינו בין מפרשי שמואל ב שבמבחן — נשמט ואינו נשאר על שמואל א.
    expect(next.commentators, ['רש"י על שמואל ב', 'הערות']);
  });

  testWidgets('רשימת מפרשי החלק הבא אינה נטענת — ברירת המחדל שלו', (
    tester,
  ) async {
    splitBookPartCommentators = (_, _) async => throw StateError('busy');
    final tabs = await pumpCombined(
      tester,
      title: 'שמואל א',
      activeCommentators: const ['רש"י על שמואל א'],
    );

    await tester.tap(nextButton);
    await tester.pumpAndSettle();

    final next =
        tabs.events.whereType<ReplaceTab>().single.newTab as TextBookTab;
    expect(next.commentators, isNull);
  });

  testWidgets('פריסת הטורים וחלונית המפרשים של הלשונית עוברות לחלק הבא', (
    tester,
  ) async {
    final tabs = await pumpCombined(tester, title: 'שמואל א');
    (tabs.state.tabs.single as TextBookTab).commentaryPaneOpen = true;
    final layout = PageShapeTabLayout(
      commentators: const {'left': 'רש"י', 'right': 'מצודת דוד'},
      visibility: const {'left': false},
    );
    (tabs.state.tabs.single as TextBookTab).pageShapeLayout.setOverride(
      layout,
    );

    await tester.tap(nextButton);
    await tester.pumpAndSettle();

    final next =
        tabs.events.whereType<ReplaceTab>().single.newTab as TextBookTab;
    expect(next.pageShapeLayout.localLayout, layout);
    expect(next.commentaryPaneOpen, isTrue);
  });

  testWidgets('בצורת הדף טור מקומי חוזר למנחת שי של שמואל א', (
    tester,
  ) async {
    const source = 'מנחת שי על שמואל ב';
    const target = 'מנחת שי על שמואל א';
    const available = ['מנחת שי על ישעיהו', target, 'רש"י על שמואל א'];
    splitBookPartCommentators = (_, _) async => available;
    final tabs = await pumpPageShape(tester, title: 'שמואל ב');
    final tab = tabs.state.tabs.single as TextBookTab;
    tab.pageShapeLayout.setOverride(
      PageShapeTabLayout(
        commentators: {
          'left': source,
          'right': encodePageShapeCommentatorsSelection(
            [source, 'רש"י על שמואל ב'],
            forceMultipleMode: true,
          ),
          'bottom': pageShapeRemainingCommentatorsValue,
        },
        visibility: const {'left': false},
      ),
    );

    await tester.tap(previousButton);
    await tester.pump();

    final previous =
        tabs.events.whereType<ReplaceTab>().single.newTab as TextBookTab;
    addTearDown(previous.dispose);
    final layout = previous.pageShapeLayout.localLayout!;
    expect(layout.visibility['left'], isFalse);
    expect(layout.commentators['bottom'], pageShapeRemainingCommentatorsValue);
    expect(
      resolvePageShapeCommentatorSelection(
        selection: layout.commentators['left'],
        availableCommentators: available,
        commentedBookTitle: previous.book.title,
      ),
      target,
    );
    expect(
      decodePageShapeCommentatorsSelection(layout.commentators['right']),
      [target, 'רש"י על שמואל א'],
    );
  });

  for (final loadFails in [false, true]) {
    testWidgets('טור מקומי אינו בוחר מפרש מספר זר (כשל טעינה: $loadFails)', (
      tester,
    ) async {
      const source = 'מנחת שי על שמואל ב';
      const available = ['מנחת שי על ישעיהו', 'רש"י על שמואל א'];
      splitBookPartCommentators = (_, _) async {
        if (loadFails) throw StateError('busy');
        return available;
      };
      final tabs = await pumpPageShape(tester, title: 'שמואל ב');
      final tab = tabs.state.tabs.single as TextBookTab;
      tab.pageShapeLayout.setOverride(
        PageShapeTabLayout(
          commentators: {
            'left': source,
            'right': encodePageShapeCommentatorsSelection(
              [source, 'רש"י'],
              forceMultipleMode: true,
            ),
          },
          visibility: const {'left': false},
        ),
      );

      await tester.tap(previousButton);
      await tester.pump();

      final previous =
          tabs.events.whereType<ReplaceTab>().single.newTab as TextBookTab;
      addTearDown(previous.dispose);
      final layout = previous.pageShapeLayout.localLayout!;
      expect(layout.visibility['left'], isFalse);
      expect(
        resolvePageShapeCommentatorSelection(
          selection: layout.commentators['left'],
          availableCommentators: available,
          commentedBookTitle: previous.book.title,
        ),
        isNull,
      );
      expect(
        decodePageShapeCommentatorsSelection(layout.commentators['right']),
        [
          'רש"י',
        ],
      );
    });
  }

  testWidgets('כשל בטעינת החלק — הודעה, והקורא נשאר במקומו', (tester) async {
    splitBookPartLoader = (_, _) async => throw StateError('DbReadWorkerBusy');
    final tabs = await pumpCombined(tester, title: 'שמואל א');

    await tester.tap(nextButton);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(tabs.events.whereType<ReplaceTab>(), isEmpty);
    expect(failures, ['שמואל ב']);

    // חלק שאינו בספרייה — כמו כשל.
    splitBookPartLoader = (_, _) async => null;
    await tester.tap(nextButton);
    await tester.pumpAndSettle();
    expect(tabs.events.whereType<ReplaceTab>(), isEmpty);
    expect(failures, ['שמואל ב', 'שמואל ב']);
  });

  testWidgets('הגדלת החלון בקצה — הכפתור אינו נעלם אף לפריים אחד', (
    tester,
  ) async {
    await pumpCombined(tester, title: 'שמואל א');
    expect(nextButton, findsOneWidget);

    tester.view.physicalSize = const Size(900, 900);
    await tester.pump();
    expect(nextButton, findsOneWidget);
    await tester.pump();
    expect(nextButton, findsOneWidget);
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
  List<String> activeCommentators = const [],
}) => TextBookLoaded(
  book: book,
  showLeftPane: false,
  content: List.generate(lineCount, (i) => 'פסוק $i'),
  fontSize: 18,
  showSplitView: false,
  showPageShapeView: pageShape,
  activeCommentators: activeCommentators,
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
