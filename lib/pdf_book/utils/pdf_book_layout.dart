import 'dart:math';

import 'package:flutter/material.dart';
import 'package:otzaria/pdf_book/utils/pdf_font_fallback.dart';
import 'package:pdfrx/pdfrx.dart';

/// מרווח השדרה בין שני עמודי הכפולה, ביחידות נקודות העמוד.
const double kBookViewSpineGap = 6.0;

/// פריסת הכפולות בתצוגת ספר, ביחידות נקודות העמוד.
///
/// כמו בספר פתוח, כל העמודים נצמדים לשדרה אחת משותפת: עמוד ימני מתחיל בה,
/// ועמוד שמאלי (וגם השער) מסתיים בה — כך עמודים בגדלים שונים אינם חופפים
/// ואינם משאירים חלל (issue #7986). עמודי שורה מיושרים לראשה: איתור העמוד
/// הנוכחי מזהה שורה לפי `top` משותף (pdfTopmostVisiblePage).
///
/// קנה המידה הוא 1 במכוון: מלבן עמוד קטן מגודלו בנקודות גורם ל-pdfrx לרנדר
/// את הגזיר החד בקנה המידה בריבוע, והתוצאה מטושטשת (issue #1011).
@visibleForTesting
PdfPageLayout buildBookViewPageLayout({
  required List<Size> pageSizes,
  required bool hasCover,
  required double verticalMargin,
  double margin = 0.0,
}) {
  bool isRightPage(int i) =>
      !(hasCover && i == 0) && (hasCover ? i - 1 : i).isEven;
  // ללא שער, עמוד יחיד משאיר חצי שמאלי ריק כדי לשמר את זום הפתיחה.
  double leftWidth = pageSizes.length == 1 ? pageSizes.single.width : 0;
  for (int i = 0; i < pageSizes.length; i++) {
    if (!isRightPage(i)) leftWidth = max(leftWidth, pageSizes[i].width);
  }
  final spine = leftWidth + kBookViewSpineGap;

  final pageLayouts = <Rect>[];
  double totalHeight = 0;
  for (int i = 0; i < pageSizes.length; i++) {
    // ימני ואחריו השמאלי שלו; שער או עמוד אחרון בודד — שורה של עמוד אחד.
    final pair = isRightPage(i) && i + 1 < pageSizes.length;
    final row = pair ? [i, i + 1] : [i];
    if (pair) i++;
    final rowHeight = row.map((p) => pageSizes[p].height).reduce(max);
    for (final p in row) {
      final size = pageSizes[p];
      pageLayouts.add(
        Rect.fromLTWH(
          isRightPage(p) ? spine : leftWidth - size.width,
          totalHeight,
          size.width,
          size.height,
        ),
      );
    }
    totalHeight += rowHeight + verticalMargin;
  }

  return PdfPageLayout(
    pageLayouts: pageLayouts,
    documentSize: Size(
      pageLayouts.fold(0, (width, page) => max(width, page.right)),
      totalHeight,
    ),
    margin: margin,
    primaryAxis: Axis.vertical,
  );
}

/// יחס הפיקסלים של צילום הדפדוף: עד 1.6MP לכל החלון, ולא יותר מ-1.35.
double pdfSpreadSnapshotPixelRatio({
  required Size viewSize,
  required double devicePixelRatio,
}) {
  final viewportPixels = viewSize.width * viewSize.height;
  const maxCapturePixels = 1600000.0;
  final cappedPixelRatio = viewportPixels <= 0
      ? 1.0
      : sqrt(maxCapturePixels / viewportPixels);
  return min(devicePixelRatio, min(1.35, cappedPixelRatio));
}

/// קנה המידה לרינדור עמוד לצילום הדפדוף: מה שהצילום מצייר בפועל (בתצוגת ספר
/// מלבן העמוד = גודלו בנקודות), ולא יותר מ-1.5 — 2.0 הקריס מכונות חלשות.
/// מעוגל למעלה לחזקת 2, כדי שזום בגלגלת לא ירנדר את הכפולות מחדש בכל צעד.
double pdfSpreadPageRenderScale({
  required double zoom,
  required double snapshotPixelRatio,
}) {
  final needed = zoom * snapshotPixelRatio;
  if (!needed.isFinite || needed <= 0) return 1.5;
  return min(1.5, pow(2, (log(needed) / ln2).ceil()).toDouble());
}

/// פריסת תצוגת ספר כאסטרטגיית pdfrx; ניווט לעמוד וזום התאמה משתמשים ב-[margin].
@immutable
class BookViewLayout extends PdfPageLayoutStrategy {
  const BookViewLayout({required this.hasCover});

  static final _layouts =
      Expando<Map<bool, ({List<Size> sizes, PdfPageLayout layout})>>();

  /// כמו ברירת המחדל של [SequentialPagesLayout], כדי שהמעבר בין התצוגות לא ישנה זום.
  static const double margin = 8.0;

  final bool hasCover;

  @override
  PdfPageLayout resolve(PdfPageLayoutContext context) {
    final pages = context.pages;
    // טעינה הדרגתית עשויה להחליף את רשימת העמודים של אותו מסמך.
    final layouts = pages.isEmpty
        ? null
        : (_layouts[pages.first.document] ??= {});
    final cached = layouts?[hasCover];
    final sizes = _readSizes(pages, cached?.sizes);
    if (cached != null && identical(sizes, cached.sizes)) return cached.layout;

    final layout = buildBookViewPageLayout(
      pageSizes: sizes,
      hasCover: hasCover,
      verticalMargin: margin * 2,
      margin: margin,
    );
    layouts?[hasCover] = (sizes: sizes, layout: layout);
    return layout;
  }

  static List<Size> _readSizes(List<PdfPage> pages, List<Size>? previous) {
    if (previous == null || previous.length != pages.length) {
      return [for (final page in pages) PdfFontFallback.layoutSizeOf(page)];
    }
    List<Size>? updated;
    for (var i = 0; i < pages.length; i++) {
      final size = PdfFontFallback.layoutSizeOf(pages[i]);
      if (size == previous[i]) continue;
      updated ??= List.of(previous, growable: false);
      updated[i] = size;
    }
    return updated ?? previous;
  }

  @override
  bool operator ==(Object other) =>
      other is BookViewLayout && other.hasCover == hasCover;

  @override
  int get hashCode => hasCover.hashCode;
}

/// [SequentialPagesLayout] לפי [PdfFontFallback.layoutSizeOf].
class ContinuousPagesLayout extends SequentialPagesLayout {
  const ContinuousPagesLayout({super.margin, super.spacing});

  @override
  PdfPageLayout resolve(PdfPageLayoutContext context) => super.resolve(
    PdfPageLayoutContext(
      pages: [
        for (final page in context.pages)
          _LayoutPage(PdfFontFallback.layoutSizeOf(page)),
      ],
      viewport: context.viewport,
      boundaryMargin: context.boundaryMargin,
      paged: context.paged,
    ),
  );
}

/// [SequentialPagesLayout] קורא מהעמוד רק את מידותיו.
class _LayoutPage implements PdfPage {
  _LayoutPage(this._size);

  final Size _size;

  @override
  double get width => _size.width;

  @override
  double get height => _size.height;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
