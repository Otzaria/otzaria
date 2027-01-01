// רענון גופן פותח מחדש את אותו קובץ באותה הפניה (PdfFontFallback.documentRef).
// onViewerReady נורה שוב, וה-outline נקרא שוב מהקובץ ומחליף את tab.outline,
// אף שלא השתנה בו דבר. חלונית הניווט שומרת את מצב הצמתים לפי זהותם, ולכן
// אחרי 13 עד 20 שניות מהפתיחה כל הצמתים נפתחו שוב ו"כווץ הכל" אבד.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/pdf_book/utils/pdf_font_fallback.dart';
import 'package:pdfrx/pdfrx.dart';

import '../helpers/pdf_non_embedded_hebrew_fixture.dart';
import '../test_helpers/pdf_document_dispose.dart';
import 'support/pdf_reader_position_fixture.dart';

void main() {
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
    'רענון גופן של אותו קובץ אינו מחליף את ה-outline של הלשונית',
    (tester) async {
      final tab = await fixture.pumpReader(
        tester,
        const [],
        initialPage: 2,
        pdfBytes: nonEmbeddedHebrewPdf(
          'OtzariaOutlineReloadFace',
          blankLeadingPages: 29,
          fixedPitch: false,
        ),
      );
      final controller = tab.pdfViewerController;
      final original = controller.document;
      try {
        await fixture.pumpUntil(tester, () => tab.outline.value != null);
        final outline = tab.outline.value;
        var outlineChanges = 0;
        void countChange() => outlineChanges++;
        tab.outline.addListener(countChange);

        final listenable = controller.documentRef.resolveListenable();
        final replacement = Completer<void>();
        final release = listenable.addListener(() {
          if (listenable.document != null &&
              !identical(listenable.document, original) &&
              !replacement.isCompleted) {
            replacement.complete();
          }
        });
        try {
          // עמוד 30 משתמש בגופן שלא נסרק בפתיחה, ולכן המסמך נפתח מחדש.
          await tester.runAsync(() async {
            unawaited(original.loadPageMetadata(pageNumbers: [30]));
          });
          for (var i = 0; i < 400 && !replacement.isCompleted; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
            await tester.pump(Duration.zero);
          }
          expect(replacement.isCompleted, isTrue);
          await fixture.pumpUntil(
            tester,
            () =>
                controller.isReady &&
                !identical(controller.document, original) &&
                controller.visibleRenderState.value ==
                    PdfVisibleRenderState.ready,
          );
          // טעינת ה-outline רצה ברקע אחרי onViewerReady.
          for (var i = 0; i < 20; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
            await tester.pump(Duration.zero);
          }

          expect(
            identical(tab.documentRef.value, controller.documentRef),
            isTrue,
          );
          expect(outlineChanges, 0);
          expect(identical(tab.outline.value, outline), isTrue);
        } finally {
          release();
          tab.outline.removeListener(countChange);
        }
      } finally {
        await fixture.unmount(tester);
        await disposePdfDocument(tester, original);
      }
    },
    timeout: const Timeout(Duration(seconds: 25)),
  );
}
