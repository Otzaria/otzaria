import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/models/books.dart';

/// מחזיר תיאור מיקום בלי שם הספר, או ברירת מחדל לפי סוג הספר והמיקום.
/// [reference] מספק תיאור מעודכן לתצוגה בלבד.
String bookmarkLocationSubtitle(Bookmark item, {String? reference}) {
  if (item.followsLastPosition) return 'במיקום האחרון';
  final ref = reference ?? item.ref;
  final bookTitle = item.book.title;

  String location;
  if (ref == bookTitle) {
    location = '';
  } else if (ref.startsWith('$bookTitle, ')) {
    location = ref.substring('$bookTitle, '.length);
  } else if (ref.startsWith('$bookTitle ')) {
    location = ref.substring('$bookTitle '.length);
  } else {
    location = ref;
  }

  if (location.isEmpty) {
    if (item.index == 0) return 'תחילת הספר';
    if (item.book is PdfBook) return 'עמוד ${item.index}';
    return 'פסקה ${item.index}';
  }
  return location;
}
