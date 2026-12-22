import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/seforim/semantic_rows_reader.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../../helpers/seforim_fixture_db.dart';

void main() {
  late Directory dir;
  late String dbPath;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('semantic-rows-');
    dbPath = SeforimFixtureDb.create(dir, SeforimFixtureVariant.full);
  });
  tearDown(() async {
    await SemanticRowsReader.instance.close();
    dir.deleteSync(recursive: true);
  });

  String stored(int id) {
    final db = sqlite3.sqlite3.open(dbPath);
    try {
      return db.select('SELECT content FROM line WHERE id = ?', [id]).single.columnAt(0) as String;
    } finally {
      db.close();
    }
  }

  test('rounds share one helper; rows come back as stored, a missing row empty', () async {
    final reader = SemanticRowsReader(dbPath: () => dbPath);
    try {
      final a = await reader.read([1, 2]);
      final b = await reader.read([5, 999]);
      expect(reader.helpersStarted, 1);
      expect([for (final r in a) r.lineId], [1, 2]);
      expect(utf8.decode(a[0].raw), stored(1));
      expect(utf8.decode(b[0].raw), stored(5));
      expect(b[1].lineId, 999);
      expect(b[1].raw, isEmpty);
      expect(await reader.read(const []), isEmpty);
    } finally {
      await reader.close();
    }
  });

  test('a path change or close starts a new helper; the old connection is let go', () async {
    var path = dbPath;
    final reader = SemanticRowsReader(dbPath: () => path);
    try {
      await reader.read([1]);
      final dir2 = Directory.systemTemp.createTempSync('semantic-rows-2-');
      try {
        path = SeforimFixtureDb.create(dir2, SeforimFixtureVariant.full);
        await reader.read([1]);
        expect(reader.helpersStarted, 2);
        await reader.close();
        await reader.read([1]);
        expect(reader.helpersStarted, 3);
        await reader.close();
        // closed: the file can be deleted (no connection holds it on Windows)
        dir2.deleteSync(recursive: true);
      } finally {
        if (dir2.existsSync()) dir2.deleteSync(recursive: true);
      }
    } finally {
      await reader.close();
    }
  });

  test('a database it cannot open fails the read', () async {
    final reader = SemanticRowsReader(dbPath: () => '${dir.path}/none/seforim.db');
    await expectLater(reader.read([1]), throwsA(anything));
    await reader.close();
  });
}
