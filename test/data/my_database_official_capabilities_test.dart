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
}
