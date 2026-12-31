import 'package:otzaria/data/cache/books_cache.dart';

/// ממלא את [BooksCache] בספרים חלקיים, לפי מזהה וכותרת.
void seedPartialBooks(Map<int, String> books) =>
    BooksCache.instance.setBooksForTesting([
      for (final MapEntry(key: id, value: title) in books.entries)
        BookCacheEntry(
          id: id,
          title: title,
          filePath: null,
          fileType: 'txt',
          categoryId: 1,
          orderIndex: 1,
          isPartial: true,
        ),
    ]);
