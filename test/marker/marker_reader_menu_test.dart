import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/highlights/reader_highlights.dart';
import 'package:otzaria/core/messages/marker_messages.dart';
import 'package:otzaria/marker/models/marker_book_uid.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/models/marker_palette.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_note_requests.dart';
import 'package:otzaria/marker/services/marker_book_cache.dart';
import 'package:otzaria/marker/services/marker_move_request.dart';
import 'package:otzaria/marker/services/marker_reader_layer.dart';
import 'package:otzaria/marker/services/marker_selection.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/marker/storage/marker_database.dart';
import 'package:otzaria/marker/view/reader/marker_reader_menu.dart';
import 'package:otzaria/marker/view/reader/marker_toolbar_action.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/models/plugin_book_identity.dart';
import 'package:otzaria/plugins/view/plugin_highlight_frame_overlay.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/reader_line/reader_line_render.dart';
import 'package:otzaria/text_book/view/reader_line/reader_line_spec.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/navigation/responsive_action_bar.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';

import '../helpers/memory_settings_cache.dart';
import 'marker_test_helpers.dart';

const _lines = ['בראשית ברא אלהים את השמים ואת הארץ', 'והארץ היתה תהו ובהו'];

void main() {
  late MarkerDatabase db;
  late MarkerRepository repository;
  late MarkerBookCache previous;
  final book = TextBook(title: 'ספר בדיקה', id: 7);

  TextBookLoaded state() => TextBookLoaded.initial(
    book: book,
    index: 0,
    showLeftPane: false,
    splitView: false,
  ).copyWith(content: _lines, fontSize: 18, visibleIndices: const [0]);

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    MarkerSettings.instance.reload();
    final store = openTestMarkerStore();
    db = store.db;
    repository = store.repository;
    previous = MarkerBookCache.instance;
    MarkerBookCache.instance = MarkerBookCache(
      repository: repository,
      changes: store.changes,
    );
  });

  tearDown(() {
    MarkerBookCache.instance.dispose();
    MarkerBookCache.instance = previous;
    db.close();
  });

  Future<List<AppContextMenuEntry>> entries(
    WidgetTester tester,
    String selected,
    int startColumn,
  ) async {
    late List<AppContextMenuEntry> result;
    await tester.pumpWidget(
      Builder(
        builder: (context) {
          result = buildMarkerMenuEntries(
            context: context,
            root: null,
            state: state(),
            lines: _lines,
            paragraphIndex: 0,
            selectedText: selected,
            anchor: (
              lineStart: 0,
              lineEnd: 0,
              startColumn: startColumn,
              pointerColumn: null,
            ),
            settings: () => const RenderSettings(formatParentheses: false),
            tapPosition: Offset.zero,
          );
          return const SizedBox();
        },
      ),
    );
    return result;
  }

  testWidgets('a selection offers the menu colours of the palette', (
    tester,
  ) async {
    final menu = await entries(tester, 'אלהים', 11);
    final actions = menu.single.colorRowActions!;
    expect(actions.map((a) => a.id), [
      'yellow',
      'green',
      'blue',
      'red',
      'orange',
    ]);
  });

  testWidgets('a mark that was not found offers "move here" for a selection '
      'in its book', (tester) async {
    addTearDown(MarkerMoveRequest.clear);
    MarkerMoveRequest.start(
      highlightFor(
        'lost',
        [segmentFor(0, 'טקסט שכבר איננו', 'שכבר')],
        book: book.title,
        uid: markerBookUidOf(book),
        text: 'שכבר',
      ),
    );
    final menu = await entries(tester, 'אלהים', 11);
    expect(menu.last.label, MarkerMessages.moveHere('שכבר'));
  });

  testWidgets('a mark of another book waiting to move adds nothing', (
    tester,
  ) async {
    addTearDown(MarkerMoveRequest.clear);
    MarkerMoveRequest.start(
      highlightFor('lost', [segmentFor(0, 'טקסט שכבר איננו', 'שכבר')]),
    );
    final menu = await entries(tester, 'אלהים', 11);
    expect(
      menu.map((entry) => entry.label),
      isNot(contains(MarkerMessages.moveHere('שכבר'))),
    );
  });

  testWidgets('the eraser appears only when the selection touches a mark', (
    tester,
  ) async {
    await repository.importHighlights([
      highlightFor(
        'm',
        [segmentFor(0, _lines[0], 'אלהים את')],
        book: book.title,
        uid: PluginBookIdentity.uidOf(book),
      ),
    ]);
    await MarkerBookCache.instance.ensureLoaded(
      book.title,
      PluginBookIdentity.uidOf(book),
    );

    final touching = await entries(tester, 'אלהים', 11);
    // אחרי הצבעים: המחק, ולצדו ההערה של הסימון שנבחר.
    expect(
      touching.single.colorRowActions!.reversed.take(2).map((a) => a.id),
      ['marker-note', 'marker-erase'],
    );
    expect(touching.single.colorRowActions!.last.label, 'הוספת הערה');

    final apart = await entries(tester, 'בראשית', 0);
    expect(
      apart.single.colorRowActions!.map((a) => a.id),
      isNot(contains('marker-erase')),
    );
  });

  testWidgets('after text was added before a mark, the eraser follows the '
      'words that are painted', (tester) async {
    final uid = PluginBookIdentity.uidOf(book);
    // הסימון נשמר כשהשורה עוד לא נפתחה ב"בראשית".
    const was = 'ברא אלהים את השמים ואת הארץ';
    await repository.importHighlights([
      highlightFor(
        'm',
        [segmentFor(0, was, 'אלהים')],
        book: book.title,
        uid: uid,
      ),
    ]);
    await MarkerBookCache.instance.ensureLoaded(book.title, uid);

    final painted = await entries(tester, 'אלהים', 11);
    expect(
      painted.single.colorRowActions!.map((a) => a.id),
      contains('marker-erase'),
    );
    // המילים שבמקום השמור הישן אינן הסימון.
    final stored = await entries(tester, 'בראשית', 0);
    expect(
      stored.single.colorRowActions!.map((a) => a.id),
      isNot(contains('marker-erase')),
    );
  });

  testWidgets('the eraser leaves a mark hidden under a newer one', (
    tester,
  ) async {
    final uid = PluginBookIdentity.uidOf(book);
    await repository.importHighlights([
      highlightFor(
        'older',
        [segmentFor(0, _lines[0], 'אלהים')],
        book: book.title,
        uid: uid,
        createdAt: DateTime.utc(2026, 1, 1),
      ),
      highlightFor(
        'newer',
        [segmentFor(0, _lines[0], 'אלהים את')],
        book: book.title,
        uid: uid,
        createdAt: DateTime.utc(2026, 1, 2),
      ),
    ]);
    await MarkerBookCache.instance.ensureLoaded(book.title, uid);

    final menu = await entries(tester, 'אלהים', 11);
    final erase = menu.single.colorRowActions!.firstWhere(
      (action) => action.id == 'marker-erase',
    );
    expect(erase.label, 'מחיקת הסימון');
  });

  test('the toolbar tooltip says what a click does', () {
    expect(markerToolbarTooltip(shown: true), 'הסתרת הסימונים בספר');
    expect(markerToolbarTooltip(shown: false), 'הצגת הסימונים בספר');
  });

  test('the toolbar button appears only in a sefer with marks', () async {
    ActionButtonData? button() => buildMarkerToolbarAction(
      bookTitle: 'בראשית',
      bookUid: 'id:1',
      compact: false,
    );
    await MarkerSettings.instance.setShowToolbarButton(true);
    expect(button(), isNull);
    await repository.importHighlights([
      highlightFor('a', [segmentFor(0, _lines.first, 'אלהים')]),
    ]);
    // הספר כבר נטען ריק, והשינוי טוען אותו מחדש.
    await pumpEventQueue();
    await MarkerBookCache.instance.ensureLoaded('בראשית', 'id:1');
    expect(button()!.tooltip, 'הסתרת הסימונים בספר');
    await MarkerSettings.instance.setBookHidden('בראשית', true);
    expect(button()!.tooltip, 'הצגת הסימונים בספר');
  });

  test('the toolbar button is off until the setting turns it on', () async {
    await repository.importHighlights([
      highlightFor('a', [segmentFor(0, _lines.first, 'אלהים')]),
    ]);
    await MarkerBookCache.instance.ensureLoaded('בראשית', 'id:1');
    ActionButtonData? button() => buildMarkerToolbarAction(
      bookTitle: 'בראשית',
      bookUid: 'id:1',
      compact: false,
    );
    expect(button(), isNull);
    await MarkerSettings.instance.setShowToolbarButton(true);
    expect(button(), isNotNull);
  });

  test('the toolbar hides one of two books with the same title', () async {
    await MarkerSettings.instance.setShowToolbarButton(true);
    await repository.importHighlights([
      highlightFor('a', [segmentFor(0, _lines.first, 'אלהים')]),
      highlightFor('b', [segmentFor(0, _lines.first, 'ברא')], uid: 'id:2'),
    ]);
    for (final uid in ['id:1', 'id:2']) {
      await MarkerBookCache.instance.ensureLoaded('בראשית', uid);
    }
    ActionButtonData? button(String uid) => buildMarkerToolbarAction(
      bookTitle: 'בראשית',
      bookUid: uid,
      compact: false,
    );

    button('id:1')!.onPressed!();
    await pumpEventQueue();
    expect(button('id:1')!.tooltip, 'הצגת הסימונים בספר');
    expect(button('id:2')!.tooltip, 'הסתרת הסימונים בספר');
    expect(
      MarkerSettings.instance.isBookHidden('בראשית', bookUid: 'id:2'),
      isFalse,
    );

    button('id:1')!.onPressed!();
    await pumpEventQueue();
    expect(button('id:1')!.tooltip, 'הסתרת הסימונים בספר');
  });

  test('the commentary marker entries go before the first divider', () {
    const copy = AppContextMenuEntry(label: 'העתקה');
    const report = AppContextMenuEntry(label: 'דיווח');
    const marker = AppContextMenuEntry(label: 'מרקר');
    List<String> labels(
      List<AppContextMenuEntry> entries,
      List<AppContextMenuEntry> added,
    ) => [
      for (final entry in [...entries]..insertMarker(added)) entry.label ?? '-',
    ];
    expect(
      labels([copy, const AppContextMenuEntry.divider(), report], [marker]),
      ['העתקה', 'מרקר', '-', 'דיווח'],
    );
    expect(labels([copy], [marker]), ['העתקה', 'מרקר']);
    expect(labels([copy], const []), ['העתקה']);
  });

  testWidgets('a mark under the pointer gets its own submenu', (tester) async {
    final uid = PluginBookIdentity.uidOf(book);
    await repository.importHighlights([
      highlightFor(
        'm',
        [segmentFor(0, _lines[0], 'אלהים את')],
        book: book.title,
        uid: uid,
      ),
    ]);
    await MarkerBookCache.instance.ensureLoaded(book.title, uid);

    Future<List<AppContextMenuEntry>> clicked(Set<String> ids) async {
      late List<AppContextMenuEntry> result;
      await tester.pumpWidget(
        Builder(
          builder: (context) {
            result = buildMarkerMenuEntries(
              context: context,
              root: null,
              state: state(),
              lines: _lines,
              paragraphIndex: 0,
              selectedText: null,
              anchor: (
                lineStart: 0,
                lineEnd: 0,
                startColumn: null,
                pointerColumn: null,
              ),
              settings: () => const RenderSettings(formatParentheses: false),
              tapPosition: Offset.zero,
              clickedMarks: (pieces) => {
                for (final piece in pieces)
                  if (ids.contains(piece.highlightId)) piece.highlightId,
              },
            );
            return const SizedBox();
          },
        ),
      );
      return result;
    }

    final menu = await clicked({'m'});
    expect(menu.single.label, 'סימון');
    expect(
      menu.single.childrenBuilder!().map((e) => e.label),
      contains('מחיקת הסימון'),
    );
    expect(await clicked(const {}), isEmpty);
  });

  testWidgets('turning the menu off removes the entries', (tester) async {
    await MarkerSettings.instance.setShowInContextMenu(false);
    expect(await entries(tester, 'אלהים', 11), isEmpty);
  });

  group('a screen note editor', () {
    final mark = highlightFor('m', [segmentFor(0, _lines[0], 'אלהים')]);

    Future<BuildContext> pumpContext(WidgetTester tester) async {
      late BuildContext result;
      await tester.pumpWidget(
        Builder(
          builder: (context) {
            result = context;
            return const SizedBox();
          },
        ),
      );
      return result;
    }

    AppContextMenuEntry noteEntry(List<AppContextMenuEntry> entries) =>
        entries.singleWhere((entry) => entry.label == 'הוספת הערה');

    testWidgets('takes the note entry of a clicked mark', (tester) async {
      final context = await pumpContext(tester);
      final edited = <MarkerHighlight>[];
      var panelOpened = 0;
      noteEntry(
        markerActionEntries(
          context,
          mark,
          MarkerPalette.defaults(),
          (_) => null,
          openNotes: () => panelOpened++,
          editNote: edited.add,
        ),
      ).onTap!();
      expect(edited, [mark]);
      expect(panelOpened, 0);
      expect(MarkerNoteRequests.editing.value, isNot(contains(mark.id)));
    });

    testWidgets('takes the note button of the colour row', (tester) async {
      final context = await pumpContext(tester);
      final edited = <MarkerHighlight>[];
      var panelOpened = 0;
      final action = markerNoteColorAction(
        context,
        {mark.id},
        [mark],
        openNotes: () => panelOpened++,
        editNote: edited.add,
      )!;
      expect(action.id, 'marker-note');
      action.onTap!();
      expect(edited, [mark]);
      expect(panelOpened, 0);
    });

    testWidgets('without one, the text reader opens its notes panel', (
      tester,
    ) async {
      final context = await pumpContext(tester);
      var panelOpened = 0;
      noteEntry(
        markerActionEntries(
          context,
          mark,
          MarkerPalette.defaults(),
          (_) => null,
          openNotes: () => panelOpened++,
        ),
      ).onTap!();
      expect(panelOpened, 1);
      expect(MarkerNoteRequests.editing.value, contains(mark.id));
      // העורך נלקח, כאילו החלונית הציגה אותו; אין חלון קופץ.
      MarkerNoteRequests.close(mark.id);
      await tester.pump(const Duration(seconds: 1));

      markerNoteColorAction(
        context,
        {mark.id},
        [mark],
        openNotes: () => panelOpened++,
      )!.onTap!();
      expect(panelOpened, 2);
      MarkerNoteRequests.close(mark.id);
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('continuous reading', () {
    // הקטע הראשון נשבר ב-<br>: בפסקה הממוזגת הוא '\n' בטקסט הנבחר.
    const lines = ['בראשית ברא<br>אלהים את השמים', 'והארץ היתה תהו ובהו'];
    const selected = 'ברא\nאלהים';
    final uid = PluginBookIdentity.uidOf(book);

    setUp(() => ReaderHighlights.layer = MarkerReaderLayer.new);
    tearDown(() => ReaderHighlights.layer = null);

    TextBookLoaded continuous() => state().copyWith(content: lines);

    /// שתי השורות כפסקה רציפה אחת, כמו בתצוגה המשולבת.
    Future<void> pumpParagraph(WidgetTester tester) async {
      final ctx = ReaderLineContext(
        state: continuous(),
        lines: lines,
        profile: TextDisplayProfile.defaults,
        lineHtml: (index) => lines[index],
        fontSize: 20,
        lineHeight: 1.5,
        isMainText: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReaderParagraphRun(
              specs: [buildReaderLineSpec(0, ctx), buildReaderLineSpec(1, ctx)],
              lineContext: ctx,
              onTapUrl: (_) async => true,
            ),
          ),
        ),
      );
    }

    /// הטקסט שמסגרות הסימונים מכסות בפסקה.
    List<String> painted(WidgetTester tester) {
      final overlay = find.byType(PluginHighlightFrameOverlay);
      if (overlay.evaluate().isEmpty) return const [];
      final text = tester
          .renderObject<RenderReaderParagraphLines>(
            find.byType(ReaderParagraphLines),
          )
          .paragraph!
          .text
          .toPlainText()
          .characters
          .toList();
      return [
        for (final range
            in tester.widget<PluginHighlightFrameOverlay>(overlay).ranges)
          text.sublist(range.start, range.end).join(),
      ];
    }

    Future<List<AppContextMenuColorAction>> colours(WidgetTester tester) async {
      late List<AppContextMenuEntry> result;
      await tester.pumpWidget(
        Builder(
          builder: (context) {
            result = buildMarkerMenuEntries(
              context: context,
              root: null,
              state: continuous(),
              lines: lines,
              paragraphIndex: 0,
              selectedText: selected,
              anchor: (
                lineStart: 0,
                lineEnd: 0,
                startColumn: 'בראשית '.length,
                pointerColumn: null,
              ),
              settings: () => const RenderSettings(formatParentheses: false),
              tapPosition: Offset.zero,
            );
            return const SizedBox();
          },
        ),
      );
      return result.single.colorRowActions!;
    }

    testWidgets('a mark across a line break paints, and the eraser finds it', (
      tester,
    ) async {
      await MarkerBookCache.instance.ensureLoaded(book.title, uid);
      expect(
        (await colours(tester)).map((a) => a.id),
        isNot(contains('marker-erase')),
      );

      final draft = markerDraftFromSelection(
        state: continuous(),
        lines: lines,
        paragraphIndex: 0,
        selectedText: selected,
        anchor: (
          lineStart: 0,
          lineEnd: 0,
          startColumn: 'בראשית '.length,
          pointerColumn: null,
        ),
        settings: const RenderSettings(formatParentheses: false),
      )!;
      expect(draft.segments.map((s) => s.sectionIndex), [0]);
      final mark = await tester.runAsync(
        () => repository.create(draft, colorOf('yellow')),
      );
      await tester.runAsync(pumpEventQueue);

      await pumpParagraph(tester);
      expect(painted(tester), [selected]);

      final erase = (await colours(tester)).singleWhere(
        (a) => a.id == 'marker-erase',
      );
      expect(erase.label, 'מחיקת הסימון');
      await tester.runAsync(() => repository.delete({mark!.highlight.id}));
      await tester.runAsync(pumpEventQueue);
      await pumpParagraph(tester);
      expect(painted(tester), isEmpty);
    });
  });
}
