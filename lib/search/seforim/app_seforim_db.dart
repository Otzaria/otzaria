// The seforim backend's seforim.db access on the app's own connection
// (SqliteDataProvider); see app_sql_connection.dart for the shared pieces.
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria_search/seforim_db.dart';

import 'app_sql_connection.dart';

export 'app_sql_connection.dart';

/// The data source for searches on this isolate: the app's OWN seforim.db
/// connection (SqliteDataProvider), never a second one. The library must be
/// closed before the app closes that connection (SeforimBackend hooks the
/// provider's close / reopen).
Future<SeforimSqlDb> openAppSeforimDataSource() async {
  // never (re)opens seforim.db itself: the app opens it (and keeps it
  // closed during an external write; then this fails and a later search
  // retries)
  if (SqliteDataProvider.instance.repository == null &&
      !SqliteDataProvider.instance.libraryReplacing) {
    await SqliteDataProvider.instance.initialize();
  }
  final myDb = SqliteDataProvider.instance.repository?.database;
  if (myDb == null) throw StateError('seforim.db is not open');
  final db = await myDb.database;
  return SeforimSqlDb(myDb.path, (_) => AppSqlConnection(db, owned: false));
}
