import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_event.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/commentators_list_screen.dart';
import 'package:otzaria/text_book/view/splited_view/splited_view_screen.dart';
import 'package:otzaria/text_book/view/tabbed_commentary_panel.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/tour/bloc/tour_state.dart';
import 'package:otzaria/tour/models/live_tip.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';
import 'package:otzaria/widgets/layout/adaptive_side_pane.dart';
import 'package:otzaria/widgets/navigation/panel_tab_header.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_settings_bloc.dart';
import '../../test_helpers/stub_tabs_bloc.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

/// טוגל חלונית המפרשים חייב לעבוד גם במצב "מפרשים מתחת",
/// שבו אותה חלונית משמשת לסינון ולבחירת מפרשים.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const bookTitle = 'ספר בדיקה';

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  Future<void> setSurfaceSize(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<TextBookTab> pumpSplitedView(
    WidgetTester tester, {
    required bool showSplitView,
    TextBookTab? openedTab,
    List<String> activeCommentators = const [],
    List<String> availableCommentators = const [],
    bool commentatorsLoaded = false,
    bool defaultCommentaryOpen = false,
  }) async {
    final book = TextBook(title: bookTitle);
    final textBookBloc = EmittingStubTextBookBloc(
      _loadedState(
        book,
        showSplitView: showSplitView,
        activeCommentators: activeCommentators,
        availableCommentators: availableCommentators,
        commentatorsLoaded: commentatorsLoaded,
      ),
    );
    final personalNotesBloc = _TestPersonalNotesBloc(
      const PersonalNotesState.initial(),
    );
    final settingsBloc = StubSettingsBloc(
      SettingsState.initial().copyWith(
        defaultCommentaryOpen: defaultCommentaryOpen,
      ),
    );
    final tab =
        openedTab ??
        TextBookTab(book: book, index: 0, blocOverride: textBookBloc);
    final tabsBloc = StubTabsBloc(
      TabsState(tabs: [tab], currentTabIndex: 0),
    );
    final tourCubit = _TestTourCubit();

    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await textBookBloc.close();
      await personalNotesBloc.close();
      await settingsBloc.close();
      await tabsBloc.close();
      await tourCubit.close();
      tab.dispose();
    });

    await setSurfaceSize(tester, const Size(1200, 800));

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: textBookBloc),
          BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<TabsBloc>.value(value: tabsBloc),
          BlocProvider<TourCubit>.value(value: tourCubit),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SplitedViewScreen(
              content: const ['פסקה א', 'פסקה ב'],
              openBookCallback: (_) {},
              searchTextController: TextEditingValue.empty,
              openLeftPaneTab: (_, {searchText}) {},
              onSelectedTextChanged: null,
              tab: tab,
              showSplitView: showSplitView,
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
    return tab;
  }

  testWidgets('לחיצה חוזרת על הערת מפרש משמרת מקור ומבקשת חשיפה', (
    tester,
  ) async {
    final tab = await pumpSplitedView(tester, showSplitView: true);
    tab.toggleCommentatorsPaneNotifier.value++;
    await tester.pumpAndSettle();
    final bloc =
        tester.element(find.byType(SplitedViewScreen)).read<PersonalNotesBloc>()
            as _TestPersonalNotesBloc;
    final link = Link(
      heRef: 'מפרש בדיקה א',
      index1: 1,
      path2: 'מפרש בדיקה',
      index2: 7,
      connectionType: 'commentary',
      targetSource: BookSource.user,
      targetCategoryId: 9,
    );

    void openNote() => tester
        .widget<TabbedCommentaryPanel>(find.byType(TabbedCommentaryPanel))
        .onOpenPersonalNote!(link, 7);

    openNote();
    await tester.pumpAndSettle();
    bloc.events.clear();
    openNote();
    await tester.pumpAndSettle();

    expect(
      bloc.events,
      contains(const LoadPersonalNotes('מפרש בדיקה|user', categoryId: 9)),
    );
    expect(bloc.events, contains(const RequestExpandNotesForLine(7)));
  });

  group('קיצור מפרשים (toggleCommentatorsPaneNotifier) במצב "מפרשים מתחת"', () {
    testWidgets(
      'פתיחה: יריית ה-notifier פותחת את החלונית בלשונית סינון/בחירת מפרשים',
      (tester) async {
        final tab = await pumpSplitedView(tester, showSplitView: false);

        // במצב התחלתי החלונית סגורה וידית הפתיחה גלויה
        expect(find.byType(PanelOpenHandle), findsOneWidget);
        expect(find.byType(CommentatorsListView), findsNothing);

        // יריית ה-notifier (דימוי קיצור המקלדת)
        tab.toggleCommentatorsPaneNotifier.value++;
        await tester.pumpAndSettle();

        // החלונית נפתחת ומציגה את לשונית בחירת המפרשים (CommentatorsListView)
        expect(find.byType(PanelOpenHandle), findsNothing);
        expect(
          find.byType(CommentatorsListView),
          findsOneWidget,
          reason: 'במצב מפרשים מתחת, הקיצור צריך לפתוח את חלונית בחירת המפרשים (issue #1161)',
        );
      },
    );

    testWidgets(
      'סגירה: יריית ה-notifier בפעם השנייה סוגרת את החלונית',
      (tester) async {
        final tab = await pumpSplitedView(tester, showSplitView: false);

        // ירייה 1: פתיחה
        tab.toggleCommentatorsPaneNotifier.value++;
        await tester.pumpAndSettle();
        expect(find.byType(CommentatorsListView), findsOneWidget);

        // ירייה 2: סגירה
        tab.toggleCommentatorsPaneNotifier.value++;
        await tester.pumpAndSettle();

        expect(find.byType(PanelOpenHandle), findsOneWidget);
      },
    );
  });

  testWidgets(
    '"הצג את כל המפרשים" פותח את חלונית המפרשים גם כשפתיחתה האוטומטית כבויה '
    '(issue #4993)',
    (tester) async {
      expect(SettingsState.initial().defaultCommentaryOpen, isFalse);
      final opened = await buildLinkTargetTab(
        Link(
          heRef: 'משנה מכות א א',
          index1: 1,
          path2: 'משנה מכות',
          index2: 1,
          connectionType: LinkTypes.source,
        ),
        commentators: const ['ברטנורא'],
      );
      final tab = await pumpSplitedView(
        tester,
        showSplitView: true,
        openedTab: opened as TextBookTab,
        activeCommentators: const ['ברטנורא'],
      );

      expect(find.byType(TabbedCommentaryPanel), findsOneWidget);
      expect(find.byType(PanelOpenHandle), findsNothing);
      expect(tab.openCommentaryPane, isFalse);
      final clone = tab.clone() as TextBookTab;
      expect(clone.openCommentaryPane, isFalse);
      clone.dispose();
      tab.toggleCommentatorsPaneNotifier.value++;
      await tester.pumpAndSettle();
      expect(find.byType(PanelOpenHandle), findsOneWidget);
      tab.commentaryPaneRequest.value = true;
      await tester.pumpAndSettle();
      expect(find.byType(PanelOpenHandle), findsNothing);
      expect(tab.openCommentaryPane, isFalse);
    },
  );

  group('קיצור מפרשים (toggleCommentatorsPaneNotifier) במצב "מפרשים בצד"', () {
    testWidgets('פתיחה וסגירה פועלות כסדרן', (tester) async {
      final tab = await pumpSplitedView(tester, showSplitView: true);

      // במצב split view עם התחלה ללא initialTabIndex:
      // ירייה 1: פתיחה
      tab.toggleCommentatorsPaneNotifier.value++;
      await tester.pumpAndSettle();
      expect(find.byType(TabbedCommentaryPanel), findsOneWidget);

      // ירייה 2: סגירה
      tab.toggleCommentatorsPaneNotifier.value++;
      await tester.pumpAndSettle();
      expect(find.byType(PanelOpenHandle), findsOneWidget);
    });
  });

  // #5947: הקיצור פותח וסוגר את החלונית כולה, בלי קשר ללשונית שמוצגת בה.
  group('קיצור מפרשים כשהחלונית על לשונית הקישורים', () {
    int shownTab(WidgetTester tester) => tester
        .widget<TabbedCommentaryPanel>(find.byType(TabbedCommentaryPanel))
        .initialTabIndex!;

    Future<TextBookTab> openOnLinksTab(WidgetTester tester) async {
      final tab = await pumpSplitedView(tester, showSplitView: true);
      tab.toggleCommentatorsPaneNotifier.value++;
      await tester.pumpAndSettle();
      await tester.tap(find.text('קישורים'));
      await tester.pumpAndSettle();
      expect(shownTab(tester), kLinksTabIndex);
      return tab;
    }

    testWidgets('הקיצור סוגר את החלונית ולא עובר למפרשים', (tester) async {
      final tab = await openOnLinksTab(tester);

      tab.toggleCommentatorsPaneNotifier.value++;
      await tester.pumpAndSettle();

      expect(find.byType(PanelOpenHandle), findsOneWidget);
    });

    testWidgets('פתיחה חוזרת מציגה את הלשונית שהייתה פתוחה', (tester) async {
      final tab = await openOnLinksTab(tester);
      tab.toggleCommentatorsPaneNotifier.value++;
      await tester.pumpAndSettle();

      tab.toggleCommentatorsPaneNotifier.value++;
      await tester.pumpAndSettle();

      expect(find.byType(PanelOpenHandle), findsNothing);
      expect(shownTab(tester), kLinksTabIndex);
    });
  });

  group('הצצה בחלונית המפרשים בריחוף על הידית', () {
    AdaptiveSidePane pane(WidgetTester tester) =>
        tester.widget<AdaptiveSidePane>(find.byType(AdaptiveSidePane).first);

    double readerWidth(WidgetTester tester) =>
        tester.getSize(find.byType(CombinedView).first).width;

    Future<TestGesture> addMouse(WidgetTester tester) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(700, 700));
      addTearDown(mouse.removePointer);
      await tester.pump();
      return mouse;
    }

    Future<void> hoverHandle(WidgetTester tester, TestGesture mouse) async {
      await mouse.moveTo(tester.getCenter(find.byType(PanelOpenHandle)));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
    }

    testWidgets('ריחוף מציג את החלונית מעל הטקסט ויציאה סוגרת אותה', (
      tester,
    ) async {
      final tab = await pumpSplitedView(tester, showSplitView: true);
      final widthBefore = readerWidth(tester);
      final savedBefore = tab.commentaryPaneOpen;
      final mouse = await addMouse(tester);

      await hoverHandle(tester, mouse);
      expect(pane(tester).isOpen, isTrue);
      expect(pane(tester).floatOverContent, isTrue);
      expect(pane(tester).showScrim, isFalse);
      expect(readerWidth(tester), widthBefore);

      await mouse.moveTo(
        tester.getCenter(find.byType(TabbedCommentaryPanel)),
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(pane(tester).isOpen, isTrue);

      await mouse.moveTo(const Offset(1100, 700));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(pane(tester).isOpen, isFalse);
      expect(tab.commentaryPaneOpen, savedBefore);
    });

    testWidgets('מעבר חולף על הידית אינו פותח', (tester) async {
      await pumpSplitedView(tester, showSplitView: true);
      final mouse = await addMouse(tester);

      await mouse.moveTo(tester.getCenter(find.byType(PanelOpenHandle)));
      await tester.pump(const Duration(milliseconds: 50));
      await mouse.moveTo(const Offset(700, 700));
      await tester.pump(const Duration(milliseconds: 500));
      expect(pane(tester).isOpen, isFalse);
    });

    testWidgets('לחיצה על הידית בזמן הצצה פותחת את החלונית לצד הטקסט', (
      tester,
    ) async {
      final tab = await pumpSplitedView(tester, showSplitView: true);
      final widthBefore = readerWidth(tester);
      final mouse = await addMouse(tester);
      await hoverHandle(tester, mouse);

      await mouse.down(tester.getCenter(find.byType(PanelOpenHandle)));
      await mouse.up();
      await tester.pumpAndSettle();
      await mouse.moveTo(const Offset(1100, 700));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      expect(pane(tester).isOpen, isTrue);
      expect(pane(tester).floatOverContent, isFalse);
      expect(readerWidth(tester), lessThan(widthBefore));
      expect(tab.commentaryPaneOpen, isTrue);
    });

    testWidgets('הקשה בתוך החלונית המציצה אינה מקבעת אותה', (tester) async {
      final tab = await pumpSplitedView(tester, showSplitView: true);
      final savedBefore = tab.commentaryPaneOpen;
      final mouse = await addMouse(tester);
      await hoverHandle(tester, mouse);

      final linksTab = tester.getCenter(find.text('קישורים'));
      await mouse.moveTo(linksTab);
      await tester.pump(const Duration(milliseconds: 300));
      await mouse.down(linksTab);
      await mouse.up();
      await tester.pumpAndSettle();
      expect(pane(tester).isOpen, isTrue);
      expect(pane(tester).floatOverContent, isTrue);
      expect(
        tester
            .widget<TabbedCommentaryPanel>(find.byType(TabbedCommentaryPanel))
            .initialTabIndex,
        kLinksTabIndex,
      );

      await mouse.moveTo(const Offset(1100, 700));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(pane(tester).isOpen, isFalse);
      expect(tab.commentaryPaneOpen, savedBefore);
    });

    testWidgets('פתיחת ספר מתוך החלונית המציצה סוגרת אותה', (tester) async {
      final tab = await pumpSplitedView(tester, showSplitView: true);
      final mouse = await addMouse(tester);
      await hoverHandle(tester, mouse);

      tester
          .widget<TabbedCommentaryPanel>(find.byType(TabbedCommentaryPanel))
          .openBookCallback(tab);
      await tester.pumpAndSettle();
      expect(pane(tester).isOpen, isFalse);
    });

    testWidgets('מעבר אל הערה מתוך החלונית המציצה סוגר אותה', (tester) async {
      await pumpSplitedView(tester, showSplitView: true);
      final mouse = await addMouse(tester);
      await hoverHandle(tester, mouse);

      tester
          .widget<TabbedCommentaryPanel>(find.byType(TabbedCommentaryPanel))
          .onNoteNavigated!();
      await tester.pumpAndSettle();
      expect(pane(tester).isOpen, isFalse);
    });

    testWidgets('כפתור הסגירה סוגר גם חלונית מציצה', (tester) async {
      final tab = await pumpSplitedView(tester, showSplitView: true);
      final mouse = await addMouse(tester);
      await hoverHandle(tester, mouse);

      final close = tester.getCenter(
        find.descendant(
          of: find.byType(TabbedCommentaryPanel),
          matching: find.byIcon(FluentIcons.dismiss_24_regular),
        ),
      );
      await mouse.moveTo(close);
      await tester.pump(const Duration(milliseconds: 300));
      await mouse.down(close);
      await mouse.up();
      await tester.pumpAndSettle();

      expect(pane(tester).isOpen, isFalse);
      expect(tab.commentaryPaneOpen, isNot(isTrue));
    });
  });

  // #6650: פתיחה אוטומטית רק כשלספר יש באמת מפרש מהנבחרים.
  group('פתיחה אוטומטית של חלונית המפרשים (issue #6650)', () {
    bool paneOpen(WidgetTester tester) => tester
        .widget<AdaptiveSidePane>(find.byType(AdaptiveSidePane).first)
        .isOpen;

    testWidgets('ספר שיש בו מפרש נבחר — החלונית נפתחת', (tester) async {
      await pumpSplitedView(
        tester,
        showSplitView: true,
        defaultCommentaryOpen: true,
        activeCommentators: const ['רש"י'],
        availableCommentators: const ['רש"י', 'תוספות'],
        commentatorsLoaded: true,
      );
      expect(paneOpen(tester), isTrue);
    });

    testWidgets('ספר בלי מפרשים — החלונית לא נפתחת', (tester) async {
      await pumpSplitedView(
        tester,
        showSplitView: true,
        defaultCommentaryOpen: true,
        activeCommentators: const ['רש"י'],
        commentatorsLoaded: true,
      );
      expect(paneOpen(tester), isFalse);
    });

    testWidgets('אף מפרש נבחר אינו זמין בספר — החלונית לא נפתחת', (
      tester,
    ) async {
      await pumpSplitedView(
        tester,
        showSplitView: true,
        defaultCommentaryOpen: true,
        activeCommentators: const ['רש"י'],
        availableCommentators: const ['תוספות'],
        commentatorsLoaded: true,
      );
      expect(paneOpen(tester), isFalse);
    });

    testWidgets('קישור משתמש לא פתיר אינו פותח את החלונית', (tester) async {
      final tab = await pumpSplitedView(
        tester,
        showSplitView: true,
        defaultCommentaryOpen: true,
        activeCommentators: const ['מפרש משתמש'],
      );
      final bloc = tab.bloc as EmittingStubTextBookBloc;
      bloc.emitState(
        (bloc.state as TextBookLoaded).copyWith(
          availableCommentators: const ['מפרש משתמש'],
          unresolvedCommentators: const {'מפרש משתמש'},
          commentatorsLoaded: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(paneOpen(tester), isFalse);

      bloc.emitState(
        (bloc.state as TextBookLoaded).copyWith(
          unresolvedCommentators: const {},
        ),
      );
      await tester.pumpAndSettle();
      expect(paneOpen(tester), isTrue);
    });

    testWidgets('ההחלטה מתקבלת רק אחרי טעינת רשימת מפרשי הספר', (
      tester,
    ) async {
      await pumpSplitedView(
        tester,
        showSplitView: true,
        defaultCommentaryOpen: true,
        activeCommentators: const ['רש"י'],
      );
      expect(paneOpen(tester), isFalse);

      final bloc =
          tester.element(find.byType(SplitedViewScreen)).read<TextBookBloc>()
              as EmittingStubTextBookBloc;
      bloc.emitState(
        (bloc.state as TextBookLoaded).copyWith(
          availableCommentators: const ['רש"י'],
          commentatorsLoaded: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(paneOpen(tester), isTrue);
    });

    testWidgets('טעינת המפרשים אינה מבטלת סגירה ידנית של החלונית', (
      tester,
    ) async {
      final tab = await pumpSplitedView(
        tester,
        showSplitView: true,
        defaultCommentaryOpen: true,
        activeCommentators: const ['רש"י'],
      );
      tab.toggleCommentatorsPaneNotifier.value++;
      await tester.pumpAndSettle();
      expect(paneOpen(tester), isTrue);
      tab.toggleCommentatorsPaneNotifier.value++;
      await tester.pumpAndSettle();
      expect(paneOpen(tester), isFalse);

      final bloc = tab.bloc as EmittingStubTextBookBloc;
      bloc.emitState(
        (bloc.state as TextBookLoaded).copyWith(
          availableCommentators: const ['רש"י'],
          commentatorsLoaded: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(paneOpen(tester), isFalse);
    });
  });
}

TextBookLoaded _loadedState(
  TextBook book, {
  required bool showSplitView,
  List<String> activeCommentators = const [],
  List<String> availableCommentators = const [],
  bool commentatorsLoaded = false,
}) {
  return TextBookLoaded(
    book: book,
    showLeftPane: false,
    content: const ['פסקה א', 'פסקה ב'],
    fontSize: 18,
    showSplitView: showSplitView,
    activeCommentators: activeCommentators,
    commentatorGroups: const [],
    availableCommentators: availableCommentators,
    commentatorsLoaded: commentatorsLoaded,
    links: const <Link>[],
    visibleLinks: const <Link>[],
    linksByLine: const {},
    tableOfContents: const [],
    removeNikud: false,
    removePunctuation: false,
    visibleIndices: const [0],
    selectedIndex: 0,
    searchText: '',
    currentTitle: 'סימן א',
    searchMode: SearchMode.exact,
  );
}

class _TestPersonalNotesBloc
    extends Bloc<PersonalNotesEvent, PersonalNotesState>
    implements PersonalNotesBloc {
  _TestPersonalNotesBloc(super.initialState) {
    on<PersonalNotesEvent>((event, emit) => events.add(event));
  }

  final List<PersonalNotesEvent> events = [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestTourCubit extends Cubit<TourState> implements TourCubit {
  _TestTourCubit() : super(const TourState.inactive());

  @override
  Future<void> recordInteraction(TourInteraction interaction) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
