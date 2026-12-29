import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;

import '../services/library_db_locks.dart' show describeSqliteError;

/// כונן הספרייה אינו יכול להחזיק את המסד המחולץ בהורדה מלאה.
class LibraryUpdateFileSizeLimitException implements Exception {
  final String message;
  const LibraryUpdateFileSizeLimitException(this.message);

  @override
  String toString() => message;
}

/// אין מספיק מקום לעדכון הספרייה (הורדה מלאה או צעד דלתא).
class LibraryUpdateDiskSpaceException implements Exception {
  final String message;
  const LibraryUpdateDiskSpaceException(this.message);

  @override
  String toString() => message;
}

/// SQLite דיווח SQLITE_FULL בהחלה על כרך מוגבל בגודל קובץ.
class LibraryUpdateFat32SpaceException extends LibraryUpdateDiskSpaceException {
  final sqlite3.SqliteException cause;

  const LibraryUpdateFat32SpaceException(this.cause)
    : super(LibraryMessages.updateFat32SpaceError);

  @override
  String toString() => '$message (${describeSqliteError(cause)})';
}

/// הרשאות הספרייה אינן מאפשרות את העדכון.
class LibraryUpdateReadOnlyException implements Exception {
  final String dir;
  const LibraryUpdateReadOnlyException(this.dir);

  @override
  String toString() =>
      'אין לתוכנה הרשאת כתיבה לתיקיית הספרייה, ולכן אי אפשר לעדכן אותה.'
      '\n\nהתיקייה: $dir\n\nהעבר את הספרייה למיקום שניתן לכתוב אליו, '
      'או בטל את סימון "קריאה בלבד" של התיקייה ושל קובצי הספרייה.';
}

/// מסד הספרייה נעול על ידי חיבור אחר, והצעד לא נכתב אליו. קובץ ה-patch שהורד
/// נשמר לניסיון הבא.
class LibraryUpdateDatabaseBusyException implements Exception {
  /// `write-lock` — לא הושגה נעילת כתיבה לפני ההחלה; `apply` — נכשלה בתוכה.
  final String stage;
  final int? primaryCode;
  final int? extendedCode;

  /// החריגה המקורית של SQLite.
  final Object? cause;

  const LibraryUpdateDatabaseBusyException({
    required this.stage,
    this.primaryCode,
    this.extendedCode,
    this.cause,
  });

  @override
  String toString() =>
      'LibraryUpdateDatabaseBusyException(stage: $stage, '
      'code: $primaryCode/$extendedCode, cause: $cause)';
}
