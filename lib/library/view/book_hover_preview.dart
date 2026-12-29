import 'package:flutter/material.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/pdf_book/utils/pdf_font_fallback.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/misc/hover_preview_region.dart';
import 'package:otzaria/widgets/misc/link_context_menu_entry.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:pdfrx/pdfrx.dart';

/// תצוגה מקדימה של [book] בשהייה על [child], באותה חלונית שבה מוצגים
/// מפרשים וקישורים בתפריט של ספר.
class BookHoverPreview extends StatelessWidget {
  const BookHoverPreview({
    super.key,
    required this.book,
    required this.onOpen,
    required this.child,
  });

  final Book book;

  /// לחיצה על כותרת התצוגה.
  final VoidCallback onOpen;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final window = AppWindowKeys.of(context);
    return HoverPreviewRegion(
      maxSize: BookPreviewContent.pageSize,
      openOnLongPress: false,
      hideOnPress: true,
      previewBuilder: (_) => BookPreviewContent(
        book: book,
        onOpen: () {
          // הלחיצה על הכותרת מקבעת את התצוגה, והיא הייתה נשארת מעל הספר.
          LinkPreviewOverlay.dismiss(window: window);
          onOpen();
        },
      ),
      child: child,
    );
  }
}

/// תחילת הספר: שורותיו הראשונות, או העמוד הראשון של PDF.
class BookPreviewContent extends StatelessWidget {
  const BookPreviewContent({super.key, required this.book, this.onOpen});

  /// עמוד של ספר: גודל קבוע, גם כשהטקסט קצר או עוד נטען.
  static const Size pageSize = Size(540, 740);

  /// כמה שורות מתחילת הספר נטענות; ההמשך בפתיחת הספר.
  static const int _lineCount = 40;

  final Book book;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final book = this.book;
    return SizedBox.fromSize(
      size: pageSize,
      child: book is PdfBook
          ? _PdfFirstPage(book: book)
          : LinkHoverPreviewContent(
              link: openingLinesOf(book),
              onOpen: onOpen,
            ),
    );
  }

  /// קישור לשורות הראשונות של [book], לטעינה במסלול של תוכן המפרשים.
  @visibleForTesting
  static Link openingLinesOf(Book book) => Link(
    heRef: book.title,
    index1: 1,
    path2: book.title,
    index2: 1,
    index2End: _lineCount,
    connectionType: '',
    targetCategoryId: book.categoryId,
    targetBookId: book.id,
    targetFileType: book.fileType,
    targetSource: book.source,
  );
}

class _PdfFirstPage extends StatelessWidget {
  const _PdfFirstPage({required this.book});

  final PdfBook book;

  @override
  Widget build(BuildContext context) => PdfDocumentViewBuilder(
    documentRef: PdfFontFallback.documentRef(book.path),
    loadingBuilder: (_) => const LoadingIndicator(),
    errorBuilder: (context, _, _) => Center(
      child: Text(
        book.title,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodyMedium,
      ),
    ),
    builder: (context, document) => document == null
        ? const LoadingIndicator()
        : PdfPageView(
            document: document,
            pageNumber: 1,
            decoration: BoxDecoration(
              color: AppSurfaces.card(context),
            ),
          ),
  );
}
