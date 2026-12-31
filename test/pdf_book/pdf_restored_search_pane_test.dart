import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:material_ui/material_ui.dart' as mui;
import 'package:otzaria/models/books.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/pdf_book/view/pdf_book_screen.dart';
import 'package:otzaria/pdf_book/view/pdf_commentary_panel.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_bloc.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_event.dart' as pdf_events;
import 'package:otzaria/pdf_book/view/pdf_search_screen.dart';
import 'package:otzaria/pdf_book/view/pdf_thumbnails_screen.dart';
import 'package:otzaria/pdf_book/utils/centered_text_search_session.dart';
import 'package:otzaria/pdf_book/utils/pdf_font_fallback.dart';
import 'package:otzaria/pdf_book/view/pdf_outlines_screen.dart';
import 'package:otzaria/search/in_book_search_preferences.dart';
import 'package:otzaria/tabs/models/reading_tab_search_state.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import '../helpers/memory_settings_cache.dart';
import '../helpers/pdf_non_embedded_hebrew_fixture.dart';
import '../test_helpers/empty_tabs_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory directory;
  final originalModulePath = Pdfrx.pdfiumModulePath;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    directory = Directory.systemTemp.createTempSync(
      'otzaria-pdf-restored-search-',
    );
    final moduleName = Platform.isWindows
        ? 'pdfium.dll'
        : Platform.isMacOS
        ? 'libpdfium_dart.dylib'
        : 'libpdfium.so';
    Pdfrx.pdfiumModulePath = File(
      'build/native_assets/${Platform.operatingSystem}/$moduleName',
    ).absolute.path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => directory.path);
  });

  tearDown(() {
    Pdfrx.pdfiumModulePath = originalModulePath;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  Future<void> settle(
    WidgetTester tester,
    int rounds, {
    bool advanceClock = true,
  }) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(
        advanceClock ? const Duration(milliseconds: 50) : Duration.zero,
      );
    }
  }

  Future<PdfBookTab> openRestored(
    WidgetTester tester,
    String query, {
    double width = 1600,
    bool withOutline = false,
    bool initiallyOpen = false,
    String? lateFontFace,
    Widget Function(Widget)? wrapScreen,
    void Function(PdfBookTab, TabsBloc)? afterMount,
  }) async {
    tester.view.physicalSize = Size(width, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final file = File('${directory.path}/book.pdf');
    final book = PdfBook(title: 'ספר בדיקה', path: file.path);
    await tester.runAsync(() async {
      await pdfrxFlutterInitialize();
      if (lateFontFace != null) {
        await file.writeAsBytes(
          nonEmbeddedHebrewPdf(
            '$lateFontFace${directory.path.hashCode}',
            blankLeadingPages: 8,
            fixedPitch: false,
          ),
        );
        await PdfBookPerBookSettings(
          activeCommentators: ['מפרש שמור'],
        ).save(book);
        final listenable = PdfFontFallback.documentRef(file.path)
            .resolveListenable();
        addTearDown(listenable.addListener(() {}));
        await listenable.load();
        return;
      }
      final font = pw.Font.ttf(
        File(
          'fonts/FrankRuehlCLM-Medium.ttf',
        ).readAsBytesSync().buffer.asByteData(),
      );
      final pdf = pw.Document()
        ..addPage(
          pw.Page(
            build: (_) => pw.Column(
              children: [
                if (withOutline) pw.Header(text: 'Navigation section'),
                pw.Text('page zero page pageboy'),
                pw.Text(
                  'שָׁלוֹם שלום שלוםשלום',
                  style: pw.TextStyle(font: font),
                  textDirection: pw.TextDirection.rtl,
                ),
              ],
            ),
          ),
        );
      await file.writeAsBytes(await pdf.save());
    });
    final saved = PdfBookTab(
      book: book,
      pageNumber: 1,
      searchText: query,
    );
    final tab = PdfBookTab.fromJson(saved.toJson());
    saved.dispose();
    tab.showLeftPane.value = initiallyOpen;
    DataRepository.instance.library = Future.value(
      Library(categories: const []),
    );
    final tabsBloc = TabsBloc(repository: EmptyTabsRepository());
    tabsBloc.emit(TabsState(tabs: [tab], currentTabIndex: 0));
    final settings = _SettingsBloc();
    final tour = TourCubit();
    addTearDown(tabsBloc.close);
    addTearDown(settings.close);
    addTearDown(tour.close);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          mui.DefaultMaterialLocalizations.delegate,
        ],
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<TourCubit>.value(value: tour),
          ],
          child:
              wrapScreen?.call(PdfBookScreen(tab: tab)) ??
              PdfBookScreen(tab: tab),
        ),
      ),
    );
    if (afterMount != null) {
      afterMount(tab, tabsBloc);
      await tester.pump();
    }
    addTearDown(() async {
      final document = tab.pdfViewerController.isReady
          ? tab.pdfViewerController.document
          : null;
      await tester.pumpWidget(const SizedBox.shrink());
      if (document != null) await tester.runAsync(document.dispose);
    });
    await settle(tester, 30, advanceClock: lateFontFace == null);
    expect(tab.showLeftPane.value, initiallyOpen);
    return tab;
  }

  PdfTextSearchSession searcherOf(WidgetTester tester) {
    final dynamic screen = tester.state(find.byType(PdfBookScreen));
    return screen.textSearcher as PdfTextSearchSession;
  }

  for (final initiallyOpen in [false, true]) {
    testWidgets('רענון גופן שומר פוקוס ובחירה בלשונית (ניווט=$initiallyOpen)', (
      tester,
    ) async {
      final peerFocus = FocusNode();
      addTearDown(peerFocus.dispose);
      final tab = await openRestored(
        tester,
        '',
        initiallyOpen: initiallyOpen,
        lateFontFace: 'OtzariaReaderLater${initiallyOpen ? 'Open' : 'Closed'}',
        wrapScreen: (screen) => Row(
          children: [
            SizedBox(
              width: 300,
              child: Material(child: TextField(focusNode: peerFocus)),
            ),
            Expanded(child: screen),
          ],
        ),
      );
      final controller = tab.pdfViewerController;
      final original = controller.document;
      expect(original.pages.last.isLoaded, isFalse);
      expect(tab.activeCommentators, ['מפרש שמור']);
      tab.activeCommentators
        ..clear()
        ..add('מפרש נבחר');
      peerFocus.requestFocus();
      await tester.pump();
      expect(peerFocus.hasFocus, isTrue);

      await tester.runAsync(() async {
        unawaited(original.loadPageMetadata(pageNumbers: [9]));
      });
      await settle(tester, 30);

      expect(controller.document, isNot(same(original)));
      expect(
        [peerFocus.hasFocus, ...tab.activeCommentators],
        [true, 'מפרש נבחר'],
      );
    });
  }

  testWidgets('בחירת הדגשה מתקדמת שורדת בנייה מחדש של אותו טאב', (
    tester,
  ) async {
    final mount = ValueNotifier(0);
    addTearDown(mount.dispose);
    final tab = await openRestored(
      tester,
      '',
      wrapScreen: (screen) => ValueListenableBuilder<int>(
        valueListenable: mount,
        builder: (_, value, _) => KeyedSubtree(
          key: ValueKey(value),
          child: screen,
        ),
      ),
    );
    final first = searcherOf(tester) as CenteredTextSearchSession;
    first.startPageHighlights('page');
    await settle(tester, 10);
    final matches = first.pageHighlights(1)!;
    expect(matches, hasLength(3));
    final selected = first.goToPageHighlight(matches[1]);
    await settle(tester, 6);
    await selected;
    expect(tab.pdfSearchPageHighlight!.start, matches[1].start);
    mount.value++;
    await settle(tester, 30);
    final restored = searcherOf(tester) as CenteredTextSearchSession;
    expect(restored, isNot(same(first)));
    restored.startPageHighlights('page');
    await settle(tester, 10);
    expect(restored.pageHighlightAnchor!.start, matches[1].start);
    final next = restored.navigatePageHighlight(forward: true);
    await settle(tester, 6);
    await next;
    expect(tab.pdfSearchPageHighlight!.start, matches[2].start);
  });

  testWidgets('טעינת סימניות אינה חוטפת פוקוס מחלונית שהופעלה בינתיים', (
    tester,
  ) async {
    final peerFocus = FocusNode();
    addTearDown(peerFocus.dispose);
    final tab = await openRestored(
      tester,
      '',
      withOutline: true,
      initiallyOpen: true,
      wrapScreen: (screen) => Row(
        children: [
          SizedBox(
            width: 300,
            child: Material(child: TextField(focusNode: peerFocus)),
          ),
          Expanded(child: screen),
        ],
      ),
      afterMount: (tab, tabsBloc) {
        expect(tab.outline.value, isNull);
        final peer = PdfBookTab(book: tab.book, pageNumber: 1);
        tabsBloc.emit(
          TabsState(
            tabs: [CombinedTab(rightTab: peer, leftTab: tab)],
            currentTabIndex: 0,
            rawActivePane: peer,
          ),
        );
        peerFocus.requestFocus();
      },
    );
    final outline = find.byType(OutlineView);
    expect(
      find.descendant(of: outline, matching: find.byType(OtzariaSearchField)),
      findsOneWidget,
    );
    expect(tester.widget<OutlineView>(outline).focusNode.hasFocus, isFalse);
    expect(peerFocus.hasFocus, isTrue);
    final tabsBloc = tester.element(outline).read<TabsBloc>();
    tabsBloc.emit(
      tabsBloc.state.copyWith(activePane: ActivePaneUpdate.set(tab)),
    );
    await settle(tester, 4);
    await tester.tap(
      find.descendant(
        of: outline,
        matching: find.byType(OtzariaSearchField),
      ),
    );
    await tester.pump();
    expect(tester.widget<OutlineView>(outline).focusNode.hasFocus, isTrue);
  });

  for (final width in [360.0, 1600.0]) {
    for (final initiallyOpen in [false, true]) {
      testWidgets('ניווט PDF קבוע ומיקוד בטוח: $width, פתוח=$initiallyOpen', (
        tester,
      ) async {
        final tab = await openRestored(
          tester,
          '',
          width: width,
          withOutline: true,
          initiallyOpen: initiallyOpen,
        );
        if (!initiallyOpen) {
          expect(tester.testTextInput.isVisible, isFalse);
          await tester.tap(find.byType(NavPanelToggleButton));
          await settle(tester, 8);
        }
        final outline = find.byType(OutlineView);
        final field = find.descendant(
          of: outline,
          matching: find.byType(OtzariaSearchField),
        );
        expect(field.hitTestable(), findsOneWidget);
        expect(
          tester.widget<OutlineView>(outline).focusNode.hasFocus,
          width >= 600,
        );
        if (width < 600) expect(tester.testTextInput.isVisible, isFalse);

        final controller = tester
            .widget<TabBarView>(
              find.byType(TabBarView).first,
            )
            .controller!;
        controller.index = 1;
        await settle(tester, 4);
        final searchField = find.descendant(
          of: find.byType(PdfBookSearchView),
          matching: find.byType(EditableText),
        );
        expect(
          tester.widget<EditableText>(searchField).focusNode.hasFocus,
          isTrue,
        );
        controller.index = 0;
        await settle(tester, 4);
        expect(
          tester.widget<OutlineView>(outline).focusNode.hasFocus,
          width >= 600,
        );

        await tester.tap(find.byType(NavPanelToggleButton));
        await settle(tester, 4);
        expect(tab.showLeftPane.value, isFalse);
        expect(
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<OtzariaSearchField>(),
          isNull,
        );
      });
    }
  }

  for (final (query, wholeWord, matches) in [
    ('/page/', true, 2),
    ('page', true, 3),
    ('page', false, 3),
    ('שלום', true, 2),
    ('שָׁלוֹם', true, 2),
    ('שלום', false, 4),
  ]) {
    testWidgets('restored closed PDF searches $query (wholeWord=$wholeWord)', (
      tester,
    ) async {
      await InBookSearchPreferences.saveWholeWord(wholeWord);
      final tab = await openRestored(tester, query);
      final searcher = searcherOf(tester);
      expect(searcher.isSearching, isFalse);
      expect(searcher.pattern, isA<RegExp>());
      expect(searcher.matches, hasLength(matches));
      expect(
        TickerMode.valuesOf(
          tester.element(find.byType(PdfBookSearchView)),
        ).enabled,
        isFalse,
      );
      final editable = tester.widget<EditableText>(
        find.byType(EditableText).first,
      );
      expect(editable.focusNode.hasFocus, isFalse);
      final before = tab.searchController.text;
      await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
      expect(tab.searchController.text, before);
    });
  }

  testWidgets(
    'opening, navigation tab and closing preserve the search session',
    (tester) async {
      final tab = await openRestored(tester, '/page/');
      final view = tester.state(find.byType(PdfBookSearchView));
      final searcher = searcherOf(tester);
      final pattern = searcher.pattern;
      final matches = searcher.matches;
      final session = searcher.searchSession;
      final navigation = searcher.goToMatchOfIndex(1);
      await settle(tester, 8);
      await navigation;
      await tester.tap(find.byType(NavPanelToggleButton));
      await settle(tester, 8);
      expect(tester.state(find.byType(PdfBookSearchView)), same(view));
      expect(searcher.currentIndex, 1);
      final editable = tester.widget<EditableText>(
        find.byType(EditableText).first,
      );
      expect(editable.focusNode.hasFocus, isTrue);
      expect(searcher.pattern, same(pattern));
      expect(searcher.matches, same(matches));
      expect(searcher.searchSession, session);
      expect(
        TickerMode.valuesOf(
          tester.element(find.byType(PdfBookSearchView)),
        ).enabled,
        isTrue,
      );
      final settings =
          tester.element(find.byType(PdfBookScreen)).read<SettingsBloc>()
              as _SettingsBloc;
      settings.emit(settings.state.copyWith(sidebarWidth: 340));
      await settle(tester, 4);
      expect(tester.state(find.byType(PdfBookSearchView)), same(view));
      expect(searcher.currentIndex, 1);
      expect(searcher.searchSession, session);
      final tabs = find.byType(TabBarView).first;
      final controller = tester.widget<TabBarView>(tabs).controller!;
      controller.index = 0;
      await settle(tester, 8);
      await tester.tap(find.byType(NavPanelToggleButton));
      await settle(tester, 8);
      tab.applyIncomingSearchConfiguration(
        const ReadingTabSearchState(searchText: '/zero/'),
      );
      await settle(tester, 12);
      expect(tab.showLeftPane.value, isFalse);
      expect(searcher.matches, hasLength(1));
      controller.index = 1;
      await settle(tester, 8);
      expect(
        tester.state(find.byType(PdfBookSearchView, skipOffstage: false)),
        same(view),
      );
      expect((searcher.pattern as RegExp).pattern, contains('zero'));
    },
  );

  testWidgets('switching a tab of the right pane does not rebuild the screen', (
    tester,
  ) async {
    await openRestored(tester, '/page/');
    tester
        .element(find.byType(PdfBookSearchView))
        .read<PdfBookBloc>()
        .add(const pdf_events.ToggleRightPane(show: true));
    await settle(tester, 6);
    final panel = tester.widget<PdfCommentaryPanel>(
      find.byType(PdfCommentaryPanel),
    );
    var screenBuilds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is PdfBookScreen) screenBuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    panel.onTabChanged!(1);
    await tester.pump();
    panel.onTabChanged!(2);
    await tester.pump();
    debugOnRebuildDirtyWidget = null;
    expect(screenBuilds, 0);
  });

  testWidgets('switching a tab of the left pane does not rebuild the screen', (
    tester,
  ) async {
    await openRestored(tester, '', initiallyOpen: true);
    final controller = tester
        .widget<NavPanelTabHeader>(find.byType(NavPanelTabHeader))
        .controller;
    // דף שלא על המסך לא נבנה, ואז אין מה לבדוק בו.
    bool thumbnailsOpen() => tester
        .widgetList<ThumbnailsView>(find.byType(ThumbnailsView))
        .any((view) => view.isPaneOpen);
    expect(thumbnailsOpen(), isFalse);
    var screenBuilds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is PdfBookScreen) screenBuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    for (final index in [2, 1, 0]) {
      controller.index = index;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(thumbnailsOpen(), index == 2, reason: 'tab $index');
    }
    debugOnRebuildDirtyWidget = null;
    expect(screenBuilds, 0);
  });

  testWidgets('opening then closing before a frame keeps focus on the PDF', (
    tester,
  ) async {
    final tab = await openRestored(tester, '/page/');
    final bloc = tester
        .element(find.byType(PdfBookSearchView))
        .read<PdfBookBloc>();
    bloc.add(const pdf_events.ToggleLeftPane(true));
    await tester.idle();
    bloc.add(const pdf_events.ToggleLeftPane(false));
    await tester.idle();
    await settle(tester, 4);
    expect(tab.showLeftPane.value, isFalse);
    final editable = tester.widget<EditableText>(
      find.byType(EditableText).first,
    );
    expect(editable.focusNode.hasFocus, isFalse);
    final before = tab.searchController.text;
    await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
    expect(tab.searchController.text, before);
  });

  testWidgets('a new query starts search in an initially lazy closed pane', (
    tester,
  ) async {
    final tab = await openRestored(tester, '');
    expect(find.byType(PdfBookSearchView), findsNothing);
    expect(searcherOf(tester).pattern, isNull);
    tab.applyIncomingSearchConfiguration(
      const ReadingTabSearchState(searchText: '/page/'),
    );
    await settle(tester, 20);
    expect(tab.showLeftPane.value, isFalse);
    expect(find.byType(PdfBookSearchView), findsOneWidget);
    expect(searcherOf(tester).matches, hasLength(2));
  });
}

class _SettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _SettingsBloc() : super(SettingsState.initial()) {
    on<SettingsEvent>((event, _) => events.add(event));
  }

  final events = <SettingsEvent>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
