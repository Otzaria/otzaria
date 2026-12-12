import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';

import 'support/seeded_reference_library.dart';

/// issues #7180, #7181 — "רשב"א תקמ"ח" ו"רשב"א חלק א" הביאו את חלק ד.
/// הכותרות ומזהי הספרים הם נתוני אמת מ-`seforim.db`.
Future<SeforimRepository> _rashbaPartD() async {
  final dir = await Directory.systemTemp.createTemp('otzaria_rashba_part_d');
  final database = MyDatabase.withPath('${dir.path}/seforim.db');
  addTearDown(() async {
    database.close();
    await dir.delete(recursive: true);
  });
  final db = await database.database;
  db.execute("INSERT INTO category(id,title,level) VALUES(1,'ספרייה',0)");
  db.execute("INSERT INTO source(id,name) VALUES(1,'אוצריא')");
  db.execute(
    "INSERT INTO book(id,categoryId,sourceId,title,orderIndex,filePath,fileType) "
    "VALUES(1,1,1,'שו\"ת הרשב\"א חלק ד',4,'/b.txt','txt')",
  );
  final toc = [
    (id: 1, parent: null, level: 0, text: 'שו"ת הרשב"א חלק ד'),
    (id: 2, parent: 1, level: 1, text: 'תשובה א'),
    (id: 3, parent: 1, level: 1, text: 'תשובה קמח'),
  ];
  for (final e in toc) {
    db.execute(
      'INSERT INTO line(id,bookId,lineIndex,content) VALUES(?,1,?,?)',
      [e.id + 100, e.id, e.text],
    );
    db.execute('INSERT INTO tocText(id,text) VALUES(?,?)', [e.id, e.text]);
    db.execute(
      'INSERT INTO tocEntry(id,bookId,parentId,textId,level,lineId) '
      'VALUES(?,1,?,?,?,?)',
      [e.id, e.parent, e.id, e.level, e.id + 100],
    );
  }
  final seforim = SeforimRepository(database);
  await seforim.ensureInitialized();
  return seforim;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('מספר עברי אינו ראשי תיבות (#7180)', () {
    test('"תקמח" הוא מספר, לא "ת[שובה] קמח"', () {
      expect(readsAsHebrewNumber('תקמח'), isTrue);
      expect(hebrewAbbreviationMatchesWords('תקמח', ['תשובה', 'קמח']), isFalse);
      expect(hebrewAbbreviationMatchesWords('שמה', ['שאלה', 'מה']), isFalse);
    });

    test('ראשי תיבות של חלקי הטור נשארים', () {
      for (final (token, words) in [
        ('יוד', ['יורה', 'דעה']),
        ('אוח', ['אורח', 'חיים']),
        ('חומ', ['חושן', 'משפט']),
        ('אהע', ['אבן', 'העזר']),
      ]) {
        expect(readsAsHebrewNumber(token), isFalse, reason: token);
        expect(hebrewAbbreviationMatchesWords(token, words), isTrue);
      }
    });

    test('בחלק שאין בו תשובה תקמח לא נמצאת "תשובה קמח"', () async {
      final repo = await _rashbaPartD();
      const title = 'שו"ת הרשב"א חלק ד';
      expect(
        await repo.getTocEntriesForReference(
          1,
          title,
          queryTokens: const ['תקמח'],
        ),
        isEmpty,
      );
      final toc = await repo.getTocEntriesForReference(
        1,
        title,
        queryTokens: const ['קמח'],
      );
      expect(toc.map((e) => e['reference']), ['$title תשובה קמח']);
    });
  });

  group('כרך אחר של החיבור אינו תוצאה (#7181)', () {
    tearDown(resetSeededLibrary);

    test('הכרכים שבשאילתה ובכותרת', () {
      expect(findRefVolumeNumbers(['שות', 'הרשבא', 'חלק', 'ד']), {'חלק': 4});
      expect(findRefVolumeNumbers(['רשבא', 'חלק', 'ראשון', 'תקמח']), {
        'חלק': 1,
      });
      expect(findRefVolumeNumbers(['מועדים', 'וזמנים', 'כרך', 'ב']), {
        'כרך': 2,
      });
      expect(findRefVolumeNumbers(['חלק', 'יורה', 'דעה']), isEmpty);
    });

    const partA = (id: 8623, title: 'שו״ת הרשב״א חלק א', acronyms: ['רשבא']);
    const partD = (
      id: 5749,
      title: 'שו"ת הרשב"א חלק ד',
      acronyms: ['רשבא', 'רשבא חלק ד'],
    );
    const tocEntries = {
      8623: [
        {
          'reference': 'שו״ת הרשב״א חלק א סימן תקמח',
          'segment': 1094,
          'level': 2,
        },
      ],
      5749: [
        {'reference': 'שו"ת הרשב"א חלק ד תשובה א', 'segment': 2, 'level': 1},
      ],
    };

    for (final query in [
      'רשב"א חלק א תקמ"ח',
      'שו"ת הרשב"א חלק א סימן תקמח',
    ]) {
      test('"$query" אינו מביא את חלק ד', () async {
        seedLibrary(const [partD, partA]);
        final refs = await buildFindRefRepo(
          tocEntries: tocEntries,
        ).findRefs(query);

        expect(refs.first.reference, 'שו״ת הרשב״א חלק א סימן תקמח');
        expect(refs.map((r) => r.bookId), isNot(contains(5749)));
      });
    }

    test('בלי החלק המבוקש בספרייה, הכרך האחר נשאר', () async {
      seedLibrary(const [partD]);
      final refs = await buildFindRefRepo(
        tocEntries: tocEntries,
      ).findRefs('רשב"א חלק א');

      expect(refs.map((r) => r.bookId), contains(5749));
    });
  });
}
