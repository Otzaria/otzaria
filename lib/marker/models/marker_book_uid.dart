import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/personal_notes/utils/personal_notes_book_key.dart';

const String _versionMark = '|version:';

/// המזהה היציב של ספר בסימונים: [BookIdentity.keyOf]. מהדורה חלופית חולקת
/// את ה-id עם הנוסח הראשי, ולכן שם המהדורה הוא חלק מהמזהה — כמו בסימניות.
String markerBookUid(String uid, String? versionTitle) =>
    versionTitle == null ? uid : '$uid$_versionMark$versionTitle';

/// ההפך של [markerBookUid]: מזהה הספר ושם המהדורה.
({String uid, String? version}) splitMarkerBookUid(String markerUid) {
  final split = markerUid.indexOf(_versionMark);
  return split < 0
      ? (uid: markerUid, version: null)
      : (
          uid: markerUid.substring(0, split),
          version: markerUid.substring(split + _versionMark.length),
        );
}

/// סימון שייך לספר אחר באותה כותרת כששני המזהים יציבים ושונים, או כשמקורות
/// הספרים ידועים ושונים; מקור שלא נמסר נגזר מהמזהה ([markerBookSourceOfUid]).
bool markerOtherBook(
  String? markUid,
  String? bookUid, {
  String? markSource,
  String? bookSource,
}) {
  // מזהה מנתיב משתנה כשהספרייה עוברת מקום, ואז הכותרת והמקור מכריעים.
  if (markUid != null &&
      bookUid != null &&
      markUid != bookUid &&
      markerStableUid(markUid) &&
      markerStableUid(bookUid)) {
    return true;
  }
  final mine = markSource ?? markerBookSourceOfUid(markUid);
  final theirs = bookSource ?? markerBookSourceOfUid(bookUid);
  return mine != null && theirs != null && mine != theirs;
}

/// מזהה שאינו נגזר מנתיב הקובץ, ולכן אינו משתנה כשהספרייה עוברת מקום.
bool markerStableUid(String uid) =>
    const ['id:', 'uid:', 'ext:', 'db:', 'doc:'].any(uid.startsWith);

/// מקור ספר שמזוהה במזהה קטלוג חיצוני (מפתח `ext:`), לצד [BookSource.wireKey].
const String markerExternalBookSource = 'ext';

/// מקור הספר בסימונים: [BookSource.wireKey] (רשמי, אישי, מסד מצורף), או
/// [markerExternalBookSource] לספר שמזוהה במזהה חיצוני.
String markerBookSourceOf(Book book) =>
    markerBookSourceOfUid(markerBookUidOf(book)) ?? book.source.wireKey;

/// המקור שמזהה הסימונים [uid] מעיד עליו, או null כשאינו מעיד (מזהה מנתיב).
String? markerBookSourceOfUid(String? uid) {
  if (uid == null) return null;
  final key = splitMarkerBookUid(uid).uid;
  if (key.startsWith('id:')) return BookSource.official.wireKey;
  if (key.startsWith('uid:')) return BookSource.user.wireKey;
  if (key.startsWith('ext:')) return markerExternalBookSource;
  if (BookIdentity.attachedSlugOfKey(key) case final slug?) {
    return BookSource.tryParse('d:$slug')?.wireKey;
  }
  // מזהה מסמך PDF הוא `<מקור>|<נתיב מקודד>`, ובמזהה נייד `doc:` לפניו.
  final parts = (key.startsWith('doc:') ? key.substring(4) : key).split('|');
  return parts.length == 2 ? BookSource.tryParse(parts.first)?.wireKey : null;
}

/// האם [value] הוא ערך מקור תקין של סימון.
bool isMarkerBookSource(String value) =>
    value == markerExternalBookSource || BookSource.tryParse(value) != null;

/// המזהה של [book] בסימונים. ספר PDF מזוהה במזהה המסמך של ההערות האישיות,
/// כדי ששתי מהדורות PDF באותה כותרת (גם כשה-id שאול מספר הטקסט) לא יתערבבו.
String markerBookUidOf(Book book) => book is PdfBook
    ? _pdfUid(book)
    : markerBookUid(
        BookIdentity.keyOf(book),
        book is TextBook ? book.versionTitle : null,
      );

String _pdfUid(PdfBook book) {
  final id = pdfPersonalNoteDocumentId(book);
  // נתיב יחסי לשורש או מזהה קטלוג אינם משתנים כשהספרייה עוברת, ולכן הם
  // יציבים; קובץ מחוץ לספרייה מזוהה בנתיב מוחלט, ואז הכותרת מכריעה.
  final portable =
      id.contains('|v2:') ||
      (book.externalLibraryId ?? '').isNotEmpty ||
      (book.source.isAttached && book.id != null);
  return portable ? 'doc:$id' : id;
}
