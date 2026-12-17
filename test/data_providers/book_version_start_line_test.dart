import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../helpers/seforim_fixture_db.dart';

/// מהדורה חלקית (issue #6976): בספריא 'חובות הלבבות, דפוס אמשטרדם 1768'
/// מכילה רק את ההוספות שבסוף הספר, ולכן פתיחתה בשורה 0 מציגה כותרות ושורות
/// ריקות בלבד. שורת הגרסה מוסרת מאיזו שורה הנוסח מתחיל.
void main() {
  late Directory tempDir;
  late String dbPath;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('otzaria_version_start');
    dbPath = SeforimFixtureDb.create(tempDir, SeforimFixtureVariant.full);
    final db = sqlite3.sqlite3.open(dbPath);
    // שלד הספר: כותרת (heRef NULL) בשורה 3 ושורת תוכן בשורה 4, שרק היא
    // קיימת במהדורה החלקית.
    db.execute(
      'INSERT INTO line (id, bookId, lineIndex, content, heRef) VALUES '
      "(10, ?, 3, '<h2>הוספות</h2>', NULL), "
      "(11, ?, 4, 'תוכחה', 'בראשית ב, א')",
      [SeforimFixtureIds.bereshitId, SeforimFixtureIds.bereshitId],
    );
    db.execute(
      'INSERT INTO book_version (id, bookId, versionTitle, hasContent) '
      "VALUES (2, ?, 'Partial', 1)",
      [SeforimFixtureIds.bereshitId],
    );
    db.execute(
      "INSERT INTO version_line (versionId, lineId, content) VALUES (2, 11, 'תוכחה')",
    );
    db.close();
  });

  tearDown(() => tempDir.deleteSync(recursive: true));

  Map<String, Object?> versionRow(String versionTitle) =>
      DatabaseLibraryProvider.loadBookVersionsRowsForTesting(
        dbPath: dbPath,
        title: SeforimFixtureIds.bereshitTitle,
        categoryId: SeforimFixtureIds.torahCategoryId,
      ).singleWhere((row) => row['versionTitle'] == versionTitle);

  test('מהדורה חלקית מתחילה בכותרת שלפני השורה הראשונה שיש בה', () {
    expect(versionRow('Partial')['startLine'], 3);
  });

  test('מהדורה שמתחילה בתחילת הספר נשארת בשורה 0', () {
    expect(versionRow('Alt')['startLine'], 0);
  });

  // issue #7281: 'מגן אברהם, דפוס דיהרנפורט 1692' מכילה רק את הקדמת בן
  // המחבר (שורות 3–7 מתוך 7110), ולכן פתיחתה באותו מיקום מתוך סימן בספר
  // הציגה כותרות ושורות ריקות בלבד. שורת הגרסה מוסרת גם היכן הנוסח נגמר.
  test('מהדורה חלקית מוסרת את השורה האחרונה שיש בה', () {
    expect(versionRow('Partial')['endLine'], 4);
  });

  test('מהדורה שיש בה רק את תחילת הספר נגמרת בשורה האחרונה שלה', () {
    expect(versionRow('Alt')['endLine'], 0);
  });
}
