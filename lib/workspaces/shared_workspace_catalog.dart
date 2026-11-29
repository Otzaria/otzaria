import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/workspaces/shared_workspace_link.dart';

/// The identity belongs to the catalog load, not to a title or a numeric ID.
class SharedWorkspaceCatalog {
  SharedWorkspaceCatalog({
    required this.identity,
    required Iterable<Book> books,
    required bool Function() isCurrent,
  }) : books = List.unmodifiable(books),
       _isCurrent = isCurrent;

  final Object identity;
  final List<Book> books;
  final bool Function() _isCurrent;

  bool get isCurrent => _isCurrent();

  Book? resolve(SharedWorkspaceBook reference) {
    Book? found;
    for (final book in books) {
      if (!book.isOfficialLibraryBook ||
          book.id != reference.id ||
          book.title != reference.title) {
        continue;
      }
      final matchesKind = switch (reference.kind) {
        SharedWorkspaceBookKind.text =>
          book is TextBook &&
              (book.filePath?.isEmpty ?? true) &&
              (book.versionTitle?.isEmpty ?? true),
        SharedWorkspaceBookKind.pdf => book is PdfBook,
      };
      if (!matchesKind) continue;
      if (found != null) return null;
      found = book;
    }
    return found;
  }
}

Future<SharedWorkspaceCatalog> loadSharedWorkspaceCatalog() async {
  final repository = DataRepository.instance;
  final future = repository.library;
  final library = await future;
  return SharedWorkspaceCatalog(
    identity: future,
    books: library.getAllBooks(),
    isCurrent: () => identical(repository.libraryCacheIdentity, future),
  );
}

/// Every occurrence owns a fresh tab, even for identical book/position pairs.
OpenedTab createSharedWorkspaceTab(
  SharedWorkspaceBook reference,
  Book book,
) {
  final OpenedTab tab;
  if (reference.kind == SharedWorkspaceBookKind.text && book is TextBook) {
    tab = TextBookTab(book: book, index: reference.position);
  } else if (reference.kind == SharedWorkspaceBookKind.pdf && book is PdfBook) {
    tab = PdfBookTab(book: book, pageNumber: reference.position);
  } else {
    throw ArgumentError('Shared workspace book kind changed');
  }
  tab.historySlot = OpenedTab.newHistorySlot();
  return tab;
}

enum SharedWorkspaceImportResult {
  created,
  catalogChanged,
  unavailable,
  cancelled,
  failed,
}
