import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library_update/mirror/mirror_read_monitor.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/repository/semantic_drive_files.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart'
    show PatchDownloadCancelled;

/// כונן תקוע: ה-isolate אינו מדווח ואינו מסיים.
Future<void> _stuckHasher((SendPort, String) args) async {
  // ה-isolate נשאר חי, כמו קריאה חוסמת בכונן שנתקע.
  await ReceivePort().first;
}

/// כתיבה חוסמת אחת ל-FIFO דרך libc. המשאבים בבעלות הבדיקה, משום
/// שהריגה מיידית של ה-isolate אינה מבטיחה הרצת finally בתוכו.
Future<void> _blockingHasher((SendPort, String) args) async {
  final parts = p.basenameWithoutExtension(args.$2).split('-');
  final fd = int.parse(parts[1]);
  final buffer = Pointer<Uint8>.fromAddress(int.parse(parts[2]));
  final write = DynamicLibrary.process()
      .lookupFunction<
        IntPtr Function(Int32, Pointer<Uint8>, IntPtr),
        int Function(int, Pointer<Uint8>, int)
      >('write');
  write(fd, buffer, _gateBytes);
}

String _gate(String path) => p.join(p.dirname(path), 'gate');

// הרבה יותר מקיבולת ה-pipe, כך שהכתיבה נחסמת באמצע.
const _gateBytes = 4 * 1024 * 1024;

class _FifoNative {
  final libc = DynamicLibrary.process();
  late final malloc = libc
      .lookupFunction<
        Pointer<Uint8> Function(IntPtr),
        Pointer<Uint8> Function(int)
      >('malloc');
  late final calloc = libc
      .lookupFunction<
        Pointer<Uint8> Function(IntPtr, IntPtr),
        Pointer<Uint8> Function(int, int)
      >('calloc');
  late final free = libc
      .lookupFunction<
        Void Function(Pointer<Uint8>),
        void Function(Pointer<Uint8>)
      >('free');
  late final open = libc
      .lookupFunction<
        Int32 Function(Pointer<Uint8>, Int32),
        int Function(Pointer<Uint8>, int)
      >('open');
  late final close = libc
      .lookupFunction<Int32 Function(Int32), int Function(int)>('close');
  late final read = libc
      .lookupFunction<
        IntPtr Function(Int32, Pointer<Uint8>, IntPtr),
        int Function(int, Pointer<Uint8>, int)
      >('read');

  int openPath(String path, int flags) {
    final bytes = utf8.encode(path);
    final ptr = malloc(bytes.length + 1);
    if (ptr.address == 0) throw StateError('FIFO path allocation failed');
    try {
      ptr.asTypedList(bytes.length + 1)
        ..setAll(0, bytes)
        ..[bytes.length] = 0;
      return open(ptr, flags);
    } finally {
      free(ptr);
    }
  }
}

/// ה-isolate מסתיים בלי לדווח כלום.
Future<void> _silentHasher((SendPort, String) args) async {}

/// איטי אבל חי: מדווח התקדמות כל כמה מאות אלפיות שנייה, ואז את ה-SHA-256.
Future<void> _slowProgressHasher((SendPort, String) args) async {
  final (port, path) = args;
  final digest = sha256.convert(File(path).readAsBytesSync()).toString();
  for (var i = 0; i < 4; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 400));
    port.send(i);
  }
  port.send(digest);
}

/// הקובץ משתנה בזמן החישוב, ואחר כך מדווח את ה-SHA-256 הנכון.
Future<void> _touchingHasher((SendPort, String) args) async {
  final (port, path) = args;
  final file = File(path);
  final digest = sha256.convert(file.readAsBytesSync()).toString();
  file.setLastModifiedSync(DateTime(2001));
  port.send(digest);
}

/// מדווח התקדמות כמה פעמים ואז נתקע.
Future<void> _progressThenStuckHasher((SendPort, String) args) async {
  for (var i = 0; i < 3; i++) {
    args.$1.send(i);
  }
  await ReceivePort().first;
}

void main() {
  late Directory dir;
  final bytes = utf8.encode('segment bytes ' * 100);
  final digest = sha256.convert(bytes).toString();

  setUp(() {
    dir = Directory.systemTemp.createTempSync('semantic_drive_files_');
    File(p.join(dir.path, 'seg.zst')).writeAsBytesSync(bytes);
  });

  tearDown(() => dir.deleteSync(recursive: true));

  String path() => p.join(dir.path, 'seg.zst');

  Future<bool> matches({
    int? size,
    String? sha,
    SemanticCancelHandle? cancel,
    Duration stall = const Duration(minutes: 5),
    SemanticFileHasher? hasher,
    String? at,
  }) async =>
      await semanticFileMatches(
        at ?? path(),
        size: size ?? bytes.length,
        sha256: sha ?? digest,
        cancel: cancel ?? SemanticCancelHandle(),
        stallTimeout: stall,
        hasher: hasher,
      ) !=
      null;

  test('גודל ו-SHA-256 תואמים', () async {
    expect(await matches(), isTrue);
  });

  test('ה-SHA-256 מושווה בלי תלות באותיות גדולות', () async {
    expect(await matches(sha: digest.toUpperCase()), isTrue);
  });

  test('גודל שונה נדחה בלי לקרוא את הקובץ', () async {
    expect(await matches(size: bytes.length + 1), isFalse);
  });

  test('תוכן שונה באותו גודל נדחה', () async {
    File(path()).writeAsBytesSync(List.filled(bytes.length, 7));

    expect(await matches(), isFalse);
  });

  test('קובץ שחסר או תיקייה אינם תואמים', () async {
    expect(await matches(at: p.join(dir.path, 'missing')), isFalse);
    expect(await matches(at: dir.path, size: 0), isFalse);
  });

  test('ביטול לפני ההתחלה נזרק כביטול', () async {
    await expectLater(
      matches(cancel: SemanticCancelHandle()..cancel()),
      throwsA(isA<PatchDownloadCancelled>()),
    );
  });

  test('ביטול באמצע החישוב נקטע ואינו אימות', () async {
    final cancel = SemanticCancelHandle();
    final result = matches(cancel: cancel, hasher: _stuckHasher);

    cancel.cancel();

    await expectLater(result, throwsA(isA<PatchDownloadCancelled>()));
  });

  test('כונן תקוע: נקטע אחרי זמן בלי התקדמות', () async {
    await expectLater(
      matches(stall: const Duration(milliseconds: 50), hasher: _stuckHasher),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('דיווח התקדמות אינו מציל כונן שנתקע אחריו', () async {
    await expectLater(
      matches(
        stall: const Duration(milliseconds: 50),
        hasher: _progressThenStuckHasher,
      ),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('קובץ שהשתנה בזמן החישוב אינו תואם גם כש-SHA-256 נכון', () async {
    expect(await matches(hasher: _touchingHasher), isFalse);
  });

  group('כונן תקוע ומעקב אחר קריאות', () {
    test('החותמת שמוחזרת היא הגודל וזמן השינוי של הקובץ שאומת', () async {
      final stamp = await semanticFileMatches(
        path(),
        size: bytes.length,
        sha256: digest,
        cancel: SemanticCancelHandle(),
      );

      expect(stamp?.size, bytes.length);
      expect(stamp?.modified, File(path()).statSync().modified);
    });

    test('קובץ גדול מדווח התקדמות', () async {
      final big = List<int>.generate(3 * 1024 * 1024, (i) => i % 251);
      File(path()).writeAsBytesSync(big);
      final reported = <int>[];

      await semanticFileMatches(
        path(),
        size: big.length,
        sha256: sha256.convert(big).toString(),
        cancel: SemanticCancelHandle(),
        onProgress: reported.add,
      );

      expect(reported, isNotEmpty);
      expect(reported.last, lessThanOrEqualTo(big.length));
    });

    test('isolate שמת בלי תוצאה: כשל פנימי ולא כונן לא נקרא', () async {
      await expectLater(
        matches(hasher: _silentHasher),
        throwsA(
          isA<SemanticFailure>().having(
            (f) => f.kind,
            'kind',
            SemanticFailureKind.internal,
          ),
        ),
      );
    });

    test('stat תקוע: נקטע בתקיעה, וממשיך להיות רשום בכונן', () async {
      final monitor = MirrorReadMonitor();
      final hung = Completer<FileStat>();

      await expectLater(
        semanticFileMatches(
          path(),
          size: bytes.length,
          sha256: digest,
          cancel: SemanticCancelHandle(),
          stallTimeout: const Duration(milliseconds: 50),
          read: monitor.track,
          stat: (_) => hung.future,
        ),
        throwsA(isA<TimeoutException>()),
      );
      expect(monitor.pendingSourceReads(), isNotNull);

      hung.complete(File(path()).statSync());
      await monitor.pendingSourceReads();
      expect(monitor.pendingSourceReads(), isNull);
    });

    test('stat תקוע: ביטול מחזיר שליטה', () async {
      final cancel = SemanticCancelHandle();
      final result = semanticFileMatches(
        path(),
        size: bytes.length,
        sha256: digest,
        cancel: cancel,
        stat: (_) => Completer<FileStat>().future,
      );

      cancel.cancel();

      await expectLater(result, throwsA(isA<PatchDownloadCancelled>()));
    });

    test('hash שנקטע נשאר רשום עד שה-isolate יצא', () async {
      final monitor = MirrorReadMonitor();
      final cancel = SemanticCancelHandle();
      final running = Completer<void>();
      final result = semanticFileMatches(
        path(),
        size: bytes.length,
        sha256: digest,
        cancel: cancel,
        read: monitor.track,
        hasher: _progressThenStuckHasher,
        onProgress: (_) {
          if (!running.isCompleted) running.complete();
        },
      );
      await running.future;
      expect(monitor.pendingSourceReads(), isNotNull, reason: 'בזמן החישוב');

      cancel.cancel();
      await expectLater(result, throwsA(isA<PatchDownloadCancelled>()));
      await monitor.pendingSourceReads();

      expect(monitor.pendingSourceReads(), isNull, reason: 'אחרי היציאה');
    });

    test('ביטול אינו משחרר כונן לפני שקריאה חוסמת באמת חזרה', () async {
      expect(Process.runSync('mkfifo', [_gate(path())]).exitCode, 0);
      final native = _FifoNative();
      // פתיחה ללא חסימה מאפשרת לבדיקה להיכשל גם אם ה-worker לא הופעל.
      final nonBlocking = Platform.isMacOS ? 0x4 : 0x800;
      final reader = native.openPath(_gate(path()), nonBlocking);
      expect(reader, greaterThanOrEqualTo(0));
      var writer = -1;
      Pointer<Uint8> buffer = nullptr;
      Pointer<Uint8> scratch = nullptr;
      var safeToRelease = true;
      try {
        writer = native.openPath(_gate(path()), 1);
        if (writer < 0) throw StateError('FIFO writer open failed');
        buffer = native.calloc(_gateBytes, 1);
        if (buffer.address == 0) {
          throw StateError('FIFO buffer allocation failed');
        }
        scratch = native.malloc(64 * 1024);
        if (scratch.address == 0) {
          throw StateError('FIFO scratch allocation failed');
        }
        final source = p.join(dir.path, 'seg-$writer-${buffer.address}.zst');
        File(source).writeAsBytesSync(bytes);
        final monitor = MirrorReadMonitor();
        final cancel = SemanticCancelHandle();
        safeToRelease = false;
        final result = semanticFileMatches(
          source,
          size: bytes.length,
          sha256: digest,
          cancel: cancel,
          read: monitor.track,
          hasher: _blockingHasher,
        );
        final settled = result.then<void>((_) {}, onError: (Object _) {});
        // קוראים ללא חסימה עד שהכתיבה עצמה מתחילה.
        Future<int> readSome(int size) async {
          final deadline = Stopwatch()..start();
          while (deadline.elapsed < const Duration(seconds: 10)) {
            final count = native.read(reader, scratch, size);
            if (count > 0) return count;
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
          throw TimeoutException('FIFO read did not make progress');
        }

        Future<void>? pendingRead;
        try {
          await readSome(1);
          cancel.cancel();
          await expectLater(result, throwsA(isA<PatchDownloadCancelled>()));
          // גם כשה-isolate הראשי מתעכב הקריאה החוסמת עדיין פתוחה.
          await Future<void>.delayed(const Duration(milliseconds: 1600));
          pendingRead = monitor.pendingSourceReads();
          expect(pendingRead, isNotNull);
        } finally {
          cancel.cancel();
          await settled.timeout(const Duration(seconds: 10));
          // משחררים את הכתיבה גם בכשל, עד ליציאה בפועל של ה-worker.
          var exited = false;
          final pending = monitor.pendingSourceReads();
          if (pending != null) {
            unawaited(pending.then((_) => exited = true));
            final deadline = Stopwatch()..start();
            while (!exited) {
              if (deadline.elapsed >= const Duration(seconds: 10)) {
                throw TimeoutException('FIFO worker did not exit');
              }
              final count = native.read(reader, scratch, 64 * 1024);
              if (count <= 0) {
                await Future<void>.delayed(const Duration(milliseconds: 5));
              }
            }
          }
          safeToRelease = true;
        }
        await pendingRead;
        expect(monitor.pendingSourceReads(), isNull);
      } finally {
        if (safeToRelease) {
          if (writer >= 0) native.close(writer);
          native.close(reader);
          if (scratch.address != 0) native.free(scratch);
          if (buffer.address != 0) native.free(buffer);
        }
        // אם ה-worker לא יצא, המשאבים נשארים עד סיום תהליך הבדיקה.
      }
    }, skip: Platform.isWindows);

    test('semanticFileUnchanged: גודל וזמן שינוי זהים בלבד', () async {
      final cancel = SemanticCancelHandle();
      final stamp = (
        size: bytes.length,
        modified: File(path()).statSync().modified,
      );

      expect(
        await semanticFileUnchanged(path(), stamp, cancel: cancel),
        isTrue,
      );

      File(path()).setLastModifiedSync(DateTime(2001));
      expect(
        await semanticFileUnchanged(path(), stamp, cancel: cancel),
        isFalse,
      );
    });

    test('ביטול באמצע hash מסתיים תוך פחות מ-2 שניות', () async {
      final cancel = SemanticCancelHandle();
      final running = Completer<void>();
      final result = semanticFileMatches(
        path(),
        size: bytes.length,
        sha256: digest,
        cancel: cancel,
        hasher: _progressThenStuckHasher,
        onProgress: (_) {
          if (!running.isCompleted) running.complete();
        },
      );
      await running.future;
      final stopwatch = Stopwatch()..start();

      cancel.cancel();
      await expectLater(result, throwsA(isA<PatchDownloadCancelled>()));

      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('דיווח התקדמות מאריך את הזמן עד שנחשב תקוע', () async {
      final stamp = await semanticFileMatches(
        path(),
        size: bytes.length,
        sha256: digest,
        cancel: SemanticCancelHandle(),
        stallTimeout: const Duration(seconds: 1),
        hasher: _slowProgressHasher,
      );

      expect(stamp, isNotNull, reason: 'סה"כ 1.6 שניות, בלי תקיעה של שנייה');
    });
  });
}
