import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:path/path.dart' as p;

/// שם התיקייה שבסוף הספרייה לספרי היברובוקס שאין להם מקום בעץ.
const String kHebrewBooksRootTitle = 'ספרי היברובוקס';

/// תגיות קטלוג היברובוקס → קטגוריית-על בספריית אוצריא.
///
/// התגיות של ספר מתארות יחד סיווג אחד, ולכן הכלל הראשון שמתאים מכריע
/// ("אורח חיים|שו"ת" הוא שו"ת). שם מסכת לבדו דו-משמעי ואינו ממופה.
const List<(String, List<String>)> _tagRules = [
  ('תלמוד ירושלמי', ['תלמוד ירושלמי', 'ירושלמי']),
  ('תוספתא', ['תוספתא', 'מהדורת ליברמן']),
  (
    'משנה',
    ['משנה', 'משניות', 'ראשונים על המשנה', 'אחרונים על המשנה', 'אבות'],
  ),
  (
    'תלמוד בבלי',
    [
      'תלמוד בבלי',
      'מסכת',
      'על הש"ס',
      'סוגיות',
      'ראשונים על התלמוד',
      'אחרונים על התלמוד',
    ],
  ),
  (
    'תנ"ך',
    [
      'תנך',
      'תנ"ך',
      'נ"ך',
      'נביאים',
      'כתובים',
      'עה"ת',
      'על התורה',
      'חומש',
      'תורה',
      'בראשית',
      'שמות',
      'ויקרא',
      'במדבר',
      'דברים',
      'חמש מגילות',
      'ראשונים על התנך',
      'אחרונים על התנך',
    ],
  ),
  ('שו"ת', ['שו"ת', 'שות']),
  (
    'הלכה',
    [
      'הלכה',
      'בירורי הלכה',
      'משנה תורה',
      'רמב"ם',
      'רמבם',
      'ריף',
      'יורה דעה',
      'אורח חיים',
      'חושן משפט',
      'אבן העזר',
      'על השו"ע',
      'כשרות',
      'מנהגים',
      'תרי"ג מצוות',
      'כללים',
    ],
  ),
  ('קבלה', ['קבלה', 'זוהר']),
  ('חסידות', ['חסידות', 'חבד', 'ברסלב']),
  ('ספרי מוסר', ['מוסר', 'חיזוק']),
  ('סדר התפילה', ['סידור', 'הגדה של פסח', 'מחזור', 'תפילות', 'פיוטים']),
  ('מדרש', ['מדרש', 'אגדה']),
  ('מחשבת ישראל', ['דרשות', 'השקפה', 'אמונה', 'מחשבה']),
];

final _normalizedTagRules = [
  for (final (category, tags) in _tagRules)
    (category, tags.map(_titleKey).toSet()),
];

final _quotes = RegExp('''['"״׳’”“`]''');

String _titleKey(String title) => title.replaceAll(_quotes, '').trim();

/// קטגוריית-העל לפי תגיות הקטלוג ([Book.topics], מופרדות בפסיק), או null.
String? hebrewBooksTopCategoryForTags(String? topics) {
  if (topics == null || topics.trim().isEmpty) return null;
  final tags = {
    for (final tag in topics.split(','))
      if (tag.trim().isNotEmpty) _titleKey(tag),
  };
  for (final (category, ruleTags) in _normalizedTagRules) {
    if (tags.any(ruleTags.contains)) return category;
  }
  return null;
}

/// עותק של [library] שבו ספרי היברובוקס המקומיים ממוזגים לעץ, כמו ספרים
/// אישיים במצב "ממוזג". העץ המקורי משותף לאינדוקס ולחיפוש ספר נלווה, ולכן
/// אינו משתנה.
///
/// ספר ממופה לספר אוצריא ([otzariaIdsByHebrewBookId]) נכנס לתיקייה של
/// ספר זה; אחרת לקטגוריית-העל לפי תגיותיו; ואם אין — ל-[kHebrewBooksRootTitle].
Library mergeHebrewBooksIntoLibrary(
  Library library,
  List<PdfBook> books,
  Map<int, List<int>> otzariaIdsByHebrewBookId,
) {
  if (books.isEmpty) return library;

  final officialCategoryById = <int, Category>{};
  final officialTextCategoryById = <int, Category>{};
  final ids = <int>{};
  final paths = <String>{};
  String filePath(FileBook book) => p.canonicalize(book.path);

  void indexBooks(Category category) {
    for (final book in category.books) {
      if (book is PdfBook) paths.add(filePath(book));
      final id = book.id;
      if (id == null) continue;
      if (book.externalLibraryId?.startsWith('hb:') ?? false) ids.add(id);
      if (!book.isOfficialLibraryBook) continue;
      officialCategoryById.putIfAbsent(id, () => category);
      // גרסת PDF מצורפת עשויה לשאול את מזהה ספר הטקסט שלה.
      if (book is! PdfBook) {
        officialTextCategoryById.putIfAbsent(id, () => category);
      }
    }
  }

  Category copyOf(Category category, Category parent) {
    final copy = Category(
      title: category.title,
      pathSegment: category.pathSegment,
      description: category.description,
      shortDescription: category.shortDescription,
      order: category.order,
      subCategories: [],
      books: [...category.books],
      parent: parent,
      isOfficial: category.isOfficial,
    );
    indexBooks(copy);
    for (final sub in category.subCategories) {
      copy.subCategories.add(copyOf(sub, copy));
    }
    return copy;
  }

  final merged = Library(categories: [])
    ..books.addAll(library.books)
    ..offTreeBooks = library.offTreeBooks;
  indexBooks(merged);
  final topByKey = <String, Category>{};
  for (final category in library.subCategories) {
    final copy = copyOf(category, merged);
    merged.subCategories.add(copy);
    final key = _titleKey(copy.title);
    if (copy.isOfficial || !topByKey.containsKey(key)) topByKey[key] = copy;
  }

  Category? root;
  Category rootCategory() => root ??= () {
    final created = Category(
      title: kHebrewBooksRootTitle,
      pathSegment:
          merged.subCategories.any(
            (part) => (part.pathSegment ?? part.title) == kHebrewBooksRootTitle,
          )
          ? '@hebrewbooks'
          : null,
      description: '',
      shortDescription: '',
      order: 1000,
      subCategories: [],
      books: [],
      parent: merged,
    );
    merged.subCategories.add(created);
    return created;
  }();

  for (final book in books) {
    final id = book.id;
    final path = filePath(book);
    if (ids.contains(id) || paths.contains(path)) continue;
    if (id != null) ids.add(id);
    paths.add(path);
    Category? target;
    for (final otzariaId in otzariaIdsByHebrewBookId[id] ?? const <int>[]) {
      target =
          officialTextCategoryById[otzariaId] ??
          officialCategoryById[otzariaId];
      if (target != null) break;
    }
    if (target == null) {
      final tagCategory = hebrewBooksTopCategoryForTags(book.topics);
      if (tagCategory != null) target = topByKey[_titleKey(tagCategory)];
    }
    final category = target ?? rootCategory();
    category.books.add(_withShelfPath(book, category.path));
  }
  return merged;
}

// עותק מקומי לתצוגת הספרייה. category נשאר המקור של הספר כדי שהקוראים
// ימשיכו לפתור ספרים נלווים דרך הקטלוג הרגיל.
PdfBook _withShelfPath(PdfBook book, String shelfPath) => PdfBook(
  id: book.id,
  title: book.title,
  category: book.category,
  path: book.path,
  topics: book.topics,
  author: book.author,
  authorNames: book.authors,
  heCategories: book.heCategories,
  heEra: book.heEra,
  compDateStringHe: book.compDateStringHe,
  compPlaceStringHe: book.compPlaceStringHe,
  pubDateStringHe: book.pubDateStringHe,
  pubPlaceStringHe: book.pubPlaceStringHe,
  heShortDesc: book.heShortDesc,
  heDesc: book.heDesc,
  pubDate: book.pubDate,
  pubPlace: book.pubPlace,
  filePath: book.filePath,
  categoryPath: shelfPath,
  categoryId: book.categoryId,
  fileType: book.fileType,
  order: book.order,
  source: book.source,
  externalLibraryId: book.externalLibraryId,
);
