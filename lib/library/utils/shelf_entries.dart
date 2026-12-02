import 'dart:collection';

import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/utils/search_catalogue_order_helper.dart';

/// פריט אחד במדף: תיקייה או ספר.
sealed class ShelfEntry {
  const ShelfEntry();
}

/// תת-תיקייה של המדף.
final class ShelfFolder extends ShelfEntry {
  const ShelfFolder(this.category);

  final Category category;
}

/// ספר שנמצא ישירות במדף.
final class ShelfBook extends ShelfEntry {
  const ShelfBook(this.book);

  final Book book;
}

/// מסדרת את תתי-התיקיות והספרים של [parent] ברשימה אחת, לפי הסדר שנקבע להם
/// בספרייה ([Category.order] ו-[Book.order] הם סולם אחד).
///
/// בלי סדר משותף, כל התיקיות הוצגו לפני כל הספרים, וספר היסוד של המדף ירד
/// אחרי תיקיות שבאות אחריו: ב"אלשיך" הוצגו נביאים וכתובים לפני "תורת משה".
///
/// ערך שלילי הוא "בסוף" ([SearchCatalogueOrderHelper.normalizeOrder]), ובכך
/// תיקיית "מפרשים" נשארת אחרי הספר שהיא מפרשת. בשוויון ספר קודם לתיקייה,
/// כמו בסדר הקטלוגי ובעץ הניווט, שבהם ספרי הקטגוריה קודמים לתתי-הקטגוריות.
///
/// הרשימות ב-[subCategories] וב-[books] צריכות להגיע ממוינות כל אחת לפי הסדר
/// שלה, והפונקציה ממזגת ביניהן ואינה משנה את הסדר הפנימי בכל רשימה.
/// בשורש הספרייה ([Library]) אין ספרים לצד תיקיות, והסדר נשאר כפי שהיה.
///
/// הרשימה שמוחזרת נבנית לפי דרישה: מקום כל תיקייה נקבע בחיפוש בינארי בין
/// הספרים, וכל פריט נוצר רק כשניגשים אליו. כך תיקייה עם אלפי ספרים אינה
/// נקראת כולה כדי להציג את השורות הגלויות (#4766).
List<ShelfEntry> orderShelfEntries({
  required Category parent,
  required List<Category> subCategories,
  required List<Book> books,
}) {
  final positions = List<int>.generate(subCategories.length, (folderIndex) {
    if (parent is Library) return folderIndex;
    final folderRank = SearchCatalogueOrderHelper.normalizeOrder(
      subCategories[folderIndex].order,
    );
    // מספר הספרים שקודמים לתיקייה, כולל אלה ששווים לה בסדר.
    var low = 0;
    var high = books.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      final bookRank = SearchCatalogueOrderHelper.normalizeOrder(
        books[middle].order,
      );
      if (bookRank <= folderRank) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low + folderIndex;
  }, growable: false);
  return _ShelfEntryView(subCategories, books, positions);
}

/// תצוגה עצלה של תיקיות וספרים כרשימה אחת: [_folderPositions] הוא המקום
/// של כל תיקייה ברשימה המשולבת, בסדר עולה.
final class _ShelfEntryView extends ListBase<ShelfEntry> {
  _ShelfEntryView(this._folders, this._books, this._folderPositions);

  final List<Category> _folders;
  final List<Book> _books;
  final List<int> _folderPositions;

  @override
  int get length => _folders.length + _books.length;

  @override
  set length(int newLength) =>
      throw UnsupportedError('רשימת פריטי המדף אינה ניתנת לשינוי');

  @override
  ShelfEntry operator [](int index) {
    RangeError.checkValidIndex(index, this);
    // מספר התיקיות שמקומן לפני [index], ואם אחת מהן במקום הזה, זו היא.
    var low = 0;
    var high = _folderPositions.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (_folderPositions[middle] < index) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    if (low < _folderPositions.length && _folderPositions[low] == index) {
      return ShelfFolder(_folders[low]);
    }
    return ShelfBook(_books[index - low]);
  }

  @override
  void operator []=(int index, ShelfEntry value) =>
      throw UnsupportedError('רשימת פריטי המדף אינה ניתנת לשינוי');
}
