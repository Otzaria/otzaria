import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../../test_helpers/memory_cache_provider.dart';

/// תיקיות שבדיקת הקיום שלהן ממתינה ל-[gate]: כך הפתיחה הישנה מסתיימת רק
/// אחרי שהבדיקה הבאה כבר פתחה את המסד שלה.
final class _GatedDirectories extends IOOverrides {
  _GatedDirectories(this.gate);
  final Future<void> gate;

  @override
  Directory createDirectory(String path) =>
      _GatedDirectory(super.createDirectory(path), gate);
}

class _GatedDirectory implements Directory {
  _GatedDirectory(this._inner, this._gate);
  final Directory _inner;
  final Future<void> _gate;

  @override
  String get path => _inner.path;

  @override
  Future<bool> exists() async {
    await _gate;
    return _inner.exists();
  }

  @override
  Future<Directory> create({bool recursive = false}) async {
    await _gate;
    return _inner.create(recursive: recursive);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// #7883: בדיקה שמסתיימת בזמן שפתיחה של המסד עוד רצה (למשל קריאה של בעל
/// ההתראות) לא דולפת אל הבדיקה הבאה אחרי `resetForTests`.
void main() {
  final db = PluginSystemDatabase.instance;
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('plugin_db_reset_');
    await Settings.init(cacheProvider: MemoryCacheProvider());
    AppPaths.debugOverrideDataRootPath(tempDir.path);
    db.resetForTests();
  });

  tearDown(() async {
    await db.close();
    db.resetForTests();
    AppPaths.debugOverrideDataRootPath(null);
    await tempDir.delete(recursive: true);
  });

  test(
    'פתיחה שהחלה לפני resetForTests אינה מחליפה את המסד של הבדיקה הבאה',
    () async {
      final gate = Completer<void>();
      final stale = IOOverrides.runWithIOOverrides(
        () => db.database,
        _GatedDirectories(gate.future),
      );

      db.resetForTests();
      final current = await db.database;
      gate.complete();

      expect(identical(await stale, current), isTrue);
      expect(identical(db.openDatabase, current), isTrue);
    },
  );
}
