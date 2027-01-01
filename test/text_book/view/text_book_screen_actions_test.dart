import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:otzaria/text_book/repository/book_notes_repository.dart';
import 'package:otzaria/divine_names/repository/divine_names_repository.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:otzaria/core/windowing/app_window_controller.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/core/windowing/last_active_window.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:otzaria/core/windowing/window_fullscreen_top_bar.dart';
import 'package:otzaria/shortcuts/keyboard_shortcuts.dart';
import 'package:window_manager/window_manager.dart' show TitleBarStyle;
import 'package:otzaria/plugins/models/plugin_book_identity.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/services/context_menu_registry.dart';
import 'package:otzaria/plugins/services/plugin_runtime_dispatcher.dart';
import 'package:otzaria/plugins/services/plugin_webview_runtime.dart';
import 'package:otzaria/plugins/utils/plugin_context_menu_entries.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_state.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/messages/text_book_messages.dart';
import 'package:otzaria/core/messages/window_messages.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/services/parallel_editions_service.dart';
import 'package:otzaria/library/view/book_versions_dialog.dart';
import 'package:otzaria/models/book_version.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/personal_notes/personal_notes_system.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart'
    hide UpdateFontSize;
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/view/pane_drag_handle.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/utils/file/page_converter.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/view/toc_navigator_screen.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/book_versions_action.dart';
import 'package:otzaria/text_book/view/splited_view/splited_view_screen.dart';
import 'package:otzaria/text_book/view/commentary_pane/reader_commentary_pane.dart';
import 'package:otzaria/text_book/view/tabbed_commentary_panel.dart';
import 'package:otzaria/text_book/view/text_book_screen.dart';
import 'package:otzaria/widgets/misc/progressive_scrolling.dart';
import 'package:otzaria/widgets/navigation/panel_tab_header.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart'
    show isTextInputFocusNode;
import 'package:otzaria/tools/shamor_zachor/models/book_model.dart';
import 'package:otzaria/tools/shamor_zachor/models/progress_model.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_data_provider.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_progress_provider.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/tour/models/live_tip.dart';
import 'package:otzaria/tour/models/tour_steps.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:provider/provider.dart';
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:positioned_sliver_list/positioned_list.dart';
import 'package:otzaria/text_book/utils/reading_position.dart';
import 'package:otzaria/tzurat_hadaf/models/talmud_daf_ref.dart';

import '../../test_helpers/capture_file_saves.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FocusRepository focusRepository;
  late _FakeShamorZachorDataProvider shamorZachorDataProvider;
  late _FakeShamorZachorProgressProvider shamorZachorProgressProvider;
  late _TestBookmarkBloc bookmarkBloc;
  late PersonalNotesBloc personalNotesBloc;
  late TourCubit tourCubit;

  setUp(() async {
    await Settings.init(cacheProvider: _MemoryCacheProvider());
    DataRepository.instance.library = Future.value(
      Library(categories: const []),
    );
    focusRepository = FocusRepository()..resetForTesting();
    shamorZachorDataProvider = _FakeShamorZachorDataProvider();
    shamorZachorProgressProvider = _FakeShamorZachorProgressProvider();
    bookmarkBloc = _TestBookmarkBloc();
    personalNotesBloc = PersonalNotesBloc();
    tourCubit = TourCubit();
  });

  tearDown(() async {
    await bookmarkBloc.close();
    await personalNotesBloc.close();
    await tourCubit.close();
    focusRepository.resetForTesting();
  });

  testWidgets('מעבר לצורת הדף משמר מצב סגור ומנתב בקשות להערות (#4560)', (
    tester,
  ) async {
    final book = TextBook(title: 'ספר בדיקה');
    final bloc = _TestTextBookBloc(_loadedState(book, showSplitView: true));
    final tab = TextBookTab(
      book: book,
      index: 0,
      blocOverride: bloc,
      commentaryPaneOpen: true,
    );
    final tabsBloc = _TestTabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));
    final settingsBloc = _TestSettingsBloc(SettingsState.initial());
    final notesBloc = StubPersonalNotesBloc();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await bloc.close();
      await notesBloc.close();
      await tabsBloc.close();
      await settingsBloc.close();
      tab.dispose();
    });
    await _setSurfaceSize(tester, const Size(1200, 800));
    await _pumpTextBookScreen(
      tester,
      tab: tab,
      textBookBloc: bloc,
      tabsBloc: tabsBloc,
      settingsBloc: settingsBloc,
      focusRepository: focusRepository,
      shamorZachorDataProvider: shamorZachorDataProvider,
      shamorZachorProgressProvider: shamorZachorProgressProvider,
      bookmarkBloc: bookmarkBloc,
      personalNotesBloc: notesBloc,
      tourCubit: tourCubit,
      isInCombinedView: false,
    );
    await tester.pumpAndSettle();
    final reader = find.byType(SplitedViewScreen);
    final handle = find.descendant(
      of: reader,
      matching: find.byType(PanelOpenHandle),
    );
    final panel = find.byType(TabbedCommentaryPanel);
    await tester.tap(
      find.descendant(of: panel, matching: find.text('קישורים')),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<SplitedViewScreen>(reader).initialTabIndex,
      kLinksTabIndex,
    );
    tab.toggleCommentatorsPaneNotifier.value++;
    await tester.pumpAndSettle();
    expect(handle, findsOneWidget);
    expect(tab.commentaryPaneOpen, isFalse);

    bloc.emitStateForTest(
      (bloc.state as TextBookLoaded).copyWith(showPageShapeView: true),
    );
    await tester.pumpAndSettle();
    expect(reader, findsNothing);
    final pageShape = tester.state(
      find.byType(ReaderCommentaryPane),
    ) as PersonalNotesPanelVisibility;
    expect(pageShape.isPersonalNotesPanelOpen, isFalse);
    tab.requestPersonalNotesPane();
    await tester.pumpAndSettle();
    expect(pageShape.isPersonalNotesPanelOpen, isTrue);
    expect(tab.personalNotesPaneRequest.value, isFalse);
    expect(tab.commentaryPaneOpen, isFalse);

    bloc.emitStateForTest(
      (bloc.state as TextBookLoaded).copyWith(showPageShapeView: false),
    );
    await tester.pumpAndSettle();
    expect(handle, findsOneWidget);
    expect(tab.commentaryPaneOpen, isFalse);

    tab.toggleCommentatorsPaneNotifier.value++;
    await tester.pumpAndSettle();
    expect(handle, findsNothing);
    expect(
      tester.widget<TabbedCommentaryPanel>(panel).initialTabIndex,
      kLinksTabIndex,
    );

    // בקשה חדשה להערות גוברת על סגירה, גם כשהאינדקס זהה לבקשה הקודמת.
    for (var request = 0; request < 2; request++) {
      tab.toggleCommentatorsPaneNotifier.value++;
      await tester.pumpAndSettle();
      expect(handle, findsOneWidget);
      tab.requestPersonalNotesPane();
      await tester.pumpAndSettle();
      expect(handle, findsNothing);
      expect(
        tester.widget<TabbedCommentaryPanel>(panel).initialTabIndex,
        kNotesTabIndex,
      );
      expect(tab.commentaryPaneOpen, isTrue);
      expect(tab.personalNotesPaneRequest.value, isFalse);
    }
    expect(tester.takeException(), isNull);
  });

  group('חיצים בין קטעים בלי קטע נבחר (issue #8036)', () {
    Future<(_TestTextBookBloc, TextBookTab)> mount(
      WidgetTester tester, {
      int? selectedIndex,
      int index = 0,
      int length = 8,
    }) async {
      final book = TextBook(title: 'ספר חיצים');
      final bloc = _TestTextBookBloc(
        _loadedState(
          book,
          content: [for (var i = 0; i < length; i++) 'קטע $i'],
          selectedIndex: selectedIndex,
        ),
      );
      final tab = TextBookTab(book: book, index: index, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());
      final notesBloc = StubPersonalNotesBloc();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await bloc.close();
        await notesBloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });
      await _setSurfaceSize(tester, const Size(1200, 800));
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: notesBloc,
        tourCubit: tourCubit,
        isInCombinedView: false,
      );
      await tester.pumpAndSettle();
      bloc.receivedEvents.clear();
      return (bloc, tab);
    }

    List<int?> selections(_TestTextBookBloc bloc) => [
      for (final event in bloc.receivedEvents)
        if (event is UpdateSelectedIndex) event.index,
    ];

    testWidgets('הלחיצה הראשונה על "הקטע הבא" בוחרת את הקטע שבמיקום הקריאה', (
      tester,
    ) async {
      final (bloc, tab) = await mount(tester);

      tab.navNextSegmentNotifier.value++;
      await tester.pumpAndSettle();

      expect(selections(bloc), [0]);
    });

    testWidgets('גם הלחיצה הראשונה על "הקטע הקודם" בוחרת אותו', (tester) async {
      final (bloc, tab) = await mount(tester);

      tab.navPreviousSegmentNotifier.value++;
      await tester.pumpAndSettle();

      expect(selections(bloc), [0]);
    });

    for (final next in [true, false]) {
      testWidgets(
        'ספר שנפתח באמצעו: ${next ? '"הבא"' : '"הקודם"'} בוחר את הקטע '
        'שבמיקום הקריאה ולא את השכן שלו',
        (tester) async {
          final (bloc, tab) = await mount(tester, index: 50, length: 200);
          expect(tab.index, 50);

          (next ? tab.navNextSegmentNotifier : tab.navPreviousSegmentNotifier)
              .value++;
          await tester.pumpAndSettle();

          expect(selections(bloc), [50]);
          expect(tab.index, 50);
        },
      );
    }

    for (final activeWindow in [true, false]) {
      testWidgets(
        activeWindow
            ? 'ספר שנפתח בהמתנה לציוני המפרשים: אחרי ההמתנה החיצים באזור הקריאה בוחרים קטע'
            : 'סיום ההמתנה לציוני המפרשים בחלון רקע אינו מחזיר אליו פוקוס',
        (tester) async {
          final windowKeys = AppWindowKeys.current;
          addTearDown(AppWindowKeys.resetForTest);
          final book = TextBook(title: 'ספר חיצים');
          final shown = _loadedState(
            book,
            content: [for (var i = 0; i < 8; i++) 'קטע $i'],
            selectedIndex: null,
          );
          // כך נפתח ספר שיש בו ציוני מפרשים: הטקסט מוסתר עד שהקישורים נטענים
          // (InitialLinksCover, issue #6610), ובקשות הפוקוס של הפתיחה נדחות.
          final bloc = _TestTextBookBloc(
            shown.copyWith(awaitingInitialLinks: true),
          );
          final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
          final tabsBloc = _TestTabsBloc(
            TabsState(tabs: [tab], currentTabIndex: 0),
          );
          final settingsBloc = _TestSettingsBloc(SettingsState.initial());
          final notesBloc = StubPersonalNotesBloc();
          addTearDown(() async {
            await tester.pumpWidget(const SizedBox.shrink());
            await bloc.close();
            await notesBloc.close();
            await tabsBloc.close();
            await settingsBloc.close();
            tab.dispose();
          });
          await _setSurfaceSize(tester, const Size(1200, 800));
          await _pumpTextBookScreen(
            tester,
            tab: tab,
            textBookBloc: bloc,
            tabsBloc: tabsBloc,
            settingsBloc: settingsBloc,
            focusRepository: focusRepository,
            shamorZachorDataProvider: shamorZachorDataProvider,
            shamorZachorProgressProvider: shamorZachorProgressProvider,
            bookmarkBloc: bookmarkBloc,
            personalNotesBloc: notesBloc,
            tourCubit: tourCubit,
            isInCombinedView: false,
            windowKeys: windowKeys,
          );
          // מחוון הטעינה מסתובב, ולכן אין pumpAndSettle בזמן ההמתנה.
          for (var i = 0; i < 5; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(find.text('טוען את הספר'), findsOneWidget);
          // מסך הבית מחזיר את הפוקוס לספר אחרי המעבר למסך העיון.
          focusRepository.requestBookContentFocus();
          await tester.pump();

          final reader = tester.widget<ProgressiveScroll>(
            find.byType(ProgressiveScroll),
          );
          final parkedFocus = FocusManager.instance.primaryFocus;
          expect(reader.focusNode!.ancestors, contains(parkedFocus));
          expect(reader.focusNode!.hasFocus, isFalse);

          if (!activeWindow) {
            final otherWindow = AppWindowKeys(
              id: const AppWindowId('anchor-other'),
            );
            AppWindowKeys.register(otherWindow);
            AppWindowKeys.activateWindow(otherWindow.id);
          }

          bloc.emitStateForTest(shown);
          await tester.pumpAndSettle();
          expect(find.text('טוען את הספר'), findsNothing);

          if (!activeWindow) {
            expect(reader.focusNode!.hasFocus, isFalse);
            expect(FocusManager.instance.primaryFocus, same(parkedFocus));
            return;
          }
          expect(
            reader.focusNode!.hasFocus,
            isTrue,
            reason: 'הפוקוס נשאר על המסך העוטף, והחיצים אינם מגיעים לקורא',
          );
          bloc.receivedEvents.clear();
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
          await tester.pumpAndSettle();
          expect(selections(bloc), [0]);
        },
      );
    }

    testWidgets('קטע נבחר על המסך — ממשיכים ממנו כמו קודם', (tester) async {
      final (bloc, tab) = await mount(tester, selectedIndex: 0);

      tab.navNextSegmentNotifier.value++;
      await tester.pumpAndSettle();

      expect(selections(bloc), [1]);
    });
  });

  testWidgets('צומת המיקוד של הגדרות הטורים נשמר כשקדימה מופיע ונעלם', (
    tester,
  ) async {
    final book = TextBook(title: 'ביצה');
    final bloc = _TestTextBookBloc(
      _loadedState(book).copyWith(showPageShapeView: true),
    );
    final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
    final tabsBloc = _TestTabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));
    final settingsBloc = _TestSettingsBloc(SettingsState.initial());
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await bloc.close();
      await tabsBloc.close();
      await settingsBloc.close();
      tab.dispose();
    });
    await _setSurfaceSize(tester, const Size(1200, 800));
    await _pumpTextBookScreen(
      tester,
      tab: tab,
      textBookBloc: bloc,
      tabsBloc: tabsBloc,
      settingsBloc: settingsBloc,
      focusRepository: focusRepository,
      shamorZachorDataProvider: shamorZachorDataProvider,
      shamorZachorProgressProvider: shamorZachorProgressProvider,
      bookmarkBloc: bookmarkBloc,
      personalNotesBloc: personalNotesBloc,
      tourCubit: tourCubit,
      isInCombinedView: true,
      textDirection: TextDirection.rtl,
      withPaneDragHandle: true,
      textScaler: TextScaler.linear(1.3),
    );
    await tester.pumpAndSettle();
    final settings = find.byTooltip('הגדרות תצוגת טורים').hitTestable();
    final icon = find.descendant(of: settings, matching: find.byType(Icon));
    final node = Focus.of(tester.element(icon));
    node.requestFocus();
    await tester.pump();
    expect(node.hasPrimaryFocus, isTrue);
    tab.lines.restoreHistory({
      'back': [],
      'forward': [const ReadingAnchor(line: 2).toJson()],
    });
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('reader-forward-location')).hitTestable(),
      findsOneWidget,
    );
    expect(Focus.of(tester.element(icon)), same(node));
    expect(node.canRequestFocus, isTrue);
    tab.lines.restoreHistory({'back': [], 'forward': []});
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(icon)), same(node));
    expect(node.canRequestFocus, isTrue);
  });

  for (final (size, seed, brightness) in [
    (const Size(210, 800), AppSeedColors.defaultLight, Brightness.light),
    (const Size(300, 800), AppSeedColors.defaultLight, Brightness.light),
    (const Size(320, 800), AppSeedColors.defaultLight, Brightness.light),
    (const Size(360, 800), AppSeedColors.defaultLight, Brightness.dark),
    (const Size(1200, 800), AppSeedColors.white, Brightness.light),
  ]) {
    testWidgets('קדימה זמין בחלונית RTL ברוחב ${size.width}', (tester) async {
      final book = TextBook(title: 'ביצה');
      final bloc = _TestTextBookBloc(
        _loadedState(book, content: List.generate(150, (i) => 'שורה $i')),
      );
      final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });
      await _setSurfaceSize(tester, size);
      tab.lines.reportExternalLine(0);
      await tab.lines.jumpToLine(60);
      await tab.lines.goBack();
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: true,
        textDirection: TextDirection.rtl,
        withPaneDragHandle: true,
        textScaler: TextScaler.linear(1.3),
        theme: AppThemeData.light(
          AppThemeData.createColorScheme(seed, brightness),
          compactMenuMode: false,
          variant: AppThemeVariant.ofSeed(seed),
        ),
      );
      expect(tester.takeException(), isNull);
      final toolbarForward = find.byKey(
        const ValueKey('reader-forward-location'),
      );
      // #7665: "קדימה" צמוד ל"חזרה" בצד ההתחלה, ולא בין פעולות הסיום — גם
      // בחלונית צרה, שבה פעולות הסיום עוברות ל"עוד".
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('responsive_actions')),
          matching: toolbarForward,
        ),
        findsNothing,
      );
      // אין מקום ליד "חזרה" (חלונית צרה מאוד): "קדימה" ב"עוד", כמו קודם.
      if (toolbarForward.hitTestable().evaluate().isEmpty) {
        await tester.tap(find.byTooltip('עוד פעולות').hitTestable().first);
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('מעבר קדימה').last);
      } else {
        final back = tester.getRect(
          find.byKey(const ValueKey('reader-back-location')),
        );
        final forward = tester.getRect(toolbarForward);
        expect(back.left - forward.right, inInclusiveRange(0, 12));
        await tester.tap(toolbarForward.hitTestable());
      }
      await tester.pumpAndSettle();
      expect(tab.lines.captureAnchor()?.line, 60);
      expect(tab.lines.history.value.forward, isNull);
      expect(tester.takeException(), isNull);
    });
  }

  for (final contextMenu in [false, true]) {
    testWidgets(
      contextMenu
          ? 'קיצור תפריט הקשר בטקסט נמסר למופע התוסף בחלון המקור'
          : 'קיצור פקודת טקסט נמסר למופע התוסף בחלון המקור',
      (tester) async {
        const pluginId = 'text.shortcut.window';
        final dispatcher = PluginRuntimeDispatcher.instance;
        final controllerA = _PluginController();
        final controllerB = _PluginController();
        final keysA = AppWindowKeys(id: const AppWindowId('shortcut-a'));
        final keysB = AppWindowKeys(id: const AppWindowId('shortcut-b'));
        AppWindowKeys.register(keysA);
        AppWindowKeys.register(keysB);
        AppWindowKeys.activateWindow(keysB.id);
        dispatcher.repositoryForTesting = _PluginRepository();
        dispatcher.registerController(
          pluginId,
          controllerA,
          instanceId: 'a',
          viewId: -1,
        );
        dispatcher.registerController(
          pluginId,
          controllerB,
          instanceId: 'b',
          viewId: tester.view.viewId,
        );
        dispatcher.setVisiblePluginInstances({
          (pluginId: pluginId, instanceId: 'a'),
        }, viewId: -1);
        dispatcher.setVisiblePluginInstances({
          (pluginId: pluginId, instanceId: 'b'),
        }, viewId: tester.view.viewId);
        if (contextMenu) {
          ContextMenuRegistry.instance.registerPayload(pluginId, {
            'id': 'window-item',
            'title': 'פעולה בחלון',
          }, instanceId: 'a');
          ContextMenuRegistry.instance.registerPayload(pluginId, {
            'id': 'window-item',
            'title': 'פעולה בחלון',
          }, instanceId: 'b');
        }
        ShortcutValidator.registerPluginShortcuts({
          'key-shortcut-plugin-window-command': (
            pluginId: pluginId,
            shortcutId: 'window-command',
            label: 'פקודה בחלון',
            defaultKey: 'ctrl+shift+f12',
            command: contextMenu ? null : 'window-command',
            contextMenuItemId: contextMenu ? 'window-item' : null,
          ),
        });
        final book = TextBook(title: 'ספר בחלון ב');
        final bloc = _TestTextBookBloc(_loadedState(book));
        final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
        final tabsBloc = _TestTabsBloc(
          TabsState(tabs: [tab], currentTabIndex: 0),
        );
        final settingsBloc = _TestSettingsBloc(SettingsState.initial());
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await bloc.close();
          await tabsBloc.close();
          await settingsBloc.close();
          tab.dispose();
          ShortcutValidator.registerPluginShortcuts({});
          ContextMenuRegistry.instance.removeAll(pluginId);
          dispatcher.unregisterController(pluginId, instanceId: 'a');
          dispatcher.unregisterController(pluginId, instanceId: 'b');
          dispatcher.resetVisibilityForTesting();
          dispatcher.repositoryForTesting = PluginRegistryRepository();
          dispatcher.invalidatePlugin(pluginId);
          AppWindowKeys.resetForTest();
        });
        await _setSurfaceSize(tester, const Size(1600, 900));
        await _pumpTextBookScreen(
          tester,
          tab: tab,
          textBookBloc: bloc,
          tabsBloc: tabsBloc,
          settingsBloc: settingsBloc,
          focusRepository: focusRepository,
          shamorZachorDataProvider: shamorZachorDataProvider,
          shamorZachorProgressProvider: shamorZachorProgressProvider,
          bookmarkBloc: bookmarkBloc,
          personalNotesBloc: personalNotesBloc,
          tourCubit: tourCubit,
          isInCombinedView: false,
          windowKeys: keysB,
        );
        if (contextMenu) {
          tester
              .widget<SplitedViewScreen>(find.byType(SplitedViewScreen))
              .onSelectedTextChanged!('שורה א', 0, 0);
        }
        final modifier = Platform.isMacOS
            ? LogicalKeyboardKey.metaLeft
            : LogicalKeyboardKey.controlLeft;
        await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.f12);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyUpEvent(modifier);
        await tester.pumpAndSettle();
        final topic = contextMenu ? 'contextMenu.itemClicked' : 'app.command';
        expect(
          controllerA.events.where((event) => event.contains(topic)),
          isEmpty,
        );
        expect(
          controllerB.events.where(
            (event) =>
                event.contains(topic) &&
                event.contains(contextMenu ? 'window-item' : 'window-command'),
          ),
          hasLength(1),
        );
        if (contextMenu) {
          expect(
            controllerA.events.where(
              (event) => event.contains('reader.context_menu_item_clicked'),
            ),
            isEmpty,
          );
          expect(
            controllerB.events.where(
              (event) => event.contains('reader.context_menu_item_clicked'),
            ),
            hasLength(1),
          );
        }
      },
    );
  }

  testWidgets('קיצור תפריט הקשר משתמש במסנן ובפעולה של הרישום המוצג', (
    tester,
  ) async {
    const pluginId = 'text.shortcut.book-filters';
    final registry = ContextMenuRegistry.instance;
    final dispatcher = PluginRuntimeDispatcher.instance;
    final controller = _PluginController();
    final keys = AppWindowKeys(id: const AppWindowId('shortcut-filters'));
    AppWindowKeys.register(keys);
    AppWindowKeys.activateWindow(keys.id);
    dispatcher.repositoryForTesting = _PluginRepository();
    dispatcher.registerController(
      pluginId,
      controller,
      instanceId: 'live',
      viewId: tester.view.viewId,
    );
    dispatcher.setVisiblePluginInstances({
      (pluginId: pluginId, instanceId: 'live'),
    }, viewId: tester.view.viewId);
    ShortcutValidator.registerPluginShortcuts({
      'key-shortcut-plugin-book-filters': (
        pluginId: pluginId,
        shortcutId: 'book-filters',
        label: 'פעולה מסוננת',
        defaultKey: 'ctrl+shift+f12',
        command: null,
        contextMenuItemId: 'act',
      ),
    });
    final book = TextBook(title: 'ספר אישי', source: BookSource.user);
    final bloc = _TestTextBookBloc(_loadedState(book));
    final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
    final tabsBloc = _TestTabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));
    final settingsBloc = _TestSettingsBloc(SettingsState.initial());
    addTearDown(() async {
      UiSnack.hide(window: keys);
      await tester.pumpWidget(const SizedBox.shrink());
      await bloc.close();
      await tabsBloc.close();
      await settingsBloc.close();
      tab.dispose();
      ShortcutValidator.registerPluginShortcuts({});
      registry.removeAll(pluginId);
      dispatcher.unregisterController(pluginId, instanceId: 'live');
      dispatcher.resetVisibilityForTesting();
      dispatcher.repositoryForTesting = PluginRegistryRepository();
      dispatcher.invalidatePlugin(pluginId);
      AppWindowKeys.resetForTest();
    });
    await _setSurfaceSize(tester, const Size(1600, 900));
    await _pumpTextBookScreen(
      tester,
      tab: tab,
      textBookBloc: bloc,
      tabsBloc: tabsBloc,
      settingsBloc: settingsBloc,
      focusRepository: focusRepository,
      shamorZachorDataProvider: shamorZachorDataProvider,
      shamorZachorProgressProvider: shamorZachorProgressProvider,
      bookmarkBloc: bookmarkBloc,
      personalNotesBloc: personalNotesBloc,
      tourCubit: tourCubit,
      isInCombinedView: false,
      windowKeys: keys,
    );
    tester
        .widget<SplitedViewScreen>(find.byType(SplitedViewScreen))
        .onSelectedTextChanged!('שורה א', 0, 0);

    Future<void> checkShortcut({String? expectedParam}) async {
      final entries = buildPluginContextMenuEntries(
        records: registry.getAll(),
        selection: {
          ...PluginBookIdentity.toJsonWithUid(tab.book),
          'text': 'שורה א',
        },
      );
      expect(entries, hasLength(expectedParam == null ? 0 : 1));
      controller.events.clear();
      final modifier = Platform.isMacOS
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.f12);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(modifier);
      await tester.pumpAndSettle();
      final clicks = controller.events.where(
        (event) => event.contains('contextMenu.itemClicked'),
      );
      expect(clicks, hasLength(expectedParam == null ? 0 : 1));
      if (expectedParam != null) {
        expect(clicks.single, contains('"param":"$expectedParam"'));
      }
      UiSnack.hide(window: keys);
      await tester.pumpAndSettle();
    }

    for (final (field, restricted) in [
      ('bookTypes', ['docx']),
      ('bookSources', ['library']),
      ('bookUids', ['id:404']),
      ('bookCategories', ['/קטגוריה אחרת']),
    ]) {
      registry.removeAll(pluginId);
      for (final instanceId in ['plugin', 'live']) {
        registry.registerPayload(pluginId, {
          'id': 'menu',
          'type': 'submenu',
          'title': 'פעולות',
          field: restricted,
          'children': [
            {'id': 'act', 'title': 'פעולה', 'param': instanceId},
          ],
        }, instanceId: instanceId);
      }
      registry.update(pluginId, 'menu', {field: []}, instanceId: 'live');
      await checkShortcut(expectedParam: 'live');

      registry.update(pluginId, 'menu', {field: []});
      registry.update(pluginId, 'menu', {
        field: restricted,
      }, instanceId: 'live');
      await checkShortcut();

      const hidden = {
        'when': {
          'storage': {'key': 'not-set', 'exists': true},
        },
      };
      registry.update(pluginId, 'menu', hidden, instanceId: 'live');
      await checkShortcut(expectedParam: 'plugin');
      registry.update(pluginId, 'menu', hidden);
      await checkShortcut();
    }
  });

  testWidgets('קיצור תפריט הקשר מגביל בחירה בספר מוגן כמו התפריט', (
    tester,
  ) async {
    const pluginId = 'text.shortcut.protected';
    final registry = ContextMenuRegistry.instance;
    final dispatcher = PluginRuntimeDispatcher.instance;
    final controller = _PluginController();
    final keys = AppWindowKeys(id: const AppWindowId('shortcut-protected'));
    AppWindowKeys.register(keys);
    AppWindowKeys.activateWindow(keys.id);
    dispatcher.repositoryForTesting = _PluginRepository();
    dispatcher.registerController(
      pluginId,
      controller,
      instanceId: 'live',
      viewId: tester.view.viewId,
    );
    dispatcher.setVisiblePluginInstances({
      (pluginId: pluginId, instanceId: 'live'),
    }, viewId: tester.view.viewId);
    ShortcutValidator.registerPluginShortcuts({
      'key-shortcut-plugin-protected': (
        pluginId: pluginId,
        shortcutId: 'protected',
        label: 'פעולה',
        defaultKey: 'ctrl+shift+f12',
        command: null,
        contextMenuItemId: 'act',
      ),
    });
    registry.registerPayload(pluginId, {
      'id': 'act',
      'title': 'פעולה',
    }, instanceId: 'live');
    final lines = List.generate(60, (i) => 'שורה ${i + 100}');
    final book = TextBook(title: 'ספר מוגן');
    final bloc = _ExportTextBookBloc(
      _loadedState(
        book,
        content: lines,
        protection: const BookProtection(level: 1),
      ),
      content: lines.join('\n'),
    );
    final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
    final tabsBloc = _TestTabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));
    final settingsBloc = _TestSettingsBloc(SettingsState.initial());
    addTearDown(() async {
      UiSnack.hide(window: keys);
      await tester.pumpWidget(const SizedBox.shrink());
      await bloc.close();
      await tabsBloc.close();
      await settingsBloc.close();
      tab.dispose();
      ShortcutValidator.registerPluginShortcuts({});
      registry.removeAll(pluginId);
      dispatcher.unregisterController(pluginId, instanceId: 'live');
      dispatcher.resetVisibilityForTesting();
      dispatcher.repositoryForTesting = PluginRegistryRepository();
      dispatcher.invalidatePlugin(pluginId);
      AppWindowKeys.resetForTest();
    });
    await _setSurfaceSize(tester, const Size(1600, 900));
    await _pumpTextBookScreen(
      tester,
      tab: tab,
      textBookBloc: bloc,
      tabsBloc: tabsBloc,
      settingsBloc: settingsBloc,
      focusRepository: focusRepository,
      shamorZachorDataProvider: shamorZachorDataProvider,
      shamorZachorProgressProvider: shamorZachorProgressProvider,
      bookmarkBloc: bookmarkBloc,
      personalNotesBloc: personalNotesBloc,
      tourCubit: tourCubit,
      isInCombinedView: false,
      windowKeys: keys,
    );
    tester
        .widget<SplitedViewScreen>(find.byType(SplitedViewScreen))
        .onSelectedTextChanged!(lines.join('\n'), 0, 0);
    final modifier = Platform.isMacOS
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f12);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(modifier);
    // פיצול התוכן לשורות ומסירת האירוע רצים מחוץ לשעון הבדיקה.
    // שני אירועי הלחיצה נושאים את אותה בחירה.
    bool isClick(String e) =>
        e.contains('contextMenu.itemClicked') ||
        e.contains('reader.context_menu_item_clicked');
    bool clicked() => controller.events.any(isClick);
    for (var i = 0; i < 50 && !clicked(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 500));
    }
    final click = controller.events.firstWhere(isClick);
    expect(click, contains('שורה 139'));
    expect(click, isNot(contains('שורה 140')));
    expect(click, isNot(contains('שורה 159')));
  });

  group('TextBookViewerBloc actions', () {
    testWidgets('שמור וזכור מסמן רק את ההלכה הפתוחה ומציג את הנתיב המלא', (
      tester,
    ) async {
      final book = _TrackedBook();
      final details = book.details;
      shamorZachorDataProvider.bookDetails = details;
      final bloc = _TestTextBookBloc(
        _loadedState(
          book,
          content: List.generate(15, (index) => 'שורת לימוד $index'),
        ),
      );
      final tab = TextBookTab(book: book, index: 9, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());
      final keys = AppWindowKeys(id: const AppWindowId('shamor-3369'));
      AppWindowKeys.register(keys);
      AppWindowKeys.activateWindow(keys.id);
      addTearDown(() async {
        UiSnack.hide(window: keys);
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
        AppWindowKeys.resetForTest();
      });
      await _setSurfaceSize(tester, const Size(1600, 900));
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: false,
        textDirection: TextDirection.rtl,
        windowKeys: keys,
      );
      Future<void> markCurrentSection() async {
        await tester.tap(find.byIcon(FluentIcons.more_vertical_24_regular));
        await tester.pumpAndSettle();
        await tester.tap(find.text('סמן קטע פתוח כנלמד בשמור וזכור'));
        await tester.pumpAndSettle();
      }

      for (final (line, itemIndex, path) in [
        (9, 3, 'ירושלמי יבמות, פרק י, הלכה ג'),
        (8, 3, 'ירושלמי יבמות, פרק י, הלכה ג'),
        (10, 3, 'ירושלמי יבמות, פרק י, הלכה ג'),
        (3, 1, 'ירושלמי יבמות, פרק ט, הלכה ג'),
        (12, 4, 'ירושלמי יבמות, פרק יא, הלכה א'),
      ]) {
        shamorZachorProgressProvider.markedItems.clear();
        tab.lines.reportExternalLine(line);
        expect(tab.index, line);
        await markCurrentSection();
        expect(shamorZachorProgressProvider.markedItems.keys, [
          (book.id!, itemIndex),
        ]);
        expect(
          shamorZachorProgressProvider.markedItems.values.single.toJson(),
          {'learn': true},
        );
        expect(
          find.text(TextBookMessages.chapterMarked(path, 'נלמד')),
          findsOneWidget,
        );
        UiSnack.hide(window: keys);
        await tester.pumpAndSettle();
      }

      // כותרת האב נמצאת לפני ההלכה הראשונה ואינה יחידת לימוד בעצמה.
      shamorZachorProgressProvider.markedItems.clear();
      tab.lines.reportExternalLine(11);
      await markCurrentSection();
      expect(shamorZachorProgressProvider.markedItems, isEmpty);
      expect(find.textContaining('לא נמצא בשמור וזכור'), findsOneWidget);
      UiSnack.hide(window: keys);
      await tester.pumpAndSettle();

      tab.lines.reportExternalLine(9);
      for (var mark = 0; mark < 5; mark++) {
        await markCurrentSection();
      }
      expect(shamorZachorProgressProvider.markedItems.keys, [(book.id!, 3)]);
      expect(shamorZachorProgressProvider.markedItems.values.single.toJson(), {
        'learn': true,
        'review1': true,
        'review2': true,
        'review3': true,
      });
      expect(
        find.text(
          TextBookMessages.noFreeSlotInChapter('ירושלמי יבמות, פרק י, הלכה ג'),
        ),
        findsOneWidget,
      );
      UiSnack.hide(window: keys);
      await tester.pumpAndSettle();
    });
    testWidgets(
      'next TOC toolbar command preserves the source line for an external reader',
      (tester) async {
        final book = TextBook(title: 'ספר בדיקה');
        final loaded = _loadedState(book).copyWith(
          continuousReadingMode: true,
          content: const ['שורה א', 'שורה ב', 'שורה ג'],
          tableOfContents: [TocEntry(text: 'פרק ב', index: 2, level: 1)],
        );
        final bloc = _TestTextBookBloc(loaded);
        final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
        final tabsBloc = _TestTabsBloc(
          TabsState(tabs: [tab], currentTabIndex: 0),
        );
        final settingsBloc = _TestSettingsBloc(SettingsState.initial());
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await bloc.close();
          await tabsBloc.close();
          await settingsBloc.close();
          tab.dispose();
        });
        await _setSurfaceSize(tester, const Size(1600, 900));
        await _pumpTextBookScreen(
          tester,
          tab: tab,
          textBookBloc: bloc,
          tabsBloc: tabsBloc,
          settingsBloc: settingsBloc,
          focusRepository: focusRepository,
          shamorZachorDataProvider: shamorZachorDataProvider,
          shamorZachorProgressProvider: shamorZachorProgressProvider,
          bookmarkBloc: bookmarkBloc,
          personalNotesBloc: personalNotesBloc,
          tourCubit: tourCubit,
          isInCombinedView: false,
        );
        final targets = <int>[];
        tab.lines.externalNavigator = (line) async => targets.add(line);
        await tester.tap(find.byTooltip('הדף/פרק הבא'));
        await tester.pump();
        expect(targets, [2]);
      },
    );

    testWidgets('כפתורי הזום מציגים את הקיצור שהמשתמש הגדיר', (tester) async {
      await Settings.setValue<String>(
        ShortcutValidator.zoomInKey,
        'ctrl+shift+k',
      );
      // A cleared shortcut leaves the label alone.
      await Settings.setValue<String>(ShortcutValidator.zoomOutKey, '');
      final book = TextBook(title: 'ספר בדיקה');
      final bloc = _TestTextBookBloc(_loadedState(book));
      final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });

      await _setSurfaceSize(tester, const Size(1600, 900));
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: false,
      );

      final zoomIn =
          'הגדל את גודל הטקסט '
          '(${ShortcutHelper.formatShortcutForDisplay('ctrl+shift+k')})';
      expect(find.byTooltip(zoomIn), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Tooltip &&
              (widget.message ?? '').startsWith('הקטן את גודל הטקסט ('),
        ),
        findsNothing,
      );
      expect(find.byTooltip('הקטן את גודל הטקסט'), findsWidgets);
    });

    testWidgets('במצב רגיל ה-overflow כולל איפוס, ייצוא והדפסה', (
      tester,
    ) async {
      final book = TextBook(title: 'ספר בדיקה');
      final bloc = _TestTextBookBloc(
        _loadedState(book, content: const ['בְּרֵאשִׁית', 'שורה ב']),
      );
      final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(
        SettingsState.initial().copyWith(enablePerBookSettings: true),
      );

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });

      await _setSurfaceSize(tester, const Size(1600, 900));
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: false,
      );

      expect(find.byType(NavPanelToggleButton), findsOneWidget);
      expect(find.byIcon(OtzariaIcons.alef_delete_24_filled), findsOneWidget);

      final overflowButton = find.byIcon(FluentIcons.more_vertical_24_regular);
      expect(overflowButton, findsOneWidget);
      await tester.tap(overflowButton);
      await tester.pumpAndSettle();

      expect(find.text('אפס הגדרות ספר זה'), findsOneWidget);
      expect(find.text('ייצוא הספר'), findsOneWidget);
      expect(find.text('הדפסה'), findsOneWidget);
      expect(find.text('אודות הספר'), findsOneWidget);
      // ספר בלי מהדורות במאגר — אין מה להציע
      expect(find.text('הצג נוסחאות נוספות'), findsNothing);
    });

    testWidgets('ספר בלי ניקוד — כפתור הניקוד אינו מוצג (issue #7105)', (
      tester,
    ) async {
      final book = TextBook(title: 'ספר בדיקה');
      final bloc = _TestTextBookBloc(_loadedState(book));
      final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(
        SettingsState.initial().copyWith(enablePerBookSettings: true),
      );

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });

      await _setSurfaceSize(tester, const Size(1600, 900));
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: false,
      );

      expect(find.byType(NavPanelToggleButton), findsOneWidget);
      expect(find.byIcon(OtzariaIcons.alef_delete_24_filled), findsNothing);
      expect(find.byIcon(OtzariaIcons.alef_niqqud_24_filled), findsNothing);
    });

    testWidgets('ספר עם הגבלת מו"ל — פריט הייצוא נעדר', (tester) async {
      final book = TextBook(title: 'שמירת שבת כהלכתה - א');
      final bloc = _TestTextBookBloc(
        _loadedState(book, protection: const BookProtection(level: 1)),
      );
      final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });

      await _setSurfaceSize(tester, const Size(1600, 900));
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: false,
      );

      await tester.tap(find.byIcon(FluentIcons.more_vertical_24_regular));
      await tester.pumpAndSettle();

      expect(find.text('ייצוא הספר'), findsNothing);
      expect(find.text('הדפסה'), findsOneWidget);
    });

    testWidgets('ייצוא הספר כטקסט מחיל את פרופיל הייצוא כמו התצוגה', (
      tester,
    ) async {
      final picker = _CapturingFilePicker();
      captureFileSaves(picker, (bytes) => picker.bytes = bytes);
      // איתור הספק האמיתי מאתחל את הספרייה מהדיסק, ותחת FakeAsync הוא נתקע.
      Future<bool> notFromDb(
        String title, {
        int? categoryId,
        String? fileType,
      }) => Future.value(false);
      DivineNamesRepository.instance
        ..clear()
        ..debugIsDatabaseBook = notFromDb;
      BookNotesRepository.instance
        ..clear()
        ..debugIsDatabaseBook = notFromDb;
      addTearDown(() {
        DivineNamesRepository.instance
          ..debugIsDatabaseBook = null
          ..clear();
        BookNotesRepository.instance
          ..debugIsDatabaseBook = null
          ..clear();
      });

      const verse =
          'בְּרֵאשִׁ֖ית, בָּרָ֣א אֱלֹהִ֑ים אֵ֥ת הַשָּׁמַ֖יִם וְאֵ֥ת הָאָֽרֶץ׃';
      const patch = TextDisplayPatch(
        nikud: MarkVisibility.hide,
        teamim: TeamimVisibility.show,
        punctuation: MarkVisibility.hide,
      );
      final policy = TextDisplayPolicy.empty.merged(
        TextDisplayBookClass.general,
        const TextDisplaySlot(
          target: TextTarget.body,
          view: TextView.regular,
          channel: TextChannel.export,
        ),
        patch,
      );
      final book = TextBook(title: 'ספר בדיקה');
      final state = _loadedState(book).copyWith(displayPolicy: policy);
      final bloc = _ExportTextBookBloc(state, content: verse);
      final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });

      await _setSurfaceSize(tester, const Size(1600, 900));
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: false,
      );

      await tester.tap(find.byIcon(FluentIcons.more_vertical_24_regular));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ייצוא הספר'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('טקסט'));
      // הייצוא רץ ב-compute, ולכן ממתינים לו בזמן אמת.
      for (var i = 0; i < 300 && picker.bytes == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }

      expect(picker.bytes, isNotNull, reason: 'לא נוצר קובץ');
      final exportProfile = state.displayProfile(
        target: TextTarget.body,
        channel: TextChannel.export,
      );
      final exported = utf8.decode(picker.bytes!);
      expect(exported, applyTextDisplayProfile(verse, exportProfile));
      expect(exported, contains('ֽ'), reason: 'המתג נמחק');
      expect(exported, isNot(contains(',')), reason: 'הפיסוק לא הוסר');
    });

    testWidgets('שינוי ערוץ ההעתקה בהגדרות מגיע לספר שכבר פתוח (issue #2377)', (
      tester,
    ) async {
      final book = TextBook(title: 'ספר בדיקה');
      final bloc = _TestTextBookBloc(_loadedState(book));
      final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });
      await _setSurfaceSize(tester, const Size(1600, 900));
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: false,
      );
      bloc.receivedEvents.clear();

      // הגדרה אחרת ומדיניות שווה-ערך (מופע חדש) — בלי טעינה מחדש
      final settings = settingsBloc.state;
      settingsBloc.emitStateForTest(
        settings.copyWith(
          sidebarWidth: 350,
          textDisplayPolicy: TextDisplayPolicy.fromJson(
            settings.textDisplayPolicy.toJson(),
          ),
        ),
      );
      await tester.pump();
      expect(bloc.receivedEvents.whereType<LoadContent>(), isEmpty);

      settingsBloc.emitStateForTest(
        settings.copyWith(
          textDisplayPolicy: settings.textDisplayPolicy.merged(
            TextDisplayBookClass.general,
            const TextDisplaySlot(
              target: TextTarget.body,
              view: TextView.regular,
              channel: TextChannel.copy,
            ),
            const TextDisplayPatch(anchorMarkers: MarkVisibility.hide),
          ),
        ),
      );
      await tester.pump();

      expect(bloc.receivedEvents.whereType<LoadContent>(), hasLength(1));
    });

    testWidgets(
      'שינוי מדיניות בזמן טעינת ספר מרענן רק אם הספר נטען עם המדיניות הישנה',
      (tester) async {
        final book = TextBook(title: 'ספר בדיקה');
        final bloc = _TestTextBookBloc(_loadedState(book));
        final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
        final tabsBloc = _TestTabsBloc(
          TabsState(tabs: [tab], currentTabIndex: 0),
        );
        final settingsBloc = _TestSettingsBloc(SettingsState.initial());
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await bloc.close();
          await tabsBloc.close();
          await settingsBloc.close();
          tab.dispose();
        });
        await _setSurfaceSize(tester, const Size(1600, 900));
        await _pumpTextBookScreen(
          tester,
          tab: tab,
          textBookBloc: bloc,
          tabsBloc: tabsBloc,
          settingsBloc: settingsBloc,
          focusRepository: focusRepository,
          shamorZachorDataProvider: shamorZachorDataProvider,
          shamorZachorProgressProvider: shamorZachorProgressProvider,
          bookmarkBloc: bookmarkBloc,
          personalNotesBloc: personalNotesBloc,
          tourCubit: tourCubit,
          isInCombinedView: false,
        );
        bloc.receivedEvents.clear();

        final oldSettings = settingsBloc.state;
        final newSettings = oldSettings.copyWith(
          textDisplayPolicy: oldSettings.textDisplayPolicy.merged(
            TextDisplayBookClass.general,
            const TextDisplaySlot(
              target: TextTarget.body,
              view: TextView.regular,
              channel: TextChannel.export,
            ),
            const TextDisplayPatch(anchorMarkers: MarkVisibility.hide),
          ),
        );
        bloc.emitStateForTest(TextBookLoading(book, 0, false, const []));
        settingsBloc.emitStateForTest(newSettings);
        await tester.pump();

        bloc.emitStateForTest(
          _loadedState(book)
              .copyWith(displayPolicy: newSettings.textDisplayPolicy),
        );
        await tester.pump();
        expect(bloc.receivedEvents.whereType<LoadContent>(), isEmpty);

        final latestSettings = newSettings.copyWith(
          textDisplayPolicy: newSettings.textDisplayPolicy.merged(
            TextDisplayBookClass.general,
            const TextDisplaySlot(
              target: TextTarget.body,
              view: TextView.regular,
              channel: TextChannel.copy,
            ),
            const TextDisplayPatch(anchorMarkers: MarkVisibility.hide),
          ),
        );
        bloc.emitStateForTest(TextBookLoading(book, 0, false, const []));
        settingsBloc.emitStateForTest(latestSettings);
        await tester.pump();
        bloc.emitStateForTest(
          _loadedState(book)
              .copyWith(displayPolicy: newSettings.textDisplayPolicy),
        );
        await tester.pump();

        expect(bloc.receivedEvents.whereType<LoadContent>(), hasLength(1));
      },
    );

    for (final mappedPage in [null, 5]) {
      testWidgets('מעבר ל-PDF שכבר פתוח כשעמוד המיפוי הוא $mappedPage', (
        tester,
      ) async {
        final book = _PdfMappingBook();
        final pdfBook = PdfBook(title: book.title, path: '${book.title}.pdf');
        DataRepository.instance.library = Future.value(
          Library(
            categories: [
              Category(
                title: 'קטגוריה',
                description: '',
                shortDescription: '',
                order: 1,
                subCategories: [],
                books: [book, pdfBook],
                parent: null,
              ),
            ],
          ),
        );
        pdfAnchorsReaderForTesting = (_) async => mappedPage == null
            ? const []
            : [(page: mappedPage, ref: 'פרק א'), (page: 20, ref: 'פרק ב')];
        addTearDown(() => pdfAnchorsReaderForTesting = null);
        await tester.runAsync(() async {
          expect(await textToPdfPage(book, 0, pdfBook: pdfBook), mappedPage);
        });

        final bloc = _TestTextBookBloc(_loadedState(book));
        final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
        final pdfTab = PdfBookTab(book: pdfBook, pageNumber: 11);
        final session = WindowTabsSession(slot: () => null);
        final tabsBloc = TabsBloc(
          repository: TabsRepository(window: session),
          session: session,
          disposeDelay: Duration.zero,
        );
        tabsBloc
          ..add(AddTab(pdfTab))
          ..add(AddTab(tab));
        final settingsBloc = _TestSettingsBloc(SettingsState.initial());

        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await tabsBloc.close();
          await bloc.close();
          await settingsBloc.close();
        });

        await _setSurfaceSize(tester, const Size(1600, 900));
        await _pumpTextBookScreen(
          tester,
          tab: tab,
          textBookBloc: bloc,
          tabsBloc: tabsBloc,
          settingsBloc: settingsBloc,
          focusRepository: focusRepository,
          shamorZachorDataProvider: shamorZachorDataProvider,
          shamorZachorProgressProvider: shamorZachorProgressProvider,
          bookmarkBloc: bookmarkBloc,
          personalNotesBloc: personalNotesBloc,
          tourCubit: tourCubit,
          isInCombinedView: false,
        );
        bloc.emitStateForTest(_loadedState(book));
        await tester.pumpAndSettle();

        expect(tabsBloc.state.currentTab, same(tab));
        expect(find.byTooltip('פתח מהדורה מקבילה'), findsNothing);
        await tester.tap(find.byTooltip('פתח בתצוגת PDF'));
        await tester.pumpAndSettle();

        expect(tabsBloc.state.tabs, [pdfTab, tab]);
        expect(tabsBloc.state.currentTab, same(pdfTab));
        expect(pdfTab.pageNumber, mappedPage ?? 11);
      });
    }

    testWidgets('לספר עם נוסחאות התפריט פותח את רשימת הנוסחאות', (
      tester,
    ) async {
      bookVersionsProbeForTesting = (_) async => true;
      addTearDown(() => bookVersionsProbeForTesting = null);

      final book = TextBook(title: 'ספר בדיקה', categoryId: 7);
      final bloc = _TestTextBookBloc(_loadedState(book));
      final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });

      await _setSurfaceSize(tester, const Size(1600, 900));
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: false,
      );

      await tester.tap(find.byIcon(FluentIcons.more_vertical_24_regular));
      await tester.pumpAndSettle();
      expect(find.text('הצג נוסחאות נוספות'), findsOneWidget);

      await tester.tap(find.text('הצג נוסחאות נוספות'));
      await tester.pumpAndSettle();

      expect(find.text('נוסחאות נוספות — ספר בדיקה'), findsOneWidget);
      expect(
        find.text('הנוסח שייבחר ייפתח בכרטיסייה חדשה, באותו מיקום.'),
        findsOneWidget,
      );
    });

    testWidgets('בחירת נוסח פותחת אותו בכרטיסייה חדשה, בשורה הנראית', (
      tester,
    ) async {
      bookVersionsProbeForTesting = (_) async => true;
      bookVersionsListProbeForTesting = (_) async => const [
        BookVersionInfo(
          versionTitle: 'Davidson',
          heVersionTitle: 'מהדורת דיווידסון',
          hasContent: true,
        ),
      ];
      addTearDown(() {
        bookVersionsProbeForTesting = null;
        bookVersionsListProbeForTesting = null;
      });

      final book = TextBook(title: 'ספר בדיקה', categoryId: 7);
      final state = _loadedState(
        book,
        content: List.generate(120, (i) => 'שורה מספר $i'),
      );
      final bloc = _TestTextBookBloc(state);
      final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });

      await _setSurfaceSize(tester, const Size(1600, 900));
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: false,
      );
      // הנוסח נפתח בשורה שגלולה כרגע לראש התצוגה, לא בשורה שבה נפתח הספר.
      final navigation = tab.lines.jumpToLine(42);
      await tester.pumpAndSettle();
      await navigation;
      expect(tab.index, 42);

      await tester.tap(find.byIcon(FluentIcons.more_vertical_24_regular));
      await tester.pumpAndSettle();
      await tester.tap(find.text('הצג נוסחאות נוספות'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('מהדורת דיווידסון'));
      await tester.pumpAndSettle();

      expect(
        tabsBloc.receivedEvents.whereType<OpenTabInSidePane>(),
        isEmpty,
        reason: 'נוסח נפתח בכרטיסייה, לא בחלונית לצד',
      );
      final event = tabsBloc.receivedEvents.whereType<OpenOrFocusTab>();
      expect(event, hasLength(1));
      final openedTab = event.single.tab as TextBookTab;
      addTearDown(openedTab.dispose);
      expect(openedTab.book.versionTitle, 'Davidson');
      expect(openedTab.index, 42);
      expect(event.single.insertAdjacent, isTrue);
      // הנוסח כבר פתוח בכרטיסייה אחרת — עליה להיגלל לשורה המבוקשת, לא רק לקבל מיקוד.
      expect(event.single.navigateToPositionIfReused, isTrue);
    });

    testWidgets('מהדורה מקבילה שהיא ספר טקסט נפתחת בשורה 0', (tester) async {
      final edition = TextBook(
        title: 'מהדורה מקבילה',
        id: 55,
        externalLibraryId: 'hb:5',
      );
      final previousIds = ParallelEditionsService.builtInExternalIdsFor;
      final previousLoader = ParallelEditionsService.externalBooksLoader;
      addTearDown(() {
        ParallelEditionsService.builtInExternalIdsFor = previousIds;
        ParallelEditionsService.externalBooksLoader = previousLoader;
      });
      ParallelEditionsService.builtInExternalIdsFor = (_) async => [5];
      ParallelEditionsService.externalBooksLoader = (_, _) async => [edition];

      final book = TextBook(title: 'ספר בדיקה', id: 7, categoryId: 7);
      final bloc = _TestTextBookBloc(_loadedState(book));
      final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });

      await _setSurfaceSize(tester, const Size(1600, 900));
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: false,
      );
      // המהדורות נפתרות במאזין ה-bloc — שינוי מצב כמו בטעינה אמיתית.
      bloc.emitStateForTest(
        (bloc.state as TextBookLoaded).copyWith(showLeftPane: true),
      );
      final editionButton = find.byTooltip('פתח מהדורה מקבילה');
      for (var i = 0; i < 300 && editionButton.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      await tester.tap(editionButton.first);
      await tester.pumpAndSettle();

      final event = tabsBloc.receivedEvents.whereType<OpenOrFocusTab>().single;
      final opened = event.tab as TextBookTab;
      addTearDown(opened.dispose);
      expect(opened.book.title, 'מהדורה מקבילה');
      expect(opened.index, 0);
    });

    testWidgets('גם בכרטיסייה מפוצלת הפעולה מוצעת — היעד הוא כרטיסייה חדשה', (
      tester,
    ) async {
      bookVersionsProbeForTesting = (_) async => true;
      addTearDown(() => bookVersionsProbeForTesting = null);

      final book = TextBook(title: 'ספר בדיקה', categoryId: 7);
      final bloc = _TestTextBookBloc(_loadedState(book));
      final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });

      await _setSurfaceSize(tester, const Size(1600, 900));
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: true,
      );

      await tester.tap(find.byIcon(FluentIcons.more_vertical_24_regular));
      await tester.pumpAndSettle();

      expect(find.text('הצג נוסחאות נוספות'), findsOneWidget);
    });

    testWidgets('תפריט תצוגת המפרשים כולל "פתח כרטיסיית מפרשים"', (
      tester,
    ) async {
      final book = TextBook(title: 'ספר בדיקה');
      final bloc = _TestTextBookBloc(_loadedState(book));
      final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });

      await _setSurfaceSize(tester, const Size(1600, 900));
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: false,
      );

      final viewModeButton = find.byTooltip('בחר תצוגה');
      expect(viewModeButton, findsOneWidget);
      await tester.tap(viewModeButton);
      await tester.pumpAndSettle();

      expect(find.byIcon(FluentIcons.column_24_regular), findsOneWidget);
      expect(find.text('מפרשים בצד'), findsOneWidget);
      expect(find.text('תצוגת טורים'), findsOneWidget);
      expect(find.text('פתח כרטיסיית מפרשים'), findsOneWidget);

      bloc.receivedEvents.clear();
      await tester.tap(find.text('מפרשים מתחת'));
      await tester.pumpAndSettle();
      expect(
        bloc.receivedEvents.whereType<ToggleSplitView>().single,
        const ToggleSplitView(false),
      );
      expect(bloc.receivedEvents.whereType<ToggleFixedPageView>(), isEmpty);
      expect(bloc.receivedEvents.whereType<TogglePageShapeView>(), isEmpty);

      bloc.emitStateForTest(
        _loadedState(book).copyWith(
          showPageShapeView: true,
          visibleIndices: [0, 1, 2],
          selectedIndex: 2,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(viewModeButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('מפרשים מתחת'));
      await tester.pumpAndSettle();
      expect(
        bloc.receivedEvents.whereType<TogglePageShapeView>(),
        hasLength(1),
      );
      expect(tab.lines.hasPendingTarget, isTrue);
      expect(tab.lines.captureAnchor()?.line, 2);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    for (final layout in const [
      (name: 'בתפריט תצוגת המפרשים', size: Size(1600, 900)),
      (name: 'ב-overflow', size: Size(250, 900)),
    ]) {
      testWidgets(
        '"פתח כרטיסיית מפרשים" מוסתר ${layout.name} בספר בלי מפרשים (#7847)',
        (tester) async {
          final book = TextBook(title: 'ספר בדיקה');
          // הרשימה עוד נטענת: הפריט מוצג כמו היום (בלי הבהוב בספר עם מפרשים).
          final bloc = _TestTextBookBloc(_loadedState(book));
          final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
          final tabsBloc = _TestTabsBloc(
            TabsState(tabs: [tab], currentTabIndex: 0),
          );
          final settingsBloc = _TestSettingsBloc(SettingsState.initial());

          addTearDown(() async {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump();
            await bloc.close();
            await tabsBloc.close();
            await settingsBloc.close();
            tab.dispose();
          });

          await _setSurfaceSize(tester, layout.size);
          await _pumpTextBookScreen(
            tester,
            tab: tab,
            textBookBloc: bloc,
            tabsBloc: tabsBloc,
            settingsBloc: settingsBloc,
            focusRepository: focusRepository,
            shamorZachorDataProvider: shamorZachorDataProvider,
            shamorZachorProgressProvider: shamorZachorProgressProvider,
            bookmarkBloc: bookmarkBloc,
            personalNotesBloc: personalNotesBloc,
            tourCubit: tourCubit,
            isInCombinedView: false,
          );

          Future<Finder> openViewModeMenu() async {
            if (layout.size.width > 1000) {
              await tester.tap(find.byTooltip('בחר תצוגה'));
              await tester.pumpAndSettle();
            } else {
              await tester.tap(
                find.byIcon(FluentIcons.more_vertical_24_regular),
              );
              await tester.pumpAndSettle();
              // תת-התפריט של מצבי התצוגה נקרא לפי המצב הנוכחי.
              await tester.tap(find.text('מפרשים מתחת').last);
              await tester.pumpAndSettle();
            }
            expect(find.text('תצוגת טורים'), findsOneWidget);
            return find.text('פתח כרטיסיית מפרשים');
          }

          Future<void> closeMenus() async {
            for (var i = 0; i < 3; i++) {
              await tester.sendKeyEvent(LogicalKeyboardKey.escape);
              await tester.pumpAndSettle();
            }
          }

          expect(await openViewModeMenu(), findsOneWidget);
          await closeMenus();

          // הטעינה הסתיימה ואין אף מפרש: הפריט אינו מוצג.
          bloc.emitStateForTest(
            _loadedState(book).copyWith(
              commentatorsLoaded: true,
              commentatorsLoadSucceeded: true,
            ),
          );
          await tester.pumpAndSettle();
          expect(await openViewModeMenu(), findsNothing);
          await closeMenus();

          // כשל טעינה אינו מוכיח שאין מפרשים; השארת הפעולה מאפשרת ניסיון חוזר.
          bloc.emitStateForTest(
            _loadedState(book).copyWith(commentatorsLoaded: true),
          );
          await tester.pumpAndSettle();
          expect(await openViewModeMenu(), findsOneWidget);
          await closeMenus();

          // ניסיון חוזר שהצליח ואישר רשימה ריקה מסתיר את הפעולה.
          bloc.emitStateForTest(
            _loadedState(book).copyWith(
              commentatorsLoaded: true,
              commentatorsLoadSucceeded: true,
            ),
          );
          await tester.pumpAndSettle();
          expect(await openViewModeMenu(), findsNothing);
          await closeMenus();

          // ספר עם מפרשים: הפריט מוצג כמו היום.
          bloc.emitStateForTest(
            _loadedState(book).copyWith(
              commentatorsLoaded: true,
              commentatorsLoadSucceeded: true,
              availableCommentators: const ['רש"י'],
            ),
          );
          await tester.pumpAndSettle();
          expect(await openViewModeMenu(), findsOneWidget);
          await closeMenus();

          // מפרש ההערות הווירטואלי שומר על אפשרות פתיחת הטאב.
          bloc.emitStateForTest(
            _loadedState(book).copyWith(
              commentatorsLoaded: true,
              commentatorsLoadSucceeded: true,
              availableCommentators: const ['הערות'],
            ),
          );
          await tester.pumpAndSettle();
          expect(await openViewModeMenu(), findsOneWidget);
          await closeMenus();
        },
        variant: TargetPlatformVariant.only(TargetPlatform.windows),
      );
    }

    testWidgets(
      'אייקון "מפרשים בצד" בסרגל תואם לתפריט ומראה חלונית משמאל ב-RTL (#1868)',
      (tester) async {
        final book = TextBook(title: 'ספר בדיקה');
        final bloc = _TestTextBookBloc(
          _loadedState(book).copyWith(showSplitView: true),
        );
        final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
        final tabsBloc = _TestTabsBloc(
          TabsState(tabs: [tab], currentTabIndex: 0),
        );
        final settingsBloc = _TestSettingsBloc(SettingsState.initial());

        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await bloc.close();
          await tabsBloc.close();
          await settingsBloc.close();
          tab.dispose();
        });

        await _setSurfaceSize(tester, const Size(1600, 900));
        await _pumpTextBookScreen(
          tester,
          tab: tab,
          textBookBloc: bloc,
          tabsBloc: tabsBloc,
          settingsBloc: settingsBloc,
          focusRepository: focusRepository,
          shamorZachorDataProvider: shamorZachorDataProvider,
          shamorZachorProgressProvider: shamorZachorProgressProvider,
          bookmarkBloc: bookmarkBloc,
          personalNotesBloc: personalNotesBloc,
          tourCubit: tourCubit,
          isInCombinedView: false,
          textDirection: TextDirection.rtl,
        );

        final viewModeButton = find.byTooltip('בחר תצוגה');
        expect(
          find.descendant(
            of: viewModeButton,
            matching: find.byIcon(FluentIcons.panel_left_24_regular),
          ),
          findsOneWidget,
        );

        await tester.tap(viewModeButton);
        await tester.pumpAndSettle();
        expect(find.byIcon(FluentIcons.panel_left_24_filled), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      'openNotesTabNotifier פותח פאנל כשסיפליט ויו כבר פעיל והפאנל סגור',
      (tester) async {
        // P2 regression: ToggleSplitView(true) is swallowed by the bloc when
        // showSplitView is already true (Equatable). The fix fires openNotesTabNotifier
        // directly on the tab so SplitedViewScreen always opens the panel.
        final book = TextBook(title: 'ספר בדיקה');
        final bloc = _TestTextBookBloc(
          _loadedState(book).copyWith(showSplitView: true),
        );
        final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
        final tabsBloc = _TestTabsBloc(
          TabsState(tabs: [tab], currentTabIndex: 0),
        );
        final settingsBloc = _TestSettingsBloc(SettingsState.initial());

        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await bloc.close();
          await tabsBloc.close();
          await settingsBloc.close();
          tab.dispose();
        });

        await _setSurfaceSize(tester, const Size(1600, 900));
        await _pumpTextBookScreen(
          tester,
          tab: tab,
          textBookBloc: bloc,
          tabsBloc: tabsBloc,
          settingsBloc: settingsBloc,
          focusRepository: focusRepository,
          shamorZachorDataProvider: shamorZachorDataProvider,
          shamorZachorProgressProvider: shamorZachorProgressProvider,
          bookmarkBloc: bookmarkBloc,
          personalNotesBloc: personalNotesBloc,
          tourCubit: tourCubit,
          isInCombinedView: false,
        );

        // הפאנל סגור — טאב ההערות לא בעץ (AdaptiveSidePane לא בנה תוכן עדיין)
        expect(find.text('הערות'), findsNothing);

        // הפעלת הנוטיפייר ישירות (מדמה קריאה ל-_openPersonalNotesForCurrentView
        // כשסיפליט ויו כבר פעיל — ToggleSplitView(true) היה נבלע על ידי הבלוק)
        tab.openNotesTabNotifier.value++;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // הפאנל נפתח — שלוש הכרטיסיות גלויות
        expect(find.text('הערות'), findsOneWidget);
      },
    );

    testWidgets('במצב משולב כפתורי הניווט עוברים ל-overflow', (tester) async {
      final book = TextBook(title: 'ספר בדיקה');
      final bloc = _TestTextBookBloc(_loadedState(book));
      final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });

      await _setSurfaceSize(tester, const Size(1200, 900));
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: true,
      );

      final overflowButton = find.byIcon(FluentIcons.more_vertical_24_regular);
      expect(overflowButton, findsOneWidget);
      await tester.tap(overflowButton);
      await tester.pumpAndSettle();

      // שורה אחת של כפתורי אייקון בראש התפריט — לא שורת טקסט לכל כיוון
      expect(find.byTooltip('הדף/פרק הקודם'), findsOneWidget);
      expect(find.byTooltip('הקטע הקודם'), findsOneWidget);
      expect(find.byTooltip('הקטע הבא'), findsOneWidget);
      expect(find.byTooltip('הדף/פרק הבא'), findsOneWidget);
      expect(find.text('הקטע הבא'), findsNothing);

      // ארבעת הכפתורים באותה שורה, מעל שאר פריטי התפריט
      final navRects = [
        tester.getRect(find.byTooltip('הדף/פרק הקודם')),
        tester.getRect(find.byTooltip('הקטע הקודם')),
        tester.getRect(find.byTooltip('הקטע הבא')),
        tester.getRect(find.byTooltip('הדף/פרק הבא')),
      ];
      for (final rect in navRects) {
        expect(rect.top, closeTo(navRects.first.top, 0.5));
      }
      expect(
        navRects.first.center.dy,
        lessThan(tester.getCenter(find.text('סימניות בספר זה')).dy),
      );
    });

    testWidgets(
      'בטלפון בחצי מסך לרוחב, גם בכרטיסייה מפוצלת יש "מסך מלא" (בסרגל או ב"עוד")',
      (tester) async {
        // 420×390: הכרטיסיות בשורת הכותרת ואין בה מקום לכפתור, ולכן הוא
        // בסרגל הקורא. לכל חלונית בפיצול סרגל משלה (reading_screen).
        DeviceChrome.debugMobileOverride = true;
        addTearDown(() => DeviceChrome.debugMobileOverride = null);
        final book = TextBook(title: 'ספר בדיקה');
        final bloc = _TestTextBookBloc(_loadedState(book));
        final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
        final tabsBloc = _TestTabsBloc(
          TabsState(tabs: [tab], currentTabIndex: 0),
        );
        final settingsBloc = _TestSettingsBloc(SettingsState.initial());

        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await bloc.close();
          await tabsBloc.close();
          await settingsBloc.close();
          tab.dispose();
        });

        await _setSurfaceSize(tester, const Size(420, 390));
        await _pumpTextBookScreen(
          tester,
          tab: tab,
          textBookBloc: bloc,
          tabsBloc: tabsBloc,
          settingsBloc: settingsBloc,
          focusRepository: focusRepository,
          shamorZachorDataProvider: shamorZachorDataProvider,
          shamorZachorProgressProvider: shamorZachorProgressProvider,
          bookmarkBloc: bookmarkBloc,
          personalNotesBloc: personalNotesBloc,
          tourCubit: tourCubit,
          isInCombinedView: true,
        );

        if (find.byTooltip('מסך מלא').evaluate().isEmpty) {
          await tester.tap(find.byIcon(FluentIcons.more_vertical_24_regular));
          await tester.pumpAndSettle();
        }
        expect(
          find.byTooltip('מסך מלא').evaluate().isNotEmpty ||
              find.text('מסך מלא').evaluate().isNotEmpty,
          isTrue,
        );
      },
    );

    testWidgets('במצב משולב לחיצה על "הקטע הבא" משאירה את התפריט פתוח', (
      tester,
    ) async {
      final book = TextBook(title: 'ספר בדיקה');
      final bloc = _TestTextBookBloc(_loadedState(book));
      final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });

      await _setSurfaceSize(tester, const Size(1200, 900));
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: true,
      );

      await tester.tap(find.byIcon(FluentIcons.more_vertical_24_regular));
      await tester.pumpAndSettle();

      // מעבר קטע נלחץ שוב ושוב — סגירת התפריט בכל לחיצה הייתה מחייבת
      // פתיחה מחדש לכל קטע
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.byTooltip('הקטע הבא'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('הקטע הבא'), findsOneWidget);
      }
    });

    testWidgets('"הקטע הבא" בוחר את הקטע היעד ולא רק גולל אליו (#3708)', (
      tester,
    ) async {
      final book = TextBook(title: 'ספר בדיקה');
      final bloc = _TestTextBookBloc(_loadedState(book));
      final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });

      await _setSurfaceSize(tester, const Size(1200, 900));
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: true,
      );

      await tester.tap(find.byIcon(FluentIcons.more_vertical_24_regular));
      await tester.pumpAndSettle();

      bloc.receivedEvents.clear();
      await tester.tap(find.byTooltip('הקטע הבא'));
      await tester.pumpAndSettle();
      // המיקום הוא 0, ולכן היעד 1 נבחר והמפרשים נפתחים עליו.
      expect(
        bloc.receivedEvents.whereType<UpdateSelectedIndex>().map(
          (e) => e.index,
        ),
        [1],
      );

      bloc.receivedEvents.clear();
      await tester.tap(find.byTooltip('הקטע הקודם'));
      await tester.pumpAndSettle();
      expect(
        bloc.receivedEvents.whereType<UpdateSelectedIndex>(),
        isEmpty,
        reason: 'מהקטע הראשון אין קטע קודם',
      );
    });

    testWidgets(
      '"הקטע הבא" ו"הקטע הקודם" ממשיכים מהקטע הנבחר שעל המסך ולא מראש התצוגה (#6022)',
      (tester) async {
        final book = TextBook(title: 'ספר בדיקה');
        final loaded = _loadedState(
          book,
          content: List.generate(150, (i) => 'שורה $i'),
        ).copyWith(selectedIndex: 3);
        final bloc = _TestTextBookBloc(loaded);
        final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
        final tabsBloc = _TestTabsBloc(
          TabsState(tabs: [tab], currentTabIndex: 0),
        );
        final settingsBloc = _TestSettingsBloc(SettingsState.initial());

        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await bloc.close();
          await tabsBloc.close();
          await settingsBloc.close();
          tab.dispose();
        });

        await _setSurfaceSize(tester, const Size(1200, 900));
        await _pumpTextBookScreen(
          tester,
          tab: tab,
          textBookBloc: bloc,
          tabsBloc: tabsBloc,
          settingsBloc: settingsBloc,
          focusRepository: focusRepository,
          shamorZachorDataProvider: shamorZachorDataProvider,
          shamorZachorProgressProvider: shamorZachorProgressProvider,
          bookmarkBloc: bookmarkBloc,
          personalNotesBloc: personalNotesBloc,
          tourCubit: tourCubit,
          isInCombinedView: true,
        );

        await tester.tap(find.byIcon(FluentIcons.more_vertical_24_regular));
        await tester.pumpAndSettle();
        expect(tab.index, 0);
        expect(tab.lines.position.value?.visibleLines, contains(3));

        Iterable<int?> selections() => bloc.receivedEvents
            .whereType<UpdateSelectedIndex>()
            .map((e) => e.index);

        // ראש התצוגה בשורה 0 והקטע הנבחר (3) גלוי: הקודם הוא 2 ולא כלום.
        bloc.receivedEvents.clear();
        await tester.tap(find.byTooltip('הקטע הקודם'));
        await tester.pumpAndSettle();
        expect(selections(), [2]);

        bloc.emitStateForTest(loaded.copyWith(selectedIndex: 10));
        await tester.pumpAndSettle();
        expect(tab.index, lessThan(10));
        expect(tab.lines.position.value?.visibleLines, contains(10));
        bloc.receivedEvents.clear();
        await tester.tap(find.byTooltip('הקטע הבא'));
        await tester.pumpAndSettle();
        expect(selections(), [11]);

        // קטע נבחר שאינו על המסך: ממשיכים ממיקום הקריאה, כמו קודם.
        bloc.emitStateForTest(loaded.copyWith(selectedIndex: 140));
        await tester.pumpAndSettle();
        final top = tab.index;
        expect(tab.lines.position.value?.visibleLines, isNot(contains(140)));
        bloc.receivedEvents.clear();
        await tester.tap(find.byTooltip('הקטע הבא'));
        await tester.pumpAndSettle();
        expect(selections(), [top + 1]);
      },
    );

    testWidgets('במצב רגיל כפתורי הניווט גלויים ישירות במרכז הסרגל', (
      tester,
    ) async {
      final book = TextBook(title: 'ספר בדיקה');
      final bloc = _TestTextBookBloc(_loadedState(book));
      final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });

      await _setSurfaceSize(tester, const Size(1600, 900));
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: false,
      );

      // כפתורי הניווט גלויים ישירות במרכז הסרגל — לא דרך תפריט overflow
      expect(find.byTooltip('הדף/פרק הקודם'), findsOneWidget);
      expect(find.byTooltip('הקטע הקודם'), findsOneWidget);
      expect(find.byTooltip('הקטע הבא'), findsOneWidget);
      expect(find.byTooltip('הדף/פרק הבא'), findsOneWidget);

      // אין שורת ניווט בתפריט ה-overflow — הכפתור היחיד לכל כיוון הוא זה שבסרגל
      await tester.tap(find.byIcon(FluentIcons.more_vertical_24_regular));
      await tester.pumpAndSettle();
      expect(find.byTooltip('הקטע הבא'), findsOneWidget);
      expect(find.byTooltip('הדף/פרק הבא'), findsOneWidget);
      expect(
        tester.getCenter(find.byTooltip('הקטע הבא')).dy,
        lessThan(tester.getCenter(find.text('סימניות בספר זה')).dy),
      );
    });

    testWidgets('תצוגה משולבת מכבדת את מצב התצוגה ומאפשרת לשנות אותו', (
      tester,
    ) async {
      // רגרסיה: בעבר תצוגה משולבת כפתה "מפרשים מתחת" ל-state (ההעדפה אבדה
      // בפירוק ההצמדה) ונטרלה את תפריט בחירת התצוגה.
      final book = TextBook(title: 'ספר בדיקה');
      final bloc = _TestTextBookBloc(_loadedState(book, showSplitView: true));
      final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });

      await _setSurfaceSize(tester, const Size(1600, 900));
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: true,
      );

      final splitedView = tester.widget<SplitedViewScreen>(
        find.byType(SplitedViewScreen).first,
      );
      expect(
        splitedView.showSplitView,
        isTrue,
        reason: 'מצב "מפרשים בצד" של הטאב מכובד גם בתצוגה משולבת',
      );

      // תפריט בחירת התצוגה פעיל — למשתמש יש שליטה גם בתצוגה משולבת
      await tester.tap(find.byTooltip('בחר תצוגה'));
      await tester.pumpAndSettle();
      expect(find.text('מפרשים מתחת'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  });

  group('מעבר כרטיסיות', () {
    testWidgets(
      'אחרי פתיחת חלונית הניווט, הסתרה והצגה של הכרטיסיה אינן בונות מחדש את מסך הספר',
      (tester) async {
        final book = TextBook(title: 'ספר בדיקה');
        final loaded = _loadedState(book);
        final bloc = _TestTextBookBloc(loaded);
        final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
        final tabsBloc = _TestTabsBloc(
          TabsState(tabs: [tab], currentTabIndex: 0),
        );
        final settingsBloc = _TestSettingsBloc(SettingsState.initial());
        final visible = ValueNotifier<bool>(true);
        addTearDown(() async {
          debugOnRebuildDirtyWidget = null;
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await bloc.close();
          await tabsBloc.close();
          await settingsBloc.close();
          tab.dispose();
          visible.dispose();
        });

        await _setSurfaceSize(tester, const Size(1600, 900));
        await _pumpTextBookScreen(
          tester,
          tab: tab,
          textBookBloc: bloc,
          tabsBloc: tabsBloc,
          settingsBloc: settingsBloc,
          focusRepository: focusRepository,
          shamorZachorDataProvider: shamorZachorDataProvider,
          shamorZachorProgressProvider: shamorZachorProgressProvider,
          bookmarkBloc: bookmarkBloc,
          personalNotesBloc: personalNotesBloc,
          tourCubit: tourCubit,
          isInCombinedView: false,
          visible: visible,
        );
        // פתיחת החלונית ממקדת את שדה החיפוש שלה (post-frame + microtask).
        bloc.emitStateForTest(loaded.copyWith(showLeftPane: true));
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        var builds = 0;
        debugOnRebuildDirtyWidget = (element, _) {
          if (element.widget is TextBookViewerBloc) builds++;
        };
        for (final shown in [false, true, false, true]) {
          visible.value = shown;
          await tester.pump();
        }
        debugOnRebuildDirtyWidget = null;

        expect(builds, 0);
      },
    );
  });

  group('reanchor בפתיחת/סגירת החלונית', () {
    // רגרסיה: ב-overlay (מסך צר) רוחב הטקסט לא משתנה, ולכן ה-reanchor אסור
    // שירוץ — ה-jumpTo שלו מבטל את אנימציית הניווט מבחירה בסרגל הצד ומשאיר
    // את המשתמש במקום. ב-push (מסך רחב) הרוחב משתנה וה-reanchor נחוץ.

    Future<int> pumpAndToggleLeftPane(
      WidgetTester tester, {
      required Size size,
    }) async {
      final book = TextBook(title: 'ספר בדיקה');
      final loaded = _loadedState(book);
      final bloc = _TestTextBookBloc(loaded);
      final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });

      await _setSurfaceSize(tester, size);
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: false,
      );
      // מתן זמן ל-onLayoutModeChanged (post-frame) לעדכן את _paneUsesPushLayout
      await tester.pump();

      // פתיחת החלונית (false→true) מפעילה את בדיקת ה-reanchor
      bloc.emitStateForTest(loaded.copyWith(showLeftPane: true));
      await tester.pump();

      final dynamic state = tester.state(find.byType(TextBookViewerBloc));
      return state.reanchorOnPaneToggleCount as int;
    }

    testWidgets('במסך רחב (push) ה-reanchor רץ בפתיחת החלונית', (tester) async {
      final count = await pumpAndToggleLeftPane(
        tester,
        size: const Size(1600, 900),
      );
      expect(count, greaterThan(0));
    });

    testWidgets('במסך צר (overlay) ה-reanchor מדוכא בפתיחת החלונית', (
      tester,
    ) async {
      final count = await pumpAndToggleLeftPane(
        tester,
        size: const Size(780, 900),
      );
      expect(count, 0);
    });
  });

  group('סגירת חלונית הניווט אחרי מעבר (DD-26)', () {
    // נסגרת רק כשהיא מכסה את התוכן (overlay במסך צר); חלונית שדוחקת את
    // הטקסט נשארת פתוחה, בלי תלות בפלטפורמה.
    Future<List<bool>> navigateFromToc(
      WidgetTester tester, {
      required Size size,
    }) async {
      final book = TextBook(title: 'ספר בדיקה');
      final loaded = _loadedState(book);
      final bloc = _TestTextBookBloc(loaded);
      final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });

      await _setSurfaceSize(tester, size);
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: false,
      );
      bloc.emitStateForTest(loaded.copyWith(showLeftPane: true));
      await tester.pump();
      // מצב הפריסה מדווח ב-post-frame.
      await tester.pump();

      bloc.receivedEvents.clear();
      tester.widget<TocViewer>(find.byType(TocViewer)).closeLeftPaneCallback();
      await tester.pump();
      return [
        for (final event in bloc.receivedEvents)
          if (event is ToggleLeftPane) event.show,
      ];
    }

    testWidgets('דוחקת את הטקסט (מסך רחב) — נשארת פתוחה', (tester) async {
      final toggles = await navigateFromToc(
        tester,
        size: const Size(1600, 900),
      );
      expect(toggles, isEmpty);
    });

    testWidgets('overlay במסך צר — נסגרת', (tester) async {
      final toggles = await navigateFromToc(tester, size: const Size(780, 900));
      expect(toggles, [false]);
    });
  });

  group('reanchor בשינוי גודל גופן', () {
    // רגרסיה (issue #915): שינוי גודל גופן משנה את גובה כל הפריטים, ובלי
    // עיגון-מחדש ההיסט בפיקסלים נוחת על מקום אחר והקורא מאבד את מקומו.

    Future<int> pumpAndChangeFontSize(
      WidgetTester tester, {
      required Size size,
    }) async {
      final book = TextBook(title: 'ספר בדיקה');
      final loaded = _loadedState(book);
      final bloc = _TestTextBookBloc(loaded);
      final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });

      await _setSurfaceSize(tester, size);
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: false,
      );
      await tester.pump();

      bloc.emitStateForTest(loaded.copyWith(fontSize: loaded.fontSize + 3));
      await tester.pump();

      final dynamic state = tester.state(find.byType(TextBookViewerBloc));
      return state.reanchorOnFontSizeCount as int;
    }

    testWidgets('שינוי גודל גופן מפעיל עיגון-מחדש', (tester) async {
      final count = await pumpAndChangeFontSize(
        tester,
        size: const Size(1600, 900),
      );
      expect(count, greaterThan(0));
    });

    testWidgets('העיגון רץ גם במסך צר — גובה הפריטים משתנה בכל פריסה', (
      tester,
    ) async {
      final count = await pumpAndChangeFontSize(
        tester,
        size: const Size(780, 900),
      );
      expect(count, greaterThan(0));
    });
  });

  group('מסך מלא ב-F11 (issue #3619)', () {
    testWidgets('F11 מחליף מצב פעם אחת ו-Escape מכבד קיצור מותאם', (
      tester,
    ) async {
      final book = TextBook(title: 'ספר בדיקה');
      final bloc = _TestTextBookBloc(_loadedState(book));
      final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());
      final fullscreen = WindowFullscreenCubit(
        initial: false,
        persist: (_) async {},
      );
      final geometry = _RecordingGeometry();
      var findRefRequests = 0;
      final keys = AppWindowKeys(id: const AppWindowId('fullscreen-3619'));
      AppWindowKeys.register(keys);
      AppWindowKeys.activateWindow(keys.id);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        AppWindowKeys.resetForTest();
        LastActiveWindow.resetForTest();
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        await fullscreen.close();
        tab.dispose();
      });

      await _setSurfaceSize(tester, const Size(1200, 900));
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: false,
        windowKeys: keys,
        geometry: geometry,
        fullscreenCubit: fullscreen,
        withGlobalShortcuts: true,
        onFindRefRequested: () => findRefRequests++,
      );

      fullscreen.syncFromWindow(true);
      settingsBloc.emitStateForTest(
        settingsBloc.state.copyWith(
          shortcuts: const {'key-shortcut-open-find-ref': 'escape'},
        ),
      );
      final loaded = bloc.state as TextBookLoaded;
      bloc.emitStateForTest(loaded.copyWith(searchText: 'שורה'));
      await tester.pump();
      bloc.receivedEvents.clear();
      final readerFocus = find
          .descendant(
            of: find.byType(TextBookViewerBloc),
            matching: _bookKeyFocus,
          )
          .first;
      expect(tester.widget<Focus>(readerFocus).focusNode!.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(fullscreen.state, isTrue);
      expect(findRefRequests, 1);
      expect(bloc.receivedEvents.whereType<UpdateSearchText>(), isEmpty);
      expect(geometry.calls, isEmpty);

      final reader = tester.element(find.byType(TextBookViewerBloc));
      unawaited(
        showDialog<void>(
          context: reader,
          builder: (_) => const SizedBox.shrink(),
        ),
      );
      await tester.pumpAndSettle();
      expect(Navigator.of(reader).canPop(), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(Navigator.of(reader).canPop(), isFalse);
      expect(findRefRequests, 1);
      expect(fullscreen.state, isTrue);
      expect(geometry.calls, isEmpty);

      settingsBloc.emitStateForTest(SettingsState.initial());
      bloc.receivedEvents.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(fullscreen.state, isTrue);
      expect(geometry.calls, isEmpty);
      expect(bloc.receivedEvents.whereType<UpdateSearchText>(), hasLength(1));

      // הבלוק כבר ניקה את ההדגשה, והקורא עוד לא נבנה מחדש.
      bloc.emitStateForTest(loaded);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(findRefRequests, 1);
      expect(fullscreen.state, isFalse);
      expect(geometry.calls, ['fullScreen:false', 'titleBar']);
      geometry.calls.clear();

      expect(tester.widget<Focus>(readerFocus).focusNode!.hasFocus, isTrue);

      // F9 פועל רק במסך מלא.
      await tester.sendKeyEvent(LogicalKeyboardKey.f9);
      await tester.pump();
      expect(settingsBloc.state.fullscreenAutoHideToolbar, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await tester.pump();
      expect(fullscreen.state, isTrue);
      expect(geometry.calls, ['titleBar', 'fullScreen:true']);
      await tester.pump();
      expect(find.text(WindowMessages.fullscreenToolbarHint), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.f9);
      await tester.pump();
      expect(settingsBloc.state.fullscreenAutoHideToolbar, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.f9);
      await tester.pump();
      expect(settingsBloc.state.fullscreenAutoHideToolbar, isTrue);
      expect(fullscreen.state, isTrue);

      await Settings.setValue<String>(ShortcutValidator.zoomInKey, 'f9');
      bloc.receivedEvents.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.f9);
      await tester.pump();
      expect(bloc.receivedEvents.whereType<UpdateFontSize>(), hasLength(1));
      expect(settingsBloc.state.fullscreenAutoHideToolbar, isTrue);

      geometry.calls.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await tester.pump();
      expect(fullscreen.state, isFalse);
      expect(geometry.calls, ['fullScreen:false', 'titleBar']);
      // ההודעה מוצגת פעם אחת בלבד, ונסגרת מעצמה.
      await tester.pump(const Duration(seconds: 7));
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  });

  group('קיצור של הספר על מקש מכרטיס "קיצורים קבועים"', () {
    for (final (shortcut, keys) in [
      ('ctrl+tab', [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.tab]),
      (
        'ctrl+shift+tab',
        [
          LogicalKeyboardKey.controlLeft,
          LogicalKeyboardKey.shiftLeft,
          LogicalKeyboardKey.tab,
        ],
      ),
      ('ctrl+2', [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.digit2]),
      ('ctrl+9', [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.digit9]),
      ('f11', [LogicalKeyboardKey.f11]),
      ('escape', [LogicalKeyboardKey.escape]),
    ]) {
      testWidgets(
        '$shortcut שהוקצה להגדלת הטקסט אינו מפעיל גם את הקיצור הקבוע',
        (tester) async {
          final previousMacOverride = ShortcutHelper.isMacForTesting;
          ShortcutHelper.isMacForTesting = false;
          addTearDown(() {
            ShortcutHelper.isMacForTesting = previousMacOverride;
          });
          await Settings.setValue<String>(
            ShortcutValidator.zoomInKey,
            shortcut,
          );
          final book = TextBook(title: 'ספר בדיקה');
          final bloc = _TestTextBookBloc(_loadedState(book));
          final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
          final other = TextBookTab(book: book, index: 0);
          final tabsBloc = _TestTabsBloc(
            TabsState(tabs: [tab, other], currentTabIndex: 0),
          );
          final settingsBloc = _TestSettingsBloc(
            SettingsState.initial().copyWith(fullscreenAutoHideToolbar: false),
          );
          // Escape פעיל רק במסך מלא, ולכן מתחילים בו.
          final fullscreen = WindowFullscreenCubit(
            initial: shortcut == 'escape',
            persist: (_) async {},
          );
          final geometry = _RecordingGeometry();
          final windowKeys = AppWindowKeys(
            id: AppWindowId('fixed-shortcut-$shortcut'),
          );
          AppWindowKeys.register(windowKeys);
          AppWindowKeys.activateWindow(windowKeys.id);
          addTearDown(() async {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump();
            AppWindowKeys.resetForTest();
            LastActiveWindow.resetForTest();
            await Settings.setValue<String?>(ShortcutValidator.zoomInKey, null);
            await bloc.close();
            await tabsBloc.close();
            await settingsBloc.close();
            await fullscreen.close();
            tab.dispose();
            other.dispose();
          });

          await _setSurfaceSize(tester, const Size(1200, 900));
          await _pumpTextBookScreen(
            tester,
            tab: tab,
            textBookBloc: bloc,
            tabsBloc: tabsBloc,
            settingsBloc: settingsBloc,
            focusRepository: focusRepository,
            shamorZachorDataProvider: shamorZachorDataProvider,
            shamorZachorProgressProvider: shamorZachorProgressProvider,
            bookmarkBloc: bookmarkBloc,
            personalNotesBloc: personalNotesBloc,
            tourCubit: tourCubit,
            isInCombinedView: false,
            windowKeys: windowKeys,
            geometry: geometry,
            fullscreenCubit: fullscreen,
            withGlobalShortcuts: true,
          );
          bloc.receivedEvents.clear();

          for (final key in keys) {
            await tester.sendKeyDownEvent(key);
          }
          for (final key in keys.reversed) {
            await tester.sendKeyUpEvent(key);
          }
          await tester.pump();

          expect(bloc.receivedEvents.whereType<UpdateFontSize>(), hasLength(1));
          expect(tabsBloc.receivedEvents, isEmpty);
          expect(geometry.calls, isEmpty);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.windows),
      );
    }

    testWidgets('קיצור ספר אינו בולע אות או תו AltGr בשדה החיפוש בספר', (
      tester,
    ) async {
      await Settings.setValue<String>(ShortcutValidator.zoomInKey, 'z');
      final previousWindowsOverride = ShortcutHelper.isWindowsForTesting;
      final previousMacOverride = ShortcutHelper.isMacForTesting;
      ShortcutHelper.isWindowsForTesting = true;
      ShortcutHelper.isMacForTesting = false;
      addTearDown(() {
        ShortcutHelper.isWindowsForTesting = previousWindowsOverride;
        ShortcutHelper.isMacForTesting = previousMacOverride;
      });
      final book = TextBook(title: 'ספר בדיקה');
      final bloc = _ExportTextBookBloc(_loadedState(book), content: 'א');
      final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await Settings.setValue<String?>(ShortcutValidator.zoomInKey, null);
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });

      await _setSurfaceSize(tester, const Size(1200, 900));
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: false,
      );
      // Ctrl+F בוחר בלשונית החיפוש; ה-bloc של הבדיקה לא פותח את החלונית לבד.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      bloc.emitStateForTest(
        (bloc.state as TextBookLoaded).copyWith(showLeftPane: true),
      );
      await tester.pumpAndSettle();
      expect(ShortcutHelper.isEditingText, isTrue);
      bloc.receivedEvents.clear();

      // מקש שסומן handled לא מגיע לשדה כתו.
      expect(await tester.sendKeyEvent(LogicalKeyboardKey.keyZ), isFalse);
      expect(bloc.receivedEvents.whereType<UpdateFontSize>(), isEmpty);

      await Settings.setValue<String>(ShortcutValidator.zoomInKey, 'alt+4');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altRight);
      final handledAltGr = await tester.sendKeyDownEvent(
        LogicalKeyboardKey.digit4,
        character: '₪',
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.digit4);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(handledAltGr, isFalse);
      expect(bloc.receivedEvents.whereType<UpdateFontSize>(), isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  });

  group('שמירת פוקוס מקלדת', () {
    testWidgets(
      'מסך הספר לא חוטף פוקוס משדה קלט בדיאלוג כשה-viewport משתנה (מקלדת וירטואלית)',
      (tester) async {
        // רגרסיה: באנדרואיד/מסך מגע, כשספר פתוח בעיון ופותחים את דיאלוג
        // החיפוש, פתיחת המקלדת משנה את ה-viewport וגורמת rebuild של מסך
        // הספר שמתחת לדיאלוג. ה-postFrameCallback של המסך היה קורא
        // requestFocus וחוטף את הפוקוס משדה החיפוש — והמקלדת נסגרה מיד.
        final book = TextBook(title: 'ספר בדיקה');
        final bloc = _TestTextBookBloc(_loadedState(book));
        final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
        final tabsBloc = _TestTabsBloc(
          TabsState(tabs: [tab], currentTabIndex: 0),
        );
        final settingsBloc = _TestSettingsBloc(SettingsState.initial());
        final dialogFieldFocusNode = FocusNode(debugLabel: 'DialogSearchField');

        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          dialogFieldFocusNode.dispose();
          await bloc.close();
          await tabsBloc.close();
          await settingsBloc.close();
          tab.dispose();
        });

        await _setSurfaceSize(tester, const Size(1200, 900));
        await _pumpTextBookScreen(
          tester,
          tab: tab,
          textBookBloc: bloc,
          tabsBloc: tabsBloc,
          settingsBloc: settingsBloc,
          focusRepository: focusRepository,
          shamorZachorDataProvider: shamorZachorDataProvider,
          shamorZachorProgressProvider: shamorZachorProgressProvider,
          bookmarkBloc: bookmarkBloc,
          personalNotesBloc: personalNotesBloc,
          tourCubit: tourCubit,
          isInCombinedView: false,
        );

        // פתיחת דיאלוג עם שדה טקסט ממוקד מעל מסך הספר (כמו דיאלוג החיפוש)
        final screenContext = tester.element(find.byType(TextBookViewerBloc));
        showDialog<void>(
          context: screenContext,
          builder: (_) => Dialog(
            child: TextField(focusNode: dialogFieldFocusNode, autofocus: true),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          dialogFieldFocusNode.hasFocus,
          isTrue,
          reason: 'שדה הדיאלוג אמור לקבל פוקוס בפתיחה',
        );

        // הקטנת גובה ה-viewport — מדמה פתיחת מקלדת וירטואלית שמכווצת את
        // המסך וגורמת rebuild של מסך הספר שברקע.
        tester.view.physicalSize = const Size(1200, 500);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(
          dialogFieldFocusNode.hasFocus,
          isTrue,
          reason:
              'מסך הספר שמתחת לדיאלוג אסור שיחטוף את הפוקוס '
              'משדה הקלט — חטיפה כזו סוגרת את המקלדת מיד',
        );
      },
    );
  });

  group('ניווט בין קטעים בקיצור (issue #1516)', () {
    Future<(TextBookTab, TextBookLoaded)> pumpLongBook(
      WidgetTester tester, {
      bool continuous = false,
      bool showSplitView = false,
      int? selectedIndex = 0,
      String? longLine,
    }) async {
      final book = TextBook(title: 'ספר בדיקה');
      final state =
          _loadedState(
            book,
            showSplitView: showSplitView,
            content: List.generate(
              200,
              (i) => i == 40 && longLine != null ? longLine : 'שורה מספר $i',
            ),
            selectedIndex: selectedIndex,
          ).copyWith(
            supportsContinuousReadingMode: true,
            continuousReadingMode: continuous,
          );
      // הקטע הנבחר מתעדכן כמו ב-TextBookBloc האמיתי: הלחיצה הראשונה בוחרת
      // את הקטע שבמיקום הקריאה, והבאות ממשיכות ממנו (issue #8036).
      final bloc = _SelectingTextBookBloc(state);
      final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });
      await _setSurfaceSize(tester, const Size(1200, 700));
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: false,
      );
      final wired = state.copyWith();
      bloc.emitStateForTest(wired);
      await tester.pumpAndSettle();
      return (tab, wired);
    }

    testWidgets('Alt+↓ באזור הקריאה מגיע למטפל הקיצורים הגלובלי', (
      tester,
    ) async {
      await pumpLongBook(tester);
      var reached = 0;
      KeyEventResult handler(KeyEvent event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.arrowDown &&
            HardwareKeyboard.instance.isAltPressed) {
          reached++;
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      }

      FocusManager.instance.addLateKeyEventHandler(handler);
      addTearDown(
        () => FocusManager.instance.removeLateKeyEventHandler(handler),
      );

      await tester.tap(find.text('שורה מספר 2'));
      await tester.pump();
      expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorStateOfType<SelectionAreaState>(),
        isNotNull,
        reason: 'הפוקוס צריך להיות באזור הקריאה, כמו אצל המדווח',
      );

      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      // מסיים את טיימר הלחיצה הכפולה שנפתח בהקשה על הטקסט.
      await tester.pump(kDoubleTapTimeout);

      expect(reached, 1);
    });

    testWidgets('לחיצות רצופות על "הבא" מתקדמות קטע בכל לחיצה', (tester) async {
      final (tab, state) = await pumpLongBook(tester);

      for (var i = 0; i < 10; i++) {
        tab.navNextSegmentNotifier.value++;
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();

      // קטע 0 נבחר ועל המסך: כל לחיצה מתקדמת ממנו קטע אחד.
      expect(tab.index, 10);
      expect(state.content, hasLength(200));
    });

    testWidgets('במצב רציף "הקטע הבא/הקודם" זז שורת מקור אחת', (tester) async {
      final (tab, _) = await pumpLongBook(tester, continuous: true);
      final navigation = tab.lines.jumpToLine(40);
      await tester.pumpAndSettle();
      await navigation;
      expect(tab.index, 40);

      // הראשונה בוחרת את 40 עצמו (issue #8036), השנייה זזה שורה אחת.
      tab.navNextSegmentNotifier.value++;
      await tester.pumpAndSettle();
      expect(tab.index, 40);
      tab.navNextSegmentNotifier.value++;
      await tester.pumpAndSettle();
      expect(tab.index, 41);

      tab.navPreviousSegmentNotifier.value++;
      await tester.pump();
      tab.navPreviousSegmentNotifier.value++;
      await tester.pumpAndSettle();
      expect(tab.index, 39);
    });

    testWidgets('החץ הראשון בוחר קטע ארוך בלי להזיז את מקום הקריאה', (
      tester,
    ) async {
      final (tab, _) = await pumpLongBook(
        tester,
        selectedIndex: null,
        longLine: 'טקסט בתוך קטע ארוך. ' * 600,
      );
      final navigation = tab.lines.scrollToLine(40, intraLineFraction: .5);
      await tester.pumpAndSettle();
      await navigation;
      final reader = tab.lines.itemController.scrollController!;
      final pixels = reader.position.pixels;
      final anchor = tab.readingAnchor;
      expect(anchor.line, 40);
      expect(anchor.intraLineFraction, closeTo(.5, .01));
      final history = tab.lines.history.value;

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();

      expect((tab.bloc.state as TextBookLoaded).selectedIndex, 40);
      expect(reader.position.pixels, closeTo(pixels, .5));
      expect(tab.readingAnchor, anchor);
      expect(tab.lines.history.value, history);
    });

    testWidgets('החזקת חץ אחרי בחירה ראשונה שומרת את נקודת הניווט', (
      tester,
    ) async {
      final (tab, _) = await pumpLongBook(tester, selectedIndex: null);
      final navigation = tab.lines.scrollToLine(40, alignment: 0);
      expect(tab.lines.position.value?.isTarget, isTrue);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect((tab.bloc.state as TextBookLoaded).selectedIndex, 40);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      await navigation;

      expect(tab.index, 42);
      expect(tab.lines.backHistory.anchors.map((anchor) => anchor.line), [
        40,
        0,
      ]);
    });

    for (final startsOutsideReader in [false, true]) {
      for (final showSplitView in [false, true]) {
        testWidgets('החזקת ← אחרי קישור היא נקודת חזרה אחת '
            '(${showSplitView ? 'מפרשים בצד' : 'מפרשים מתחת'}, '
            '${startsOutsideReader ? 'התחילה מחוץ לקורא, ' : ''}issue #3909)', (
          tester,
        ) async {
          final (tab, _) = await pumpLongBook(
            tester,
            showSplitView: showSplitView,
          );
          // חלונית המפרשים פתוחה, כמו אצל המדווח.
          tab.toggleCommentatorsPaneNotifier.value++;
          await tester.pumpAndSettle();
          expect(find.text('הערות'), findsOneWidget);
          // כך מנווט קישור בתוך הספר.
          final link = tab.lines.scrollToLine(100);
          await tester.pumpAndSettle();
          await link;
          if (startsOutsideReader) {
            unawaited(
              showDialog<void>(
                context: tester.element(find.byType(TextBookViewerBloc).first),
                builder: (_) =>
                    const AlertDialog(content: TextField(autofocus: true)),
              ),
            );
            await tester.pumpAndSettle();
            await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
            Navigator.of(tester.element(find.byType(TextField))).pop();
            await tester.pumpAndSettle();
          }
          await tester.tap(find.byType(ScrollablePositionedList).first);
          await tester.pump(kDoubleTapTimeout);
          // ההקשה בוחרת את הקטע שתחתיה, כמו ב-bloc האמיתי; ממנו ממשיכים.
          final tapped = (tab.bloc.state as TextBookLoaded).selectedIndex!;
          expect(tapped, greaterThanOrEqualTo(100));

          // חזרת מקלדת של Windows: כ-30 בשנייה, שני פריימים בין חזרה לחזרה.
          if (!startsOutsideReader) {
            await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
          }
          for (var i = 0; i < 20; i++) {
            await tester.pump(const Duration(milliseconds: 16));
            await tester.pump(const Duration(milliseconds: 17));
            await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowLeft);
          }
          await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
          await tester.pumpAndSettle();
          expect(tab.index, tapped + (startsOutsideReader ? 20 : 21));

          Future<int> back() async {
            final navigation = tab.lines.goBack();
            await tester.pumpAndSettle();
            await navigation;
            return tab.index;
          }

          expect(await back(), 100);
          expect(await back(), 0);
          expect(tab.lines.history.value.back, isNull);
        });
      }
    }

    for (final continuous in [false, true]) {
      testWidgets('Ctrl+End ו-Ctrl+Home גוללים לקצות הספר '
          '(${continuous ? 'רציף' : 'רגיל'})', (tester) async {
        final (tab, _) = await pumpLongBook(tester, continuous: continuous);
        await tester.tap(find.byType(ScrollablePositionedList));
        await tester.pump(kDoubleTapTimeout);
        final modifier = Platform.isMacOS
            ? LogicalKeyboardKey.metaLeft
            : LogicalKeyboardKey.controlLeft;

        await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyEvent(LogicalKeyboardKey.end);
        await tester.sendKeyUpEvent(modifier);
        // גלילה מונפשת של 300ms נמשכת פריימים רבים; קפיצה מתייצבת מיד.
        final frames = await tester.pumpAndSettle(
          const Duration(milliseconds: 20),
        );
        expect(frames, greaterThanOrEqualTo(10));
        expect(tab.lines.position.value?.visibleLines, contains(199));

        await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyEvent(LogicalKeyboardKey.home);
        await tester.sendKeyUpEvent(modifier);
        await tester.pumpAndSettle();
        expect(tab.index, 0);
      });
    }

    testWidgets('גלילה ידנית מבטלת יעד ניווט ממתין', (tester) async {
      final (tab, state) = await pumpLongBook(tester);

      tab.navNextSegmentNotifier.value++;
      await tester.pump(const Duration(milliseconds: 100));
      await tester.drag(
        find.byType(ScrollablePositionedList),
        const Offset(0, -500),
      );
      await tester.pumpAndSettle();

      final topAfterManualScroll = tab.index;
      expect(topAfterManualScroll, greaterThan(1));
      expect(state.content, hasLength(200));

      tab.navNextSegmentNotifier.value++;
      await tester.pumpAndSettle();

      // הקטע הנבחר (1) כבר מעל המסך: בוחרים את הקטע שבמיקום הקריאה.
      expect(tab.index, topAfterManualScroll);
    });
  });
  group('קיצורי מקלדת יוצאים מהשורה שהכותרת מציגה (issue #2231)', () {
    late TextBookTab tab;
    late List<int> navigations;

    // קורא חיצוני מדווח ששורה 1 היא המיקום הנוכחי.
    Future<void> pumpAfterTocJump(WidgetTester tester) async {
      await Settings.setValue<String>(
        ShortcutValidator.addBookmarkKey,
        'ctrl+b',
      );
      await Settings.setValue<String>(
        ShortcutValidator.togglePdfViewKey,
        'ctrl+j',
      );
      navigations = [];
      final book = _NoTocBook();
      final state = _loadedState(book, content: const ['א', 'ב', 'ג']).copyWith(
        visibleIndices: const [1],
        tableOfContents: [
          for (var i = 0; i < 3; i++) TocEntry(text: 'פרק $i', index: i),
        ],
      );
      // repository מזויף - לשונית החיפוש שבחלונית קוראת אותו.
      final bloc = _ExportTextBookBloc(state, content: 'א\nב\nג');
      tab = TextBookTab(book: book, index: 1, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });
      await _setSurfaceSize(tester, const Size(1600, 900));
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: false,
      );
      tab.lines.externalNavigator = (line) async => navigations.add(line);
      tab.lines.reportExternalLine(1);
    }

    Future<void> sendCtrl(WidgetTester tester, LogicalKeyboardKey key) async {
      // ב-macOS קיצור `ctrl` שמור מותאם ל-Command.
      final modifier = Platform.isMacOS
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(modifier);
      await tester.pump();
    }

    testWidgets('Ctrl+B שומר סימניה על השורה שבכותרת', (tester) async {
      await pumpAfterTocJump(tester);
      await sendCtrl(tester, LogicalKeyboardKey.keyB);
      expect(bookmarkBloc.addedIndices, [1]);
    });

    testWidgets('Ctrl+B שומר את עוגן הקריאה, כולל עמוד צורת הדף', (
      tester,
    ) async {
      await pumpAfterTocJump(tester);
      const page = TalmudDafRef('ספר בדיקה', 'ב-ב');
      tab.lines.reportExternalLine(2, viewHint: page.viewHint);
      await sendCtrl(tester, LogicalKeyboardKey.keyB);
      expect(bookmarkBloc.addedIndices, [2]);
      expect(bookmarkBloc.addedAnchors.single?.line, 2);
      expect(bookmarkBloc.addedAnchors.single?.viewHint, page.viewHint);
    });

    testWidgets('קיצור המעבר ל-PDF יוצא מהשורה שבכותרת', (tester) async {
      await pumpAfterTocJump(tester);
      await sendCtrl(tester, LogicalKeyboardKey.keyJ);
      expect(tab.index, 1);
    });

    // המקטע המודגש (selectedIndex=0) קודם לשורה הראשונה הנראית (1).
    testWidgets('קישור עם הדגשת המקטע מהקיצור — למקטע המודגש (issue #2591)', (
      tester,
    ) async {
      await Settings.setValue<String>(
        ShortcutValidator.copySectionMarkLinkKey,
        'ctrl+u',
      );
      await pumpAfterTocJump(tester);
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await sendCtrl(tester, LogicalKeyboardKey.keyU);
      expect(copied, 'otzaria://open/book/7?index=0&mark');
    });

    testWidgets('Home/End לבד קופצים לקצות הספר (issue #2140)', (tester) async {
      await pumpAfterTocJump(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await sendCtrl(tester, LogicalKeyboardKey.end);
      // Shift+End שייך לבחירת טקסט.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(navigations, [2, 0, 2]);
    });

    testWidgets('Home/End בשדה קלט בחלונית אינם גוללים את הספר', (
      tester,
    ) async {
      await pumpAfterTocJump(tester);
      final bloc = tab.bloc as _TestTextBookBloc;
      bloc.emitStateForTest(
        (bloc.state as TextBookLoaded).copyWith(showLeftPane: true),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('חיפוש'));
      await tester.pumpAndSettle();
      expect(
        isTextInputFocusNode(FocusManager.instance.primaryFocus),
        isTrue,
        reason: 'שדה החיפוש שבחלונית אמור להיות ממוקד',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await sendCtrl(tester, LogicalKeyboardKey.home);
      expect(navigations, isEmpty);
    });

    testWidgets(
      'קיצור מקש בודד לחיפוש בספר אינו מופעל בעת הקלדה בשדה חיפוש בחלונית',
      (tester) async {
        await Settings.setValue(ShortcutValidator.currentWindowSearchKey, 't');
        await pumpAfterTocJump(tester);
        final bloc = tab.bloc as _TestTextBookBloc;
        bloc.emitStateForTest(
          (bloc.state as TextBookLoaded).copyWith(showLeftPane: true),
        );
        await tester.pumpAndSettle();

        final tocSearchField = find.byType(TextField).first;
        await tester.tap(tocSearchField);
        await tester.pumpAndSettle();
        expect(
          isTextInputFocusNode(FocusManager.instance.primaryFocus),
          isTrue,
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
        await tester.pumpAndSettle();

        final bookFocus = tester.widget<Focus>(
          find
              .ancestor(of: find.byType(Scaffold), matching: find.byType(Focus))
              .first,
        );
        const hebrewTEvent = KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.keyT,
          logicalKey: LogicalKeyboardKey(0x2000000d0),
          character: 'א',
          timeStamp: Duration.zero,
        );
        expect(
          bookFocus.onKeyEvent!(bookFocus.focusNode!, hebrewTEvent),
          KeyEventResult.ignored,
        );
        await tester.pumpAndSettle();

        expect(find.text('חיפוש'), findsOneWidget);
        // נותרנו בלשונית הניווט (שדה הסינון שלה עדיין ממוקד) ולא נפתחה לשונית החיפוש.
        expect(
          isTextInputFocusNode(FocusManager.instance.primaryFocus),
          isTrue,
        );
        final tocSearch = find.descendant(
          of: find.byType(TocViewer),
          matching: find.byType(TextField),
        );
        expect(tocSearch, findsOneWidget);
        expect(tester.widget<TextField>(tocSearch).focusNode?.hasFocus, isTrue);
      },
    );

    testWidgets('"כותרת הבאה" עוברת את הכותרת שמוצגת', (tester) async {
      await pumpAfterTocJump(tester);
      tab.navNextTocNotifier.value++;
      await tester.pump();
      expect(navigations, [2]);
    });

    testWidgets('"כותרת הקודמת" חוזרת לכותרת שלפני המוצגת', (tester) async {
      await pumpAfterTocJump(tester);
      tab.navPreviousTocNotifier.value++;
      await tester.pump();
      expect(navigations, [0]);
    });
  });

  group('Alt+1 / Alt+Shift+1 — כותרת ברמה העליונה (issue #5990)', () {
    late TextBookTab tab;
    late List<int> navigations;

    // שם הספר (0) ← חלק א (1) ← פרק א (2), פרק ב (3) ← סעיף (4);
    // חלק ב (5) ← פרק (6), פרק (7); חלק ג (8) ← פרק (9).
    List<TocEntry> deepToc() {
      final root = TocEntry(text: 'ספר בדיקה', index: 0);
      TocEntry add(TocEntry parent, String text, int index) {
        final entry = TocEntry(
          text: text,
          index: index,
          level: parent.level + 1,
          parent: parent,
        );
        parent.children.add(entry);
        return entry;
      }

      final partA = add(root, 'חלק א', 1);
      add(partA, 'פרק א', 2);
      add(add(partA, 'פרק ב', 3), 'סעיף', 4);
      final partB = add(root, 'חלק ב', 5);
      add(partB, 'פרק ג', 6);
      add(partB, 'פרק ד', 7);
      add(add(root, 'חלק ג', 8), 'פרק ה', 9);
      return [root];
    }

    Future<void> pumpAtLine(
      WidgetTester tester,
      int line, {
      List<TocEntry>? toc,
      TextBook? textBook,
    }) async {
      navigations = [];
      final book = textBook ?? _NoTocBook();
      final state = _loadedState(
        book,
        content: [for (var i = 0; i < 10; i++) 'שורה $i'],
      ).copyWith(visibleIndices: [line], tableOfContents: toc ?? deepToc());
      final bloc = _ExportTextBookBloc(
        state,
        content: [for (var i = 0; i < 10; i++) 'שורה $i'].join('\n'),
      );
      tab = TextBookTab(book: book, index: line, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });
      await _setSurfaceSize(tester, const Size(1600, 900));
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: false,
        withGlobalShortcuts: true,
      );
      tab.lines.externalNavigator = (line) async => navigations.add(line);
      tab.lines.reportExternalLine(line);
    }

    Future<void> sendAlt(
      WidgetTester tester,
      LogicalKeyboardKey key, {
      bool shift = false,
    }) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(key);
      if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pump();
    }

    testWidgets('Alt+1 מתוך תת-כותרת עמוקה קופץ לכותרת העליונה הבאה', (
      tester,
    ) async {
      await pumpAtLine(tester, 4);
      await sendAlt(tester, LogicalKeyboardKey.digit1);
      expect(navigations, [5]);
    });

    testWidgets('Alt+Shift+1 מתוך תת-כותרת עמוקה חוזר לכותרת העליונה', (
      tester,
    ) async {
      await pumpAtLine(tester, 7);
      await sendAlt(tester, LogicalKeyboardKey.digit1, shift: true);
      expect(navigations, [5]);
    });

    testWidgets('Alt+Shift+1 על כותרת עליונה עובר לזו שלפניה', (tester) async {
      await pumpAtLine(tester, 5);
      await sendAlt(tester, LogicalKeyboardKey.digit1, shift: true);
      expect(navigations, [1]);
    });

    testWidgets('בקצוות: אין קפיצה לשם הספר ואין קפיצה אחרי האחרונה', (
      tester,
    ) async {
      await pumpAtLine(tester, 1);
      await sendAlt(tester, LogicalKeyboardKey.digit1, shift: true);
      expect(navigations, isEmpty, reason: 'שם הספר אינו כותרת עליונה');
      tab.lines.reportExternalLine(9);
      await sendAlt(tester, LogicalKeyboardKey.digit1);
      expect(navigations, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Alt+PageUp/PageDown עדיין עוברים בין כל הכותרות', (
      tester,
    ) async {
      await pumpAtLine(tester, 3);
      await sendAlt(tester, LogicalKeyboardKey.pageDown);
      // הניווט מעדכן את המיקום, ולכן PageUp חוזר מ-4 לכותרת שלפניה (3).
      await sendAlt(tester, LogicalKeyboardKey.pageUp);
      expect(navigations, [4, 3]);
    });

    testWidgets('כותרת H1 יחידה בקובץ נשארת כותרת תוכן', (tester) async {
      final root = TocEntry(text: 'פרק א', index: 2);
      root.children.add(
        TocEntry(text: 'סעיף א', index: 4, level: 2, parent: root),
      );
      await pumpAtLine(
        tester,
        1,
        toc: [root],
        textBook: _NoTocBook()..filePath = '/books/test.md',
      );
      await sendAlt(tester, LogicalKeyboardKey.digit1);
      expect(navigations, [2]);
      await sendAlt(tester, LogicalKeyboardKey.digit1);
      expect(navigations, [2]);
    });

    testWidgets('שורש מסד ישן בשורה אפס יכול לשאת שם מקוצר', (tester) async {
      final root = TocEntry(text: 'שם מקוצר', index: 0);
      root.children.add(
        TocEntry(text: 'חלק א', index: 1, level: 2, parent: root),
      );
      await pumpAtLine(tester, 2, toc: [root]);
      await sendAlt(tester, LogicalKeyboardKey.digit1, shift: true);
      await sendAlt(tester, LogicalKeyboardKey.digit1, shift: true);
      expect(navigations, [1]);
    });

    testWidgets('Alt+1 בשדה קלט אינו גולל את הספר', (tester) async {
      await pumpAtLine(tester, 4);
      final bloc = tab.bloc as _TestTextBookBloc;
      bloc.emitStateForTest(
        (bloc.state as TextBookLoaded).copyWith(showLeftPane: true),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('חיפוש'));
      await tester.pumpAndSettle();
      expect(isTextInputFocusNode(FocusManager.instance.primaryFocus), isTrue);
      await sendAlt(tester, LogicalKeyboardKey.digit1);
      await sendAlt(tester, LogicalKeyboardKey.digit1, shift: true);
      expect(navigations, isEmpty);
    });
  });

  // #8051: במעבר למסך העיון FocusRepository.requestBookContentFocus מבקש
  // פוקוס לספר שעוד נטען. Flutter שומר בקשה על צומת שלא מחובר ומבצע אותה
  // כשה-Focus של הספר נבנה, גם מתחת לחלון חיפוש / איתור פתוח.
  group('בקשת פוקוס לספר שעוד נטען (#8051)', () {
    late TextBook book;
    late _TestTextBookBloc bloc;

    Future<void> pumpLoadingBook(WidgetTester tester) async {
      book = TextBook(title: 'ספר בדיקה');
      bloc = _TestTextBookBloc(TextBookLoading(book, 0, false, const []));
      final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
      final tabsBloc = _TestTabsBloc(
        TabsState(tabs: [tab], currentTabIndex: 0),
      );
      final settingsBloc = _TestSettingsBloc(SettingsState.initial());
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await bloc.close();
        await tabsBloc.close();
        await settingsBloc.close();
        tab.dispose();
      });
      await _setSurfaceSize(tester, const Size(1200, 800));
      await _pumpTextBookScreen(
        tester,
        tab: tab,
        textBookBloc: bloc,
        tabsBloc: tabsBloc,
        settingsBloc: settingsBloc,
        focusRepository: focusRepository,
        shamorZachorDataProvider: shamorZachorDataProvider,
        shamorZachorProgressProvider: shamorZachorProgressProvider,
        bookmarkBloc: bookmarkBloc,
        personalNotesBloc: personalNotesBloc,
        tourCubit: tourCubit,
        isInCombinedView: false,
        textDirection: TextDirection.rtl,
      );
    }

    Future<void> finishLoading(WidgetTester tester) async {
      bloc.emitStateForTest(_loadedState(book));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<FocusNode> openSearchDialog(WidgetTester tester) async {
      final field = FocusNode(debugLabel: 'dialog field');
      addTearDown(field.dispose);
      unawaited(
        showDialog<void>(
          context: tester.element(find.byType(TextBookViewerBloc)),
          builder: (_) => _FocusDialog(fieldFocusNode: field),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(field.hasPrimaryFocus, isTrue);
      return field;
    }

    bool readingAreaHasFocus(WidgetTester tester) =>
        tester.widget<Focus>(_bookKeyFocus).focusNode!.hasFocus;

    for (final restoreWindowFocus in [false, true]) {
      testWidgets(
        'חלון שנפתח בזמן הטעינה שומר את הסמן כשהספר נטען '
        '(שחזור פוקוס חלון: $restoreWindowFocus)',
        (tester) async {
          await pumpLoadingBook(tester);
          focusRepository.requestBookContentFocus();
          if (restoreWindowFocus) focusRepository.restoreNowForTesting();
          final field = await openSearchDialog(tester);
          const editing = TextEditingValue(
            text: 'שלום עולם',
            selection: TextSelection.collapsed(offset: 3),
            composing: TextRange(start: 0, end: 4),
          );
          tester.testTextInput.updateEditingValue(editing);
          await tester.pump();
          final controller = tester
              .widget<EditableText>(find.byType(EditableText))
              .controller;
          expect(controller.value, editing);

          await finishLoading(tester);

          expect(field.hasPrimaryFocus, isTrue);
          expect(controller.value, editing);
          tester.testTextInput.enterText('שלום עולם וברכה');
          await tester.pump();
          expect(find.text('שלום עולם וברכה'), findsOneWidget);
        },
      );
    }

    testWidgets('בלי חלון אזור הקריאה מקבל פוקוס כשהספר נטען', (tester) async {
      await pumpLoadingBook(tester);
      focusRepository.requestBookContentFocus();

      await finishLoading(tester);

      expect(readingAreaHasFocus(tester), isTrue);
    });

    testWidgets('ספר שכבר מוצג מקבל פוקוס מיד, וחלון פתוח שומר עליו', (
      tester,
    ) async {
      await pumpLoadingBook(tester);
      await finishLoading(tester);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      expect(readingAreaHasFocus(tester), isFalse);

      focusRepository.requestBookContentFocus();
      await tester.pump();
      expect(readingAreaHasFocus(tester), isTrue);

      final field = await openSearchDialog(tester);
      focusRepository.requestBookContentFocus();
      await tester.pump();
      expect(field.hasPrimaryFocus, isTrue);
    });
  });

  testWidgets('גרירה אחת בעכבר נספרת לסיור כבחירה אחת', (tester) async {
    await Settings.setValue<String>(TourSteps.statusKey, TourSteps.completed);
    final tour = TourCubit();
    const title = 'ספר בחירות';
    final book = TextBook(title: title);
    final bloc = _TestTextBookBloc(
      _loadedState(
        book,
        content: [
          for (var i = 0; i < 4; i++)
            List.filled(12, 'מילים בשורה ארוכה $i').join(' '),
        ],
      ),
    );
    final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
    final tabsBloc = _TestTabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));
    final settingsBloc = _TestSettingsBloc(SettingsState.initial());
    final notesBloc = StubPersonalNotesBloc();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await bloc.close();
      await notesBloc.close();
      await tabsBloc.close();
      await settingsBloc.close();
      await tour.close();
      tab.dispose();
    });
    await _setSurfaceSize(tester, const Size(1200, 800));
    await _pumpTextBookScreen(
      tester,
      tab: tab,
      textBookBloc: bloc,
      tabsBloc: tabsBloc,
      settingsBloc: settingsBloc,
      focusRepository: focusRepository,
      shamorZachorDataProvider: shamorZachorDataProvider,
      shamorZachorProgressProvider: shamorZachorProgressProvider,
      bookmarkBloc: bookmarkBloc,
      personalNotesBloc: notesBloc,
      tourCubit: tour,
      isInCombinedView: false,
    );
    await tester.pumpAndSettle();

    Future<void> drag(int line) async {
      final rect = tester.getRect(find.byKey(ValueKey('html_${title}_$line')));
      final gesture = await tester.startGesture(
        Offset(rect.right - 10, rect.top + 8),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      for (var i = 0; i < 8; i++) {
        await gesture.moveBy(const Offset(-40, 0));
        await tester.pump();
      }
      await gesture.up();
      await tester.pump(const Duration(seconds: 1));
    }

    // טיפ המילון מיועד למי שסימן טקסט פעמיים; גרירה אחת היא בחירה אחת.
    await drag(0);
    expect(tour.state.activeLiveTipId, isNull);

    await drag(2);
    expect(tour.state.activeLiveTipId, LiveTipId.dictionaryContextMenuHint);
  });
}

/// חלון עם שדה, כמו חלון החיפוש / האיתור: נרשם כבעל הפוקוס בשכבת החלונות.
class _FocusDialog extends StatefulWidget {
  const _FocusDialog({required this.fieldFocusNode});

  final FocusNode fieldFocusNode;

  @override
  State<_FocusDialog> createState() => _FocusDialogState();
}

class _FocusDialogState extends State<_FocusDialog>
    with DialogFocusRestorerMixin {
  @override
  void initState() {
    super.initState();
    registerDialogFocusRestorer(widget.fieldFocusNode);
  }

  @override
  Widget build(BuildContext context) => Dialog(
    child: Material(
      child: TextField(focusNode: widget.fieldFocusNode, autofocus: true),
    ),
  );
}

/// ה-Focus של מסך הספר שמטפל בקיצורי הספר.
final _bookKeyFocus = find.byWidgetPredicate(
  (widget) => widget is Focus && widget.child is Scaffold,
);

Future<void> _pumpTextBookScreen(
  WidgetTester tester, {
  required TextBookTab tab,
  required TextBookBloc textBookBloc,
  required TabsBloc tabsBloc,
  required SettingsBloc settingsBloc,
  required FocusRepository focusRepository,
  required ShamorZachorDataProvider shamorZachorDataProvider,
  required ShamorZachorProgressProvider shamorZachorProgressProvider,
  required BookmarkBloc bookmarkBloc,
  required PersonalNotesBloc personalNotesBloc,
  required TourCubit tourCubit,
  required bool isInCombinedView,
  TextDirection textDirection = TextDirection.ltr,
  AppWindowKeys? windowKeys,
  AppWindowGeometry? geometry,
  WindowFullscreenCubit? fullscreenCubit,
  bool withGlobalShortcuts = false,
  VoidCallback? onFindRefRequested,
  bool withPaneDragHandle = false,
  ThemeData? theme,
  TextScaler? textScaler,
  ValueListenable<bool>? visible,
}) async {
  // openBook (מסלול פתיחת נוסח) קורא גם ל-HistoryBloc ול-NavigationBloc.
  final historyBloc = _TestHistoryBloc();
  final navigationBloc = _TestNavigationBloc();
  addTearDown(() async {
    await historyBloc.close();
    await navigationBloc.close();
  });

  Widget viewer = TextBookViewerBloc(
    tab: tab,
    isInCombinedView: isInCombinedView,
    openBookCallback: (_) {},
  );
  if (withPaneDragHandle) {
    viewer = PaneDragHandleScope(pane: tab, enabled: true, child: viewer);
  }
  final shortcuts = withGlobalShortcuts
      ? KeyboardShortcuts(
          onFindRefRequested: onFindRefRequested ?? () {},
          child: viewer,
        )
      : viewer;
  // כמו במסך העיון: TickerMode מכבה כרטיסיית רקע.
  final screen = visible == null
      ? shortcuts
      : ValueListenableBuilder<bool>(
          valueListenable: visible,
          builder: (context, enabled, child) =>
              TickerMode(enabled: enabled, child: child!),
          child: shortcuts,
        );
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<FocusRepository>.value(value: focusRepository),
        Provider<PluginSystemBloc>.value(value: _PluginSystemBloc()),
        Provider<SettingsRepository>.value(value: _FakeSettingsRepository()),
        ChangeNotifierProvider<ShamorZachorDataProvider>.value(
          value: shamorZachorDataProvider,
        ),
        ChangeNotifierProvider<ShamorZachorProgressProvider>.value(
          value: shamorZachorProgressProvider,
        ),
      ],
      child: MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: textBookBloc),
          BlocProvider<TabsBloc>.value(value: tabsBloc),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<BookmarkBloc>.value(value: bookmarkBloc),
          BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
          BlocProvider<TourCubit>.value(value: tourCubit),
          BlocProvider<HistoryBloc>.value(value: historyBloc),
          BlocProvider<NavigationBloc>.value(value: navigationBloc),
          if (fullscreenCubit != null)
            BlocProvider<WindowFullscreenCubit>.value(value: fullscreenCubit),
        ],
        child: MaterialApp(
          navigatorKey: windowKeys?.navigator,
          theme: theme,
          builder: (context, child) {
            final directed = Directionality(
              textDirection: textDirection,
              child: child!,
            );
            return textScaler == null
                ? directed
                : MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(textScaler: textScaler),
                    child: directed,
                  );
          },
          home: windowKeys == null
              ? screen
              : AppWindowScope(
                  controller: _PluginWindow(),
                  geometry: geometry ?? _PluginWindow(),
                  keys: windowKeys,
                  child: fullscreenCubit == null
                      ? screen
                      : WindowFullscreenTopBarScope(child: screen),
                ),
        ),
      ),
    ),
  );

  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> _setSurfaceSize(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

TextBookLoaded _loadedState(
  TextBook book, {
  bool showSplitView = false,
  List<String> content = const ['שורה א', 'שורה ב', 'שורה ג'],
  BookProtection protection = BookProtection.none,
  int? selectedIndex = 0,
}) {
  return TextBookLoaded(
    book: book,
    protection: protection,
    showLeftPane: false,
    content: content,
    fontSize: 18,
    showSplitView: showSplitView,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: const <Link>[],
    visibleLinks: const <Link>[],
    linksByLine: const {},
    tableOfContents: const [],
    removeNikud: false,
    removePunctuation: false,
    visibleIndices: const [0],
    selectedIndex: selectedIndex,
    searchText: '',
    currentTitle: 'סימן א',
    searchMode: SearchMode.exact,
  );
}

class _TestTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TestTextBookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) => receivedEvents.add(event));
  }

  final List<TextBookEvent> receivedEvents = [];

  void emitStateForTest(TextBookState state) => emit(state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// כמו [_TestTextBookBloc], ובנוסף מעדכן את הקטע הנבחר כמו ה-bloc האמיתי.
class _SelectingTextBookBloc extends _TestTextBookBloc {
  _SelectingTextBookBloc(super.initialState) {
    on<UpdateSelectedIndex>((event, emit) {
      final current = state;
      if (current is TextBookLoaded) {
        emit(current.copyWith(selectedIndex: event.index));
      }
    });
  }
}

class _ExportTextBookBloc extends _TestTextBookBloc {
  _ExportTextBookBloc(super.initialState, {required String content})
    : _repository = _FakeTextBookRepository(content);

  final TextBookRepository _repository;

  @override
  TextBookRepository get repository => _repository;
}

class _FakeSettingsRepository extends Fake implements SettingsRepository {
  @override
  bool hasProtectedModePassword() => false;
}

class _FakeTextBookRepository extends Fake implements TextBookRepository {
  _FakeTextBookRepository(this.content);

  final String content;

  @override
  Future<String> getBookContent(TextBook book) async => content;
}

class _CapturingFilePicker extends FilePickerPlatform
    with MockPlatformInterfaceMixin {
  Uint8List? bytes;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    String mimeType = 'application/octet-stream',
    String? dialogTitle,
    String? initialDirectory,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileSaving,
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    this.bytes = bytes;
    return null;
  }
}

class _TestSettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _TestSettingsBloc(super.initialState) {
    on<SettingsEvent>((event, emit) {
      if (event is UpdateFullscreenAutoHideToolbar) {
        emit(state.copyWith(fullscreenAutoHideToolbar: event.autoHide));
      }
    });
  }

  void emitStateForTest(SettingsState state) => emit(state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestTabsBloc extends Cubit<TabsState> implements TabsBloc {
  _TestTabsBloc(super.initialState);

  final List<TabsEvent> receivedEvents = [];

  @override
  void add(TabsEvent event) => receivedEvents.add(event);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestBookmarkBloc extends Cubit<BookmarkState> implements BookmarkBloc {
  _TestBookmarkBloc() : super(BookmarkState.initial());

  final List<int> addedIndices = [];
  final List<ReadingAnchor?> addedAnchors = [];

  @override
  bool addBookmark({
    required String ref,
    required Book book,
    required int index,
    List<String>? commentatorsToShow,
    BookmarkTargetKind targetKind = BookmarkTargetKind.book,
    String? label,
    String? workspaceId,
    ReadingAnchor? readingAnchor,
  }) {
    addedIndices.add(index);
    addedAnchors.add(readingAnchor);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// תוכן עניינים ריק לספר, כדי ש-refFromIndex לא יפנה לקבצים.
class _NoTocBook extends TextBook {
  _NoTocBook() : super(title: 'ספר בדיקה', id: 7);

  @override
  Future<List<TocEntry>> get tableOfContents async => const [];
}

class _PdfMappingBook extends TextBook {
  _PdfMappingBook() : super(title: 'ספר בדיקה');

  @override
  Future<List<TocEntry>> get tableOfContents async => [
    TocEntry(text: 'פרק א', index: 0, level: 1),
    TocEntry(text: 'פרק ב', index: 10, level: 1),
  ];
}

class _TestHistoryBloc extends Cubit<HistoryState> implements HistoryBloc {
  _TestHistoryBloc() : super(HistoryInitial());

  @override
  void add(HistoryEvent event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestNavigationBloc extends Cubit<NavigationState>
    implements NavigationBloc {
  _TestNavigationBloc()
    : super(const NavigationState(currentScreen: Screen.reading));

  @override
  void add(NavigationEvent event) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeShamorZachorDataProvider extends ShamorZachorDataProvider {
  _FakeShamorZachorDataProvider();

  @override
  bool get hasData => bookDetails != null;

  BookDetails? bookDetails;

  @override
  (BookDetails, String, String)? getBookById(int bookId) =>
      bookDetails?.id == bookId
      ? (bookDetails!, 'ירושלמי יבמות', 'תלמוד ירושלמי')
      : null;

  @override
  Future<void> ensureLoaded() async {}
}

class _FakeShamorZachorProgressProvider extends ShamorZachorProgressProvider {
  _FakeShamorZachorProgressProvider();

  final Map<(int, int), PageProgress> markedItems = {};

  @override
  PageProgress getProgressForItemById(
    int bookId,
    int absoluteIndex, {
    BookDetails? bookDetails,
  }) => markedItems[(bookId, absoluteIndex)] ?? PageProgress();

  @override
  Future<void> updateProgressById(
    int bookId,
    int absoluteIndex,
    String columnName,
    bool value,
    BookDetails bookDetails, {
    bool isBulkUpdate = false,
    bool Function()? isCurrent,
  }) async {
    (markedItems[(bookId, absoluteIndex)] ??= PageProgress()).setProperty(
      columnName,
      value,
    );
  }

  @override
  Future<void> ensureLoaded() async {}
}

class _TrackedBook extends TextBook {
  _TrackedBook() : super(title: 'ירושלמי יבמות', id: 3369);

  final details = BookDetails(
    id: 3369,
    contentType: 'הלכה',
    parts: const [],
    sections: [
      BookSection(
        id: 'book',
        title: 'ירושלמי יבמות',
        level: 1,
        startPage: 0,
        endPage: 14,
        children: [
          for (final (chapter, start, end) in [
            ('ט', 1, 4),
            ('י', 5, 10),
            ('יא', 11, 14),
          ])
            BookSection(
              id: chapter,
              title: 'פרק $chapter',
              level: 2,
              startPage: start,
              endPage: end,
              children: [
                BookSection(
                  id: '$chapter:א',
                  title: 'הלכה א',
                  level: 3,
                  startPage: start + 1,
                  endPage: chapter == 'יא' ? end : (start + end) ~/ 2,
                ),
                if (chapter != 'יא')
                  BookSection(
                    id: '$chapter:ג',
                    title: 'הלכה ג',
                    level: 3,
                    startPage: (start + end) ~/ 2 + 1,
                    endPage: end,
                  ),
              ],
            ),
        ],
      ),
    ],
  );

  @override
  Future<List<TocEntry>> get tableOfContents async {
    TocEntry convert(BookSection section, [TocEntry? parent]) {
      final entry = TocEntry(
        text: section.title,
        index: section.startPage,
        level: section.level,
        parent: parent,
      );
      entry.children = [
        for (final child in section.children) convert(child, entry),
      ];
      return entry;
    }

    return [for (final section in details.sections!) convert(section)];
  }
}

class _MemoryCacheProvider extends CacheProvider {
  final Map<String, Object?> _values = {};

  @override
  bool containsKey(String key) => _values.containsKey(key);

  @override
  Set getKeys() => _values.keys.toSet();

  @override
  bool? getBool(String key, {bool? defaultValue}) =>
      _values[key] as bool? ?? defaultValue;

  @override
  double? getDouble(String key, {double? defaultValue}) =>
      _values[key] as double? ?? defaultValue;

  @override
  int? getInt(String key, {int? defaultValue}) =>
      _values[key] as int? ?? defaultValue;

  @override
  String? getString(String key, {String? defaultValue}) =>
      _values[key] as String? ?? defaultValue;

  @override
  T? getValue<T>(String key, {T? defaultValue}) {
    final value = _values[key];
    if (value is T) {
      return value;
    }
    return defaultValue;
  }

  @override
  Future<void> init() async {}

  @override
  Future<void> remove(String key) async {
    _values.remove(key);
  }

  @override
  Future<void> removeAll() async {
    _values.clear();
  }

  @override
  Future<void> setBool(String key, bool? value) async {
    _values[key] = value;
  }

  @override
  Future<void> setDouble(String key, double? value) async {
    _values[key] = value;
  }

  @override
  Future<void> setInt(String key, int? value) async {
    _values[key] = value;
  }

  @override
  Future<void> setObject<T>(String key, T? value) async {
    _values[key] = value;
  }

  @override
  Future<void> setString(String key, String? value) async {
    _values[key] = value;
  }
}

class _PluginWindow extends Fake
    implements AppWindowController, AppWindowGeometry {}

class _RecordingGeometry extends Fake implements AppWindowGeometry {
  final List<String> calls = [];

  @override
  Future<void> setFullScreen(bool value) async =>
      calls.add('fullScreen:$value');

  @override
  Future<void> setTitleBarStyle(
    TitleBarStyle style, {
    required bool windowButtonVisibility,
  }) async => calls.add('titleBar');
}

class _PluginRepository extends Fake implements PluginRegistryRepository {
  @override
  Future<bool> getIsEnabled(String pluginId) async => true;
  @override
  Future<bool?> getPermission(String pluginId, String permission) async => true;
}

class _PluginController extends Fake implements InAppWebViewController {
  final List<String> events = [];

  @override
  Future<void> resume() async {}

  @override
  Future<void> pause() async {}
  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async {
    events.add(source);
    return null;
  }
}

class _PluginSystemBloc extends Fake implements PluginSystemBloc {
  @override
  get toolbarRegistry => null;
  @override
  get declarativeHost => null;
}
