import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/commentary_list_base.dart';
import 'package:otzaria/text_book/view/reading_caret/reading_caret.dart';
import 'package:otzaria/text_book/view/selection/selected_text_copy.dart';
import 'package:otzaria/text_book/view/selection/selection_sync_controller.dart';
import 'package:otzaria/widgets/text/rtl_selection_shortcuts.dart';
import 'package:path/path.dart' as p;

import '../../support/golden_fonts.dart';
import '../../support/reading_caret_fonts.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_personal_notes_bloc.dart';

const _mainText = 'בְּרֵאשִׁית אבג והמשך הטקסט הראשי';
const _commentText = 'פֵּרוּשׁ ראשון ובו טקסט לבחירת סמן';
const _secondCommentText = 'זכרון שני ובו טקסט שונה לבחירה';
const _commentTitles = ['מפרש ראשון לבדיקה', 'מפרש שני לבדיקה'];
const _mainKey = ValueKey('caret-integration-main');
const _commentaryKey = ValueKey('caret-integration-commentary');

enum _Surface { combined, commentary }

class _Repository implements TextBookRepository {
  _Repository(this.links);
  final List<Link> links;

  @override
  bool get isLibraryConnectionOpen => true;

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => links;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ReaderBloc extends TextBookBloc {
  _ReaderBloc(TextBookLoaded initial)
    : super(
        repository: _Repository(initial.links),
        initialState: TextBookInitial.named(initial.book, 0, false, const []),
      ) {
    emit(initial);
  }
}

class _LibraryProvider implements LibraryProvider {
  @override
  String get displayName => 'Caret fixture';
  @override
  bool get isInitialized => true;
  @override
  int get priority => 0;
  @override
  String get providerId => 'caret-fixture';
  @override
  String get sourceIndicator => 'T';

  @override
  Future<void> initialize() async {}

  @override
  Future<Set<String>> getAvailableBookTitles() async => {
    for (final title in _commentTitles) '$title|1|txt',
  };

  @override
  Future<bool> hasBook(String title, int categoryId, String fileType) async =>
      _commentTitles.contains(title);

  @override
  Future<String> getLinkContent(Link link) async =>
      link.path2 == '${_commentTitles.first}.txt'
      ? _commentText
      : _secondCommentText;

  @override
  Future<String?> getBookText(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async => null;

  @override
  Future<List<TocEntry>?> getBookToc(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async => const [];

  @override
  Future<List<Link>> getAllLinksForBook(
    String title,
    int categoryId,
    String fileType,
  ) async => const [];

  @override
  Future<Map<String, List<Book>>> loadBooks(
    Map<String, Map<String, dynamic>> metadata,
  ) async => const {};

  @override
  Future<Library> buildLibraryCatalog(
    Map<String, Map<String, dynamic>> metadata,
    String rootPath,
  ) async => throw UnimplementedError();
}

class _Harness {
  _Harness(this.tester);
  final WidgetTester tester;
  final selectionSync = SelectionSyncController();
  final inputFocus = FocusNode(debugLabel: 'caret-integration-input');
  final copied = <({String plainText, String htmlText})>[];
  final mainSelections = <({String? text, int? line, int? column})>[];
  late TextBookTab tab;
  late _ReaderBloc reader;
  late SettingsBloc settings;
  late StubPersonalNotesBloc notes;

  Finder scope(_Surface surface) => find.byKey(
    surface == _Surface.combined ? _mainKey : _commentaryKey,
  );

  ReadingCaretRegion region(_Surface surface) {
    final region = tester.widget<ReadingCaretRegion>(
      find.descendant(
        of: scope(surface),
        matching: find.byType(ReadingCaretRegion),
      ),
    );
    expect(region.selectionFocusNode, isNot(same(region.navigationFocusNode)));
    return region;
  }

  SelectableRegionState selectionArea(_Surface surface) => tester
      .state<SelectionAreaState>(
        find.descendant(
          of: scope(surface),
          matching: find.byType(SelectionArea),
        ),
      )
      .selectableRegion;

  Finder paragraphFinder(_Surface surface, String text) => find.descendant(
    of: scope(surface),
    matching: find.byElementPredicate((element) {
      if (element is! RenderObjectElement) return false;
      final render = element.renderObject;
      return render is RenderParagraph && render.text.toPlainText() == text;
    }),
  );

  RenderParagraph paragraph(_Surface surface, String text) =>
      tester.renderObject(paragraphFinder(surface, text));

  SelectionContainerDelegate delegate(_Surface surface, String text) {
    final element = tester.element(paragraphFinder(surface, text));
    SelectionContainerDelegate? result;
    element.visitAncestorElements((ancestor) {
      if (ancestor.widget is SelectableRegion) return false;
      final registrar = SelectionContainer.maybeOf(ancestor);
      if (registrar is SelectionContainerDelegate) result = registrar;
      return true;
    });
    expect(result, isNotNull);
    return result!;
  }

  Rect? caret(_Surface surface) {
    final finder = find.descendant(
      of: scope(surface),
      matching: find.byKey(const ValueKey('reading-caret')),
    );
    final painter =
        tester.widget<CustomPaint>(finder).painter! as ReadingCaretPainter;
    return painter.caretRect?.shift(tester.getTopLeft(finder));
  }

  void traceCommentary(String phase) {
    if (Platform.environment['ISSUE1636_CARET_TRACE'] != '1') return;
    final selection = delegate(_Surface.commentary, _commentText);
    final range = selection.getSelection();
    debugPrint(
      'CARET_HEADER ${jsonEncode(<String, Object?>{
        'phase': phase,
        'caret': caret(_Surface.commentary)?.toString(),
        'selectedText': selection.getSelectedContent()?.plainText,
        'startOffset': range?.startOffset,
        'endOffset': range?.endOffset,
        'startPoint': selection.value.startSelectionPoint?.localPosition.toString(),
        'endPoint': selection.value.endSelectionPoint?.localPosition.toString(),
      })}',
    );
    for (final text in [_commentText, _secondCommentText]) {
      final finder = paragraphFinder(_Surface.commentary, text);
      final render = tester.renderObject<RenderParagraph>(finder);
      ReadingCaretItem? item;
      tester.element(finder).visitAncestorElements((element) {
        if (element.widget case final ReadingCaretItem value) {
          item = value;
          return false;
        }
        return true;
      });
      debugPrint(
        'CARET_HEADER_ITEM ${jsonEncode(<String, Object?>{
          'phase': phase,
          'item': item?.index,
          'identity': item?.identity.toString(),
          'nextItem': item == null ? null : region(_Surface.commentary).adjacentItem?.call(item!.index, true),
          'bounds': (render.localToGlobal(Offset.zero) & render.size).toString(),
        })}',
      );
      for (final offset in [0, text.length]) {
        final position = TextPosition(
          offset: offset,
          affinity: offset == text.length
              ? TextAffinity.upstream
              : TextAffinity.downstream,
        );
        final point = render.getOffsetForCaret(position, Rect.zero);
        debugPrint(
          'CARET_HEADER_POINT ${jsonEncode(<String, Object?>{
            'phase': phase,
            'item': item?.index,
            'offset': offset,
            'affinity': position.affinity.name,
            'local': point.toString(),
            'global': render.localToGlobal(point).toString(),
            'height': render.getFullHeightForCaret(position),
            'lastGlyphBoxes': render.getBoxesForSelection(TextSelection(baseOffset: text.length - 1, extentOffset: text.length)).map((box) => box.toString()).toList(),
          })}',
        );
      }
    }
  }

  Future<void> until(bool Function() condition, String reason) async {
    final watch = Stopwatch()..start();
    while (!condition() && watch.elapsed < const Duration(seconds: 15)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(condition(), isTrue, reason: reason);
    expect(tester.takeException(), isNull);
  }

  Future<void> mount({
    Set<_Surface> surfaces = const {_Surface.combined},
    List<String> content = const [_mainText, 'פסקה שנייה של הטקסט הראשי'],
    Size size = const Size(760, 600),
    bool secondCommentator = false,
    BookSource commentarySource = BookSource.official,
  }) async {
    final root = AppPaths.debugProfileDataRootPath;
    expect(root, isNotNull, reason: 'Run under test/flutter_test_config.dart.');
    expect(p.basename(root!), startsWith('otzaria_test_data_'));
    expect(p.equals(await AppPaths.getDataRootPath(), root), isTrue);
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await Settings.setValue(
      SettingsRepository.keyLibraryPath,
      p.join(root, 'caret-integration-library'),
    );
    expect(p.isWithin(root, DatabaseConstants.getDatabasePath()), isTrue);
    expect(p.isWithin(root, await AppPaths.getPerBookSettingsPath()), isTrue);
    await Settings.setValue(SettingsRepository.keyReadingCaretEnabled, true);
    await Settings.setValue(SettingsRepository.keyCopyWithHeaders, false);
    final repository = SettingsRepository();
    settings = SettingsBloc(
      repository: repository,
      initialSettings: repository.readSettings(),
      ensureFontLoaded: (_) async {},
    );
    notes = StubPersonalNotesBloc();
    final titles = secondCommentator ? _commentTitles : [_commentTitles.first];
    final links = [
      if (surfaces.contains(_Surface.commentary))
        for (final title in titles)
          Link(
            heRef: '$title א',
            index1: 1,
            path2: '$title.txt',
            index2: 1,
            connectionType: 'COMMENTARY',
            targetCategoryId: 1,
            targetFileType: 'txt',
            targetSource: commentarySource,
          ),
    ];
    final book = TextBook(title: 'ספר שילוב סמן');
    reader = _ReaderBloc(
      TextBookLoaded(
        book: book,
        content: content,
        fontSize: 22,
        showLeftPane: false,
        showSplitView: false,
        showPageShapeView: false,
        activeCommentators: titles,
        commentatorGroups: const [],
        availableCommentators: titles,
        links: links,
        visibleLinks: const [],
        linksByLine: {1: links},
        tableOfContents: const [],
        removeNikud: false,
        visibleIndices: [for (var i = 0; i < content.length; i++) i],
        selectedIndex: 0,
        searchText: '',
      ),
    );
    tab = TextBookTab(book: book, index: 0);
    final provider = _LibraryProvider();
    LibraryProviderManager.instance.resetForTesting();
    LibraryProviderManager.instance.seedMappingsForTesting(
      mapping: {
        for (final title in titles)
          BookCompositeKey.create(
            title: title,
            categoryId: 1,
            fileType: 'txt',
            source: commentarySource,
          ): provider,
      },
      providers: [provider],
    );
    // These fixture sources have no publisher protection. The real copy action
    // and guard still execute; only metadata IO and the final writer are local.
    BookProtectionRepository.instance.debugRepositoryFor = (_) async => null;
    debugSelectedTextCopyHandler = copied.add;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    final oldLifecycle = tester.binding.lifecycleState;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() async {
      UiSnack.hide();
      await tester.pump(const Duration(milliseconds: 300));
      debugSelectedTextCopyHandler = null;
      await tester.pumpWidget(const SizedBox.shrink());
      await reader.close();
      await settings.close();
      await notes.close();
      tab.dispose();
      selectionSync.dispose();
      inputFocus.dispose();
      LibraryProviderManager.instance.resetForTesting();
      BookProtectionRepository.instance.debugReset();
      tester.view.reset();
      tester.binding.handleAppLifecycleStateChanged(
        oldLifecycle ?? AppLifecycleState.resumed,
      );
    });
    final views = <Widget>[
      if (surfaces.contains(_Surface.combined))
        Expanded(
          child: CombinedView(
            key: _mainKey,
            data: content,
            openBookCallback: (_) {},
            openLeftPaneTab: (_, {searchText}) {},
            textSize: 22,
            showCommentaryAsExpansionTiles: false,
            tab: tab,
            selectionSyncController: selectionSync,
            onSelectedTextChanged: (text, line, column) =>
                mainSelections.add((text: text, line: line, column: column)),
          ),
        ),
      if (surfaces.contains(_Surface.commentary))
        Expanded(
          child: CommentaryListBase(
            key: _commentaryKey,
            openBookCallback: (_) {},
            fontSize: 22,
            showSearch: false,
            shrinkWrap: false,
            autofocus: false,
            selectionSyncController: selectionSync,
          ),
        ),
    ];
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: reader),
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<PersonalNotesBloc>.value(value: notes),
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
                Expanded(child: Row(children: views)),
                SizedBox(height: 46, child: TextField(focusNode: inputFocus)),
              ],
            ),
          ),
        ),
      ),
    );
    for (final surface in surfaces) {
      await until(
        () => paragraphFinder(
          surface,
          surface == _Surface.combined ? content.first : _commentText,
        ).evaluate().isNotEmpty,
        'The real reader content must load before interaction.',
      );
    }
    // Complete the scrollable child's selection registration transaction.
    await tester.pump();
  }

  Future<void> click(_Surface surface, String text, int offset) async {
    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 20));
    final render = paragraph(surface, text);
    final position = TextPosition(
      offset: offset,
      affinity: offset == text.length
          ? TextAffinity.upstream
          : TextAffinity.downstream,
    );
    final xy = render.getOffsetForCaret(position, Rect.zero);
    final local = Offset(
      xy.dx.clamp(0.1, render.size.width - 0.1),
      xy.dy + render.getFullHeightForCaret(position) / 2,
    );
    expect(render.getPositionForOffset(local).offset, offset);
    final point = render.localToGlobal(local);
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: point);
    await gesture.down(
      point,
      timeStamp: tester.binding.currentSystemFrameTimeStamp,
    );
    await tester.pump(const Duration(milliseconds: 16));
    await gesture.up(timeStamp: tester.binding.currentSystemFrameTimeStamp);
    await gesture.removePointer();
    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 20));
    expect(caret(surface), isNotNull);
  }

  Future<void> key(LogicalKeyboardKey key, {bool shift = false}) async {
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(key);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump(const Duration(milliseconds: 20));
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
    UiSnack.hide();
    await tester.pump();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadReadingCaretFonts);

  testWidgets(
    'caret Combined accepts both focus owners and keeps normal jump clearing',
    (tester) async {
      final harness = _Harness(tester);
      await harness.mount(
        content: [
          _mainText,
          for (var i = 1; i < 80; i++) 'פסקה ${i + 1} תוכן בדיקה',
        ],
      );
      await harness.click(_Surface.combined, _mainText, 0);
      final region = harness.region(_Surface.combined);
      region.selectionFocusNode.requestFocus();
      await tester.pump();
      expect(region.selectionFocusNode.hasPrimaryFocus, isTrue);
      await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
      expect(harness.mainSelections.last.text, 'בְּ');
      await harness.copy(intent: true);
      expect(harness.copied.single.plainText, 'בְּ');
      region.navigationFocusNode.requestFocus();
      await tester.pump();
      expect(region.navigationFocusNode.hasPrimaryFocus, isTrue);
      await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
      expect(harness.mainSelections.last.text, 'בְּרֵ');
      await harness.copy();
      expect(harness.copied.last.plainText, 'בְּרֵ');
      final delegate = harness.delegate(_Surface.combined, _mainText);
      final clearsBeforeJump = harness.mainSelections
          .where((selection) => selection.text == null)
          .length;
      var done = false;
      final jump = harness.tab.lines
          .scrollToLine(60, duration: Duration.zero)
          .whenComplete(() => done = true);
      await harness.until(
        () => done,
        'The ordinary reader jump must complete.',
      );
      await jump;
      expect(delegate.getSelectedContent(), isNull);
      await harness.until(
        () => harness.mainSelections.last.text == null,
        'A native jump clear must notify the parent reader.',
      );
      expect(
        harness.mainSelections.where((selection) => selection.text == null),
        hasLength(clearsBeforeJump + 1),
      );
      await harness.copy();
      expect(
        harness.copied,
        hasLength(2),
        reason: 'A normal jump retains its existing clear policy.',
      );
    },
  );

  testWidgets(
    'caret Combined Shift retains its base across virtualized neighbors',
    (tester) async {
      final content = [for (var i = 0; i < 80; i++) 'פסקה ${i + 1} תוכן בדיקה'];
      final harness = _Harness(tester);
      await harness.mount(content: content, size: const Size(500, 330));
      await harness.click(_Surface.combined, content.first, 0);
      final initialTop = harness.tab.lines.position.value!.topLine;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      for (var i = 0; i < 30; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump(const Duration(milliseconds: 20));
        await tester.pump();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(
        harness.tab.lines.position.value!.topLine,
        greaterThan(initialTop + 10),
      );
      expect(harness.mainSelections.last.text, contains(content.first));
      expect(harness.mainSelections.last.text, contains(content[25]));
      await harness.copy(intent: true);
      expect(harness.copied.single.plainText, contains(content.first));
      expect(harness.copied.single.plainText, contains(content[25]));
    },
  );

  testWidgets(
    'caret commentary focus owners use the real copy and native clear paths',
    (tester) async {
      final harness = _Harness(tester);
      await harness.mount(surfaces: {_Surface.commentary});
      for (final selectionFocus in [true, false]) {
        await harness.click(_Surface.commentary, _commentText, 0);
        final region = harness.region(_Surface.commentary);
        final focus = selectionFocus
            ? region.selectionFocusNode
            : region.navigationFocusNode;
        focus.requestFocus();
        await tester.pump();
        expect(focus.hasPrimaryFocus, isTrue);
        await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
        expect(harness.selectionSync.activeSelectionText, 'פֵּ');
        await harness.copy(intent: selectionFocus);
        expect(harness.copied.last.plainText, 'פֵּ');
        harness.selectionArea(_Surface.commentary).clearSelection();
        await tester.pump();
        expect(harness.selectionSync.activeSelectionText, isNull);
        final writes = harness.copied.length;
        await harness.copy();
        expect(harness.copied, hasLength(writes));
      }
    },
  );

  testWidgets(
    'caret two real regions keep distinct anchors and RTL ownership',
    (tester) async {
      final harness = _Harness(tester);
      await harness.mount(
        surfaces: {_Surface.combined, _Surface.commentary},
        size: const Size(1100, 650),
      );
      await harness.click(_Surface.combined, _mainText, 0);
      await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
      await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
      expect(rtlInferredReversed, isTrue);
      await harness.copy();
      expect(harness.copied.last.plainText, 'בְּרֵ');
      final mainOwner = harness.selectionSync.activeOwner;
      expect(mainOwner, isNotNull);
      final clearsBeforeCommentary = harness.mainSelections
          .where((selection) => selection.text == null)
          .length;
      await harness.click(_Surface.commentary, _commentText, 0);
      await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
      expect(harness.selectionSync.activeOwner, isNot(same(mainOwner)));
      expect(
        harness.delegate(_Surface.combined, _mainText).getSelectedContent(),
        isNull,
      );
      expect(
        harness.mainSelections.where((selection) => selection.text == null),
        hasLength(clearsBeforeCommentary + 1),
        reason: 'External ownership clears the main reader exactly once.',
      );
      expect(
        rtlInferredReversed,
        isNull,
        reason: 'A new region has only one sample; its old direction is reset.',
      );
      await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
      expect(rtlInferredReversed, isTrue);
      await harness.copy();
      expect(harness.copied.last.plainText, 'פֵּר');
      await harness.click(_Surface.combined, _mainText, 'בְּ'.length);
      await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
      expect(harness.selectionSync.activeOwner, same(mainOwner));
      expect(
        harness
            .delegate(_Surface.commentary, _commentText)
            .getSelectedContent(),
        isNull,
      );
      await harness.copy();
      expect(harness.copied.last.plainText, 'רֵ');
      expect(harness.copied, hasLength(3));
    },
  );

  testWidgets('caret commentary configured report preserves its source guard', (
    tester,
  ) async {
    final harness = _Harness(tester);
    await harness.mount(
      surfaces: {_Surface.commentary},
      commentarySource: BookSource.user,
    );
    await Settings.setValue(ShortcutValidator.reportErrorKey, 'arrowleft');
    await harness.click(_Surface.commentary, _commentText, 0);
    await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
    expect(harness.selectionSync.activeSelectionText, 'פֵּ');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(harness.selectionSync.activeSelectionText, 'פֵּ');
    expect(find.byType(Dialog), findsNothing);
    await harness.copy();
    expect(harness.copied.single.plainText, 'פֵּ');
    await Settings.setValue<String?>(ShortcutValidator.reportErrorKey, null);
    await harness.key(LogicalKeyboardKey.arrowLeft);
    expect(harness.selectionSync.activeSelectionText, isNull);
  });

  testWidgets(
    'caret commentary movement crosses a rendered group header',
    (tester) async {
      final harness = _Harness(tester);
      await harness.mount(
        surfaces: {_Surface.commentary},
        secondCommentator: true,
        size: const Size(800, 700),
      );
      await harness.until(
        () => harness
            .paragraphFinder(_Surface.commentary, _secondCommentText)
            .evaluate()
            .isNotEmpty,
        'Both commentary groups must load.',
      );
      await harness.click(
        _Surface.commentary,
        _commentText,
        _commentText.length,
      );
      final second = harness.paragraph(_Surface.commentary, _secondCommentText);
      final secondItem = find.descendant(
        of: harness.scope(_Surface.commentary),
        matching: find.byWidgetPredicate(
          (widget) => widget is ReadingCaretItem && widget.index == 3,
        ),
      );
      final referenceTitle = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: secondItem,
          matching: find.byElementPredicate(
            (element) =>
                element is RenderObjectElement &&
                element.renderObject is RenderParagraph &&
                (element.renderObject as RenderParagraph).text.toPlainText() ==
                    'א',
          ),
        ),
      );
      expect(referenceTitle.registrar, isNotNull);
      bool inReferenceTitle() =>
          harness
              .caret(_Surface.commentary)
              ?.overlaps(
                referenceTitle.localToGlobal(Offset.zero) & referenceTitle.size,
              ) ??
          false;
      harness.traceCommentary('before-down');
      await harness.key(LogicalKeyboardKey.arrowDown);
      harness.traceCommentary('after-down');
      try {
        await harness.until(
          inReferenceTitle,
          'Down skips the group button and reaches the selectable source title.',
        );
      } finally {
        harness.traceCommentary('after-wait');
      }
      await harness.key(LogicalKeyboardKey.home);
      await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
      expect(
        harness
            .delegate(_Surface.commentary, _secondCommentText)
            .getSelectedContent()
            ?.plainText,
        'א',
        reason: 'The source title remains part of the real selection area.',
      );
      await harness.key(LogicalKeyboardKey.end);
      await harness.key(LogicalKeyboardKey.arrowDown);
      await harness.until(
        () =>
            (harness.caret(_Surface.commentary)?.top ?? -1) >=
            second.localToGlobal(Offset.zero).dy - 0.5,
        'The next rendered row is the commentary body.',
      );
      await harness.key(LogicalKeyboardKey.home);
      await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
      await harness.copy();
      expect(harness.copied.single.plainText, 'ז');
      await harness.key(LogicalKeyboardKey.home);
      void traceReference(String phase) {
        if (Platform.environment['ISSUE1636_CARET_TRACE'] != '1') return;
        final bounds =
            referenceTitle.localToGlobal(Offset.zero) & referenceTitle.size;
        final caret = harness.caret(_Surface.commentary);
        debugPrint(
          'CARET_REFERENCE ${jsonEncode(<String, Object?>{
            'phase': phase,
            'attached': referenceTitle.attached,
            'bounds': bounds.toString(),
            'caret': caret?.toString(),
            'overlaps': caret?.overlaps(bounds),
            'selectedText': harness.delegate(_Surface.commentary, _secondCommentText).getSelectedContent()?.plainText,
          })}',
        );
      }

      traceReference('before-up');
      await harness.key(LogicalKeyboardKey.arrowUp);
      traceReference('after-up');
      // A valid RTL caret at the title's right edge need not overlap its box.
      // Prove the actual selection target, not an inclusive paint boundary.
      await harness.key(LogicalKeyboardKey.home);
      await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
      expect(
        harness
            .delegate(_Surface.commentary, _secondCommentText)
            .getSelectedContent()
            ?.plainText,
        'א',
        reason: 'Up visits the same selectable source title.',
      );
      traceReference('selected-title-after-up');
      await harness.key(LogicalKeyboardKey.end);
      await harness.key(LogicalKeyboardKey.arrowUp);
      final first = harness.paragraph(_Surface.commentary, _commentText);
      await harness.until(
        () =>
            harness.caret(_Surface.commentary) != null &&
            harness.caret(_Surface.commentary)!.top <
                first.localToGlobal(Offset(0, first.size.height)).dy,
        'Up returns across the same header without selecting its label.',
      );
      await harness.key(LogicalKeyboardKey.home);
      await harness.key(LogicalKeyboardKey.arrowLeft, shift: true);
      await harness.copy();
      expect(harness.copied.last.plainText, 'פֵּ');
    },
  );
}
