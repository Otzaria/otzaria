import 'package:flutter/widgets.dart';
import 'package:otzaria/data/cache/books_cache.dart';
import 'package:otzaria/models/books.dart';

/// בונה לפי האם הספר מסומן כחלקי, ונבנה שוב כשהספרייה נטענת או מתעדכנת.
/// ספר שאינו טקסט של הספרייה הרשמית לעולם אינו חלקי.
class PartialBookBuilder extends StatelessWidget {
  const PartialBookBuilder({
    super.key,
    required this.isOfficialText,
    required this.bookId,
    required this.title,
    required this.builder,
  }) : _isReader = false;

  PartialBookBuilder.book(Book book, {super.key, required this.builder})
    : isOfficialText = book is TextBook && book.isOfficialLibraryBook,
      bookId = book.id,
      title = book.title,
      _isReader = false;

  PartialBookBuilder.reader(TextBook book, {super.key, required this.builder})
    : isOfficialText = book.isOfficialLibraryBook,
      bookId = book.id,
      title = book.title,
      _isReader = true;

  /// ל-PDF של הבבלי יש המזהה של ספר הטקסט, אבל הוא סריקה שלמה.
  final bool isOfficialText;
  final int? bookId;
  final String title;
  final Widget Function(BuildContext context, bool isPartial) builder;
  final bool _isReader;

  @override
  Widget build(BuildContext context) => !isOfficialText
      ? builder(context, false)
      : ValueListenableBuilder(
          valueListenable: BooksCache.instance.partialBooks,
          builder: (context, books, _) => builder(
            context,
            _isReader
                ? books.containsReaderBook(id: bookId, title: title)
                : books.contains(id: bookId, title: title),
          ),
        );
}
