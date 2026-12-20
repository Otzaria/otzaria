import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../helpers/seforim_fixture_db.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('otzaria_official_caps');
  });

  tearDown(() async {
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  test('מסד רשמי לקריאה: היכולות נשמרות בחיבור עד שהוא נסגר (#6792)', () async {
    final path = SeforimFixtureDb.create(
      tempDir,
      SeforimFixtureVariant.minimal,
    );
    final database = MyDatabase.withPath(path, readOnly: true, official: true);
    final writer = sqlite3.sqlite3.open(path);
    addTearDown(() {
      writer.close();
      database.close();
    });

    final first = await database.capabilities;
    expect(first.hasCategories, isFalse);

    writer.execute(
      'CREATE TABLE category (id INTEGER PRIMARY KEY, title TEXT)',
    );
    expect(identical(await database.capabilities, first), isTrue);

    database.close();
    expect((await database.capabilities).hasCategories, isTrue);
  });

  test('קריאות מקבילות למסד הרשמי משתמשות באותו חיבור ובאותו מטמון', () async {
    final path = SeforimFixtureDb.create(
      tempDir,
      SeforimFixtureVariant.minimal,
    );
    final database = MyDatabase.withPath(path, readOnly: true, official: true);
    addTearDown(database.close);

    final connections = await Future.wait([
      database.database,
      database.database,
    ]);
    expect(connections.last, same(connections.first));
    final capabilities = await Future.wait([
      database.capabilities,
      database.capabilities,
    ]);
    expect(capabilities.last, same(capabilities.first));

    await database.closeInBackground();
    expect(await database.capabilities, isNot(same(capabilities.first)));
  });

  test('מסד מצורף קולט מיד טבלה שנוצרה מחיבור אחר', () async {
    final path = SeforimFixtureDb.create(
      tempDir,
      SeforimFixtureVariant.minimal,
    );
    final database = MyDatabase.untrusted(path);
    final writer = sqlite3.sqlite3.open(path);
    addTearDown(() {
      writer.close();
      database.close();
    });

    expect((await database.capabilities).hasCategories, isFalse);
    writer.execute(
      'CREATE TABLE category (id INTEGER PRIMARY KEY, title TEXT)',
    );
    expect((await database.capabilities).hasCategories, isTrue);
  });

  test(
    'מסד רשמי עם בדיקה ברקע: היכולות נכונות ונשמרות בחיבור (#7832)',
    () async {
      final path = SeforimFixtureDb.create(
        tempDir,
        SeforimFixtureVariant.minimal,
      );
      final database = MyDatabase.withPath(
        path,
        readOnly: true,
        official: true,
        capabilitiesInBackground: true,
      );
      final writer = sqlite3.sqlite3.open(path);
      addTearDown(() {
        writer.close();
        database.close();
      });

      final concurrent = await Future.wait([
        database.capabilities,
        database.capabilities,
      ]);
      expect(concurrent.last, same(concurrent.first));
      expect(concurrent.first.hasBooks, isTrue);
      expect(concurrent.first.hasCategories, isFalse);

      writer.execute(
        'CREATE TABLE category (id INTEGER PRIMARY KEY, title TEXT)',
      );
      expect(await database.capabilities, same(concurrent.first));

      database.close();
      expect((await database.capabilities).hasCategories, isTrue);
    },
  );

  test('בדיקה ברקע שהסתיימה אחרי סגירת החיבור לא נשמרת לחיבור הבא', () async {
    final path = SeforimFixtureDb.create(
      tempDir,
      SeforimFixtureVariant.minimal,
    );
    final database = MyDatabase.withPath(
      path,
      readOnly: true,
      official: true,
      capabilitiesInBackground: true,
    );
    final writer = sqlite3.sqlite3.open(path);
    addTearDown(() {
      writer.close();
      database.close();
    });

    await database.database;
    final pending = database.capabilities;
    await Future<void>.delayed(Duration.zero);
    database.close();
    await database.waitForBackgroundCapabilities();
    expect((await pending).hasCategories, isFalse);

    writer.execute(
      'CREATE TABLE category (id INTEGER PRIMARY KEY, title TEXT)',
    );
    expect((await database.capabilities).hasCategories, isTrue);
  });

  test('חיבור שנסגר לפני תחילת הבדיקה לא פותח חיבור ברקע', () async {
    final path = SeforimFixtureDb.create(
      tempDir,
      SeforimFixtureVariant.minimal,
    );
    final database = MyDatabase.withPath(
      path,
      readOnly: true,
      official: true,
      capabilitiesInBackground: true,
    );
    addTearDown(database.close);

    await database.database;
    final pending = database.capabilities;
    database.close();
    await expectLater(pending, throwsA(anything));
    await database.waitForBackgroundCapabilities();
    // אין חיבור פתוח לקובץ: אפשר למחוק אותו מיד.
    File(path).deleteSync();
  });
}
