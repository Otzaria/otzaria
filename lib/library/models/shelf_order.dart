import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';

/// יחסי מפרש ← ספר יסוד מהטבלה `book_base_text` של הספרייה הרשמית (#6232).
class BookBaseTexts {
  BookBaseTexts(Map<int, Set<int>> basesOf) : _basesOf = basesOf;

  static final empty = BookBaseTexts(const {});

  factory BookBaseTexts.fromRows(Iterable<Map<String, dynamic>> rows) {
    final basesOf = <int, Set<int>>{};
    for (final row in rows) {
      if ((row['bookId'], row['baseBookId']) case (
        final int book,
        final int base,
      )) {
        (basesOf[book] ??= {}).add(base);
      }
    }
    return BookBaseTexts(basesOf);
  }

  final Map<int, Set<int>> _basesOf;
  final Map<int, Set<int>> _ancestors = {};

  bool get isEmpty => _basesOf.isEmpty;

  /// ספרי היסוד של [bookId], גם דרך מפרש על מפרש (גור אריה ← רש"י ← תורה).
  Set<int> basesOf(int bookId) {
    final cached = _ancestors[bookId];
    if (cached != null) return cached;
    final result = <int>{};
    final pending = [...?_basesOf[bookId]];
    while (pending.isNotEmpty) {
      final base = pending.removeLast();
      if (base != bookId && result.add(base)) {
        pending.addAll(_basesOf[base] ?? const <int>{});
      }
    }
    return _ancestors[bookId] = result;
  }
}

/// מזהה ספר בספרייה הרשמית; ספר אישי או ממסד מצורף אינו שותף ביחסים.
int? _officialId(Book book) => book.isOfficialLibraryBook ? book.id : null;

/// ספרי היסוד שמוצגים מיד לפני כל תיקיית מפרשים ב-[subCategories].
///
/// תיקייה היא "תיקיית המפרשים" של ספרי המדף כשיותר ממחצית הספרים הרשמיים
/// שבה (כולל תתי-תיקיות) מצהירים ב-`book_base_text` על ספר מ-[books] כספר
/// יסוד, ישירות או דרך מפרש על מפרש. ספרי היסוד שלה הם ספרי המדף שעליהם
/// הם מצהירים, בסדר של [books]. תיקייה אחרת (תקופה כמו "קדומים", או
/// תיקייה בלי יחסים) לא משנה דבר, וספר מופיע רק לפני התיקייה הראשונה שלו.
Map<Category, List<Book>> commentaryFolderBases(
  List<Category> subCategories,
  List<Book> books,
  BookBaseTexts relations,
) {
  if (relations.isEmpty || subCategories.isEmpty) return const {};
  final shelfIds = {
    for (final book in books)
      if (_officialId(book) case final int id) id,
  };
  if (shelfIds.isEmpty) return const {};
  final result = <Category, List<Book>>{};
  final placed = <int>{};
  for (final sub in subCategories) {
    var official = 0;
    var commentaries = 0;
    final bases = <int>{};
    for (final book in sub.getAllBooks()) {
      final id = _officialId(book);
      if (id == null) continue;
      official++;
      final shelfBases = relations.basesOf(id).intersection(shelfIds);
      if (shelfBases.isEmpty) continue;
      commentaries++;
      bases.addAll(shelfBases);
    }
    if (commentaries * 2 <= official) continue;
    final leading = [
      for (final book in books)
        if (_officialId(book) case final int id
            when bases.contains(id) && placed.add(id))
          book,
    ];
    if (leading.isNotEmpty) result[sub] = leading;
  }
  return result;
}

/// סדר המדף: תיקיות ואחריהן ספרים, וספרי יסוד מיד לפני תיקיית המפרשים
/// שלהם ([commentaryFolderBases]). כל פריט הוא [Category] או [Book].
List<Object> shelfEntries(
  List<Category> subCategories,
  List<Book> books,
  Map<Category, List<Book>> bases,
) {
  if (bases.isEmpty) return [...subCategories, ...books];
  final leading = {for (final list in bases.values) ...list};
  return [
    for (final sub in subCategories) ...[...?bases[sub], sub],
    for (final book in books)
      if (!leading.contains(book)) book,
  ];
}

/// טוען את `book_base_text` פעם אחת לכל מסד, רק כשמדף צריך אותו.
class BookBaseTextsRepository {
  static final instance = BookBaseTextsRepository();

  Object? _source;
  Future<BookBaseTexts>? _loading;

  Future<BookBaseTexts> load() {
    final repository = SqliteDataProvider.instance.repository;
    if (repository == null) return Future.value(BookBaseTexts.empty);
    if (identical(repository, _source) && _loading != null) return _loading!;
    _source = repository;
    return _loading = repository
        .loadBookBaseTexts()
        .then(BookBaseTexts.fromRows)
        .catchError((Object _) {
          if (identical(_source, repository)) _loading = null;
          return BookBaseTexts.empty;
        });
  }
}
