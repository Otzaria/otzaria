import 'dart:async';
import 'dart:convert';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:otzaria/app_report/bloc/app_report_bloc.dart';
import 'package:otzaria/app_report/bloc/app_report_event.dart';
import 'package:otzaria/app_report/view/app_report_dialog.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart' as library_models;
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/side_panels/side_panels_controller.dart';
import 'package:otzaria/navigation/title_bar_flyout/title_bar_flyout_controller.dart';
import 'package:otzaria/navigation/view/tab_search_menu.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_editor_dialog.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_view_dialog.dart';
import 'package:otzaria/plugins/services/plugin_host_shortcuts.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/view/settings_screen.dart'
    show SettingsScreenController, SettingsTab;
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_registry.dart';
import 'package:otzaria/shortcuts/keyboard_shortcuts.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/shortcuts/view/shortcut_recorder.dart';
import 'package:otzaria/tools/tools_launcher_controller.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/commentators_tab.dart';
import 'package:otzaria/tabs/models/pdf_commentators_tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/reading_position.dart';
import 'package:otzaria/widgets/misc/middle_click_autoscroll.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';
import 'package:otzaria/widgets/text/selection_copy_shortcuts.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/widgets_exports.dart' show ActionButton;
import 'package:otzaria_report_contract/otzaria_report_contract.dart';
import 'package:provider/provider.dart';

import '../app_report/app_report_test_fakes.dart';
import '../reports/reporting_test_pump.dart';
import '../helpers/memory_settings_cache.dart';
import '../support/side_panel_harness.dart';

class MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class MockIndexingBloc extends MockBloc<IndexingEvent, IndexingState>
    implements IndexingBloc {}

class MockLibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

class _StubTabsBloc extends Cubit<TabsState> implements TabsBloc {
  _StubTabsBloc(super.initialState);

  final events = <TabsEvent>[];

  @override
  void add(TabsEvent event) => events.add(event);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubHistoryBloc extends Bloc<HistoryEvent, HistoryState>
    implements HistoryBloc {
  _StubHistoryBloc() : super(HistoryInitial()) {
    on<HistoryEvent>((_, _) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubNavigationBloc extends Bloc<NavigationEvent, NavigationState>
    implements NavigationBloc {
  _StubNavigationBloc([Screen screen = Screen.reading])
    : super(NavigationState(currentScreen: screen)) {
    on<NavigationEvent>((event, _) => events.add(event));
  }

  final List<NavigationEvent> events = [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _StubTextBookBloc([TextBookState? state])
    : super(
        state ??
            TextBookInitial.named(
              TextBook(title: 'ספר בדיקה'),
              0,
              false,
              const [],
            ),
      ) {
    on<TextBookEvent>((event, _) => events.add(event));
  }

  final List<TextBookEvent> events = [];

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeTabsRepository extends TabsRepository {
  @override
  List<OpenedTab> loadTabs({bool newRuntime = false}) => const [];

  @override
  int loadCurrentTabIndex() => 0;

  @override
  Future<void> saveCurrentTabIndex(
    List<OpenedTab> tabs,
    int currentTabIndex,
  ) async {}

  @override
  Future<void> saveTabs(List<OpenedTab> tabs, int currentTabIndex) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // הטסטים שולחים Control פיזי. ב-macOS `ctrl` מתורגם ל-Meta, ולכן בלי קיבוע
  // זה הקיצורים (Ctrl+Shift+L/C/T) לא היו מזוהים והטסטים נכשלים על Mac/CI.
  setUp(() {
    ShortcutHelper.isMacForTesting = false;
    ShortcutHelper.isWindowsForTesting = false;
  });
  tearDown(() {
    ShortcutHelper.isMacForTesting = null;
    ShortcutHelper.isWindowsForTesting = null;
    resetTestSidePanels();
    TitleBarFlyoutController.current.close();
  });

  group('KeyboardShortcuts', () {
    late MockSettingsBloc settingsBloc;
    late StreamController<SettingsState> settingsController;

    setUp(() {
      settingsBloc = MockSettingsBloc();
      settingsController = StreamController<SettingsState>.broadcast();

      whenListen(
        settingsBloc,
        settingsController.stream,
        initialState: SettingsState.initial(),
      );
    });

    tearDown(() async {
      await settingsController.close();
    });

    testWidgets(
      'לא זורק שגיאה בזמן rebuild של קיצורים כששדה טקסט מחזיק focus',
      (tester) async {
        await tester.pumpWidget(
          BlocProvider<SettingsBloc>.value(
            value: settingsBloc,
            child: MaterialApp(
              home: Scaffold(
                body: KeyboardShortcuts(
                  onFindRefRequested: () {},
                  child: const TextField(),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byType(TextField));
        await tester.pump();

        expect(FocusManager.instance.primaryFocus, isNotNull);

        // עדכון shortcuts מטריגר rebuild של ה-FocusScope; לפני התיקון
        // FocusScopeNode חדש בכל rebuild היה זורק שגיאה כששדה טקסט מחזיק focus.
        settingsController.add(
          SettingsState.initial().copyWith(
            shortcuts: const {
              'key-shortcut-open-library-browser': 'ctrl+shift+l',
            },
          ),
        );
        await tester.pump();

        expect(tester.takeException(), isNull);
      },
    );
  });

  group('קיצור גלילה אוטומטית', () {
    late _StubNavigationBloc navigation;
    final anchor = find.byWidgetPredicate(
      (widget) =>
          widget is MouseRegion &&
          widget.cursor == SystemMouseCursors.allScroll,
    );

    setUp(() async {
      await Settings.init(cacheProvider: MemorySettingsCache());
      FocusRepository().resetForTesting();
    });

    Future<TestGesture> pumpScrollable(
      WidgetTester tester, {
      Map<String, String> shortcuts = const {},
    }) async {
      final settings = MockSettingsBloc();
      final tabs = _StubTabsBloc(
        const TabsState(tabs: [], currentTabIndex: -1),
      );
      navigation = _StubNavigationBloc();
      whenListen(
        settings,
        const Stream<SettingsState>.empty(),
        initialState: SettingsState.initial().copyWith(shortcuts: shortcuts),
      );
      addTearDown(settings.close);
      addTearDown(tabs.close);
      addTearDown(navigation.close);
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<TabsBloc>.value(value: tabs),
            BlocProvider<NavigationBloc>.value(value: navigation),
            RepositoryProvider<FocusRepository>.value(value: FocusRepository()),
          ],
          child: MaterialApp(
            builder: (context, child) => MiddleClickAutoScroll(child: child!),
            home: Scaffold(
              body: KeyboardShortcuts(
                onFindRefRequested: () {},
                child: Column(
                  children: [
                    const RtlTextField(),
                    Expanded(
                      child: ListView.builder(
                        itemBuilder: (_, index) => Text('שורה $index'),
                        itemCount: 100,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(find.byType(ListView)));
      await mouse.moveBy(const Offset(0, 1));
      return mouse;
    }

    Future<bool> altS(
      WidgetTester tester, {
      String? character,
      LogicalKeyboardKey logicalKey = LogicalKeyboardKey.keyS,
    }) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      final handled = await tester.sendKeyDownEvent(
        logicalKey,
        platform: 'macos',
        physicalKey: PhysicalKeyboardKey.keyS,
        character: character,
      );
      await tester.sendKeyUpEvent(
        logicalKey,
        platform: 'macos',
        physicalKey: PhysicalKeyboardKey.keyS,
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pump();
      return handled;
    }

    testWidgets('Alt+S מפעיל ועוצר גם בפריסה עברית', (tester) async {
      final mouse = await pumpScrollable(tester);
      const hebrewDalet = LogicalKeyboardKey(0x05D3);
      expect(await altS(tester, logicalKey: hebrewDalet), isTrue);
      expect(anchor, findsOneWidget);
      expect(await altS(tester, logicalKey: hebrewDalet), isTrue);
      expect(anchor, findsNothing);
      await mouse.removePointer();
    });

    testWidgets('Option+S משאיר תו בשדה ממוקד ב־macOS', (tester) async {
      ShortcutHelper.isMacForTesting = true;
      final mouse = await pumpScrollable(tester);
      await tester.tap(find.byType(EditableText));
      await tester.pump();
      expect(ShortcutHelper.isEditingText, isTrue);

      expect(await altS(tester, character: 'ß'), isFalse);
      expect(anchor, findsNothing);
      await mouse.removePointer();
    });

    testWidgets('Alt+S שכבר הוגדר לפתיחת ספרייה שומר קדימות', (tester) async {
      final mouse = await pumpScrollable(
        tester,
        shortcuts: {'key-shortcut-open-library-browser': 'alt+s'},
      );

      expect(await altS(tester), isTrue);
      expect(testSidePanels.panel, SidePanel.library);
      expect(anchor, findsNothing);
      await mouse.removePointer();
    });
  });

  group('KeyboardShortcuts - קיצורי חלוניות ותצוגה (Ctrl+Shift+L/C/P)', () {
    late MockSettingsBloc settingsBlocLocal;
    late StreamController<SettingsState> settingsControllerLocal;

    setUpAll(() async {
      await Settings.init(cacheProvider: MemorySettingsCache());
    });

    setUp(() {
      FocusRepository().resetForTesting();
      settingsBlocLocal = MockSettingsBloc();
      settingsControllerLocal = StreamController<SettingsState>.broadcast();
      whenListen(
        settingsBlocLocal,
        settingsControllerLocal.stream,
        initialState: SettingsState.initial().copyWith(
          shortcuts: const {
            'key-shortcut-toggle-nav-pane': 'ctrl+shift+l',
            'key-shortcut-toggle-commentators-pane': 'ctrl+shift+c',
            'key-shortcut-open-commentators-tab': 'ctrl+shift+o',
          },
        ),
      );
    });

    tearDown(() async {
      await settingsControllerLocal.close();
      FocusRepository().resetForTesting();
    });

    Future<_StubTabsBloc> pumpWithTab(
      WidgetTester tester,
      OpenedTab tab,
    ) async {
      final tabsBloc = _StubTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final historyBloc = _StubHistoryBloc();
      final navigationBloc = _StubNavigationBloc();
      addTearDown(() async {
        await tabsBloc.close();
        await historyBloc.close();
        await navigationBloc.close();
      });

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBlocLocal),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<HistoryBloc>.value(value: historyBloc),
            BlocProvider<NavigationBloc>.value(value: navigationBloc),
            Provider<FocusRepository>.value(value: FocusRepository()),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: KeyboardShortcuts(
                onFindRefRequested: () {},
                child: const SizedBox(width: 100, height: 100),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return tabsBloc;
    }

    Future<void> sendCtrlShift(
      WidgetTester tester,
      LogicalKeyboardKey key,
    ) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyDownEvent(key);
      await tester.sendKeyUpEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    testWidgets('Ctrl+Shift+L ב-PdfBookTab מטוגל את toggleNavPaneNotifier', (
      tester,
    ) async {
      final tab = PdfBookTab(
        book: PdfBook(title: 'ספר PDF', path: '/x.pdf'),
        pageNumber: 1,
      );
      addTearDown(tab.dispose);

      await pumpWithTab(tester, tab);

      expect(tab.toggleNavPaneNotifier.value, 0);
      await sendCtrlShift(tester, LogicalKeyboardKey.keyL);
      expect(tab.toggleNavPaneNotifier.value, 1);

      await sendCtrlShift(tester, LogicalKeyboardKey.keyL);
      expect(tab.toggleNavPaneNotifier.value, 2);
    });

    testWidgets(
      'Ctrl+Shift+C ב-PdfBookTab מטוגל את toggleCommentatorsPaneNotifier '
      '(תיקון הבאג: PR המקורי בלע את האירוע ב-PDF)',
      (tester) async {
        final tab = PdfBookTab(
          book: PdfBook(title: 'ספר PDF', path: '/x.pdf'),
          pageNumber: 1,
        );
        addTearDown(tab.dispose);

        await pumpWithTab(tester, tab);

        expect(tab.toggleCommentatorsPaneNotifier.value, 0);
        await sendCtrlShift(tester, LogicalKeyboardKey.keyC);
        expect(tab.toggleCommentatorsPaneNotifier.value, 1);
      },
    );

    testWidgets(
      'Ctrl+Shift+P ב-PdfBookTab מגלגל את toggleTextViewNotifier '
      '(הקיצור פעל רק בכיוון טקסט→PDF)',
      (tester) async {
        final tab = PdfBookTab(
          book: PdfBook(title: 'ספר PDF', path: '/x.pdf'),
          pageNumber: 1,
        );
        addTearDown(tab.dispose);

        await pumpWithTab(tester, tab);

        expect(tab.toggleTextViewNotifier.value, 0);
        await sendCtrlShift(tester, LogicalKeyboardKey.keyP);
        expect(tab.toggleTextViewNotifier.value, 1);
      },
    );

    testWidgets(
      'קיצור מוגדר אינו פותח כרטיסיית מפרשים ב-PDF בלי ספר מלווה',
      (tester) async {
        DataRepository.instance.library = Future.value(
          library_models.Library(categories: const []),
        );
        final tab = PdfBookTab(
          book: PdfBook(title: 'ספר PDF', path: '/x.pdf'),
          pageNumber: 1,
        );
        addTearDown(tab.dispose);

        final tabsBloc = await pumpWithTab(tester, tab);
        await sendCtrlShift(tester, LogicalKeyboardKey.keyO);

        expect(tabsBloc.events, isEmpty);
      },
    );

    testWidgets(
      'קיצור מוגדר פותח כרטיסיית מפרשים כשיש ספר מלווה',
      (tester) async {
        final category = library_models.Category(
          title: 'קטגוריה',
          description: '',
          shortDescription: '',
          order: 0,
          subCategories: [],
          books: [],
          parent: null,
        );
        final pdfBook = PdfBook(
          title: 'ספר PDF',
          path: '/x.pdf',
          category: category,
        );
        final textBook = TextBook(title: 'ספר PDF', category: category);
        category.books.addAll([pdfBook, textBook]);
        DataRepository.instance.library = Future.value(
          library_models.Library(categories: [category]),
        );
        final tab = PdfBookTab(book: pdfBook, pageNumber: 1);
        addTearDown(tab.dispose);

        final tabsBloc = await pumpWithTab(tester, tab);
        await sendCtrlShift(tester, LogicalKeyboardKey.keyO);

        expect(tabsBloc.events, hasLength(1));
        expect(tabsBloc.events.single, isA<AddTab>());
        (tabsBloc.events.single as AddTab).tab.dispose();
      },
    );
  });

  // issue #1302 — קיצור של אות בודדת ("פ" לחלונית המפרשים) נורה בזמן הקלדה
  // בעורך ההערות האישיות: הזיהוי של "שדה טקסט בפוקוס" הכיר רק ב-EditableText,
  // ועורך Quill מטפל בקלט בעצמו.
  group('KeyboardShortcuts - קיצור של מקש בודד בעורך Quill (issue #1302)', () {
    late MockSettingsBloc settingsBlocLocal;
    late StreamController<SettingsState> settingsControllerLocal;

    setUpAll(() async {
      await Settings.init(cacheProvider: MemorySettingsCache());
    });

    setUp(() {
      FocusRepository().resetForTesting();
      settingsBlocLocal = MockSettingsBloc();
      settingsControllerLocal = StreamController<SettingsState>.broadcast();
      whenListen(
        settingsBlocLocal,
        settingsControllerLocal.stream,
        initialState: SettingsState.initial().copyWith(
          shortcuts: const {'key-shortcut-toggle-commentators-pane': 'p'},
        ),
      );
    });

    tearDown(() async {
      await settingsControllerLocal.close();
      FocusRepository().resetForTesting();
    });

    Future<TextBookTab> pumpEditor(
      WidgetTester tester, {
      required Widget child,
    }) async {
      final tab = TextBookTab(
        book: TextBook(title: 'ספר בדיקה'),
        index: 0,
        blocOverride: _StubTextBookBloc(),
      );
      addTearDown(tab.dispose);
      final tabsBloc = _StubTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final historyBloc = _StubHistoryBloc();
      final navigationBloc = _StubNavigationBloc();
      addTearDown(() async {
        await tabsBloc.close();
        await historyBloc.close();
        await navigationBloc.close();
      });
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBlocLocal),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<HistoryBloc>.value(value: historyBloc),
            BlocProvider<NavigationBloc>.value(value: navigationBloc),
            Provider<FocusRepository>.value(value: FocusRepository()),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: KeyboardShortcuts(
                onFindRefRequested: () {},
                child: child,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return tab;
    }

    testWidgets('בלי שדה טקסט — המקש הבודד מגלגל את החלונית', (tester) async {
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);
      final tab = await pumpEditor(
        tester,
        child: Focus(
          focusNode: focusNode,
          child: const SizedBox(width: 100, height: 100),
        ),
      );
      focusNode.requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
      await tester.pump();

      expect(tab.toggleCommentatorsPaneNotifier.value, 1);
    });

    testWidgets('בעורך Quill בפוקוס — המקש הבודד נשאר הקלדה', (tester) async {
      final controller = quill.QuillController.basic();
      final focusNode = FocusNode();
      final scrollController = ScrollController();
      addTearDown(() {
        controller.dispose();
        focusNode.dispose();
        scrollController.dispose();
      });
      final tab = await pumpEditor(
        tester,
        child: quill.QuillEditor(
          controller: controller,
          focusNode: focusNode,
          scrollController: scrollController,
          config: const quill.QuillEditorConfig(autoFocus: true),
        ),
      );
      await tester.pumpAndSettle();
      expect(focusNode.hasFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
      await tester.pump();

      expect(tab.toggleCommentatorsPaneNotifier.value, 0);
    });

    testWidgets('Ctrl+M בתוכן הערה לקריאה אינו סוגר את ההערה', (tester) async {
      final note = PersonalNote(
        id: 'read-only-note',
        bookId: 'Test',
        lineNumber: 1,
        displayTitle: 'כותרת',
        lastKnownLineNumber: null,
        status: PersonalNoteStatus.located,
        content: jsonEncode([
          {'insert': 'תוכן ההערה\n'},
        ]),
        contentPlain: 'תוכן ההערה',
        contentFormat: PersonalNoteContentFormat.quillDelta,
        createdAt: DateTime(2025),
        updatedAt: DateTime(2025),
      );
      await pumpEditor(
        tester,
        child: Builder(
          builder: (context) => ActionButton.neutral(
            text: 'פתיחת הערה',
            onPressed: () => showPersonalNoteViewDialog(context, note),
          ),
        ),
      );
      await tester.tap(find.text('פתיחת הערה'));
      await tester.pumpAndSettle();
      final editor = tester.widget<quill.QuillEditor>(
        find.byType(quill.QuillEditor),
      );
      editor.focusNode.requestFocus();
      await tester.pump();
      expect(editor.focusNode.hasFocus, isTrue);

      final previousOpens = ToolsLauncherController.instance.openCount;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      expect(find.byType(PersonalNoteViewDialog), findsOneWidget);
      expect(ToolsLauncherController.instance.openCount, previousOpens);
    });
  });

  group('KeyboardShortcuts - חיפוש מתקדם אופציונלי', () {
    late MockSettingsBloc settingsBlocLocal;
    late MockIndexingBloc indexingBloc;
    late MockLibraryBloc libraryBloc;
    late StreamController<SettingsState> settingsControllerLocal;

    setUpAll(() async {
      await Settings.init(cacheProvider: MemorySettingsCache());
    });

    setUp(() {
      FocusRepository().resetForTesting();
      settingsBlocLocal = MockSettingsBloc();
      indexingBloc = MockIndexingBloc();
      libraryBloc = MockLibraryBloc();
      settingsControllerLocal = StreamController<SettingsState>.broadcast();

      whenListen(
        settingsBlocLocal,
        settingsControllerLocal.stream,
        initialState: SettingsState.initial().copyWith(
          shortcuts: const {
            'key-shortcut-open-advanced-search': 'ctrl+shift+g',
            'key-shortcut-open-app-report': 'ctrl+shift+j',
          },
        ),
      );
      whenListen(
        indexingBloc,
        const Stream<IndexingState>.empty(),
        initialState: IndexingInitial(),
      );
      whenListen(
        libraryBloc,
        const Stream<LibraryState>.empty(),
        initialState: const LibraryState(),
      );
    });

    tearDown(() async {
      await settingsControllerLocal.close();
      await indexingBloc.close();
      await libraryBloc.close();
      FocusRepository().resetForTesting();
    });

    testWidgets('פותח את חלונית החיפוש במצב מתקדם', (tester) async {
      final tabsBloc = _StubTabsBloc(
        const TabsState(tabs: [], currentTabIndex: 0),
      );
      final historyBloc = _StubHistoryBloc();
      final navigationBloc = _StubNavigationBloc();
      addTearDown(() async {
        await tabsBloc.close();
        await historyBloc.close();
        await navigationBloc.close();
      });

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBlocLocal),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<HistoryBloc>.value(value: historyBloc),
            BlocProvider<NavigationBloc>.value(value: navigationBloc),
            BlocProvider<IndexingBloc>.value(value: indexingBloc),
            BlocProvider<LibraryBloc>.value(value: libraryBloc),
            Provider<FocusRepository>.value(value: FocusRepository()),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: KeyboardShortcuts(
                onFindRefRequested: () {},
                child: const SizedBox(width: 100, height: 100),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyG);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyG);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();

      expect(testSidePanels.panel, SidePanel.search);
      expect(
        testSidePanels.searchRequest.initialSearchMode,
        SearchMode.advanced,
      );
    });

    testWidgets('פותח את טופס הדיווח על תקלה בתוכנה', (tester) async {
      final tabsBloc = _StubTabsBloc(
        const TabsState(tabs: [], currentTabIndex: 0),
      );
      final historyBloc = _StubHistoryBloc();
      final navigationBloc = _StubNavigationBloc();
      addTearDown(() async {
        await tabsBloc.close();
        await historyBloc.close();
        await navigationBloc.close();
      });

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBlocLocal),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<HistoryBloc>.value(value: historyBloc),
            BlocProvider<NavigationBloc>.value(value: navigationBloc),
            BlocProvider<IndexingBloc>.value(value: indexingBloc),
            BlocProvider<LibraryBloc>.value(value: libraryBloc),
            Provider<FocusRepository>.value(value: FocusRepository()),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: KeyboardShortcuts(
                onFindRefRequested: () {},
                child: const SizedBox(width: 100, height: 100),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyJ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyJ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();

      expect(find.byType(AppReportDialog), findsOneWidget);
    });
  });

  group('KeyboardShortcuts - בית הספרייה אופציונלי', () {
    late MockSettingsBloc settingsBlocLocal;
    late StreamController<SettingsState> settingsControllerLocal;
    late _StubNavigationBloc navigationBloc;
    late _StubTabsBloc tabsBloc;
    late _StubHistoryBloc historyBloc;

    setUpAll(() async {
      await Settings.init(cacheProvider: MemorySettingsCache());
    });

    setUp(() {
      FocusRepository().resetForTesting();
      settingsBlocLocal = MockSettingsBloc();
      settingsControllerLocal = StreamController<SettingsState>.broadcast();
      navigationBloc = _StubNavigationBloc();
      tabsBloc = _StubTabsBloc(const TabsState(tabs: [], currentTabIndex: 0));
      historyBloc = _StubHistoryBloc();
    });

    tearDown(() async {
      await settingsControllerLocal.close();
      await tabsBloc.close();
      await historyBloc.close();
      await navigationBloc.close();
      FocusRepository().resetForTesting();
    });

    Future<void> pumpWith(
      WidgetTester tester,
      Map<String, String> shortcuts,
    ) async {
      whenListen(
        settingsBlocLocal,
        settingsControllerLocal.stream,
        initialState: SettingsState.initial().copyWith(shortcuts: shortcuts),
      );
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBlocLocal),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<HistoryBloc>.value(value: historyBloc),
            BlocProvider<NavigationBloc>.value(value: navigationBloc),
            Provider<FocusRepository>.value(value: FocusRepository()),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: KeyboardShortcuts(
                onFindRefRequested: () {},
                child: const SizedBox(width: 100, height: 100),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    Future<void> sendCtrlShift(
      WidgetTester tester,
      LogicalKeyboardKey key,
    ) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyDownEvent(key);
      await tester.sendKeyUpEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    testWidgets('הקיצור פותח את הספרייה ומפעיל את פעולת הבית', (tester) async {
      var homeCalls = 0;
      FocusRepository().registerLibraryHomeHandler(() => homeCalls++);
      await pumpWith(tester, const {
        'key-shortcut-open-library-home': 'ctrl+shift+h',
      });

      await sendCtrlShift(tester, LogicalKeyboardKey.keyH);

      expect(testSidePanels.panel, SidePanel.library);
      expect(navigationBloc.events, isEmpty);
      expect(homeCalls, 1);
    });

    testWidgets('בלי הגדרה (ברירת מחדל ריקה) הקיצור לא עושה כלום', (
      tester,
    ) async {
      var homeCalls = 0;
      FocusRepository().registerLibraryHomeHandler(() => homeCalls++);
      await pumpWith(tester, const {});

      await sendCtrlShift(tester, LogicalKeyboardKey.keyH);

      expect(navigationBloc.events, isEmpty);
      expect(homeCalls, 0);
    });

    testWidgets('Ctrl+L הרגיל לא מפעיל את פעולת הבית', (tester) async {
      var homeCalls = 0;
      FocusRepository().registerLibraryHomeHandler(() => homeCalls++);
      await pumpWith(tester, const {
        'key-shortcut-open-library-browser': 'ctrl+l',
        'key-shortcut-open-library-home': 'ctrl+shift+h',
      });

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyL);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyL);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();

      expect(testSidePanels.panel, SidePanel.library);
      expect(navigationBloc.events, isEmpty);
      expect(homeCalls, 0);
    });
  });

  group('KeyboardShortcuts - חלוניות פס הכותרת ומסך העיון', () {
    const shortcuts = {
      'key-shortcut-open-history': 'ctrl+f6',
      'key-shortcut-open-bookmarks': 'ctrl+f7',
      'key-shortcut-switch-workspace': 'ctrl+f8',
      'key-shortcut-save-group-bookmark': 'ctrl+f9',
      'key-shortcut-open-reading-screen': 'ctrl+f10',
    };

    Future<_StubNavigationBloc> pumpShortcuts(WidgetTester tester) async {
      await Settings.init(cacheProvider: MemorySettingsCache());
      final settings = MockSettingsBloc();
      final tabs = _StubTabsBloc(const TabsState(tabs: [], currentTabIndex: 0));
      final history = _StubHistoryBloc();
      final navigation = _StubNavigationBloc();
      addTearDown(() async {
        await settings.close();
        await tabs.close();
        await history.close();
        await navigation.close();
      });
      whenListen(
        settings,
        const Stream<SettingsState>.empty(),
        initialState: SettingsState.initial().copyWith(shortcuts: shortcuts),
      );
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<TabsBloc>.value(value: tabs),
            BlocProvider<HistoryBloc>.value(value: history),
            BlocProvider<NavigationBloc>.value(value: navigation),
            Provider<FocusRepository>.value(value: FocusRepository()),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: KeyboardShortcuts(
                onFindRefRequested: () {},
                child: const SizedBox(width: 100, height: 100),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return navigation;
    }

    Future<void> sendCtrl(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    for (final (key, flyout) in [
      (LogicalKeyboardKey.f6, TitleBarFlyout.history),
      (LogicalKeyboardKey.f7, TitleBarFlyout.bookmarks),
      (LogicalKeyboardKey.f8, TitleBarFlyout.workspaces),
    ]) {
      testWidgets('הקיצור של ${flyout.name} פותח את החלונית וסוגר אותה', (
        tester,
      ) async {
        await pumpShortcuts(tester);

        await sendCtrl(tester, key);
        expect(TitleBarFlyoutController.current.flyout, flyout);

        await sendCtrl(tester, key);
        expect(TitleBarFlyoutController.current.flyout, isNull);
      });
    }

    testWidgets('שמירת סימנייה קבוצתית פותחת את הסימניות בעריכה', (
      tester,
    ) async {
      await pumpShortcuts(tester);

      await sendCtrl(tester, LogicalKeyboardKey.f9);

      final flyouts = TitleBarFlyoutController.current;
      expect(flyouts.flyout, TitleBarFlyout.bookmarks);
      expect(flyouts.takeNewGroupRequest(), isTrue);
    });

    testWidgets('קיצור מסך העיון סוגר חלונית צד פתוחה', (tester) async {
      final navigation = await pumpShortcuts(tester);
      testSidePanels.open(SidePanel.findRef);

      await sendCtrl(tester, LogicalKeyboardKey.f10);

      expect(testSidePanels.isOpen, isFalse);
      expect(navigation.events, [const NavigateToScreen(Screen.reading)]);
    });
  });

  group('KeyboardShortcuts - רשימת קיצורי המקשים (issue #4452)', () {
    late MockSettingsBloc settingsBlocLocal;
    late StreamController<SettingsState> settingsControllerLocal;
    late _StubNavigationBloc navigationBloc;
    late _StubTabsBloc tabsBloc;
    late _StubHistoryBloc historyBloc;
    late SettingsScreenController settingsController;

    setUpAll(() async {
      await Settings.init(cacheProvider: MemorySettingsCache());
    });

    setUp(() {
      FocusRepository().resetForTesting();
      settingsBlocLocal = MockSettingsBloc();
      settingsControllerLocal = StreamController<SettingsState>.broadcast();
      navigationBloc = _StubNavigationBloc();
      tabsBloc = _StubTabsBloc(const TabsState(tabs: [], currentTabIndex: 0));
      historyBloc = _StubHistoryBloc();
      settingsController = SettingsScreenController();
    });

    tearDown(() async {
      await settingsControllerLocal.close();
      await tabsBloc.close();
      await historyBloc.close();
      await navigationBloc.close();
      settingsController.dispose();
      FocusRepository().resetForTesting();
    });

    Future<void> pumpWith(
      WidgetTester tester,
      Map<String, String> shortcuts,
    ) async {
      whenListen(
        settingsBlocLocal,
        settingsControllerLocal.stream,
        initialState: SettingsState.initial().copyWith(shortcuts: shortcuts),
      );
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBlocLocal),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<HistoryBloc>.value(value: historyBloc),
            BlocProvider<NavigationBloc>.value(value: navigationBloc),
            Provider<FocusRepository>.value(value: FocusRepository()),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: KeyboardShortcuts(
                onFindRefRequested: () {},
                settingsController: settingsController,
                child: const SizedBox(width: 100, height: 100),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    Future<void> sendCtrl(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(key);
      await tester.sendKeyUpEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    test('קיצור הרשימה רשום בין הקיצורים ללא ברירת מחדל', () {
      const key = ShortcutValidator.openShortcutsListKey;
      expect(ShortcutValidator.shortcutKeys, contains(key));
      expect(ShortcutValidator.defaultShortcuts[key], isEmpty);
      expect(ShortcutValidator.shortcutNames[key], 'רשימת קיצורי המקשים');
      // מוצג כסימן, כמו `CTRL + ,`, ולא כשם המקש.
      expect(
        ShortcutHelper.formatShortcutForDisplay('ctrl+slash'),
        startsWith('CTRL + /'),
      );
      expect(
        ShortcutHelper.formatShortcutForDisplay('ctrl+backslash'),
        startsWith('CTRL + BACKSLASH'),
      );
    });

    testWidgets('Ctrl+/ פותח את הרשימה כשהוא מוקצה לפעולה', (tester) async {
      await pumpWith(tester, const {
        ShortcutValidator.openShortcutsListKey: 'ctrl+slash',
      });

      await sendCtrl(tester, LogicalKeyboardKey.slash);

      expect(
        navigationBloc.events,
        contains(const NavigateToScreen(Screen.settings)),
      );
      expect(settingsController.requestedTab, SettingsTab.shortcuts);
    });

    testWidgets('קיצור ההגדרות הרגיל אינו בוחר לשונית', (tester) async {
      await pumpWith(tester, const {});

      await sendCtrl(tester, LogicalKeyboardKey.comma);

      expect(
        navigationBloc.events,
        contains(const NavigateToScreen(Screen.settings)),
      );
      expect(settingsController.requestedTab, isNull);
    });

    testWidgets('Ctrl+/ פנוי כשלא הוגדר קיצור לרשימה', (tester) async {
      await pumpWith(tester, const {});

      await sendCtrl(tester, LogicalKeyboardKey.slash);

      expect(navigationBloc.events, isEmpty);
      expect(settingsController.requestedTab, isNull);
    });

    testWidgets('מיפוי קודם של Ctrl+/ לכלים נשמר', (tester) async {
      await pumpWith(tester, const {'key-shortcut-open-more': 'ctrl+slash'});
      final previousOpens = ToolsLauncherController.instance.openCount;

      await sendCtrl(tester, LogicalKeyboardKey.slash);

      expect(ToolsLauncherController.instance.openCount, previousOpens + 1);
      expect(navigationBloc.events, isEmpty);
      expect(settingsController.requestedTab, isNull);
    });
  });

  group('KeyboardShortcuts - חיפוש חדש', () {
    late MockSettingsBloc settingsBlocLocal;
    late MockIndexingBloc indexingBloc;
    late MockLibraryBloc libraryBloc;
    late StreamController<SettingsState> settingsControllerLocal;

    setUpAll(() async {
      await Settings.init(cacheProvider: MemorySettingsCache());
    });

    void useShortcut(String shortcut) {
      whenListen(
        settingsBlocLocal,
        settingsControllerLocal.stream,
        initialState: SettingsState.initial().copyWith(
          shortcuts: {'key-shortcut-open-new-search': shortcut},
        ),
      );
    }

    setUp(() {
      FocusRepository().resetForTesting();
      settingsBlocLocal = MockSettingsBloc();
      indexingBloc = MockIndexingBloc();
      libraryBloc = MockLibraryBloc();
      settingsControllerLocal = StreamController<SettingsState>.broadcast();

      whenListen(
        indexingBloc,
        const Stream<IndexingState>.empty(),
        initialState: IndexingInitial(),
      );
      whenListen(
        libraryBloc,
        const Stream<LibraryState>.empty(),
        initialState: const LibraryState(),
      );
    });

    tearDown(() async {
      await settingsControllerLocal.close();
      await indexingBloc.close();
      await libraryBloc.close();
      FocusRepository().resetForTesting();
    });

    /// מרים את עץ הקיצורים ומחזיר מונה חי של הפעלות "חיפוש חדש".
    /// `withCallback: false` משאיר את ה-callback null כדי לבדוק את מסלול הדיאלוג.
    Future<ValueNotifier<int>> pumpShortcuts(
      WidgetTester tester, {
      bool withCallback = true,
    }) async {
      final tabsBloc = _StubTabsBloc(
        const TabsState(tabs: [], currentTabIndex: 0),
      );
      final historyBloc = _StubHistoryBloc();
      final navigationBloc = _StubNavigationBloc();
      final calls = ValueNotifier<int>(0);
      addTearDown(() async {
        await tabsBloc.close();
        await historyBloc.close();
        await navigationBloc.close();
        calls.dispose();
      });

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBlocLocal),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<HistoryBloc>.value(value: historyBloc),
            BlocProvider<NavigationBloc>.value(value: navigationBloc),
            BlocProvider<IndexingBloc>.value(value: indexingBloc),
            BlocProvider<LibraryBloc>.value(value: libraryBloc),
            Provider<FocusRepository>.value(value: FocusRepository()),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: KeyboardShortcuts(
                onFindRefRequested: () {},
                onNewSearchRequested: withCallback ? () => calls.value++ : null,
                child: const SizedBox(width: 100, height: 100),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return calls;
    }

    Future<void> sendKeys(
      WidgetTester tester,
      List<LogicalKeyboardKey> modifiers,
      LogicalKeyboardKey key,
    ) async {
      for (final modifier in modifiers) {
        await tester.sendKeyDownEvent(modifier);
      }
      await tester.sendKeyDownEvent(key);
      await tester.sendKeyUpEvent(key);
      for (final modifier in modifiers.reversed) {
        await tester.sendKeyUpEvent(modifier);
      }
      await tester.pump();
    }

    testWidgets('קיצור ברירת המחדל Ctrl+Shift+F מפעיל את החיפוש החדש', (
      tester,
    ) async {
      useShortcut('ctrl+shift+f');
      final calls = await pumpShortcuts(tester);

      await sendKeys(
        tester,
        [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.shiftLeft],
        LogicalKeyboardKey.keyF,
      );

      expect(calls.value, 1);
    });

    // רגרסיה: קיצור מותאם אישית שהוקלט בפריסה עברית נשמר בעבר עם התו העברי
    // ולכן לא נתפס. כעת הוא נשמר קנוני, ואותה לחיצה פיזית מפעילה את הפעולה.
    testWidgets('קיצור מותאם אישית Ctrl+Shift+D מפעיל את החיפוש החדש', (
      tester,
    ) async {
      useShortcut('ctrl+shift+d');
      final calls = await pumpShortcuts(tester);

      await sendKeys(
        tester,
        [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.shiftLeft],
        LogicalKeyboardKey.keyD,
      );
      expect(calls.value, 1);

      // מקש אחר עם אותם modifiers אינו מפעיל את הפעולה
      await sendKeys(
        tester,
        [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.shiftLeft],
        LogicalKeyboardKey.keyF,
      );
      expect(calls.value, 1);
    });

    testWidgets('קיצור מותאם אישית שאינו אות (F8) מפעיל את החיפוש החדש', (
      tester,
    ) async {
      useShortcut('f8');
      final calls = await pumpShortcuts(tester);

      await sendKeys(tester, const [], LogicalKeyboardKey.f8);
      expect(calls.value, 1);
    });

    testWidgets('קיצור מותאם אישית Alt+חץ למעלה מפעיל את החיפוש החדש', (
      tester,
    ) async {
      useShortcut('alt+arrowup');
      final calls = await pumpShortcuts(tester);

      await sendKeys(
        tester,
        [LogicalKeyboardKey.altLeft],
        LogicalKeyboardKey.arrowUp,
      );
      expect(calls.value, 1);
    });

    testWidgets('קיצור ריק אינו מפעיל את החיפוש החדש', (tester) async {
      useShortcut('');
      final calls = await pumpShortcuts(tester);

      await sendKeys(
        tester,
        [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.shiftLeft],
        LogicalKeyboardKey.keyF,
      );
      expect(calls.value, 0);
    });

    testWidgets(
      'ללא callback הקיצור פותח את חלונית החיפוש, ובלחיצה חוזרת סוגר',
      (tester) async {
        useShortcut('ctrl+shift+d');
        await pumpShortcuts(tester, withCallback: false);

        Future<void> press() => sendKeys(
          tester,
          [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.shiftLeft],
          LogicalKeyboardKey.keyD,
        );
        await press();
        expect(testSidePanels.panel, SidePanel.search);

        await press();
        expect(testSidePanels.isOpen, isFalse);
      },
    );
  });

  group('KeyboardShortcuts - Ctrl+Shift+T', () {
    late MockSettingsBloc settingsBlocLocal;
    late StreamController<SettingsState> settingsControllerLocal;

    setUpAll(() async {
      await Settings.init(cacheProvider: MemorySettingsCache());
    });

    setUp(() {
      settingsBlocLocal = MockSettingsBloc();
      settingsControllerLocal = StreamController<SettingsState>.broadcast();
      whenListen(
        settingsBlocLocal,
        settingsControllerLocal.stream,
        initialState: SettingsState.initial().copyWith(
          shortcuts: const {
            'key-shortcut-restore-closed-tab': 'ctrl+shift+t',
          },
        ),
      );
    });

    tearDown(() async {
      await settingsControllerLocal.close();
    });

    testWidgets('Ctrl+Shift+T משחזר את הטאב האחרון שנסגר', (tester) async {
      final tabsBloc = TabsBloc(repository: _FakeTabsRepository());
      final first = SearchingTab('חיפוש א', 'א');
      final second = SearchingTab('חיפוש ב', 'ב');
      final historyBloc = _StubHistoryBloc();
      final navigationBloc = _StubNavigationBloc();

      addTearDown(() async {
        await tabsBloc.close();
        await historyBloc.close();
        await navigationBloc.close();
      });

      tabsBloc.add(AddTab(first));
      await tester.pump();
      tabsBloc.add(AddTab(second));
      await tester.pump();
      tabsBloc.add(RemoveTab(second));
      await tester.pump();

      expect(tabsBloc.state.tabs, hasLength(1));

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBlocLocal),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<HistoryBloc>.value(value: historyBloc),
            BlocProvider<NavigationBloc>.value(value: navigationBloc),
            Provider<FocusRepository>.value(value: FocusRepository()),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: KeyboardShortcuts(
                onFindRefRequested: () {},
                child: const SizedBox(width: 100, height: 100),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyT);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyT);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();

      expect(tabsBloc.state.tabs, hasLength(2));
      expect(tabsBloc.state.currentTabIndex, 1);
      expect(tabsBloc.state.tabs[1].title, 'חיפוש ב');

      await tester.pump(const Duration(milliseconds: 400));
    });
  });

  group('KeyboardShortcuts - ניווט כרטיסיות', () {
    late MockSettingsBloc settingsBlocLocal;
    late StreamController<SettingsState> settingsControllerLocal;

    setUpAll(() async {
      await Settings.init(cacheProvider: MemorySettingsCache());
    });

    setUp(() {
      FocusRepository().resetForTesting();
      settingsBlocLocal = MockSettingsBloc();
      settingsControllerLocal = StreamController<SettingsState>.broadcast();
      whenListen(
        settingsBlocLocal,
        settingsControllerLocal.stream,
        initialState: SettingsState.initial(),
      );
    });

    tearDown(() async {
      await settingsControllerLocal.close();
      FocusRepository().resetForTesting();
    });

    Future<TabsBloc> pumpWithTabs(
      WidgetTester tester,
      int tabCount, {
      VoidCallback? onFindRefRequested,
      Screen screen = Screen.reading,
    }) async {
      final tabsBloc = TabsBloc(repository: _FakeTabsRepository());
      final historyBloc = _StubHistoryBloc();
      final navigationBloc = _StubNavigationBloc(screen);
      addTearDown(() async {
        await tabsBloc.close();
        await historyBloc.close();
        await navigationBloc.close();
      });

      for (var i = 1; i <= tabCount; i++) {
        tabsBloc.add(AddTab(SearchingTab('חיפוש $i', '$i')));
        await tester.pump();
      }

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBlocLocal),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<HistoryBloc>.value(value: historyBloc),
            BlocProvider<NavigationBloc>.value(value: navigationBloc),
            Provider<FocusRepository>.value(value: FocusRepository()),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: KeyboardShortcuts(
                onFindRefRequested: onFindRefRequested ?? () {},
                child: const SizedBox(width: 100, height: 100),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return tabsBloc;
    }

    Future<void> sendCtrl(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(key);
      await tester.sendKeyUpEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    testWidgets('קיצור חזרה לכרטיסייה האחרונה עובר הלוך ושוב', (
      tester,
    ) async {
      whenListen(
        settingsBlocLocal,
        settingsControllerLocal.stream,
        initialState: SettingsState.initial().copyWith(
          shortcuts: const {'key-shortcut-last-viewed-tab': 'ctrl+j'},
        ),
      );
      final tabsBloc = await pumpWithTabs(tester, 3);
      tabsBloc.add(const SetCurrentTab(0));
      await tester.pump();
      tabsBloc.add(const SetCurrentTab(2));
      await tester.pump();

      await sendCtrl(tester, LogicalKeyboardKey.keyJ);
      expect(tabsBloc.state.currentTabIndex, 0);
      await sendCtrl(tester, LogicalKeyboardKey.keyJ);
      expect(tabsBloc.state.currentTabIndex, 2);

      // Ctrl+Tab ממשיך לעבור לפי סדר הכרטיסיות.
      await sendCtrl(tester, LogicalKeyboardKey.tab);
      await sendCtrl(tester, LogicalKeyboardKey.tab);
      expect(tabsBloc.state.currentTabIndex, 1);
    });

    testWidgets('קיצור חזרה ריק אינו מופעל', (tester) async {
      whenListen(
        settingsBlocLocal,
        settingsControllerLocal.stream,
        initialState: SettingsState.initial().copyWith(
          shortcuts: const {'key-shortcut-last-viewed-tab': ''},
        ),
      );
      final tabsBloc = await pumpWithTabs(tester, 3);

      await sendCtrl(tester, LogicalKeyboardKey.keyJ);

      expect(tabsBloc.state.currentTabIndex, 2);
    });

    testWidgets('קיצור חזרה לכרטיסייה מושבת מחוץ למסך העיון', (
      tester,
    ) async {
      whenListen(
        settingsBlocLocal,
        settingsControllerLocal.stream,
        initialState: SettingsState.initial().copyWith(
          shortcuts: const {'key-shortcut-last-viewed-tab': 'ctrl+j'},
        ),
      );
      final tabsBloc = await pumpWithTabs(tester, 3, screen: Screen.settings);

      await sendCtrl(tester, LogicalKeyboardKey.keyJ);

      expect(tabsBloc.state.currentTabIndex, 2);
    });

    testWidgets('קיצור חזרה לכרטיסייה מושבת כשדיאלוג פתוח', (
      tester,
    ) async {
      whenListen(
        settingsBlocLocal,
        settingsControllerLocal.stream,
        initialState: SettingsState.initial().copyWith(
          shortcuts: const {'key-shortcut-last-viewed-tab': 'ctrl+j'},
        ),
      );
      final tabsBloc = await pumpWithTabs(tester, 3);
      unawaited(
        showDialog<void>(
          context: tester.element(find.byType(Scaffold)),
          builder: (_) => const Dialog(child: Text('דיאלוג פתוח')),
        ),
      );
      await tester.pumpAndSettle();

      await sendCtrl(tester, LogicalKeyboardKey.keyJ);

      expect(tabsBloc.state.currentTabIndex, 2);
      expect(find.text('דיאלוג פתוח'), findsOneWidget);
    });

    for (final (key, shortcut) in [
      (LogicalKeyboardKey.tab, 'ctrl+tab'),
      (LogicalKeyboardKey.digit3, 'ctrl+3'),
    ]) {
      testWidgets('קיצור מותאם $shortcut קודם למעבר בין כרטיסיות', (
        tester,
      ) async {
        whenListen(
          settingsBlocLocal,
          settingsControllerLocal.stream,
          initialState: SettingsState.initial().copyWith(
            shortcuts: {'key-shortcut-open-find-ref': shortcut},
          ),
        );
        var findRefRequests = 0;
        final tabsBloc = await pumpWithTabs(
          tester,
          5,
          onFindRefRequested: () => findRefRequests++,
        );
        tabsBloc.add(const SetCurrentTab(0));
        await tester.pump();

        await sendCtrl(tester, key);

        expect(findRefRequests, 1);
        expect(tabsBloc.state.currentTabIndex, 0);
      });
    }

    testWidgets('Ctrl+3 עובר לטאב השלישי', (tester) async {
      final tabsBloc = await pumpWithTabs(tester, 5);

      await sendCtrl(tester, LogicalKeyboardKey.digit3);
      expect(tabsBloc.state.currentTabIndex, 2);
    });

    testWidgets('Ctrl+9 עובר תמיד לטאב האחרון', (tester) async {
      final tabsBloc = await pumpWithTabs(tester, 5);

      await sendCtrl(tester, LogicalKeyboardKey.digit9);
      expect(tabsBloc.state.currentTabIndex, 4);
    });

    Future<void> releaseHeldKeys(WidgetTester tester) async {
      for (final physical
          in HardwareKeyboard.instance.physicalKeysPressed.toList().reversed) {
        final logical = HardwareKeyboard.instance.lookUpLayout(physical);
        if (logical != null) {
          await tester.sendKeyUpEvent(logical, physicalKey: physical);
        }
      }
    }

    for (final (logical, physical) in [
      (LogicalKeyboardKey.altLeft, PhysicalKeyboardKey.altLeft),
      (LogicalKeyboardKey.altRight, PhysicalKeyboardKey.altRight),
      (LogicalKeyboardKey.metaLeft, PhysicalKeyboardKey.metaLeft),
      (LogicalKeyboardKey.metaRight, PhysicalKeyboardKey.metaRight),
      (LogicalKeyboardKey.shiftLeft, PhysicalKeyboardKey.shiftLeft),
      (LogicalKeyboardKey.shiftRight, PhysicalKeyboardKey.shiftRight),
    ]) {
      for (final (id, expectedIndex) in [
        ('fixed:ctrl+tab', 2),
        ('fixed:ctrl+shift+tab', 0),
        ('fixed:ctrl+3', 2),
      ]) {
        testWidgets(
          'גשר תוסף משחזר $id אחרי ${logical.debugName} (issue #3500)',
          (tester) async {
            final tabsBloc = await pumpWithTabs(tester, 5);
            tabsBloc.add(const SetCurrentTab(1));
            await tester.pump();
            final shortcut = PluginHostShortcuts.build(const {})
                .singleWhere((shortcut) => shortcut.id == id);

            try {
              // Control עדיין מוחזק באמת. המקש האחר נלחץ ב-Flutter, אבל
              // שוחרר ב-WebView אם אינו כלול בצירוף שהדפדפן העביר.
              await tester.sendKeyDownEvent(
                LogicalKeyboardKey.controlRight,
                physicalKey: PhysicalKeyboardKey.controlRight,
              );
              await tester.sendKeyDownEvent(logical, physicalKey: physical);

              expect(PluginHostShortcuts.dispatch(shortcut), isTrue);
              await tester.pump();
              expect(tabsBloc.state.currentTabIndex, expectedIndex);
              expect(
                HardwareKeyboard.instance.physicalKeysPressed,
                contains(PhysicalKeyboardKey.controlRight),
              );

              // מקש שהדפדפן עדיין מדווח כלחוץ חייב לקבל Repeat/Up רגילים.
              await tester.sendKeyRepeatEvent(
                LogicalKeyboardKey.controlRight,
                physicalKey: PhysicalKeyboardKey.controlRight,
              );
              final stillHeld =
                  shortcut.shift &&
                  (physical == PhysicalKeyboardKey.shiftLeft ||
                      physical == PhysicalKeyboardKey.shiftRight);
              expect(
                HardwareKeyboard.instance.physicalKeysPressed.contains(
                  physical,
                ),
                stillHeld,
              );
              if (!stillHeld) {
                // לאחר שחרור בתוך WebView, הלחיצה הבאה מתחילה רצף חדש.
                await tester.sendKeyDownEvent(logical, physicalKey: physical);
              }
              await tester.sendKeyRepeatEvent(logical, physicalKey: physical);
              await tester.sendKeyUpEvent(logical, physicalKey: physical);
              await tester.sendKeyUpEvent(
                LogicalKeyboardKey.controlRight,
                physicalKey: PhysicalKeyboardKey.controlRight,
              );
              expect(HardwareKeyboard.instance.physicalKeysPressed, isEmpty);
            } finally {
              await releaseHeldKeys(tester);
            }
          },
        );
      }
    }

    for (final (logical, physical) in [
      (LogicalKeyboardKey.controlLeft, PhysicalKeyboardKey.controlLeft),
      (LogicalKeyboardKey.controlRight, PhysicalKeyboardKey.controlRight),
    ]) {
      testWidgets(
        'גשר תוסף מנקה ${logical.debugName} מיושן ושומר Meta ומקש רגיל (issue #3500)',
        (tester) async {
          const shortcuts = {'key-shortcut-open-find-ref': 'meta+q'};
          whenListen(
            settingsBlocLocal,
            settingsControllerLocal.stream,
            initialState: SettingsState.initial().copyWith(
              shortcuts: shortcuts,
            ),
          );
          var findRefRequests = 0;
          await pumpWithTabs(
            tester,
            5,
            onFindRefRequested: () => findRefRequests++,
          );
          final shortcut = PluginHostShortcuts.build(shortcuts).singleWhere(
            (shortcut) => shortcut.id == 'key-shortcut-open-find-ref',
          );
          try {
            await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA);
            await tester.sendKeyDownEvent(logical, physicalKey: physical);
            await tester.sendKeyDownEvent(
              LogicalKeyboardKey.metaRight,
              physicalKey: PhysicalKeyboardKey.metaRight,
            );
            expect(PluginHostShortcuts.dispatch(shortcut), isTrue);
            await tester.pump();
            expect(findRefRequests, 1);
            expect(HardwareKeyboard.instance.physicalKeysPressed, {
              PhysicalKeyboardKey.keyA,
              PhysicalKeyboardKey.metaRight,
            });
            await tester.sendKeyRepeatEvent(
              LogicalKeyboardKey.metaRight,
              physicalKey: PhysicalKeyboardKey.metaRight,
            );
            await tester.sendKeyUpEvent(
              LogicalKeyboardKey.metaRight,
              physicalKey: PhysicalKeyboardKey.metaRight,
            );
            await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA);
            await tester.sendKeyDownEvent(logical, physicalKey: physical);
            await tester.sendKeyRepeatEvent(logical, physicalKey: physical);
            await tester.sendKeyUpEvent(logical, physicalKey: physical);
            expect(HardwareKeyboard.instance.physicalKeysPressed, isEmpty);
          } finally {
            await releaseHeldKeys(tester);
          }
        },
      );
    }

    testWidgets('גשר תוסף מתקן modifiers בלי לעקוף דיאלוג חסום (issue #3500)', (
      tester,
    ) async {
      final tabsBloc = await pumpWithTabs(tester, 5);
      tabsBloc.add(const SetCurrentTab(1));
      await tester.pump();
      unawaited(
        showDialog<void>(
          context: tester.element(find.byType(KeyboardShortcuts)),
          builder: (_) => const PopScope(
            canPop: false,
            child: AlertDialog(title: Text('פעולה פעילה')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      try {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        final shortcut = PluginHostShortcuts.build(const {})
            .singleWhere((shortcut) => shortcut.id == 'fixed:ctrl+3');
        expect(PluginHostShortcuts.dispatch(shortcut), isTrue);
        await tester.pump();
        expect(tabsBloc.state.currentTabIndex, 1);
        expect(find.text('פעולה פעילה'), findsOneWidget);
        expect(HardwareKeyboard.instance.physicalKeysPressed, isEmpty);
      } finally {
        await releaseHeldKeys(tester);
      }
    });

    testWidgets('Ctrl+ספרה מעבר למספר הטאבים אינו משנה את הטאב הפעיל', (
      tester,
    ) async {
      final tabsBloc = await pumpWithTabs(tester, 3);
      tabsBloc.add(const SetCurrentTab(1));
      await tester.pump();

      // Ctrl+8 ואין טאב 8 — נשאר על הטאב הנוכחי.
      await sendCtrl(tester, LogicalKeyboardKey.digit8);
      expect(tabsBloc.state.currentTabIndex, 1);
    });
  });

  group('KeyboardShortcuts - Cmd+1..9 מעבר לטאב ב-Mac', () {
    late MockSettingsBloc settingsBlocLocal;
    late StreamController<SettingsState> settingsControllerLocal;

    setUpAll(() async {
      await Settings.init(cacheProvider: MemorySettingsCache());
    });

    setUp(() {
      FocusRepository().resetForTesting();
      settingsBlocLocal = MockSettingsBloc();
      settingsControllerLocal = StreamController<SettingsState>.broadcast();
      whenListen(
        settingsBlocLocal,
        settingsControllerLocal.stream,
        initialState: SettingsState.initial(),
      );
    });

    tearDown(() async {
      await settingsControllerLocal.close();
      FocusRepository().resetForTesting();
    });

    Future<TabsBloc> pumpWithTabs(WidgetTester tester, int tabCount) async {
      final tabsBloc = TabsBloc(repository: _FakeTabsRepository());
      final historyBloc = _StubHistoryBloc();
      final navigationBloc = _StubNavigationBloc();
      addTearDown(() async {
        await tabsBloc.close();
        await historyBloc.close();
        await navigationBloc.close();
      });

      for (var i = 1; i <= tabCount; i++) {
        tabsBloc.add(AddTab(SearchingTab('חיפוש $i', '$i')));
        await tester.pump();
      }

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBlocLocal),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<HistoryBloc>.value(value: historyBloc),
            BlocProvider<NavigationBloc>.value(value: navigationBloc),
            Provider<FocusRepository>.value(value: FocusRepository()),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: KeyboardShortcuts(
                onFindRefRequested: () {},
                child: const SizedBox(width: 100, height: 100),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return tabsBloc;
    }

    Future<void> sendWith(
      WidgetTester tester,
      List<LogicalKeyboardKey> modifiers,
      LogicalKeyboardKey key,
    ) async {
      for (final m in modifiers) {
        await tester.sendKeyDownEvent(m);
      }
      await tester.sendKeyDownEvent(key);
      await tester.sendKeyUpEvent(key);
      for (final m in modifiers.reversed) {
        await tester.sendKeyUpEvent(m);
      }
      await tester.pump();
    }

    group('ב-Mac', () {
      setUp(() => ShortcutHelper.isMacForTesting = true);

      testWidgets('Cmd+3 עובר לטאב השלישי', (tester) async {
        final tabsBloc = await pumpWithTabs(tester, 5);
        await sendWith(tester, [
          LogicalKeyboardKey.metaLeft,
        ], LogicalKeyboardKey.digit3);
        expect(tabsBloc.state.currentTabIndex, 2);
      });

      testWidgets('Cmd+9 עובר לטאב האחרון', (tester) async {
        final tabsBloc = await pumpWithTabs(tester, 5);
        tabsBloc.add(const SetCurrentTab(0));
        await tester.pump();
        await sendWith(tester, [
          LogicalKeyboardKey.metaLeft,
        ], LogicalKeyboardKey.digit9);
        expect(tabsBloc.state.currentTabIndex, 4);
      });

      testWidgets('Ctrl+3 ממשיך לעבוד', (tester) async {
        final tabsBloc = await pumpWithTabs(tester, 5);
        await sendWith(tester, [
          LogicalKeyboardKey.controlLeft,
        ], LogicalKeyboardKey.digit3);
        expect(tabsBloc.state.currentTabIndex, 2);
      });

      testWidgets('Cmd+Shift+3 אינו מחליף טאב', (tester) async {
        final tabsBloc = await pumpWithTabs(tester, 5);
        final before = tabsBloc.state.currentTabIndex;
        await sendWith(tester, [
          LogicalKeyboardKey.metaLeft,
          LogicalKeyboardKey.shiftLeft,
        ], LogicalKeyboardKey.digit3);
        expect(tabsBloc.state.currentTabIndex, before);
      });
    });

    group('שלא ב-Mac', () {
      setUp(() => ShortcutHelper.isMacForTesting = false);

      testWidgets('Win+3 אינו מחליף טאב', (tester) async {
        final tabsBloc = await pumpWithTabs(tester, 5);
        final before = tabsBloc.state.currentTabIndex;
        await sendWith(tester, [
          LogicalKeyboardKey.metaLeft,
        ], LogicalKeyboardKey.digit3);
        expect(tabsBloc.state.currentTabIndex, before);
      });
    });
  });

  group('KeyboardShortcuts - ניווט קטע/דף-פרק (Alt+חיצים, Alt+Page)', () {
    late MockSettingsBloc settingsBlocLocal;
    late StreamController<SettingsState> settingsControllerLocal;

    setUpAll(() async {
      await Settings.init(cacheProvider: MemorySettingsCache());
    });

    setUp(() {
      FocusRepository().resetForTesting();
      settingsBlocLocal = MockSettingsBloc();
      settingsControllerLocal = StreamController<SettingsState>.broadcast();
      whenListen(
        settingsBlocLocal,
        settingsControllerLocal.stream,
        initialState: SettingsState.initial().copyWith(
          shortcuts: const {
            'key-shortcut-prev-segment': 'alt+arrowup',
            'key-shortcut-next-segment': 'alt+arrowdown',
            'key-shortcut-prev-toc': 'alt+pageup',
            'key-shortcut-next-toc': 'alt+pagedown',
            // "חזרה" נשאר בברירת המחדל (alt+arrowleft); ל"קדימה" אין ברירת
            // מחדל, ולכן הוא מוגדר כאן כמו שמשתמש מגדיר בהגדרות הקיצורים.
            ShortcutValidator.nextPdfLocationKey: 'alt+arrowright',
          },
        ),
      );
    });

    tearDown(() async {
      await settingsControllerLocal.close();
      FocusRepository().resetForTesting();
    });

    Future<void> pumpWithTab(
      WidgetTester tester,
      OpenedTab tab, {
      OpenedTab? activePane,
      Widget child = const SizedBox(width: 100, height: 100),
    }) async {
      final tabsBloc = _StubTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0, rawActivePane: activePane),
      );
      final historyBloc = _StubHistoryBloc();
      final navigationBloc = _StubNavigationBloc();
      addTearDown(() async {
        await tabsBloc.close();
        await historyBloc.close();
        await navigationBloc.close();
      });

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBlocLocal),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<HistoryBloc>.value(value: historyBloc),
            BlocProvider<NavigationBloc>.value(value: navigationBloc),
            Provider<FocusRepository>.value(value: FocusRepository()),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: KeyboardShortcuts(
                onFindRefRequested: () {},
                child: child,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    Future<void> sendAlt(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyDownEvent(key);
      await tester.sendKeyUpEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pump();
    }

    Future<void> sendAltGr(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.altRight,
        physicalKey: PhysicalKeyboardKey.altRight,
      );
      await tester.sendKeyDownEvent(key);
      await tester.sendKeyUpEvent(key);
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.altRight,
        physicalKey: PhysicalKeyboardKey.altRight,
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    Future<void> sendCtrlAlt(
      WidgetTester tester,
      LogicalKeyboardKey key,
    ) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyDownEvent(key);
      await tester.sendKeyUpEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    testWidgets('כל אחד מהקיצורים מגלגל את ה-notifier התואם ב-TextBookTab', (
      tester,
    ) async {
      final tab = TextBookTab(
        book: TextBook(title: 'ספר בדיקה'),
        index: 0,
        blocOverride: _StubTextBookBloc(),
      );
      addTearDown(tab.dispose);

      await pumpWithTab(tester, tab);

      await sendAlt(tester, LogicalKeyboardKey.arrowUp);
      expect(tab.navPreviousSegmentNotifier.value, 1);

      await sendAlt(tester, LogicalKeyboardKey.arrowDown);
      expect(tab.navNextSegmentNotifier.value, 1);

      await sendAlt(tester, LogicalKeyboardKey.pageUp);
      expect(tab.navPreviousTocNotifier.value, 1);

      await sendAlt(tester, LogicalKeyboardKey.pageDown);
      expect(tab.navNextTocNotifier.value, 1);
    });

    testWidgets('AltGr של Windows מפעיל קיצור alt דרך מצב HardwareKeyboard', (
      tester,
    ) async {
      ShortcutHelper.isWindowsForTesting = true;
      final tab = TextBookTab(
        book: TextBook(title: 'ספר בדיקה'),
        index: 0,
        blocOverride: _StubTextBookBloc(),
      );
      addTearDown(tab.dispose);

      await pumpWithTab(tester, tab);
      await sendAltGr(tester, LogicalKeyboardKey.arrowUp);

      expect(tab.navPreviousSegmentNotifier.value, 1);
    });

    testWidgets('AltGr אינו מסונן כששדה RTL מחזיק פוקוס', (tester) async {
      ShortcutHelper.isWindowsForTesting = true;
      final focusNode = FocusNode();
      final tab = TextBookTab(
        book: TextBook(title: 'ספר בדיקה'),
        index: 0,
        blocOverride: _StubTextBookBloc(),
      );
      addTearDown(() {
        focusNode.dispose();
        tab.dispose();
      });

      await pumpWithTab(
        tester,
        tab,
        child: RtlTextField(focusNode: focusNode, autofocus: true),
      );
      await tester.pump();
      expect(focusNode.hasFocus, isTrue);

      await sendAltGr(tester, LogicalKeyboardKey.arrowUp);

      expect(tab.navPreviousSegmentNotifier.value, 1);
    });

    testWidgets('Ctrl+Alt שמאלי אינו מפעיל קיצור alt בלבד', (tester) async {
      final tab = TextBookTab(
        book: TextBook(title: 'ספר בדיקה'),
        index: 0,
        blocOverride: _StubTextBookBloc(),
      );
      addTearDown(tab.dispose);

      await pumpWithTab(tester, tab);
      await sendCtrlAlt(tester, LogicalKeyboardKey.arrowUp);

      expect(tab.navPreviousSegmentNotifier.value, 0);
    });

    testWidgets(
      'Alt+חץ שמאלה / ימינה חוזר ומתקדם בהיסטוריית המיקומים של ספר טקסט '
      '(issue #7987)',
      (tester) async {
        final tab = TextBookTab(
          book: TextBook(title: 'ספר בדיקה'),
          index: 0,
          blocOverride: _StubTextBookBloc(),
        );
        addTearDown(tab.dispose);
        tab.lines.restoreHistory({
          'back': [const ReadingAnchor(line: 2).toJson()],
          'forward': [const ReadingAnchor(line: 7).toJson()],
        });

        await pumpWithTab(tester, tab);
        expect(tab.lines.history.value.back, const ReadingAnchor(line: 2));
        expect(tab.lines.history.value.forward, const ReadingAnchor(line: 7));

        // ברירת המחדל של "חזרה למיקום הקודם" — alt+arrowleft.
        await sendAlt(tester, LogicalKeyboardKey.arrowLeft);
        expect(tab.lines.history.value.back, isNull);

        await sendAlt(tester, LogicalKeyboardKey.arrowRight);
        expect(tab.lines.history.value.forward, isNull);
        expect(tester.takeException(), isNull);
        // קיצורי הניווט בקטעים לא הופעלו בדרך.
        expect(tab.navPreviousSegmentNotifier.value, 0);
        expect(tab.navNextSegmentNotifier.value, 0);
      },
    );

    testWidgets('היסטוריית מיקומים בטאב מפוצל פועלת רק בחלונית הפעילה', (
      tester,
    ) async {
      final right = TextBookTab(
        book: TextBook(title: 'ימין'),
        index: 0,
        blocOverride: _StubTextBookBloc(),
      );
      final left = TextBookTab(
        book: TextBook(title: 'שמאל'),
        index: 0,
        blocOverride: _StubTextBookBloc(),
      );
      addTearDown(right.dispose);
      addTearDown(left.dispose);
      right.lines.restoreHistory({
        'back': [const ReadingAnchor(line: 3).toJson()],
      });
      left.lines.restoreHistory({
        'back': [const ReadingAnchor(line: 8).toJson()],
      });
      final combined = CombinedTab(rightTab: right, leftTab: left);
      await pumpWithTab(tester, combined, activePane: left);

      await sendAlt(tester, LogicalKeyboardKey.arrowLeft);

      expect(left.lines.history.value.back, isNull);
      expect(right.lines.history.value.back, const ReadingAnchor(line: 3));
    });

    testWidgets('אזור בחירה מכבד מיפוי מחדש וביטול של קיצור היסטוריה', (
      tester,
    ) async {
      ShortcutHelper.isMacForTesting = false;
      final tab = TextBookTab(
        book: TextBook(title: 'ספר בדיקה'),
        index: 0,
        blocOverride: _StubTextBookBloc(),
      );
      final focus = FocusNode();
      addTearDown(tab.dispose);
      addTearDown(focus.dispose);
      const anchor = ReadingAnchor(line: 4);
      final initial = settingsBlocLocal.state;

      void configure(String shortcut) {
        whenListen(
          settingsBlocLocal,
          const Stream<SettingsState>.empty(),
          initialState: initial.copyWith(
            shortcuts: {
              ...initial.shortcuts,
              ShortcutValidator.previousPdfLocationKey: shortcut,
            },
          ),
        );
        tab.lines.restoreHistory({
          'back': [anchor.toJson()],
        });
      }

      Future<void> pressCtrlArrowLeft() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
      }

      await pumpWithTab(
        tester,
        tab,
        child: SelectionArea(focusNode: focus, child: const Text('טקסט הספר')),
      );
      focus.requestFocus();
      configure('ctrl+arrowleft');
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, same(focus));

      await sendAlt(tester, LogicalKeyboardKey.arrowLeft);
      expect(tab.lines.history.value.back, anchor);
      await pressCtrlArrowLeft();
      expect(tab.lines.history.value.back, isNull);

      configure('');
      await tester.pump();
      await pressCtrlArrowLeft();
      await sendAlt(tester, LogicalKeyboardKey.arrowLeft);
      expect(tab.lines.history.value.back, anchor);
    }, variant: TargetPlatformVariant({TargetPlatform.linux}));

    testWidgets('החזקת חץ שהוקצה להיסטוריה משאירה את הפוקוס במקומו', (
      tester,
    ) async {
      final tab = TextBookTab(
        book: TextBook(title: 'ספר בדיקה'),
        index: 0,
        blocOverride: _StubTextBookBloc(),
      );
      final focus = FocusNode();
      addTearDown(tab.dispose);
      addTearDown(focus.dispose);
      const earlier = ReadingAnchor(line: 2);
      tab.lines.restoreHistory({
        'back': [earlier.toJson(), const ReadingAnchor(line: 4).toJson()],
      });
      whenListen(
        settingsBlocLocal,
        const Stream<SettingsState>.empty(),
        initialState: settingsBlocLocal.state.copyWith(
          shortcuts: const {
            ShortcutValidator.previousPdfLocationKey: 'arrowdown',
          },
        ),
      );
      await pumpWithTab(
        tester,
        tab,
        child: Column(
          children: [
            Focus(
              focusNode: focus,
              child: const SizedBox(width: 40, height: 40),
            ),
            const Focus(child: SizedBox(width: 40, height: 40)),
          ],
        ),
      );
      focus.requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();

      expect(tab.lines.history.value.back, earlier);
      expect(FocusManager.instance.primaryFocus, same(focus));
    });

    testWidgets('קיצור היסטוריה לא גונב חץ משדה טקסט', (tester) async {
      final tab = TextBookTab(
        book: TextBook(title: 'ספר בדיקה'),
        index: 0,
        blocOverride: _StubTextBookBloc(),
      );
      addTearDown(tab.dispose);
      tab.lines.restoreHistory({
        'back': [const ReadingAnchor(line: 4).toJson()],
      });
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await pumpWithTab(
        tester,
        tab,
        child: RtlTextField(focusNode: focus, autofocus: true),
      );

      await sendAlt(tester, LogicalKeyboardKey.arrowLeft);

      expect(tab.lines.history.value.back, const ReadingAnchor(line: 4));
    });

    testWidgets('חלונית PDF פעילה במפוצל לא מפעילה היסטוריית טקסט ברקע', (
      tester,
    ) async {
      final text = TextBookTab(
        book: TextBook(title: 'טקסט'),
        index: 0,
        blocOverride: _StubTextBookBloc(),
      );
      final pdf = PdfBookTab(
        book: PdfBook(title: 'PDF', path: '/x.pdf'),
        pageNumber: 1,
      );
      addTearDown(text.dispose);
      addTearDown(pdf.dispose);
      text.lines.restoreHistory({
        'back': [const ReadingAnchor(line: 5).toJson()],
      });
      await pumpWithTab(
        tester,
        CombinedTab(rightTab: text, leftTab: pdf),
        activePane: pdf,
      );

      await sendAlt(tester, LogicalKeyboardKey.arrowLeft);

      expect(text.lines.history.value.back, const ReadingAnchor(line: 5));
    });

    testWidgets(
      'קיצור ניווט ב-PdfBookTab אינו מגלגל notifier (TextBook בלבד)',
      (tester) async {
        final tab = PdfBookTab(
          book: PdfBook(title: 'ספר PDF', path: '/x.pdf'),
          pageNumber: 1,
        );
        addTearDown(tab.dispose);

        await pumpWithTab(tester, tab);

        // לא אמור לזרוק ולא להשפיע — מאומת דרך היעדר חריגה.
        await sendAlt(tester, LogicalKeyboardKey.arrowUp);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Ctrl+C שהוגדר כקיצור דינמי גובר על ההעתקה המובנית (issue #2380)',
      (tester) async {
        final tab = TextBookTab(
          book: TextBook(title: 'ספר בדיקה'),
          index: 0,
          blocOverride: _StubTextBookBloc(
            TextBookLoaded.initial(
              book: TextBook(title: 'ספר בדיקה'),
              index: 0,
              showLeftPane: false,
              splitView: false,
            ),
          ),
        );
        addTearDown(tab.dispose);
        var builtInCopies = 0;
        final selectionFocus = FocusNode();
        addTearDown(selectionFocus.dispose);
        // אותו מיירט Ctrl+C שעוטף את הבחירה בגוף הספר ובחלונית המפרשים.
        await pumpWithTab(
          tester,
          tab,
          child: SelectionCopyShortcuts(
            onCopy: () => builtInCopies++,
            child: SelectionArea(
              focusNode: selectionFocus,
              child: const Text('טקסט'),
            ),
          ),
        );
        selectionFocus.requestFocus();
        await tester.pump();
        Future<void> pressCtrlC({bool hold = false}) async {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          await tester.sendKeyDownEvent(LogicalKeyboardKey.keyC);
          if (hold) await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyC);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.keyC);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
          await tester.pump();
        }

        await pressCtrlC();
        expect(builtInCopies, 1, reason: 'בלי קיצור דינמי נשארת ההעתקה הרגילה');

        DynamicShortcutRegistry.instance.replaceAll(const [
          DynamicShortcut(
            id: 'issue2380',
            key: 'ctrl+c',
            kind: DynamicShortcutKind.copySelectionWith,
            change: DynamicDisplayChange(nikud: DynamicMarkChange.hide),
            plainTextOnly: true,
          ),
        ]);
        addTearDown(
          () => DynamicShortcutRegistry.instance.replaceAll(const []),
        );
        // גם החזרות של מקש מוחזק אינן מגיעות להעתקה המובנית.
        await pressCtrlC(hold: true);

        expect(builtInCopies, 1);
        final request = tab.dynamicCopyRequestNotifier.value;
        expect(request?.profile.removeNikud, isTrue);
        expect(request?.plainTextOnly, isTrue);
      },
    );
    for (final editing in [true, false]) {
      testWidgets(
        'Ctrl+C דינמי מכבד ${editing ? 'שדה טקסט' : 'דיאלוג שלא ניתן לסגור'}',
        (tester) async {
          final tab = TextBookTab(
            book: TextBook(title: 'ספר בדיקה'),
            index: 0,
            blocOverride: _StubTextBookBloc(
              TextBookLoaded.initial(
                book: TextBook(title: 'ספר בדיקה'),
                index: 0,
                showLeftPane: false,
                splitView: false,
              ),
            ),
          );
          addTearDown(tab.dispose);
          final clipboardWrites = <String>[];
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            (call) async {
              if (call.method == 'Clipboard.setData') {
                clipboardWrites.add(call.arguments['text'] as String);
              }
              if (call.method == 'Clipboard.getData') return {'text': ''};
              return null;
            },
          );
          addTearDown(
            () => tester.binding.defaultBinaryMessenger
                .setMockMethodCallHandler(SystemChannels.platform, null),
          );
          final controller = TextEditingController(text: 'טקסט בשדה');
          addTearDown(controller.dispose);
          DynamicShortcutRegistry.instance.replaceAll(const [
            DynamicShortcut(
              id: 'editing-dialog-copy',
              key: 'ctrl+c',
              kind: DynamicShortcutKind.copySelectionWith,
              change: DynamicDisplayChange(nikud: DynamicMarkChange.hide),
            ),
          ]);
          addTearDown(
            () => DynamicShortcutRegistry.instance.replaceAll(const []),
          );
          await pumpWithTab(
            tester,
            tab,
            child: editing
                ? RtlTextField(controller: controller, autofocus: true)
                : const SizedBox(),
          );
          await tester.pumpAndSettle();
          if (editing) {
            controller.selection = TextSelection(
              baseOffset: 0,
              extentOffset: controller.text.length,
            );
          } else {
            unawaited(
              showDialog<void>(
                context: tester.element(find.byType(KeyboardShortcuts)),
                barrierDismissible: false,
                builder: (_) => const PopScope(
                  canPop: false,
                  child: Dialog(child: Text('פעולה בתהליך')),
                ),
              ),
            );
            await tester.pumpAndSettle();
          }
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          await tester.sendKeyDownEvent(LogicalKeyboardKey.keyC);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.keyC);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
          await tester.pump();
          expect(tab.dynamicCopyRequestNotifier.value, isNull);
          if (editing) {
            expect(clipboardWrites, ['טקסט בשדה']);
          } else {
            expect(find.text('פעולה בתהליך'), findsOneWidget);
          }
        },
      );
    }
  });

  group('KeyboardShortcuts - Ctrl+W מוגבל למסך עיון', () {
    late MockSettingsBloc settingsBlocLocal;
    late StreamController<SettingsState> settingsControllerLocal;

    setUpAll(() async {
      await Settings.init(cacheProvider: MemorySettingsCache());
    });

    setUp(() {
      FocusRepository().resetForTesting();
      settingsBlocLocal = MockSettingsBloc();
      settingsControllerLocal = StreamController<SettingsState>.broadcast();
      whenListen(
        settingsBlocLocal,
        settingsControllerLocal.stream,
        initialState: SettingsState.initial().copyWith(
          shortcuts: const {'key-shortcut-close-tab': 'ctrl+w'},
        ),
      );
    });

    tearDown(() async {
      await settingsControllerLocal.close();
      FocusRepository().resetForTesting();
    });

    Future<TabsBloc> pumpOnScreen(WidgetTester tester, Screen screen) async {
      final tabsBloc = TabsBloc(repository: _FakeTabsRepository());
      final historyBloc = _StubHistoryBloc();
      final navigationBloc = _StubNavigationBloc(screen);
      addTearDown(() async {
        await tabsBloc.close();
        await historyBloc.close();
        await navigationBloc.close();
      });

      tabsBloc.add(AddTab(SearchingTab('חיפוש א', 'א')));
      await tester.pump();
      tabsBloc.add(AddTab(SearchingTab('חיפוש ב', 'ב')));
      await tester.pump();

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBlocLocal),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<HistoryBloc>.value(value: historyBloc),
            BlocProvider<NavigationBloc>.value(value: navigationBloc),
            Provider<FocusRepository>.value(value: FocusRepository()),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: KeyboardShortcuts(
                onFindRefRequested: () {},
                child: const SizedBox(width: 100, height: 100),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return tabsBloc;
    }

    Future<void> sendCtrlW(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyW);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyW);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    testWidgets('Ctrl+W במסך עיון סוגר את הטאב הנוכחי', (tester) async {
      final tabsBloc = await pumpOnScreen(tester, Screen.reading);
      expect(tabsBloc.state.tabs, hasLength(2));

      await sendCtrlW(tester);
      expect(tabsBloc.state.tabs, hasLength(1));

      // ניקוז טיימר ההשהיה של שחרור הטאב (_disposeTabLater).
      await tester.pump(const Duration(milliseconds: 400));
    });

    testWidgets('Ctrl+W במסך חיפוש סוגר את הטאב הנוכחי (issue #539)', (
      tester,
    ) async {
      final tabsBloc = await pumpOnScreen(tester, Screen.search);
      expect(tabsBloc.state.tabs, hasLength(2));

      await sendCtrlW(tester);
      expect(tabsBloc.state.tabs, hasLength(1));

      await tester.pump(const Duration(milliseconds: 400));
    });

    testWidgets('Ctrl+W מחוץ למסך עיון אינו סוגר טאב', (tester) async {
      final tabsBloc = await pumpOnScreen(tester, Screen.settings);
      expect(tabsBloc.state.tabs, hasLength(2));

      await sendCtrlW(tester);
      expect(tabsBloc.state.tabs, hasLength(2));
    });

    testWidgets('Ctrl+W כשחלונית צד מכסה את הקורא אינו סוגר טאב', (
      tester,
    ) async {
      final tabsBloc = await pumpOnScreen(tester, Screen.reading);
      testSidePanels.open(SidePanel.library);

      await sendCtrlW(tester);
      expect(tabsBloc.state.tabs, hasLength(2));

      testSidePanels.close();
      await sendCtrlW(tester);
      expect(tabsBloc.state.tabs, hasLength(1));

      await tester.pump(const Duration(milliseconds: 400));
    });

    testWidgets('Ctrl+W בטאב מפוצל סוגר רק את החלונית הפעילה', (tester) async {
      final tabsBloc = await pumpOnScreen(tester, Screen.reading);
      final right = tabsBloc.state.tabs[0];
      final left = tabsBloc.state.tabs[1];
      tabsBloc.add(CreateCombinedTab(rightTab: right, leftTab: left));
      await tester.pump();
      expect(tabsBloc.state.tabs, hasLength(1));
      expect(tabsBloc.state.tabs.single, isA<CombinedTab>());

      // החלונית הפעילה (ברירת המחדל: הימנית) נסגרת; אחותה נשארת ככרטיסייה.
      await sendCtrlW(tester);
      expect(tabsBloc.state.tabs, hasLength(1));
      expect(identical(tabsBloc.state.tabs.single, left), isTrue);

      // כשהטאב כבר אינו מפוצל — הקיצור סוגר את הכרטיסייה עצמה.
      await sendCtrlW(tester);
      expect(tabsBloc.state.tabs, isEmpty);

      await tester.pump(const Duration(milliseconds: 400));
    });
  });

  group('KeyboardShortcuts - קיצורים כשדיאלוג פתוח', () {
    late MockSettingsBloc settingsBlocLocal;
    late StreamController<SettingsState> settingsControllerLocal;

    setUpAll(() async {
      await Settings.init(cacheProvider: MemorySettingsCache());
    });

    setUp(() {
      FocusRepository().resetForTesting();
      settingsBlocLocal = MockSettingsBloc();
      settingsControllerLocal = StreamController<SettingsState>.broadcast();
      whenListen(
        settingsBlocLocal,
        settingsControllerLocal.stream,
        initialState: SettingsState.initial().copyWith(
          shortcuts: const {
            'key-shortcut-open-library-browser': 'ctrl+l',
            'key-shortcut-close-tab': 'ctrl+w',
          },
        ),
      );
    });

    tearDown(() async {
      await settingsControllerLocal.close();
      FocusRepository().resetForTesting();
    });

    Future<
      ({
        TabsBloc tabsBloc,
        _StubNavigationBloc navigationBloc,
      })
    >
    pumpWithDialog(
      WidgetTester tester, {
      bool blocked = false,
      VoidCallback? onCancel,
      Widget? body,
    }) async {
      final tabsBloc = TabsBloc(repository: _FakeTabsRepository());
      final historyBloc = _StubHistoryBloc();
      final navigationBloc = _StubNavigationBloc();
      addTearDown(() async {
        await tabsBloc.close();
        await historyBloc.close();
        await navigationBloc.close();
      });

      tabsBloc.add(AddTab(SearchingTab('חיפוש א', 'א')));
      await tester.pump();
      tabsBloc.add(AddTab(SearchingTab('חיפוש ב', 'ב')));
      await tester.pump();

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBlocLocal),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<HistoryBloc>.value(value: historyBloc),
            BlocProvider<NavigationBloc>.value(value: navigationBloc),
            Provider<FocusRepository>.value(value: FocusRepository()),
          ],
          child: MaterialApp(
            home: PopScope(
              canPop: false,
              child: Scaffold(
                body: KeyboardShortcuts(
                  onFindRefRequested: () => navigationBloc.add(
                    const NavigateToScreen(Screen.reading),
                  ),
                  onNewSearchRequested: () => navigationBloc.add(
                    const NavigateToScreen(Screen.search),
                  ),
                  child: body ?? const SizedBox(width: 100, height: 100),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final blocs = (tabsBloc: tabsBloc, navigationBloc: navigationBloc);
      if (body != null) {
        await tester.pumpAndSettle();
        return blocs;
      }
      showDialog(
        context: tester.element(find.byType(KeyboardShortcuts)),
        builder: (_) => blocked
            ? AppDialogFrame(
                title: 'התקנה פעילה',
                icon: Icons.extension,
                closeEnabled: false,
                actions: [
                  if (onCancel != null)
                    ActionButton.ghost(
                      text: 'ביטול פריסה',
                      onPressed: onCancel,
                    ),
                ],
                child: const SizedBox.shrink(),
              )
            : const AlertDialog(title: Text('דיאלוג בדיקה')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byType(blocked ? AppDialogFrame : AlertDialog),
        findsOneWidget,
      );

      return blocs;
    }

    Future<void> sendCtrl(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(key);
      await tester.sendKeyUpEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    testWidgets('Ctrl+L פועל גם כשדיאלוג פתוח: סוגר אותו ופותח את הספרייה', (
      tester,
    ) async {
      await pumpWithDialog(tester);

      await sendCtrl(tester, LogicalKeyboardKey.keyL);
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(testSidePanels.panel, SidePanel.library);

      await tester.pump(const Duration(milliseconds: 400));
    });

    testWidgets('בזמן הקלטת קיצור שום קיצור של התוכנה אינו פועל', (
      tester,
    ) async {
      final blocs = await pumpWithDialog(
        tester,
        body: ShortcutRecorder(
          settingKey: ShortcutValidator.openAppReportKey,
          actionName: 'דיווח',
          onChosen: (_) async => true,
          onDone: () {},
          onLeave: () {},
          builder: (_, keyBox, details) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [keyBox, details],
          ),
        ),
      );
      void expectStillRecording(String reason) {
        expect(
          find.byType(ShortcutRecorder),
          findsOneWidget,
          reason: reason,
        );
        expect(testSidePanels.isOpen, isFalse, reason: reason);
        expect(blocs.navigationBloc.events, isEmpty, reason: reason);
        expect(blocs.tabsBloc.state.tabs, hasLength(2), reason: reason);
      }

      for (final key in [
        LogicalKeyboardKey.keyL,
        LogicalKeyboardKey.keyW,
        LogicalKeyboardKey.comma,
        LogicalKeyboardKey.keyH,
        LogicalKeyboardKey.tab,
        LogicalKeyboardKey.digit1,
      ]) {
        await sendCtrl(tester, key);
        await tester.pumpAndSettle();
        expectStillRecording('Ctrl+${key.keyLabel}');
      }
      for (final key in [
        LogicalKeyboardKey.f11,
        LogicalKeyboardKey.f3,
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.arrowDown,
      ]) {
        // אחרי צירוף תפוס Enter מאשר העברה; אחרי קיצור קבוע אין מה לאשר.
        if (key == LogicalKeyboardKey.enter) {
          await sendCtrl(tester, LogicalKeyboardKey.tab);
        }
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        expectStillRecording(key.keyLabel);
      }
    });

    for (final extraRoute in [false, true]) {
      testWidgets('Ctrl+L מכבד התקנה חסומה, שכבה נוספת: $extraRoute', (
        tester,
      ) async {
        final blocs = await pumpWithDialog(tester, blocked: true);
        if (extraRoute) {
          showDialog<void>(
            context: tester.element(find.byType(AppDialogFrame)),
            builder: (_) => const AlertDialog(title: Text('שכבה נוספת')),
          );
          await tester.pumpAndSettle();
        }
        await sendCtrl(tester, LogicalKeyboardKey.keyL);
        await tester.pumpAndSettle();
        expect(find.text('שכבה נוספת'), findsNothing);
        expect(find.text('התקנה פעילה'), findsOneWidget);
        expect(testSidePanels.isOpen, isFalse);
        expect(blocs.navigationBloc.events, isEmpty);
      });
    }

    for (final cancellable in [false, true]) {
      testWidgets(
        'דיאלוג עסוק חוסם callbacks ושומר ביטול מקומי: $cancellable',
        (
          tester,
        ) async {
          var cancelled = 0;
          final blocs = await pumpWithDialog(
            tester,
            blocked: true,
            onCancel: cancellable ? () => cancelled++ : null,
          );
          await sendCtrl(tester, LogicalKeyboardKey.keyF);
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
          await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
          await tester.pump();
          expect(blocs.navigationBloc.events, isEmpty);
          expect(find.text('התקנה פעילה'), findsOneWidget);
          if (cancellable) {
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.sendKeyEvent(LogicalKeyboardKey.space);
            await tester.pumpAndSettle();
            expect(cancelled, 1);
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
            await tester.pumpAndSettle();
            expect(cancelled, 2);
          }
        },
      );
    }

    testWidgets('קיצור ניווט אינו סוגר טופס דיווח שהוקלד בו (issue #2323)', (
      tester,
    ) async {
      whenListen(
        settingsBlocLocal,
        settingsControllerLocal.stream,
        initialState: SettingsState.initial().copyWith(
          shortcuts: const {'key-shortcut-open-reading-screen': 'ctrl+8'},
        ),
      );
      final blocs = await pumpWithDialog(tester);
      Navigator.of(tester.element(find.byType(AlertDialog))).pop();
      final reportBloc = AppReportBloc(
        trigger: AppReportTrigger.manual,
        service: FakeAppReportService(),
        collector: FakeAppReportCollector(),
        redactor: AppReportRedactor(environment: const {}),
      );
      showAppReportDialog(
        tester.element(find.byType(SizedBox)),
        createBloc: () => reportBloc,
      );
      await waitForAppReportForm(tester);
      final description = find.byKey(const ValueKey('app-report-description'));
      await tester.enterText(description, 'דיווח ארוך');
      await tester.pump();

      await sendCtrl(tester, LogicalKeyboardKey.digit8);
      await tester.pumpAndSettle();

      expect(find.text('דיווח ארוך'), findsOneWidget);

      // גם צילום שצורף, בלי טקסט, הוא דיווח שאסור לאבד.
      await tester.enterText(description, '');
      reportBloc.add(
        AppReportImagesChanged([
          AppReportImage(
            bytes: Uint8List(1),
            fileName: 'a.png',
            mimeType: 'image/png',
          ),
        ]),
      );
      await tester.pump();

      await sendCtrl(tester, LogicalKeyboardKey.digit8);
      await tester.pumpAndSettle();

      expect(find.byType(AppReportDialog), findsOneWidget);
      expect(blocs.navigationBloc.events, isEmpty);
    });

    Future<_StubNavigationBloc> pumpReportWithText(WidgetTester tester) async {
      final blocs = await pumpWithDialog(tester);
      Navigator.of(tester.element(find.byType(AlertDialog))).pop();
      showAppReportDialog(
        tester.element(find.byType(KeyboardShortcuts)),
        createBloc: () => AppReportBloc(
          trigger: AppReportTrigger.manual,
          service: FakeAppReportService(),
          collector: FakeAppReportCollector(),
          redactor: AppReportRedactor(environment: const {}),
        ),
      );
      await waitForAppReportForm(tester);
      await tester.enterText(
        find.byKey(const ValueKey('app-report-description')),
        'דיווח',
      );
      await tester.pump();
      return blocs.navigationBloc;
    }

    /// שולח [key] כש-[modifiers] לחוצים ומחזיר אם האירוע סומן handled.
    Future<bool> sendWith(
      WidgetTester tester,
      List<LogicalKeyboardKey> modifiers,
      LogicalKeyboardKey key, {
      String? character,
    }) async {
      for (final modifier in modifiers) {
        await tester.sendKeyDownEvent(modifier);
      }
      final handled = await tester.sendKeyDownEvent(key, character: character);
      await tester.sendKeyUpEvent(key);
      for (final modifier in modifiers.reversed) {
        await tester.sendKeyUpEvent(modifier);
      }
      await tester.pump();
      return handled;
    }

    testWidgets('תווים מגיעים לשדה בדיאלוג שחוסם סגירה (#2323, #2599)', (
      tester,
    ) async {
      final navigationBloc = await pumpReportWithText(tester);

      // handled חוסם ב-Windows את התו מלהיכנס לשדה.
      for (final key in [
        LogicalKeyboardKey.keyA,
        LogicalKeyboardKey.space,
        LogicalKeyboardKey.digit8,
      ]) {
        expect(await tester.sendKeyEvent(key), isFalse, reason: '$key');
      }
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      expect(await tester.sendKeyEvent(LogicalKeyboardKey.keyB), isFalse);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);

      await sendCtrl(tester, LogicalKeyboardKey.keyL);
      await sendCtrl(tester, LogicalKeyboardKey.keyO);
      await tester.pumpAndSettle();
      expect(find.byType(AppReportDialog), findsOneWidget);
      expect(navigationBloc.events, isEmpty);
    });

    testWidgets('AltGr של Windows מקליד ₪ בדיאלוג שחוסם סגירה', (tester) async {
      ShortcutHelper.isWindowsForTesting = true;
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        final navigationBloc = await pumpReportWithText(tester);
        const altGr = [
          LogicalKeyboardKey.controlLeft,
          LogicalKeyboardKey.altRight,
        ];
        const ctrl = [LogicalKeyboardKey.controlLeft];

        expect(
          await sendWith(
            tester,
            altGr,
            LogicalKeyboardKey.digit4,
            character: '₪',
          ),
          isFalse,
        );
        // בלי תו זה קיצור, לא הקלדה.
        expect(
          await sendWith(tester, altGr, LogicalKeyboardKey.pageUp),
          isTrue,
        );
        expect(
          await sendWith(tester, const [
            LogicalKeyboardKey.altLeft,
          ], LogicalKeyboardKey.pageUp),
          isTrue,
        );
        expect(
          await sendWith(tester, ctrl, LogicalKeyboardKey.keyW, character: 'w'),
          isTrue,
        );
        expect(
          await sendWith(tester, ctrl, LogicalKeyboardKey.keyO, character: 'o'),
          isTrue,
        );
        expect(
          await sendWith(
            tester,
            const [],
            LogicalKeyboardKey.escape,
            character: '',
          ),
          isTrue,
        );
        await tester.pumpAndSettle();
        // Escape הוא יציאה מהטופס (DD-07): דרך _leave, עם שמירת טיוטה, ולא
        // קיצור של המסך שמתחת.
        expect(find.byType(AppReportDialog), findsNothing);
        expect(navigationBloc.events, isEmpty);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('Option במק מקליד תו בדיאלוג שחוסם סגירה', (tester) async {
      ShortcutHelper.isMacForTesting = true;
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        final navigationBloc = await pumpReportWithText(tester);
        const option = [LogicalKeyboardKey.altLeft];
        const cmd = [LogicalKeyboardKey.metaLeft];

        expect(
          await sendWith(
            tester,
            option,
            LogicalKeyboardKey.keyE,
            character: '´',
          ),
          isFalse,
        );
        expect(
          await sendWith(tester, cmd, LogicalKeyboardKey.keyW, character: 'w'),
          isTrue,
        );
        expect(
          await sendWith(tester, cmd, LogicalKeyboardKey.keyO, character: 'o'),
          isTrue,
        );
        expect(
          await sendWith(
            tester,
            [...cmd, ...option],
            LogicalKeyboardKey.keyX,
            character: '≈',
          ),
          isTrue,
        );
        await tester.pumpAndSettle();
        expect(find.byType(AppReportDialog), findsOneWidget);
        expect(navigationBloc.events, isEmpty);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('Ctrl+D/H של Cocoa מגיעים לשדה בדיאלוג שחוסם סגירה', (
      tester,
    ) async {
      ShortcutHelper.isMacForTesting = true;
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        final navigationBloc = await pumpReportWithText(tester);
        for (final key in [LogicalKeyboardKey.keyD, LogicalKeyboardKey.keyH]) {
          expect(
            await sendWith(tester, const [LogicalKeyboardKey.controlLeft], key),
            isFalse,
            reason: '$key must reach Cocoa text editing',
          );
          for (final modifier in [
            LogicalKeyboardKey.shiftLeft,
            LogicalKeyboardKey.metaLeft,
          ]) {
            expect(
              await sendWith(tester, [
                LogicalKeyboardKey.controlLeft,
                modifier,
              ], key),
              isTrue,
            );
          }
        }
        for (final key in [LogicalKeyboardKey.keyO, LogicalKeyboardKey.keyW]) {
          expect(
            await sendWith(tester, const [LogicalKeyboardKey.controlLeft], key),
            isTrue,
          );
        }
        expect(find.byType(AppReportDialog), findsOneWidget);
        expect(navigationBloc.events, isEmpty);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets(
      'Ctrl+D/H נשארים חסומים בשדה מחוץ למק',
      (tester) async {
        final navigationBloc = await pumpReportWithText(tester);
        for (final key in [LogicalKeyboardKey.keyD, LogicalKeyboardKey.keyH]) {
          expect(
            await sendWith(tester, const [LogicalKeyboardKey.controlLeft], key),
            isTrue,
          );
        }
        expect(navigationBloc.events, isEmpty);
      },
      variant: TargetPlatformVariant({
        TargetPlatform.windows,
        TargetPlatform.linux,
      }),
    );

    testWidgets('Ctrl+D/H נשארים חסומים במק כשהפוקוס אינו בשדה', (
      tester,
    ) async {
      ShortcutHelper.isMacForTesting = true;
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        final blocs = await pumpWithDialog(tester, blocked: true);
        expect(ShortcutHelper.isEditingText, isFalse);
        for (final key in [LogicalKeyboardKey.keyD, LogicalKeyboardKey.keyH]) {
          expect(
            await sendWith(tester, const [LogicalKeyboardKey.controlLeft], key),
            isTrue,
          );
        }
        expect(find.byType(AppDialogFrame), findsOneWidget);
        expect(blocs.navigationBloc.events, isEmpty);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('תווים מגיעים לעורך ההערות, שחוסם סגירה תמיד', (tester) async {
      final blocs = await pumpWithDialog(tester);
      Navigator.of(tester.element(find.byType(AlertDialog))).pop();
      showDialog<void>(
        context: tester.element(find.byType(SizedBox)),
        builder: (_) => const PersonalNoteEditorDialog(),
      );
      await tester.pumpAndSettle();
      expect(find.byType(quill.QuillEditor), findsOneWidget);
      expect(ShortcutHelper.isEditingText, isTrue);

      for (final key in [LogicalKeyboardKey.keyA, LogicalKeyboardKey.space]) {
        expect(await tester.sendKeyEvent(key), isFalse, reason: '$key');
      }

      await sendCtrl(tester, LogicalKeyboardKey.keyL);
      await tester.pumpAndSettle();
      expect(find.byType(PersonalNoteEditorDialog), findsOneWidget);
      expect(blocs.navigationBloc.events, isEmpty);
    });

    testWidgets('Ctrl+W כשדיאלוג פתוח אינו סוגר טאב שברקע', (tester) async {
      final blocs = await pumpWithDialog(tester);
      expect(blocs.tabsBloc.state.tabs, hasLength(2));

      await sendCtrl(tester, LogicalKeyboardKey.keyW);
      await tester.pumpAndSettle();

      expect(blocs.tabsBloc.state.tabs, hasLength(2));
      expect(find.byType(AlertDialog), findsOneWidget);
    });
  });

  group('KeyboardShortcuts - קיצור חיפוש הכרטיסיות פותח וסוגר', () {
    late MockSettingsBloc settingsBlocLocal;
    late StreamController<SettingsState> settingsControllerLocal;

    setUpAll(() async {
      await Settings.init(cacheProvider: MemorySettingsCache());
    });

    setUp(() {
      FocusRepository().resetForTesting();
      settingsBlocLocal = MockSettingsBloc();
      settingsControllerLocal = StreamController<SettingsState>.broadcast();
      whenListen(
        settingsBlocLocal,
        settingsControllerLocal.stream,
        initialState: SettingsState.initial().copyWith(
          shortcuts: const {'key-shortcut-search-tabs': 'ctrl+shift+a'},
        ),
      );
    });

    tearDown(() async {
      await settingsControllerLocal.close();
      FocusRepository().resetForTesting();
    });

    Future<void> pumpReadingScreen(WidgetTester tester) async {
      final tabsBloc = TabsBloc(repository: _FakeTabsRepository());
      final historyBloc = _StubHistoryBloc();
      final navigationBloc = _StubNavigationBloc();
      addTearDown(() async {
        await tabsBloc.close();
        await historyBloc.close();
        await navigationBloc.close();
      });

      tabsBloc.add(AddTab(SearchingTab('חיפוש א', 'א')));
      await tester.pump();

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBlocLocal),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<HistoryBloc>.value(value: historyBloc),
            BlocProvider<NavigationBloc>.value(value: navigationBloc),
            Provider<FocusRepository>.value(value: FocusRepository()),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: KeyboardShortcuts(
                onFindRefRequested: () {},
                child: const SizedBox(width: 100, height: 100),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    Future<void> sendCtrlShiftA(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    testWidgets('לחיצה שנייה על הקיצור סוגרת את החלונית הפתוחה', (
      tester,
    ) async {
      await pumpReadingScreen(tester);

      await sendCtrlShiftA(tester);
      expect(find.byType(TabSearchPanel), findsOneWidget);

      await sendCtrlShiftA(tester);
      expect(find.byType(TabSearchPanel), findsNothing);
    });

    testWidgets('הקיצור אינו פותח את החלונית מעל דיאלוג אחר', (tester) async {
      await pumpReadingScreen(tester);
      showDialog(
        context: tester.element(find.byType(SizedBox)),
        builder: (_) => const AlertDialog(title: Text('דיאלוג בדיקה')),
      );
      await tester.pumpAndSettle();

      await sendCtrlShiftA(tester);

      expect(find.byType(TabSearchPanel), findsNothing);
      expect(find.byType(AlertDialog), findsOneWidget);
    });
  });

  group('KeyboardShortcuts - תצוגה מפוצלת פועלת על החלונית הפעילה', () {
    late _StubTabsBloc tabsBloc;

    setUpAll(() async {
      await Settings.init(cacheProvider: MemorySettingsCache());
    });

    TextBookTab textTab(String title, {bool loading = false}) {
      final book = TextBook(title: title);
      final tab = TextBookTab(
        book: book,
        index: 0,
        blocOverride: _StubTextBookBloc(
          loading
              ? null
              : TextBookLoaded.initial(
                  book: book,
                  index: 0,
                  showLeftPane: false,
                  splitView: false,
                ),
        ),
      );
      addTearDown(tab.dispose);
      return tab;
    }

    PdfBookTab pdfTab([PdfBook? book]) {
      final tab = PdfBookTab(
        book: book ?? PdfBook(title: 'ספר PDF', path: '/x.pdf'),
        pageNumber: 1,
      );
      addTearDown(tab.dispose);
      return tab;
    }

    /// מציג [right] ו-[left] זה לצד זה, כש-[active] היא החלונית הפעילה.
    Future<void> pumpSplit(
      WidgetTester tester,
      OpenedTab right,
      OpenedTab left, {
      required OpenedTab active,
    }) async {
      FocusRepository().resetForTesting();
      final settings = MockSettingsBloc();
      whenListen(
        settings,
        const Stream<SettingsState>.empty(),
        initialState: SettingsState.initial().copyWith(
          shortcuts: const {
            'key-shortcut-toggle-nav-pane': 'ctrl+shift+l',
            'key-shortcut-toggle-commentators-pane': 'ctrl+shift+c',
            'key-shortcut-open-commentators-tab': 'ctrl+shift+o',
            'key-shortcut-toggle-pdf-view': 'ctrl+shift+p',
          },
        ),
      );
      tabsBloc = _StubTabsBloc(
        TabsState(
          tabs: [CombinedTab(rightTab: right, leftTab: left)],
          currentTabIndex: 0,
          rawActivePane: active,
        ),
      );
      final navigation = _StubNavigationBloc();
      addTearDown(settings.close);
      addTearDown(tabsBloc.close);
      addTearDown(navigation.close);
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<NavigationBloc>.value(value: navigation),
            Provider<FocusRepository>.value(value: FocusRepository()),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: KeyboardShortcuts(
                onFindRefRequested: () {},
                child: const SizedBox(width: 100, height: 100),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    Future<bool> press(
      WidgetTester tester,
      List<LogicalKeyboardKey> modifiers,
      LogicalKeyboardKey key,
    ) async {
      for (final modifier in modifiers) {
        await tester.sendKeyDownEvent(modifier);
      }
      final handled = await tester.sendKeyDownEvent(key);
      await tester.sendKeyUpEvent(key);
      for (final modifier in modifiers.reversed) {
        await tester.sendKeyUpEvent(modifier);
      }
      await tester.pump();
      return handled;
    }

    const ctrlShift = [
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.shiftLeft,
    ];
    const alt = [LogicalKeyboardKey.altLeft];
    const altShift = [
      LogicalKeyboardKey.altLeft,
      LogicalKeyboardKey.shiftLeft,
    ];

    List<int> textCounters(TextBookTab tab) => [
      tab.toggleCommentatorsPaneNotifier.value,
      tab.navPreviousSegmentNotifier.value,
      tab.navNextSegmentNotifier.value,
      tab.navPreviousTocNotifier.value,
      tab.navNextTocNotifier.value,
      tab.navNextTopTocNotifier.value,
      tab.navPreviousTopTocNotifier.value,
    ];

    List<int> pdfCounters(PdfBookTab tab) => [
      tab.toggleNavPaneNotifier.value,
      tab.toggleCommentatorsPaneNotifier.value,
      tab.toggleTextViewNotifier.value,
    ];

    Future<void> pressAllTextShortcuts(WidgetTester tester) async {
      await press(tester, ctrlShift, LogicalKeyboardKey.keyC);
      await press(tester, alt, LogicalKeyboardKey.arrowUp);
      await press(tester, alt, LogicalKeyboardKey.arrowDown);
      await press(tester, alt, LogicalKeyboardKey.pageUp);
      await press(tester, alt, LogicalKeyboardKey.pageDown);
      await press(tester, alt, LogicalKeyboardKey.digit1);
      await press(tester, altShift, LogicalKeyboardKey.digit1);
    }

    Future<void> pressAllPdfShortcuts(WidgetTester tester) async {
      await press(tester, ctrlShift, LogicalKeyboardKey.keyL);
      await press(tester, ctrlShift, LogicalKeyboardKey.keyC);
      await press(tester, ctrlShift, LogicalKeyboardKey.keyP);
    }

    for (final activeIsRight in [true, false]) {
      final side = activeIsRight ? 'ימין' : 'שמאל';

      testWidgets('שני ספרי טקסט, $side פעיל', (tester) async {
        final right = textTab('ימין');
        final left = textTab('שמאל');
        final active = activeIsRight ? right : left;
        final other = activeIsRight ? left : right;
        await pumpSplit(tester, right, left, active: active);

        await pressAllTextShortcuts(tester);
        expect(textCounters(active), everyElement(1));
        expect(textCounters(other), everyElement(0));

        await press(tester, ctrlShift, LogicalKeyboardKey.keyL);
        expect(
          (active.bloc as _StubTextBookBloc).events,
          [isA<ToggleLeftPane>()],
        );
        expect((other.bloc as _StubTextBookBloc).events, isEmpty);

        await press(tester, ctrlShift, LogicalKeyboardKey.keyO);
        final event = tabsBloc.events.single as AddTab;
        expect((event.tab as CommentatorsTab).sourceTab, same(active));
        expect(event.insertAdjacent, isTrue);
        event.tab.dispose();
      });

      testWidgets('PDF וספר טקסט, ה-PDF ב$side פעיל', (tester) async {
        final pdf = pdfTab();
        final text = textTab('טקסט');
        await pumpSplit(
          tester,
          activeIsRight ? pdf : text,
          activeIsRight ? text : pdf,
          active: pdf,
        );

        await pressAllPdfShortcuts(tester);
        await press(tester, alt, LogicalKeyboardKey.arrowDown);
        expect(pdfCounters(pdf), everyElement(1));
        expect(textCounters(text), everyElement(0));
        expect((text.bloc as _StubTextBookBloc).events, isEmpty);
      });

      testWidgets('PDF וספר טקסט, הטקסט ב$side פעיל', (tester) async {
        final pdf = pdfTab();
        final text = textTab('טקסט');
        await pumpSplit(
          tester,
          activeIsRight ? text : pdf,
          activeIsRight ? pdf : text,
          active: text,
        );

        await pressAllTextShortcuts(tester);
        await press(tester, ctrlShift, LogicalKeyboardKey.keyL);
        expect(textCounters(text), everyElement(1));
        expect((text.bloc as _StubTextBookBloc).events, hasLength(1));
        expect(pdfCounters(pdf), everyElement(0));
      });
    }

    testWidgets('כלי וספר: הספר מגיב רק כשהוא החלונית הפעילה', (tester) async {
      final tool = ToolTab(toolId: 'builtin.calendar', title: 'לוח שנה');
      addTearDown(tool.dispose);
      final text = textTab('טקסט');

      await pumpSplit(tester, tool, text, active: tool);
      await pressAllTextShortcuts(tester);
      expect(textCounters(text), everyElement(0));

      await pumpSplit(tester, tool, text, active: text);
      await pressAllTextShortcuts(tester);
      expect(textCounters(text), everyElement(1));
    });

    testWidgets('חלונית פעילה שעדיין נטענת אינה מעבירה את הקיצור לשכנה', (
      tester,
    ) async {
      final loading = textTab('נטען', loading: true);
      final ready = textTab('מוכן');
      await pumpSplit(tester, loading, ready, active: loading);

      await press(tester, ctrlShift, LogicalKeyboardKey.keyL);
      await pressAllTextShortcuts(tester);

      expect((loading.bloc as _StubTextBookBloc).events, isEmpty);
      expect((ready.bloc as _StubTextBookBloc).events, isEmpty);
      expect(textCounters(ready), everyElement(0));
      expect(tester.takeException(), isNull);
    });

    testWidgets('קיצור דינמי פועל על החלונית הפעילה', (tester) async {
      const shortcut = DynamicShortcut(
        id: 'split-copy',
        key: 'ctrl+shift+j',
        kind: DynamicShortcutKind.copySelectionWith,
        change: DynamicDisplayChange(nikud: DynamicMarkChange.hide),
      );
      DynamicShortcutRegistry.instance.loadFromJson(
        jsonEncode([shortcut.toJson()]),
      );
      addTearDown(DynamicShortcutRegistry.instance.clear);
      final right = textTab('ימין');
      final left = textTab('שמאל');
      await pumpSplit(tester, right, left, active: left);

      await press(tester, ctrlShift, LogicalKeyboardKey.keyJ);

      expect(left.dynamicCopyRequestNotifier.value, isNotNull);
      expect(right.dynamicCopyRequestNotifier.value, isNull);
    });

    testWidgets('פקודת תוסף מופעלת רק כשחלונית ה-PDF פעילה', (tester) async {
      final key = ShortcutValidator.pluginShortcutKey('com.test.split', 'run');
      ShortcutValidator.registerPluginShortcuts({
        key: (
          pluginId: 'com.test.split',
          shortcutId: 'run',
          label: 'פקודה',
          defaultKey: 'ctrl+shift+j',
          command: 'run',
          contextMenuItemId: null,
        ),
      });
      addTearDown(() => ShortcutValidator.registerPluginShortcuts(const {}));
      final pdf = pdfTab();
      final text = textTab('טקסט');

      await pumpSplit(tester, text, pdf, active: pdf);
      expect(await press(tester, ctrlShift, LogicalKeyboardKey.keyJ), isTrue);

      await pumpSplit(tester, text, pdf, active: text);
      expect(await press(tester, ctrlShift, LogicalKeyboardKey.keyJ), isFalse);
    });

    for (final switchPane in [false, true]) {
      testWidgets(
        switchPane
            ? 'מפרשי PDF אינם נפתחים כשהחלונית הפעילה הוחלפה בזמן הטעינה'
            : 'מפרשי PDF נפתחים מהחלונית הפעילה',
        (tester) async {
          final category = library_models.Category(
            title: 'קטגוריה',
            description: '',
            shortDescription: '',
            order: 0,
            subCategories: [],
            books: [],
            parent: null,
          );
          final pdfBook = PdfBook(
            title: 'ספר PDF',
            path: '/x.pdf',
            category: category,
          );
          category.books.addAll([
            pdfBook,
            TextBook(title: 'ספר PDF', category: category),
          ]);
          final library = Completer<library_models.Library>();
          DataRepository.instance.library = library.future;
          final pdf = pdfTab(pdfBook);
          final text = textTab('טקסט');
          await pumpSplit(tester, text, pdf, active: pdf);

          await press(tester, ctrlShift, LogicalKeyboardKey.keyO);
          if (switchPane) {
            tabsBloc.emit(
              tabsBloc.state.copyWith(activePane: ActivePaneUpdate.set(text)),
            );
          }
          library.complete(library_models.Library(categories: [category]));
          await tester.pump();
          await tester.pump();

          if (switchPane) {
            expect(tabsBloc.events, isEmpty);
          } else {
            final event = tabsBloc.events.single as AddTab;
            expect(
              (event.tab as PdfCommentatorsTab).sourceTab.book,
              same(pdfBook),
            );
            event.tab.dispose();
          }
        },
      );
    }

    testWidgets('קיצורי כרטיסיות ממשיכים לפעול על הכרטיסייה כולה', (
      tester,
    ) async {
      final right = textTab('ימין');
      final left = textTab('שמאל');
      await pumpSplit(tester, right, left, active: left);

      await press(tester, const [
        LogicalKeyboardKey.controlLeft,
      ], LogicalKeyboardKey.tab);
      await press(tester, ctrlShift, LogicalKeyboardKey.tab);
      await press(tester, const [
        LogicalKeyboardKey.controlLeft,
      ], LogicalKeyboardKey.digit1);

      expect(tabsBloc.events, [
        isA<NavigateToNextTab>(),
        isA<NavigateToPreviousTab>(),
        isA<SetCurrentTab>(),
      ]);
    });
  });
}
