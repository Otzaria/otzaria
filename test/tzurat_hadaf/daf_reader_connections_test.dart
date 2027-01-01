import 'dart:async';

import 'package:otzaria/widgets/feedback/loading_indicator.dart';

import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../helpers/memory_settings_cache.dart';

import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_fonts.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_strategy.dart';

import 'dart:convert';

import 'package:otzaria/tour/bloc/tour_state.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:pdf/pdf.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_dispatcher.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/view/reader_print_actions.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/commentary_list_base.dart';
import 'package:otzaria/text_book/view/commentary_pane/commentary_pane_controller.dart';
import 'package:otzaria/text_book/view/tabbed_commentary_panel.dart';
import 'package:otzaria/widgets/layout/resizable_drag_handle.dart';
import 'package:otzaria/widgets/navigation/panel_tab_header.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_view.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/tour/models/live_tip.dart';
import 'package:otzaria/printing/reader_print_delegate.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_bloc.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_reader_actions.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_reader_geometry.dart';
import 'package:otzaria/tzurat_hadaf/models/talmud_daf_ref.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_commentary_repository.dart';
import 'package:otzaria/tzurat_hadaf/utils/talmud_daf_index_map.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_print.dart';

import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_selection_sources.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_highlights.dart';

import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_state.dart';

import '../support/search_engine_test_init.dart';
import 'talmud_daf_test_support.dart';

class FakeRepository extends Fake implements TextBookRepository {
  final calls = <({String title, int first, int last})>[];
  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async {
    calls.add((title: book.title, first: startIndex, last: endIndex));
    return [
      for (var i = startIndex; i <= endIndex; i++)
        Link(
          heRef: '${book.title}:$i',
          index1: i + 1,
          path2: 'פירוש ${book.title}',
          index2: i + 1,
          connectionType: LinkTypes.commentary,
        ),
      Link(
        heRef: 'unrelated',
        index1: 999,
        path2: 'other',
        index2: 1,
        connectionType: LinkTypes.commentary,
      ),
      Link(
        heRef: 'reference',
        index1: startIndex + 1,
        path2: 'reference',
        index2: 1,
        connectionType: LinkTypes.reference,
      ),
    ];
  }
}

class DecoratedSource extends FakeDafSource {
  DecoratedSource()
    : super({
        'ברכות': ['ב-א', 'ב-ב'],
      });
  @override
  Future<DafPage> load(DafPageRef ref) async {
    final j = pageJson(ref.tract, ref.page);
    final elements = j['els'] as List;
    elements.add({
      'c': ['head'],
      'r': 20,
      't': 3,
      'w': 40,
      'h': 3,
      'fs': 2,
      'runs': [
        ['כותרת', []],
      ],
    });
    elements.add({
      'c': ['header'],
      'l': 10,
      't': 6,
      'w': 10,
      'h': 10,
      'fs': 2,
      'bw': 1,
      'dw': 10,
      'runs': [
        ['פתיחה', []],
      ],
    });
    j['srcs'] = [
      {'ref': 'רש״י, ב., א', 'title': 'רש״י', 'lineIndex': 42},
    ];
    (elements.first as Map)['runs'] = [
      [
        'שורה',
        [],
        [0, 5],
      ],
    ];
    return DafPage.fromJson(j);
  }
}

class HostTextBloc extends Cubit<TextBookState> implements TextBookBloc {
  HostTextBloc(super.initialState, this.repository);
  @override
  final TextBookRepository repository;
  final events = <TextBookEvent>[];
  @override
  void add(TextBookEvent event) {
    events.add(event);
    final current = state;
    if (event is UpdateSelectedIndex && current is TextBookLoaded) {
      emit(
        current.copyWith(
          selectedIndex: event.index,
          clearSelectedIndex: event.index == null,
        ),
      );
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class HostSettingsBloc extends Cubit<SettingsState> implements SettingsBloc {
  HostSettingsBloc() : super(SettingsState.initial());
  final events = <SettingsEvent>[];
  @override
  void add(SettingsEvent event) => events.add(event);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class EmptyRepository extends FakeRepository {
  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => const [];
}

class HostTab extends Fake implements TextBookTab {
  HostTab(this.bloc);
  @override
  String? get markerReference => null;
  @override
  final TextBookBloc bloc;
  @override
  final toggleCommentatorsPaneNotifier = ValueNotifier<int>(0);
  @override
  final dynamicCopyRequestNotifier = ValueNotifier<DynamicCopyRequest?>(null);
  @override
  final openNotesTabNotifier = ValueNotifier<int>(0);
  @override
  final commentaryPaneRequest = ValueNotifier<bool>(false);
  @override
  CommentaryPaneController? commentaryPane;
  @override
  bool? commentaryPaneOpen;
  @override
  String get title => 'ברכות';
  @override
  bool takeNotesTabRequest() => false;

  @override
  TalmudDafRef? lastFixedPage;
}

class FakeTab extends Fake implements TextBookTab {}

class StubTour extends Mock implements TourCubit {
  @override
  Stream<TourState> get stream => const Stream.empty();
  @override
  Future<void> recordInteraction(TourInteraction interaction) async {}
}

class PrintHarness extends StatefulWidget {
  const PrintHarness({super.key, required this.tab});
  final TextBookTab tab;
  @override
  State<PrintHarness> createState() => PrintHarnessState();
}

class PrintHarnessState extends State<PrintHarness>
    with ReaderPrintActions<PrintHarness> {
  @override
  TextBookTab get readerTab => widget.tab;
  @override
  Future<Uint8List?> capturePageShapeViewPng() async =>
      throw StateError('Old screenshot path must not run');
  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () => handlePrintPress(
      TextBookLoaded.initial(
        book: TextBook(title: 'ברכות'),
        index: 0,
        showLeftPane: false,
        splitView: false,
      ).copyWith(showPageShapeView: true),
    ),
    child: const Text('הדפס מהסרגל הראשי'),
  );
}

ThemeData theme(Brightness b) => AppThemeData.light(
  AppThemeData.createColorScheme(
    b == Brightness.dark
        ? AppSeedColors.defaultDark
        : AppSeedColors.defaultLight,
    b,
  ),
  compactMenuMode: false,
);
void main() {
  setUp(() async => Settings.init(cacheProvider: MemorySettingsCache()));
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 25));
    }
  }

  test('page scope loads exact source lines; segment scope uses each own book and rejects missing addresses', () async {
    final repo = FakeRepository();
    final main = TextBook(title: 'ברכות');
    final r = DafCommentaryRepository(
      repo,
      main,
      loadExact: (book, first, last) =>
          repo.getBookLinksInRange(book, startIndex: first, endIndex: last),
      resolve: (source) async => source.title == null
          ? null
          : (book: TextBook(title: source.title!), line: source.lineIndex!),
    );
    final page = await r.page([3, 4, 8]);
    expect(page.length, 3);
    expect(repo.calls, [
      (title: 'ברכות', first: 3, last: 4),
      (title: 'ברכות', first: 8, last: 8),
    ]);
    repo.calls.clear();
    await r.segment([
      const DafTextSource(ref: 'r', title: 'רש״י', lineIndex: 42),
      const DafTextSource(ref: 't', title: 'תוספות', lineIndex: 17),
    ]);
    expect(repo.calls.map((c) => c.title), ['רש״י', 'תוספות']);
    expect(repo.calls.any((c) => c.title == 'ברכות'), false);
    await expectLater(
      r.segment([const DafTextSource(ref: 'ambiguous')]),
      throwsStateError,
    );
    await expectLater(r.segment(const []), throwsStateError);
  });

  test(
    'same titled source books retain distinct verified IDs and categories',
    () async {
      final seen = <TextBook>[];
      final r = DafCommentaryRepository(
        FakeRepository(),
        TextBook(title: 'main'),
        resolve: (s) async => (
          book: TextBook(
            id: s.ref == 'a' ? 1 : 2,
            title: 'shared',
            categoryId: 7,
            fileType: 'txt',
          ),
          line: s.lineIndex!,
        ),
        loadExact: (book, first, last) async {
          seen.add(book);
          return [];
        },
      );
      await r.segment([
        const DafTextSource(ref: 'a', lineIndex: 3),
        const DafTextSource(ref: 'b', lineIndex: 3),
      ]);
      expect(
        seen.map((b) => (b.id, b.categoryId, b.fileType, b.source.wireKey)),
        [(1, 7, 'txt', 'o'), (2, 7, 'txt', 'o')],
      );
      seen.clear();
      await r.segment([const DafTextSource(ref: 'b', lineIndex: 3)]);
      expect(seen.single.id, 2);
    },
  );

  testWidgets(
    'main print button uses only its registered reader and unregister is owner-safe',
    (t) async {
      final active = FakeTab(), other = FakeTab();
      var calls = 0;
      Future<void> first() async {
        calls++;
      }

      Future<void> second() async {
        calls += 10;
      }

      ReaderPrintDelegate.register(active, first);
      await t.pumpWidget(
        BlocProvider<TourCubit>.value(
          value: StubTour(),
          child: const SizedBox(),
        ),
      );
      await t.pumpWidget(
        BlocProvider<TourCubit>.value(
          value: StubTour(),
          child: MaterialApp(
            home: Scaffold(body: PrintHarness(tab: active)),
          ),
        ),
      );
      await t.tap(find.text('הדפס מהסרגל הראשי'));
      await t.pump();
      expect(calls, 1);
      expect(await ReaderPrintDelegate.invoke(other), false);
      ReaderPrintDelegate.register(active, second);
      ReaderPrintDelegate.unregister(active, first);
      await ReaderPrintDelegate.invoke(active);
      expect(calls, 11);
      ReaderPrintDelegate.unregister(active, second);
      expect(await ReaderPrintDelegate.invoke(active), false);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Ctrl+P and reader print button reach the same job; editing field does not print',
    (t) async {
      final jobs = <DafPrintJob>[], field = FocusNode();
      addTearDown(field.dispose);
      await t.pumpWidget(
        MaterialApp(
          theme: theme(Brightness.light),
          home: Scaffold(
            body: Column(
              children: [
                TextField(focusNode: field),
                Expanded(
                  child: TalmudDafView.withBloc(
                    createBloc: () => TalmudDafBloc(
                      tract: 'ברכות',
                      initialStem: 'ב-ב',
                      openSource: () async => FakeDafSource({
                        'ברכות': ['ב-א', 'ב-ב', 'ג-א'],
                      }),
                      loadFonts: () async => fakeFonts,
                    ),
                    onPrint: (job) async {
                      jobs.add(job);
                      return true;
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await settle(t);
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyP);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(t);
      await t.tap(find.byTooltip('הדפסה').first);
      await settle(t);
      expect(jobs.length, 2);
      expect(
        jobs.every((j) => j.kind == DafPrintKind.page && j.current == 1),
        true,
      );
      field.requestFocus();
      await t.pump();
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyP);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(t);
      expect(jobs.length, 2);
      await t.pumpWidget(const SizedBox());
      await settle(t);
    },
  );

  test(
    'protected print counts all source lines and rejects unmapped pages',
    () {
      final map = TalmudDafIndexMap.fromToc(
        ['ב-א', 'ב-ב', 'ג-א'],
        [
          TocEntry(text: 'דף ב.', index: 0, level: 1),
          TocEntry(text: 'דף ב:', index: 25, level: 1),
        ],
      );
      expect(talmudDafPrintRangeFitsLimit(map, [0], 41, 40), isTrue);
      expect(talmudDafPrintRangeFitsLimit(map, [0, 1], 40, 40), isTrue);
      expect(talmudDafPrintRangeFitsLimit(map, [0, 1], 41, 40), isFalse);
      expect(talmudDafPrintRangeFitsLimit(map, [2], 41, 40), isFalse);
    },
  );

  testWidgets(
    'the PDF contains the requested sheets',
    (t) async {
      await t.runAsync(() async {
        final page = DafPage.fromJson(pageJson('ברכות', 'ב-א'));
        expect(dafPrintSheets([1, 2, 3], 6, DafBookLayout.cover), [
          [1, 2],
          [3, null],
        ]);
        final refs = [for (var i = 0; i < 4; i++) DafPageRef('ברכות', '$i')];
        final loaded = <int>[];
        final pdf = await buildDafPrintPdf(
          pages: refs,
          selected: [1, 2, 3],
          loader: (i) async {
            loaded.add(i);
            return page;
          },
          style: DafStyle.dark,
          layout: DafBookLayout.cover,
          format: PdfPageFormat.a4,
          dpi: 36,
          sourceAttribution: 'Selected credit\nEmbedded credit',
        );
        expect(loaded, [1, 2, 3]);
        final pdfText = latin1.decode(pdf);
        expect(pdfText, startsWith('%PDF'));
        expect(pdfText, contains('Selected credit'));
        expect(pdfText, contains('Embedded credit'));
        expect(pdfText, contains('/Count 2'));
        expect(pdfText, matches(r'/Subtype\s*/Image'));
        expect(pdfText, isNot(contains('/SMask')));
      });
    },
  );

  testWidgets(
    'a clicked text source reaches the host without guessing its book from the visual stream',
    (t) async {
      final scopes = <List<DafTextSource>>[];
      await t.pumpWidget(
        MaterialApp(
          theme: theme(Brightness.light),
          home: Scaffold(
            body: TalmudDafView.withBloc(
              createBloc: () => TalmudDafBloc(
                tract: 'ברכות',
                initialStem: 'ב-א',
                openSource: () async => DecoratedSource(),
                loadFonts: () async => fakeFonts,
              ),
              onTextSources: scopes.add,
            ),
          ),
        ),
      );
      await settle(t);
      final page = t.widget<DafPageView>(find.byType(DafPageView)).page;
      final render = t.renderObject<RenderDafPage>(find.byType(DafPageView));
      final p = render.localToGlobal(
        page.fromPage(page.boxesForRange(0, 0, 1).first.center, render.size),
      );
      await t.tapAt(p);
      await settle(t);
      expect(scopes.last.single.title, 'רש״י');
      expect(scopes.last.single.lineIndex, 42);
      await t.pumpWidget(const SizedBox());
      await settle(t);
    },
  );

  testWidgets(
    'light-dark-light rebuilds prepared ink/paper with selection addresses and readable handles preserved',
    (t) async {
      final brightness = ValueNotifier(Brightness.light);
      addTearDown(brightness.dispose);
      final boundary = GlobalKey();
      await t.pumpWidget(
        ValueListenableBuilder<Brightness>(
          valueListenable: brightness,
          builder: (context, b, _) => MaterialApp(
            theme: theme(b),
            home: Scaffold(
              body: RepaintBoundary(
                key: boundary,
                child: TalmudDafView.withBloc(
                  createBloc: () => TalmudDafBloc(
                    tract: 'ברכות',
                    initialStem: 'ב-א',
                    openSource: () async => DecoratedSource(),
                    loadFonts: () async => fakeFonts,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await settle(t);
      final pager = t.state<TalmudDafPagerState>(find.byType(TalmudDafPager));
      pager.selection.begin(0, 0, 0);
      pager.selection.extend(0, 0, 4);
      await t.pump();
      final selected = await pager.selection.selectedText();
      final old = pager.cache.peek(0)!;
      for (final b in [Brightness.dark, Brightness.light]) {
        brightness.value = b;
        await settle(t);
        await settle(t);
        final ready = pager.cache.peek(0)!;
        final context = t.element(find.byType(DafPageView));
        final cs = Theme.of(context).colorScheme;
        expect(ready.style.ink, cs.onSurface);
        expect(ready.page.elements.any((e) => e.isHeader), true);
        expect(ready.page.elements.any((e) => e.isHead), true);
        expect(ready.style.paper, AppSurfaces.readerBackground(context));
        expect(await pager.selection.selectedText(), selected);
        expect(pager.selection.anchor!.offset, 0);
        final primary = cs.primary.computeLuminance(),
            paper = ready.style.paper.computeLuminance();
        final contrast = (primary > paper
            ? (primary + .05) / (paper + .05)
            : (paper + .05) / (primary + .05));
        expect(contrast, greaterThanOrEqualTo(3));
        final image =
            await (boundary.currentContext!.findRenderObject()
                    as RenderRepaintBoundary)
                .toImage();
        expect(image.width, greaterThan(0));
        image.dispose();
      }
      expect(pager.cache.peek(0), isNot(same(old)));
      await t.pumpWidget(const SizedBox());
      await settle(t);
    },
  );
  // שורה 5 נמשכת על ב-א וב-ב: בניווט מפורש המקום בשורה גובר על העמוד האחרון שהוצג.
  for (final fromSearch in [false, true]) {
    testWidgets(
      'explicit navigation in a split line ignores the last shown page (search: $fromSearch)',
      (t) async {
        final dir = tempDir();
        final path = '${dir.path}/split.db';
        writeTestDb(path, {
          'ברכות': ['ב-א', 'ב-ב'],
        });
        final book = TextBook(
          id: 7,
          title: 'ברכות',
          categoryPath: 'תלמוד בבלי/סדר זרעים',
        );
        DafOutputPolicy.debugResolve = (_) async => BookProtection.none;
        addTearDown(() {
          DafOutputPolicy.debugResolve = null;
        });
        TalmudDafRepository? held;
        await t.runAsync(() async {
          await trustTestDb(
            path,
            source: (page) => page == 'ב-א'
                ? const DafCoveredSource(7, 'ברכות', 0, 5, 'x')
                : const DafCoveredSource(7, 'ברכות', 5, 9, 'x'),
          );
          held = await TalmudDafRepository.acquire(
            path,
          );
        });
        addTearDown(() => held?.release());
        final bloc = HostTextBloc(
          TextBookLoaded.initial(
            book: book,
            index: 5,
            showLeftPane: false,
            splitView: false,
          ).copyWith(
            content: fromSearch
                ? List.generate(
                    10,
                    (i) => i == 5
                        ? 'זהו תחילת משפט ארוך מאוד עם מילים נוספות סוף'
                        : 'שורה',
                  )
                : const [],
            searchText: fromSearch ? 'סוף' : '',
          ),
          EmptyRepository(),
        );
        final settings = HostSettingsBloc(), tab = HostTab(bloc);
        addTearDown(bloc.close);
        addTearDown(settings.close);
        final lines = LineScrollController(
          initialAnchor: fromSearch
              ? null
              : const ReadingAnchor(line: 5, intraLineFraction: 0.8),
        );
        addTearDown(lines.dispose);
        TalmudDafFontLoader.debugReset();
        await t.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider<SettingsBloc>.value(value: settings),
              BlocProvider<TextBookBloc>.value(value: bloc),
            ],
            child: MaterialApp(
              theme: theme(Brightness.light),
              home: Scaffold(
                body: TalmudDafBookView(
                  dbPath: path,
                  book: book,
                  textIndex: 5,
                  lineCount: 10,
                  tab: tab,
                  lines: lines,
                  openBookCallback: (_) {},
                ),
              ),
            ),
          ),
        );
        Future<void> shown(String stem) async {
          for (var i = 0; i < 40 && tab.lastFixedPage?.stem != stem; i++) {
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 50)),
            );
            await t.pump();
          }
          expect(tab.lastFixedPage?.stem, stem);
        }

        await shown('ב-ב');
        unawaited(lines.scrollToLine(5, intraLineFraction: 0.2));
        await shown('ב-א');
        unawaited(lines.scrollToLine(5, intraLineFraction: 0.2));
        for (var i = 0; i < 40 && lines.position.value?.isTarget == true; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await t.pump();
        }
        expect(lines.position.value?.isTarget, isFalse);
        expect(lines.captureAnchor()?.viewHint, tab.lastFixedPage?.viewHint);
        await t.pumpWidget(const SizedBox());
        await settle(t);
      },
    );
  }
  testWidgets(
    'eligible host opens its existing-style sidebar; closing disconnects print and unrelated books never register',
    (t) async {
      final dir = tempDir();
      final path = '${dir.path}/host.db';
      writeTestDb(path, {
        'ברכות': ['ב-א', 'ב-ב'],
      });
      DafOutputPolicy.debugResolve = (_) async => BookProtection.none;
      addTearDown(() => DafOutputPolicy.debugResolve = null);
      TalmudDafRepository? held;
      await t.runAsync(() async {
        // ב. מכסה את שורות 0–4 של הספר, ו-ב: את 5–9.
        await trustTestDb(
          path,
          source: (page) => page == 'ב-א'
              ? const DafCoveredSource(7, 'ברכות', 0, 4, 'x')
              : const DafCoveredSource(7, 'ברכות', 5, 9, 'x'),
        );
        held = await TalmudDafRepository.acquire(
          path,
        );
      });
      final book = TextBook(
        id: 7,
        title: 'ברכות',
        categoryPath: 'תלמוד בבלי/סדר זרעים',
      );
      final toc = TocEntry(text: 'ברכות', index: 0, level: 0);
      toc.children = [
        TocEntry(text: 'דף ב.', index: 0, level: 1, parent: toc),
        TocEntry(text: 'דף ב:', index: 5, level: 1, parent: toc),
      ];
      final bloc = HostTextBloc(
        TextBookLoaded.initial(
          book: book,
          index: 0,
          showLeftPane: false,
          splitView: false,
        ),
        EmptyRepository(),
      );
      final settings = HostSettingsBloc(), tab = HostTab(bloc);
      addTearDown(bloc.close);
      addTearDown(settings.close);
      final brightness = ValueNotifier(Brightness.light);
      Widget host(TextBook book) => MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<TextBookBloc>.value(value: bloc),
        ],
        child: ValueListenableBuilder<Brightness>(
          valueListenable: brightness,
          builder: (context, b, _) => MaterialApp(
            theme: theme(b),
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(
                body: TalmudDafBookView(
                  dbPath: path,
                  book: book,
                  textIndex: 0,
                  lineCount: 10,
                  tab: tab,
                  tableOfContents: [toc],
                  openBookCallback: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      TalmudDafFontLoader.debugReset();
      await t.pumpWidget(host(book));
      for (var i = 0; i < 20 && !ReaderPrintDelegate.hasDelegate(tab); i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await t.pump();
      }
      expect(ReaderPrintDelegate.hasDelegate(tab), true);
      expect(find.byType(CommentaryListBase), findsNothing);
      await t.tap(find.byType(PanelOpenHandle));
      await settle(t);
      expect(find.byType(CommentaryListBase), findsOneWidget);
      expect(find.byType(PanelOpenHandle), findsNothing);

      final pane = find.byType(TabbedCommentaryPanel);
      final width = t.getSize(pane).width;
      // החלונית בשמאל: גרירת הידית ימינה מרחיבה אותה.
      await t.drag(find.byType(ResizableDragHandle), const Offset(600, 0));
      await settle(t);
      expect(t.getSize(pane).width, greaterThan(width));
      expect(
        settings.events.whereType<UpdateCommentaryPaneWidth>(),
        hasLength(1),
      );
      final dragged = t.getSize(pane).width;
      expect(tab.commentaryPaneOpen, isTrue);
      tab.toggleCommentatorsPaneNotifier.value++;
      await settle(t);
      expect(find.byType(PanelOpenHandle), findsOneWidget);
      expect(tab.commentaryPaneOpen, isFalse);
      tab.toggleCommentatorsPaneNotifier.value++;
      await settle(t);
      expect(t.getSize(pane).width, dragged);

      // פתיחה מקישור מחזירה ללשונית המפרשים, כמו ב"מפרשים בצד".
      tab.commentaryPane!.selectTab(kLinksTabIndex);
      tab.commentaryPaneRequest.value = true;
      await settle(t);
      expect(tab.commentaryPaneRequest.value, isFalse);
      expect(tab.commentaryPane!.isShowing(kCommentaryTabIndex), isTrue);
      brightness.value = Brightness.dark;
      await settle(t);
      await settle(t);
      expect(
        Theme.of(t.element(find.byType(CommentaryListBase))).brightness,
        Brightness.dark,
      );
      await t.pumpWidget(const SizedBox());
      await settle(t);
      expect(ReaderPrintDelegate.hasDelegate(tab), false);
      final savedWidth = settings.events
          .whereType<UpdateCommentaryPaneWidth>()
          .single
          .commentaryPaneWidth;
      expect(savedWidth, dragged);
      settings.emit(settings.state.copyWith(commentaryPaneWidth: savedWidth));
      await t.pumpWidget(host(book));
      for (var i = 0; i < 20 && !ReaderPrintDelegate.hasDelegate(tab); i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await t.pump();
      }
      await settle(t);
      // החלונית נשארה פתוחה בכרטיסייה, ולכן היא משוחזרת בלי לחיצה על הידית.
      expect(find.byType(PanelOpenHandle), findsNothing);
      expect(t.getSize(pane).width, dragged);
      await t.pumpWidget(const SizedBox());
      await settle(t);
      await t.pumpWidget(host(TextBook(title: 'משלי', categoryPath: 'תנ״ך')));
      for (var i = 0; i < 8; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await t.pump();
      }
      expect(ReaderPrintDelegate.hasDelegate(tab), false);
      expect(find.byType(TalmudDafPager), findsNothing);
      await t.pumpWidget(const SizedBox());
      await settle(t);
      await t.runAsync(() => held!.release());

      tab.toggleCommentatorsPaneNotifier.dispose();
      brightness.dispose();
      dir.deleteSync(recursive: true);
    },
  );

  testWidgets(
    'tapping a segment selects it without opening the pane (#8573); a foreign source loads separately',
    (t) async {
      final dir = tempDir();
      final path = '${dir.path}/tap.db';
      writeTestDb(path, {
        'ברכות': ['ב-א', 'ב-ב'],
      });
      DafOutputPolicy.debugResolve = (_) async => BookProtection.none;
      addTearDown(() => DafOutputPolicy.debugResolve = null);
      TalmudDafRepository? held;
      await t.runAsync(() async {
        // ב. מכסה את שורות 0–4 של הספר, ו-ב: את 5–9.
        await trustTestDb(
          path,
          source: (page) => page == 'ב-א'
              ? const DafCoveredSource(7, 'ברכות', 0, 4, 'x')
              : const DafCoveredSource(7, 'ברכות', 5, 9, 'x'),
        );
        held = await TalmudDafRepository.acquire(
          path,
        );
      });
      final book = TextBook(
        id: 7,
        title: 'ברכות',
        categoryPath: 'תלמוד בבלי/סדר זרעים',
      );
      final toc = TocEntry(text: 'ברכות', index: 0, level: 0);
      toc.children = [
        TocEntry(text: 'דף ב.', index: 0, level: 1, parent: toc),
        TocEntry(text: 'דף ב:', index: 5, level: 1, parent: toc),
      ];
      final bloc = HostTextBloc(
        TextBookLoaded.initial(
          book: book,
          index: 0,
          showLeftPane: false,
          splitView: false,
        ),
        EmptyRepository(),
      );
      final settings = HostSettingsBloc(), tab = HostTab(bloc);
      addTearDown(bloc.close);
      addTearDown(settings.close);
      TalmudDafFontLoader.debugReset();
      final opened = <OpenedTab>[];
      DafResolvedTarget? found;
      await t.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<TextBookBloc>.value(value: bloc),
          ],
          child: MaterialApp(
            navigatorKey: AppWindowKeys.current.navigator,
            theme: theme(Brightness.light),
            home: Scaffold(
              body: TalmudDafBookView(
                dbPath: path,
                book: book,
                textIndex: 0,
                lineCount: 10,
                tab: tab,
                tableOfContents: [toc],
                openBookCallback: opened.add,
                resolveTarget: (target) async =>
                    target.title == 'שגיאה' ? throw StateError('busy') : found,
              ),
            ),
          ),
        ),
      );
      for (
        var i = 0;
        i < 20 && (DafReaderCommands.forTab(tab)?.pageLines ?? []).isEmpty;
        i++
      ) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await t.pump();
      }
      final commands = DafReaderCommands.forTab(tab)!;
      expect(commands.pageLines.first, 0, reason: 'the first page');
      expect(find.byType(CommentaryListBase), findsNothing);

      Future<void> wait() async {
        for (var i = 0; i < 4; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await settle(t);
        }
      }

      final reader = t.widget<TalmudDafView>(find.byType(TalmudDafView));
      final ownLine = DafCoveredTextSource(
        const DafCoveredSource(7, 'ברכות', 3, 3, 'x'),
        3,
        'ברכות ב., ד',
      );
      final otherSameName = DafCoveredTextSource(
        const DafCoveredSource(8, 'ברכות', 3, 3, 'y'),
        3,
        ownLine.ref,
      );
      final paneClosed = find.byType(PanelOpenHandle);
      reader.onSegmentTap!([ownLine], isMark: false);
      await settle(t);
      expect(bloc.events.whereType<UpdateSelectedIndex>().last.index, 3);
      expect(paneClosed, findsOneWidget);
      expect(tab.commentaryPane!.isOpen, isFalse);

      // לחיצה על סימן הפניה היא בקשה לראות את המפרש, ולכן פותחת.
      reader.onSegmentTap!([ownLine], isMark: true);
      await settle(t);
      expect(paneClosed, findsNothing);
      tab.toggleCommentatorsPaneNotifier.value++;
      await settle(t);
      reader.onSegmentTap!([ownLine], isMark: false);
      await settle(t);
      expect(paneClosed, findsOneWidget, reason: 'סגירה נשמרת בלחיצה הבאה');

      await t.tap(paneClosed);
      await settle(t);
      expect(
        t.widget<CommentaryListBase>(find.byType(CommentaryListBase)).indexes,
        [3],
      );

      // גלילה לעמוד הבא: הקטע נשאר בחלונית, ושורות העמוד מתחלפות.
      final tract = tab.lastFixedPage!.tract;
      reader.onVisiblePagesChanged!(TalmudDafRef(tract, 'ב-ב'), [
        TalmudDafRef(tract, 'ב-ב'),
      ]);
      await wait();
      expect(commands.pageLines, [5, 6, 7, 8, 9]);
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      settings.emit(
        settings.state.copyWith(
          commentatorsFontSize: settings.state.commentatorsFontSize + 1,
        ),
      );
      await wait();
      expect(find.byType(LoadingIndicator), findsNothing);
      expect(
        t.widget<CommentaryListBase>(find.byType(CommentaryListBase)).indexes,
        [3],
      );
      reader.onVisiblePagesChanged!(TalmudDafRef(tract, 'ב-א'), [
        TalmudDafRef(tract, 'ב-א'),
      ]);
      await wait();
      expect(tab.lastFixedPage, TalmudDafRef(tract, 'ב-א'));

      reader.onSegmentTap!([otherSameName], isMark: false);
      await wait();
      expect(bloc.events.whereType<UpdateSelectedIndex>().last.index, isNull);
      expect(find.byType(CommentaryListBase), findsNothing);
      expect(
        find.widgetWithText(OtzariaEmptyState, 'לא ניתן לטעון מפרשים לקטע זה'),
        findsOneWidget,
      );

      // קטע מעורב: שורת הספר ברשימה הרגילה, והמקור הזר בנפרד מתחתיה.
      reader.onSegmentTap!([ownLine, otherSameName], isMark: false);
      await wait();
      expect(
        t.widget<CommentaryListBase>(find.byType(CommentaryListBase)).indexes,
        [3],
      );
      expect(find.text('מקורות מספרים אחרים'), findsOneWidget);
      expect(
        find.widgetWithText(OtzariaEmptyState, 'לא ניתן לטעון מפרשים לקטע זה'),
        findsOneWidget,
      );

      // שינוי קטע בעוד החלונית פתוחה מרענן את ה-Future ואת שורות הבחירה.
      reader.onTextSources!([
        DafCoveredTextSource(
          const DafCoveredSource(7, 'ברכות', 1, 1, 'z'),
          1,
          'ברכות ב., ב',
        ),
      ]);
      await wait();
      expect(find.text('מקורות מספרים אחרים'), findsNothing);
      expect(
        t.widget<CommentaryListBase>(find.byType(CommentaryListBase)).indexes,
        [1],
      );

      // בחירה מפורשת "לפי עמוד" נשמרת גם כשלוחצים על קטע.
      await t.tap(find.byTooltip('מפרשים לפי עמוד'));
      await settle(t);
      expect(bloc.events.whereType<UpdateSelectedIndex>().last.index, isNull);
      expect(
        t.widget<CommentaryListBase>(find.byType(CommentaryListBase)).indexes,
        [0, 1, 2, 3, 4],
      );
      reader.onSegmentTap!([
        DafCoveredTextSource(
          const DafCoveredSource(7, 'ברכות', 1, 1, 'z'),
          1,
          'ברכות ב., ב',
        ),
      ], isMark: false);
      await settle(t);
      expect(bloc.events.whereType<UpdateSelectedIndex>().last.index, 1);
      expect(
        t.widget<CommentaryListBase>(find.byType(CommentaryListBase)).indexes,
        [0, 1, 2, 3, 4],
      );

      // יעד: נפתח בשורה שאותרה; כתובת חסרה פותחת את הספר, וספר חסר רק מודיע.
      final events = bloc.events.length;
      final foreign = TextBook(id: 9, title: 'טור');
      const target = DafTextSource(ref: 'סימן ב', title: 'טור');
      found = (book: foreign, line: 6);
      reader.onTargetTap!(target);
      await settle(t);
      expect((opened.single as TextBookTab).book.id, 9);
      expect((opened.single as TextBookTab).index, 6);
      found = (book: foreign, line: null);
      reader.onTargetTap!(target);
      await settle(t);
      expect((opened.last as TextBookTab).index, 0);
      expect(
        find.text(
          UiSnack.normalizeFinalPeriod(
            CommonMessages.headerNotFoundOpeningStart('סימן ב', 'טור'),
          ),
        ),
        findsOneWidget,
      );
      found = null;
      for (final title in ['טור', 'שגיאה']) {
        reader.onTargetTap!(DafTextSource(ref: 'סימן ב', title: title));
        await settle(t);
        expect(find.text(CommonMessages.cannotOpenBook(title)), findsOneWidget);
      }
      expect(opened, hasLength(2));
      expect(bloc.events, hasLength(events));
      expect(t.takeException(), isNull);
      for (final tab in opened) {
        tab.dispose();
      }
      UiSnack.hide();
      await settle(t);

      await t.pumpWidget(const SizedBox());
      await settle(t);
      await t.runAsync(() async {
        await held!.release();
        await TalmudDafRepository.debugCloseAll();
      });
      tab.toggleCommentatorsPaneNotifier.dispose();
      dir.deleteSync(recursive: true);
    },
  );

  testWidgets(
    'search navigation lands on the page of the selected match; a plain jump does not',
    (t) async {
      if (!await tryInitSearchEngine()) {
        return markTestSkipped(searchEngineSkipReason);
      }
      final dir = tempDir();
      final path = '${dir.path}/landing.db';
      // שורה 4 מתחלקת בין שני העמודים; העמודים בלי כתובות, כמו במסד האמיתי.
      const halves = {'ב-א': 'אלף בית גימל', 'ב-ב': 'דלת הא ווו'};
      writeTestDb(
        path,
        {'ברכות': halves.keys.toList()},
        page: (tract, stem) {
          final json = pageJson(tract, stem);
          ((json['els']! as List).single as Map<String, Object?>)['runs'] = [
            [halves[stem], <String>[]],
          ];
          return json;
        },
      );
      await t.runAsync(
        () => trustTestDb(
          path,
          source: (_) => const DafCoveredSource(103, 'ברכות', 4, 4, 'test'),
        ),
      );
      DafOutputPolicy.debugResolve = (_) async => BookProtection.none;
      final held = await t.runAsync(
        () => TalmudDafRepository.acquire(
          path,
        ),
      );
      addTearDown(() {
        DafOutputPolicy.debugResolve = null;
      });
      const stored = 'אָלֶף בֵּית גִּימֶל דָּלֶת הֵא וָוו';
      final book = TextBook(
        id: 103,
        title: 'ברכות',
        categoryPath: 'תלמוד בבלי/סדר זרעים',
      );
      final bloc = HostTextBloc(
        TextBookLoaded.initial(
          book: book,
          index: 4,
          showLeftPane: false,
          splitView: false,
        ).copyWith(
          content: List.filled(6, '')..[4] = stored,
          searchText: 'בית',
          alternativeWords: const {
            0: ['הא'],
          },
        ),
        EmptyRepository(),
      );
      final settings = HostSettingsBloc();
      final lines = LineScrollController();
      addTearDown(bloc.close);
      addTearDown(settings.close);
      addTearDown(lines.dispose);
      TalmudDafFontLoader.debugReset();
      await t.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<TextBookBloc>.value(value: bloc),
          ],
          child: MaterialApp(
            theme: theme(Brightness.light),
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(
                body: TalmudDafBookView(
                  dbPath: path,
                  book: book,
                  textIndex: 4,
                  lineCount: 6,
                  lines: lines,
                  tab: _NavTab(bloc, lines),
                  openBookCallback: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      String? shown() {
        final pager = find.byType(TalmudDafPager);
        if (pager.evaluate().isEmpty) return null;
        final state = t.element(pager).read<TalmudDafBloc>().state;
        return state is TalmudDafReady ? state.current.stem : null;
      }

      Future<void> waitFor(String stem) async {
        for (var i = 0; i < 60 && shown() != stem; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await t.pump();
        }
      }

      await waitFor('ב-א');
      expect(shown(), 'ב-א');
      final clean = cleanLineForSearch(stored);
      double at(String word) =>
          matchFractionInLine(stored, word, matchOffset: clean.indexOf(word));
      // מילות ההתאמה בגוון "נוכחי": הא היא מילה 4, בית מילה 1.
      List<int?> current() {
        final view = find.byType(TalmudDafView);
        final palette = DafHighlightPalette.of(
          Theme.of(t.element(view)).colorScheme,
        );
        return [
          for (final mark
              in t.widget<TalmudDafView>(view).highlights!.spec!.search)
            if (mark.color == palette.searchCurrent) mark.wordStart,
        ];
      }

      for (final (fraction, stem, words) in [
        (at('הא'), 'ב-ב', [4]),
        (0.0, 'ב-א', <int>[]),
        (at('הא'), 'ב-ב', [4]),
        (at('בית'), 'ב-א', [1]),
      ]) {
        unawaited(lines.scrollToLine(4, intraLineFraction: fraction));
        await waitFor(stem);
        expect(shown(), stem, reason: 'fraction $fraction');
        for (var i = 0; i < 60 && "${current()}" != "$words"; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await t.pump();
        }
        expect(current(), words, reason: 'fraction $fraction');
      }
      await t.pumpWidget(const SizedBox());
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 20));
      }
      await t.runAsync(() async {
        await held!.release();
        await TalmudDafRepository.debugCloseAll();
      });
      dir.deleteSync(recursive: true);
    },
  );
}

class _NavTab extends HostTab {
  _NavTab(super.bloc, this._lines);
  final LineScrollController _lines;
  @override
  LineScrollController get lines => _lines;
}
