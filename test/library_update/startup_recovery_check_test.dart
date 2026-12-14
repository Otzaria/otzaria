import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/library_update/services/startup_recovery_check.dart';
import 'package:seforim_library_updater/seforim_library_updater.dart';

/// recovery שמדמה סימון שלא ניתן למחיקה (ProgramData ללא הרשאת כתיבה).
class _UndeletableMarkerRecovery extends LibraryDbRecoveryService {
  const _UndeletableMarkerRecovery();

  @override
  void clearStaleArtifacts(String dbPath) {
    // המחיקה "נכשלת" בשקט — כמו _deleteQuietly על קובץ ללא הרשאה.
  }
}

void main() {
  late Directory tmp;
  late String dbPath;
  late Map<String, String> prefs;
  late List<String> loggedTitles;
  late int quickCheckRuns;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('recovery_check');
    dbPath = '${tmp.path}/seforim.db';
    File(dbPath).writeAsStringSync('fake-db');
    prefs = {};
    loggedTitles = [];
    quickCheckRuns = 0;
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  void writeMarker() {
    File('$dbPath.applying').writeAsStringSync(
      jsonEncode({'fromVersion': 6, 'toVersion': 7, 'timestamp': 't1'}),
      flush: true,
    );
  }

  StartupRecoveryCheck buildCheck({
    required bool quickCheckResult,
    LibraryDbRecoveryService recovery = const LibraryDbRecoveryService(),
  }) {
    return StartupRecoveryCheck(
      recovery: recovery,
      runQuickCheck: (path) async {
        quickCheckRuns++;
        return quickCheckResult;
      },
      readPref: (key) => prefs[key],
      writePref: (key, value) async => prefs[key] = value,
      logError: (title, message) => loggedTitles.add(title),
    );
  }

  Future<void> runAndVerify(StartupRecoveryCheck check) async {
    await check.run(dbPath);
    await check.verifyPending();
  }

  test(
    'סימון ללא גיבוי — run מסתיים בלי quick_check; הסריקה רק ב-verifyPending',
    () async {
      writeMarker();
      final check = buildCheck(quickCheckResult: true);
      await check.run(dbPath);
      expect(quickCheckRuns, 0);
      expect(check.hasPendingVerification, isTrue);
      expect(File('$dbPath.applying').existsSync(), isTrue);

      await check.verifyPending();
      expect(quickCheckRuns, 1);
      expect(check.hasPendingVerification, isFalse);
      expect(File('$dbPath.applying').existsSync(), isFalse);

      // קריאה חוזרת אינה סורקת שוב.
      await check.verifyPending();
      expect(quickCheckRuns, 1);
    },
  );

  test('ללא סימון — אין quick_check ואין רישום', () async {
    await runAndVerify(buildCheck(quickCheckResult: true));
    expect(quickCheckRuns, 0);
    expect(loggedTitles, isEmpty);
    expect(prefs, isEmpty);
  });

  test('סימון + quick_check עובר → הסימון נמחק, בלי העדפה ובלי לוג', () async {
    writeMarker();
    await runAndVerify(buildCheck(quickCheckResult: true));
    expect(quickCheckRuns, 1);
    expect(File('$dbPath.applying').existsSync(), isFalse);
    expect(prefs, isEmpty);
    expect(loggedTitles, isEmpty);
  });

  test('סימון שאינו ניתן למחיקה — הסריקה רצה פעם אחת בלבד', () async {
    writeMarker();
    const recovery = _UndeletableMarkerRecovery();

    await runAndVerify(buildCheck(quickCheckResult: true, recovery: recovery));
    expect(quickCheckRuns, 1);
    expect(File('$dbPath.applying').existsSync(), isTrue);
    expect(prefs[StartupRecoveryCheck.prefKey], startsWith('ok|'));
    expect(loggedTitles, ['Library update marker cleanup failed']);

    // "עלייה" שנייה עם אותו סימון: בלי סריקה חוזרת ובלי לוג נוסף.
    await runAndVerify(buildCheck(quickCheckResult: true, recovery: recovery));
    expect(quickCheckRuns, 1);
    expect(loggedTitles, hasLength(1));
  });

  test('DB פגום — נסרק פעם אחת, נרשם לוג, ולא נסרק שוב', () async {
    writeMarker();

    await runAndVerify(buildCheck(quickCheckResult: false));
    expect(quickCheckRuns, 1);
    expect(File('$dbPath.applying').existsSync(), isTrue);
    expect(
      prefs[StartupRecoveryCheck.prefKey],
      startsWith('confirmed-corrupt|'),
    );
    expect(loggedTitles, [
      'Library DB failed quick_check after interrupted update',
    ]);

    await runAndVerify(buildCheck(quickCheckResult: false));
    expect(quickCheckRuns, 1);
    expect(loggedTitles, hasLength(1));
  });

  test('תוצאת פגימות ישנה נבדקת מחדש עם אותו סימון', () async {
    writeMarker();
    final marker = File('$dbPath.applying');
    prefs[StartupRecoveryCheck.prefKey] =
        'corrupt|${marker.readAsStringSync()}';

    await runAndVerify(buildCheck(quickCheckResult: true));

    expect(quickCheckRuns, 1);
    expect(marker.existsSync(), isFalse);
    expect(loggedTitles, isEmpty);
  });

  // גלגול journal חם בשלב "sqlite" מחזיק נעילה בלעדית. quick_check שרץ באותו
  // זמן נכשל ב-"database is locked" — וזה אינו DB פגום.
  test('DB נעול (BUSY) אינו נרשם כפגום, והאימות חוזר בעלייה הבאה', () async {
    File(dbPath).deleteSync();
    final setup = sqlite3.open(dbPath);
    setup.execute('CREATE TABLE books (id INTEGER PRIMARY KEY)');
    setup.execute('INSERT INTO books VALUES (1)');
    setup.close();
    writeMarker();

    StartupRecoveryCheck realCheck() => StartupRecoveryCheck(
      readPref: (key) => prefs[key],
      writePref: (key, value) async => prefs[key] = value,
      logError: (title, message) => loggedTitles.add(title),
    );

    final locker = sqlite3.open(dbPath);
    locker.execute('BEGIN EXCLUSIVE');
    try {
      await runAndVerify(realCheck());
    } finally {
      locker.execute('ROLLBACK');
      locker.close();
    }
    expect(prefs, isEmpty);
    expect(loggedTitles, isEmpty);
    expect(File('$dbPath.applying').existsSync(), isTrue);

    // אחרי שהנעילה שוחררה — האימות רץ ומנקה את הסימון.
    await runAndVerify(realCheck());
    expect(File('$dbPath.applying').existsSync(), isFalse);
    expect(prefs, isEmpty);
    expect(loggedTitles, isEmpty);
  });

  test('האימות הדחוי מתוזמן רק אחרי שלב "sqlite" (issue #7057)', () {
    final source = File('lib/main.dart').readAsStringSync();
    final bootstrap = source.substring(
      source.indexOf('Future<void> _initializeRestartableRuntime()'),
    );
    final sqlite = bootstrap.indexOf("_timedPhase('sqlite'");
    final finallyAt = bootstrap.indexOf('} finally {', sqlite);
    final verification = bootstrap.indexOf('_runDeferredRecoveryVerification(');
    expect(sqlite, greaterThan(0));
    expect(finallyAt, greaterThan(sqlite));
    expect(verification, greaterThan(finallyAt));
    final recover = source.substring(
      source.indexOf('_recoverInterruptedLibraryUpdate() async'),
      source.indexOf('Completer<void>? _startupRecoveryVerification;'),
    );
    expect(recover, isNot(contains('_runDeferredRecoveryVerification(')));
  });

  test('סימון חדש (עדכון אחר) מפקיע תוצאה שמורה — הסריקה רצה שוב', () async {
    writeMarker();
    const recovery = _UndeletableMarkerRecovery();
    await runAndVerify(buildCheck(quickCheckResult: true, recovery: recovery));
    expect(quickCheckRuns, 1);

    // עדכון חדש כותב סימון עם תוכן אחר.
    File('$dbPath.applying').writeAsStringSync(
      jsonEncode({'fromVersion': 7, 'toVersion': 8, 'timestamp': 't2'}),
      flush: true,
    );
    await runAndVerify(buildCheck(quickCheckResult: true, recovery: recovery));
    expect(quickCheckRuns, 2);
  });

  test('סימון "לא מאומת" נשאר, אינו נסרק, ואינו נרשם כשגיאה', () async {
    final marker = File('$dbPath.unverified')
      ..writeAsStringSync(jsonEncode({'version': 3}));

    await runAndVerify(buildCheck(quickCheckResult: true));
    await runAndVerify(buildCheck(quickCheckResult: true));

    expect(marker.existsSync(), isTrue);
    expect(marker.readAsStringSync(), jsonEncode({'version': 3}));
    expect(quickCheckRuns, 0);
    expect(File(dbPath).readAsStringSync(), 'fake-db');
    expect(prefs, isEmpty);
    expect(loggedTitles, isEmpty);
  });

  test('העדפות שזורקות אינן מפילות את הבדיקה ואינן נוגעות בסימונים', () async {
    writeMarker();
    File('$dbPath.unverified').writeAsStringSync(jsonEncode({'version': 3}));
    final check = StartupRecoveryCheck(
      runQuickCheck: (path) async => true,
      readPref: (key) => throw StateError('prefs unavailable'),
      writePref: (key, value) async => throw StateError('prefs unavailable'),
      logError: (title, message) => loggedTitles.add(title),
    );

    await check.run(dbPath);
    await check.verifyPending();

    expect(File('$dbPath.unverified').existsSync(), isTrue);
    expect(File(dbPath).readAsStringSync(), 'fake-db');
  });

  test('סימון "לא מאומת" לצד סימון applying: רק האחרון מנוקה', () async {
    writeMarker();
    File('$dbPath.unverified').writeAsStringSync(jsonEncode({'version': 3}));

    await runAndVerify(buildCheck(quickCheckResult: true));

    expect(quickCheckRuns, 1);
    expect(File('$dbPath.applying').existsSync(), isFalse);
    expect(File('$dbPath.unverified').existsSync(), isTrue);
  });

  test('סימון + גיבוי → שחזור מהגיבוי בלי quick_check', () async {
    writeMarker();
    File('$dbPath.backup').writeAsStringSync('fake-db');

    await runAndVerify(buildCheck(quickCheckResult: true));
    expect(quickCheckRuns, 0);
    expect(File('$dbPath.applying').existsSync(), isFalse);
    expect(File('$dbPath.backup').existsSync(), isFalse);
    expect(File(dbPath).readAsStringSync(), 'fake-db');
  });

  test(
    'שחזור בעלייה אינו משנה קובצי .old או sidecars ללא בעלות ידועה',
    () async {
      for (final emptyMain in [false, true]) {
        if (File(dbPath).existsSync()) File(dbPath).deleteSync();
        if (emptyMain) File(dbPath).writeAsStringSync('');
        File('$dbPath.old').writeAsStringSync('retired-db');
        for (final suffix in ['-wal', '-shm', '-journal']) {
          File('$dbPath$suffix').writeAsStringSync('preserve$suffix');
        }

        await buildCheck(quickCheckResult: true).run(dbPath);

        expect(File(dbPath).existsSync(), emptyMain);
        if (emptyMain) expect(File(dbPath).lengthSync(), 0);
        expect(File('$dbPath.old').readAsStringSync(), 'retired-db');
        for (final suffix in ['-wal', '-shm', '-journal']) {
          expect(File('$dbPath$suffix').readAsStringSync(), 'preserve$suffix');
        }
      }
    },
  );
  for (final emptyMain in [false, true]) {
    test('WAL שמור של .old נשמר כשמסד ${emptyMain ? 'ריק' : 'חסר'}', () async {
      final sourcePath = '${tmp.path}/source.db';
      final source = sqlite3.open(sourcePath);
      try {
        source.execute('PRAGMA journal_mode=WAL');
        source.execute('CREATE TABLE books (id INTEGER PRIMARY KEY)');
        source.execute('INSERT INTO books VALUES (1)');
        source.execute('PRAGMA wal_checkpoint(TRUNCATE)');
        source.execute('INSERT INTO books VALUES (2)');
        File(sourcePath).copySync('$dbPath.old');
        for (final suffix in ['-wal', '-shm']) {
          File('$sourcePath$suffix').copySync('$dbPath$suffix');
        }
      } finally {
        source.close();
      }
      File(dbPath).deleteSync();
      if (emptyMain) File(dbPath).writeAsStringSync('');
      final wal = File('$dbPath-wal').readAsBytesSync();

      await buildCheck(quickCheckResult: true).run(dbPath);

      expect(File('$dbPath-wal').readAsBytesSync(), wal);
      expect(File('$dbPath.old').existsSync(), isTrue);
      if (emptyMain) File(dbPath).deleteSync();
      File('$dbPath.old').renameSync(dbPath);
      final restored = sqlite3.open(dbPath);
      try {
        expect(restored.select('SELECT id FROM books').map((r) => r['id']), [
          1,
          2,
        ]);
      } finally {
        restored.close();
      }
    });
  }
}
