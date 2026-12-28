import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/highlights/reader_highlights.dart';
import 'package:otzaria/marker/models/marker_book_uid.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/models/marker_palette.dart';
import 'package:otzaria/marker/models/marker_query.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_book_cache.dart';
import 'package:otzaria/marker/services/marker_export.dart';
import 'package:otzaria/marker/services/marker_note_requests.dart';
import 'package:otzaria/marker/services/marker_reader_layer.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/marker/view/marker_navigation.dart';
import 'package:otzaria/marker/view/pdf/marker_pdf.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/pdf_book/highlights/pdf_page_highlights.dart';
import 'package:otzaria/pdf_book/utils/pdf_personal_note_anchor.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/utils/personal_notes_book_key.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_editor_dialog.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/printing/print_content_models.dart';

import '../test_helpers/memory_cache_provider.dart';
import '../test_helpers/pdf_viewer_harness.dart';

import 'marker_test_helpers.dart';

void main() {
  group('PDF book uid', () {
    setUp(() async {
      await Settings.init(cacheProvider: MemoryCacheProvider());
      await Settings.setValue(SettingsRepository.keyLibraryPath, '/library');
    });

    test('two editions with an id borrowed from the text book stay apart', () {
      final first = PdfBook(id: 1, title: 'ספר', path: '/library/a/ספר.pdf');
      final second = PdfBook(id: 1, title: 'ספר', path: '/library/b/ספר.pdf');
      expect(markerBookUidOf(first), isNot(markerBookUidOf(second)));
      expect(markerBookUidOf(first), 'doc:${pdfPersonalNoteDocumentId(first)}');
    });

    test('a file in the library keeps its uid with or without an id', () {
      final withId = PdfBook(id: 1, title: 'ספר', path: '/library/a/ספר.pdf');
      final withoutId = PdfBook(title: 'ספר', path: '/library/a/ספר.pdf');
      expect(markerBookUidOf(withoutId), markerBookUidOf(withId));
    });

    test('a catalog or attached book is stable wherever its file is', () {
      final external = PdfBook(
        title: 'ספר',
        path: '/elsewhere/ספר.pdf',
        externalLibraryId: 'x9',
      );
      final attached = PdfBook(
        id: 3,
        title: 'ספר',
        path: '/elsewhere/ספר.pdf',
        source: BookSource.attached('lib'),
      );
      expect(markerBookUidOf(external), startsWith('doc:'));
      expect(markerBookUidOf(attached), startsWith('doc:'));
      expect(markerBookUidOf(external), isNot(markerBookUidOf(attached)));
    });

    test('a file outside the library is matched by title when it moves', () {
      final outside = PdfBook(title: 'ספר', path: '/elsewhere/ספר.pdf');
      final uid = markerBookUidOf(outside);
      expect(uid, isNot(startsWith('doc:')));
      final moved = markerBookUidOf(
        PdfBook(title: 'ספר', path: '/moved/ספר.pdf'),
      );
      expect(markerOtherBook(uid, moved), isFalse);
    });
  });

  test('PDF marks and text marks of the same title stay apart', () async {
    final store = openTestMarkerStore();
    const line = 'בראשית ברא אלהים';
    await store.repository.importHighlights([
      highlightFor('text', [segmentFor(0, line, 'ברא')]),
      MarkerHighlight(
        id: 'pdf',
        bookTitle: 'בראשית',
        bookUid: 'pdf:1',
        segments: [segmentFor(1, line, 'אלהים')],
        pdf: true,
        text: 'אלהים',
        colorId: 'yellow',
        colorHex: '#F1E784',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
    ]);
    final text = await store.repository.loadBook(bookTitle: 'בראשית');
    final pdf = await store.repository.loadBook(
      bookTitle: 'בראשית',
      pdf: true,
    );
    expect(text.map((m) => m.id), ['text']);
    expect(pdf.map((m) => m.id), ['pdf']);
    expect(pdf.single.pdf, isTrue);
    expect((await store.repository.get('pdf'))!.pdf, isTrue);
    expect(MarkerHighlight.fromJson(pdf.single.toJson()), pdf.single);

    // רשימת הספרים והסינון מפרידים ביניהם.
    final books = await store.repository.books();
    expect(books, [
      (title: 'בראשית', pdf: false, count: 1),
      (title: 'בראשית', pdf: true, count: 1),
    ]);
    final onlyPdf = await store.repository.query(
      const MarkerQuery(bookTitle: 'בראשית', bookPdf: true),
      offset: 0,
      limit: 10,
    );
    expect(onlyPdf.map((m) => m.id), ['pdf']);
    final onlyText = await store.repository.query(
      const MarkerQuery(bookTitle: 'בראשית'),
      offset: 0,
      limit: 10,
    );
    expect(onlyText.map((m) => m.id), ['text']);
    store.db.close();
  });

  testWidgets('a click on a PDF mark offers its actions, and its note opens '
      'the shared note editor', (tester) async {
    const line = 'Hello world';
    final (:pdf, :pages, uid: _, :marks, repository: _) = await _pumpPdf(
      tester,
      const [line],
      marks: (uid) => [
        _pdfMark('pdf-mark', uid, [segmentFor(1, line, 'world')], 'world'),
      ],
    );
    final mark = marks.single;
    final anchor = await tester.runAsync<PdfNoteAnchor?>(
      () => pages.anchorOf(markerRevealHighlight(mark, pdf.book)),
    );
    final tap = pdf.viewer.documentToGlobal(
      pdfNoteAnchorDocumentPosition(
        anchor!,
        page: pdf.viewer.document.pages[anchor.pageNumber - 1],
        pageRect: pdf.viewer.layout.pageLayouts[anchor.pageNumber - 1],
      ),
    )!;
    // הסימון אינו נמסר לתוספים כהדגשה שנלחצה.
    expect(pages.clickedAt(tap)?.highlights, hasLength(1));
    expect(withoutMarkerPieces(pages.clickedAt(tap)), isNull);

    var panelOpened = 0;
    final menu = buildPdfMarkerEntries(
      context: pdf.context,
      pages: pages,
      tapPosition: tap,
      hasSelection: false,
      refOf: (_) => null,
      isNotesPanelOpen: () => false,
      openNotes: () => panelOpened++,
    );
    expect(menu.single.label, 'סימון');
    final entries = menu.single.childrenBuilder!();
    entries.singleWhere((entry) => entry.label == 'הוספת הערה').onTap!();
    // העורך המשותף אינו פותח חלונית סגורה, ואינו מבקש מהחלונית את העורך.
    expect(panelOpened, 0);
    expect(MarkerNoteRequests.editing.value, isNot(contains(mark.id)));
    await pdf.settleUntil(
      () => find.byType(PersonalNoteEditorDialog).evaluate().isNotEmpty,
    );
    expect(find.byType(PersonalNoteEditorDialog), findsOneWidget);
    Navigator.of(pdf.context).pop();
    await pdf.settle();
    await pdf.close();
  });

  testWidgets('a selection across pages marks each page, the middle in full', (
    tester,
  ) async {
    final (:pdf, :pages, :uid, marks: _, :repository) = await _pumpPdf(
      tester,
      const ['Alpha beta', 'Gamma delta', 'Epsilon zeta'],
    );
    final range = await pdf.range(1, 'beta', 3, 'Epsilon');
    final draft = (await tester.runAsync(
      () => markerPdfDraft(pages, range: range, refOf: (page) => 'עמוד $page'),
    ))!;
    expect(draft.pdf, isTrue);
    expect(draft.bookUid, uid);
    expect(draft.ref, 'עמוד 1');
    expect([for (final s in draft.segments) s.sectionIndex], [1, 2, 3]);
    expect(
      [for (final s in draft.segments) s.range.exactText.trim()],
      ['beta', 'Gamma delta', 'Epsilon'],
    );
    expect(draft.text, 'beta Gamma delta Epsilon');

    // הסימון מצויר ומעוגן בכל אחד מהעמודים.
    final saved = (await tester.runAsync(
      () => repository.create(draft, MarkerPalette.defaults().colors.first),
    ))!.highlight;
    List<String> paintedOn(int page) => [
      for (final piece in pages.highlightsIn(pages.textOf(page)!))
        piece.highlightId,
    ];
    await pdf.settleUntil(() => paintedOn(2).isNotEmpty);
    for (final page in [1, 2, 3]) {
      expect(paintedOn(page), [saved.id], reason: 'page $page');
    }
    final anchor = await tester.runAsync(
      () => pages.anchorOf(markerRevealHighlight(saved, pdf.book)),
    );
    expect(anchor?.pageNumber, 1);
    await pdf.close();
  });

  testWidgets('a selected text offers the colours', (tester) async {
    final (:pdf, :pages, uid: _, marks: _, repository: _) = await _pumpPdf(
      tester,
      const ['Hello world'],
    );
    await pdf.select(await pdf.range(1, 'Hello', 1, 'Hello'));
    final menu = buildPdfMarkerEntries(
      context: pdf.context,
      pages: pages,
      tapPosition: Offset.zero,
      hasSelection: true,
      refOf: (_) => null,
    );
    expect(menu.single.colorRowActions, isNotEmpty);
    final draft = await tester.runAsync(() => markerPdfDraft(pages));
    expect(draft?.text, 'Hello');
    await pdf.close();
  });

  test('a note on a PDF mark is printed under the mark and its page', () {
    const line = 'Hello world';
    final mark = _pdfMark(
      'pdf-note',
      'doc:x',
      [segmentFor(3, line, 'world')],
      'world',
      ref: 'ספר בדיקה, עמוד 3',
      note: const MarkerNote(
        content: 'הערה על העמוד',
        plain: 'הערה על העמוד',
        format: PersonalNoteContentFormat.plain,
      ),
    );
    final blocks = markerPrintBlocks([mark]);
    final texts = [for (final block in blocks) block.text];
    final markAt = texts.indexOf('world');
    expect(markAt, greaterThan(0));
    expect(texts[markAt + 1], startsWith('ספר בדיקה, עמוד 3'));
    expect(texts[markAt + 2], 'הערה על העמוד');
    expect(blocks[markAt + 2].accent?.style, PrintAccentStyle.body);
  });
}

MarkerHighlight _pdfMark(
  String id,
  String uid,
  List<MarkerSegment> segments,
  String text, {
  String? ref,
  MarkerNote? note,
}) => MarkerHighlight(
  id: id,
  bookTitle: 'ספר בדיקה',
  bookUid: uid,
  segments: segments,
  pdf: true,
  text: text,
  ref: ref,
  note: note,
  colorId: 'yellow',
  colorHex: '#F1E784',
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

/// צופה PDF אמיתי שהסימונים [marks] שמורים בספר שלו, במאגר בזיכרון.
Future<
  ({
    PdfViewerHarness pdf,
    PdfPageHighlights pages,
    String uid,
    List<MarkerHighlight> marks,
    MarkerRepository repository,
  })
>
_pumpPdf(
  WidgetTester tester,
  List<String> lines, {
  List<MarkerHighlight> Function(String uid)? marks,
}) async {
  await Settings.init(cacheProvider: MemoryCacheProvider());
  MarkerSettings.instance.reload();
  final store = openTestMarkerStore();
  final previous = MarkerBookCache.instance;
  MarkerBookCache.instance = MarkerBookCache(
    repository: store.repository,
    changes: store.changes,
  );
  ReaderHighlights.layer = MarkerReaderLayer.new;
  addTearDown(() {
    ReaderHighlights.layer = null;
    MarkerBookCache.instance.dispose();
    MarkerBookCache.instance = previous;
    store.db.close();
  });
  late PdfPageHighlights pages;
  final pdf = await PdfViewerHarness.pump(
    tester,
    lines,
    onViewer: (book, viewer) {
      pages = PdfPageHighlights(
        book: book,
        viewer: viewer,
        brightness: () => Brightness.light,
      );
      return [pages.paint];
    },
  );
  addTearDown(pages.dispose);
  final uid = markerBookUidOf(pdf.book);
  final initial = marks?.call(uid) ?? const <MarkerHighlight>[];
  await tester.runAsync(() async {
    await store.repository.importHighlights(initial);
    await MarkerBookCache.instance.ensureLoaded(pdf.book.title, uid, pdf: true);
    for (var page = 1; page <= lines.length; page++) {
      await pages.loadText(page);
    }
  });
  await pdf.settle();
  return (
    pdf: pdf,
    pages: pages,
    uid: uid,
    marks: initial,
    repository: store.repository,
  );
}
