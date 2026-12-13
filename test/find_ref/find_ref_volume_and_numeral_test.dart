import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';

import 'support/seeded_reference_library.dart';

Future<SeforimRepository> _bookWithToc(
  String title,
  List<String> headings,
) async {
  final dir = await Directory.systemTemp.createTemp('otzaria_reference_toc');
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
    "VALUES(1,1,1,?,4,'/b.txt','txt')",
    [title],
  );
  for (final (index, text) in [title, ...headings].indexed) {
    final id = index + 1;
    db.execute(
      'INSERT INTO line(id,bookId,lineIndex,content) VALUES(?,1,?,?)',
      [id + 100, id, text],
    );
    db.execute('INSERT INTO tocText(id,text) VALUES(?,?)', [id, text]);
    db.execute(
      'INSERT INTO tocEntry(id,bookId,parentId,textId,level,lineId) '
      'VALUES(?,1,?,?,?,?)',
      [id, index == 0 ? null : 1, id, index == 0 ? 0 : 1, id + 100],
    );
  }
  final seforim = SeforimRepository(database);
  await seforim.ensureInitialized();
  return seforim;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('מספר עברי אינו ראשי תיבות (#7180)', () {
    test('מספרים עבריים תקינים גם מעל ארבע מאות', () {
      expect(readsAsHebrewNumber('תקמח'), isTrue);
      expect(readsAsHebrewNumber('תתקה'), isTrue);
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
      const title = 'שו"ת הרשב"א חלק ד';
      final repo = await _bookWithToc(title, ['תשובה א', 'תשובה קמח']);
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

    test(
      'מספר אינו מחליף את מספר הכותרת, וקיצור שם כותרת עדיין נמצא',
      () async {
        const title = 'מאור ושמש';
        final repo = await _bookWithToc(title, ['שבת נחמו', 'שער מה']);
        final named = await repo.getTocEntriesForReference(
          1,
          title,
          queryTokens: const ['שנח'],
        );
        expect(named.map((e) => e['reference']), ['$title שבת נחמו']);
        expect(
          await repo.getTocEntriesForReference(
            1,
            title,
            queryTokens: const ['שמה'],
          ),
          isEmpty,
        );
      },
    );
  });

  group('כרך אחר של החיבור אינו תוצאה (#7181)', () {
    tearDown(resetSeededLibrary);

    test('הכרכים שבשאילתה ובכותרת', () {
      expect(findRefVolumes(['שות', 'הרשבא', 'חלק', 'ד']), [
        (unit: 'חלק', number: 4, index: 2),
      ]);
      expect(findRefVolumes(['רשבא', 'חלק', 'ראשון', 'תקמח']), [
        (unit: 'חלק', number: 1, index: 1),
      ]);
      expect(findRefVolumes(['מועדים', 'וזמנים', 'כרך', '2', 'חלק', 'חי']), [
        (unit: 'כרך', number: 2, index: 2),
        (unit: 'חלק', number: 18, index: 4),
      ]);
      expect(findRefVolumes(['חלק', 'יורה', 'דעה']), isEmpty);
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

    test('תבואות השדה: חלק שני פנימי נמצא גם כשיש ספר בשם חלק ב', () async {
      seedLibrary(const [
        (id: 7844, title: 'תבואות השדה חלק ב', acronyms: ['תבואות השדה ח"ב']),
        (id: 8263, title: 'תבואות השדה חלק ה', acronyms: []),
      ]);
      const internal = 'תבואות השדה חלק ה חלק שני';
      final refs = await buildFindRefRepo(
        tocEntries: const {
          8263: [
            {'reference': internal, 'segment': 450, 'level': 2},
          ],
        },
      ).findRefs('תבואות השדה חלק שני');

      expect(refs.map((r) => r.reference), contains(internal));
    });
  });
}
