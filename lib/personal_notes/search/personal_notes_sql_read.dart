import 'package:otzaria/data/sqlite/sqlite3_api.dart';

/// משימה בעלת נתונים בלבד; אין ללכוד בה חיבור DB, token או אובייקט UI.
abstract interface class PersonalNotesSqlRead<T> {
  Future<T> run(Database db, Future<void> Function() checkpoint);
}
