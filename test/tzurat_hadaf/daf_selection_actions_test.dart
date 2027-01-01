import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/messages/pdf_messages.dart';
import 'package:otzaria/core/messages/text_book_messages.dart';
import 'package:otzaria/core/ui_snack.dart' as ui_snack;
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_runtime_dispatcher.dart';
import 'package:otzaria/plugins/services/context_menu_registry.dart';
import 'package:otzaria/plugins/services/plugin_webview_runtime.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_dispatcher.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/commentators_context_menu.dart';
import 'package:otzaria/text_book/view/selection/selected_text_copy.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_reader_actions.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_reader_geometry.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_selection_sources.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_selection_actions.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../test_helpers/memory_cache_provider.dart';
import 'talmud_daf_test_support.dart';
import '../test_helpers/book_bookmark_guard.dart';
import '../test_helpers/context_menu_description.dart';

const _book = 'ברכות';
const _text = 'בָּרוּךְ אַתָּה ועוד';
const _rashi = 'פירוש רשי';
// מיקום תחילת טקסט רש"י ברכיב: אחרי טקסט הגמרא והרווח שביניהם.
const _rashiAt = _text.length + 1;

DafPage _page() {
  final json = pageJson(_book, 'ב-א');
  json['srcs'] = [
    {'ref': 'ברכות ב.', 'title': _book, 'lineIndex': 1},
    {'ref': 'רש"י ב.', 'title': 'רש"י על ברכות', 'lineIndex': 4},
  ];
  final element = (json['els'] as List<Map<String, Object?>>).single;
  element['runs'] = [
    [
      _text,
      <String>[],
      [0, 0],
    ],
    [
      ' ',
      <String>[],
      null,
    ],
    [
      _rashi,
      <String>[],
      [1, 0],
    ],
  ];
  return DafPage.fromJson(json);
}

void main() {
  setUpAll(() async => Settings.init(cacheProvider: MemoryCacheProvider()));
  tearDown(() => debugSelectedTextCopyHandler = null);

  late TextBookTab tab;
  late DafSelectionController selection;
  late List<(String?, int?, int?)> reported;
  Object? coverError;
  Completer<String>? pendingCover;
  String? coverText;
  var coverProtection = BookProtection.none;
  Set<int>? exclusiveBookLines;
  var coverCalls = 0;

  DafSelectionActions actions({
    void Function(List<DafTextSource>)? onSegment,
    DafSelectionController? Function()? currentSelection,
    Future<List<DafTextSource>> Function()? completeReportSources,
  }) => DafSelectionActions(
    tab: tab,
    settings: SettingsState.initial,
    coveredText: (selection, {forPrint = false}) async {
      coverCalls++;
      final error = coverError;
      if (error != null) throw error;
      final pending = pendingCover;
      final text = pending != null
          ? await pending.future
          : coverText ?? await selection.selectedText();
      return (
        text: text,
        protection: coverProtection,
        exclusiveBookLines:
            exclusiveBookLines ??
            {
              for (final source
                  in selection.selectedSourcesNow() ?? const <DafTextSource>[])
                if (source.title == _book && source.lineIndex != null)
                  source.lineIndex!,
            },
      );
    },
    fallbackLine: () => 0,
    showSegmentCommentary: onSegment ?? (_) {},
    openSidebarTab: (_) {},
    currentSelection: currentSelection,
    completeReportSources: completeReportSources,
    onSelectedTextChanged: (text, line, column) =>
        reported.add((text, line, column)),
  );

  setUp(() {
    coverError = null;
    pendingCover = null;
    coverText = null;
    coverProtection = BookProtection.none;
    exclusiveBookLines = null;
    coverCalls = 0;
    reported = [];
    tab = TextBookTab(book: TextBook(title: _book), index: 0);
    tab.bloc.emit(
      TextBookLoaded.initial(
        book: tab.book,
        index: 0,
        showLeftPane: false,
        splitView: false,
      ).copyWith(
        content: const ['ברכות', _text, 'שורה אחרת'],
        showFixedPageView: true,
      ),
    );
    final page = _page();
    selection = DafSelectionController(length: 1, loader: (_) async => page)
      ..register(0, page);
  });
  tearDown(() => selection.dispose());

  test('dafBookLines maps only sources of the open book', () {
    final book = TextBook(title: _book);
    const gemara = DafTextSource(ref: 'a', title: _book, lineIndex: 3);
    const rashi = DafTextSource(ref: 'b', title: 'רש"י', lineIndex: 1);
    const outOfRange = DafTextSource(ref: 'c', title: _book, lineIndex: 99);
    ({List<int> lines, bool complete}) map(List<DafTextSource> sources) =>
        dafBookLines(sources, book, 10);
    expect(map(const [gemara]).lines, [3]);
    expect(map(const [gemara]).complete, isTrue);
    expect(map(const [rashi, gemara]).lines, [3]);
    expect(map(const [rashi, gemara]).complete, isFalse);
    expect(map(const [outOfRange]).lines, isEmpty);
    expect(map(const [outOfRange]).complete, isFalse);
  });

  test('selection reaches the tab with its book line, and clears', () async {
    final subject = actions();
    selection
      ..begin(0, 0, 0)
      ..extend(0, 0, 6);
    await subject.selectionChanged(
      selection,
      await selection.selectedSources(),
    );
    expect(reported.single.$1, _text.substring(0, 6));
    expect(reported.single.$2, 1);
    // תחילת המילה הראשונה נמצאת פעם אחת בדיוק בשורת הספר.
    expect(reported.single.$3, 0);
    expect(subject.bookSelection?.line, 1);
    expect(subject.selectedText, _text.substring(0, 6));

    selection.clear();
    await subject.selectionChanged(selection, const []);
    expect(reported.last, (null, null, null));
    // קליק נוסף בלי בחירה אינו מדווח שוב.
    await subject.selectionChanged(selection, const []);
    expect(reported, hasLength(2));
  });

  test('a hidden standalone dash does not anchor a repeated word', () async {
    const line = 'אמר – א א א';
    tab.bloc.emit(
      (tab.bloc.state as TextBookLoaded).copyWith(
        content: const ['ברכות', line],
        displayPolicy: TextDisplayPolicy.empty.merged(
          TextDisplayBookClass.general,
          const TextDisplaySlot(
            target: TextTarget.body,
            view: TextView.regular,
            channel: TextChannel.display,
          ),
          const TextDisplayPatch(punctuation: MarkVisibility.hide),
        ),
      ),
    );
    final json = pageJson(_book, 'ב-א');
    json['srcs'] = [
      {'ref': 'ברכות ב.', 'title': _book, 'lineIndex': 1},
    ];
    (json['els'] as List<Map<String, Object?>>).single['runs'] = [
      [
        line,
        <String>[],
        [0, 0],
      ],
    ];
    final page = DafPage.fromJson(json);
    final middle = DafSelectionController(length: 1, loader: (_) async => page)
      ..register(0, page);
    addTearDown(middle.dispose);
    final subject = actions();
    middle
      ..begin(0, 0, 8)
      ..extend(0, 0, 9);
    await subject.selectionChanged(middle, await middle.selectedSources());
    // בשורה המוצגת "אמר א א א" האמצעית בעמודה 6; 8 היא המילה האחרונה.
    expect(subject.bookSelection, isNull);
    expect(reported.single.$3, isNot(8));
  });

  test('the tab print prints the selection only when there is one', () async {
    final commands = DafReaderCommands();
    addTearDown(commands.dispose);
    var printed = 0;
    commands.attachSelectionPrint(() async => ++printed > 0);
    expect(await commands.printSelection(), isFalse);
    commands.attachSelection(selection);
    expect(await commands.printSelection(), isFalse);
    selection
      ..begin(0, 0, 0)
      ..extend(0, 0, 3);
    expect(await commands.printSelection(), isTrue);
    expect(printed, 1);
  });

  test('a zoom step alone does not rebuild the toolbar', () async {
    final commands = DafReaderCommands();
    addTearDown(commands.dispose);
    var reports = 0;
    commands.addListener(() => reports++);
    Future<void> report(
      double scale, {
      DafBookLayout layout = DafBookLayout.single,
      bool nextFitIsPage = false,
      bool spreadsAllowed = true,
    }) async {
      commands.report(
        layout: layout,
        scale: scale,
        nextFitIsPage: nextFitIsPage,
        spreadsAllowed: spreadsAllowed,
      );
      await pumpEventQueue();
    }

    await report(1);
    reports = 0;
    await report(1.2);
    expect(commands.scale, 1.2);
    expect(reports, 0);
    // כל מה שהסרגל מציג עדיין בונה אותו.
    await report(1.5, nextFitIsPage: true);
    expect(commands.scale, 1.5);
    expect(reports, 1);
    await report(1.5);
    expect(reports, 2);
    await report(1.5, spreadsAllowed: false);
    expect(reports, 3);
    await report(1.5, spreadsAllowed: false, layout: DafBookLayout.cover);
    expect(reports, 4);
  });

  test('reset clears a selection left by the previous view', () {
    actions().reset();
    expect(reported, [(null, null, null)]);
  });

  test('copy goes through the reader copy profile', () async {
    final copied = <({String plainText, String htmlText})>[];
    debugSelectedTextCopyHandler = copied.add;
    selection
      ..begin(0, 0, 0)
      ..extend(0, 0, _text.length);
    final state = tab.bloc.state as TextBookLoaded;
    await actions().copy(
      selection,
      profile: state
          .displayProfile(target: TextTarget.body, channel: TextChannel.copy)
          .copyWith(nikud: MarkVisibility.hide),
    );
    expect(copied.single.plainText, 'ברוך אתה ועוד');
  });

  test('fixed-page copy keeps HTML and range links without body markers', () async {
    const prefix = 'בָּרוּךְ ';
    const citation = 'אַתָּה';
    final point = Link(
      heRef: 'רש"י ב, א',
      index1: 2,
      path2: 'רש"י על ברכות',
      index2: 1,
      connectionType: 'commentary',
      anchorStart: prefix.length,
      anchorLabel: 'א',
    );
    final range = Link(
      heRef: 'תהלים א, א',
      index1: 2,
      path2: 'תהלים',
      index2: 1,
      connectionType: 'LINKER',
      targetBookId: 42,
      anchorStart: prefix.length,
      anchorEnd: prefix.length + citation.length,
    );
    tab.bloc.emit(
      (tab.bloc.state as TextBookLoaded).copyWith(
        content: const ['ברכות', '<small>$_text</small>', 'שורה אחרת'],
        links: [point, range],
        linksByLine: {
          2: [point, range],
        },
      ),
    );
    final copied = <({String plainText, String htmlText})>[];
    debugSelectedTextCopyHandler = copied.add;
    selection
      ..begin(0, 0, 0)
      ..extend(0, 0, _text.length);

    await actions().copy(selection);

    expect(copied.single.plainText, _text);
    expect(
      copied.single.htmlText,
      '<small>$prefix<a href="otzaria://open/book/42?index=0">$citation</a> ועוד</small>',
    );
  });

  testWidgets('reference marks reach neither the clipboard nor the search', (
    t,
  ) async {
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
    final copied = <({String plainText, String htmlText})>[];
    debugSelectedTextCopyHandler = copied.add;
    final json = pageJson(_book, 'ב-א');
    json['srcs'] = [
      {'ref': 'ברכות ב.', 'title': _book, 'lineIndex': 1},
    ];
    (json['els'] as List<Map<String, Object?>>).single['runs'] = [
      [
        'א',
        ['mk'],
        null,
      ],
      [
        _text,
        <String>[],
        [0, 0],
      ],
    ];
    final page = DafPage.fromJson(json);
    final coverage = DafSourceCoverage(
      const {},
      anchored: {
        DafSourceCoverage.pageKey(page.tract, page.page): const [
          DafCoveredSource(1, _book, 1, 1, 'x'),
        ],
      },
    );
    final marked = DafSelectionController(length: 1, loader: (_) async => page)
      ..register(0, page)
      ..begin(0, 0, 0)
      ..extend(0, 0, 1 + _text.length);
    addTearDown(marked.dispose);
    final subject = DafSelectionActions(
      tab: tab,
      settings: SettingsState.initial,
      coveredText: (selection, {forPrint = false}) => coveredDafSelection(
        selection,
        (_) async => page,
        coverage,
        forPrint: forPrint,
        resolve: (_) async => BookProtection.none,
      ),
      fallbackLine: () => 0,
      showSegmentCommentary: (_) {},
      openSidebarTab: (_) {},
      onSelectedTextChanged: (text, line, column) =>
          reported.add((text, line, column)),
      openLeftPaneTab: (_, {searchText}) =>
          reported.add((searchText, null, null)),
    );
    await t.runAsync(() async {
      await subject.copy(marked);
      await subject.selectionChanged(marked, await marked.selectedSources());
    });
    expect(await marked.selectedText(includeMarks: true), 'א$_text');
    expect(copied.single.plainText, _text);
    expect(copied.single.htmlText, isNot(contains('א$_text')));
    // המיפוי לשורת הספר לא השתנה: השורה ידועה, ובלי עמודה מדויקת.
    expect(reported, [(_text, 1, null)]);

    reported.clear();
    final search = subject
        .contextMenu(context, Offset.zero, (
          selection: marked,
          sources: const [],
          word: null,
          sourceWord: null,
        ))
        .firstWhere((entry) => entry.label?.startsWith('חפש "') ?? false);
    search.onTap!();
    expect(reported.single.$1, isNotNull);
    expect(reported.single.$1, isNot(startsWith('א')));
  });

  test('copy snapshots text before waiting for its sources', () async {
    final copied = <({String plainText, String htmlText})>[];
    debugSelectedTextCopyHandler = copied.add;
    final page = _page();
    final pending = Completer<void>();
    final snapshot = _DeferredSourcesSelection(page, pending.future)
      ..register(0, page)
      ..begin(0, 0, 0)
      ..extend(0, 0, _text.length);
    addTearDown(snapshot.dispose);
    final copying = actions().copy(snapshot);
    snapshot
      ..begin(0, 0, _rashiAt)
      ..extend(0, 0, _rashiAt + _rashi.length);
    pending.complete();
    await copying;
    expect(copied.single.plainText, _text);
  });

  testWidgets('publisher limit shows the copy-limit message', (t) async {
    coverError = DafCopyLimitError(40);
    await t.pumpWidget(
      MaterialApp(
        navigatorKey: ui_snack.navigatorKey,
        home: const Scaffold(body: SizedBox()),
      ),
    );
    selection
      ..begin(0, 0, 0)
      ..extend(0, 0, 4);
    await t.runAsync(() => actions().copy(selection));
    await t.pump();
    expect(
      find.text(
        ui_snack.UiSnack.normalizeFinalPeriod(
          TextBookMessages.copyLimitedByPublisher(40),
        ),
      ),
      findsOne,
    );
    ui_snack.UiSnack.hide();
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('menu has the reader actions, also without a selection', (
    t,
  ) async {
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
    List<DafTextSource>? segment;
    final subject = actions(onSegment: (s) => segment = s);
    const clicked = [
      DafTextSource(ref: 'ברכות ב.', title: _book, lineIndex: 1),
    ];
    final entries = subject.contextMenu(context, Offset.zero, (
      selection: selection,
      sources: clicked,
      word: 'אתה',
      sourceWord: 1,
    ));
    final labels = entries.map((e) => e.label).toList();
    expect(entries.first.iconActions, isNotEmpty);
    expect(
      labels,
      containsAll([
        'העתק כ...',
        kParagraphCommentatorsMenuLabel,
        'קישורים',
        'הוסף סימניה לקטע זה',
        'העתק את כל הפסקה',
      ]),
    );
    final paragraph = entries.firstWhere((e) => e.label == 'העתק את כל הפסקה');
    expect(paragraph.enabled, isTrue);
    final state = tab.bloc.state as TextBookLoaded;
    tab.bloc.emit(state.copyWith(book: state.book.copyWith(id: 103)));
    AppContextMenuEntry paragraphFor(int bookId) => subject
        .contextMenu(
          context,
          Offset.zero,
          (
            selection: selection,
            sources: [
              DafCoveredTextSource(
                DafCoveredSource(bookId, _book, 1, 1, 'hash'),
                1,
                'ברכות ב.',
              ),
            ],
            word: 'אתה',
            sourceWord: 1,
          ),
        )
        .firstWhere((e) => e.label == 'העתק את כל הפסקה');
    expect(paragraphFor(103).enabled, isTrue);
    expect(paragraphFor(104).enabled, isFalse);
    final copyAs = entries.firstWhere((e) => e.label == 'העתק כ...');
    expect(copyAs.enabled, isFalse);
    final commentators = entries.firstWhere(
      (e) => e.label == kParagraphCommentatorsMenuLabel,
    );
    commentators.children!.single.onTap!();
    expect(segment, clicked);

    selection
      ..begin(0, 0, 0)
      ..extend(0, 0, 6);
    await t.runAsync(
      () async => subject.selectionChanged(
        selection,
        await selection.selectedSources(),
      ),
    );
    final selected = subject.contextMenu(context, Offset.zero, (
      selection: selection,
      sources: const [],
      word: null,
      sourceWord: null,
    ));
    expect(
      selected.firstWhere((e) => e.label == 'העתק כ...').enabled,
      isTrue,
    );
    expect(
      selected.map((e) => e.label),
      contains(startsWith('חפש "')),
    );
    // החלטת מתחזקים ב-PR #8022: סימניית הספר (פתיחה במקום האחרון) לא נכנסת
    // לתפריט הקליק הימני, עם בחירה ובלעדיה.
    for (final menu in [entries, selected]) {
      final described = describeContextMenu(menu, withIcons: true);
      expect(bookBookmarkMenuLines(described), isEmpty);
      expect(described, contains(startsWith('הוסף סימניה לקטע זה')));
    }
  });
  testWidgets('text that no book line covers offers no error report (#8631)', (
    t,
  ) async {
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
    // רש"י בעמוד הבדיקה אינו מקור מאומת (DafCoveredTextSource) ואין לו שורה.
    selection
      ..begin(0, 0, _rashiAt)
      ..extend(0, 0, _rashiAt + _rashi.length);
    // מקורות לא מאומתים מגיעים ריקים (talmud_daf_strategy._textSources).
    await t.runAsync(() => subject.selectionChanged(selection, const []));
    expect(subject.selectedText, isNotNull);
    final menu = subject.contextMenu(context, Offset.zero, (
      selection: selection,
      sources: const [],
      word: null,
      sourceWord: null,
    ));
    // הדיווח היה פותח את שורת הספר הפתוח עם טקסט שאינו ממנה.
    expect(menu.map((e) => e.label), isNot(contains('דווח על טעות בספר')));
  });
  testWidgets('report requires complete coverage before showing the action', (
    t,
  ) async {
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
    final subject = actions(
      completeReportSources: () async {
        if (selection.extent!.offset > _rashiAt) {
          throw StateError('Selected text has no covered source');
        }
        return selection.selectedSources();
      },
    );
    final menuTarget = (
      selection: selection,
      sources: const <DafTextSource>[],
      word: null,
      sourceWord: null,
    );

    Future<Iterable<String?>> menuLabels() async {
      expect(
        await t.runAsync(() => subject.prepareContextMenu(selection)),
        isTrue,
      );
      return subject
          .contextMenu(context, Offset.zero, menuTarget)
          .map(
            (entry) => entry.label,
          );
    }

    selection
      ..begin(0, 0, 0)
      ..extend(0, 0, 6);
    expect(await menuLabels(), contains('דווח על טעות בספר'));

    selection.extend(0, 0, _rashiAt + _rashi.length);
    expect(await menuLabels(), isNot(contains('דווח על טעות בספר')));
  });
  testWidgets('closing the reader mid-action reports and shows nothing', (
    t,
  ) async {
    await t.pumpWidget(
      MaterialApp(
        navigatorKey: ui_snack.navigatorKey,
        home: const Scaffold(body: SizedBox()),
      ),
    );
    final copied = <({String plainText, String htmlText})>[];
    debugSelectedTextCopyHandler = copied.add;
    selection
      ..begin(0, 0, 0)
      ..extend(0, 0, 4);
    final subject = actions();
    pendingCover = Completer<String>();
    final copy = subject.copy(selection);
    final drag = subject.dragContent(selection);
    subject.dispose();
    pendingCover!.completeError(DafCopyLimitError(3));
    await t.runAsync(() async {
      await copy;
      expect(await drag, isNull);
      await subject.selectionChanged(
        selection,
        await selection.selectedSources(),
      );
    });
    subject.reset();
    await t.pump();
    expect(copied, isEmpty);
    expect(reported, isEmpty);
    expect(find.text(TextBookMessages.copyLimitedByPublisher(3)), findsNothing);
    expect(t.takeException(), isNull);
  });

  group('exact source mapping', () {
    final book = TextBook(title: _book);
    const rows = {1: 'ברוך אתה ועוד אתה', 2: 'שורה שנייה כאן', 4: 'רחוקה'};
    DafTextSource line(int i) =>
        DafTextSource(ref: 'ב.$i', title: _book, lineIndex: i);
    DafSourceSelection src(int i, int w0, int w1, String text) =>
        (range: DafSourceRange(line(i), 0, w0, w1), text: text);
    DafBookSelection? exact(List<DafSourceSelection>? sources) =>
        dafExactBookSelection(
          sources: sources,
          book: book,
          renderedLine: (i) => rows[i],
        );

    test('finds the selection once inside the words of its source', () {
      expect(exact([src(1, 1, 2, 'אתה')]), (
        line: 1,
        lineEnd: 1,
        column: 5,
        text: 'אתה',
      ));
      expect(exact([src(1, 3, 4, 'אתה')])?.column, 14);
      expect(exact([src(1, 1, 3, 'תה וע')])?.column, 6);
    });

    test('a selection over consecutive lines maps line by line', () {
      expect(exact([src(2, 0, 2, 'שורה שנייה'), src(1, 2, 4, 'ועוד אתה')]), (
        line: 1,
        lineEnd: 2,
        column: 9,
        text: 'ועוד אתה\nשורה שנייה',
      ));
    });

    test('is null when the place is not certain', () {
      expect(exact(null), isNull);
      // הטקסט מופיע פעמיים בתחום המילים.
      expect(exact([src(1, 1, 4, 'אתה')]), isNull);
      // מקור מספר אחר.
      expect(
        exact([
          src(1, 0, 1, 'ברוך'),
          (
            range: const DafSourceRange(
              DafTextSource(ref: 'רש"י', title: 'רש"י', lineIndex: 1),
              1,
              0,
              1,
            ),
            text: 'ברוך',
          ),
        ]),
        isNull,
      );
      expect(exact([src(1, 3, 9, 'אתה')]), isNull);
      // ניקוד בעמוד שאינו מוצג בשורה.
      expect(exact([src(1, 0, 1, 'בָּרוּךְ')]), isNull);
      // שורות לא רצופות, או פער בתוך הבחירה.
      expect(exact([src(1, 3, 4, 'אתה'), src(4, 0, 1, 'רחוקה')]), isNull);
      expect(exact([src(1, 1, 2, 'אתה'), src(2, 0, 1, 'שורה')]), isNull);
      expect(exact([src(1, 3, 4, 'אתה'), src(2, 1, 2, 'שנייה')]), isNull);
    });

    test('word column only when the word matches', () {
      int? column(int word, String text) => dafExactWordColumn(
        source: line(1),
        word: word,
        text: text,
        book: book,
        renderedLine: (i) => rows[i],
      );
      expect(column(2, 'ועוד'), 9);
      expect(column(2, 'אתה'), isNull);
      expect(column(7, 'אתה'), isNull);
    });

    test('page source texts without loading', () async {
      selection
        ..begin(0, 0, 10)
        ..extend(0, 0, 14);
      final sources = dafSelectionSourceTexts(selection)!;
      expect(sources.single.range.source.ref, 'ברכות ב.');
      expect(
        (
          sources.single.range.wordStart,
          sources.single.range.wordEnd,
        ),
        (1, 2),
      );
      expect(sources.single.text, await selection.selectedText());
    });
  });

  test('print errors name the publisher limit only when that is the cause', () {
    expect(dafPrintErrorMessage(DafPrintLimitError(5)), (
      text: PdfMessages.printLimitedByPublisher(5),
      isError: false,
    ));
    expect(
      dafPrintErrorMessage(DafPrintLimitError(null)).text,
      PdfMessages.printSelectionRangeUnavailable,
    );
    expect(dafPrintErrorMessage(StateError('load')), (
      text: CommonMessages.loadFailed,
      isError: true,
    ));
  });

  testWidgets('opening the menu reports a selection still waiting', (t) async {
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
    selection
      ..begin(0, 0, 9)
      ..extend(0, 0, 15);
    pendingCover = Completer<String>();
    final prepared = subject.prepareContextMenu(selection);
    expect(subject.selectedText, isNull);
    final delayedReport = subject.selectionChanged(selection, const []);
    pendingCover!.complete('אַתָּה');
    expect(await prepared, isTrue);
    await delayedReport;
    final entries = subject.contextMenu(context, Offset.zero, (
      selection: selection,
      sources: const [],
      word: null,
      sourceWord: null,
    ));
    expect(coverCalls, 1);
    expect(entries.firstWhere((e) => e.label == 'העתק כ...').enabled, isTrue);
    expect(subject.selectedText, 'אַתָּה');
    expect(reported.last.$1, 'אַתָּה');
    expect(reported.last.$3, 9);
  });

  test('a key press without a selection keeps the clicked line', () async {
    final copied = <int>[];
    final subject = _ParagraphSpy(
      copied,
      tab: tab,
      settings: SettingsState.initial,
      coveredText: (selection, {forPrint = false}) async => (
        text: '',
        protection: BookProtection.none,
        exclusiveBookLines: const <int>{},
      ),
      fallbackLine: () => 0,
      showSegmentCommentary: (_) {},
      openSidebarTab: (_) {},
    );
    selection.begin(0, 0, 1);
    await subject.selectionChanged(
      selection,
      await selection.selectedSources(),
    );
    final state = tab.bloc.state as TextBookLoaded;
    await subject.handleDynamicCopy(
      DynamicCopyRequest(
        kind: DynamicShortcutKind.copyParagraphWith,
        target: TextTarget.body,
        profile: state.displayProfile(
          target: TextTarget.body,
          channel: TextChannel.copy,
        ),
      ),
      selection,
    );
    expect(copied, [1]);
  });

  test('paragraph shortcut waits for the current covered book ID', () async {
    final cover = Completer<List<DafTextSource>>();
    final copied = <int>[];
    final state = tab.bloc.state as TextBookLoaded;
    tab.bloc.emit(state.copyWith(book: state.book.copyWith(id: 103)));
    final subject = _ParagraphSpy(
      copied,
      tab: tab,
      settings: SettingsState.initial,
      coveredText: (_, {forPrint = false}) async => (
        text: '',
        protection: BookProtection.none,
        exclusiveBookLines: const <int>{},
      ),
      fallbackLine: () => 0,
      showSegmentCommentary: (_) {},
      openSidebarTab: (_) {},
      verifiedSources: () => cover.future,
    );
    selection.begin(0, 0, 1);
    final running = subject.handleDynamicCopy(
      DynamicCopyRequest(
        kind: DynamicShortcutKind.copyParagraphWith,
        target: TextTarget.body,
        profile: state.displayProfile(
          target: TextTarget.body,
          channel: TextChannel.copy,
        ),
      ),
      selection,
    );
    expect(copied, isEmpty);
    cover.complete([
      DafCoveredTextSource(
        const DafCoveredSource(104, _book, 1, 1, 'hash'),
        1,
        'ברכות ב.',
      ),
    ]);
    await running;
    expect(copied, isEmpty);
  });

  test('a new controller with the same ends is checked again', () async {
    final subject = actions();
    selection
      ..begin(0, 0, 0)
      ..extend(0, 0, 6);
    await subject.flush(selection);
    final page = _page();
    final swapped = DafSelectionController(length: 1, loader: (_) async => page)
      ..register(0, page)
      ..begin(0, 0, 0)
      ..extend(0, 0, 6);
    addTearDown(swapped.dispose);
    await subject.flush(swapped);
    expect(reported.where((r) => r.$1 != null), hasLength(2));
  });

  test('a retired controller cannot publish after its replacement', () async {
    final page = _page();
    final replacement = DafSelectionController(
      length: 1,
      loader: (_) async => page,
    );
    addTearDown(replacement.dispose);
    var active = selection;
    final subject = actions(currentSelection: () => active);
    selection
      ..begin(0, 0, 0)
      ..extend(0, 0, 6);
    pendingCover = Completer<String>();
    final ready = subject.flush(selection);
    active = replacement;
    pendingCover!.complete(_text.substring(0, 6));
    expect(await ready, isFalse);
    expect(reported.map((entry) => entry.$1), everyElement(isNull));
  });

  test('flush then the same report is not sent twice', () async {
    final subject = actions();
    selection
      ..begin(0, 0, 0)
      ..extend(0, 0, 6);
    await subject.flush(selection);
    await subject.selectionChanged(
      selection,
      await selection.selectedSources(),
    );
    expect(reported.where((r) => r.$1 != null), hasLength(1));
  });

  test('a source match does not publish before publisher approval', () async {
    final subject = actions();
    selection
      ..begin(0, 0, 0)
      ..extend(0, 0, 6);
    coverError = DafCopyLimitError(40);
    await subject.flush(selection);
    expect(subject.selectedText, isNull);
    expect(reported.map((report) => report.$1), everyElement(isNull));
    expect(coverCalls, 1);
  });

  test(
    'the same title from a different book cannot anchor selection',
    () async {
      final subject = actions();
      selection
        ..begin(0, 0, 0)
        ..extend(0, 0, 6);
      exclusiveBookLines = {};
      await subject.flush(selection);
      expect(subject.selectedText, isNotEmpty);
      expect(subject.bookSelection, isNull);
      expect(reported.last.$3, isNull);
    },
  );

  test(
    'a shortcut right after a click on Rashi copies no stale line',
    () async {
      final copied = <int>[];
      final subject = _ParagraphSpy(
        copied,
        tab: tab,
        settings: SettingsState.initial,
        coveredText: (selection, {forPrint = false}) async => (
          text: '',
          protection: BookProtection.none,
          exclusiveBookLines: const <int>{},
        ),
        fallbackLine: () => 0,
        showSegmentCommentary: (_) {},
        openSidebarTab: (_) {},
      );
      selection.begin(0, 0, 1);
      await subject.selectionChanged(
        selection,
        await selection.selectedSources(),
      );
      // קליק על רש"י; הטיימר של 150ms עוד לא דיווח מקורות.
      selection.begin(0, 0, _rashiAt + 2);
      final state = tab.bloc.state as TextBookLoaded;
      await subject.handleDynamicCopy(
        DynamicCopyRequest(
          kind: DynamicShortcutKind.copyParagraphWith,
          target: TextTarget.body,
          profile: state.displayProfile(
            target: TextTarget.body,
            channel: TextChannel.copy,
          ),
        ),
        selection,
      );
      expect(copied, isEmpty);
    },
  );

  group('reader.selection_changed', () {
    const pluginId = 'daf.selection.events';
    final dispatcher = PluginRuntimeDispatcher.instance;
    late _PluginController controller;

    setUp(() async {
      await dispatcher.prepareForAppRestart();
      controller = _PluginController();
      dispatcher.repositoryForTesting = _PluginRepository();
      dispatcher.invalidatePlugin(pluginId);
      dispatcher.registerController(pluginId, controller);
    });
    tearDown(() {
      dispatcher.unregisterController(pluginId);
      dispatcher.repositoryForTesting = PluginRegistryRepository();
    });

    Iterable<String> sent() =>
        controller.events.where((e) => e.contains('reader.selection_changed'));

    test(
      'exact selection in a protected book is trimmed at the limit',
      () async {
        final lines = List.generate(60, (i) => 'שורה ${i + 100}');
        tab.bloc.emit(
          (tab.bloc.state as TextBookLoaded).copyWith(
            content: lines,
            protection: const BookProtection(level: 1),
          ),
        );
        final json = pageJson(_book, 'ב-א');
        json['srcs'] = [
          for (var i = 0; i < lines.length; i++)
            {'ref': 'ברכות $i', 'title': _book, 'lineIndex': i},
        ];
        (json['els'] as List<Map<String, Object?>>).single['runs'] = [
          for (var i = 0; i < lines.length; i++) ...[
            if (i > 0) [' ', <String>[], null],
            [
              lines[i],
              <String>[],
              [i, 0],
            ],
          ],
        ];
        final page = DafPage.fromJson(json);
        final long = DafSelectionController(
          length: 1,
          loader: (_) async => page,
        )..register(0, page);
        addTearDown(long.dispose);
        long
          ..begin(0, 0, 0)
          ..extend(0, 0, lines.join(' ').length);
        await actions().selectionChanged(long, await long.selectedSources());
        await pumpEventQueue();
        final event = sent().single;
        expect(event, contains(lines[BookProtection.copySegmentLimit - 1]));
        expect(event, isNot(contains(lines[BookProtection.copySegmentLimit])));
      },
    );

    testWidgets(
      'commentary text matching the base line is sent without an anchor',
      (t) async {
        const title = 'בדיקת טווח תוסף';
        dispatcher.registerController(
          pluginId,
          controller,
          viewId: t.view.viewId,
        );
        ContextMenuRegistry.instance.registerPayload(pluginId, {
          'id': 'check-anchor',
          'title': title,
          'contexts': ['reader-selection'],
        });
        addTearDown(() => ContextMenuRegistry.instance.removeAll(pluginId));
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
        tab.bloc.emit(
          (tab.bloc.state as TextBookLoaded).copyWith(content: [_rashi]),
        );
        selection
          ..begin(0, 0, _rashiAt)
          ..extend(0, 0, _rashiAt + _rashi.length);
        exclusiveBookLines = {};
        final subject = actions();
        expect(await subject.prepareContextMenu(selection), isTrue);
        final entries = subject.contextMenu(context, Offset.zero, (
          selection: selection,
          sources: const [],
          word: null,
          sourceWord: null,
        ));
        entries.firstWhere((entry) => entry.label == title).onTap!();
        await t.runAsync(() => pumpEventQueue());
        final event = controller.events.singleWhere(
          (e) => e.contains('contextMenu.itemClicked'),
        );
        expect(event, contains(_rashi));
        expect(event, isNot(contains('sourceRange')));
        expect(event, isNot(contains('renderedRange')));
        await t.pump(const Duration(milliseconds: 150));
      },
    );

    test('a selection whose sources failed the check is not sent', () async {
      coverError = StateError('sources');
      selection
        ..begin(0, 0, 0)
        ..extend(0, 0, _rashiAt + 4);
      await actions().selectionChanged(
        selection,
        await selection.selectedSources(),
      );
      await pumpEventQueue();
      expect(sent(), isEmpty);
    });
  });

  group('publisher protection of other books on the page', () {
    void selectRashi() => selection
      ..begin(0, 0, _rashiAt)
      ..extend(0, 0, _rashiAt + _rashi.length);

    test('the tab gets only text that passed every source limit', () async {
      final subject = actions();
      selectRashi();
      coverText = 'טקסט שנבדק';
      await subject.selectionChanged(
        selection,
        await selection.selectedSources(),
      );
      expect(reported.single.$1, 'טקסט שנבדק');
      expect(subject.selectedText, 'טקסט שנבדק');
      expect(coverCalls, 1);
    });

    test('a selection over a source limit never reaches the tab', () async {
      final subject = actions();
      selectRashi();
      coverError = DafCopyLimitError(40);
      await subject.selectionChanged(
        selection,
        await selection.selectedSources(),
      );
      expect(reported.map((r) => r.$1), everyElement(isNull));
      expect(subject.selectedText, isNull);
    });

    testWidgets('opening the menu does not expose unchecked text', (t) async {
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
      selectRashi();
      coverError = DafCopyLimitError(40);
      expect(await subject.prepareContextMenu(selection), isTrue);
      final entries = subject.contextMenu(context, Offset.zero, (
        selection: selection,
        sources: const [],
        word: null,
        sourceWord: null,
      ));
      expect(
        entries.firstWhere((e) => e.label == 'העתק כ...').enabled,
        isFalse,
      );
      expect(subject.selectedText, isNull);
      expect(reported.map((r) => r.$1), everyElement(isNull));
    });

    test('print carries the combined protection of all sources', () async {
      selectRashi();
      coverProtection = const BookProtection(level: 1, bannerText: 'מו"ל');
      final request = await actions().preparePrint(selection);
      expect(request!.protection.level, 1);
      expect(request.protection.bannerText, 'מו"ל');
      expect(request.denialMessage, isNull);
    });

    testWidgets('a second print while the first is preparing is ignored', (
      t,
    ) async {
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
      selectRashi();
      final subject = actions();
      pendingCover = Completer<String>();
      final first = subject.printSelection(context, selection);
      expect(await subject.printSelection(context, selection), isTrue);
      expect(coverCalls, 1);
      subject.dispose();
      pendingCover!.complete(_rashi);
      await t.runAsync(() => first);
    });

    test('copy from a commentary only is headed by that book', () async {
      final copied = <({String plainText, String htmlText})>[];
      debugSelectedTextCopyHandler = copied.add;
      selectRashi();
      final subject = DafSelectionActions(
        tab: tab,
        settings: () =>
            SettingsState.initial().copyWith(copyWithHeaders: 'book_name'),
        coveredText: (selection, {forPrint = false}) async => (
          text: _rashi,
          protection: BookProtection.none,
          exclusiveBookLines: const <int>{},
        ),
        fallbackLine: () => 0,
        showSegmentCommentary: (_) {},
        openSidebarTab: (_) {},
      );
      await subject.copy(selection);
      expect(copied.single.plainText, contains('רש"י על ברכות'));
      expect(copied.single.plainText, isNot(contains('ברכות\n')));
    });
  });
}

extension on AppContextMenuEntry {
  List<AppContextMenuIconAction> get iconActions => iconRowActions ?? const [];
}

class _DeferredSourcesSelection extends DafSelectionController {
  _DeferredSourcesSelection(DafPage page, this.pending)
    : super(length: 1, loader: (_) async => page);

  final Future<void> pending;

  @override
  Future<List<DafTextSource>> selectedSources() async {
    final sources = await super.selectedSources();
    await pending;
    return sources;
  }
}

class _ParagraphSpy extends DafSelectionActions {
  _ParagraphSpy(
    this.copied, {
    required super.tab,
    required super.settings,
    required super.coveredText,
    required super.fallbackLine,
    required super.showSegmentCommentary,
    required super.openSidebarTab,
    super.verifiedSources,
  });

  final List<int> copied;

  @override
  Future<void> copyParagraph(
    int line, {
    TextDisplayProfile? profile,
    bool plainTextOnly = false,
  }) async => copied.add(line);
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
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async {
    events.add(source);
    return null;
  }
}
