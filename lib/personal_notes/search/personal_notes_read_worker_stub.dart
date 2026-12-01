import 'personal_notes_search_cancellation.dart';
import 'personal_notes_sql_read.dart';

Future<T> readPersonalNotesInWorker<T>(
  String path,
  PersonalNotesSqlRead<T> read,
  PersonalNotesSearchCancellation cancellation,
) => Future.error(UnsupportedError('SQLite נייטיבי אינו זמין בפלטפורמה זו'));
