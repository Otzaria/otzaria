import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/pdf_book/models/pdf_reading_marker_anchor.dart';
import 'package:pdfrx/pdfrx.dart';

class _Page extends Fake implements PdfPage {
  _Page(this.rotation);

  @override
  final PdfPageRotation rotation;
  @override
  int get pageNumber => 3;
  @override
  double get width => rotation.index.isOdd ? 400 : 200;
  @override
  double get height => rotation.index.isOdd ? 200 : 400;
}

void main() {
  const anchor = PdfReadingMarkerAnchor(
    pageNumber: 3,
    point: Offset(.25, .75),
  );
  const unscaled = [
    Offset(50, 100),
    Offset(300, 50),
    Offset(150, 300),
    Offset(100, 150),
  ];

  for (final rotation in PdfPageRotation.values) {
    test(
      'source point survives rotation ${rotation.index}, scale and layout',
      () {
        final page = _Page(rotation);
        for (final scale in [.5, 1.0, 3.0]) {
          for (final origin in [const Offset(20, 850), const Offset(750, 30)]) {
            final rect = origin & Size(page.width * scale, page.height * scale);
            final expected = origin + unscaled[rotation.index] * scale;
            expect(anchor.inPage(page: page, pageRect: rect), expected);
            expect(
              PdfReadingMarkerAnchor.fromDocumentPoint(
                expected,
                page: page,
                pageRect: rect,
              ),
              anchor,
            );
          }
        }
      },
    );
  }
}
