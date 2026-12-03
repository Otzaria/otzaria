import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/pdf_book/utils/pdf_font_fallback.dart';
import 'package:otzaria/pdf_book/view/pdf_page_number_display.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../helpers/pdf_non_embedded_hebrew_fixture.dart';
import '../../test_helpers/pdf_document_dispose.dart';
import 'pdf_reader_position_fixture.dart';

/// PDFium נשאר פעיל בתהליך, בעוד כל testWidgets מפעיל שעון מדומה משלו.
/// כל תרחיש רץ בכניסת בדיקה נפרדת כדי לבודד את סגירת המסמכים.
void testPdfReaderFontReload({required bool jumpInProgress}) {
  final fixture = PdfReaderPositionFixture(
    prepare: (directory) async {
      // מכינים את מנהל הגופנים לפני הפעלת השעון המדומה.
      final primer = File('${directory.path}/primer.pdf');
      await primer.writeAsBytes(nonEmbeddedHebrewPdf('OtzariaPrimerFace'));
      final document = await PdfFontFallback.openFile(primer.path);
      await document.dispose();
    },
  );
  testWidgets(
    jumpInProgress
        ? 'רענון גופן בזמן קפיצה משלים את יעד הקפיצה'
        : 'רענון גופן אחרי קפיצה וגלילה שומר על המיקום והזום הנוכחיים',
    (tester) async {
      final tab = await fixture.pumpReader(
        tester,
        const [],
        initialPage: 2,
        pdfBytes: nonEmbeddedHebrewPdf(
          jumpInProgress ? 'OtzariaReaderJumpFace' : 'OtzariaReaderScrollFace',
          blankLeadingPages: 29,
          fixedPitch: false,
        ),
      );
      final controller = tab.pdfViewerController;
      final original = controller.document;
      try {
        final listenable = controller.documentRef.resolveListenable();
        expect(original.pages.last.isLoaded, isFalse);
        final replacement = Completer<void>();
        final release = listenable.addListener(() {
          if (listenable.document != null &&
              !identical(listenable.document, original) &&
              !replacement.isCompleted) {
            replacement.complete();
          }
        });
        try {
          final navigate = tester
              .widget<PageNumberDisplay>(find.byType(PageNumberDisplay))
              .onNavigateToPage!;
          final targetPage = jumpInProgress ? 10 : 6;
          double? scrollZoom;
          Offset? scrollCenter;
          if (jumpInProgress) {
            unawaited(navigate(targetPage));
            expect(controller.pageNumber, 2);
          } else {
            var jumpCompleted = false;
            final jump = navigate(4).then((_) => jumpCompleted = true);
            await tester.pump(Duration.zero);
            await tester.pump(const Duration(milliseconds: 250));
            expect(jumpCompleted, isTrue);
            await jump;
            expect(controller.pageNumber, 4);

            final page = controller.layout.pageLayouts[targetPage - 1];
            controller.value = controller.calcMatrixFor(
              page.center + const Offset(12, 25),
              zoom: 2.1,
            );
            await tester.pump(Duration.zero);
            expect(controller.pageNumber, targetPage);
            scrollZoom = controller.currentZoom;
            scrollCenter = controller.centerPosition;
          }
          expect(listenable.document, same(original));
          if (jumpInProgress) {
            await tester.runAsync(() async {
              unawaited(original.loadPageMetadata(pageNumbers: [30]));
            });
          }
          // מעבדים אירועי PDF בלי לקדם את שעון אנימציית הקפיצה.
          for (var i = 0; i < 400 && !replacement.isCompleted; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
            await tester.pump(Duration.zero);
          }
          expect(
            replacement.isCompleted,
            isTrue,
            reason: 'revision=${listenable.revision}',
          );
          await fixture.pumpUntil(
            tester,
            () =>
                controller.pageNumber == targetPage &&
                tab.pageNumber == targetPage &&
                controller.visibleRenderState.value ==
                    PdfVisibleRenderState.ready,
            diagnostics: () =>
                'controllerPage=${controller.pageNumber}, tabPage=${tab.pageNumber}, render=${controller.visibleRenderState.value}',
          );
          expect(listenable.revision, 2);
          if (scrollZoom != null && scrollCenter != null) {
            expect(controller.currentZoom, closeTo(scrollZoom, 0.001));
            expect(
              (controller.centerPosition - scrollCenter).distance,
              lessThan(1),
            );
          }
        } finally {
          release();
        }
      } finally {
        await fixture.unmount(tester);
        await disposePdfDocument(tester, original);
      }
    },
    timeout: const Timeout(Duration(seconds: 25)),
  );
}
