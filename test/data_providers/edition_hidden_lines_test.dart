import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../helpers/seforim_fixture_db.dart';

/// issue #7861: 'תשובות הרמב"ם - מהדורת בלאו' (bookId 5732) בנוי משתי מהדורות
/// של ספריא, וכל אחת מכילה תשובה אחרת. מהדורה נטענת על כל שלד הספר, ולכן בכל
/// מהדורה הוצגה כותרת התשובה השנייה מעל שורות ריקות.
void main() {
  late Directory tempDir;
  late String dbPath;
  const bookId = 50;
  const title = 'תשובות הרמב"ם - מהדורת בלאו';
  const blau = 'Teshuvot HaRambam, Blau edition, 1961';
  const vol2 = 'Teshuvot haRambam Vol 2';

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('otzaria_edition_hidden');
    dbPath = SeforimFixtureDb.create(tempDir, SeforimFixtureVariant.full);
    final db = sqlite3.sqlite3.open(dbPath);
    db.execute(
      'INSERT INTO book (id, categoryId, sourceId, title, orderIndex, '
      'totalLines, isBaseBook) VALUES (?, ?, 1, ?, 3, 32, 1)',
      [bookId, SeforimFixtureIds.torahCategoryId, title],
    );
    // השלד כמו בספרייה: שם הספר, המחבר, תשובה קלב (2–10), תשובה רסג (11–31).
    var id = 100;
    void line(int index, String content, String? heRef) => db.execute(
      'INSERT INTO line (id, bookId, lineIndex, content, heRef) '
      'VALUES (?, ?, ?, ?, ?)',
      [id++, bookId, index, content, heRef],
    );
    line(0, '<h1>תשובות הרמב"ם</h1>', null);
    line(1, 'רמב"ם', null);
    line(2, '<h2>תשובה קלב</h2>', null);
    for (var i = 3; i <= 10; i++) {
      line(i, 'קלב $i', 'תשובות הרמב"ם קלב:${i - 2}');
    }
    line(11, '<h2>תשובה רסג</h2>', null);
    for (var i = 12; i <= 31; i++) {
      line(i, 'רסג $i', 'תשובות הרמב"ם רסג:${i - 11}');
    }
    db.execute(
      'INSERT INTO book_version (id, bookId, versionTitle, hasContent) '
      "VALUES (10, ?, '$blau', 1), (11, ?, '$vol2', 1)",
      [bookId, bookId],
    );
    for (var i = 3; i <= 10; i++) {
      db.execute(
        "INSERT INTO version_line (versionId, lineId, content) VALUES (10, ?, 'בלאו')",
        [100 + i],
      );
    }
    for (var i = 12; i <= 31; i++) {
      db.execute(
        "INSERT INTO version_line (versionId, lineId, content) VALUES (11, ?, 'כרך ב')",
        [100 + i],
      );
    }
    db.close();
  });

  tearDown(() => tempDir.deleteSync(recursive: true));

  Set<int> hiddenIn(String versionTitle) =>
      DatabaseLibraryProvider.loadEditionHiddenLinesForTesting(
        dbPath: dbPath,
        title: title,
        categoryId: SeforimFixtureIds.torahCategoryId,
        versionTitle: versionTitle,
      );

  Set<int> range(int from, int to) => {for (var i = from; i <= to; i++) i};

  test('מהדורת בלאו: תשובה רסג, שאין בה נוסח, מוסתרת עם השורות שלה', () {
    expect(hiddenIn(blau), range(11, 31));
  });

  test('כרך ב: תשובה קלב, שאין בה נוסח, מוסתרת עם השורות שלה', () {
    expect(hiddenIn(vol2), range(2, 10));
  });

  test('מהדורה שאינה קיימת לא מסתירה דבר', () {
    expect(hiddenIn('אין כזו'), isEmpty);
  });

  group('editionHiddenLines', () {
    ({int line, int? headingLevel, bool hasText}) h(int line, int level) =>
        (line: line, headingLevel: level, hasText: false);
    ({int line, int? headingLevel, bool hasText}) t(int line, bool hasText) =>
        (line: line, headingLevel: null, hasText: hasText);

    test(
      'כותרות מקוננות: קטע בלי נוסח מוסתר, וקטע אב בלי נוסח עם כל ילדיו',
      () {
        expect(
          editionHiddenLines([
            h(0, 1),
            t(1, false),
            h(2, 2), // פרק א — יש בו נוסח בסימן 2
            h(3, 3), // סימן 1 — אין נוסח
            t(4, false),
            h(5, 3), // סימן 2
            t(6, true),
            t(7, false), // חור בתוך קטע שיש בו נוסח — נשאר
            h(8, 2), // פרק ב — אין בו נוסח בכלל
            h(9, 3),
            t(10, false),
            t(11, false),
          ]),
          {3, 4, 8, 9, 10, 11},
        );
      },
    );

    test('שורות 0–1 תמיד מוצגות', () {
      expect(
        editionHiddenLines([h(0, 2), t(1, false), h(2, 2), t(3, true)]),
        isEmpty,
      );
    });

    test('מהדורה בלי שום נוסח לא מסתירה דבר', () {
      expect(
        editionHiddenLines([h(0, 1), h(2, 2), t(3, false)]),
        isEmpty,
      );
    });
  });
}
