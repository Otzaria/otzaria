import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/printing/printing_helpers.dart';
import 'package:otzaria/text_book/utils/inline_section_markers.dart';
import 'package:otzaria/user_content_import/repository/user_alt_toc_repository.dart';
import 'package:otzaria/user_content_import/repository/user_content_repository.dart';
import 'package:otzaria/user_content_import/services/user_headings_builder.dart';
import 'package:otzaria/user_content_import/services/user_import_parser.dart';
import 'package:path/path.dart' as p;

const _section = InlineSectionHeadingKind.section;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late MyDatabase db;
  late UserAltTocRepository reader;
  late int bookId;

  UserAltTocEntryData entry(
    String text, {
    int level = 1,
    int? line,
    int? parent,
    bool hasChildren = false,
  }) => UserAltTocEntryData(
    level: level,
    text: text,
    lineIndex: line,
    parentIndex: parent,
    hasChildren: hasChildren,
    isLastChild: false,
  );

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('otzaria_user_alt_toc');
    db = MyDatabase.withPath(p.join(tempDir.path, 'user_books.db'));
    final raw = await db.database;
    raw.execute("INSERT INTO source (name) VALUES ('external')");
    raw.execute(
      'INSERT INTO book (categoryId, sourceId, title, filePath, fileType) '
      "VALUES (7, 1, 'ספר', '/books/ספר.txt', 'txt')",
    );
    bookId = raw.lastInsertRowId;
    reader = UserAltTocRepository(db);

    // מקור אחר עם מבנה באותו שם — נדרס כולו בכתיבה שאחריו.
    await UserContentRepository(db).replaceBookHeadings(bookId, [
      UserAltTocStructureData(
        key: 'Simanim',
        heTitle: 'סימנים',
        entries: [entry('ישן', line: 0), entry('ישן ב', line: 1)],
      ),
    ], source: 'other');
    await UserContentRepository(db).replaceBookHeadings(
      bookId,
      [
        UserAltTocStructureData(
          key: 'Simanim',
          heTitle: 'סימנים',
          entries: [
            entry('חלק א', hasChildren: true),
            entry('סימן א', level: 2, line: 2, parent: 0),
            entry('סימן ב', level: 2, line: 5, parent: 0),
          ],
        ),
        UserAltTocStructureData(
          key: 'Topic',
          heTitle: 'נושאים',
          entries: [entry('הלכות שבת', line: 5)],
        ),
      ],
      source: 'test',
    );
  });

  tearDown(() async {
    db.close();
    await tempDir.delete(recursive: true);
  });

  test('מזהה את הספר לפי נתיב הקובץ, ובלעדיו לפי כותרת וקטגוריה', () async {
    expect(
      await reader.bookId(title: 'אחר', filePath: '/books/ספר.txt'),
      bookId,
    );
    expect(await reader.bookId(title: 'ספר', categoryId: 7), bookId);
    expect(await reader.bookId(title: 'ספר', categoryId: 8), isNull);
  });

  test('מבני הספר מסומנים כאישיים ובסדר הקובץ', () async {
    final structures = await reader.structures(bookId);

    expect(structures.map((s) => s.heTitle), ['סימנים', 'נושאים']);
    expect(structures.every((s) => s.isUserBook), isTrue);
  });

  test('כתיבה חוזרת של מבנה בשם זהה אינה משאירה ערכים יתומים', () async {
    final raw = await db.database;
    final entries = raw.select('SELECT COUNT(*) AS n FROM user_alt_toc_entry');

    expect(entries.single['n'], 4);
  });

  test('קישור כותרת-אב בלי שורה מוביל לשורת הצאצא הראשון', () async {
    final structure = (await reader.structures(bookId)).first;
    final entries = await reader.entries(structure.id);

    final links = await reader.linksForEntry(structure.id, entries.first.id);

    expect(links.single.path2, 'ספר');
    expect(links.single.index2, 3);
    expect(links.single.targetIsUserBook, isTrue);
  });

  test('שורות הכותרות להדפסה נושאות את רמת הערך', () async {
    final structure = (await reader.structures(bookId)).first;

    final rows = await reader.entriesWithLineIndex(structure.id);
    final headers = buildAltHeaderEntries(rows);

    expect([for (final h in headers) (h.index, h.level)], [(2, 2), (5, 2)]);
  });

  test('בשורה משותפת ההורה קודם לילד גם כשהילד נכתב קודם', () async {
    final structure = (await reader.structures(bookId)).first;
    final raw = await db.database;
    for (final (level, text) in [(2, 'סימן ג'), (1, 'חלק ב')]) {
      raw.execute(
        'INSERT INTO user_alt_toc_entry '
        '(structureId, level, text, lineIndex, isLastChild, hasChildren) '
        'VALUES (?, ?, ?, 8, 0, 0)',
        [structure.id, level, text],
      );
    }

    final rows = await reader.entriesWithLineIndex(structure.id);
    final headers = buildAltHeaderEntries(rows);

    expect(
      [for (final h in headers) (h.index, h.level)],
      [
        (2, 2),
        (5, 2),
        (8, 1),
        (8, 2),
      ],
    );
  });

  test('הכותרת הפעילה היא האחרונה שנפתחת בשורה או לפניה', () async {
    final structure = (await reader.structures(bookId)).first;
    final entries = await reader.entries(structure.id);

    expect(await reader.entryForLine(structure.id, 0), isNull);
    expect(await reader.entryForLine(structure.id, 3), entries[1].id);
    expect(await reader.entryForLine(structure.id, 9), entries[2].id);
  });

  test(
    'סימני חלוקה נלקחים מהעלים, וכותרת נושא גלויה בטקסט אינה מוזרקת',
    () async {
      final rows = await reader.inlineSectionRows(bookId);

      expect(rows.markers, {2: 'סימן א', 5: 'סימן ב'});
      expect(
        buildSectionHeadings(rows.headings, (i) => i == 5 ? 'טקסט' : null),
        {
          5: [(label: 'הלכות שבת', kind: _section)],
        },
      );
      expect(
        buildSectionHeadings(
          rows.headings,
          (i) => i == 5 ? 'הלכות שבת ודיניה' : null,
        ),
        isEmpty,
      );
    },
  );

  test('כותרת נושא של ספר אישי בשם ראשון נשארת כותרת רגילה', () async {
    await UserContentRepository(db).replaceBookHeadings(bookId, [
      UserAltTocStructureData(
        key: 'Topic',
        heTitle: 'נושאים',
        entries: [entry('ראשון', line: 5)],
      ),
    ], source: 'first-topic');

    final rows = await reader.inlineSectionRows(bookId);
    final headings = buildSectionHeadings(rows.headings, (_) => 'טקסט');

    expect(headings[5], [(label: 'ראשון', kind: _section)]);
  });

  test('פרשות מוזרקות ככותרת "פרשת…" ברמה העליונה בלבד', () async {
    await UserContentRepository(db).replaceBookHeadings(bookId, [
      UserAltTocStructureData(
        key: 'Parasha',
        heTitle: 'פרשות',
        entries: [
          entry('ויצא', line: 3, hasChildren: true),
          entry('עליה א', level: 2, line: 3, parent: 0),
          entry('פרשת וישלח', line: 7),
          entry('הקדמה', line: 0),
        ],
      ),
    ], source: 'parasha');

    final rows = await reader.inlineSectionRows(bookId);

    expect(
      [
        for (final h in rows.headings)
          if (h.label.startsWith('פרשת')) (h.lineIndex, h.label),
      ],
      [(3, 'פרשת ויצא'), (7, 'פרשת וישלח')],
    );
    expect(rows.headings.map((h) => h.label), isNot(contains('עליה א')));
    expect(rows.headings.map((h) => h.label), isNot(contains('הקדמה')));
  });
  test('פרשה קיימת בלי שורה מוזרקת בשורת הצאצא הראשון', () async {
    await UserContentRepository(db).replaceBookHeadings(bookId, [
      UserAltTocStructureData(
        key: 'פרשות',
        heTitle: 'פרשות',
        entries: [
          entry('ויצא', hasChildren: true),
          entry('פתיחה', level: 2, parent: 0, hasChildren: true),
          entry('חלק ראשון', level: 3, line: 6, parent: 1),
          entry('עליה ב', level: 2, line: 12, parent: 0),
        ],
      ),
    ], source: 'legacy');

    final structure = (await reader.structures(bookId))
        .singleWhere((structure) => structure.heTitle == 'פרשות');
    final first = (await reader.entries(structure.id)).first;
    final target = (await reader.linksForEntry(structure.id, first.id)).single;
    final rows = await reader.inlineSectionRows(bookId);

    expect(structure.key, 'Parasha');
    expect(target.index2, 7);
    expect(
      rows.headings,
      contains((lineIndex: 6, label: 'פרשת ויצא', kind: _section)),
    );
  });

  test('ייבוא פרשות ממקור אחר מחליף גם את המבנה במפתח הישן', () async {
    final writer = UserContentRepository(db);
    await writer.replaceBookHeadings(bookId, [
      UserAltTocStructureData(
        key: 'פרשות',
        heTitle: 'פרשות',
        entries: [entry('ויצא', line: 6)],
      ),
    ], source: 'old-file.csv');
    final oldStructure = (await reader.structures(bookId))
        .singleWhere((structure) => structure.heTitle == 'פרשות');

    await writer.replaceBookHeadings(bookId, [
      UserAltTocStructureData(
        key: 'Parasha',
        heTitle: 'פרשות',
        entries: [entry('וישלח', line: 10)],
      ),
    ], source: 'new-file.csv');

    final structures = (await reader.structures(bookId))
        .where((structure) => structure.heTitle == 'פרשות');
    expect(structures, hasLength(1));
    expect(await reader.entries(oldStructure.id), isEmpty);
    final rows = await reader.inlineSectionRows(bookId);
    expect(
      rows.headings,
      contains((lineIndex: 10, label: 'פרשת וישלח', kind: _section)),
    );
    expect(
      rows.headings,
      isNot(contains((lineIndex: 6, label: 'פרשת ויצא', kind: _section))),
    );
  });

  // המשך ל-#8305: 'כותרות' בלי עמודת מבנה ו-'כותרות' שנכתב בעמודה נשמרים
  // במפתחות שונים, אבל שמם בלשונית אחד — ולכן ממקור אחר הם עדיין דורסים זה את זה.
  test('"כותרות" עם שם ובלי שם ממקורות שונים הם מבנה אחד', () async {
    final writer = UserContentRepository(db);
    final parsed = {
      for (final csv in [
        'כותרת,שורה\nבלי שם,1\n',
        'מבנה,כותרת,שורה\nכותרות,עם שם,3\n',
      ])
        csv: UserHeadingsBuilder.build(
          UserImportParser.parseHeadings(csv, requireBook: false).rows,
          List.generate(5, (i) => 'שורה $i'),
        ).structures.single,
    }.values.toList();

    for (final order in [parsed, parsed.reversed.toList()]) {
      await writer.replaceBookHeadings(bookId, [order[0]], source: 'a.csv');
      await writer.replaceBookHeadings(bookId, [order[1]], source: 'b.csv');

      final structures = (await reader.structures(
        bookId,
      )).where((structure) => structure.heTitle == 'כותרות').toList();
      expect(structures, hasLength(1));
      expect(structures.single.key, order[1].key);
      expect(
        (await reader.entries(structures.single.id)).map((e) => e.text),
        [order[1].entries.single.text],
      );
    }
  });

  test('מזהה מפורש מאמת כותרת ולא נופל לנתיב או לספר אחר באותו שם', () async {
    final raw = await db.database;
    raw.execute(
      "INSERT INTO book (categoryId, sourceId, title, filePath, fileType) "
      "VALUES (8, 1, 'ספר', '/books/other.txt', 'txt')",
    );
    final other = raw.lastInsertRowId;
    expect(await reader.bookId(id: bookId, title: 'ספר'), bookId);
    expect(await reader.bookId(id: other, title: 'ספר'), other);
    expect(
      await reader.bookId(id: 99999, title: 'ספר', filePath: '/books/ספר.txt'),
      isNull,
    );
    expect(await reader.bookId(id: bookId, title: 'אחר'), isNull);
  });

  test('ספר ללא מבנה פרשות אינו מקבל שם של סימן או נושא', () async {
    expect(await reader.parashaLabelsForLines(bookId, [2, 5]), isEmpty);
  });

  test('פרשה נלקחת מהשורש גם כשהעלה הוא עלייה באותו פרק', () async {
    await UserContentRepository(db).replaceBookHeadings(bookId, [
      UserAltTocStructureData(
        key: 'Parasha',
        heTitle: 'פרשות',
        entries: [
          entry('בראשית', line: 0, hasChildren: true),
          entry('שביעי', level: 2, line: 140, parent: 0),
          entry('נח', line: 153, hasChildren: true),
          entry('ראשון', level: 2, line: 153, parent: 2),
          entry('ויחי', line: 1455),
        ],
      ),
    ], source: 'test');
    expect(await reader.parashaLabelsForLines(bookId, [0, 152, 153, 1532]), {
      0: 'פרשת בראשית',
      152: 'פרשת בראשית',
      153: 'פרשת נח',
      1532: 'פרשת ויחי',
    });
  });

  test('שורש ברמה אפס בלי שורה יורש צאצא ונשמר מפתח הפרשות הישן', () async {
    await UserContentRepository(db).replaceBookHeadings(bookId, [
      UserAltTocStructureData(
        key: 'פרשות',
        heTitle: 'פרשות',
        entries: [
          entry('נח', level: 0, hasChildren: true),
          entry('ראשון', level: 1, line: 153, parent: 0),
        ],
      ),
    ], source: 'legacy');
    expect(await reader.parashaLabelsForLines(bookId, [-1, 152, 153, 154]), {
      153: 'פרשת נח',
      154: 'פרשת נח',
    });
  });

  test('שורש שאינו פרשה אינו יורש את הפרשה שלפניו', () async {
    await UserContentRepository(db).replaceBookHeadings(bookId, [
      UserAltTocStructureData(
        key: 'Parasha',
        heTitle: 'פרשות',
        entries: [
          entry('נח', line: 153),
          entry('נספח', line: 180),
        ],
      ),
    ], source: 'test');
    expect(await reader.parashaLabelsForLines(bookId, [179, 180]), {
      179: 'פרשת נח',
    });
  });

  test('מעגל והורה חסר אינם מנחשים פרשה או נתקעים', () async {
    await UserContentRepository(db).replaceBookHeadings(bookId, [
      UserAltTocStructureData(
        key: 'Parasha',
        heTitle: 'פרשות',
        entries: [
          entry('נח', line: 153),
          entry('ראשון', level: 2, line: 160),
          entry('שני', level: 2, line: 170),
        ],
      ),
    ], source: 'test');
    final structure = (await reader.structures(bookId))
        .singleWhere((structure) => structure.key == 'Parasha');
    final rows = await reader.entriesWithLineIndex(structure.id);
    final raw = await db.database;
    raw.execute('PRAGMA foreign_keys = OFF');
    raw.execute('UPDATE user_alt_toc_entry SET parentId = ? WHERE id = ?', [
      rows[1].id,
      rows[1].id,
    ]);
    raw.execute(
      'UPDATE user_alt_toc_entry SET parentId = 999999 WHERE id = ?',
      [
        rows[2].id,
      ],
    );
    expect(await reader.parashaLabelsForLines(bookId, [160, 170]), isEmpty);
  });

  test('הורה במבנה אחר אינו משמש פרשה של המבנה הנוכחי', () async {
    await UserContentRepository(db).replaceBookHeadings(bookId, [
      UserAltTocStructureData(
        key: 'Parasha',
        heTitle: 'פרשות',
        entries: [entry('ראשון', level: 2, line: 153)],
      ),
      UserAltTocStructureData(
        key: 'Topic',
        heTitle: 'נושאים',
        entries: [entry('פרשת נח', line: 153)],
      ),
    ], source: 'test');
    final structures = await reader.structures(bookId);
    final parasha = structures.singleWhere((s) => s.key == 'Parasha');
    final topic = structures.singleWhere((s) => s.key == 'Topic');
    final child = (await reader.entries(parasha.id)).single.id;
    final parent = (await reader.entries(topic.id)).single.id;
    final raw = await db.database;
    raw.execute('UPDATE user_alt_toc_entry SET parentId = ? WHERE id = ?', [
      parent,
      child,
    ]);
    expect(await reader.parashaLabelsForLines(bookId, [153]), isEmpty);
  });

  test('בקשה גדולה וכפולה אינה משנה את גבולות הפרשות', () async {
    await UserContentRepository(db).replaceBookHeadings(bookId, [
      UserAltTocStructureData(
        key: 'Parasha',
        heTitle: 'פרשות',
        entries: [entry('בראשית', line: 0), entry('נח', line: 153)],
      ),
    ], source: 'test');
    final indices = List.generate(1001, (i) => i);
    expect(
      await reader.parashaLabelsForLines(bookId, [...indices, 153, -1]),
      {
        for (final i in indices) i: i < 153 ? 'פרשת בראשית' : 'פרשת נח',
      },
    );
  });
  test('שמות שונים אינם דורסים זה את זה גם כשאחד הוא Headings', () async {
    List<UserAltTocStructureData> build(String rows) {
      final parsed = UserImportParser.parseHeadings(
        'מבנה,כותרת,שורה\n$rows',
        requireBook: false,
      );
      return UserHeadingsBuilder.build(parsed.rows, ['א', 'ב']).structures;
    }

    final repo = UserContentRepository(db);
    for (final hebrewFirst in [true, false]) {
      await repo.replaceBookHeadings(bookId, [], source: 'hebrew');
      await repo.replaceBookHeadings(bookId, [], source: 'english');
      Future<void> writeHebrew() => repo.replaceBookHeadings(
        bookId,
        build('כותרות,פרק א,1\n'),
        source: 'hebrew',
      );
      Future<void> writeEnglish() => repo.replaceBookHeadings(
        bookId,
        build('Headings,פרק ב,2\n'),
        source: 'english',
      );
      if (hebrewFirst) {
        await writeHebrew();
        await writeEnglish();
      } else {
        await writeEnglish();
        await writeHebrew();
      }
      await writeHebrew();
      await writeEnglish();
      final structures = (await reader.structures(bookId))
          .where((s) => s.heTitle == 'כותרות' || s.heTitle == 'Headings')
          .toList();
      expect(
        structures.map((s) => s.heTitle),
        unorderedEquals(['כותרות', 'Headings']),
      );
      expect(structures.map((s) => s.key).toSet(), hasLength(2));
      expect(
        structures.singleWhere((s) => s.heTitle == 'Headings').key,
        'Headings',
      );
      for (final structure in structures) {
        final entries = await reader.entries(structure.id);
        expect(entries, hasLength(1));
        expect(
          entries.single.text,
          structure.heTitle == 'כותרות' ? 'פרק א' : 'פרק ב',
        );
      }
    }
    await repo.replaceBookHeadings(
      bookId,
      build('כותרות,פרק א,1\nHeadings,פרק ב,2\n'),
      source: 'both',
    );
    final structures = (await reader.structures(bookId))
        .where((s) => s.heTitle == 'כותרות' || s.heTitle == 'Headings');
    expect(structures, hasLength(2));
  });
  test('גם שמות משתמש הזהים למפתחות חלופיים נשמרים בייבוא חוזר', () async {
    final names = [
      'כותרות',
      'Headings',
      'Headings:כותרות',
      'Headings:כותרות:כותרות',
      'Headings:כותרות:כותרות:2',
    ];
    final repo = UserContentRepository(db);
    for (final order in [names, names.reversed.toList()]) {
      final parsed = UserImportParser.parseHeadings(
        'מבנה,כותרת,שורה\n${order.map((name) => '$name,פרק,1').join('\n')}',
        requireBook: false,
      );
      final built = UserHeadingsBuilder.build(parsed.rows, ['א']);
      for (var i = 0; i < 2; i++) {
        await repo.replaceBookHeadings(
          bookId,
          built.structures,
          source: 'many',
        );
        final structures = (await reader.structures(bookId))
            .where((s) => names.contains(s.heTitle))
            .toList();
        expect(structures.map((s) => s.heTitle), unorderedEquals(names));
        expect(structures.map((s) => s.key).toSet(), hasLength(names.length));
        expect(
          structures.singleWhere((s) => s.heTitle == 'Headings').key,
          'Headings',
        );
        for (final structure in structures) {
          expect(await reader.entries(structure.id), hasLength(1));
        }
      }
    }
  });
}
