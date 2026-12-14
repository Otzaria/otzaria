import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/text_book/utils/inline_section_markers.dart';
import 'package:path/path.dart' as path;
import 'package:sqlite3/sqlite3.dart' as sqlite3;

const _title = 'בראשית';
const _categoryId = 2;
const _bookId = 1;
const _section = InlineSectionHeadingKind.section;
const _aliyah = InlineSectionHeadingKind.aliyah;

/// תחילת בראשית כמו במסד (ספרייה v41): כותרת ספר, כותרת פרק, ופסוקים.
const _lines = [
  '<h1>בראשית</h1>', // 0
  '<h2>פרק א</h2>', // 1
  'בְּרֵאשִׁית בָּרָא אֱלֹהִים אֵת הַשָּׁמַיִם וְאֵת הָאָרֶץ', // 2 — פרשת בראשית, ראשון
  'וְהָאָרֶץ הָיְתָה תֹהוּ וָבֹהוּ', // 3
  '<h2>פרק ב</h2>', // 4
  'וַיְכֻלּוּ הַשָּׁמַיִם וְהָאָרֶץ וְכָל צְבָאָם', // 5
  'וַיְהִי עֶרֶב וַיְהִי בֹקֶר יוֹם הַשִּׁשִּׁי', // 6 — שני
  'אֵלֶּה תוֹלְדוֹת נֹחַ', // 7 — פרשת נח, ראשון
];

/// מבנה `Parasha` כפי שהמחולל כותב אותו: פרשה ברמה 0, והעליות ילדיה ברמה 1.
const _entries = [
  (1, 'בראשית', 2, 0, 1),
  (2, 'ראשון', 2, 1, 0),
  (3, 'שני', 6, 1, 0),
  (4, 'נח', 7, 0, 1),
  (5, 'ראשון', 7, 1, 0),
];

String _createDb(Directory dir) {
  final dbPath = path.join(dir.path, 'bereshit.db');
  final db = sqlite3.sqlite3.open(dbPath);
  try {
    db.execute(
      'CREATE TABLE book (id INTEGER PRIMARY KEY, title TEXT, '
      'categoryId INTEGER, totalLines INTEGER)',
    );
    db.execute(
      'CREATE TABLE line (id INTEGER PRIMARY KEY NOT NULL, '
      'bookId INTEGER NOT NULL, lineIndex INTEGER NOT NULL, '
      'content TEXT NOT NULL, heRef TEXT, tocEntryId INTEGER, '
      'charCount INTEGER NOT NULL DEFAULT 0)',
    );
    db.execute('CREATE TABLE tocText (id INTEGER PRIMARY KEY, text TEXT)');
    db.execute(
      'CREATE TABLE alt_toc_structure (id INTEGER PRIMARY KEY, '
      'bookId INTEGER, key TEXT)',
    );
    db.execute(
      'CREATE TABLE alt_toc_entry (id INTEGER PRIMARY KEY, '
      'structureId INTEGER, textId INTEGER, lineId INTEGER, '
      'level INTEGER, hasChildren INTEGER)',
    );
    db.execute('INSERT INTO book VALUES (?, ?, ?, ?)', [
      _bookId,
      _title,
      _categoryId,
      _lines.length,
    ]);
    for (var i = 0; i < _lines.length; i++) {
      db.execute(
        'INSERT INTO line (id, bookId, lineIndex, content) VALUES (?, ?, ?, ?)',
        [100 + i, _bookId, i, _lines[i]],
      );
    }
    db.execute("INSERT INTO alt_toc_structure VALUES (1, ?, 'Parasha')", [
      _bookId,
    ]);
    for (final (id, label, line, level, hasChildren) in _entries) {
      db.execute('INSERT INTO tocText VALUES (?, ?)', [id, label]);
      db.execute('INSERT INTO alt_toc_entry VALUES (?, 1, ?, ?, ?, ?)', [
        id,
        id,
        100 + line,
        level,
        hasChildren,
      ]);
    }
  } finally {
    db.close();
  }
  return dbPath;
}

void main() {
  late Directory tempDir;
  late String dbPath;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('otzaria_aliyot');
    dbPath = _createDb(tempDir);
  });

  tearDown(() => tempDir.deleteSync(recursive: true));

  group('ציון העליות בגוף החומש (issue #7144)', () {
    test('כל עלייה מוצגת בתחילתה, מתחת לכותרת הפרשה שהיא פותחת', () {
      final marks = DatabaseLibraryProvider.loadInlineSectionMarksForTesting(
        dbPath: dbPath,
        bookTitle: _title,
        categoryId: _categoryId,
      );

      expect(marks.headings, {
        // הפרשה והעלייה הראשונה מעוגנות באותו פסוק — מעל כותרת הפרק שלפניו.
        1: [
          (label: 'פרשת בראשית', kind: _section),
          (label: 'ראשון', kind: _aliyah),
        ],
        6: [(label: 'שני', kind: _aliyah)],
        7: [
          (label: 'פרשת נח', kind: _section),
          (label: 'ראשון', kind: _aliyah),
        ],
      });
      expect(marks.markers, isEmpty);
    });

    test('רק עלייה מסומנת כציון עדין גם כשכותרת נושא נושאת את שמה', () {
      final db = sqlite3.sqlite3.open(dbPath);
      try {
        db.execute("INSERT INTO alt_toc_structure VALUES (2, ?, 'Topic')", [
          _bookId,
        ]);
        db.execute(
          'INSERT INTO alt_toc_entry VALUES (6, 2, 2, 103, 0, 0), '
          '(7, 2, 3, 106, 0, 0)',
        );
      } finally {
        db.close();
      }
      final marks = DatabaseLibraryProvider.loadInlineSectionMarksForTesting(
        dbPath: dbPath,
        untrusted: true,
        bookTitle: _title,
        categoryId: _categoryId,
      );

      expect(
        sectionHeadingsHtml(marks.headings[1]!),
        '<h3 class="$kSectionHeadingClass">פרשת בראשית</h3>'
        '<h3 class="$kSectionHeadingClass aliyah-heading">ראשון</h3>',
      );
      expect(
        sectionHeadingsHtml(marks.headings[3]!),
        '<h3 class="$kSectionHeadingClass">ראשון</h3>',
      );
      expect(
        sectionHeadingsHtml(marks.headings[6]!),
        '<h3 class="$kSectionHeadingClass">שני</h3>'
        '<h3 class="$kSectionHeadingClass aliyah-heading">שני</h3>',
      );
    });

    test('ילד ברמה 1 שאינו שם עלייה אינו מוזרק', () {
      final db = sqlite3.sqlite3.open(dbPath);
      try {
        db.execute("UPDATE tocText SET text = 'ענייני יום שני' WHERE id = 3");
      } finally {
        db.close();
      }

      final marks = DatabaseLibraryProvider.loadInlineSectionMarksForTesting(
        dbPath: dbPath,
        bookTitle: _title,
        categoryId: _categoryId,
      );

      expect(marks.headings.containsKey(6), isFalse);
    });

    for (final (source, label, lineIndex, content) in const [
      (
        'ויקרא כה, יג',
        'שני',
        5,
        '(יג) בִּשְׁנַ֥ת הַיּוֹבֵ֖ל הַזֹּ֑את תָּשֻׁ֕בוּ אִ֖ישׁ אֶל־אֲחֻזָּתֽוֹ׃',
      ),
      (
        'במדבר ז, מב',
        'שישי',
        6,
        '(מב) בַּיּוֹם֙ הַשִּׁשִּׁ֔י נָשִׂ֖יא לִבְנֵ֣י גָ֑ד אֶלְיָסָ֖ף בֶּן־דְּעוּאֵֽל׃',
      ),
      ('מילה מודגשת בפני עצמה', 'שני', 6, '<b>שִׁנּוּי</b> וְהָאָרֶץ'),
    ]) {
      test('ציון העלייה נשמר מול טקסט דומה במקור ($source)', () {
        final db = sqlite3.sqlite3.open(dbPath);
        try {
          db.execute('UPDATE tocText SET text = ? WHERE id = 3', [label]);
          db.execute('UPDATE line SET content = ? WHERE lineIndex = ?', [
            content,
            lineIndex,
          ]);
        } finally {
          db.close();
        }
        final marks = DatabaseLibraryProvider.loadInlineSectionMarksForTesting(
          dbPath: dbPath,
          bookTitle: _title,
          categoryId: _categoryId,
        );

        expect(marks.headings[6], [(label: label, kind: _aliyah)]);
      });
    }

    test('ציון עלייה מודפס בראש הפסוק אינו מוכפל', () {
      final db = sqlite3.sqlite3.open(dbPath);
      try {
        db.execute('UPDATE line SET content = ? WHERE lineIndex = 6', [
          '<small>שֵׁנִי</small> ${_lines[6]}',
        ]);
      } finally {
        db.close();
      }
      final marks = DatabaseLibraryProvider.loadInlineSectionMarksForTesting(
        dbPath: dbPath,
        bookTitle: _title,
        categoryId: _categoryId,
      );

      expect(marks.headings.containsKey(6), isFalse);
    });
  });
}
