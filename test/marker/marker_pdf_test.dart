import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/marker/models/marker_book_uid.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/models/marker_palette.dart';
import 'package:otzaria/marker/models/marker_query.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_book_cache.dart';
import 'package:otzaria/marker/services/marker_export.dart';
import 'package:otzaria/marker/services/marker_note_requests.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/marker/storage/marker_changes.dart';
import 'package:otzaria/marker/storage/marker_database.dart';
import 'package:otzaria/marker/view/pdf/marker_pdf.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/pdf_book/utils/pdf_personal_note_anchor.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/utils/personal_notes_book_key.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_editor_dialog.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/printing/print_content_models.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import '../test_helpers/memory_cache_provider.dart';

import 'marker_test_helpers.dart';

void main() {
  group('markerGraphemeRange', () {
    test('maps UTF-16 indices of the page text to graphemes', () {
      expect(markerGraphemeRange('אב גד', 3, 5), (start: 3, end: 5));
    });

    test('a letter selected without its vowels is taken whole', () {
      // "בְּ" is one grapheme of three code units.
      const text = 'א בְּרֵאשִׁית';
      expect(markerGraphemeRange(text, 2, 3), (start: 2, end: 3));
      expect(markerGraphemeRange(text, 3, 4), (start: 2, end: 3));
    });

    test('an empty or reversed range gives nothing', () {
      expect(markerGraphemeRange('אב', 1, 1), isNull);
      expect(markerGraphemeRange('אב', 2, 1), isNull);
    });
  });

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

  group('markerLineRects', () {
    // בקואורדינטות התצוגה: y גדל כלפי מטה.
    Rect word(double left, double right, {double top = 100}) =>
        Rect.fromLTRB(left, top, right, top + 10);

    test('words of one line become one rect, gaps included', () {
      final lines = markerLineRects([
        word(100, 130),
        word(135, 160),
        word(166, 200),
      ]);
      expect(lines, [const Rect.fromLTRB(100, 100, 200, 110)]);
    });

    test('each line stays a rect of its own', () {
      final lines = markerLineRects([word(100, 200), word(100, 180, top: 115)]);
      expect(lines, hasLength(2));
    });

    test('a second column at the same height is not joined', () {
      final lines = markerLineRects([word(50, 150), word(300, 400)]);
      expect(lines, hasLength(2));
    });

    test('a tall word between two lines does not pull them together', () {
      final lines = markerLineRects([
        word(100, 150),
        const Rect.fromLTRB(155, 100, 175, 125),
        word(100, 150, top: 115),
      ]);
      expect(lines, hasLength(3));
    });

    test('empty fragments are skipped', () {
      expect(markerLineRects([Rect.zero]), isEmpty);
    });
  });

  group('lines in page coordinates', () {
    // בקואורדינטות העמוד: y גדל כלפי מעלה, ושורה אופקית גם בעמוד מסובב.
    PdfRect word(double left, double right, {double top = 700}) =>
        PdfRect(left, top, right, top - 10);

    test('words of one line become one line, before the page is rotated', () {
      final lines = markerPageLines([
        word(100, 130),
        word(135, 160),
        word(166, 200),
      ]);
      expect(lines, hasLength(1));
      expect(
        [lines.single.left, lines.single.top, lines.single.right],
        [100, 700, 200],
      );
      expect(lines.single.bottom, 690);
    });

    test('on a page turned a quarter: one upright block across the line, '
        'which a click inside hits', () {
      final page = _TurnedPage();
      final words = [word(100, 130), word(135, 160), word(166, 200)];
      final lines = [
        for (final line in markerPageLines(words)) line.toRect(page: page),
      ];
      expect(lines, hasLength(1));
      // בעמוד שסובב רבע סיבוב השורה נעשית עמודה: צרה ורחבה לגובה.
      final single = lines.single;
      expect(single.width, closeTo(10, 0.001));
      expect(single.height, closeTo(100, 0.001));
      for (final word in words) {
        final center = word.toRect(page: page).center;
        expect(single.inflate(1).contains(center), isTrue);
      }
    });

    test('two lines stay apart', () {
      expect(
        markerPageLines([word(100, 200), word(100, 180, top: 685)]),
        hasLength(2),
      );
    });
  });

  group('the radius of a painted line', () {
    test('a very low line paints without failing', () {
      for (final height in [0.0, 0.5, 2.0, 2.9, 3.0]) {
        final radius = markerLineRadius(8, height);
        expect(radius, inInclusiveRange(0, height / 3), reason: '$height');
      }
    });

    test('a normal line keeps its rounded corners', () {
      expect(markerLineRadius(9, 18), 6);
      expect(markerLineRadius(4, 18), 4);
    });
  });

  testWidgets('the note entry of a PDF mark opens the shared note editor', (
    tester,
  ) async {
    const line = 'Hello world';
    final pdf = await _pumpPdf(
      tester,
      const [line],
      marks: (uid) => [
        _pdfMark('pdf-mark', uid, [segmentFor(1, line, 'world')], 'world'),
      ],
    );
    final mark = pdf.marks.single;
    final anchor = await tester.runAsync<PdfNoteAnchor?>(
      () => pdf.marker.anchorOf(mark),
    );
    expect(anchor, isNotNull);
    final tap = pdf.viewer.documentToGlobal(
      pdfNoteAnchorDocumentPosition(
        anchor!,
        page: pdf.viewer.document.pages[anchor.pageNumber - 1],
        pageRect: pdf.viewer.layout.pageLayouts[anchor.pageNumber - 1],
      ),
    )!;

    var panelOpened = 0;
    final menu = pdf.marker.menuEntries(
      context: pdf.context(),
      tapPosition: tap,
      hasSelection: false,
      copyAllowed: true,
      ref: (_) => null,
      isNotesPanelOpen: () => false,
      openNotes: () => panelOpened++,
    );
    expect(menu.single.label, 'סימון');
    final entries = menu.single.childrenBuilder!();
    expect(
      entries.where((entry) => entry.label == 'הוספת הערה'),
      hasLength(1),
    );
    entries.firstWhere((entry) => entry.label == 'הוספת הערה').onTap!();
    // העורך המשותף אינו פותח חלונית סגורה, ואינו מבקש מהחלונית את העורך.
    expect(panelOpened, 0);
    expect(MarkerNoteRequests.editing.value, isNot(contains(mark.id)));
    for (var i = 0; i < 50; i++) {
      await pdf.settle();
      if (find.byType(PersonalNoteEditorDialog).evaluate().isNotEmpty) break;
    }
    expect(find.byType(PersonalNoteEditorDialog), findsOneWidget);
    Navigator.of(pdf.context()).pop();
    await pdf.settle();
    await pdf.close();
  });

  testWidgets('a selection across pages marks each page, the middle in full', (
    tester,
  ) async {
    const pages = ['Alpha beta', 'Gamma delta', 'Epsilon zeta'];
    final pdf = await _pumpPdf(tester, pages);
    final range = await tester.runAsync(() async {
      final cache = PdfPageTextCache.forDocument(pdf.viewer.document);
      final first = await cache.load(pdf.viewer.document.pages[0]);
      final last = await cache.load(pdf.viewer.document.pages[2]);
      return PdfTextSelectionRange.fromPoints(
        PdfTextSelectionPoint(first, first.fullText.indexOf('beta')),
        PdfTextSelectionPoint(last, last.fullText.indexOf('Epsilon') + 6),
      );
    });
    final draft = await tester.runAsync(
      () => pdf.marker.draftFromSelection('עמוד 1', range: range),
    );
    expect(draft, isNotNull);
    expect(draft!.pdf, isTrue);
    expect(draft.bookUid, pdf.uid);
    expect(draft.ref, 'עמוד 1');
    expect([for (final s in draft.segments) s.sectionIndex], [1, 2, 3]);
    expect(
      [for (final s in draft.segments) s.range.exactText.trim()],
      [
        'beta',
        'Gamma delta',
        'Epsilon',
      ],
    );
    expect(draft.text, 'beta Gamma delta Epsilon');

    // הסימון מצויר ומעוגן בכל אחד מהעמודים.
    final store = pdf.store;
    final saved = await tester.runAsync(
      () =>
          store.repository.create(draft, MarkerPalette.defaults().colors.first),
    );
    for (var i = 0; i < 50; i++) {
      await pdf.settle();
      if (MarkerBookCache.instance
          .marksInSection(
            bookTitle: pdf.book.title,
            bookUid: pdf.uid,
            sectionIndex: 2,
            pdf: true,
          )
          .isNotEmpty) {
        break;
      }
    }
    for (final page in [1, 2, 3]) {
      expect(
        MarkerBookCache.instance
            .marksInSection(
              bookTitle: pdf.book.title,
              bookUid: pdf.uid,
              sectionIndex: page,
              pdf: true,
            )
            .map((mark) => mark.id),
        [saved!.highlight.id],
        reason: 'page $page',
      );
    }
    final anchor = await tester.runAsync(
      () => pdf.marker.anchorOf(saved!.highlight),
    );
    expect(anchor?.pageNumber, 1);
    await pdf.close();
  });

  testWidgets('a PDF that forbids copying offers no new mark', (tester) async {
    const line = 'Hello world';
    var copyAllowed = false;
    final pdf = await _pumpPdf(
      tester,
      const [line],
      copyAllowed: () => copyAllowed,
    );
    final range = await tester.runAsync(() async {
      final text = await PdfPageTextCache.forDocument(
        pdf.viewer.document,
      ).load(pdf.viewer.document.pages[0]);
      // סוף הטווח כולל את התו שבו.
      return PdfTextSelectionRange.fromPoints(
        PdfTextSelectionPoint(text, 0),
        PdfTextSelectionPoint(text, 4),
      );
    });
    await tester.runAsync(
      () => pdf.viewer.textSelectionDelegate.setTextSelectionPointRange(
        range!,
      ),
    );
    await pdf.settle();
    expect(pdf.marker.hasSelection, isTrue);
    List<AppContextMenuEntry> menu({required bool copy}) =>
        pdf.marker.menuEntries(
          context: pdf.context(),
          tapPosition: Offset.zero,
          hasSelection: true,
          copyAllowed: copy,
          ref: (_) => null,
        );
    // אין צבעים לסימון, ואין טיוטה להעברת סימון קיים אל הבחירה.
    expect(menu(copy: false), isEmpty);
    expect(await tester.runAsync(pdf.marker.selectionDraft), isNull);
    copyAllowed = true;
    expect(menu(copy: true), hasLength(1));
    final draft = await tester.runAsync(pdf.marker.selectionDraft);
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

/// צופה PDF אמיתי (pdfium) על קובץ זמני שכל עמוד בו הוא שורה מ-[pages], עם
/// בקר מרקר ומאגר בזיכרון.
Future<
  ({
    PdfBook book,
    String uid,
    PdfViewerController viewer,
    MarkerPdfController marker,
    List<MarkerHighlight> marks,
    ({MarkerDatabase db, MarkerRepository repository, MarkerChanges changes})
    store,
    BuildContext Function() context,
    Future<void> Function() settle,
    Future<void> Function() close,
  })
>
_pumpPdf(
  WidgetTester tester,
  List<String> pages, {
  List<MarkerHighlight> Function(String uid)? marks,
  bool Function()? copyAllowed,
}) async {
  await Settings.init(cacheProvider: MemoryCacheProvider());
  MarkerSettings.instance.reload();
  final originalModulePath = Pdfrx.pdfiumModulePath;
  final module = Platform.isWindows
      ? 'pdfium.dll'
      : Platform.isMacOS
      ? 'libpdfium_dart.dylib'
      : 'libpdfium.so';
  Pdfrx.pdfiumModulePath = File(
    'build/native_assets/${Platform.operatingSystem}/$module',
  ).absolute.path;
  addTearDown(() => Pdfrx.pdfiumModulePath = originalModulePath);
  final directory = Directory.systemTemp.createTempSync('otzaria-marker-');
  addTearDown(() => directory.deleteSync(recursive: true));
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(pathProvider, (_) async => directory.path);
  addTearDown(() => messenger.setMockMethodCallHandler(pathProvider, null));
  final store = openTestMarkerStore();
  final previous = MarkerBookCache.instance;
  MarkerBookCache.instance = MarkerBookCache(
    repository: store.repository,
    changes: store.changes,
  );
  addTearDown(() {
    MarkerBookCache.instance.dispose();
    MarkerBookCache.instance = previous;
    store.db.close();
  });

  final file = File('${directory.path}/book.pdf');
  final book = PdfBook(title: 'ספר בדיקה', path: file.path);
  final uid = markerBookUidOf(book);
  final initial = marks?.call(uid) ?? const <MarkerHighlight>[];
  await tester.runAsync(() async {
    await pdfrxFlutterInitialize();
    final document = pw.Document();
    for (final line in pages) {
      document.addPage(
        pw.Page(
          pageFormat: const PdfPageFormat(400, 500),
          build: (_) => pw.Text(line),
        ),
      );
    }
    await file.writeAsBytes(await document.save());
    await store.repository.importHighlights(initial);
    await MarkerBookCache.instance.ensureLoaded(book.title, uid, pdf: true);
  });

  final viewer = PdfViewerController();
  final marker = MarkerPdfController(
    book: book,
    viewer: viewer,
    brightness: () => Brightness.light,
    copyAllowed: copyAllowed,
  );
  addTearDown(marker.dispose);
  late BuildContext context;
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (inner) {
          context = inner;
          return PdfViewer.file(file.path, controller: viewer);
        },
      ),
    ),
  );
  Future<void> settle() async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }

  // הצופה מוכן כשכל העמודים נטענו, כדי שטקסט כל עמוד זמין.
  for (var i = 0; i < 200; i++) {
    await settle();
    if (viewer.isReady &&
        viewer.document.pages.every((page) => page.isLoaded)) {
      break;
    }
  }
  expect(viewer.isReady, isTrue);

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 200));
  }

  return (
    book: book,
    uid: uid,
    viewer: viewer,
    marker: marker,
    marks: initial,
    store: store,
    context: () => context,
    settle: settle,
    close: close,
  );
}

/// עמוד שסובב רבע סיבוב, בגודל A4 בנקודות.
class _TurnedPage extends Fake implements PdfPage {
  @override
  PdfPageRotation get rotation => PdfPageRotation.clockwise90;

  @override
  double get width => 842;

  @override
  double get height => 595;
}
