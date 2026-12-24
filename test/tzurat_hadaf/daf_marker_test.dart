import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart' show StateStreamable;
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/highlights/reader_highlights.dart';
import 'package:otzaria/book_common/utils/commentary_plugin_menu_entries.dart';
import 'package:otzaria/marker/services/marker_actions.dart';
import 'package:otzaria/marker/services/marker_reader_layer.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/marker/view/reader/marker_reader_menu.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/marker/models/marker_book_uid.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_book_cache.dart';
import 'package:otzaria/marker/storage/marker_database.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/models/plugin_reader_selection.dart';
import 'package:otzaria/plugins/models/text_source_map.dart';
import 'package:otzaria/plugins/services/plugin_highlight_registry.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_selection_sources.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_lines.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_highlights.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_selection_actions.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../marker/marker_test_helpers.dart';
import '../test_helpers/memory_cache_provider.dart';
import 'talmud_daf_test_support.dart';

const _book = 'ברכות';
const _line = 'מאימתי קורין את שמע';
const _rashi = 'פירוש רשי';
const _rashiAt = _line.length + 1;

/// עמוד: שורת הספר 1 ושורת רש"י אחריה. [marked] — אות ציון בין שתי המילים
/// הראשונות של שורת הספר.
DafPage _page({bool marked = false}) {
  final json = pageJson(_book, 'ב-א');
  json['srcs'] = [
    {'ref': 'ברכות ב.', 'title': _book, 'lineIndex': 1},
    {'ref': 'רש"י ב.', 'title': 'רש"י על ברכות', 'lineIndex': 4},
  ];
  (json['els'] as List<Map<String, Object?>>).single['runs'] = [
    if (marked) ...[
      [
        'מאימתי ',
        <String>[],
        [0, 0],
      ],
      [
        'ג',
        ['mk'],
      ],
      [
        'קורין את שמע',
        <String>[],
        [0, 1],
      ],
    ] else
      [
        _line,
        <String>[],
        [0, 0],
      ],
    [' ', <String>[], null],
    [
      _rashi,
      <String>[],
      [1, 0],
    ],
  ];
  return DafPage.fromJson(json);
}

TextBookLoaded _state() =>
    TextBookLoaded.initial(
      book: TextBook(title: _book),
      index: 0,
      showLeftPane: false,
      splitView: false,
    ).copyWith(
      content: const ['ברכות', _line, 'שורה אחרת'],
      showFixedPageView: true,
    );

PluginHighlight _highlight(String id, {String owner = 'marker'}) =>
    PluginHighlight(
      highlightId: id,
      ownerPluginId: owner,
      bookId: _book,
      sectionIndex: 1,
      range: const PluginTextRangeAnchor(
        layer: 'source',
        start: PluginTextOffset(grapheme: 7, codePoint: 7, utf16: 7),
        end: PluginTextOffset(grapheme: 12, codePoint: 12, utf16: 12),
        exactText: 'קורין',
        beforeText: _noContext,
        afterText: _noContext,
        occurrenceIndexInSection: 0,
        occurrenceCountInSection: 1,
      ),
      style: const PluginHighlightStyle(
        backgroundColor: '#ff0000',
        markerMode: 'text-background',
      ),
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

const _noContext = PluginAnchorContext(
  raw: '',
  normalized: '',
  maxGraphemes: 0,
  actualGraphemes: 0,
  truncatedAtBoundary: false,
);

/// שכבה כמו המרקר: הדגשה בקטע 1 של הספר הראשי, והודעה לקטע בלבד.
class _Layer extends ReaderHighlightLayer {
  final _sections = <(String?, int), _Section>{};
  final requests = <(ReaderHighlightTarget, int, Brightness)>[];
  int listenableCalls = 0;
  List<PluginHighlight> shown = const [];
  String? hiddenOwner;

  /// הקטע [index] במהדורה [version] של הספר.
  _Section section(int index, [String? version]) =>
      _sections.putIfAbsent((version, index), _Section.new);

  @override
  Listenable sectionListenable(ReaderHighlightTarget target, int index) {
    listenableCalls++;
    return section(index, target.bookVersion);
  }

  @override
  List<PluginHighlight> forSection(
    ReaderHighlightTarget target,
    int sectionIndex,
    Brightness brightness, {
    String Function()? sourceText,
  }) {
    requests.add((target, sectionIndex, brightness));
    return target.bookTitle == _book && sectionIndex == 1 ? shown : const [];
  }

  @override
  int get revision => 0;

  @override
  bool hasSection(ReaderHighlightTarget target, int sectionIndex) => false;

  @override
  void reanchorSection(
    ReaderHighlightTarget target,
    int sectionIndex, {
    required String sourceText,
    ({String raw, String processed}) Function()? display,
  }) {}

  @override
  bool hidesPluginHighlight(PluginHighlight highlight) =>
      highlight.ownerPluginId == hiddenOwner;
}

class _Section extends ChangeNotifier {
  void fire() => notifyListeners();
  bool get listened => hasListeners;
}

class _FakeTextBook implements StateStreamable<TextBookState> {
  _FakeTextBook(this.state);

  @override
  TextBookState state;
  final _controller = StreamController<TextBookState>.broadcast();

  Future<void> emit(TextBookState next) async {
    state = next;
    _controller.add(next);
    await pumpEventQueue();
  }

  Future<void> close() => _controller.close();

  @override
  Stream<TextBookState> get stream => _controller.stream;
}

void main() {
  setUpAll(() async => Settings.init(cacheProvider: MemoryCacheProvider()));

  group('marker layer on the fixed page', () {
    late _Layer layer;
    late _FakeTextBook bloc;
    late DafHighlightBinding binding;

    setUp(() {
      layer = _Layer();
      ReaderHighlights.register(layer);
      bloc = _FakeTextBook(_state());
      binding = DafHighlightBinding(bloc: bloc)
        ..palette = DafHighlightPalette.of(const ColorScheme.dark())
        ..pageLines = const [1];
    });
    tearDown(() async {
      binding.dispose();
      await bloc.close();
      ReaderHighlights.resetForTest();
      PluginHighlightRegistry.instance.clearAll(ownerPluginId: 'plugin');
    });

    List<DafDecoration> decorations() =>
        buildDafDecorations(DafTextIndex(_page()), binding.controller.spec!);

    test('a layer highlight is painted with the theme brightness', () {
      expect(decorations(), isEmpty);
      layer.shown = [_highlight('m1')];
      layer.section(1).fire();
      final painted = decorations();
      expect(painted.map((d) => (d.range, d.style)), [
        (const DafTextRange(0, 7, 12), DafDecorationStyle.fill),
      ]);
      expect(painted.single.color.r, 1.0);
      final (target, section, brightness) = layer.requests.last;
      expect(
        (target.bookTitle, section, brightness),
        (
          _book,
          1,
          Brightness.dark,
        ),
      );
    });

    test('only page lines are listened to, and not after dispose', () {
      binding.pageLines = const [2];
      expect(layer.section(1).listened, isFalse);
      expect(layer.section(2).listened, isTrue);
      binding.dispose();
      expect(layer.section(2).listened, isFalse);
    });

    test('a version switch moves the listeners to the new version', () async {
      final version = TextBook(title: _book, versionTitle: 'v2');
      await bloc.emit(_state().copyWith(book: version));
      expect(layer.section(1).listened, isFalse);
      expect(layer.section(1, 'v2').listened, isTrue);
      var repaints = 0;
      binding.controller.addListener(() => repaints++);
      layer.shown = [_highlight('m1')];
      layer.section(1, 'v2').fire();
      expect(repaints, 1);
      expect(decorations(), hasLength(1));
      expect(layer.requests.last.$1.bookVersion, 'v2');
      binding.dispose();
      expect(layer.section(1, 'v2').listened, isFalse);
    });

    test('a state change of the same book keeps the listeners', () async {
      final calls = layer.listenableCalls;
      await bloc.emit(_state().copyWith(searchText: 'קורין'));
      expect(layer.listenableCalls, calls);
      expect(layer.section(1).listened, isTrue);
    });

    test('a book that finishes loading is listened to', () async {
      binding.dispose();
      final loading = _FakeTextBook(
        TextBookLoading(TextBook(title: _book), 0, false, const []),
      );
      addTearDown(loading.close);
      final loaded = DafHighlightBinding(bloc: loading)
        ..palette = DafHighlightPalette.of(const ColorScheme.dark())
        ..pageLines = const [1];
      addTearDown(loaded.dispose);
      expect(layer.section(1).listened, isFalse);
      await loading.emit(_state());
      expect(layer.section(1).listened, isTrue);
      layer.shown = [_highlight('m1')];
      layer.section(1).fire();
      expect(
        buildDafDecorations(DafTextIndex(_page()), loaded.controller.spec!),
        hasLength(1),
      );
    });

    test('a plugin highlight the layer paints itself is not painted', () {
      PluginHighlightRegistry.instance.setHighlight(
        ownerPluginId: 'plugin',
        payload: {
          'bookId': _book,
          'sectionIndex': 1,
          'range': _highlight('p').range.toJson(),
          'style': {'backgroundColor': '#FFE066'},
        },
      );
      expect(decorations(), hasLength(1));
      layer.hiddenOwner = 'plugin';
      layer.section(1).fire();
      expect(decorations(), isEmpty);
    });
  });

  group('marker menu on the fixed page', () {
    late TextBookTab tab;
    late DafSelectionController selection;
    Object? coverError;

    DafSelectionActions actions() => DafSelectionActions(
      tab: tab,
      settings: SettingsState.initial,
      coveredText: (selection, {forPrint = false}) async {
        final error = coverError;
        if (error != null) throw error;
        return (
          text: await selection.selectedText(),
          protection: tab.bloc.state is TextBookLoaded
              ? (tab.bloc.state as TextBookLoaded).protection
              : throw StateError('state'),
          exclusiveBookLines: {
            for (final source
                in selection.selectedSourcesNow() ?? const <DafTextSource>[])
              if (source.title == _book && source.lineIndex != null)
                source.lineIndex!,
          },
        );
      },
      fallbackLine: () => 0,
      showSegmentCommentary: (_) {},
      openSidebarTab: (_) {},
    );

    setUp(() {
      coverError = null;
      tab = TextBookTab(book: TextBook(title: _book), index: 0);
      tab.bloc.emit(_state());
      final page = _page();
      selection = DafSelectionController(length: 1, loader: (_) async => page)
        ..register(0, page);
    });
    tearDown(() => selection.dispose());

    Future<List<AppContextMenuEntry>> menuFor(
      WidgetTester t,
      int start,
      int end, {
      List<DafTextSource> sources = const [],
      int? sourceWord,
    }) async {
      late BuildContext context;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      );
      final subject = actions();
      addTearDown(subject.dispose);
      selection
        ..begin(0, 0, start)
        ..extend(0, 0, end);
      await t.runAsync(() => subject.prepareContextMenu(selection));
      return subject.contextMenu(context, Offset.zero, (
        selection: selection,
        sources: sources,
        word: null,
        sourceWord: sourceWord,
      ));
    }

    bool hasMarker(List<AppContextMenuEntry> entries) =>
        entries.any((e) => e.colorRowActions != null);

    testWidgets('an exact selection offers the colours after "copy as"', (
      t,
    ) async {
      final entries = await menuFor(t, 7, 12);
      final colours = entries.indexWhere((e) => e.colorRowActions != null);
      expect(colours, greaterThan(0));
      expect(entries[colours - 1].label, 'העתק כ...');
      expect(entries[colours].colorRowActions, isNotEmpty);
    });

    testWidgets('another book without a verified source gets no colours '
        'unless marking in commentaries is on, and then disabled ones', (
      t,
    ) async {
      expect(hasMarker(await menuFor(t, _rashiAt, _rashiAt + 5)), isFalse);
      await MarkerSettings.instance.setShowInCommentaryMenu(true);
      addTearDown(() => MarkerSettings.instance.setShowInCommentaryMenu(false));
      final colours = (await menuFor(
        t,
        _rashiAt,
        _rashiAt + 5,
      )).singleWhere((e) => e.colorRowActions != null).colorRowActions!;
      expect(colours.every((c) => c.onTap == null), isTrue);
      expect(colours.first.label, contains(DafMarkerUnavailable.unverified));
    });

    testWidgets('a selection over the publisher limit gets disabled colours '
        'that say why', (t) async {
      coverError = DafCopyLimitError(3);
      final colours = (await menuFor(
        t,
        7,
        12,
      )).singleWhere((e) => e.colorRowActions != null).colorRowActions!;
      expect(colours, isNotEmpty);
      expect(colours.every((c) => c.onTap == null), isTrue);
      expect(colours.first.label, contains(DafMarkerUnavailable.limit));
    });

    testWidgets('no selection, no marker entries', (t) async {
      expect(hasMarker(await menuFor(t, 7, 7)), isFalse);
    });

    group('a click on a marked word', () {
      late MarkerBookCache previous;
      late MarkerDatabase db;

      setUp(() async {
        final store = openTestMarkerStore();
        db = store.db;
        previous = MarkerBookCache.instance;
        MarkerBookCache.instance = MarkerBookCache(
          repository: store.repository,
          changes: store.changes,
        );
        final uid = markerBookUidOf(TextBook(title: _book));
        await store.repository.importHighlights([
          highlightFor(
            'm',
            [segmentFor(1, _line, 'קורין')],
            book: _book,
            uid: uid,
          ),
        ]);
        await MarkerBookCache.instance.ensureLoaded(_book, uid);
      });
      tearDown(() {
        MarkerBookCache.instance.dispose();
        MarkerBookCache.instance = previous;
        db.close();
      });

      const bookSource = DafTextSource(
        ref: 'ברכות ב.',
        title: _book,
        lineIndex: 1,
      );
      String? submenu(List<AppContextMenuEntry> entries) =>
          entries.where((e) => e.label == 'סימון').firstOrNull?.label;

      testWidgets('offers the mark actions on its word only', (t) async {
        expect(
          submenu(await menuFor(t, 7, 7, sources: [bookSource], sourceWord: 1)),
          'סימון',
        );
        expect(
          submenu(await menuFor(t, 7, 7, sources: [bookSource], sourceWord: 2)),
          isNull,
        );
      });

      testWidgets('a word of another book on the page offers nothing', (
        t,
      ) async {
        const rashi = DafTextSource(
          ref: 'רש"י ב.',
          title: 'רש"י על ברכות',
          lineIndex: 1,
        );
        expect(
          submenu(await menuFor(t, 7, 7, sources: [rashi], sourceWord: 1)),
          isNull,
        );
      });
    });
  });

  group('commentaries and snapped selections on the fixed page', () {
    const rashiTitle = 'רש"י על ברכות';
    const rashiId = 77;
    const rashiSource = DafCoveredSource(rashiId, rashiTitle, 4, 4, 'r');
    const mainSource = DafCoveredSource(5, _book, 1, 1, 'm');
    // הספר הראשי בזהות הרשמית שבעמוד, כמו בקורא אמיתי.
    final mainBook = TextBook(id: 5, title: _book);
    late TextBookTab tab;
    late DafSelectionController selection;
    late DafSourceLines sourceLines;
    late MarkerDatabase db;
    late MarkerBookCache previousCache;
    late MarkerActions markerActions;
    late MarkerRepository repository;
    var rows = <int, String>{4: _rashi};
    var verified = <DafTextSource>[];

    /// הסימון כפי שחלונית המפרשים של הקורא שומרת אותו, מקישור לרש"י.
    final panelBook =
        commentaryTargetForLink(
              Link(
                heRef: 'ברכות ב.',
                index1: 2,
                path2: rashiTitle,
                index2: 5,
                connectionType: 'commentary',
                targetBookId: rashiId,
              ),
            ).book
            as TextBook;

    setUp(() async {
      rows = {4: _rashi};
      verified = [];
      final store = openTestMarkerStore();
      db = store.db;
      repository = store.repository;
      previousCache = MarkerBookCache.instance;
      MarkerBookCache.instance = MarkerBookCache(
        repository: store.repository,
        changes: store.changes,
      );
      markerActions = MarkerActions(repository: repository);
      sourceLines = DafSourceLines((source, line) async => rows[line]);
      await MarkerSettings.instance.setShowInCommentaryMenu(true);
      tab = TextBookTab(book: mainBook, index: 0);
      tab.bloc.emit(_state().copyWith(book: mainBook));
      final page = _page();
      selection = DafSelectionController(length: 1, loader: (_) async => page)
        ..register(0, page);
    });
    tearDown(() async {
      selection.dispose();
      sourceLines.dispose();
      await MarkerSettings.instance.setShowInCommentaryMenu(false);
      MarkerBookCache.instance.dispose();
      MarkerBookCache.instance = previousCache;
      db.close();
    });

    DafSelectionActions actions() => DafSelectionActions(
      tab: tab,
      settings: SettingsState.initial,
      coveredText: (selection, {forPrint = false}) async => (
        text: await selection.selectedText(),
        protection: (tab.bloc.state as TextBookLoaded).protection,
        exclusiveBookLines: {
          for (final source in verified)
            if (source.title == _book) source.lineIndex!,
        },
      ),
      fallbackLine: () => 0,
      showSegmentCommentary: (_) {},
      openSidebarTab: (_) {},
      verifiedSources: () async => verified,
      sourceLines: sourceLines,
      markerActions: markerActions,
    );

    Future<List<AppContextMenuColorAction>> coloursFor(
      WidgetTester t,
      int start,
      int end, {
      DafPage? page,
    }) async {
      if (page != null) {
        selection.dispose();
        selection = DafSelectionController(length: 1, loader: (_) async => page)
          ..register(0, page);
      }
      late BuildContext context;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      );
      final subject = actions();
      addTearDown(subject.dispose);
      selection
        ..begin(0, 0, start)
        ..extend(0, 0, end);
      await t.runAsync(() => subject.prepareContextMenu(selection));
      return subject
              .contextMenu(context, Offset.zero, (
                selection: selection,
                sources: const [],
                word: null,
                sourceWord: null,
              ))
              .where((e) => e.colorRowActions != null)
              .singleOrNull
              ?.colorRowActions ??
          const [];
    }

    Future<List<MarkerHighlight>> saved(String title) =>
        repository.loadBook(bookTitle: title);

    DafCoveredTextSource covered(DafCoveredSource source, int line) =>
        DafCoveredTextSource(source, line, 'ref');

    testWidgets('a commentary mark made on the page is stored under the '
        'identity of the commentary panel', (t) async {
      verified = [covered(rashiSource, 4)];
      final colours = await coloursFor(t, _rashiAt, _rashiAt + 5);
      expect(colours.first.onTap, isNotNull);
      await t.runAsync(() async {
        colours.first.onTap!();
        await pumpEventQueue();
      });
      final marks = await t.runAsync(() => saved(rashiTitle));
      expect(marks, hasLength(1));
      final mark = marks!.single;
      expect(mark.bookUid, markerCommentaryUid(panelBook));
      expect(mark.bookUid, 'id:$rashiId');
      expect(mark.segments.single.sectionIndex, 4);
      expect(mark.text, 'פירוש');
      expect(await t.runAsync(() => saved(_book)), isEmpty);
    });

    testWidgets('"in commentaries too" off hides the commentary colours', (
      t,
    ) async {
      await MarkerSettings.instance.setShowInCommentaryMenu(false);
      verified = [covered(rashiSource, 4)];
      expect(await coloursFor(t, _rashiAt, _rashiAt + 5), isEmpty);
    });

    test('a mark from the commentary panel is painted on the page', () async {
      ReaderHighlights.register(
        MarkerReaderLayer(cache: () => MarkerBookCache.instance),
      );
      addTearDown(ReaderHighlights.resetForTest);
      final uid = markerCommentaryUid(panelBook);
      await repository.importHighlights([
        highlightFor(
          'r',
          [segmentFor(4, _rashi, 'רשי')],
          book: rashiTitle,
          uid: uid,
        ),
      ]);
      await MarkerBookCache.instance.ensureLoaded(rashiTitle, uid);
      final bloc = _FakeTextBook(_state().copyWith(book: mainBook));
      addTearDown(bloc.close);
      final binding = DafHighlightBinding(bloc: bloc, sourceLines: sourceLines)
        ..palette = DafHighlightPalette.of(const ColorScheme.light())
        ..pageLines = const [1];
      addTearDown(binding.dispose);
      var repaints = 0;
      binding.controller.addListener(() => repaints++);
      binding.pageSources = dafPageSourceLines([
        mainSource,
        rashiSource,
      ], mainBook);
      // השורה נטענת ברקע, והציור מתעדכן כשהגיעה.
      await pumpEventQueue();
      expect(repaints, 1);
      final painted = buildDafDecorations(
        DafTextIndex(_page()),
        binding.controller.spec!,
      );
      final at = _rashiAt + _rashi.indexOf('רשי');
      expect(painted.map((d) => d.range), [DafTextRange(0, at, at + 3)]);
    });

    testWidgets('a click on a marked commentary word offers its actions', (
      t,
    ) async {
      final uid = markerCommentaryUid(panelBook);
      await t.runAsync(() async {
        await repository.importHighlights([
          highlightFor(
            'r',
            [segmentFor(4, _rashi, 'רשי')],
            book: rashiTitle,
            uid: uid,
          ),
        ]);
        await MarkerBookCache.instance.ensureLoaded(rashiTitle, uid);
        await sourceLines.load(rashiSource, 4);
      });
      late BuildContext context;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      );
      final subject = actions();
      addTearDown(subject.dispose);
      String? submenu(int word) => subject
          .contextMenu(context, Offset.zero, (
            selection: selection,
            sources: [covered(rashiSource, 4)],
            word: null,
            sourceWord: word,
          ))
          .where((e) => e.label == 'סימון')
          .firstOrNull
          ?.label;
      expect(submenu(1), 'סימון');
      expect(submenu(0), isNull);
    });

    test('commentary titles of more than one book are not painted', () {
      final other = DafCoveredSource(78, rashiTitle, 9, 9, 'o');
      final lines = dafPageSourceLines([
        mainSource,
        rashiSource,
        other,
        const DafCoveredSource(80, 'תוספות על ברכות', 2, 3, 't'),
      ], mainBook);
      expect(lines.map((l) => (l.source.bookId, l.line)), [(80, 2), (80, 3)]);
    });

    testWidgets('a selection over a reference mark snaps to the words it '
        'touches and saves them', (t) async {
      verified = [covered(mainSource, 1)];
      // "מתי ג קור": חלקי שתי מילים ואות ציון ביניהן.
      final colours = await coloursFor(t, 3, 11, page: _page(marked: true));
      expect(colours.first.onTap, isNotNull);
      await t.runAsync(() async {
        colours.first.onTap!();
        await pumpEventQueue();
      });
      final mark = (await t.runAsync(() => saved(_book)))!.single;
      expect(mark.text, 'מאימתי קורין');
      expect(mark.bookUid, markerBookUidOf(mainBook));
      expect(mark.segments.single.sectionIndex, 1);
      expect(mark.segments.single.range.exactText, 'מאימתי קורין');
    });

    testWidgets('a selection over two books gets disabled colours and saves '
        'nothing', (t) async {
      verified = [covered(mainSource, 1), covered(rashiSource, 4)];
      final colours = await coloursFor(t, 7, _rashiAt + 5);
      expect(colours, isNotEmpty);
      expect(colours.every((c) => c.onTap == null), isTrue);
      expect(colours.first.label, contains(DafMarkerUnavailable.mixed));
      expect(await t.runAsync(() => saved(_book)), isEmpty);
      expect(await t.runAsync(() => saved(rashiTitle)), isEmpty);
    });

    testWidgets('a printed text that is not the line gets disabled colours', (
      t,
    ) async {
      tab.bloc.emit(
        _state().copyWith(
          book: mainBook,
          content: const ['ברכות', 'שונה לגמרי מהעמוד כאן', 'שורה אחרת'],
          contentVersion: 1,
        ),
      );
      verified = [covered(mainSource, 1)];
      final colours = await coloursFor(t, 7, 12);
      expect(colours.first.label, contains(DafMarkerUnavailable.inexact));
      expect(colours.every((c) => c.onTap == null), isTrue);
      expect(await t.runAsync(() => saved(_book)), isEmpty);
    });
  });

  group('snapping on a real page', () {
    final fixture = jsonDecode(
      File(
        'test/tzurat_hadaf/fixtures/highlights/berakhot_2a_anchored.json',
      ).readAsStringSync(),
    ) as Map<String, dynamic>;
    final page = DafPage.fromJson(fixture['page'] as Map<String, dynamic>);
    final stored = (fixture['lines'] as Map<String, dynamic>).map(
      (title, lines) => MapEntry(
        title,
        (lines as Map).map((k, v) => MapEntry(int.parse(k as String), '$v')),
      ),
    );
    late DafSelectionController selection;
    setUp(() {
      selection = DafSelectionController(length: 1, loader: (_) async => page)
        ..register(0, page);
    });
    tearDown(() => selection.dispose());

    DafBookSelection? snap(String title, String from, String to) {
      final element = page.elements.indexWhere(
        (e) => e.text.contains(from) && e.text.contains(to),
      );
      final text = page.elements[element].text;
      selection
        ..begin(0, element, text.indexOf(from))
        ..extend(0, element, text.indexOf(to) + to.length);
      final lines = stored[title]!;
      return dafSnappedBookSelection(
        selection: selection,
        book: TextBook(title: title),
        renderedLine: (line) => lines[line],
        storedLine: (line) => lines[line],
      );
    }

    test('a reference mark and missing vowels do not stop the mapping', () {
      // "גמליאל גאומר": אות הציון אינה מילה של השורה, והעמוד בלי ניקוד.
      final at = snap(_book, 'גמליאל', 'אומר')!;
      final row = stored[_book]![4]!;
      expect((at.line, at.lineEnd), (4, 4));
      expect(at.text, row.split(' ').sublist(1, 3).join(' '));
      expect(row.substring(at.column), startsWith(at.text));
    });

    test('a dash of the line that the page leaves out is inside the words', () {
      const rashi = 'רש"י על ברכות';
      final at = snap(rashi, 'בתרומתן', 'כהנים');
      expect(at?.text, 'בתרומתן – כהנים');
      expect(at?.line, 3);
    });

    test('nothing for words of another book', () {
      expect(snap(_book, 'קורין', 'בערבין'), isNull);
    });
  });
}
