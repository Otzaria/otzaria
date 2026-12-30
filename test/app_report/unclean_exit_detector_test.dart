import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/app_report/services/app_crash_session.dart';
import 'package:otzaria/app_report/services/breakpad_envelope.dart';
import 'package:otzaria/app_report/services/crash_report_decision.dart';
import 'package:otzaria/app_report/services/system_exit_evidence.dart';
import 'package:otzaria/app_report/services/unclean_exit_detector.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/startup_timeline.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';
import 'package:path/path.dart' as p;

import 'minidump_fixture.dart';

void main() {
  late Directory tmp;
  late Directory logs;
  late Directory sentry;

  final previousStart = DateTime.utc(2026, 9, 16, 8);
  final thisStart = DateTime.utc(2026, 9, 17, 8);

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('otzaria_unclean_exit_');
    logs = Directory(p.join(tmp.path, 'logs'))..createSync();
    sentry = Directory(p.join(tmp.path, '.sentry-native'))..createSync();
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  UncleanExitDetector detector({
    bool Function(int pid)? alive,
    int currentPid = 2000,
  }) => UncleanExitDetector(
    logsDirectory: logs.path,
    sentryDatabaseDirs: [sentry.path],
    isProcessAlive: alive ?? (_) => false,
    currentPid: currentPid,
    processStartedAt: thisStart,
  );

  void writeLock({
    int pid = 1000,
    DateTime? startedAt,
    bool? developmentBuild,
  }) {
    File(p.join(logs.path, UncleanExitDetector.lockFileName)).writeAsStringSync(
      jsonEncode({
        'pid': pid,
        'version': '0.9.97',
        'startedAt': (startedAt ?? previousStart).toIso8601String(),
        'developmentBuild': ?developmentBuild,
      }),
    );
  }

  void writeErrors(String content) =>
      File(p.join(logs.path, 'errors.txt')).writeAsStringSync(content);

  String entry(String title, DateTime at, {String body = ''}) =>
      '=== $title ${at.toIso8601String()} ===\n$body\n';

  test('startSession כותב נעילה, ו-markCleanExitSync מסמן בה יציאה', () async {
    final exitAt = thisStart.add(const Duration(hours: 2));
    var now = exitAt;
    final d = UncleanExitDetector(
      logsDirectory: logs.path,
      sentryDatabaseDirs: [sentry.path],
      isProcessAlive: (_) => false,
      currentPid: 2000,
      processStartedAt: thisStart,
      clock: () => now,
    );
    await d.startSession(version: '0.9.98');
    final lock = SessionLock.tryParse(File(d.lockPath).readAsStringSync())!;
    expect(lock.pid, 2000);
    expect(lock.version, '0.9.98');
    expect(lock.startedAt, thisStart);
    expect(lock.exitingAt, isNull);
    expect(lock.developmentBuild, isTrue);

    writeErrors(entry('FlutterError', thisStart));
    final errorsLength = File(p.join(logs.path, 'errors.txt')).lengthSync();
    d.markCleanExitSync();
    final exiting = SessionLock.tryParse(File(d.lockPath).readAsStringSync())!;
    expect(exiting.pid, 2000);
    expect(exiting.startedAt, thisStart);
    expect(exiting.exitingAt, exitAt);
    expect(exiting.errorLogOffset, errorsLength);
    expect(exiting.developmentBuild, isTrue);

    // סימון חוזר (כמה חלונות, או כיבוי מערכת) שומר את תחילת היציאה הראשונה.
    now = exitAt.add(const Duration(seconds: 5));
    d.markCleanExitSync();
    expect(
      SessionLock.tryParse(File(d.lockPath).readAsStringSync())!.exitingAt,
      exitAt,
    );
  });

  test('markCleanExitSync: נעילה של תהליך אחר לא נוגעים, פגומה נמחקת', () {
    writeLock(pid: 1000);
    final before = File(p.join(logs.path, 'session.lock')).readAsStringSync();
    detector().markCleanExitSync();
    expect(
      File(p.join(logs.path, 'session.lock')).readAsStringSync(),
      before,
    );

    File(p.join(logs.path, 'session.lock')).writeAsStringSync('{broken');
    detector().markCleanExitSync();
    expect(File(p.join(logs.path, 'session.lock')).existsSync(), isFalse);
    // בלי נעילה אינו זורק.
    detector().markCleanExitSync();
  });

  group('קריסה בזמן סגירה', () {
    final exitAt = previousStart.add(const Duration(hours: 3));

    /// [beforeExit] — מה שהיה ב-errors.txt בסימון; [afterExit] — מה שנוסף.
    void writeExiting({
      String beforeExit = '',
      String afterExit = '',
      DateTime? startedAt,
      DateTime? exitingAt,
    }) {
      writeErrors(beforeExit + afterExit);
      File(
        p.join(logs.path, UncleanExitDetector.lockFileName),
      ).writeAsStringSync(
        jsonEncode({
          'pid': 1000,
          'version': '0.9.97',
          'startedAt': (startedAt ?? previousStart).toIso8601String(),
          'exitingAt': (exitingAt ?? exitAt).toIso8601String(),
          'errorLogOffset': utf8.encode(beforeExit).length,
        }),
      );
    }

    String nativeCrash(DateTime at, {int? processId}) => entry(
      'Native crash',
      at,
      body:
          "${processId == null ? '' : 'Pid: $processId\n'}"
          'Exception code: 0xc0000005\n'
          'Fault: flutter_windows.dll+0x1551f\n'
          'Access: read 0x1e8\n'
          'Thread: main\n'
          'Stack (module+RVA):\n'
          '  flutter_windows.dll+0x1551f\n',
    );

    test('יציאה בלי קריסה: אין מועמד', () async {
      writeExiting(beforeExit: entry('FlutterError', previousStart));
      expect(await detector().detectPreviousCrash(), isNull);
    });

    test('נבדק רק מה שנוסף ל-errors.txt אחרי הסימון', () async {
      // רשומה נייטיבית שכבר הייתה בקובץ בזמן הסימון אינה נקראת.
      writeExiting(
        beforeExit: nativeCrash(exitAt.add(const Duration(seconds: 1))),
      );
      expect(await detector().detectPreviousCrash(), isNull);
    });

    test('שגיאת Dart בצעדי הכיבוי אינה קריסה', () async {
      writeExiting(
        afterExit:
            entry('Unhandled Error', exitAt.add(const Duration(seconds: 1))) +
            entry('FlutterError', exitAt.add(const Duration(seconds: 2))),
      );
      expect(await detector().detectPreviousCrash(), isNull);
    });

    test('קובץ שקוצר אחרי הסימון נבדק מתחילתו', () async {
      File(p.join(logs.path, UncleanExitDetector.lockFileName))
          .writeAsStringSync(
            jsonEncode({
              'pid': 1000,
              'version': '0.9.97',
              'startedAt': previousStart.toIso8601String(),
              'exitingAt': exitAt.toIso8601String(),
              'errorLogOffset': 1 << 20,
            }),
          );
      writeErrors(nativeCrash(exitAt.add(const Duration(seconds: 2))));
      expect((await detector().detectPreviousCrash())!.duringExit, isTrue);
    });

    test('קריסה נייטיבית אחרי תחילת היציאה: מועמד מסומן', () async {
      writeExiting(
        beforeExit: entry(
          'FlutterError',
          previousStart.add(const Duration(hours: 1)),
        ),
        afterExit: nativeCrash(exitAt.add(const Duration(seconds: 2))),
      );
      final candidate = await detector().detectPreviousCrash();
      expect(candidate, isNotNull);
      expect(candidate!.duringExit, isTrue);
      expect(candidate.isHang, isFalse);
      expect(candidate.previousSession!.pid, 1000);
      expect(
        candidate.signature!.exceptionType,
        '0xc0000005 flutter_windows.dll+0x1551f',
      );
      expect(candidate.details, contains(exitAt.toIso8601String()));
      expect(
        CrashReportDecision.titleFor(candidate),
        '0xc0000005 flutter_windows.dll+0x1551f '
        '(${CrashReportDecision.exitTitleSuffix})',
      );
    });

    test('native evidence is bounded by elapsed time and process ID', () async {
      writeExiting(
        afterExit:
            nativeCrash(exitAt.subtract(const Duration(seconds: 5))) +
            nativeCrash(exitAt, processId: 3000) +
            nativeCrash(thisStart, processId: 1000),
      );
      expect(await detector().detectPreviousCrash(), isNull);
    });

    test('byte offset distinguishes same-millisecond native records', () async {
      writeExiting(
        beforeExit: '${nativeCrash(exitAt, processId: 3000)}עברית\n',
        afterExit: nativeCrash(exitAt, processId: 1000),
        exitingAt: exitAt.add(const Duration(microseconds: 900)),
      );
      final candidate = await detector().detectPreviousCrash();
      expect(candidate!.duringExit, isTrue);
      expect(candidate.entries.single.nativeCrashPid, 1000);
    });

    test(
      'prior and subsequent dumps are not attached to an exit crash',
      () async {
        writeExiting(afterExit: nativeCrash(exitAt));
        final reports = Directory(p.join(sentry.path, 'reports'))..createSync();
        File(p.join(reports.path, 'older.dmp'))
          ..writeAsBytesSync(buildMinidump())
          ..setLastModifiedSync(exitAt.subtract(const Duration(minutes: 1)));
        File(p.join(reports.path, 'newer.dmp'))
          ..writeAsBytesSync(buildMinidump())
          ..setLastModifiedSync(thisStart.add(const Duration(minutes: 1)));
        final candidate = await detector().detectPreviousCrash();
        expect(candidate!.duringExit, isTrue);
        expect(candidate.hasMinidump, isFalse);
        expect(candidate.minidump, isNull);
      },
    );

    test('minidump בלבד: החתימה מה-dump, לא משגיאות Dart או תקיעה', () async {
      final exiting = DateTime.now().subtract(const Duration(minutes: 1));
      writeExiting(
        startedAt: exiting.subtract(const Duration(hours: 1)),
        exitingAt: exiting,
        beforeExit: nativeCrash(exiting.subtract(const Duration(minutes: 1))),
        afterExit:
            entry('FlutterError', exiting.add(const Duration(seconds: 1))) +
            entry('App hang', exiting.add(const Duration(seconds: 2))),
      );
      final reports = Directory(p.join(sentry.path, 'reports'))..createSync();
      File(p.join(reports.path, 'x.dmp')).writeAsBytesSync(buildMinidump());
      final d = UncleanExitDetector(
        logsDirectory: logs.path,
        sentryDatabaseDirs: [sentry.path],
        isProcessAlive: (_) => false,
        currentPid: 2000,
        processStartedAt: DateTime.now().add(const Duration(minutes: 1)),
      );
      final candidate = await d.detectPreviousCrash();
      expect(candidate, isNotNull);
      expect(candidate!.duringExit, isTrue);
      expect(candidate.isHang, isFalse);
      expect(candidate.hasMinidump, isTrue);
      expect(candidate.minidumpSignature, isNotNull);
      expect(candidate.signature, same(candidate.minidumpSignature));
    });

    test('minidump בלי חתימה: כותרת כללית של קריסה בסגירה', () async {
      final exiting = DateTime.now().subtract(const Duration(minutes: 1));
      writeExiting(
        startedAt: exiting.subtract(const Duration(hours: 1)),
        exitingAt: exiting,
      );
      Directory(p.join(sentry.path, 'reports')).createSync();
      File(p.join(sentry.path, 'reports', 'x.dmp')).writeAsStringSync('dump');
      final d = UncleanExitDetector(
        logsDirectory: logs.path,
        sentryDatabaseDirs: [sentry.path],
        isProcessAlive: (_) => false,
        currentPid: 2000,
        processStartedAt: DateTime.now().add(const Duration(minutes: 1)),
      );
      final candidate = await d.detectPreviousCrash();
      expect(candidate!.duringExit, isTrue);
      expect(
        CrashReportDecision.titleFor(candidate),
        CrashReportDecision.exitTitle,
      );
    });

    test('נעילה רגילה (בלי יציאה) אינה מסומנת כקריסה בסגירה', () async {
      writeLock();
      writeErrors(nativeCrash(previousStart.add(const Duration(hours: 1))));
      final candidate = await detector().detectPreviousCrash();
      expect(candidate!.duringExit, isFalse);
      expect(candidate.details, isNull);
    });

    test(
      'כיבוי מערכת שבוטל: רק נעילת יציאה של התהליך הנוכחי משוחזרת',
      () async {
        final dataRoot = AppPaths.cachedDataRootPath;
        AppPaths.debugOverrideDataRootPath(tmp.path);
        addTearDown(() => AppPaths.debugOverrideDataRootPath(dataRoot));
        final lockFile = File(
          p.join(
            p.dirname(ErrorLogFile.resolvePath()),
            UncleanExitDetector.lockFileName,
          ),
        )..parent.createSync(recursive: true);
        String exitingLock(int owner) => jsonEncode({
          'pid': owner,
          'version': '0.9.97',
          'startedAt': previousStart.toIso8601String(),
          'exitingAt': exitAt.toIso8601String(),
        });

        lockFile.writeAsStringSync(exitingLock(pid + 1));
        await AppCrashSession.restoreSessionLockIfReleased();
        expect(lockFile.readAsStringSync(), exitingLock(pid + 1));

        lockFile.writeAsStringSync(exitingLock(pid));
        await AppCrashSession.restoreSessionLockIfReleased();
        final restored = SessionLock.tryParse(lockFile.readAsStringSync())!;
        expect(restored.pid, pid);
        expect(restored.exitingAt, isNull);
        expect(restored.developmentBuild, isTrue);
      },
    );
  });

  test('בלי נעילה אין מועמד', () async {
    writeErrors(
      entry('Unhandled Error', previousStart.add(const Duration(hours: 1))),
    );
    expect(await detector().detectPreviousCrash(), isNull);
  });

  test('הפעלה אחרי יציאה נקייה מוחקת dumps ישנים ושומרת חדשים', () async {
    final now = DateTime.now();
    File recovered(String name, DateTime modified) =>
        File(p.join(sentry.path, recoveredMinidumpsDirName, name))
          ..createSync(recursive: true)
          ..writeAsBytesSync(buildMinidump())
          ..setLastModifiedSync(modified);
    final stale = recovered(
      'stale.dmp',
      now.subtract(const Duration(days: 20)),
    );
    final fresh = recovered('fresh.dmp', now.subtract(const Duration(days: 1)));
    final oldEnvelope = File(p.join(sentry.path, 'old.run', 'old.envelope'))
      ..createSync(recursive: true)
      ..writeAsBytesSync(buildCrashEnvelope());

    final d = detector();
    await d.startSession(version: 'test');
    d.markCleanExitSync();
    expect(
      await AppCrashSession.detectAndStartSession(version: 'test', detector: d),
      isNull,
    );

    expect(stale.existsSync(), isFalse);
    expect(fresh.existsSync(), isTrue);
    expect(oldEnvelope.existsSync(), isTrue);
    expect(
      File(
        p.join(sentry.path, recoveredMinidumpsDirName, 'old.dmp'),
      ).existsSync(),
      isFalse,
    );
    expect(File(d.lockPath).existsSync(), isTrue);
  });

  test('נעילה בלי ראיה לקריסה אינה מועמד', () async {
    writeLock();
    writeErrors(entry('Old', previousStart.subtract(const Duration(days: 1))));
    expect(await detector().detectPreviousCrash(), isNull);
  });

  group('סגירה שקטה: אירוע מערכת על ה-pid הקודם', () {
    const crashEvidence = SystemExitEvidence(
      isHang: false,
      signature: CrashSignature(
        exceptionType: '0xc0000005 libcef.dll+0x1234',
        frames: ['libcef.dll+0x1234'],
      ),
      details: 'System event: Windows Application Error 1000',
    );
    final queries = <(int, DateTime, DateTime)>[];

    UncleanExitDetector withSystemEvents(SystemExitEvidence? evidence) =>
        UncleanExitDetector(
          logsDirectory: logs.path,
          sentryDatabaseDirs: [sentry.path],
          isProcessAlive: (_) => false,
          currentPid: 2000,
          processStartedAt: thisStart,
          systemExitEvidence: (pid, start, end) async {
            queries.add((pid, start, end));
            return evidence;
          },
        );

    setUp(queries.clear);

    test('נעילה בלבד + אירוע קריסה → מועמד עם חתימת האירוע', () async {
      writeLock();
      final candidate = await withSystemEvents(
        crashEvidence,
      ).detectPreviousCrash();
      expect(queries.single, (1000, previousStart, thisStart));
      expect(candidate!.kind, CrashIncidentKind.crash);
      expect(candidate.previousSession!.pid, 1000);
      expect(candidate.signature!.hash, crashEvidence.signature.hash);
      expect(candidate.details, crashEvidence.details);
      expect(candidate.hasMinidump, isFalse);
      expect(
        CrashReportDecision.titleFor(candidate),
        '0xc0000005 libcef.dll+0x1234',
      );
    });

    test('אירוע תקיעה שנסגרה → מועמד מסוג תקיעה', () async {
      writeLock();
      final candidate = await withSystemEvents(
        const SystemExitEvidence(
          isHang: true,
          signature: CrashSignature(
            exceptionType: 'Application Hang',
            frames: [],
          ),
          details: 'System event: Windows Application Hang 1002',
        ),
      ).detectPreviousCrash();
      expect(candidate!.isHang, isTrue);
    });

    test('נעילה בלבד בלי אירוע מערכת → אין מועמד, כמו קודם', () async {
      writeLock();
      expect(await withSystemEvents(null).detectPreviousCrash(), isNull);
      expect(queries, hasLength(1));
    });

    test('קריאה שנכשלה נחשבת "אין ראיה"', () async {
      writeLock();
      final d = UncleanExitDetector(
        logsDirectory: logs.path,
        sentryDatabaseDirs: [sentry.path],
        isProcessAlive: (_) => false,
        currentPid: 2000,
        processStartedAt: thisStart,
        systemExitEvidence: (_, _, _) async => throw StateError('denied'),
      );
      expect(await d.detectPreviousCrash(), isNull);
    });

    test('יש רשומת קריסה ב-errors.txt: אירועי המערכת לא נשאלים', () async {
      writeLock();
      writeErrors(
        entry(
          'Unhandled Error',
          previousStart.add(const Duration(hours: 1)),
          body: 'Exception: StateError: x',
        ),
      );
      final candidate = await withSystemEvents(
        crashEvidence,
      ).detectPreviousCrash();
      expect(queries, isEmpty);
      expect(candidate!.signature!.exceptionType, 'StateError');
      expect(candidate.details, isNull);
    });

    test('בלי נעילה אירועי המערכת לא נשאלים', () async {
      expect(
        await withSystemEvents(crashEvidence).detectPreviousCrash(),
        isNull,
      );
      expect(queries, isEmpty);
    });

    test('נעילת עלייה בלבד: נשאל ה-pid שלה', () async {
      File(p.join(logs.path, 'startup-1500.lock')).writeAsStringSync(
        jsonEncode({
          'pid': 1500,
          'version': '0.9.99',
          'startedAt': previousStart.toIso8601String(),
        }),
      );
      final candidate = await withSystemEvents(
        crashEvidence,
      ).detectPreviousCrash();
      expect(queries.single.$1, 1500);
      expect(candidate!.previousSession!.pid, 1500);
    });
  });

  test('תהליך שעדיין חי אינו קריסה', () async {
    writeLock();
    writeErrors(
      entry('Unhandled Error', previousStart.add(const Duration(hours: 1))),
    );
    expect(await detector(alive: (_) => true).detectPreviousCrash(), isNull);
  });

  test('אזהרה בלבד (Initialization Warning) אינה ראיה לקריסה', () async {
    writeLock();
    writeErrors(
      entry(
        'Initialization Warning',
        previousStart.add(const Duration(hours: 1)),
      ),
    );
    expect(await detector().detectPreviousCrash(), isNull);
  });

  test('נעילה של התהליך הנוכחי אינה קריסה', () async {
    writeLock(pid: 2000);
    writeErrors(
      entry('Unhandled Error', previousStart.add(const Duration(hours: 1))),
    );
    expect(await detector().detectPreviousCrash(), isNull);
  });

  test('רשומת שגיאה מאז תחילת ההפעלה הקודמת → מועמד עם חתימה', () async {
    writeLock();
    writeErrors(
      entry('Old', previousStart.subtract(const Duration(days: 1))) +
          entry(
            'FlutterError',
            previousStart.add(const Duration(hours: 2)),
            body:
                'Version: 0.9.97\nException: StateError: Bad state\n\nStack:\n'
                '#0      A.b (package:otzaria/a.dart:1:2)\n',
          ) +
          entry('Current run', thisStart.add(const Duration(minutes: 1))),
    );
    final candidate = await detector().detectPreviousCrash();
    expect(candidate, isNotNull);
    expect(candidate!.entries, hasLength(1));
    expect(candidate.signature!.exceptionType, 'StateError');
    expect(candidate.signature!.frames, ['A.b (package:otzaria/a.dart)']);
    expect(candidate.hasMinidump, isFalse);
    expect(candidate.previousSession!.pid, 1000);
  });

  test('תחילת התהליך נשמרת גם אחרי שציר הזמן נעצר בחשיפה', () {
    final beforeStart = DateTime.now();
    final timeline = StartupTimeline(sink: (_) {})..start();
    timeline.finishAtReveal();
    // תקיעה שהשתחררה דקות אחרי החשיפה נבדקת מול תחילת התהליך.
    final start = AppCrashSession.processStartTime(
      timeline: timeline,
      now: beforeStart.add(const Duration(minutes: 10)),
    );
    expect(start.difference(beforeStart).inSeconds, 0);
  });

  test(
    'רשומה שהתהליך הנוכחי כתב לפני הבדיקה (Slow startup) אינה ראיה',
    () async {
      final timeline = StartupTimeline(sink: (_) {})..start();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final checkTime = DateTime.now();
      final processStart = AppCrashSession.processStartTime(
        timeline: timeline,
        now: checkTime,
      );
      expect(processStart.isBefore(checkTime), isTrue);

      writeLock(startedAt: checkTime.subtract(const Duration(hours: 1)));
      writeErrors(
        entry(
          'Slow startup',
          processStart.add(const Duration(milliseconds: 10)),
        ),
      );
      final candidate = await UncleanExitDetector(
        logsDirectory: logs.path,
        sentryDatabaseDirs: [sentry.path],
        isProcessAlive: (_) => false,
        currentPid: 2000,
        processStartedAt: processStart,
      ).detectPreviousCrash();
      expect(candidate, isNull);
    },
  );

  test('errors.txt ענק: נקרא רק הזנב, והרשומה האחרונה נמצאת', () async {
    writeLock();
    final old = entry(
      'Old',
      previousStart.subtract(const Duration(days: 1)),
      body: 'x' * (UncleanExitDetector.maxErrorLogReadBytes + 1000),
    );
    writeErrors(
      old +
          entry(
            'FlutterError',
            previousStart.add(const Duration(hours: 1)),
            body: 'Exception: StateError: Bad state\n',
          ),
    );
    final candidate = await detector().detectPreviousCrash();
    expect(candidate!.entries, hasLength(1));
    expect(candidate.signature!.exceptionType, 'StateError');
  });

  test('Startup stall מסומן', () async {
    writeLock();
    writeErrors(
      entry(
        'Startup stall',
        previousStart.add(const Duration(seconds: 5)),
        body: 'Stack (module+RVA):\n  0x1f8e8b92bbc\n  flutter_windows.dll+0x81bb05\n',
      ),
    );
    final candidate = await detector().detectPreviousCrash();
    expect(candidate!.hasStartupStall, isTrue);
    expect(candidate.signature!.frames, ['flutter_windows.dll+0x81bb05']);
  });

  group('קריסה לפני החשיפה (issue #4211)', () {
    test('קריסה לפני Sentry → מועמד עם חתימה בצורת minidump', () async {
      writeLock();
      writeErrors(
        entry(
          'Native crash',
          previousStart.add(const Duration(milliseconds: 400)),
          body:
              'Version: 0.9.98+99803\n'
              'Exception code: 0xc0000005\n'
              'Fault: EmbeddedBrowserWebView.dll+0x1a2b3c\n'
              'Access: read 0x10\n'
              'Thread: main\n'
              'Stack (module+RVA):\n'
              '  EmbeddedBrowserWebView.dll+0x1a2b3c\n'
              '  flutter_windows.dll+0x81bb05\n',
        ),
      );
      final candidate = await detector().detectPreviousCrash();
      expect(candidate, isNotNull);
      expect(candidate!.isHang, isFalse);
      expect(
        candidate.signature!.exceptionType,
        '0xc0000005 EmbeddedBrowserWebView.dll+0x1a2b3c',
      );
      expect(candidate.signature!.frames, [
        'EmbeddedBrowserWebView.dll+0x1a2b3c',
      ]);
      expect(
        CrashReportDecision.titleFor(candidate),
        '0xc0000005 EmbeddedBrowserWebView.dll+0x1a2b3c',
      );
    });

    test('כתובת מחוץ למודול: החתימה רק מקוד החריגה', () async {
      writeLock();
      writeErrors(
        entry(
          'Native crash',
          previousStart.add(const Duration(seconds: 3)),
          body:
              'Exception code: 0xc0000005\n'
              'Fault: 0x0\n'
              'Stack: unavailable\n',
        ),
      );
      final candidate = await detector().detectPreviousCrash();
      expect(candidate!.signature!.exceptionType, '0xc0000005');
      expect(candidate.signature!.frames, isEmpty);
    });

    File startupLock(int pid) => File(
      p.join(
        logs.path,
        '${UncleanExitDetector.startupLockPrefix}$pid'
        '${UncleanExitDetector.startupLockSuffix}',
      ),
    );

    void writeStartupLock(int pid, DateTime at, {bool? developmentBuild}) =>
        startupLock(pid).writeAsStringSync(
          jsonEncode({
            'pid': pid,
            'version': '0.9.99',
            'startedAt': at.toIso8601String(),
            'developmentBuild': ?developmentBuild,
          }),
        );

    String nativeCrashAt(DateTime at, {String code = '0xc0000005'}) => entry(
      'Native crash',
      at,
      body: 'Exception code: $code\nFault: flutter_windows.dll+0x10\n',
    );

    test(
      'קריסה לפני כתיבת session.lock: מזוהה מנעילת העלייה, פעם אחת',
      () async {
        writeErrors(
          entry(
                'Unhandled Error',
                previousStart.subtract(const Duration(hours: 1)),
              ) +
              nativeCrashAt(
                previousStart.add(const Duration(milliseconds: 250)),
                code: '0xc0000409',
              ),
        );
        writeStartupLock(1500, previousStart);

        final candidate = await detector().detectPreviousCrash();
        expect(
          candidate!.signature!.exceptionType,
          '0xc0000409 flutter_windows.dll+0x10',
        );
        expect(candidate.previousSession!.version, '0.9.99');
        expect(candidate.entries, hasLength(1));
        expect(startupLock(1500).existsSync(), isFalse);
        expect(await detector().detectPreviousCrash(), isNull);
      },
    );

    test('תהליך שנהרג תקוע לפני החשיפה: Startup stall הוא הראיה', () async {
      writeErrors(
        entry(
          'Startup stall',
          previousStart.add(const Duration(seconds: 30)),
          body: 'Stack (module+RVA):\n  ntdll.dll+0x1\n',
        ),
      );
      writeStartupLock(1500, previousStart);
      final candidate = await detector().detectPreviousCrash();
      expect(candidate, isNotNull);
      expect(candidate!.hasStartupStall, isTrue);
    });

    test('נעילת עלייה בלי ראיה: אין הצעה, והנעילה נמחקת', () async {
      writeStartupLock(1500, previousStart);
      expect(await detector().detectPreviousCrash(), isNull);
      expect(startupLock(1500).existsSync(), isFalse);
    });

    test('נעילת עלייה של תהליך חי או של התהליך הנוכחי נשארת', () async {
      writeErrors(nativeCrashAt(previousStart.add(const Duration(seconds: 1))));
      writeStartupLock(1500, previousStart);
      writeStartupLock(2000, thisStart);
      expect(
        await detector(alive: (pid) => pid == 1500).detectPreviousCrash(),
        isNull,
      );
      expect(startupLock(1500).existsSync(), isTrue);
      expect(startupLock(2000).existsSync(), isTrue);
    });

    test('pid שנוצר אחרי הנעילה ממוחזר: הנעילה נספרת כהפעלה שמתה', () async {
      writeErrors(nativeCrashAt(previousStart.add(const Duration(seconds: 1))));
      writeStartupLock(1500, previousStart);
      final d = UncleanExitDetector(
        logsDirectory: logs.path,
        sentryDatabaseDirs: [sentry.path],
        isProcessAlive: (_) => true,
        processCreatedAt: (_) => previousStart.add(const Duration(hours: 3)),
        currentPid: 2000,
        processStartedAt: thisStart,
      );
      expect(await d.detectPreviousCrash(), isNotNull);
      expect(startupLock(1500).existsSync(), isFalse);
    });

    test('נעילת עלייה ישנה של pid חי (ממוחזר) נמחקת', () async {
      writeStartupLock(1500, thisStart.subtract(const Duration(days: 8)));
      expect(await detector(alive: (_) => true).detectPreviousCrash(), isNull);
      expect(startupLock(1500).existsSync(), isFalse);
    });

    test('בלי נעילות רשומה ישנה אינה מוצעת שוב', () async {
      writeErrors(nativeCrashAt(previousStart));
      expect(await detector().detectPreviousCrash(), isNull);
    });

    test('session.lock ונעילת עלייה: הבדיקה מתחילה מהוותיקה', () async {
      final later = previousStart.add(const Duration(hours: 2));
      writeLock();
      writeStartupLock(1500, later);
      writeErrors(nativeCrashAt(later.add(const Duration(milliseconds: 100))));
      final candidate = await detector().detectPreviousCrash();
      expect(candidate!.previousSession!.startedAt, previousStart);
      expect(candidate.signature!.frames, ['flutter_windows.dll+0x10']);
      expect(startupLock(1500).existsSync(), isFalse);
    });

    for (final developmentBuild in [true, false]) {
      test(
        'מקור הקריסה הנייטיבית נקבע לפי PID (מפתח: $developmentBuild)',
        () async {
          final later = previousStart.add(const Duration(hours: 2));
          writeLock(developmentBuild: !developmentBuild);
          writeStartupLock(1500, later, developmentBuild: developmentBuild);
          writeErrors(
            nativeCrashAt(
                  previousStart.add(const Duration(milliseconds: 100)),
                ) +
                entry(
                  'Native crash',
                  later.add(const Duration(milliseconds: 100)),
                  body:
                      'Pid: 1500\nException code: 0xc0000409\n'
                      'Fault: flutter_windows.dll+0x10\n',
                ),
          );
          final candidate = (await detector().detectPreviousCrash())!;
          expect(candidate.entries, hasLength(2));
          expect(
            candidate.signature!.exceptionType,
            '0xc0000409 flutter_windows.dll+0x10',
          );
          expect(candidate.previousSession!.pid, 1500);
          expect(candidate.previousSession!.developmentBuild, developmentBuild);
          expect(candidate.requiresManualConfirmation, isFalse);
        },
      );
    }

    for (final afterDevStarts in [true, false]) {
      test(
        'מקור קריסת Dart ללא PID (אחרי בניית מפתח: $afterDevStarts)',
        () async {
          final later = previousStart.add(const Duration(hours: 2));
          writeLock(developmentBuild: false);
          writeStartupLock(1500, later, developmentBuild: true);
          writeErrors(
            entry(
              'Unhandled Error',
              (afterDevStarts ? later : previousStart).add(
                const Duration(seconds: 1),
              ),
              body: 'Exception: StateError: failure',
            ),
          );
          final candidate = (await detector().detectPreviousCrash())!;
          expect(candidate.signature!.exceptionType, 'StateError');
          expect(candidate.previousSession?.pid, afterDevStarts ? null : 1000);
          expect(candidate.requiresManualConfirmation, afterDevStarts);
        },
      );
    }

    test('startSession מוחק את נעילת העלייה של התהליך', () async {
      writeStartupLock(2000, thisStart);
      await detector().startSession(version: '0.9.99');
      expect(startupLock(2000).existsSync(), isFalse);
      expect(
        File(p.join(logs.path, UncleanExitDetector.lockFileName)).existsSync(),
        isTrue,
      );
    });
  });

  test('minidump של Sentry חדש מתחילת ההפעלה הוא ראיה מספקת', () async {
    writeLock(startedAt: DateTime.now().subtract(const Duration(minutes: 5)));
    Directory(p.join(sentry.path, 'reports')).createSync();
    File(p.join(sentry.path, 'reports', 'x.dmp')).writeAsStringSync('dump');
    final d = UncleanExitDetector(
      logsDirectory: logs.path,
      sentryDatabaseDirs: [sentry.path],
      isProcessAlive: (_) => false,
      currentPid: 2000,
      processStartedAt: DateTime.now().add(const Duration(minutes: 1)),
    );
    final candidate = await d.detectPreviousCrash();
    expect(candidate, isNotNull);
    expect(candidate!.hasMinidump, isTrue);
    expect(candidate.signature, isNull);
  });

  group('חתימה מ-minidump (issue #1978)', () {
    UncleanExitDetector freshDetector() => UncleanExitDetector(
      logsDirectory: logs.path,
      sentryDatabaseDirs: [sentry.path],
      isProcessAlive: (_) => false,
      currentPid: 2000,
      processStartedAt: DateTime.now().add(const Duration(minutes: 1)),
    );

    File dump(String name, {DateTime? modified, int code = 0xc0000005}) {
      final reports = Directory(p.join(sentry.path, 'reports'))
        ..createSync(recursive: true);
      final file = File(p.join(reports.path, name))
        ..writeAsBytesSync(buildMinidump(exceptionCode: code));
      if (modified != null) file.setLastModifiedSync(modified);
      return file;
    }

    test(
      'בלי ראיה של Dart — החתימה והכותרת מה-dump החדש ביותר (issue #1978)',
      () async {
        final now = DateTime.now();
        writeLock(startedAt: now.subtract(const Duration(minutes: 5)));
        dump(
          'old.dmp',
          modified: now.subtract(const Duration(minutes: 3)),
          code: 0x80000003,
        );
        dump('new.dmp', modified: now.subtract(const Duration(minutes: 1)));
        dump(
          'stale.dmp',
          modified: now.subtract(const Duration(days: 2)),
          code: 0xc00000fd,
        );

        final candidate = await freshDetector().detectPreviousCrash();
        expect(candidate!.hasMinidump, isTrue);
        expect(
          candidate.signature!.exceptionType,
          '0xc0000005 flutter_windows.dll+0x1e220',
        );
        expect(candidate.signature!.frames, ['flutter_windows.dll+0x1e220']);
        expect(p.basename(candidate.minidump!.path), 'new.dmp');
        expect(
          CrashReportDecision.titleFor(candidate),
          '0xc0000005 flutter_windows.dll+0x1e220',
        );
      },
    );

    test('ראיה של Dart גוברת על ה-dump (issue #1978)', () async {
      final now = DateTime.now();
      final start = now.subtract(const Duration(minutes: 5));
      writeLock(startedAt: start);
      writeErrors(
        entry(
          'Unhandled Error',
          start.add(const Duration(minutes: 1)),
          body:
              'Exception: StateError: Bad state\nStack:\n'
              '#0      A.b (package:otzaria/a.dart:1:2)\n',
        ),
      );
      dump('new.dmp');

      final candidate = await freshDetector().detectPreviousCrash();
      expect(candidate!.hasMinidump, isTrue);
      expect(candidate.signature!.exceptionType, 'StateError');
    });

    test('0xc0000006 ב-dump מזוהה גם כשראיה של Dart קובעת את החתימה', () async {
      final now = DateTime.now();
      final start = now.subtract(const Duration(minutes: 5));
      writeLock(startedAt: start);
      writeErrors(
        entry(
          'Unhandled Error',
          start.add(const Duration(minutes: 1)),
          body:
              'Exception: StateError: Bad state\nStack:\n'
              '#0      A.b (package:otzaria/a.dart:1:2)\n',
        ),
      );
      dump('new.dmp', code: 0xc0000006);

      final candidate = await freshDetector().detectPreviousCrash();
      expect(candidate!.signature!.exceptionType, 'StateError');
      expect(
        candidate.minidumpSignature!.exceptionType,
        startsWith('0xc0000006'),
      );
      expect(CrashReportDecision.isLikelySlowDrive(candidate), isTrue);
    });

    test(
      'ARM64 (breakpad): ה-dump רק בתוך envelope ב-*.run — חתימה וקובץ (#3206)',
      () async {
        final now = DateTime.now();
        writeLock(startedAt: now.subtract(const Duration(minutes: 5)));
        // breakpad מוחק את ה-dmp; נשאר רק last_crash ו-envelope עם ה-dump.
        File(p.join(sentry.path, 'last_crash')).writeAsStringSync('1');
        final envelope = File(p.join(sentry.path, 'abc.run', 'ev1.envelope'))
          ..createSync(recursive: true)
          ..writeAsBytesSync(buildCrashEnvelope());
        envelope.setLastModifiedSync(now.subtract(const Duration(minutes: 1)));

        final candidate = await freshDetector().detectPreviousCrash();
        expect(candidate!.hasMinidump, isTrue);
        expect(
          candidate.signature!.exceptionType,
          '0xc0000005 flutter_windows.dll+0x1e220',
        );
        expect(p.basename(candidate.minidump!.path), 'ev1.dmp');
        expect(
          p.basename(p.dirname(candidate.minidump!.path)),
          recoveredMinidumpsDirName,
        );
        expect(candidate.minidump!.existsSync(), isTrue);
      },
    );

    test('ARM64: last_crash בלי envelope נשאר ראיה בלי חתימה', () async {
      final now = DateTime.now();
      writeLock(startedAt: now.subtract(const Duration(minutes: 5)));
      File(p.join(sentry.path, 'last_crash')).writeAsStringSync('1');

      final candidate = await freshDetector().detectPreviousCrash();
      expect(candidate!.hasMinidump, isTrue);
      expect(candidate.signature, isNull);
      expect(candidate.minidump, isNull);
    });
  });

  test('בלי בדיקת תהליך: נעילה ישנה מתחילת התהליך נחשבת לא-חיה', () async {
    writeLock();
    writeErrors(
      entry('Unhandled Error', previousStart.add(const Duration(hours: 1))),
    );
    final candidate = await detector(
      alive: (_) => throw UnsupportedError('x'),
    ).detectPreviousCrash();
    expect(candidate, isNotNull);
  });

  test('נעילה פגומה מתעלמת', () async {
    File(
      p.join(logs.path, UncleanExitDetector.lockFileName),
    ).writeAsStringSync('{not json');
    expect(await detector().detectPreviousCrash(), isNull);
  });

  test('מסד sentry-native נבדק קודם בתיקיית הלוגים, ואחריו המיקום הישן', () {
    final dirs = UncleanExitDetector.defaultSentryDatabaseDirs();
    expect(
      dirs.first,
      p.join(p.dirname(ErrorLogFile.resolvePath()), '.sentry-native'),
    );
    expect(dirs.first, UncleanExitDetector.sentryDatabasePath());
    expect(dirs, contains(p.join(Directory.current.path, '.sentry-native')));
    expect(
      dirs,
      contains(
        p.join(p.dirname(Platform.resolvedExecutable), '.sentry-native'),
      ),
    );
  });

  test('גילוי dump בתיקיית הלוגים ללא הגדרת מיקום מיוחדת בגלאי', () async {
    final dataRoot = AppPaths.cachedDataRootPath;
    AppPaths.debugOverrideDataRootPath(tmp.path);
    addTearDown(() => AppPaths.debugOverrideDataRootPath(dataRoot));
    writeLock();
    final reports = Directory(
      p.join(UncleanExitDetector.sentryDatabasePath(), 'reports'),
    )..createSync(recursive: true);
    final dump = File(p.join(reports.path, 'native.dmp'))
      ..writeAsBytesSync(buildMinidump());
    final candidate = await UncleanExitDetector(
      isProcessAlive: (_) => false,
      currentPid: 2000,
      processStartedAt: thisStart,
    ).detectPreviousCrash();
    expect(candidate!.hasMinidump, isTrue);
    expect(candidate.minidump!.path, dump.path);
    expect(candidate.signature!.frames, ['flutter_windows.dll+0x1e220']);
  });

  test('defaultIsProcessAlive: התהליך הנוכחי חי', () {
    if (!Platform.isWindows && !Platform.isLinux) return;
    expect(UncleanExitDetector.defaultIsProcessAlive(pid), isTrue);
  });

  group('AutoCrashReportThrottle', () {
    test('פעם אחת לחתימה בגרסה, ועד 3 ביום', () async {
      var now = DateTime(2026, 9, 17, 10);
      final throttle = AutoCrashReportThrottle(
        filePath: p.join(logs.path, 'throttle.json'),
        clock: () => now,
      );
      expect(
        await throttle.canReport(signatureHash: 'h1', appVersion: '1'),
        isTrue,
      );
      await throttle.recordReported(signatureHash: 'h1', appVersion: '1');
      expect(
        await throttle.canReport(signatureHash: 'h1', appVersion: '1'),
        isFalse,
      );
      expect(
        await throttle.canReport(signatureHash: 'h1', appVersion: '2'),
        isTrue,
      );

      await throttle.recordReported(signatureHash: 'h2', appVersion: '1');
      await throttle.recordReported(signatureHash: 'h3', appVersion: '1');
      expect(
        await throttle.canReport(signatureHash: 'h4', appVersion: '1'),
        isFalse,
      );

      now = now.add(const Duration(days: 1));
      expect(
        await throttle.canReport(signatureHash: 'h4', appVersion: '1'),
        isTrue,
      );
      expect(
        await throttle.canReport(signatureHash: 'h2', appVersion: '1'),
        isFalse,
      );
    });

    test('קובץ פגום מתנהג כריק', () async {
      final file = File(p.join(logs.path, 'throttle.json'))
        ..writeAsStringSync('garbage');
      final throttle = AutoCrashReportThrottle(filePath: file.path);
      expect(
        await throttle.canReport(signatureHash: 'h', appVersion: '1'),
        isTrue,
      );
    });
  });
}
