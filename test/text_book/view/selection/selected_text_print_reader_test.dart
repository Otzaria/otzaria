import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_bloc.dart';
import 'package:otzaria/bookmarks/bloc/bookmark_state.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/messages/pdf_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/divine_names/repository/divine_names_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/printing/view/printing_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/repository/book_notes_repository.dart';
import 'package:otzaria/text_book/services/reader_selection_copy_service.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/text_book/view/selection/selected_text_drag.dart';
import 'package:otzaria/text_book/view/text_book_screen.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_data_provider.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_progress_provider.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:provider/provider.dart';

import '../../../helpers/printing_raster_idle.dart';
import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_navigation_bloc.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';
import '../../../test_helpers/stub_tabs_bloc.dart';

const _content = ['before <b>chosen words</b> after', 'later choice'];

class _Book extends TextBook {
  _Book()
    : super(
        title: 'original book',
        id: 7,
        categoryId: 12,
        source: BookSource.attached('catalog-a'),
        versionTitle: 'edition-a',
      );

  @override
  Future<List<TocEntry>> get tableOfContents async => const [];
}

class _TextBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TextBloc(TextBookLoaded super.initialState)
    : repository = _TextRepository(initialState.content) {
    on<TextBookEvent>((event, emit) {});
  }

  void show(TextBookLoaded next) => emit(next);

  @override
  final TextBookRepository repository;
  Future<void>? closing;

  @override
  Future<void> close() => closing = super.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TextRepository implements TextBookRepository {
  _TextRepository(this.content);

  final List<String> content;

  @override
  Future<String> getBookContent(TextBook book) async => content.join('\n');

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SettingsRepository implements SettingsRepository {
  @override
  bool hasProtectedModePassword() => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Bookmarks extends Cubit<BookmarkState> implements BookmarkBloc {
  _Bookmarks() : super(BookmarkState.initial());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ShamorData extends ShamorZachorDataProvider {
  @override
  bool get hasData => false;

  @override
  Future<void> ensureLoaded() async {}
}

class _ShamorProgress extends ShamorZachorProgressProvider {
  @override
  Future<void> ensureLoaded() async {}
}

TextBookLoaded _state(
  bool pageShape,
  BookProtection protection,
  List<String> content,
) => TextBookLoaded(
  book: _Book(),
  content: content,
  protection: protection,
  showLeftPane: false,
  fontSize: 18,
  showSplitView: false,
  showPageShapeView: pageShape,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const [],
  visibleLinks: const [],
  linksByLine: const {},
  tableOfContents: const [],
  visibleIndices: List.generate(content.length, (index) => index),
  selectedIndex: null,
  searchText: '',
  displayPolicy: TextDisplayPolicy.empty.merged(
    TextDisplayBookClass.general,
    TextDisplaySlot(
      target: TextTarget.body,
      view: pageShape ? TextView.pageShape : TextView.regular,
      channel: TextChannel.export,
    ),
    const TextDisplayPatch(
      nikud: MarkVisibility.hide,
      punctuation: MarkVisibility.hide,
      anchorMarkers: MarkVisibility.hide,
    ),
  ),
);

Future<void> _finishClose(WidgetTester tester, Future<void> operation) async {
  var done = false;
  final completed = operation.then((_) => done = true);
  for (var i = 0; i < 100 && !done; i++) {
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
  expect(done, isTrue, reason: 'All fixture owners must finish closing.');
  await completed;
}

Future<_TextBloc> _pumpReader(
  WidgetTester tester, {
  required bool pageShape,
  bool preview = false,
  bool mainText = true,
  double width = 1600,
  BookProtection protection = BookProtection.none,
  List<String> content = _content,
}) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  tester.view.physicalSize = Size(width, content.length > 3 ? 6000 : 1200);
  tester.view.devicePixelRatio = 1;
  final state = _state(pageShape, protection, content);
  final bloc = _TextBloc(state);
  final settings = StubSettingsBloc(SettingsState.initial());
  final notes = StubPersonalNotesBloc();
  final tab = TextBookTab(book: state.book, index: 0, blocOverride: bloc);
  final tabs = StubTabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));
  final navigation = StubNavigationBloc();
  final bookmarks = _Bookmarks();
  final tour = TourCubit();
  final focus = FocusRepository()..resetForTesting();
  final shamor = _ShamorData();
  final progress = _ShamorProgress();
  addTearDown(() async {
    UiSnack.hide();
    try {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await drainPrintingRasterQueue(tester);
    } finally {
      tab.dispose();
      await _finishClose(
        tester,
        Future.wait([
          bloc.closing ?? Future<void>.value(),
          settings.close(),
          notes.close(),
          tabs.close(),
          navigation.close(),
          bookmarks.close(),
          tour.close(),
        ]),
      );
      shamor.dispose();
      progress.dispose();
      focus.resetForTesting();
      tester.view.reset();
      debugDefaultTargetPlatformOverride = null;
    }
  });
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<FocusRepository>.value(value: focus),
        ChangeNotifierProvider<ShamorZachorDataProvider>.value(value: shamor),
        ChangeNotifierProvider<ShamorZachorProgressProvider>.value(
          value: progress,
        ),
        RepositoryProvider<SettingsRepository>.value(
          value: _SettingsRepository(),
        ),
      ],
      child: MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: bloc),
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<PersonalNotesBloc>.value(value: notes),
          BlocProvider<TabsBloc>.value(value: tabs),
          BlocProvider<NavigationBloc>.value(value: navigation),
          BlocProvider<BookmarkBloc>.value(value: bookmarks),
          BlocProvider<TourCubit>.value(value: tour),
        ],
        child: MaterialApp(
          navigatorKey: navigatorKey,
          locale: const Locale('he'),
          supportedLocales: const [Locale('he'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          // Keep the existing PDF/Word fixture's settings-panel text scale.
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(0.5),
            ),
            child: child!,
          ),
          home: preview || !mainText
              ? Scaffold(
                  body: pageShape
                      ? SimpleTextViewer(
                          content: content,
                          fontSize: 18,
                          openBookCallback: (_) {},
                          isMainText: mainText,
                          tab: tab,
                          bookTitle: mainText ? null : 'commentary',
                        )
                      : CombinedView(
                          data: content,
                          openBookCallback: (_) {},
                          openLeftPaneTab: (_, {searchText}) {},
                          textSize: 18,
                          showCommentaryAsExpansionTiles: true,
                          isPreviewMode: preview,
                          tab: tab,
                        ),
                )
              : TextBookViewerBloc(tab: tab, openBookCallback: (_) {}),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  return bloc;
}

TextBookTab _tab(WidgetTester tester) =>
    tester.widget<TextBookViewerBloc>(find.byType(TextBookViewerBloc)).tab;

ReaderSelectionCopyRegistration? _registration(
  WidgetTester tester,
  bool pageShape,
) => ReaderSelectionCopyRegistry.instance.readerFor(
  _tab(tester),
  pageShape
      ? ReaderSelectionCopySurface.pageShape
      : ReaderSelectionCopySurface.regular,
);

Future<void> _dragSelection(WidgetTester tester) async {
  RenderParagraph? paragraph;
  void visit(RenderObject object) {
    if (object is RenderParagraph &&
        object.text.toPlainText().contains('chosen words')) {
      paragraph ??= object;
    } else {
      object.visitChildren(visit);
    }
  }

  visit(tester.renderObject(find.byType(SelectedTextDragRegion).first));
  expect(paragraph, isNotNull);
  final rendered = paragraph!;
  final start = rendered.text.toPlainText().indexOf('chosen words');
  final first = rendered
      .getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: start + 1),
      )
      .single
      .toRect();
  final end = start + 'chosen words'.length;
  final last = rendered
      .getBoxesForSelection(
        TextSelection(baseOffset: end - 1, extentOffset: end),
      )
      .single
      .toRect();
  final gesture = await tester.startGesture(
    rendered.localToGlobal(Offset(first.left + 0.1, first.center.dy)),
    kind: PointerDeviceKind.mouse,
  );
  try {
    await gesture.moveTo(
      rendered.localToGlobal(Offset(last.right - 0.1, last.center.dy)),
    );
    await tester.pump();
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 600));
  } finally {
    await gesture.removePointer();
  }
}

Future<void> _injectSelection(
  WidgetTester tester,
  bool pageShape,
  String? text,
) async {
  final selected = text == null ? null : SelectedContent(plainText: text);
  if (pageShape) {
    tester
        .widget<SelectableRegion>(find.bySubtype<SelectableRegion>().first)
        .onSelectionChanged!(selected);
  } else {
    tester
        .widget<SelectionArea>(find.bySubtype<SelectionArea>().first)
        .onSelectionChanged!(selected);
  }
  await tester.pump();
}

List<AppContextMenuEntry> _menu(WidgetTester tester) {
  final finder = find.byType(AppContextMenuRegion).first;
  final region = tester.widget<AppContextMenuRegion>(finder);
  return region.menuBuilder(tester.element(finder), tester.getCenter(finder));
}

Future<void> _pressPrint(
  WidgetTester tester, {
  bool expectOverflow = false,
}) async {
  final button = find.byTooltip(RegExp(r'^הדפסה \(')).hitTestable();
  if (expectOverflow) expect(button, findsNothing);
  if (button.evaluate().isNotEmpty) {
    await tester.tap(button);
  } else {
    await tester.tap(find.byTooltip('עוד פעולות').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('הדפסה').last);
  }
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _waitForPrintScreen(WidgetTester tester) async {
  for (
    var attempt = 0;
    attempt < 100 && find.byType(PrintingScreen).evaluate().isEmpty;
    attempt++
  ) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
}

PrintingScreen _printing(WidgetTester tester) =>
    tester.widget<PrintingScreen>(find.byType(PrintingScreen));

void _expectExcerpt(PrintingScreen printing) {
  expect(printing.preservePrebuiltLineBreaks, isTrue);
  expect(printing.prebuiltBlocks, hasLength(1));
  expect(printing.prebuiltBlocks!.single.text, '<b>chosen words</b>');
  expect(printing.book!.title, 'original book');
  expect(printing.book!.id, 7);
  expect(printing.book!.source, BookSource.attached('catalog-a'));
  expect(printing.book!.versionTitle, 'edition-a');
  expect(printing.protection, BookProtection.none);
  expect(printing.displayProfile!.removeNikud, isTrue);
  expect(printing.displayProfile!.removePunctuation, isTrue);
  expect(printing.createPdfOverride, isNull);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final originalPdfiumPath = Pdfrx.pdfiumModulePath;
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await Settings.setValue<int>('key-print-destination', 1);
    DataRepository.instance.library = Future.value(
      Library(categories: const []),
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
        .setMockMethodCallHandler(pathProviderChannel, (_) async => '/tmp');
  });
  tearDownAll(() {
    Pdfrx.pdfiumModulePath = originalPdfiumPath;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
  });
  setUp(() {
    BookProtectionRepository.instance.debugRepositoryFor = (_) async => null;
    BookNotesRepository.instance.debugLoader = (
      title, {
      categoryId,
      required source,
    }) async => BookNotes.empty;
    DivineNamesRepository.instance.debugLoader = (
      title, {
      categoryId,
      required source,
    }) async => DivineNameSpans.empty;
  });
  tearDown(() {
    BookProtectionRepository.instance.debugReset();
    BookNotesRepository.instance
      ..debugLoader = null
      ..clear();
    DivineNamesRepository.instance
      ..debugLoader = null
      ..clear();
  });

  for (final pageShape in [false, true]) {
    for (final width in [360.0, 1600.0]) {
      testWidgets('existing print uses exact selection: $pageShape/$width', (
        tester,
      ) async {
        await _pumpReader(tester, pageShape: pageShape, width: width);
        await _dragSelection(tester);
        expect(
          _registration(tester, pageShape)!.capture()!.plainText,
          'chosen words',
        );
        expect(
          _menu(tester).where((entry) => entry.label == 'הדפסת הבחירה'),
          isEmpty,
        );
        await _pressPrint(tester, expectOverflow: width == 360);
        await _waitForPrintScreen(tester);
        final printing = _printing(tester);
        _expectExcerpt(printing);
        expect(await printing.data, isEmpty);
      });
    }

    testWidgets('Ctrl/Cmd+P prints the same exact selection: $pageShape', (
      tester,
    ) async {
      await _pumpReader(tester, pageShape: pageShape);
      await _dragSelection(tester);
      final modifier = ShortcutHelper.usesMacModifiers
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
      await tester.sendKeyUpEvent(modifier);
      await _waitForPrintScreen(tester);
      _expectExcerpt(_printing(tester));
    });

    testWidgets(
      'protected unknown selection cannot open printing: $pageShape',
      (
        tester,
      ) async {
        await _pumpReader(
          tester,
          pageShape: pageShape,
          protection: const BookProtection(level: 2),
        );
        await _injectSelection(
          tester,
          pageShape,
          'not in the original paragraphs',
        );
        await _pressPrint(tester);
        expect(find.byType(PrintingScreen), findsNothing);
        expect(
          find.text(PdfMessages.printSelectionRangeUnavailable),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'hidden marker selection does not fall back to the book: $pageShape',
      (
        tester,
      ) async {
        final bloc = await _pumpReader(tester, pageShape: pageShape);
        final state = bloc.state as TextBookLoaded;
        final registration = ReaderSelectionCopyRegistry.instance.register(
          _tab(tester),
          surface: pageShape
              ? ReaderSelectionCopySurface.pageShape
              : ReaderSelectionCopySurface.regular,
          capture: () => ReaderSelectionCopySnapshot(
            state: state,
            settings: SettingsState.initial(),
            plainText: '(א)',
            lineStart: 0,
            lineEnd: 0,
            source: SourceSelection.strip(
              shownText: '(א)',
              lines: [
                (
                  text: '(א)',
                  blockPrefixLength: 0,
                  markers: [(0, 3)],
                  structural: [],
                  notes: [],
                ),
              ],
              startColumn: 0,
            ),
            fontFamily: 'Tinos',
            fontSize: 18,
            isCurrent: () => true,
          ),
        );
        addTearDown(registration.dispose);
        await _pressPrint(tester);
        expect(find.byType(PrintingScreen), findsNothing);
      },
    );
  }

  testWidgets('no selection keeps the existing whole-book print route', (
    tester,
  ) async {
    await _pumpReader(tester, pageShape: false);
    await _pressPrint(tester);
    final printing = _printing(tester);
    expect(printing.prebuiltBlocks, isNull);
    expect(await printing.data, _content.join('\n'));
  });

  testWidgets('clearing a selection restores whole-book printing', (
    tester,
  ) async {
    await _pumpReader(tester, pageShape: false);
    await _dragSelection(tester);
    final snapshot = _registration(tester, false)!.capture()!;
    tester
        .state<SelectableRegionState>(
          find.bySubtype<SelectableRegion>().first,
        )
        .clearSelection();
    await tester.pump();
    expect(snapshot.isCurrent(), isFalse);
    expect(_registration(tester, false)!.capture(), isNull);
    await _pressPrint(tester);
    final printing = _printing(tester);
    expect(printing.prebuiltBlocks, isNull);
    expect(await printing.data, _content.join('\n'));
  });

  testWidgets('preview selection does not offer main-book printing', (
    tester,
  ) async {
    await _pumpReader(tester, pageShape: false, preview: true);
    await _injectSelection(tester, false, 'chosen words');
    expect(
      ReaderSelectionCopyRegistry.instance.readerFor(
        tester.widget<CombinedView>(find.byType(CombinedView)).tab,
        ReaderSelectionCopySurface.regular,
      ),
      isNull,
    );
    expect(
      _menu(tester).where((entry) => entry.label == 'הדפסת הבחירה'),
      isEmpty,
    );
  });

  testWidgets('commentary selection does not borrow the main-book source', (
    tester,
  ) async {
    await _pumpReader(tester, pageShape: true, mainText: false);
    await _injectSelection(tester, true, 'chosen words');
    expect(
      ReaderSelectionCopyRegistry.instance.readerFor(
        tester.widget<SimpleTextViewer>(find.byType(SimpleTextViewer)).tab!,
        ReaderSelectionCopySurface.pageShape,
      ),
      isNull,
    );
    expect(
      _menu(tester).where((entry) => entry.label == 'הדפסת הבחירה'),
      isEmpty,
    );
  });
}
