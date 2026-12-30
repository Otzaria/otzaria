import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:meta/meta.dart' show visibleForTesting;
import 'package:otzaria/library_update/services/update_error_log.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:seforim_library_updater/seforim_library_updater.dart'
    show PatchDownloadCancelled;

/// כמה בתים נקראים בין שני דיווחי התקדמות מה-isolate.
const int _progressStep = 1024 * 1024;

/// כמה זמן מחכים ליציאת ה-isolate אחרי שנהרג; היציאה עצמה נרשמת ב-[DriveRead].
const Duration _exitWait = Duration(milliseconds: 500);

/// קריאה מהכונן שנרשמת במעקב: הכונן אינו משוחרר עד שהיא מסתיימת באמת, גם
/// כשהקורא ויתר עליה בביטול או בתקיעה.
typedef DriveRead = Future<T> Function<T>(Future<T> Function() read);

/// קריאה בלי מעקב, לשימוש כשאין מוניטור.
Future<T> untrackedDriveRead<T>(Future<T> Function() read) => read();

/// נקודת הכניסה של ה-isolate: שולח התקדמות (`int`), ולבסוף את ה-SHA-256.
typedef SemanticFileHasher = Future<void> Function((SendPort, String));

/// גודל וזמן שינוי של קובץ שאומת, לזיהוי שינוי אחריו.
typedef SemanticFileStamp = ({int size, DateTime modified});

/// `stat` של קובץ בכונן שחוזר בביטול או אחרי [stallTimeout], כדי שכונן תקוע
/// לא יתלה את העבודה. ה-`stat` עצמו ממשיך להיות רשום ב-[read].
Future<FileStat> semanticDriveStat(
  String path, {
  required SemanticCancelHandle cancel,
  Duration stallTimeout = const Duration(minutes: 2),
  DriveRead read = untrackedDriveRead,
  @visibleForTesting Future<FileStat> Function(String path)? stat,
}) {
  final statOf = stat ?? (path) => File(path).stat();
  if (cancel.isCancelled) throw const PatchDownloadCancelled();
  return boundedDriveRead(
    read(() => statOf(path)),
    cancel,
    stallTimeout,
    'stat: $path',
  );
}

/// האם [path] עדיין בגודל ובזמן השינוי של [stamp].
Future<bool> semanticFileUnchanged(
  String path,
  SemanticFileStamp stamp, {
  required SemanticCancelHandle cancel,
  Duration stallTimeout = const Duration(minutes: 2),
  DriveRead read = untrackedDriveRead,
}) async {
  final now = await semanticDriveStat(
    path,
    cancel: cancel,
    stallTimeout: stallTimeout,
    read: read,
  );
  return now.type == FileSystemEntityType.file &&
      now.size == stamp.size &&
      now.modified == stamp.modified;
}

/// חותמת הקובץ [path] כשגודלו ו-SHA-256 שלו תואמים, ו-`null` כשלא. זורק
/// [PatchDownloadCancelled], [FileSystemException] או [TimeoutException].
Future<SemanticFileStamp?> semanticFileMatches(
  String path, {
  required int size,
  required String sha256,
  required SemanticCancelHandle cancel,
  Duration stallTimeout = const Duration(minutes: 2),
  DriveRead read = untrackedDriveRead,
  void Function(int bytes)? onProgress,
  @visibleForTesting SemanticFileHasher? hasher,
  @visibleForTesting Future<FileStat> Function(String path)? stat,
}) async {
  Future<FileStat> statNow() => semanticDriveStat(
    path,
    cancel: cancel,
    stallTimeout: stallTimeout,
    read: read,
    stat: stat,
  );

  final before = await statNow();
  if (before.type != FileSystemEntityType.file || before.size != size) {
    return null;
  }
  final digest = await _hashInIsolate(
    path,
    cancel,
    stallTimeout,
    hasher,
    read,
    onProgress,
  );
  if (cancel.isCancelled) throw const PatchDownloadCancelled();
  final after = await statNow();
  final matches =
      digest == sha256.toLowerCase() &&
      after.size == before.size &&
      after.modified == before.modified;
  return matches ? (size: after.size, modified: after.modified) : null;
}

/// ממתין ל-[pending] אבל חוזר בביטול או אחרי [stall] ([what] בהודעה); הקריאה
/// עצמה ממשיכה.
Future<T> boundedDriveRead<T>(
  Future<T> pending,
  SemanticCancelHandle cancel,
  Duration stall,
  String what,
) {
  final result = Completer<T>();
  final timer = Timer(stall, () {
    if (result.isCompleted) return;
    result.completeError(TimeoutException('stalled: $what', stall));
  });
  final unregister = cancel.onCancel(() {
    if (result.isCompleted) return;
    result.completeError(const PatchDownloadCancelled());
  });
  pending.then(
    (value) {
      if (!result.isCompleted) result.complete(value);
    },
    onError: (Object error, StackTrace stackTrace) {
      if (!result.isCompleted) result.completeError(error, stackTrace);
    },
  );
  return result.future.whenComplete(() {
    timer.cancel();
    unregister();
  });
}

Future<String> _hashInIsolate(
  String path,
  SemanticCancelHandle cancel,
  Duration stallTimeout,
  SemanticFileHasher? hasher,
  DriveRead read,
  void Function(int bytes)? onProgress,
) async {
  final port = ReceivePort();
  final exited = Completer<void>();
  final Isolate isolate;
  try {
    isolate = await Isolate.spawn(
      hasher ?? _hashFile,
      (port.sendPort, path),
      onExit: port.sendPort,
    );
  } catch (error, stackTrace) {
    port.close();
    // כשל פנימי בהרצה אינו פגם בכונן.
    Error.throwWithStackTrace(
      SemanticFailure(SemanticFailureKind.internal, 'hash worker: $error'),
      stackTrace,
    );
  }
  unawaited(read(() => exited.future));
  final result = Completer<String>();
  Timer? stall;
  SendPort? stop;
  void armStall() {
    stall?.cancel();
    stall = Timer(stallTimeout, () {
      if (result.isCompleted) return;
      result.completeError(
        TimeoutException('hashing stalled: $path', stallTimeout),
      );
    });
  }

  armStall();
  port.listen((Object? message) {
    if (message == null) {
      port.close();
      exited.complete();
      if (!result.isCompleted) {
        result.completeError(
          const SemanticFailure(
            SemanticFailureKind.internal,
            'hash worker exited without a result',
          ),
        );
      }
      return;
    }
    if (message is SendPort) {
      stop = message;
      if (result.isCompleted) stop?.send(null);
      return;
    }
    if (result.isCompleted) return;
    switch (message) {
      case final int bytes:
        armStall();
        onProgress?.call(bytes);
      case final String hex:
        result.complete(hex);
      case [final String reason, final String? failedPath]:
        result.completeError(FileSystemException(reason, failedPath));
    }
  });
  final unregister = cancel.onCancel(() {
    if (result.isCompleted) return;
    result.completeError(const PatchDownloadCancelled());
  });
  try {
    return await result.future;
  } finally {
    unregister();
    stall?.cancel();
    if (hasher != null) {
      isolate.kill(priority: Isolate.immediate);
    } else {
      // ה-worker יסגור את הקובץ אחרי שהקריאה הפתוחה תחזור.
      stop?.send(null);
    }
    await exited.future.timeout(
      _exitWait,
      onTimeout: () {
        logUpdateIssue('Mirror companions: hash worker', 'no exit: $path');
        return null;
      },
    );
  }
}

Future<void> _hashFile((SendPort, String) args) async {
  final (port, path) = args;
  var cancelled = false;
  final commands = ReceivePort()..listen((_) => cancelled = true);
  port.send(commands.sendPort);
  try {
    final digest = _DigestSink();
    final input = sha256.startChunkedConversion(digest);
    var read = 0;
    var reported = 0;
    await for (final chunk in File(path).openRead()) {
      if (cancelled) return;
      input.add(chunk);
      read += chunk.length;
      if (read - reported >= _progressStep) {
        reported = read;
        port.send(read);
      }
    }
    input.close();
    port.send(digest.value.toString());
  } on FileSystemException catch (error) {
    port.send([error.message, error.path]);
  } catch (error) {
    port.send([error.toString(), path]);
  } finally {
    commands.close();
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
