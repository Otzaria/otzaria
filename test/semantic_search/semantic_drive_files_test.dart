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

/// קריאה חוסמת אמיתית: כתיבה אחת (write של libc) של [_gateBytes] ל-FIFO [_gate]
/// חוזרת רק כשהבדיקה קוראת את כולם. כל בית שהבדיקה מקבלת יוצא מתוך הקריאה
/// החוסמת עצמה, ולכן אחרי הבית הראשון ה-isolate כבר בתוכה, וזמן אינו משנה דבר.
/// דרך FFI ולא writeFromSync, שמחזיק את ה-buffer ועוצר את ה-GC של כל ה-isolates.
Future<void> _blockingHasher((SendPort, String) args) async {
  final libc = DynamicLibrary.process();
  final malloc = libc
      .lookupFunction<
        Pointer<Uint8> Function(IntPtr),
        Pointer<Uint8> Function(int)
      >(
        'malloc',
      );
  final open = libc
      .lookupFunction<
        Int32 Function(Pointer<Uint8>, Int32),
        int Function(Pointer<Uint8>, int)
      >(
        'open',
      );
  final write = libc
      .lookupFunction<
        IntPtr Function(Int32, Pointer<Uint8>, IntPtr),
        int Function(int, Pointer<Uint8>, int)
      >('write');
  final name = utf8.encode(_gate(args.$2));
  final path = malloc(name.length + 1);
  path.asTypedList(name.length + 1)
    ..setAll(0, name)
    ..[name.length] = 0;
  const writeOnly = 1; // O_WRONLY בלינוקס וב-macOS.
  write(open(path, writeOnly), malloc(_gateBytes), _gateBytes);
}

String _gate(String path) => p.join(p.dirname(path), 'gate');

/// הרבה יותר מקיבולת ה-pipe (64KB בלינוקס), כך שהכתיבה נחסמת באמצע.
const _gateBytes = 4 * 1024 * 1024;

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
      final monitor = MirrorReadMonitor();
      final cancel = SemanticCancelHandle();
      final result = semanticFileMatches(
        path(),
        size: bytes.length,
        sha256: digest,
        cancel: cancel,
        read: monitor.track,
        hasher: _blockingHasher,
      );
      final gate = await File(_gate(path())).open();
      var drained = (await gate.read(1)).length;
      // ה-isolate בתוך הכתיבה החוסמת: מכאן אין חלון שבו ההריגה עוצרת אותו.
      cancel.cancel();
      await expectLater(result, throwsA(isA<PatchDownloadCancelled>()));
      // ראנר עמוס של CI מאחר את ה-isolate הראשי; הקריאה החוסמת עדיין פתוחה.
      await Future<void>.delayed(const Duration(milliseconds: 1600));
      final pendingRead = monitor.pendingSourceReads();
      expect(pendingRead, isNotNull);
      // הכונן חוזר: הקריאה החוסמת מסתיימת.
      while (drained < _gateBytes) {
        drained += (await gate.read(_gateBytes - drained)).length;
      }
      await gate.close();
      await pendingRead;
      expect(monitor.pendingSourceReads(), isNull);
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
