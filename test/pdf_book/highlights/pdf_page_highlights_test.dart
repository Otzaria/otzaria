import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/pdf_book/highlights/pdf_page_highlights.dart';
import 'package:otzaria/pdf_book/utils/pdf_personal_note_anchor.dart';
import 'package:otzaria/pdf_book/utils/pdf_plugin_menu_entries.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/pdf_viewer_harness.dart';
import '../../test_helpers/plugin_highlight_helpers.dart';

void main() {
  late PdfPageHighlights highlights;
  late List<({int page, List<Rect> filled})> frames;

  setUpAll(() async => Settings.init(cacheProvider: MemoryCacheProvider()));
  tearDown(clearTestHighlights);

  Future<PdfViewerHarness> pump(WidgetTester tester, List<String> pages) {
    frames = [];
    return PdfViewerHarness.pump(
      tester,
      pages,
      onViewer: (book, viewer) {
        highlights = PdfPageHighlights(
          book: book,
          viewer: viewer,
          brightness: () => Brightness.light,
        );
        addTearDown(highlights.dispose);
        return [
          (canvas, rect, page) {
            final recorded = _RecordingCanvas();
            highlights.paint(recorded, rect, page);
            frames.add((page: page.pageNumber, filled: recorded.filled));
            highlights.paint(canvas, rect, page);
          },
        ];
      },
    );
  }

  testWidgets('הדגשה מצוירת על מילותיה בעמוד שלה, ונעלמת כשהוסרה', (
    tester,
  ) async {
    const line = 'Hello brave world';
    final pdf = await pump(tester, const [line, 'Second page']);
    expect(frames.expand((frame) => frame.filled), isEmpty);

    setTestHighlight(line, 'brave', bookId: pdf.book.title, page: 1);
    await pdf.settleUntil(() => frames.last.filled.isNotEmpty);
    final painted = frames.lastWhere((frame) => frame.page == 1).filled.single;

    final word = await pdf.range(1, 'brave', 1, 'brave');
    final page = pdf.viewer.document.pages.first;
    final pageRect = pdf.viewer.layout.pageLayouts.first;
    final bounds = PdfPageTextRange(
      pageText: word.start.text,
      start: word.start.index,
      end: word.end.index + 1,
    ).bounds.toRectInDocument(page: page, pageRect: pageRect);
    expect(painted.contains(bounds.center), isTrue);
    expect(painted.width, closeTo(bounds.width, bounds.height));

    clearTestHighlights();
    frames.clear();
    await pdf.settleUntil(() => frames.isNotEmpty);
    expect(frames.expand((frame) => frame.filled), isEmpty);
    await pdf.close();
  });

  testWidgets('בחירה על פני עמודים נותנת טווח לכל עמוד, האמצעי במלואו', (
    tester,
  ) async {
    final pdf = await pump(
      tester,
      const ['Alpha beta', 'Gamma delta', 'Epsilon zeta'],
    );
    final range = await pdf.range(1, 'beta', 3, 'Epsilon');
    final ranges = (await tester.runAsync(
      () => highlights.sourceRanges(range),
    ))!;
    expect(ranges.map((r) => r.section), [1, 2, 3]);
    expect(
      ranges.map((r) => r.range.exactText.trim()),
      ['beta', 'Gamma delta', 'Epsilon'],
    );
    await pdf.close();
  });

  testWidgets('עמוד אמצעי בלי טקסט: הבחירה אינה מעוגנת, ולא רק חלקה', (
    tester,
  ) async {
    final pdf = await pump(tester, const ['Alpha beta', '', 'Epsilon zeta']);
    final range = await pdf.range(1, 'beta', 3, 'Epsilon');
    expect(
      await tester.runAsync(() => highlights.sourceRanges(range)),
      isNull,
    );
    await pdf.close();
  });

  testWidgets('reader.getSelection ב-PDF: הטקסט, העמוד והעוגן', (tester) async {
    const line = 'Hello brave world';
    final pdf = await pump(tester, const [line]);
    final tab = PdfBookTab(book: pdf.book, pageNumber: 1)
      ..pdfViewerController = pdf.viewer;
    expect(
      await tester.runAsync(() => buildPdfCurrentSelection(tab)),
      isNull,
    );
    await pdf.select(await pdf.range(1, 'brave', 1, 'brave'));
    final selection = (await tester.runAsync(
      () => buildPdfCurrentSelection(tab),
    ))!;
    expect(selection['text'], 'brave');
    expect(selection['pageNumber'], 1);
    expect(selection['sectionIndex'], 1);
    expect(selection['type'], 'pdf');
    final sourceRange = selection['sourceRange'] as Map;
    expect(sourceRange['exactText'], 'brave');
    expect(sourceRange['bookUid'], isNotEmpty);
    expect(sourceRange['bookUid'], selection['bookUid']);
    await pdf.close();
  });

  testWidgets('לחיצה על ההדגשה מזהה אותה, ולידה לא', (tester) async {
    const line = 'Hello brave world';
    final pdf = await pump(tester, const [line]);
    final highlight = setTestHighlight(
      line,
      'brave',
      bookId: pdf.book.title,
      page: 1,
    );
    await pdf.settleUntil(() => highlights.textOf(1) != null);
    final anchor = (await tester.runAsync(
      () => highlights.anchorOf(highlight),
    ))!;
    expect(anchor.pageNumber, 1);
    final at = pdf.viewer.documentToGlobal(
      pdfNoteAnchorDocumentPosition(
        anchor,
        page: pdf.viewer.document.pages.first,
        pageRect: pdf.viewer.layout.pageLayouts.first,
      ),
    )!;
    expect(
      highlights.clickedAt(at)!.highlights.map((h) => h.highlightId),
      ['h1'],
    );
    expect(highlights.clickedAt(at + const Offset(0, 200)), isNull);
    await pdf.close();
  });

  testWidgets('עמוד שמוקם נשאר מצויר ונלחץ גם כשהטקסט שלו פונה מהמטמון', (
    tester,
  ) async {
    const line = 'Hello brave world';
    final pdf = await pump(tester, const [line]);
    setTestHighlight(line, 'brave', bookId: pdf.book.title, page: 1);
    await pdf.settleUntil(
      () => frames.any((frame) => frame.page == 1 && frame.filled.isNotEmpty),
    );
    final word = frames
        .lastWhere((frame) => frame.page == 1 && frame.filled.isNotEmpty)
        .filled
        .single
        .center;
    final at = pdf.viewer.documentToGlobal(word)!;
    PdfPageTextCache.forDocument(pdf.viewer.document).clear();
    expect(highlights.textOf(1), isNull);
    expect(highlights.clickedAt(at)?.highlights, hasLength(1));
    await pdf.close();
  });
}

class _RecordingCanvas extends Fake implements Canvas {
  final filled = <Rect>[];

  @override
  void drawRRect(RRect rrect, Paint paint) => filled.add(rrect.outerRect);

  @override
  void drawRect(Rect rect, Paint paint) => filled.add(rect);
}
