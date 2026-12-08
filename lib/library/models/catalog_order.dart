import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/migration/models/category.dart' as db_models;
import 'package:otzaria/models/books.dart';

/// כלל ההשוואה היחיד לסדר הקטלוג של ספרים וקטגוריות אחיות.
///
/// במסד כמעט כל הספרים במדף נושאים אותו `orderIndex` (999), ולכן הסדר נקבע
/// בפועל לפי שובר השוויון. `List.sort` של Dart אינו יציב ברשימות גדולות, ולכן
/// כל שוויון חייב להיפתר עד הסוף: דירוג, אחריו כותרת (השוואה בינארית), ובשוויון
/// גם בכותרת — מזהה (כך שעותקים באותו שם לא מתחלפים בין ריצות).
const double _kDefaultCatalogOrder = 999;

/// מסכתות PDF ללא ספר טקסט תואם והמסכת שאחריה הן מוצגות.
const talmudBavliPdfSederPlacement = {
  'שקלים': (seder: 'סדר מועד', after: 'פסחים'),
  'עדיות': (seder: 'סדר נזיקין', after: 'שבועות'),
};

String? _talmudPdfAnchor(Book book) {
  if (book.id != null ||
      book is! PdfBook ||
      !DatabaseConstants.isTalmudBavliPdfExternalLibraryId(
        book.externalLibraryId,
      )) {
    return null;
  }
  final placement = talmudBavliPdfSederPlacement[book.title];
  return placement?.seder == book.category?.title ? placement?.after : null;
}

/// שובר השוויון אחרי הדירוג: כותרת, ואז מזהה.
int compareCatalogTitleThenId(
  String titleA,
  int? idA,
  String titleB,
  int? idB,
) {
  final byTitle = titleA.compareTo(titleB);
  return byTitle != 0 ? byTitle : (idA ?? 0).compareTo(idB ?? 0);
}

/// סדר הקטלוג של ספרים: [Book.order], כותרת, מזהה, ובלי מזהה — נתיב הקובץ.
int compareBooksByCatalog(Book a, Book b) {
  final byOrder = a.order.compareTo(b.order);
  return byOrder != 0 ? byOrder : compareBooksByCatalogTieBreak(a, b);
}

/// כמו [compareBooksByCatalog] כשהדירוג כבר הושווה בידי המשווה הקורא
/// (למשל אחרי נרמול דירוגים שליליים).
int compareBooksByCatalogTieBreak(Book a, Book b) {
  // מסכת PDF שמשתמשת בדירוג של מסכת אחרת נשארת אחריה בכל התצוגות.
  final anchorA = _talmudPdfAnchor(a);
  final anchorB = _talmudPdfAnchor(b);
  final byTitle = (anchorA ?? a.title).compareTo(anchorB ?? b.title);
  if (byTitle != 0) return byTitle;
  if (anchorA == null && anchorB != null) return -1;
  if (anchorA != null && anchorB == null) return 1;
  final byTitleAndId = compareCatalogTitleThenId(a.title, a.id, b.title, b.id);
  return byTitleAndId != 0
      ? byTitleAndId
      : (a.filePath ?? '').compareTo(b.filePath ?? '');
}

/// סדר הקטלוג של שורות ספר גולמיות מהמסד (`orderIndex`, `title`, `id`).
int compareBookRowsByCatalog(Map<String, dynamic> a, Map<String, dynamic> b) {
  final orderA = (a['orderIndex'] as num?)?.toDouble() ?? _kDefaultCatalogOrder;
  final orderB = (b['orderIndex'] as num?)?.toDouble() ?? _kDefaultCatalogOrder;
  final byOrder = orderA.compareTo(orderB);
  if (byOrder != 0) return byOrder;
  return compareCatalogTitleThenId(
    a['title'] as String? ?? '',
    (a['id'] as num?)?.toInt(),
    b['title'] as String? ?? '',
    (b['id'] as num?)?.toInt(),
  );
}

/// סדר הקטלוג של קטגוריות אחיות: [Category.order] ואז כותרת.
int compareCategoriesByCatalog(Category a, Category b) {
  final byOrder = a.order.compareTo(b.order);
  return byOrder != 0 ? byOrder : a.title.compareTo(b.title);
}

/// סדר הקטלוג של שורות קטגוריה מהמסד (`orderIndex`, `title`, `id`).
int compareDbCategoriesByCatalog(db_models.Category a, db_models.Category b) {
  final byOrder = a.orderIndex.compareTo(b.orderIndex);
  return byOrder != 0
      ? byOrder
      : compareCatalogTitleThenId(a.title, a.id, b.title, b.id);
}
