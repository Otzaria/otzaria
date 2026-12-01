import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';

import 'package:sqlite3/sqlite3.dart';

export 'package:sqlite3/sqlite3.dart';

/// פותח חיבור ב-isolate ומעביר בעלות לקורא. החיבור לא יכול לכלול callbacks של Dart.
Future<Database> openSqliteInBackground(
  FutureOr<Database> Function() open,
) async {
  final address = await Isolate.run(() async {
    final db = await open();
    final address = db.leak().address;
    db.close();
    return address;
  }, debugName: 'SqliteOpen');
  return sqlite3.fromPointer(Pointer.fromAddress(address));
}

extension DatabaseCloseInIsolate on Database {
  /// סגירת הקובץ (CloseHandle) נתקעת לשניות בכונן איטי או תחת סורק, ולכן
  /// החיבור עובר ל-isolate ונסגר שם.
  /// החיבור לא יכול לכלול callbacks של Dart. [beforeClose] רץ ב-isolate המקבל.
  Future<void> closeInIsolate({void Function(Database)? beforeClose}) async {
    final ready = ReceivePort();
    try {
      final closing = _startCloseWorker(ready.sendPort, beforeClose);
      final worker = await Future.any([
        ready.first.then((message) => message as SendPort),
        closing.then<SendPort>((_) => throw StateError('Missing close worker')),
      ]);
      // מעבירים בעלות רק אחרי שעובד הרקע מוכן לקבל את החיבור.
      int? address;
      try {
        address = leak().address;
        close();
      } finally {
        worker.send(address);
      }
      await closing;
    } finally {
      ready.close();
    }
  }

  static Future<void> _startCloseWorker(
    SendPort ready,
    void Function(Database)? beforeClose,
  ) => Isolate.run(() async {
    final request = ReceivePort();
    ready.send(request.sendPort);
    final address = await request.first as int?;
    if (address == null) return;
    final db = sqlite3.fromPointer(Pointer.fromAddress(address));
    try {
      beforeClose?.call(db);
    } finally {
      db.close();
    }
  }, debugName: 'SqliteClose');
}
