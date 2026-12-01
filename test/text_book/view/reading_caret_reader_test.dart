import 'dart:io' show Platform;
import 'dart:ui' show BoxHeightStyle;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/messages/text_book_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/text_book/view/selection/selected_text_copy.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/widgets/text/rtl_selection_shortcuts.dart';
import 'package:path/path.dart' as p;

import '../../support/golden_fonts.dart';
import '../../support/reading_caret_fonts.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';
import '../../test_helpers/stub_navigation_bloc.dart';
import '../../test_helpers/stub_tabs_bloc.dart';

const _first = 'בְּרֵאשִׁית אבג 😀 abc דהו';
const _second = 'זכרון הדברים והמשך הפסקה';
const _caretKey = ValueKey('reading-caret');

class _Repository implements TextBookRepository {
  @override
  bool get isLibraryConnectionOpen => true;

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

class _ReaderBloc extends TextBookBloc {
  _ReaderBloc(TextBookLoaded initial)
    : super(
        repository: _Repository(),
        initialState: TextBookInitial.named(initial.book, 0, false, const []),
      ) {
    emit(initial);
  }

  final events = <TextBookEvent>[];

  @override
  void onEvent(TextBookEvent event) {
    events.add(event);
    super.onEvent(event);
  }
}

class _ReplacingTabsBloc extends StubTabsBloc {
  _ReplacingTabsBloc(super.initialState);

  void show(TextBookTab tab) =>
      emit(TabsState(tabs: [tab], currentTabIndex: 0));
}

class _Harness {
  _Harness(this.tester);

  final WidgetTester tester;
  final lines = LineScrollController();
  final inputFocus = FocusNode(debugLabel: 'caret-test-input');
  final menuFocus = FocusNode(debugLabel: 'caret-test-menu');
  final input = TextEditingController(text: 'abc');
  final fontSize = ValueNotifier<double>(22);
  final active = ValueNotifier<bool>(true);
  final tabOwner = ValueNotifier<TextBookTab?>(null);
  final ownerTabs = <TextBookTab>[];
  _ReplacingTabsBloc? tabs;
  StubNavigationBloc? navigation;
  final copied = <({String plainText, String htmlText})>[];
  late SettingsBloc settings;
  late _ReaderBloc reader;
  late StubPersonalNotesBloc notes;
  int menuArrows = 0;

  Future<void> mount({
    bool enabled = true,
    List<String> content = const [_first, _second],
    Size size = const Size(700, 500),
    BookProtection protection = BookProtection.none,
    bool withTabOwner = false,
    bool isMainText = true,
    TextBook? reportBook,
  }) async {
    final root = AppPaths.debugProfileDataRootPath;
    expect(root, isNotNull, reason: 'Run under test/flutter_test_config.dart.');
    expect(p.basename(root!), startsWith('otzaria_test_data_'));
    expect(p.equals(await AppPaths.getDataRootPath(), root), isTrue);
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await Settings.setValue(
      SettingsRepository.keyLibraryPath,
      p.join(root, 'fixture-library'),
    );
    expect(p.isWithin(root, DatabaseConstants.getDatabasePath()), isTrue);
    expect(p.isWithin(root, await AppPaths.getPerBookSettingsPath()), isTrue);
    await Settings.setValue('key-reading-caret-enabled', enabled);
    await Settings.setValue(SettingsRepository.keyCopyWithHeaders, false);
    final repository = SettingsRepository();
    settings = SettingsBloc(
      repository: repository,
      // This raw persisted contract also compiles on the pre-feature baseline.
      initialSettings: {
        ...repository.readSettings(),
        'readingCaretEnabled': enabled,
      },
      ensureFontLoaded: (_) async {},
    );
    notes = StubPersonalNotesBloc();
    final book = TextBook(title: 'ספר בדיקת סמן');
    reader = _ReaderBloc(
      TextBookLoaded(
        book: book,
        content: content,
        fontSize: 22,
        showLeftPane: false,
        showSplitView: false,
        showPageShapeView: true,
        activeCommentators: const [],
        commentatorGroups: const [],
        availableCommentators: const [],
        links: const [],
        visibleLinks: const [],
        linksByLine: const {},
        tableOfContents: const [],
        removeNikud: false,
        visibleIndices: [for (var i = 0; i < content.length; i++) i],
        selectedIndex: 0,
        searchText: '',
        protection: protection,
      ),
    );
    if (withTabOwner) {
      final tab = TextBookTab(book: book, index: 0, blocOverride: reader);
      ownerTabs.add(tab);
      tabOwner.value = tab;
      tabs = _ReplacingTabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));
      navigation = StubNavigationBloc();
    }
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    final oldLifecycle = tester.binding.lifecycleState;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    debugSelectedTextCopyHandler = copied.add;
    // The real copy action, product callback, source reconstruction and guard
    // run. Only the final clipboard writer is isolated by the existing hook.
    addTearDown(() async {
      UiSnack.hide();
      await tester.pump(const Duration(milliseconds: 300));
      debugSelectedTextCopyHandler = null;
      await tester.pumpWidget(const SizedBox.shrink());
      await reader.close();
      await settings.close();
      await notes.close();
      await tabs?.close();
      await navigation?.close();
      for (final tab in ownerTabs) {
        tab.dispose();
      }
      lines.dispose();
      inputFocus.dispose();
      menuFocus.dispose();
      input.dispose();
      fontSize.dispose();
      active.dispose();
      tabOwner.dispose();
      tester.view.reset();
      tester.binding.handleAppLifecycleStateChanged(
        oldLifecycle ?? AppLifecycleState.resumed,
      );
    });
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: reader),
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<PersonalNotesBloc>.value(value: notes),
          if (tabs != null) BlocProvider<TabsBloc>.value(value: tabs!),
          if (navigation != null)
            BlocProvider<NavigationBloc>.value(value: navigation!),
        ],
        child: MaterialApp(
          navigatorKey: navigatorKey,
          locale: const Locale('he'),
          supportedLocales: const [Locale('he')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: ThemeData(
            platform: TargetPlatform.windows,
            fontFamily: goldenUiFontFamily,
          ),
          home: Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: ValueListenableBuilder<bool>(
                    valueListenable: active,
                    builder: (_, active, child) =>
                        TickerMode(enabled: active, child: child!),
                    child: ValueListenableBuilder<TextBookTab?>(
                      valueListenable: tabOwner,
                      builder: (_, tab, _) => ValueListenableBuilder<double>(
                        valueListenable: fontSize,
                        builder: (_, size, _) => SimpleTextViewer(
                          tab: tab,
                          content: content,
                          fontSize: size,
                          fontFamily: AppFonts.defaultFont,
                          openBookCallback: (_) {},
                          isMainText: isMainText,
                          bookTitle: isMainText ? null : reportBook?.title,
                          reportBook: reportBook,
                          lines: lines,
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  height: 46,
                  child: TextField(
                    focusNode: inputFocus,
                    controller: input,
                    textDirection: TextDirection.ltr,
                  ),
                ),
                Focus(
                  focusNode: menuFocus,
                  onKeyEvent: (_, event) {
                    if (event is KeyDownEvent &&
                        event.logicalKey == LogicalKeyboardKey.arrowDown) {
                      menuArrows++;
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: const SizedBox(
                    height: 28,
                    child: Text('פריט תפריט בדיקה'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> replaceTabWithSameBook() async {
    final tab = TextBookTab(
      book: (reader.state as TextBookLoaded).book,
      index: 0,
      blocOverride: reader,
    );
    ownerTabs.add(tab);
    tabs!.show(tab);
    tabOwner.value = tab;
    await tester.pump();
    await tester.pump();
  }

  RenderParagraph paragraph(String text) => tester.allRenderObjects
      .whereType<RenderParagraph>()
      .firstWhere((paragraph) => paragraph.text.toPlainText() == text);

  Offset point(RenderParagraph paragraph, int offset) {
    final position = TextPosition(
      offset: offset,
      affinity: offset == paragraph.text.toPlainText().length
          ? TextAffinity.upstream
          : TextAffinity.downstream,
    );
    final caret = paragraph.getOffsetForCaret(position, Rect.zero);
    final local = Offset(
      caret.dx.clamp(0.1, paragraph.size.width - 0.1),
      caret.dy + paragraph.getFullHeightForCaret(position) / 2,
    );
    expect(paragraph.getPositionForOffset(local).offset, offset);
    return paragraph.localToGlobal(local);
  }

  Future<void> click(
    String text,
    int offset, {
    bool settleTap = true,
    PointerDeviceKind kind = PointerDeviceKind.mouse,
  }) async {
    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 20));
    final location = point(paragraph(text), offset);
    final gesture = await tester.createGesture(kind: kind);
    await gesture.addPointer(location: location);
    await gesture.down(
      location,
      timeStamp: tester.binding.currentSystemFrameTimeStamp,
    );
    await tester.pump(const Duration(milliseconds: 16));
    await gesture.up(timeStamp: tester.binding.currentSystemFrameTimeStamp);
    await gesture.removePointer();
    await tester.pump(
      settleTap
          ? kDoubleTapTimeout + const Duration(milliseconds: 20)
          : const Duration(milliseconds: 220),
    );
  }

  SelectionContainerDelegate delegate(String text) {
    final render = paragraph(text);
    final element = tester.allElements
        .whereType<RenderObjectElement>()
        .firstWhere((element) => identical(element.renderObject, render));
    SelectionContainerDelegate? result;
    element.visitAncestorElements((ancestor) {
      if (ancestor.widget is SelectableRegion) return false;
      final registrar = SelectionContainer.maybeOf(ancestor);
      if (registrar is SelectionContainerDelegate) result = registrar;
      return true;
    });
    expect(
      result,
      isNotNull,
      reason: 'Use the real reader selection delegate.',
    );
    return result!;
  }

  String? selected(String text) =>
      delegate(text).getSelectedContent()?.plainText;

  Rect? caret() {
    expect(find.byKey(_caretKey), findsOneWidget);
    final dynamic painter = tester
        .widget<CustomPaint>(find.byKey(_caretKey))
        .painter;
    final Rect? rect = painter.caretRect as Rect?;
    return rect?.shift(tester.getTopLeft(find.byKey(_caretKey)));
  }

  Future<void> key(LogicalKeyboardKey key, {bool shift = false}) async {
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(key);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
  }

  Future<void> copy({bool intent = false}) async {
    if (intent) {
      Actions.invoke(
        FocusManager.instance.primaryFocus!.context!,
        CopySelectionTextIntent.copy,
      );
    } else {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
    await tester.pump();
  }

  Future<void> mode(bool enabled) async {
    await Settings.setValue('key-reading-caret-enabled', enabled);
    settings.add(const ExternalSettingChanged('key-reading-caret-enabled'));
    await tester.pump();
    await tester.pump();
  }

  void trace(String label, {String? text}) {
    if (Platform.environment['ISSUE1636_CARET_TRACE'] != '1') return;
    final Rect? rect = caret();
    RenderParagraph? anchor;
    TextPosition? hit;
    if (rect != null) {
      final Offset global = rect.center;
      for (final RenderObject object in tester.allRenderObjects) {
        if (object is! RenderParagraph || !object.hasSize) continue;
        final Offset local = object.globalToLocal(global);
        final Rect bounds = Offset.zero & object.size;
        if (!bounds.contains(local)) continue;
        anchor = object;
        hit = object.getPositionForOffset(local);
        break;
      }
    }
    final String? anchorText = anchor?.text.toPlainText();
    final TextBookLoaded state = reader.state as TextBookLoaded;
    final String? selectedText = state.selectedTextForNote;
    final int? selectedLines = selectedText?.split('\n').length;
    debugPrint(
      'CARET_TRACE $label rect=$rect text=$anchorText '
      'position=$hit selectedLines=$selectedLines',
    );
    if (text == null) return;
    final RenderParagraph render = paragraph(text);
    final TextSelection range = TextSelection(
      baseOffset: 0,
      extentOffset: text.length,
    );
    final List<TextBox> boxes = render.getBoxesForSelection(
      range,
      boxHeightStyle: BoxHeightStyle.max,
    );
    for (final TextBox box in boxes) {
      debugPrint('CARET_TRACE box=$box');
    }
    for (int offset = 0; offset <= text.length; offset++) {
      for (final TextAffinity affinity in TextAffinity.values) {
        final TextPosition position = TextPosition(
          offset: offset,
          affinity: affinity,
        );
        final Offset xy = render.getOffsetForCaret(position, Rect.zero);
        final double height = render.getFullHeightForCaret(position);
        debugPrint(
          'CARET_TRACE stop=$position xy=$xy height=$height',
        );
      }
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadReadingCaretFonts);

  testWidgets('caret control: default-off retains the existing reader', (
    tester,
  ) async {
    final harness = _Harness(tester);
    await harness.mount(enabled: false);
    await harness.click(_first, 0);
    expect(find.byKey(_caretKey), findsNothing);
    await harness.key(LogicalKeyboardKey.pageDown);
    expect(tester.takeException(), isNull);
  });

  testWidgets('caret click and Shift move a complete pointed grapheme', (
    tester,
  ) async {
    final harness = _Harness(tester);
    await harness.mount();
    await harness.click(_first, 0, settleTap: false);
    final before = harness.caret();
    expect(before, isNotNull);
    await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
    await tester.pump(const Duration(milliseconds: 120));
    expect(harness.selected(_first), 'בְּ');
    expect((harness.reader.state as TextBookLoaded).selectedTextForNote, 'בְּ');
    expect(harness.caret()!.left, lessThan(before!.left));
    await harness.key(LogicalKeyboardKey.arrowRight, shift: true);
    expect(harness.selected(_first) ?? '', isEmpty);
    expect(
      (harness.reader.state as TextBookLoaded).selectedTextForNote,
      isNull,
    );
  });

  testWidgets('caret physical arrows follow the Latin run inside RTL text', (
    tester,
  ) async {
    final harness = _Harness(tester);
    await harness.mount();
    await harness.click(_first, _first.indexOf('abc') + 1);
    final before = harness.caret()!;
    await harness.key(LogicalKeyboardKey.arrowRight);
    expect(harness.caret()!.left, greaterThan(before.left));
    await harness.key(LogicalKeyboardKey.arrowLeft);
    expect(harness.caret()!.left, closeTo(before.left, 0.5));
    expect(harness.selected(_first) ?? '', isEmpty);
    await harness.key(LogicalKeyboardKey.arrowRight, shift: true);
    expect(harness.selected(_first), 'b');
    final rightEdge = harness.caret()!.left;
    await harness.key(LogicalKeyboardKey.arrowLeft);
    expect(harness.caret()!.left, closeTo(before.left, 0.5));
    expect(harness.selected(_first) ?? '', isEmpty);
    await harness.key(LogicalKeyboardKey.arrowRight, shift: true);
    await harness.key(LogicalKeyboardKey.arrowRight);
    expect(harness.caret()!.left, closeTo(rightEdge, 0.5));
    expect(harness.selected(_first) ?? '', isEmpty);
    await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
    expect(harness.selected(_first), 'b');
    await harness.key(LogicalKeyboardKey.arrowLeft);
    expect(harness.caret()!.left, closeTo(before.left, 0.5));
  });

  testWidgets('caret vertical rows and Home End use the rendered wrap', (
    tester,
  ) async {
    final text = ('אבג דהו זחט יכל מנס עפק רשת ' * 8).trimRight();
    final harness = _Harness(tester);
    await harness.mount(content: [text, _second], size: const Size(360, 600));
    await harness.click(text, 4);
    final before = harness.caret()!;
    await harness.key(LogicalKeyboardKey.arrowDown);
    final down = harness.caret()!;
    expect(down.top, greaterThan(before.top));
    expect(down.left, closeTo(before.left, 20));
    await harness.key(LogicalKeyboardKey.home);
    final start = harness.caret()!;
    await harness.key(LogicalKeyboardKey.end);
    final end = harness.caret()!;
    expect(start.top, closeTo(end.top, 0.5));
    expect(start.left - end.left, greaterThan(100));
    await harness.key(LogicalKeyboardKey.arrowUp, shift: true);
    expect(harness.selected(text), isNotEmpty);
    final selectedExtent = harness.caret()!;
    await harness.key(LogicalKeyboardKey.home);
    final selectedHome = harness.caret()!;
    expect(selectedHome.top, closeTo(selectedExtent.top, 0.5));
    expect(selectedHome.left - end.left, greaterThan(100));
    expect(harness.selected(text) ?? '', isEmpty);
    await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
    await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
    expect(harness.selected(text), isNotEmpty);
    await harness.key(LogicalKeyboardKey.end);
    expect(harness.caret()!.top, closeTo(selectedHome.top, 0.5));
    expect(selectedHome.left - harness.caret()!.left, greaterThan(100));
    expect(harness.selected(text) ?? '', isEmpty);
  });

  testWidgets(
    'caret real copy intent and keyboard copy share callback and clear',
    (tester) async {
      final harness = _Harness(tester);
      await harness.mount();
      try {
        await harness.click(_first, 0);
        expect(harness.caret(), isNotNull);
        await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
        await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
        await harness.key(LogicalKeyboardKey.arrowRight, shift: true);
        await harness.copy(intent: true);
        await harness.copy();
        expect(harness.copied.map((content) => content.plainText), [
          'בְּ',
          'בְּ',
        ]);
        expect(rtlInferredReversed, isNotNull);
        await harness.click(_second, 0, kind: PointerDeviceKind.touch);
        final paragraph = harness.paragraph(_second);
        final top = paragraph
            .localToGlobal(
              paragraph.getOffsetForCaret(
                const TextPosition(offset: 0),
                Rect.zero,
              ),
            )
            .dy;
        expect(harness.caret()!.top, closeTo(top, 0.5));
        await harness.copy();
        expect(
          harness.copied,
          hasLength(2),
          reason: 'Clearing may not copy stale text or an empty payload.',
        );
        expect(
          (harness.reader.state as TextBookLoaded).selectedTextForNote,
          isNull,
        );
        await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
        await harness.copy(intent: true);
        expect(harness.copied.last.plainText, 'ז');
        expect(harness.copied, hasLength(3));
      } finally {
        UiSnack.hide();
        await tester.pump();
      }
    },
  );

  testWidgets('caret focus releases arrows to an input and a menu target', (
    tester,
  ) async {
    final harness = _Harness(tester);
    await harness.mount();
    await harness.click(_first, 0);
    expect(harness.caret(), isNotNull);
    await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
    harness.inputFocus.requestFocus();
    harness.input.selection = const TextSelection.collapsed(offset: 3);
    await tester.pump();
    expect(
      (harness.reader.state as TextBookLoaded).selectedTextForNote,
      isNull,
      reason: 'Native focus loss must clear a selection created by public dispatch.',
    );
    expect(harness.inputFocus.hasPrimaryFocus, isTrue);
    await harness.key(LogicalKeyboardKey.arrowLeft);
    expect(harness.input.selection.extentOffset, 2);
    expect(harness.caret(), isNull);
    harness.menuFocus.requestFocus();
    await tester.pump();
    await harness.key(LogicalKeyboardKey.arrowDown);
    expect(harness.menuArrows, 1);
    expect(harness.menuFocus.hasPrimaryFocus, isTrue);
    expect(harness.caret(), isNull);

    await harness.click(_first, 0);
    final readerFocus = FocusManager.instance.primaryFocus!;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
    final beforeReturn = harness.delegate(_first).getSelection();
    harness.inputFocus.requestFocus();
    await tester.pump();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
    readerFocus.requestFocus();
    await tester.pump();
    await harness.key(LogicalKeyboardKey.arrowLeft);
    expect(
      harness.delegate(_first).getSelection(),
      isNot(beforeReturn),
      reason: 'A release outside the reader must not swallow a fresh press.',
    );
  });

  testWidgets('caret native secondary click keeps the guarded copy selection', (
    tester,
  ) async {
    final harness = _Harness(tester);
    await harness.mount();
    await harness.click(_first, 0);
    await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
    expect((harness.reader.state as TextBookLoaded).selectedTextForNote, 'בְּ');
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    final location = harness.point(harness.paragraph(_first), 0);
    await gesture.moveTo(location);
    await gesture.down(location);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.text('הערה'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await harness.copy();
    expect(harness.copied.map((content) => content.plainText), ['בְּ']);
  });

  testWidgets('caret hidden reader suspends painting and held arrows', (
    tester,
  ) async {
    final harness = _Harness(tester);
    await harness.mount();
    await harness.click(_first, 0);
    expect(harness.caret(), isNotNull);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
    final selection = harness.delegate(_first).getSelection();
    harness.active.value = false;
    await tester.pump();
    expect(harness.caret(), isNull);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowLeft);
    harness.active.value = true;
    await tester.pump();
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowLeft);
    expect(harness.delegate(_first).getSelection(), selection);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
    await harness.key(LogicalKeyboardKey.arrowLeft);
    expect(harness.delegate(_first).getSelection(), isNot(selection));
  });

  testWidgets('caret mode change does not reinterpret an already held arrow', (
    tester,
  ) async {
    final harness = _Harness(tester);
    await harness.mount();
    await harness.click(_first, 0);
    expect(harness.caret(), isNotNull);
    const arrow = LogicalKeyboardKey.arrowDown;
    const numpad = PhysicalKeyboardKey.numpad2;
    await tester.sendKeyDownEvent(arrow, platform: 'windows');
    await tester.sendKeyDownEvent(
      arrow,
      platform: 'windows',
      physicalKey: numpad,
    );
    var before = 0;
    try {
      await harness.mode(false);
      expect(find.byKey(_caretKey), findsNothing);
      before = harness.reader.events.length;
      await tester.sendKeyUpEvent(
        arrow,
        platform: 'windows',
        physicalKey: numpad,
      );
      expect(HardwareKeyboard.instance.isLogicalKeyPressed(arrow), isTrue);
      await tester.sendKeyRepeatEvent(arrow, platform: 'windows');
      await tester.pump();
      expect(
        harness.reader.events.skip(before).whereType<UpdateSelectedIndex>(),
        isEmpty,
        reason: 'A partial physical release must retain the caret hold owner.',
      );
    } finally {
      if (HardwareKeyboard.instance.physicalKeysPressed.contains(numpad)) {
        await tester.sendKeyUpEvent(
          arrow,
          platform: 'windows',
          physicalKey: numpad,
        );
      }
      if (HardwareKeyboard.instance.physicalKeysPressed.contains(
        PhysicalKeyboardKey.arrowDown,
      )) {
        await tester.sendKeyUpEvent(arrow, platform: 'windows');
      }
    }
    await harness.key(arrow);
    expect(
      harness.reader.events.skip(before).whereType<UpdateSelectedIndex>(),
      hasLength(1),
      reason: 'A fresh press after full release belongs to normal navigation.',
    );
    await harness.mode(true);
    await harness.key(LogicalKeyboardKey.arrowLeft);
    expect(harness.caret(), isNotNull);
    await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
    expect(
      (harness.reader.state as TextBookLoaded).selectedTextForNote,
      isNotEmpty,
    );
    await harness.mode(false);
    harness.inputFocus.requestFocus();
    await tester.pump();
    expect(
      (harness.reader.state as TextBookLoaded).selectedTextForNote,
      isNull,
      reason:
          'Turning the caret off must not leave an unreported native clear.',
    );
    expect(harness.inputFocus.hasPrimaryFocus, isTrue);
  });

  testWidgets(
    'caret page shape keeps a customized reader action through release',
    (
      tester,
    ) async {
      final harness = _Harness(tester);
      await harness.mount(withTabOwner: true);
      await Settings.setValue(
        ShortcutValidator.nextSegmentReaderKey,
        'arrowdown',
      );
      await harness.click(_first, 0);
      final before = harness.caret()!;
      final tab = harness.tabOwner.value!;
      final count = tab.navNextSegmentNotifier.value;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      await Settings.setValue(
        ShortcutValidator.nextSegmentReaderKey,
        'arrowup',
      );
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(tab.navNextSegmentNotifier.value, count + 2);
      expect(harness.caret()!.top, closeTo(before.top, 0.5));
      await harness.key(LogicalKeyboardKey.arrowDown);
      expect(tab.navNextSegmentNotifier.value, count + 2);
      expect(harness.caret()!.top, greaterThan(before.top));
    },
  );

  testWidgets(
    'caret page shape commentary keeps its unavailable report guard',
    (
      tester,
    ) async {
      final harness = _Harness(tester);
      await harness.mount(
        isMainText: false,
        reportBook: TextBook(
          title: 'מפרש אישי לבדיקת סמן',
          source: BookSource.user,
        ),
      );
      await Settings.setValue(ShortcutValidator.reportErrorKey, 'arrowleft');
      await harness.click(_first, 0);
      await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
      expect(harness.selected(_first), 'בְּ');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(harness.selected(_first), 'בְּ');
      expect(find.byType(Dialog), findsNothing);
      await Settings.setValue<String?>(ShortcutValidator.reportErrorKey, null);
      await harness.key(LogicalKeyboardKey.arrowLeft);
      expect(harness.selected(_first) ?? '', isEmpty);
    },
  );

  testWidgets('caret same-book tab replacement does not reuse the old anchor', (
    tester,
  ) async {
    final harness = _Harness(tester);
    await harness.mount(withTabOwner: true);
    try {
      await harness.click(_first, _first.indexOf('abc') + 1);
      final state = tester.state(find.byType(SimpleTextViewer));
      final previousTab = harness.tabOwner.value;
      final previousCaret = harness.caret()!;
      await harness.replaceTabWithSameBook();
      expect(tester.state(find.byType(SimpleTextViewer)), same(state));
      expect(harness.tabOwner.value, isNot(same(previousTab)));
      expect(harness.tabOwner.value!.book, same(previousTab!.book));
      await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
      expect(harness.selected(_first), 'בְּ');
      expect(harness.caret()!.left, isNot(closeTo(previousCaret.left, 0.5)));
      await harness.copy(intent: true);
      expect(harness.copied.single.plainText, 'בְּ');
      await Settings.setValue(
        ShortcutValidator.nextSegmentReaderKey,
        'arrowdown',
      );
      final heldTab = harness.tabOwner.value!;
      final heldCount = heldTab.navNextSegmentNotifier.value;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      expect(heldTab.navNextSegmentNotifier.value, heldCount + 1);
      await harness.replaceTabWithSameBook();
      final replacement = harness.tabOwner.value!;
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(heldTab.navNextSegmentNotifier.value, heldCount + 1);
      expect(replacement.navNextSegmentNotifier.value, 0);
      await harness.key(LogicalKeyboardKey.arrowDown);
      expect(replacement.navNextSegmentNotifier.value, 1);
    } finally {
      if (HardwareKeyboard.instance.logicalKeysPressed.contains(
        LogicalKeyboardKey.arrowDown,
      )) {
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      }
      UiSnack.hide();
      await tester.pump();
    }
  });

  testWidgets(
    'caret reflow keeps the selected text and follows the actual glyph',
    (tester) async {
      final harness = _Harness(tester);
      await harness.mount();
      try {
        await harness.click(_first, 0);
        expect(harness.caret(), isNotNull);
        await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
        final before = harness.caret()!;
        harness.fontSize.value = 30;
        await tester.pumpAndSettle();
        expect(harness.selected(_first), 'בְּ');
        final after = harness.caret()!;
        expect(after.height, greaterThan(before.height));
        final paragraph = harness.paragraph(_first);
        final local = paragraph.globalToLocal(
          Offset(after.left, after.center.dy),
        );
        expect(paragraph.getPositionForOffset(local).offset, 'בְּ'.length);
        expect(
          (harness.reader.state as TextBookLoaded).selectedTextForNote,
          'בְּ',
        );
        await harness.copy(intent: true);
        expect(harness.copied.single.plainText, 'בְּ');

        // A native clear immediately before another style rebuild remains clear.
        // This exercises Flutter's actual state, without our placement helper.
        tester
            .state<SelectableRegionState>(find.byType(SelectableRegion))
            .clearSelection();
        harness.fontSize.value = 34;
        await tester.pumpAndSettle();
        expect(harness.selected(_first), isNull);
        expect(
          (harness.reader.state as TextBookLoaded).selectedTextForNote,
          isNull,
        );
        await harness.copy();
        expect(harness.copied, hasLength(1));
      } finally {
        UiSnack.hide();
        await tester.pump();
      }
    },
  );

  testWidgets(
    'caret existing protection rejects 41 source segments and permits 40',
    (tester) async {
      final content = [
        for (var i = 0; i < 43; i++)
          'שורה ${String.fromCharCode(0x5d0 + i % 22)}${i + 1} תוכן קטע',
      ];
      final harness = _Harness(tester);
      await harness.mount(
        content: content,
        size: const Size(700, 1600),
        protection: const BookProtection(level: 1),
      );
      try {
        await harness.click(content.first, 0);
        expect(harness.caret(), isNotNull);
        harness.trace('protection-initial', text: content.first);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        for (var i = 0; i < 40; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          if (i < 4) harness.trace('protection-${i + 1}-before-pump');
          await tester.pump();
          if (i < 4 || i >= 38) harness.trace('protection-${i + 1}-after-pump');
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.end);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
        expect(
          (harness.reader.state as TextBookLoaded).selectedTextForNote,
          contains(content[40]),
        );
        await harness.copy(intent: true);
        expect(harness.copied, isEmpty);
        expect(
          find.text(TextBookMessages.copyLimitedByPublisher(40)),
          findsOneWidget,
        );
        await harness.key(LogicalKeyboardKey.arrowUp, shift: true);
        await harness.key(LogicalKeyboardKey.end, shift: true);
        await harness.copy();
        expect(harness.copied, hasLength(1));
        expect(harness.copied.single.plainText, contains(content[39]));
        expect(harness.copied.single.plainText, isNot(contains(content[40])));
      } finally {
        UiSnack.hide();
        await tester.pump();
      }
    },
  );

  testWidgets(
    'caret virtualized movement continues into newly built paragraphs',
    (tester) async {
      final content = [
        for (var i = 0; i < 150; i++) 'שורה ${i + 1} טקסט לבדיקה',
      ];
      final harness = _Harness(tester);
      await harness.mount(content: content, size: const Size(360, 300));
      await harness.click(content.first, 0);
      expect(harness.caret(), isNotNull);
      final firstVisible = harness.lines.position.value!.topLine;
      for (var i = 0; i < 35; i++) {
        await harness.key(LogicalKeyboardKey.arrowDown);
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(
        harness.lines.position.value!.topLine,
        greaterThan(firstVisible + 10),
      );
      expect(harness.caret(), isNotNull);
      await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
      expect(
        (harness.reader.state as TextBookLoaded).selectedTextForNote,
        isNotEmpty,
      );
    },
  );

  testWidgets(
    'caret control: native mouse selection still uses the guarded copy action',
    (tester) async {
      final harness = _Harness(tester);
      await harness.mount(enabled: false);
      final paragraph = harness.paragraph(_first);
      final start = _first.indexOf('אבג');
      final gesture = await tester.startGesture(
        harness.point(paragraph, start),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await gesture.moveTo(harness.point(paragraph, start + 3));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      await harness.copy();
      expect(harness.copied.map((content) => content.plainText), ['אבג']);
      expect(find.byKey(_caretKey), findsNothing);
    },
  );
}
