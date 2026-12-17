import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/tzurat_hadaf/repository/fixed_page_preferences.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_availability.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:otzaria/utils/navigation/open_book.dart';
import 'package:otzaria/core/messages/tools_messages.dart';
import 'package:otzaria/core/ui_snack.dart';

// Cache של outlines — מפתח: title של הספר
final Map<String, List<PdfOutlineNode>> _outlineCache = {};

// Lock למניעת טעינות מקביליות
final Map<String, Future<List<PdfOutlineNode>>> _loadingOutlines = {};

typedef EntryTextGetter<T> = String Function(T entry);
typedef ChildrenGetter<T> = Future<List<T>> Function(T entry);

/// חיפוש רשומה בעץ outline/toc לפי טקסט
Future<T?> findEntryInTree<T>(
  Future<List<T>> rootEntries,
  String daf,
  EntryTextGetter<T> getText,
  ChildrenGetter<T> getChildren,
) async {
  final entries = await rootEntries;
  for (var entry in entries) {
    if (getText(entry).contains(daf)) return entry;
    final T? result = await findEntryInTree(
      getChildren(entry),
      daf,
      getText,
      getChildren,
    );
    if (result != null) return result;
  }
  return null;
}

/// פותח את הדף היומי מהתלמוד הבבלי (או קטגוריה מותאמת)
void openDafYomiBook(
  BuildContext context,
  String tractate,
  String daf, {
  String categoryName = 'תלמוד בבלי',
}) async {
  _openDafYomiBookInCategory(context, tractate, daf, categoryName);
}

void _openDafYomiBookInCategory(
  BuildContext context,
  String tractate,
  String daf,
  String categoryName,
) async {
  final libraryBlocState = BlocProvider.of<LibraryBloc>(context).state;
  final library = libraryBlocState.library;
  if (library == null) {
    UiSnack.showError(ToolsMessages.libraryStillLoading);
    return;
  }

  Category? talmudCategory;
  for (var category in library.getAllCategories()) {
    if (category.title == categoryName) {
      talmudCategory = category;
      break;
    }
  }

  if (talmudCategory == null) {
    final allBooks = library.getAllBooks();
    Book? book;
    for (var bookInLibrary in allBooks) {
      if (bookInLibrary.title == tractate ||
          bookInLibrary.title.contains(tractate) ||
          tractate.contains(bookInLibrary.title)) {
        if (bookInLibrary.category?.title == categoryName) {
          book = bookInLibrary;
          break;
        }
      }
    }
    if (book == null) {
      UiSnack.showError(ToolsMessages.categoryNotFound(categoryName));
      return;
    } else {
      await _openBook(context, book, daf);
      return;
    }
  }

  final allBooksInCategory = talmudCategory.getAllBooks();
  final book = await pickDafYomiBook(allBooksInCategory, tractate);
  if (!context.mounted) return;

  if (book != null) {
    await _openBook(context, book, daf);
  } else {
    final availableBooks = allBooksInCategory
        .map((b) => b.title)
        .take(5)
        .join(', ');
    UiSnack.showError(
      ToolsMessages.tractateNotFound(tractate, categoryName, availableBooks),
    );
  }
}

/// המסכת לדף היומי: טקסט כשהוא נפתח בצורת הדף, אחרת PDF, אחרת טקסט.
@visibleForTesting
Future<Book?> pickDafYomiBook(Iterable<Book> books, String tractate) async {
  Book? pdf, text;
  for (final book in books) {
    if (book.title == tractate ||
        book.title.contains(tractate) ||
        tractate.contains(book.title)) {
      if (book is PdfBook) {
        if (pdf == null || (pdf.title != tractate && book.title == tractate)) {
          pdf = book;
        }
      } else {
        if (text == null ||
            (text.title != tractate && book.title == tractate)) {
          text = book;
        }
      }
    }
  }
  if (text != null && await _opensAsFixedPage(text)) return text;
  return pdf ?? text;
}

Future<bool> _opensAsFixedPage(Book book) async {
  if (!TalmudDafAvailability.isCandidate(book)) return false;
  final fixed = FixedPagePreferences.get(book);
  if (fixed == false ||
      (fixed == null &&
          PageShapeSettingsManager.getViewModePreference(book.title) != null)) {
    return false;
  }
  await TalmudDafAvailability.ensureLoaded();
  return TalmudDafAvailability.supports(book);
}

Future<void> _openBook(BuildContext context, Book book, String daf) async {
  final index = await findReference(book, 'דף ${daf.trim()}');
  if (!context.mounted) return;
  if (index == null) {
    UiSnack.showError(UiSnack.sectionNotFound);
    return;
  }
  openBook(
    context,
    book,
    index,
    '',
    ignoreHistory: true,
    requiresStableLayout: true,
  );
}

/// מוצא את האינדקס של הפניה בספר (PDF או טקסט)
Future<int?> findReference(Book book, String ref) async {
  if (book is TextBook) {
    final tocEntry = await _findDafInToc(book, ref);
    return tocEntry?.index;
  } else if (book is PdfBook) {
    final outline = await getDafYomiOutline(book, ref);
    final pageNum = outline?.dest?.pageNumber;
    return pageNum;
  }
  return null;
}

Future<TocEntry?> _findDafInToc(TextBook book, String daf) async {
  final toc = await book.tableOfContents;
  return await findEntryInTree(
    Future.value(toc),
    daf,
    (entry) => entry.text,
    (entry) => Future.value(entry.children),
  );
}

/// מוצא את ה-outline של הדף היומי ב-PDF (עם cache)
Future<PdfOutlineNode?> getDafYomiOutline(PdfBook book, String daf) async {
  List<PdfOutlineNode> outlines = const [];
  try {
    if (_outlineCache.containsKey(book.title)) {
      outlines = _outlineCache[book.title]!;
    } else if (_loadingOutlines.containsKey(book.title)) {
      outlines = await _loadingOutlines[book.title]!;
    } else {
      final loadFuture = _loadOutlineFromFile(book);
      _loadingOutlines[book.title] = loadFuture;
      try {
        outlines = await loadFuture;
        _outlineCache[book.title] = outlines;
      } finally {
        _loadingOutlines.remove(book.title);
      }
    }
  } catch (e, stackTrace) {
    debugPrint('❌ getDafYomiOutline error: $e\n$stackTrace');
    _loadingOutlines.remove(book.title);
    return null;
  }

  return findEntryInTree(
    Future.value(outlines),
    daf,
    (entry) => entry.title,
    (entry) => Future.value(entry.children),
  );
}

Future<List<PdfOutlineNode>> _loadOutlineFromFile(PdfBook book) async {
  PdfDocument? document;
  try {
    // progressive: בלעדיו pdfium מפענח כל עמוד לפני ה-outline (שניות בסריקה).
    document = await PdfDocument.openFile(
      book.path,
      useProgressiveLoading: true,
    );
    return await document.loadOutline();
  } finally {
    // המתנה לשחרור בפועל — ה-worker היחיד של pdfrx חייב להשתחרר מהמסמך
    // לפני שהטאב שנפתח מיד אחר כך פותח את אותו PDF.
    await document?.dispose();
  }
}
