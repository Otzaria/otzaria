import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/update/differential/swap_plan.dart';
import 'package:otzaria/update/differential/swap_recovery.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;
  late Directory work;
  late Directory install;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('otzaria-swap-recovery');
    work = Directory(p.join(temp.path, 'work'))..createSync(recursive: true);
    install = Directory(p.join(temp.path, 'install'))
      ..createSync(recursive: true);
  });

  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  void writePlan() =>
      File(p.join(work.path, kSwapPlanFileName)).writeAsStringSync('{}');

  void createBackup() =>
      Directory(p.join(work.path, kSwapBackupDirName)).createSync();

  test('בלי תוכנית ובלי גיבוי אין מה לשחזר', () {
    expect(pendingInterruptedSwapPlan(work), isNull);

    writePlan();
    expect(pendingInterruptedSwapPlan(work), isNull);
  });

  test('תוכנית לצד תיקיית גיבוי היא העדות להחלפה שנקטעה', () {
    writePlan();
    createBackup();

    final found = pendingInterruptedSwapPlan(work);
    expect(found, isNotNull);
    expect(p.basename(found!.path), kSwapPlanFileName);
  });

  test('המעדכן משוגר עם ה-pid הנוכחי ובלי הפעלה מחדש', () {
    writePlan();
    createBackup();
    File(p.join(install.path, kUpdaterHelperFileName)).writeAsStringSync('');

    String? launched;
    var passed = const <String>[];
    final ok = requestInterruptedSwapRecovery(
      planFile: pendingInterruptedSwapPlan(work)!,
      installRoot: install,
      waitForPid: 4321,
      launch: (executable, {List<String> arguments = const []}) {
        launched = executable;
        passed = arguments;
        return true;
      },
    );

    expect(ok, isTrue);
    expect(p.basename(launched!), kUpdaterHelperFileName);
    expect(passed, containsAllInOrder(['--wait-pid', '4321']));
    expect(passed, contains('--recover'));
    expect(passed, contains('--no-relaunch'));
    expect(
      passed,
      containsAllInOrder(['--plan', p.join(work.path, kSwapPlanFileName)]),
    );
  });

  test('בלי המעדכן בתיקיית ההתקנה לא משגרים דבר', () {
    writePlan();
    createBackup();

    var launches = 0;
    final ok = requestInterruptedSwapRecovery(
      planFile: pendingInterruptedSwapPlan(work)!,
      installRoot: install,
      waitForPid: 1,
      launch: (executable, {List<String> arguments = const []}) {
        launches++;
        return true;
      },
    );

    expect(ok, isFalse);
    expect(launches, 0);
  });

  group('המעדכן ויתר על ההמתנה', () {
    test('הסימן מפעיל את החזרה ל"מוכן" פעם אחת, ונמחק', () async {
      var calls = 0;
      final timer = watchForUpdaterGiveUp(
        work,
        () => calls++,
        interval: const Duration(milliseconds: 5),
      );
      addTearDown(timer.cancel);

      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(calls, 0);

      final marker = File(p.join(work.path, kSwapGaveUpFileName))
        ..writeAsStringSync('');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(calls, 1);
      expect(marker.existsSync(), isFalse);
      expect(timer.isActive, isFalse);

      marker.writeAsStringSync('');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(calls, 1);
    });

    test('ויתור אינו נראה כהחלפה שנקטעה — אין מה לשחזר בעלייה', () {
      writePlan();
      File(p.join(work.path, kSwapGaveUpFileName)).writeAsStringSync('');
      expect(pendingInterruptedSwapPlan(work), isNull);
    });
  });

  group('createDifferentialWorkDirectory', () {
    test(
      'Windows keeps the fixed directory that crash recovery looks in',
      () async {
        final dir = await createDifferentialWorkDirectory(
          temp: temp,
          isWindows: true,
        );
        expect(p.basename(dir.path), 'otzaria_small_update');
      },
    );

    test(
      'elsewhere each update gets its own directory and stale ones go',
      () async {
        final legacy = Directory(p.join(temp.path, 'otzaria_small_update'))
          ..createSync();
        final first = await createDifferentialWorkDirectory(
          temp: temp,
          isWindows: false,
        );
        expect(legacy.existsSync(), isFalse);
        expect(p.basename(first.path), startsWith('otzaria_small_update_'));
        expect(first.existsSync(), isTrue);
        final second = await createDifferentialWorkDirectory(
          temp: temp,
          isWindows: false,
        );
        expect(second.path, isNot(first.path));
        expect(first.existsSync(), isFalse);
        expect(second.existsSync(), isTrue);
      },
    );
  });
}
