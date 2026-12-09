import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import 'seforim_fixture_db.dart';

/// ספרייה רשמית קטנה שבה שורות "בראשית" הן [lines], כדי שדיווח על טעות ייפתח
/// עם הצעת תיקון על שורת המקור — אין דיווח חופשי (#7003). מחזיר את הספר.
///
/// Settings חייב להיות מאותחל. המסד נסגר בסוף הבדיקה.
Future<TextBook> useReportSourceLibrary(
  WidgetTester tester,
  List<String> lines,
) async {
  final directory = Directory.systemTemp.createTempSync('report_source_');
  final dbPath = SeforimFixtureDb.create(directory, SeforimFixtureVariant.full);
  final db = sqlite3.sqlite3.open(dbPath);
  try {
    db.execute('DELETE FROM line WHERE bookId = ?', [
      SeforimFixtureIds.bereshitId,
    ]);
    for (var index = 0; index < lines.length; index++) {
      db.execute(
        'INSERT INTO line (id, bookId, lineIndex, content, heRef) '
        'VALUES (?, ?, ?, ?, ?)',
        [
          100 + index,
          SeforimFixtureIds.bereshitId,
          index,
          lines[index],
          'בראשית ${index + 1}',
        ],
      );
    }
    db.execute('UPDATE book SET totalLines = ? WHERE id = ?', [
      lines.length,
      SeforimFixtureIds.bereshitId,
    ]);
  } finally {
    db.close();
  }
  // Settings ו-SQLite עושים I/O אמיתי, שאינו מתקדם בשעון המדומה של הבדיקה.
  await tester.runAsync(() async {
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryPath,
      directory.path,
    );
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryFolderName,
      '',
    );
    await Settings.setValue<String>(
      SettingsRepository.keyDbEffectivePath,
      dbPath,
    );
    await SqliteDataProvider.instance.dispose();
    await SqliteDataProvider.instance.initialize();
  });
  addTearDown(() async {
    await SqliteDataProvider.instance.dispose();
    DbReadWorker.disposeForTesting();
    try {
      directory.deleteSync(recursive: true);
    } on FileSystemException {
      // ב-Windows ה-handle של ה-worker אינו משתחרר מיד.
    }
  });
  return TextBook(
    title: SeforimFixtureIds.bereshitTitle,
    categoryId: SeforimFixtureIds.torahCategoryId,
  );
}
