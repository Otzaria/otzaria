import 'package:equatable/equatable.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';

/// צמצום תוצאות חיפוש קיימות, בלי לשנות את השאילתה או להחזיק קטלוג ישן.
class LibrarySearchScope extends Equatable {
  final String? author;
  final ({String path, String label})? category;

  const LibrarySearchScope({this.author, this.category});

  bool get isActive => author != null || category != null;

  LibrarySearchScope withAuthor(String? name) {
    final normalized = name?.trim();
    return LibrarySearchScope(
      author: normalized == null || normalized.isEmpty ? null : normalized,
      category: category,
    );
  }

  LibrarySearchScope withCategory(Category? selected) => LibrarySearchScope(
    author: author,
    category: selected == null || selected.path == '/'
        ? null
        : (path: selected.path, label: selected.displayPath),
  );

  bool matchesBook(Book book) =>
      (author == null || book.authors.any((name) => name.trim() == author)) &&
      (category == null ||
          _matchesPath(book.category?.path ?? book.categoryPath));

  // לתיקייה אין מחבר; היא מוצגת רק כשאין צמצום לפי מחבר.
  bool matchesCategory(Category candidate) =>
      author == null && (category == null || _matchesPath(candidate.path));

  bool _matchesPath(String? path) {
    final selected = category?.path;
    return selected == null ||
        (path != null && (path == selected || path.startsWith('$selected/')));
  }

  @override
  List<Object?> get props => [author, category];
}
