import 'package:equatable/equatable.dart';
import 'package:flutter/widgets.dart';
import 'package:pdfrx/pdfrx.dart';

/// נקודה זמנית בעמוד המקורי של ה־PDF, ללא תלות בזום ובפריסה.
/// מצב תצוגה בלבד: אינו נכתב לקובץ או להגדרות הלשונית.
class PdfReadingMarkerAnchor extends Equatable {
  const PdfReadingMarkerAnchor({required this.pageNumber, required this.point});

  final int pageNumber;
  final Offset point;

  factory PdfReadingMarkerAnchor.fromDocumentPoint(
    Offset position, {
    required PdfPage page,
    required Rect pageRect,
  }) {
    final pdfPoint = (position - pageRect.topLeft).toPdfPoint(
      page: page,
      scaledPageSize: pageRect.size,
    );
    final swapped = page.rotation.index.isOdd;
    final width = swapped ? page.height : page.width;
    final height = swapped ? page.width : page.height;
    return PdfReadingMarkerAnchor(
      pageNumber: page.pageNumber,
      point: Offset(
        (pdfPoint.x / width).clamp(0.0, 1.0),
        (pdfPoint.y / height).clamp(0.0, 1.0),
      ),
    );
  }

  Offset inPage({required PdfPage page, required Rect pageRect}) {
    final swapped = page.rotation.index.isOdd;
    return PdfPoint(
      point.dx * (swapped ? page.height : page.width),
      point.dy * (swapped ? page.width : page.height),
    ).toOffsetInDocument(page: page, pageRect: pageRect);
  }

  @override
  List<Object> get props => [pageNumber, point];
}
