import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';

import 'package:otzaria/data/sqlite/sqlite3_api_io.dart';

import 'personal_notes_search_cancellation.dart';
import 'personal_notes_sql_read.dart';

/// ה-worker מחזיק את החיבור; ה-UI שואל את המצביע רק ל-sqlite3_interrupt,
/// שמותר לקרוא מ-thread אחר. אישור לפני סגירה מונע שימוש במצביע ששוחרר.
Future<T> readPersonalNotesInWorker<T>(
  String path,
  PersonalNotesSqlRead<T> read,
  PersonalNotesSearchCancellation cancellation,
) async {
  cancellation.throwIfCancelled();
  final messages = ReceivePort();
  SendPort? control;
  Database? borrowed;
  void cancel() {
    borrowed?.interrupt();
    control?.send('cancel');
  }

  final subscription = messages.listen((dynamic message) {
    final values = message as List;
    if (values.first == 'opened') {
      control = values[2] as SendPort;
      borrowed = sqlite3.fromPointer(
        Pointer.fromAddress(values[1] as int),
        borrowed: true,
      );
      cancellation.addListener(cancel);
      control!.send(cancellation.isCancelled ? 'cancel' : 'start');
    } else if (values.first == 'closing') {
      cancellation.removeListener(cancel);
      borrowed?.close();
      borrowed = null;
      control!.send('release');
    }
  });
  try {
    return await _spawnRead(_ReadJob(path, read, messages.sendPort));
  } finally {
    cancellation.removeListener(cancel);
    borrowed?.close();
    control?.send('release');
    await subscription.cancel();
    messages.close();
  }
}

class _ReadJob<T> {
  const _ReadJob(this.path, this.read, this.messages);

  final String path;
  final PersonalNotesSqlRead<T> read;
  final SendPort messages;
}

// פונקציה נפרדת כדי ש-Isolate.run לא ילכוד את חיבור ה-UI או את ה-token.
Future<T> _spawnRead<T>(_ReadJob<T> job) =>
    Isolate.run(() => _runRead(job), debugName: 'PersonalNotesSearch');

Future<T> _runRead<T>(_ReadJob<T> job) async {
  final control = ReceivePort();
  final start = Completer<void>();
  final release = Completer<void>();
  var cancelled = false;
  final subscription = control.listen((dynamic command) {
    if (command == 'cancel') cancelled = true;
    if ((command == 'start' || command == 'cancel') && !start.isCompleted) {
      start.complete();
    }
    if (command == 'release' && !release.isCompleted) release.complete();
  });
  Database? db;
  var published = false;
  Future<void> checkpoint() async {
    // מאפשר לקבל ביטול גם בין שני משפטי SQL, כש-interrupt לבדו הוא no-op.
    await Future<void>.delayed(Duration.zero);
    if (cancelled) throw const PersonalNotesSearchCancelled();
  }

  try {
    db = sqlite3.open(job.path, mode: OpenMode.readOnly, mutex: true);
    db.execute('PRAGMA query_only=ON');
    db.execute('PRAGMA busy_timeout=1000');
    job.messages.send(['opened', db.handle.address, control.sendPort]);
    published = true;
    await start.future;
    await checkpoint();
    final result = await job.read.run(db, checkpoint);
    await checkpoint();
    return result;
  } on SqliteException catch (error) {
    if (error.resultCode == SqlError.SQLITE_INTERRUPT) {
      throw const PersonalNotesSearchCancelled();
    }
    rethrow;
  } finally {
    if (published) {
      job.messages.send(['closing']);
      await release.future;
    }
    db?.close();
    await subscription.cancel();
    control.close();
  }
}
