import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/app_report/services/session_context_snapshot.dart';
import 'package:otzaria/app_report/services/unclean_exit_detector.dart';
import 'package:path/path.dart' as p;

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late String path;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('otzaria_session_context_');
    path = p.join(tmp.path, 'logs', SessionContextSnapshot.fileName);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Map<String, dynamic> readSaved() =>
      jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

  test('ההפעלה הקודמת נקראת לפני שהנוכחית דורסת אותה', () async {
    File(path)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(
        jsonEncode({
          'savedAt': '2026-11-15T23:00:00.000Z',
          'pid': -1,
          'context': {'screen': 'search'},
        }),
      );
    final snapshot = SessionContextSnapshot(
      path: path,
      capture: () => {
        'context': {'screen': 'reading'},
      },
    );
    addTearDown(snapshot.stop);

    await snapshot.start();

    final previous = await snapshot.previous;
    expect(previous?['context'], {'screen': 'search'});
    expect(readSaved()['context'], {'screen': 'reading'});
    expect(readSaved()['pid'], pid);
  });

  group('previousFor', () {
    final crashed = SessionLock(
      pid: 4242,
      version: '1',
      startedAt: DateTime.utc(2026, 11, 15, 22),
    );

    SessionContextSnapshot saved({required int pid, required String at}) {
      File(path)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(
          jsonEncode({
            'savedAt': at,
            'pid': pid,
            'context': {'screen': 'search'},
          }),
        );
      return SessionContextSnapshot(path: path, capture: () => {});
    }

    test('נשמרה בהפעלה שקרסה: מצורפת', () async {
      final snapshot = saved(pid: 4242, at: '2026-11-15T23:00:00.000Z');
      expect(
        (await snapshot.previousFor(crashed))?['context'],
        {'screen': 'search'},
      );
    });

    test('נשארה מהפעלה שלפניה (תהליך אחר): לא מצורפת', () async {
      final snapshot = saved(pid: 77, at: '2026-11-15T23:00:00.000Z');
      expect(await snapshot.previousFor(crashed), isNull);
    });

    test('אותו מספר תהליך, אבל נשמרה לפני תחילת ההפעלה: לא מצורפת', () async {
      final snapshot = saved(pid: 4242, at: '2026-11-15T21:59:59.000Z');
      expect(await snapshot.previousFor(crashed), isNull);
    });

    test('מקור בניית מפתח נשמר גם בלי צילום שתואם להפעלה', () async {
      final snapshot = saved(pid: 77, at: '2026-11-15T23:00:00.000Z');
      final localCrash = SessionLock(
        pid: crashed.pid,
        version: crashed.version,
        startedAt: crashed.startedAt,
        developmentBuild: true,
      );
      expect(await snapshot.previousFor(localCrash), {
        'developmentBuild': true,
      });
    });

    test('בלי נעילה (ANR): אין התאמה אמינה להפעלה', () async {
      final snapshot = saved(pid: 77, at: '2026-11-15T23:00:00.000Z');
      expect(await snapshot.previousFor(null), isNull);
    });
  });

  test('קובץ חסר או פגום: אין הקשר קודם', () async {
    expect(await SessionContextSnapshot(path: path).previous, isNull);
    File(path)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{"pid": 1, "context"');
    expect(await SessionContextSnapshot(path: path).previous, isNull);
  });

  test('צילום ההפעלה שומר את מצב הנגישות שהיה פעיל בה', () async {
    final handle = binding.ensureSemantics();
    try {
      await SessionContextSnapshot(path: path).record();
    } finally {
      handle.dispose();
    }
    expect(readSaved()['accessibility'], {'semanticsEnabled': true});
  });

  test(
    'הצילום המלא כולל חיפושים שהסתיימו, פתיחות ספרים וחיפוש כותרות',
    () async {
      await SessionContextSnapshot(path: path).record();
      final saved = readSaved();
      expect((saved['searches'] as Map).containsKey('recent'), isTrue);
      expect((saved['recentBookOpens'] as Map)['attempts'], isA<List>());
      expect((saved['bookTitleSearch'] as Map)['activeCount'], isA<int>());
    },
  );

  test('נכתב מחדש רק כשהתוכן השתנה', () async {
    var screen = 'reading';
    var tick = 0;
    final snapshot = SessionContextSnapshot(
      path: path,
      capture: () => {
        'context': {'screen': screen},
      },
      clock: () => DateTime.utc(2026, 11, 16, 12, 0, tick),
    );

    await snapshot.record();
    final first = readSaved()['savedAt'];
    tick++;
    await snapshot.record();
    expect(readSaved()['savedAt'], first);

    screen = 'search';
    tick++;
    await snapshot.record();
    expect(readSaved()['context'], {'screen': 'search'});
    expect(readSaved()['savedAt'], isNot(first));
    expect(File('$path.tmp').existsSync(), isFalse);
  });
}
