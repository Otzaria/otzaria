import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/cache_database_holder.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/missing_link_file_log.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show getTitleFromPath;
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/find_ref/repository/find_ref_db_isolate.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/library/models/library.dart' as library_models;
import 'package:otzaria/library/view/library_browser.dart';
import 'package:otzaria/migration/models/author.dart';
import 'package:otzaria/migration/models/book.dart' as migration_models;
import 'package:otzaria/migration/models/category.dart' as migration_models;
import 'package:otzaria/migration/models/line.dart' as migration_models;
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/pdf_book/utils/pdf_links_window.dart';
import 'package:otzaria/printing/printing_helpers.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/utils/link_preview_utils.dart';
import 'package:path/path.dart' as path;
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../test_helpers/memory_cache_provider.dart';

/// בונה DOCX מינימלי תקין (ZIP עם word/document.xml) המכיל פסקה אחת.
Uint8List _buildMinimalDocx(String paragraphText) {
  final documentXml = utf8.encode('''
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:body>
    <w:p>
      <w:r>
        <w:t>$paragraphText</w:t>
      </w:r>
    </w:p>
  </w:body>
</w:document>''');
  final archive = Archive()
    ..addFile(
      ArchiveFile('word/document.xml', documentXml.length, documentXml),
    );
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DatabaseLibraryProvider', () {
    setUp(() async {
      await Settings.init(cacheProvider: MemoryCacheProvider());
    });

    test(
      'getLinksForBookRange זורק כשהמסד סגור — לא רשימה ריקה שנשמרת כחלון מכוסה '
      '(issue #1216)',
      () async {
        final provider = DatabaseLibraryProvider.instance;
        await provider.sqliteProvider.dispose();
        await expectLater(
          provider.getLinksForBookRange(
            'ספר',
            1,
            'txt',
            startLineIndex: 0,
            endLineIndex: 10,
          ),
          throwsStateError,
        );
      },
    );

    test('shouldIncludeBookByPath מסנן ספרי תלמוד בבלי כשהתיקייה חסרה', () {
      final filePath = path.join(
        '/library',
        'Otzaria',
        DatabaseConstants.talmudBavliFolderName,
        'ברכות א.pdf',
      );

      expect(
        DatabaseLibraryProvider.shouldIncludeBookByPath(
          filePath,
          hasTalmudBavliDirectory: false,
          talmudBavliDirectoryPath: path.join(
            '/library',
            'Otzaria',
            DatabaseConstants.talmudBavliFolderName,
          ),
        ),
        isFalse,
      );
    });

    test('shouldIncludeBookByPath משאיר קבצים אחרים גם כשהתיקייה חסרה', () {
      final otherFilePath = path.join(
        '/library',
        'Otzaria',
        'משנה',
        'פאה.txt',
      );

      expect(
        DatabaseLibraryProvider.shouldIncludeBookByPath(
          otherFilePath,
          hasTalmudBavliDirectory: false,
          talmudBavliDirectoryPath: path.join(
            '/library',
            'Otzaria',
            DatabaseConstants.talmudBavliFolderName,
          ),
        ),
        isTrue,
      );
    });

    test('isTalmudBavliFilePath מזהה נתיב מתוך התיקייה הייעודית', () {
      final filePath = path.join(
        '/library',
        'ספריה-מותאמת',
        DatabaseConstants.talmudBavliFolderName,
        'שבת ב.pdf',
      );

      expect(
        DatabaseConstants.isTalmudBavliFilePath(
          filePath,
          libraryPath: '/library',
          folderName: 'ספריה-מותאמת',
        ),
        isTrue,
      );
    });

    test(
      'getTalmudBavliDirectoryPath מחזיר נתיב ליד ה-DB גם בלי תיקיית אוצריא',
      () {
        expect(
          DatabaseConstants.getTalmudBavliDirectoryPath('/library-root', ''),
          path.join('/library-root', DatabaseConstants.talmudBavliFolderName),
        );
      },
    );

    test('isTalmudBavliFilePath מזהה גם חילוץ ידני בשורש הספרייה', () {
      final filePath = path.join(
        '/library-root',
        DatabaseConstants.talmudBavliFolderName,
        'ברכות.pdf',
      );

      expect(
        DatabaseConstants.isTalmudBavliFilePath(
          filePath,
          libraryPath: '/library-root',
          folderName: 'Otzaria',
        ),
        isTrue,
      );
    });

    test(
      'isTalmudBavliInstallInProgress מזהה חילוץ שנקטע לפי סימון-הביניים',
      () {
        final dir = Directory.systemTemp.createTempSync('talmud_marker_test');
        addTearDown(() => dir.deleteSync(recursive: true));
        final marker = File(
          DatabaseConstants.talmudBavliVersionFilePath(dir.path),
        );

        expect(
          DatabaseConstants.isTalmudBavliInstallInProgress(dir.path),
          isFalse,
          reason: 'תיקייה בלי סימון נחשבת שלמה',
        );

        marker.writeAsStringSync(DatabaseConstants.talmudBavliInstallingMarker);
        expect(
          DatabaseConstants.isTalmudBavliInstallInProgress(dir.path),
          isTrue,
        );

        marker.writeAsStringSync('v2.0.0');
        expect(
          DatabaseConstants.isTalmudBavliInstallInProgress(dir.path),
          isFalse,
          reason: 'סימון עם תג גרסה אמיתי הוא התקנה שלמה',
        );
      },
    );

    test(
      'resolveFileBookPathForTesting מתקן נתיב PDF ישן לפי הספרייה הפעילה',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria_db_pdf_path',
        );
        final activeLibrary = path.join(tempDir.path, 'new', 'books');
        final stalePath = path.join(
          tempDir.path,
          'old',
          'books',
          DatabaseConstants.talmudBavliFolderName,
          'ברכות.pdf',
        );
        final activePath = path.join(
          activeLibrary,
          DatabaseConstants.talmudBavliFolderName,
          'ברכות.pdf',
        );
        final previousLibraryPath = Settings.getValue<String>(
          SettingsRepository.keyLibraryPath,
        );

        addTearDown(() async {
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryPath,
            previousLibraryPath ?? '',
          );
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        await Directory(path.dirname(activePath)).create(recursive: true);
        await File(activePath).writeAsBytes([1]);
        await Settings.setValue<String>(
          SettingsRepository.keyLibraryPath,
          activeLibrary,
        );

        final resolved = DatabaseLibraryProvider.instance
            .resolveFileBookPathForTesting(stalePath);

        expect(resolved, activePath);
      },
    );

    test(
      'loadBookLinksRowsForTesting טוען קישורים דרך sqlite ב-isolate worker',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria_db_links',
        );
        final dbPath = path.join(tempDir.path, 'db.sqlite');
        final db = sqlite3.sqlite3.open(dbPath);

        try {
          db.execute(
            'CREATE TABLE book (id INTEGER PRIMARY KEY, title TEXT, categoryId INTEGER, fileType TEXT)',
          );
          db.execute(
            'CREATE TABLE line (id INTEGER PRIMARY KEY, lineIndex INTEGER, heRef TEXT)',
          );
          db.execute(
            'CREATE TABLE connection_type (id INTEGER PRIMARY KEY, name TEXT)',
          );
          db.execute(
            'CREATE TABLE link (id INTEGER PRIMARY KEY, sourceBookId INTEGER, sourceLineId INTEGER, targetLineId INTEGER, targetBookId INTEGER, connectionTypeId INTEGER)',
          );

          db.execute(
            "INSERT INTO book (id, title, categoryId, fileType) VALUES (1, 'בראשית', 7, 'txt')",
          );
          db.execute(
            "INSERT INTO book (id, title, categoryId, fileType) VALUES (2, 'רש''י על בראשית', 8, 'txt')",
          );
          db.execute(
            "INSERT INTO line (id, lineIndex, heRef) VALUES (10, 0, 'א')",
          );
          db.execute(
            "INSERT INTO line (id, lineIndex, heRef) VALUES (20, 3, 'ד')",
          );
          db.execute(
            "INSERT INTO connection_type (id, name) VALUES (5, 'reference')",
          );
          db.execute(
            'INSERT INTO link (sourceBookId, sourceLineId, targetLineId, targetBookId, connectionTypeId) VALUES (1, 10, 20, 2, 5)',
          );

          final rows = DatabaseLibraryProvider.loadBookLinksRowsForTesting(
            dbPath: dbPath,
            title: 'בראשית',
            categoryId: 7,
            fileType: 'txt',
          );

          expect(rows, hasLength(1));
          expect(rows.first['sourceLineIndex'], 0);
          expect(rows.first['targetLineIndex'], 3);
          expect(rows.first['targetBookTitle'], 'רש\'י על בראשית');
          expect(rows.first['connectionTypeName'], 'reference');
        } finally {
          db.close();
          await tempDir.delete(recursive: true);
        }
      },
    );

    test(
      'loadBookLinksRowsForTesting מחזיר מקור (SOURCE inverse) לספר מפרש',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria_db_inverse',
        );
        final dbPath = path.join(tempDir.path, 'db.sqlite');
        final db = sqlite3.sqlite3.open(dbPath);

        try {
          db.execute(
            'CREATE TABLE book (id INTEGER PRIMARY KEY, title TEXT, categoryId INTEGER, fileType TEXT)',
          );
          db.execute(
            'CREATE TABLE line (id INTEGER PRIMARY KEY, lineIndex INTEGER, heRef TEXT)',
          );
          db.execute(
            'CREATE TABLE connection_type (id INTEGER PRIMARY KEY, name TEXT)',
          );
          db.execute(
            'CREATE TABLE link (id INTEGER PRIMARY KEY, sourceBookId INTEGER, sourceLineId INTEGER, targetLineId INTEGER, targetBookId INTEGER, connectionTypeId INTEGER)',
          );

          // בראשית (1) הוא הבסיס ורש"י (2) המפרש. הקישור נשמר בכיוון קנוני
          // base→commentary (כמו ב-v3), בלי שורה הפוכה.
          db.execute(
            "INSERT INTO book (id, title, categoryId, fileType) VALUES (1, 'בראשית', 7, 'txt')",
          );
          db.execute(
            "INSERT INTO book (id, title, categoryId, fileType) VALUES (2, 'רש''י על בראשית', 8, 'txt')",
          );
          db.execute(
            "INSERT INTO line (id, lineIndex, heRef) VALUES (10, 0, 'א')",
          );
          db.execute(
            "INSERT INTO line (id, lineIndex, heRef) VALUES (20, 5, 'ה')",
          );
          db.execute(
            "INSERT INTO connection_type (id, name) VALUES (1, 'COMMENTARY')",
          );
          db.execute(
            'INSERT INTO link (sourceBookId, sourceLineId, targetLineId, targetBookId, connectionTypeId) VALUES (1, 10, 20, 2, 1)',
          );

          // פותחים את רש"י (target) — אמור לקבל את בראשית כמקור דרך inverse.
          final rows = DatabaseLibraryProvider.loadBookLinksRowsForTesting(
            dbPath: dbPath,
            title: 'רש\'י על בראשית',
            categoryId: 8,
            fileType: 'txt',
          );

          expect(rows, hasLength(1));
          expect(rows.first['connectionTypeName'], 'SOURCE');
          expect(rows.first['targetBookTitle'], 'בראשית');
          expect(rows.first['targetBookId'], 1);
          expect(rows.first['sourceLineIndex'], 5);
          expect(rows.first['targetLineIndex'], 0);
        } finally {
          db.close();
          await tempDir.delete(recursive: true);
        }
      },
    );

    test(
      'SOURCE inverse נושא את baseProvenance של הקישור כשהעמודה קיימת',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria_db_provenance',
        );
        final dbPath = path.join(tempDir.path, 'db.sqlite');
        final db = sqlite3.sqlite3.open(dbPath);

        try {
          db.execute(
            'CREATE TABLE book (id INTEGER PRIMARY KEY, title TEXT, categoryId INTEGER, fileType TEXT)',
          );
          db.execute(
            'CREATE TABLE line (id INTEGER PRIMARY KEY, lineIndex INTEGER, heRef TEXT)',
          );
          db.execute(
            'CREATE TABLE connection_type (id INTEGER PRIMARY KEY, name TEXT)',
          );
          db.execute(
            'CREATE TABLE link (id INTEGER PRIMARY KEY, sourceBookId INTEGER, sourceLineId INTEGER, targetLineId INTEGER, targetBookId INTEGER, connectionTypeId INTEGER, baseProvenance INTEGER NOT NULL DEFAULT 0)',
          );

          // רש"י (3) מקושר גם מהבסיס (1, יחס מוצהר) וגם מספר תלוי ששמור בכיוון
          // ההפוך (2, ציטוט לטרלי) — שני קישורי SOURCE לאותה שורה.
          db.execute(
            "INSERT INTO book (id, title, categoryId, fileType) VALUES (1, 'בבא קמא', 7, 'txt')",
          );
          db.execute(
            "INSERT INTO book (id, title, categoryId, fileType) VALUES (2, 'אוצר לעזי רש''י', 9, 'txt')",
          );
          db.execute(
            "INSERT INTO book (id, title, categoryId, fileType) VALUES (3, 'רש''י על בבא קמא', 8, 'txt')",
          );
          db.execute(
            "INSERT INTO line (id, lineIndex, heRef) VALUES (10, 0, 'א')",
          );
          db.execute(
            "INSERT INTO line (id, lineIndex, heRef) VALUES (20, 4, 'ה')",
          );
          db.execute(
            "INSERT INTO line (id, lineIndex, heRef) VALUES (30, 7, 'ז')",
          );
          db.execute(
            "INSERT INTO connection_type (id, name) VALUES (1, 'COMMENTARY')",
          );
          db.execute(
            'INSERT INTO link (sourceBookId, sourceLineId, targetLineId, targetBookId, connectionTypeId, baseProvenance) VALUES (2, 30, 20, 3, 1, 0)',
          );
          db.execute(
            'INSERT INTO link (sourceBookId, sourceLineId, targetLineId, targetBookId, connectionTypeId, baseProvenance) VALUES (1, 10, 20, 3, 1, 2)',
          );

          final rows = DatabaseLibraryProvider.loadBookLinksRowsForTesting(
            dbPath: dbPath,
            title: 'רש\'י על בבא קמא',
            categoryId: 8,
            fileType: 'txt',
          );

          final provenanceByTitle = {
            for (final row in rows)
              row['targetBookTitle'] as String: row['baseProvenance'],
          };
          expect(provenanceByTitle['בבא קמא'], 2);
          expect(provenanceByTitle['אוצר לעזי רש\'י'], 0);
        } finally {
          db.close();
          await tempDir.delete(recursive: true);
        }
      },
    );

    test(
      'SOURCE inverse מסמן declaredBase לפי משפחת הבסיס המוצהרת של הספר',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria_db_declared_base',
        );
        final dbPath = path.join(tempDir.path, 'db.sqlite');
        final db = sqlite3.sqlite3.open(dbPath);

        try {
          db.execute(
            'CREATE TABLE book (id INTEGER PRIMARY KEY, title TEXT, categoryId INTEGER, fileType TEXT)',
          );
          db.execute(
            'CREATE TABLE line (id INTEGER PRIMARY KEY, lineIndex INTEGER, heRef TEXT)',
          );
          db.execute(
            'CREATE TABLE connection_type (id INTEGER PRIMARY KEY, name TEXT)',
          );
          db.execute(
            'CREATE TABLE link (id INTEGER PRIMARY KEY, sourceBookId INTEGER, sourceLineId INTEGER, targetLineId INTEGER, targetBookId INTEGER, connectionTypeId INTEGER, baseProvenance INTEGER NOT NULL DEFAULT 0)',
          );
          db.execute(
            'CREATE TABLE book_base_text (bookId INTEGER, baseBookId INTEGER)',
          );
          db.execute(
            'CREATE TABLE default_commentator (bookId INTEGER, commentatorBookId INTEGER, position INTEGER)',
          );
          db.execute(
            "INSERT INTO connection_type (id, name) VALUES (1, 'COMMENTARY')",
          );
          const books = {
            1: 'טור',
            2: 'בית יוסף',
            3: 'שו"ת מהרי"ק',
            4: 'שולחן ערוך',
            5: 'בראשית',
            6: 'רש"י על בראשית',
            7: 'גור אריה על בראשית',
            8: 'תורה תמימה',
          };
          for (final MapEntry(:key, :value) in books.entries) {
            db.execute(
              "INSERT INTO book (id, title, categoryId, fileType) VALUES (?, ?, 1, 'txt')",
              [key, value],
            );
            db.execute(
              "INSERT INTO line (id, lineIndex, heRef) VALUES (?, 0, 'א')",
              [key * 10],
            );
          }
          // בית יוסף מוצהר על הטור רק דרך default_commentator; שולחן ערוך,
          // שמבוסס על הטור, הוא מפרש נוסף על הבסיס ולכן בתוך המשפחה.
          db.execute(
            'INSERT INTO default_commentator (bookId, commentatorBookId, position) VALUES (1, 2, 0)',
          );
          db.execute(
            'INSERT INTO book_base_text (bookId, baseBookId) VALUES (4, 1)',
          );
          // גור אריה מצהיר רק על בראשית, ורש"י על אותו בסיס הוא בסיסו בפועל.
          db.execute(
            'INSERT INTO book_base_text (bookId, baseBookId) VALUES (6, 5), (7, 5)',
          );
          void storeCommentary(int base, int commentary, {int bp = 0}) =>
              db.execute(
                'INSERT INTO link (sourceBookId, sourceLineId, targetLineId, targetBookId, connectionTypeId, baseProvenance) VALUES (?, ?, ?, ?, 1, ?)',
                [base, base * 10, commentary * 10, commentary, bp],
              );
          storeCommentary(1, 2);
          storeCommentary(3, 2);
          storeCommentary(4, 2);
          storeCommentary(5, 7);
          storeCommentary(6, 7);
          storeCommentary(3, 7, bp: 1);
          storeCommentary(5, 8);
          storeCommentary(3, 8);

          Map<String, Object?> declaredBaseBySource(String title) => {
            for (final row
                in DatabaseLibraryProvider.loadBookLinksRowsForTesting(
                  dbPath: dbPath,
                  title: title,
                  categoryId: 1,
                  fileType: 'txt',
                ))
              if (row['connectionTypeName'] == 'SOURCE')
                row['targetBookTitle'] as String: row['declaredBase'],
          };

          expect(declaredBaseBySource('בית יוסף'), {
            'טור': true,
            'שו"ת מהרי"ק': false,
            'שולחן ערוך': true,
          });
          expect(declaredBaseBySource('גור אריה על בראשית'), {
            'בראשית': true,
            'רש"י על בראשית': true,
            'שו"ת מהרי"ק': true,
          });
          // ספר בלי הצהרה: אין ראיה להבחין בין בסיס למובאה.
          expect(declaredBaseBySource('תורה תמימה'), {
            'בראשית': null,
            'שו"ת מהרי"ק': null,
          });
        } finally {
          db.close();
          await tempDir.delete(recursive: true);
        }
      },
    );

    test('חלון שורות חלקי וסיכום כלל־ספרי נשארים עקביים', () async {
      final tempDir = await Directory.systemTemp.createTemp('otzaria_db_range');
      final dbPath = path.join(tempDir.path, 'db.sqlite');
      final db = sqlite3.sqlite3.open(dbPath);

      try {
        db.execute(
          'CREATE TABLE book (id INTEGER PRIMARY KEY, title TEXT, categoryId INTEGER, fileType TEXT, orderIndex INTEGER)',
        );
        db.execute(
          'CREATE TABLE line (id INTEGER PRIMARY KEY, bookId INTEGER, lineIndex INTEGER, heRef TEXT)',
        );
        db.execute(
          'CREATE TABLE connection_type (id INTEGER PRIMARY KEY, name TEXT)',
        );
        db.execute(
          'CREATE TABLE link (id INTEGER PRIMARY KEY, sourceBookId INTEGER, sourceLineId INTEGER, targetLineId INTEGER, targetBookId INTEGER, connectionTypeId INTEGER)',
        );
        db.execute(
          'CREATE TABLE link_anchor (linkId INTEGER, side INTEGER, charStart INTEGER, charEnd INTEGER, label TEXT, PRIMARY KEY (linkId, side, charStart))',
        );

        db.execute(
          "INSERT INTO book (id, title, categoryId, fileType, orderIndex) VALUES (1, 'בראשית', 7, 'txt', 1)",
        );
        db.execute(
          "INSERT INTO book (id, title, categoryId, fileType, orderIndex) VALUES (2, 'מפרש א', 8, 'txt', 1)",
        );
        db.execute(
          "INSERT INTO book (id, title, categoryId, fileType, orderIndex) VALUES (3, 'מפרש ב', 8, 'txt', 2)",
        );
        db.execute(
          "INSERT INTO line (id, bookId, lineIndex, heRef) VALUES (10, 1, 4, 'ד')",
        );
        db.execute(
          "INSERT INTO line (id, bookId, lineIndex, heRef) VALUES (11, 1, 400, 'ת')",
        );
        db.execute(
          "INSERT INTO line (id, bookId, lineIndex, heRef) VALUES (20, 2, 0, 'א')",
        );
        db.execute(
          "INSERT INTO line (id, bookId, lineIndex, heRef) VALUES (21, 3, 1, 'ב')",
        );
        db.execute(
          "INSERT INTO connection_type (id, name) VALUES (5, 'COMMENTARY')",
        );
        db.execute(
          'INSERT INTO link (id, sourceBookId, sourceLineId, targetLineId, targetBookId, connectionTypeId) VALUES (100, 1, 10, 20, 2, 5)',
        );
        db.execute(
          'INSERT INTO link (id, sourceBookId, sourceLineId, targetLineId, targetBookId, connectionTypeId) VALUES (101, 1, 11, 21, 3, 5)',
        );
        db.execute(
          "INSERT INTO link_anchor (linkId, side, charStart, charEnd, label) VALUES (100, 0, 2, 4, 'א'), (100, 0, 6, 8, 'ב'), (101, 0, 9, 10, 'ג')",
        );

        final rows = DatabaseLibraryProvider.loadBookLinksRowsInRangeForTesting(
          dbPath: dbPath,
          title: 'בראשית',
          categoryId: 7,
          fileType: 'txt',
          startLineIndex: 0,
          endLineIndex: 10,
        );

        expect(rows, hasLength(1));
        expect(rows.first['sourceLineIndex'], 4);
        expect(rows.first['targetBookTitle'], 'מפרש א');
        expect(rows.first['anchorCharStart'], 2);
        expect(rows.first['anchorSpans'], '2:4:א;6:8:ב');

        const currentStartLine = 5;
        const currentEndLine = 5;
        final narrowWindow = PdfLinksWindowPolicy.nextWindow(
          rangeStart: currentStartLine,
          rangeEnd: currentEndLine,
        )!;
        final narrowRows =
            DatabaseLibraryProvider.loadBookLinksRowsInRangeForTesting(
              dbPath: dbPath,
              title: 'בראשית',
              categoryId: 7,
              fileType: 'txt',
              startLineIndex: narrowWindow.startLine - 1,
              endLineIndex: narrowWindow.endLine - 1,
            );
        final legacyRows =
            DatabaseLibraryProvider.loadBookLinksRowsInRangeForTesting(
              dbPath: dbPath,
              title: 'בראשית',
              categoryId: 7,
              fileType: 'txt',
              startLineIndex: 0,
              endLineIndex: currentEndLine + 1500 - 1,
            );
        Set<String> currentLinkIdentities(
          List<Map<String, Object?>> candidateRows,
        ) => {
          for (final row in candidateRows)
            if ((row['sourceLineIndex'] as int) + 1 >= currentStartLine &&
                (row['sourceLineIndex'] as int) + 1 <= currentEndLine)
              '${row['sourceLineIndex']}:${row['targetBookTitle']}:'
                  '${row['connectionTypeName']}',
        };

        expect(narrowRows, hasLength(1));
        expect(legacyRows, hasLength(2));
        expect(
          currentLinkIdentities(narrowRows),
          currentLinkIdentities(legacyRows),
          reason: 'החלון הצר חייב לשמור את כל קישורי הקטע הנוכחי',
        );
        expect(currentLinkIdentities(narrowRows), hasLength(1));

        final summary =
            DatabaseLibraryProvider.loadBookLinkTargetsSummaryRowsForTesting(
              dbPath: dbPath,
              title: 'בראשית',
              categoryId: 7,
            );
        expect(
          summary.rows.map((row) => row['targetBookTitle']).toSet(),
          {'מפרש א', 'מפרש ב'},
          reason: 'רשימת הבחירה היא כלל־ספרית גם כשהחלון מכיל רק מפרש א',
        );
        expect(
          summary.rows.map((row) => row['connectionTypeName']).toSet(),
          {'COMMENTARY'},
        );
        expect(summary.maxSourceLineIndex, 400);
      } finally {
        db.close();
        await tempDir.delete(recursive: true);
      }
    });

    test('loadBookLinksRowsInRangeForTesting מסנן גם לפי ספרי יעד', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'otzaria_db_target',
      );
      final dbPath = path.join(tempDir.path, 'db.sqlite');
      final db = sqlite3.sqlite3.open(dbPath);

      try {
        db.execute(
          'CREATE TABLE book (id INTEGER PRIMARY KEY, title TEXT, categoryId INTEGER, fileType TEXT, orderIndex INTEGER)',
        );
        db.execute(
          'CREATE TABLE line (id INTEGER PRIMARY KEY, bookId INTEGER, lineIndex INTEGER, heRef TEXT)',
        );
        db.execute(
          'CREATE TABLE connection_type (id INTEGER PRIMARY KEY, name TEXT)',
        );
        db.execute(
          'CREATE TABLE link (id INTEGER PRIMARY KEY, sourceBookId INTEGER, sourceLineId INTEGER, targetLineId INTEGER, targetBookId INTEGER, connectionTypeId INTEGER)',
        );

        db.execute(
          "INSERT INTO book (id, title, categoryId, fileType, orderIndex) VALUES (1, 'בראשית', 7, 'txt', 1)",
        );
        db.execute(
          "INSERT INTO book (id, title, categoryId, fileType, orderIndex) VALUES (2, 'מפרש א', 8, 'txt', 1)",
        );
        db.execute(
          "INSERT INTO book (id, title, categoryId, fileType, orderIndex) VALUES (3, 'מפרש ב', 8, 'txt', 2)",
        );
        db.execute(
          "INSERT INTO line (id, bookId, lineIndex, heRef) VALUES (10, 1, 4, 'ד')",
        );
        db.execute(
          "INSERT INTO line (id, bookId, lineIndex, heRef) VALUES (11, 1, 5, 'ה')",
        );
        db.execute(
          "INSERT INTO line (id, bookId, lineIndex, heRef) VALUES (20, 2, 0, 'א')",
        );
        db.execute(
          "INSERT INTO line (id, bookId, lineIndex, heRef) VALUES (21, 3, 1, 'ב')",
        );
        db.execute(
          "INSERT INTO connection_type (id, name) VALUES (5, 'COMMENTARY')",
        );
        db.execute(
          'INSERT INTO link (sourceBookId, sourceLineId, targetLineId, targetBookId, connectionTypeId) VALUES (1, 10, 20, 2, 5)',
        );
        db.execute(
          'INSERT INTO link (sourceBookId, sourceLineId, targetLineId, targetBookId, connectionTypeId) VALUES (1, 11, 21, 3, 5)',
        );

        final rows = DatabaseLibraryProvider.loadBookLinksRowsInRangeForTesting(
          dbPath: dbPath,
          title: 'בראשית',
          categoryId: 7,
          fileType: 'txt',
          startLineIndex: 0,
          endLineIndex: 10,
          targetBookTitles: const ['מפרש ב'],
        );

        expect(rows, hasLength(1));
        expect(rows.first['sourceLineIndex'], 5);
        expect(rows.first['targetBookTitle'], 'מפרש ב');
      } finally {
        db.close();
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'loadBookLinkTargetsSummaryRowsForTesting מסכם יעדים לפי סוג כולל inverse',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria_db_summary',
        );
        final dbPath = path.join(tempDir.path, 'db.sqlite');
        final db = sqlite3.sqlite3.open(dbPath);

        try {
          db.execute(
            'CREATE TABLE book (id INTEGER PRIMARY KEY, title TEXT, categoryId INTEGER, fileType TEXT, orderIndex INTEGER)',
          );
          db.execute(
            'CREATE TABLE line (id INTEGER PRIMARY KEY, bookId INTEGER, lineIndex INTEGER, heRef TEXT)',
          );
          db.execute(
            'CREATE TABLE connection_type (id INTEGER PRIMARY KEY, name TEXT)',
          );
          db.execute(
            'CREATE TABLE link (id INTEGER PRIMARY KEY, sourceBookId INTEGER, sourceLineId INTEGER, targetLineId INTEGER, targetBookId INTEGER, connectionTypeId INTEGER)',
          );

          db.execute(
            "INSERT INTO book (id, title, categoryId, fileType, orderIndex) VALUES (1, 'בראשית', 7, 'txt', 1)",
          );
          db.execute(
            "INSERT INTO book (id, title, categoryId, fileType, orderIndex) VALUES (2, 'מפרש א', 8, 'txt', 1)",
          );
          db.execute(
            "INSERT INTO book (id, title, categoryId, fileType, orderIndex) VALUES (3, 'ילקוט', 8, 'txt', 2)",
          );
          db.execute(
            "INSERT INTO book (id, title, categoryId, fileType, orderIndex) VALUES (4, 'מדרש', 8, 'txt', 3)",
          );
          db.execute(
            "INSERT INTO line (id, bookId, lineIndex, heRef) VALUES (10, 1, 4, 'ד')",
          );
          db.execute(
            "INSERT INTO line (id, bookId, lineIndex, heRef) VALUES (11, 1, 9, 'ט')",
          );
          db.execute(
            "INSERT INTO line (id, bookId, lineIndex, heRef) VALUES (20, 2, 0, 'א')",
          );
          db.execute(
            "INSERT INTO line (id, bookId, lineIndex, heRef) VALUES (21, 2, 1, 'ב')",
          );
          db.execute(
            "INSERT INTO line (id, bookId, lineIndex, heRef) VALUES (30, 3, 0, 'א')",
          );
          db.execute(
            "INSERT INTO line (id, bookId, lineIndex, heRef) VALUES (40, 4, 0, 'א')",
          );
          db.execute(
            "INSERT INTO connection_type (id, name) VALUES (1, 'COMMENTARY')",
          );
          db.execute(
            "INSERT INTO connection_type (id, name) VALUES (5, 'reference')",
          );
          // שני קישורי מפרש + reference אחד מבראשית; קישור COMMENTARY מ'מדרש'
          // שמצביע אל בראשית (יופיע כ-SOURCE בזרוע ההפוכה).
          db.execute(
            'INSERT INTO link (sourceBookId, sourceLineId, targetLineId, targetBookId, connectionTypeId) VALUES (1, 10, 20, 2, 1)',
          );
          db.execute(
            'INSERT INTO link (sourceBookId, sourceLineId, targetLineId, targetBookId, connectionTypeId) VALUES (1, 11, 21, 2, 1)',
          );
          db.execute(
            'INSERT INTO link (sourceBookId, sourceLineId, targetLineId, targetBookId, connectionTypeId) VALUES (1, 10, 30, 3, 5)',
          );
          db.execute(
            'INSERT INTO link (sourceBookId, sourceLineId, targetLineId, targetBookId, connectionTypeId) VALUES (4, 40, 10, 1, 1)',
          );

          final summary =
              DatabaseLibraryProvider.loadBookLinkTargetsSummaryRowsForTesting(
                dbPath: dbPath,
                title: 'בראשית',
                categoryId: 7,
              );

          Map<String, Object?> rowFor(String title) =>
              summary.rows.firstWhere((row) => row['targetBookTitle'] == title);

          expect(summary.rows, hasLength(3));
          expect(rowFor('מפרש א')['connectionTypeName'], 'COMMENTARY');
          expect(rowFor('מפרש א')['linkCount'], 2);
          expect(rowFor('ילקוט')['connectionTypeName'], 'reference');
          expect(rowFor('ילקוט')['linkCount'], 1);
          expect(rowFor('מדרש')['connectionTypeName'], 'SOURCE');
          expect(summary.maxSourceLineIndex, 9);
        } finally {
          db.close();
          await tempDir.delete(recursive: true);
        }
      },
    );

    test('קישורי-טווח: שורה מכוסה מקבלת את הקישור וקצה הטווח נחשף', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'otzaria_db_ranged',
      );
      final dbPath = path.join(tempDir.path, 'db.sqlite');
      final db = sqlite3.sqlite3.open(dbPath);

      try {
        db.execute(
          'CREATE TABLE book (id INTEGER PRIMARY KEY, title TEXT, categoryId INTEGER, fileType TEXT, orderIndex INTEGER)',
        );
        db.execute(
          'CREATE TABLE line (id INTEGER PRIMARY KEY, bookId INTEGER, lineIndex INTEGER, heRef TEXT)',
        );
        db.execute(
          'CREATE TABLE connection_type (id INTEGER PRIMARY KEY, name TEXT)',
        );
        db.execute(
          'CREATE TABLE link (id INTEGER PRIMARY KEY, sourceBookId INTEGER, sourceLineId INTEGER, targetLineId INTEGER, targetBookId INTEGER, connectionTypeId INTEGER)',
        );
        db.execute(
          'CREATE TABLE link_range (linkId INTEGER, side INTEGER, endLineId INTEGER, endLineIndex INTEGER, PRIMARY KEY (linkId, side))',
        );
        db.execute(
          'CREATE TABLE link_coverage (lineId INTEGER, linkId INTEGER, side INTEGER, PRIMARY KEY (lineId, linkId, side))',
        );

        db.execute(
          "INSERT INTO book (id, title, categoryId, fileType, orderIndex) VALUES (1, 'בראשית', 7, 'txt', 1)",
        );
        db.execute(
          "INSERT INTO book (id, title, categoryId, fileType, orderIndex) VALUES (2, 'ילקוט', 8, 'txt', 1)",
        );
        // בראשית: שורות 4-6; הקישור מעוגן ב-4 ומכסה גם את 5 ו-6.
        db.execute(
          "INSERT INTO line (id, bookId, lineIndex, heRef) VALUES (10, 1, 4, 'בראשית א, ה')",
        );
        db.execute(
          "INSERT INTO line (id, bookId, lineIndex, heRef) VALUES (11, 1, 5, 'בראשית א, ו')",
        );
        db.execute(
          "INSERT INTO line (id, bookId, lineIndex, heRef) VALUES (12, 1, 6, 'בראשית א, ז')",
        );
        db.execute(
          "INSERT INTO line (id, bookId, lineIndex, heRef) VALUES (20, 2, 0, 'ילקוט א')",
        );
        db.execute(
          "INSERT INTO connection_type (id, name) VALUES (5, 'reference')",
        );
        db.execute(
          'INSERT INTO link (id, sourceBookId, sourceLineId, targetLineId, targetBookId, connectionTypeId) VALUES (100, 1, 10, 20, 2, 5)',
        );
        // טווח בצד המקור (side=0): בראשית א, ה - א, ז.
        db.execute(
          'INSERT INTO link_range (linkId, side, endLineId, endLineIndex) VALUES (100, 0, 12, 6)',
        );
        db.execute(
          'INSERT INTO link_coverage (lineId, linkId, side) VALUES (11, 100, 0)',
        );
        db.execute(
          'INSERT INTO link_coverage (lineId, linkId, side) VALUES (12, 100, 0)',
        );

        // חלון שכולל רק שורה מכוסה (5) ולא את עוגן-ההתחלה (4).
        final coveredOnly =
            DatabaseLibraryProvider.loadBookLinksRowsInRangeForTesting(
              dbPath: dbPath,
              title: 'בראשית',
              categoryId: 7,
              fileType: 'txt',
              startLineIndex: 5,
              endLineIndex: 5,
            );
        expect(coveredOnly, hasLength(1));
        expect(coveredOnly.first['sourceLineIndex'], 5);
        expect(coveredOnly.first['targetBookTitle'], 'ילקוט');

        // חלון שמכסה את כל הטווח: שורת העוגן + שתי המכוסות, בלי כפילויות.
        final wholeRange =
            DatabaseLibraryProvider.loadBookLinksRowsInRangeForTesting(
              dbPath: dbPath,
              title: 'בראשית',
              categoryId: 7,
              fileType: 'txt',
              startLineIndex: 0,
              endLineIndex: 10,
            );
        expect(wholeRange, hasLength(3));
        expect(
          wholeRange.map((r) => r['sourceLineIndex']).toList()..sort(),
          [4, 5, 6],
        );
      } finally {
        db.close();
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'getLinksForBookRange מחזיר רק קישורים ששורת המקור שלהם בחלון',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria_db_window',
        );
        final dbPath = path.join(tempDir.path, 'db.sqlite');
        final db = sqlite3.sqlite3.open(dbPath);

        try {
          db.execute(
            'CREATE TABLE book (id INTEGER PRIMARY KEY, title TEXT, categoryId INTEGER, fileType TEXT, orderIndex INTEGER)',
          );
          db.execute(
            'CREATE TABLE line (id INTEGER PRIMARY KEY, bookId INTEGER, lineIndex INTEGER, heRef TEXT)',
          );
          db.execute(
            'CREATE TABLE connection_type (id INTEGER PRIMARY KEY, name TEXT)',
          );
          db.execute(
            'CREATE TABLE link (id INTEGER PRIMARY KEY, sourceBookId INTEGER, sourceLineId INTEGER, targetLineId INTEGER, targetBookId INTEGER, connectionTypeId INTEGER)',
          );

          db.execute(
            "INSERT INTO book (id, title, categoryId, fileType, orderIndex) VALUES (1, 'בראשית', 7, 'txt', 1)",
          );
          db.execute(
            "INSERT INTO book (id, title, categoryId, fileType, orderIndex) VALUES (2, 'ילקוט', 8, 'txt', 1)",
          );
          db.execute(
            "INSERT INTO connection_type (id, name) VALUES (5, 'reference')",
          );
          db.execute(
            "INSERT INTO line (id, bookId, lineIndex, heRef) VALUES (20, 2, 0, 'ילקוט א')",
          );
          // עשר שורות בספר המקור, קישור על כל אחת.
          for (var i = 0; i < 10; i++) {
            db.execute(
              'INSERT INTO line (id, bookId, lineIndex) VALUES (${100 + i}, 1, $i)',
            );
            db.execute(
              'INSERT INTO link (id, sourceBookId, sourceLineId, targetLineId, targetBookId, connectionTypeId) '
              'VALUES (${200 + i}, 1, ${100 + i}, 20, 2, 5)',
            );
          }

          final window =
              DatabaseLibraryProvider.loadBookLinksRowsInRangeForTesting(
                dbPath: dbPath,
                title: 'בראשית',
                categoryId: 7,
                fileType: 'txt',
                startLineIndex: 3,
                endLineIndex: 5,
              );
          expect(
            window.map((r) => r['sourceLineIndex']).toList()..sort(),
            [3, 4, 5],
          );
        } finally {
          db.close();
          await tempDir.delete(recursive: true);
        }
      },
    );

    test('קישורי-טווח: צד הפאנל חושף את קצה הטווח של היעד', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'otzaria_db_ranged_end',
      );
      final dbPath = path.join(tempDir.path, 'db.sqlite');
      final db = sqlite3.sqlite3.open(dbPath);

      try {
        db.execute(
          'CREATE TABLE book (id INTEGER PRIMARY KEY, title TEXT, categoryId INTEGER, fileType TEXT, orderIndex INTEGER)',
        );
        db.execute(
          'CREATE TABLE line (id INTEGER PRIMARY KEY, bookId INTEGER, lineIndex INTEGER, heRef TEXT)',
        );
        db.execute(
          'CREATE TABLE connection_type (id INTEGER PRIMARY KEY, name TEXT)',
        );
        db.execute(
          'CREATE TABLE link (id INTEGER PRIMARY KEY, sourceBookId INTEGER, sourceLineId INTEGER, targetLineId INTEGER, targetBookId INTEGER, connectionTypeId INTEGER)',
        );
        db.execute(
          'CREATE TABLE link_range (linkId INTEGER, side INTEGER, endLineId INTEGER, endLineIndex INTEGER, PRIMARY KEY (linkId, side))',
        );
        db.execute(
          'CREATE TABLE link_coverage (lineId INTEGER, linkId INTEGER, side INTEGER, PRIMARY KEY (lineId, linkId, side))',
        );
        db.execute(
          'CREATE TABLE link_anchor (linkId INTEGER, side INTEGER, charStart INTEGER, charEnd INTEGER, label TEXT, PRIMARY KEY (linkId, side, charStart))',
        );

        db.execute(
          "INSERT INTO book (id, title, categoryId, fileType, orderIndex) VALUES (1, 'בראשית', 7, 'txt', 1)",
        );
        db.execute(
          "INSERT INTO book (id, title, categoryId, fileType, orderIndex) VALUES (2, 'פירוש', 8, 'txt', 1)",
        );
        db.execute(
          "INSERT INTO line (id, bookId, lineIndex, heRef) VALUES (10, 1, 0, 'בראשית א, א')",
        );
        // הפירוש: שלוש פסקאות, הקישור מעוגן בראשונה ומשתרע עד השלישית.
        db.execute(
          "INSERT INTO line (id, bookId, lineIndex, heRef) VALUES (20, 2, 0, 'פירוש א, א, א')",
        );
        db.execute(
          "INSERT INTO line (id, bookId, lineIndex, heRef) VALUES (21, 2, 1, 'פירוש א, א, ב')",
        );
        db.execute(
          "INSERT INTO line (id, bookId, lineIndex, heRef) VALUES (22, 2, 2, 'פירוש א, א, ג')",
        );
        db.execute(
          "INSERT INTO connection_type (id, name) VALUES (5, 'COMMENTARY')",
        );
        db.execute(
          'INSERT INTO link (id, sourceBookId, sourceLineId, targetLineId, targetBookId, connectionTypeId) VALUES (200, 1, 10, 20, 2, 5)',
        );
        // טווח בצד היעד (side=1): הפירוש משתרע על שלוש פסקאות.
        db.execute(
          'INSERT INTO link_range (linkId, side, endLineId, endLineIndex) VALUES (200, 1, 22, 2)',
        );
        db.execute(
          'INSERT INTO link_coverage (lineId, linkId, side) VALUES (21, 200, 1)',
        );
        db.execute(
          'INSERT INTO link_coverage (lineId, linkId, side) VALUES (22, 200, 1)',
        );
        // עוגן-מילה בשורת ההתחלה של צד היעד — אסור שידלוף לשורות המכוסות.
        db.execute(
          "INSERT INTO link_anchor (linkId, side, charStart, charEnd, label) VALUES (200, 1, 3, NULL, 'א')",
        );

        // תצוגת ספר הבסיס: צד-הפאנל (היעד) חושף את קצה הטווח.
        final forward = DatabaseLibraryProvider.loadBookLinksRowsForTesting(
          dbPath: dbPath,
          title: 'בראשית',
          categoryId: 7,
          fileType: 'txt',
        );
        final commentaryRow = forward.firstWhere(
          (r) => r['connectionTypeName'] == 'COMMENTARY',
        );
        expect(commentaryRow['targetRangeEndHeRef'], 'פירוש א, א, ג');
        expect(commentaryRow['targetRangeEndLineIndex'], 2);

        // תצוגת ספר הפירוש: שורות 1-2 המכוסות מקבלות שורת SOURCE משלהן.
        final inverse = DatabaseLibraryProvider.loadBookLinksRowsForTesting(
          dbPath: dbPath,
          title: 'פירוש',
          categoryId: 8,
          fileType: 'txt',
        );
        final sourceRows = inverse
            .where((r) => r['connectionTypeName'] == 'SOURCE')
            .toList();
        expect(sourceRows, hasLength(3));
        expect(
          sourceRows.map((r) => r['sourceLineIndex']).toList()..sort(),
          [0, 1, 2],
        );
        // העוגן מוצמד רק לשורת ההתחלה — לא דולף לשורות המכוסות.
        for (final row in sourceRows) {
          if (row['sourceLineIndex'] == 0) {
            expect(row['anchorCharStart'], 3);
            expect(row['anchorLabel'], 'א');
          } else {
            expect(
              row['anchorCharStart'],
              isNull,
              reason: 'עוגן של שורת ההתחלה דלף לשורה מכוסה',
            );
          }
        }
      } finally {
        db.close();
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'גרסאות: רשימת המהדורות נטענת — עם תוכן תחילה, לפי priority',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria_db_versions',
        );
        final dbPath = path.join(tempDir.path, 'db.sqlite');
        final db = sqlite3.sqlite3.open(dbPath);

        try {
          db.execute(
            'CREATE TABLE book (id INTEGER PRIMARY KEY, title TEXT, categoryId INTEGER, totalLines INTEGER)',
          );
          db.execute(
            'CREATE TABLE book_version (id INTEGER PRIMARY KEY, bookId INTEGER, versionTitle TEXT, heVersionTitle TEXT, versionSource TEXT, priority REAL, license TEXT, versionNotes TEXT, heVersionNotes TEXT, hasContent INTEGER)',
          );
          db.execute(
            'CREATE TABLE version_line (versionId INTEGER, lineId INTEGER, content TEXT, charCount INTEGER, PRIMARY KEY (versionId, lineId))',
          );

          db.execute(
            "INSERT INTO book (id, title, categoryId, totalLines) VALUES (1, 'טור', 7, 3)",
          );
          db.execute(
            "INSERT INTO book_version VALUES (11, 1, 'Warsaw 1861', NULL, 'http://w', 1.0, 'Public Domain', NULL, NULL, 1)",
          );
          db.execute(
            "INSERT INTO book_version VALUES (12, 1, 'Vilna 1923', 'וילנא תרפ\"ג', NULL, 2.0, NULL, NULL, NULL, 1)",
          );
          db.execute(
            "INSERT INTO book_version VALUES (13, 1, 'Old Edition', NULL, NULL, 3.0, NULL, NULL, NULL, 0)",
          );

          final rows = DatabaseLibraryProvider.loadBookVersionsRowsForTesting(
            dbPath: dbPath,
            title: 'טור',
            categoryId: 7,
          );
          // עם-תוכן תחילה; בתוך כל קבוצה priority יורד.
          expect(
            rows.map((r) => r['versionTitle']).toList(),
            ['Vilna 1923', 'Warsaw 1861', 'Old Edition'],
          );
          expect(rows[0]['heVersionTitle'], 'וילנא תרפ"ג');
          expect(rows[1]['license'], 'Public Domain');
          expect(rows[2]['hasContent'], 0);

          // ספר שאינו קיים — רשימה ריקה.
          final missing =
              DatabaseLibraryProvider.loadBookVersionsRowsForTesting(
                dbPath: dbPath,
                title: 'איננו',
                categoryId: 7,
              );
          expect(missing, isEmpty);
        } finally {
          db.close();
          await tempDir.delete(recursive: true);
        }
      },
    );

    test('גרסאות: DB ישן בלי book_version מחזיר רשימה ריקה', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'otzaria_db_versions_old',
      );
      final dbPath = path.join(tempDir.path, 'db.sqlite');
      final db = sqlite3.sqlite3.open(dbPath);

      try {
        db.execute(
          'CREATE TABLE book (id INTEGER PRIMARY KEY, title TEXT, categoryId INTEGER, totalLines INTEGER)',
        );
        db.execute(
          "INSERT INTO book (id, title, categoryId, totalLines) VALUES (1, 'טור', 7, 3)",
        );

        final rows = DatabaseLibraryProvider.loadBookVersionsRowsForTesting(
          dbPath: dbPath,
          title: 'טור',
          categoryId: 7,
        );
        expect(rows, isEmpty);

        // בקשת טקסט של מהדורה מול DB ישן — null, בלי ליפול לנוסח הממוזג.
        final range = DatabaseLibraryProvider.loadBookTextRangeRowsForTesting(
          dbPath: dbPath,
          title: 'טור',
          categoryId: 7,
          fileType: 'txt',
          startLine: 0,
          endLine: 10,
          versionTitle: 'Vilna 1923',
        );
        expect(range, isNull);
      } finally {
        db.close();
        await tempDir.delete(recursive: true);
      }
    });

    test('גרסאות: overlay — תוכן מהמהדורה, כותרת מהשלד, סגמנט חסר ריק', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'otzaria_db_versions_text',
      );
      final dbPath = path.join(tempDir.path, 'db.sqlite');
      final db = sqlite3.sqlite3.open(dbPath);

      try {
        db.execute(
          'CREATE TABLE book (id INTEGER PRIMARY KEY, title TEXT, categoryId INTEGER, totalLines INTEGER)',
        );
        db.execute(
          'CREATE TABLE line (id INTEGER PRIMARY KEY, bookId INTEGER, lineIndex INTEGER, content TEXT, heRef TEXT)',
        );
        db.execute(
          'CREATE TABLE book_version (id INTEGER PRIMARY KEY, bookId INTEGER, versionTitle TEXT, heVersionTitle TEXT, versionSource TEXT, priority REAL, license TEXT, versionNotes TEXT, heVersionNotes TEXT, hasContent INTEGER)',
        );
        db.execute(
          'CREATE TABLE version_line (versionId INTEGER, lineId INTEGER, content TEXT, charCount INTEGER, PRIMARY KEY (versionId, lineId))',
        );

        db.execute(
          "INSERT INTO book (id, title, categoryId, totalLines) VALUES (1, 'טור', 7, 4)",
        );
        // שורה 0: כותרת (heRef NULL); 1-3: תוכן, כשלמהדורה יש נוסח רק ל-1 ו-3.
        db.execute("INSERT INTO line VALUES (10, 1, 0, '<h1>טור</h1>', NULL)");
        db.execute(
          "INSERT INTO line VALUES (11, 1, 1, 'נוסח ממוזג א', 'טור א')",
        );
        db.execute(
          "INSERT INTO line VALUES (12, 1, 2, 'נוסח ממוזג ב', 'טור ב')",
        );
        db.execute(
          "INSERT INTO line VALUES (13, 1, 3, 'נוסח ממוזג ג', 'טור ג')",
        );
        db.execute(
          "INSERT INTO book_version VALUES (11, 1, 'Warsaw 1861', NULL, NULL, NULL, NULL, NULL, NULL, 1)",
        );
        db.execute(
          "INSERT INTO version_line VALUES (11, 11, 'נוסח ורשא א', 11)",
        );
        db.execute(
          "INSERT INTO version_line VALUES (11, 13, 'נוסח ורשא ג', 11)",
        );

        final versionRange =
            DatabaseLibraryProvider.loadBookTextRangeRowsForTesting(
              dbPath: dbPath,
              title: 'טור',
              categoryId: 7,
              fileType: 'txt',
              startLine: 0,
              endLine: 10,
              versionTitle: 'Warsaw 1861',
            );
        expect(versionRange, isNotNull);
        expect(versionRange!.lines, [
          '<h1>טור</h1>', // כותרת נשארת מהשלד
          'נוסח ורשא א',
          '', // סגמנט שחסר במהדורה — ריק, לא נוסח ממוזג
          'נוסח ורשא ג',
        ]);
        expect(versionRange.totalLines, 4);

        // בלי versionTitle — הנוסח הממוזג הרגיל, ללא שינוי.
        final mergedRange =
            DatabaseLibraryProvider.loadBookTextRangeRowsForTesting(
              dbPath: dbPath,
              title: 'טור',
              categoryId: 7,
              fileType: 'txt',
              startLine: 0,
              endLine: 10,
            );
        expect(mergedRange!.lines, [
          '<h1>טור</h1>',
          'נוסח ממוזג א',
          'נוסח ממוזג ב',
          'נוסח ממוזג ג',
        ]);

        // מהדורה שאינה קיימת — null, בלי ליפול לנוסח הממוזג.
        final unknownVersion =
            DatabaseLibraryProvider.loadBookTextRangeRowsForTesting(
              dbPath: dbPath,
              title: 'טור',
              categoryId: 7,
              fileType: 'txt',
              startLine: 0,
              endLine: 10,
              versionTitle: 'איננה',
            );
        expect(unknownVersion, isNull);
      } finally {
        db.close();
        await tempDir.delete(recursive: true);
      }
    });

    test('maxChars עוצר את הטווח אחרי השורה שממלאת אותו (#5033)', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'otzaria_db_range_budget',
      );
      final dbPath = path.join(tempDir.path, 'db.sqlite');
      final db = sqlite3.sqlite3.open(dbPath);

      try {
        db.execute(
          'CREATE TABLE book (id INTEGER PRIMARY KEY, title TEXT, categoryId INTEGER, totalLines INTEGER)',
        );
        db.execute(
          'CREATE TABLE line (id INTEGER PRIMARY KEY, bookId INTEGER, lineIndex INTEGER, content TEXT, heRef TEXT)',
        );
        db.execute(
          "INSERT INTO book (id, title, categoryId, totalLines) VALUES (1, 'תמונות', 7, 4)",
        );
        final image = '<img src="data:image/png;base64,${'A' * 1000}">';
        db.execute("INSERT INTO line VALUES (10, 1, 0, 'פתיחה', NULL)");
        for (var i = 1; i < 4; i++) {
          db.execute('INSERT INTO line VALUES (?, 1, ?, ?, NULL)', [
            10 + i,
            i,
            image,
          ]);
        }

        ({int startLine, int endLine, int totalLines, List<String> lines})?
        load({int? maxChars, int startLine = 0, bool fromEnd = false}) =>
            DatabaseLibraryProvider.loadBookTextRangeRowsForTesting(
              dbPath: dbPath,
              title: 'תמונות',
              categoryId: 7,
              fileType: 'txt',
              startLine: startLine,
              endLine: 10,
              maxChars: maxChars,
              budgetFromEnd: fromEnd,
            );

        final budgeted = load(maxChars: image.length + 1)!;
        expect(budgeted.lines, ['פתיחה', image]);
        expect(budgeted.endLine, 1);
        expect(budgeted.totalLines, 4);

        // שורה אחת לפחות, גם כשהיא לבדה חורגת.
        final single = load(maxChars: 1, startLine: 2)!;
        expect(single.lines, [image]);
        expect(single.endLine, 2);

        // מהסוף: נשמרות השורות הקרובות לסוף הטווח, בסדרן.
        final tail = load(maxChars: image.length + 1, fromEnd: true)!;
        expect(tail.lines, [image, image]);
        expect(tail.startLine, 2);
        expect(tail.endLine, 3);

        final full = load()!;
        expect(full.lines, hasLength(4));
        expect(full.endLine, 3);
      } finally {
        db.close();
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'loadAlternativeStructuresRowsForTesting טוען כותרות חלופיות מה-DB',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('otzaria_db_alt');
        final dbPath = path.join(tempDir.path, 'db.sqlite');
        final db = sqlite3.sqlite3.open(dbPath);

        try {
          db.execute(
            'CREATE TABLE book (id INTEGER PRIMARY KEY, title TEXT, categoryId INTEGER)',
          );
          db.execute(
            'CREATE TABLE alt_toc_structure (id INTEGER PRIMARY KEY, bookId INTEGER, key TEXT, title TEXT, heTitle TEXT)',
          );

          db.execute(
            "INSERT INTO book (id, title, categoryId) VALUES (1, 'בראשית', 5)",
          );
          db.execute(
            "INSERT INTO alt_toc_structure (id, bookId, key, title, heTitle) VALUES (9, 1, 'chapters', 'Chapters', 'פרקים')",
          );

          final rows =
              DatabaseLibraryProvider.loadAlternativeStructuresRowsForTesting(
                dbPath: dbPath,
                bookTitle: 'בראשית',
              );

          expect(rows, hasLength(1));
          expect(rows.first['id'], 9);
          expect(rows.first['bookId'], 1);
          expect(rows.first['key'], 'chapters');
          expect(rows.first['heTitle'], 'פרקים');
        } finally {
          db.close();
          await tempDir.delete(recursive: true);
        }
      },
    );

    test(
      'loadAlternativeStructuresRowsForTesting מדלג על מבנה בלי אף ערך (#7086)',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('otzaria_db_alt');
        final dbPath = path.join(tempDir.path, 'db.sqlite');
        final db = sqlite3.sqlite3.open(dbPath);

        try {
          db.execute(
            'CREATE TABLE book (id INTEGER PRIMARY KEY, title TEXT, categoryId INTEGER)',
          );
          db.execute(
            'CREATE TABLE alt_toc_structure (id INTEGER PRIMARY KEY, bookId INTEGER, key TEXT, title TEXT, heTitle TEXT)',
          );
          db.execute(
            'CREATE TABLE alt_toc_entry (id INTEGER PRIMARY KEY, structureId INTEGER, parentId INTEGER, textId INTEGER, level INTEGER, lineId INTEGER, isLastChild INTEGER, hasChildren INTEGER)',
          );
          db.execute('CREATE TABLE line (id INTEGER PRIMARY KEY)');
          db.execute(
            'CREATE TABLE tocText (id INTEGER PRIMARY KEY, text TEXT)',
          );

          db.execute(
            "INSERT INTO book (id, title, categoryId) VALUES (1, 'בן איש חי', 5)",
          );
          db.execute(
            "INSERT INTO alt_toc_structure (id, bookId, key, title, heTitle) VALUES "
            "(8, 1, 'Parasha', 'Parasha', 'פרשות'), "
            "(9, 1, 'Topic', 'Topic', 'נושאים')",
          );
          db.execute("INSERT INTO tocText (id, text) VALUES (1, 'בראשית')");
          db.execute(
            'INSERT INTO alt_toc_entry (id, structureId, textId, level, isLastChild, hasChildren) '
            'VALUES (1, 8, 1, 0, 1, 0)',
          );

          final rows =
              DatabaseLibraryProvider.loadAlternativeStructuresRowsForTesting(
                dbPath: dbPath,
                bookTitle: 'בן איש חי',
              );

          expect(rows.map((row) => row['key']), ['Parasha']);
        } finally {
          db.close();
          await tempDir.delete(recursive: true);
        }
      },
    );

    test(
      'loadAlternativeStructuresRowsForTesting תומך בטבלת alt_toc_entry בלי structureId',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('otzaria_db_alt');
        final dbPath = path.join(tempDir.path, 'db.sqlite');
        final db = sqlite3.sqlite3.open(dbPath);

        try {
          db.execute(
            'CREATE TABLE book (id INTEGER PRIMARY KEY, title TEXT, categoryId INTEGER)',
          );
          db.execute(
            'CREATE TABLE alt_toc_structure (id INTEGER PRIMARY KEY, bookId INTEGER, key TEXT, title TEXT, heTitle TEXT)',
          );
          db.execute('CREATE TABLE alt_toc_entry (id INTEGER PRIMARY KEY)');
          db.execute(
            "INSERT INTO book (id, title, categoryId) VALUES (1, 'בראשית', 5)",
          );
          db.execute(
            "INSERT INTO alt_toc_structure (id, bookId, key, title, heTitle) VALUES (1, 1, 'chapters', 'Chapters', 'פרקים')",
          );

          final rows =
              DatabaseLibraryProvider.loadAlternativeStructuresRowsForTesting(
                dbPath: dbPath,
                bookTitle: 'בראשית',
              );

          expect(rows.map((row) => row['key']), ['chapters']);
        } finally {
          db.close();
          await tempDir.delete(recursive: true);
        }
      },
    );

    test(
      'loadAlternativeStructuresRowsForTesting מבחין בין ספרים בשם זהה לפי קטגוריה',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('otzaria_db_alt');
        final dbPath = path.join(tempDir.path, 'db.sqlite');
        final db = sqlite3.sqlite3.open(dbPath);

        try {
          db.execute(
            'CREATE TABLE book (id INTEGER PRIMARY KEY, title TEXT, categoryId INTEGER)',
          );
          db.execute(
            'CREATE TABLE alt_toc_structure (id INTEGER PRIMARY KEY, bookId INTEGER, key TEXT, title TEXT, heTitle TEXT)',
          );
          db.execute(
            'CREATE TABLE category (id INTEGER PRIMARY KEY, title TEXT)',
          );
          db.execute(
            "INSERT INTO book (id, title, categoryId) VALUES (1, 'הקדמה', 5), (2, 'הקדמה', 7)",
          );
          db.execute(
            "INSERT INTO alt_toc_structure (id, bookId, key) VALUES (10, 1, 'a'), (20, 2, 'b')",
          );

          final rows =
              DatabaseLibraryProvider.loadAlternativeStructuresRowsForTesting(
                dbPath: dbPath,
                bookTitle: 'הקדמה',
                categoryId: 7,
              );

          expect(rows.map((r) => r['id']), [20]);
        } finally {
          db.close();
          await tempDir.delete(recursive: true);
        }
      },
    );

    test(
      'buildLibraryCatalog שומר מחבר ותיאורי קטגוריה מה-DB וחיפוש הספריה מוצא לפי מחבר',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria_db_minimal_books',
        );
        final dbPath = path.join(
          tempDir.path,
          DatabaseConstants.databaseFileName,
        );
        final database = MyDatabase.withPath(dbPath);
        final repository = SeforimRepository(database);
        final provider = DatabaseLibraryProvider.instance;
        final previousLibraryPath = Settings.getValue<String>(
          SettingsRepository.keyLibraryPath,
        );
        final previousFolderName = Settings.getValue<String>(
          SettingsRepository.keyLibraryFolderName,
        );
        final previousEffectiveDbPath = Settings.getValue<String>(
          SettingsRepository.keyDbEffectivePath,
        );

        try {
          await provider.sqliteProvider.dispose();
          provider.clearCache();
          await repository.ensureInitialized();
          final db = await database.database;
          db.execute('ALTER TABLE category ADD COLUMN heShortDesc TEXT');
          db.execute('ALTER TABLE category ADD COLUMN heDesc TEXT');

          await Settings.setValue<String>(
            SettingsRepository.keyLibraryPath,
            tempDir.path,
          );
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryFolderName,
            '',
          );
          await Settings.setValue<String>(
            SettingsRepository.keyDbEffectivePath,
            '',
          );

          final sourceId = await repository.insertSource('local-test', -10);
          final categoryId = await repository.insertCategory(
            const migration_models.Category(
              title: 'הלכה',
              parentId: null,
              level: 0,
            ),
          );
          db.execute(
            'UPDATE category SET heShortDesc = ?, heDesc = ? WHERE id = ?',
            ['קצר מה-DB', 'מורחב מה-DB', categoryId],
          );
          await repository.insertCategory(
            const migration_models.Category(
              title: 'קטגוריה ללא תיאור',
              parentId: null,
              level: 0,
            ),
          );

          await repository.insertBook(
            migration_models.Book(
              id: 1,
              categoryId: categoryId,
              sourceId: sourceId,
              title: 'ספר בדיקה',
              authors: const [Author(name: 'רש"י')],
              filePath: path.join(tempDir.path, 'book.txt'),
              fileType: 'txt',
            ),
          );

          db.execute('BEGIN');
          try {
            for (var index = 2; index <= 1200; index++) {
              db.execute(
                '''
              INSERT INTO book (
                id, categoryId, sourceId, title, orderIndex, totalLines, filePath, fileType
              ) VALUES (?, ?, ?, ?, ?, 0, ?, 'txt')
              ''',
                [
                  index,
                  categoryId,
                  sourceId,
                  'ספר $index',
                  index,
                  path.join(tempDir.path, 'book_$index.txt'),
                ],
              );
            }
            db.execute('COMMIT');
          } catch (_) {
            db.execute('ROLLBACK');
            rethrow;
          }

          await provider.initialize();
          final library = await provider.buildLibraryCatalog(
            {
              'הלכה': {
                'heShortDesc': 'קצר מ-metadata',
                'heDesc': 'מורחב מ-metadata',
              },
            },
            tempDir.path,
          );
          // מסננים קטגוריית "ספרים אישיים" שעלולה להצטרף אוטומטית מ-user_books.db
          // הגלובלי ב-AppData של המכונה — לטסט אכפת רק מהקטגוריה שהוא יצר.
          final halachaCategory = library.subCategories.firstWhere(
            (c) => c.title == 'הלכה',
          );
          final books = halachaCategory.books;
          final targetBook = books.firstWhere(
            (book) => book.title == 'ספר בדיקה',
          );
          final categoryWithoutDescription = library.subCategories.firstWhere(
            (category) => category.title == 'קטגוריה ללא תיאור',
          );

          expect(books, hasLength(1200));
          expect(targetBook.author, 'רש"י');
          expect(halachaCategory.shortDescription, 'קצר מה-DB');
          expect(halachaCategory.description, 'מורחב מה-DB');
          expect(categoryWithoutDescription.shortDescription, isEmpty);
          expect(categoryWithoutDescription.description, isEmpty);

          final repositoryForSearch = DataRepository()
            ..library = Future.value(library);
          final results = await repositoryForSearch.findBooks(
            'רש"י',
            halachaCategory,
            sortByRatio: false,
          );

          expect(results, hasLength(1));
          expect(results.single.title, 'ספר בדיקה');
        } finally {
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryPath,
            previousLibraryPath ?? '',
          );
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryFolderName,
            previousFolderName ?? '',
          );
          await Settings.setValue<String>(
            SettingsRepository.keyDbEffectivePath,
            previousEffectiveDbPath ?? '',
          );
          await provider.sqliteProvider.dispose();
          provider.clearCache();
          database.close();
          // findBooks מחמם את AcronymsCache דרך FindRefDbIsolate, שמחזיק חיבור
          // RO משלו ל-seforim.db; dispose של ה-provider אינו סוגר אותו.
          await FindRefDbIsolate.suspendForExternalWrite();
          try {
            await tempDir.delete(recursive: true);
          } finally {
            await FindRefDbIsolate.resumeAfterExternalWrite();
          }
        }
      },
    );

    test(
      'buildLibraryCatalog: נתיב הקטגוריה מחושב פעם אחת לקטגוריה ונכון גם בקטגוריות אחיות ומקוננות',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria_db_category_paths',
        );
        final dbPath = path.join(
          tempDir.path,
          DatabaseConstants.databaseFileName,
        );
        final database = MyDatabase.withPath(dbPath);
        final repository = SeforimRepository(database);
        final provider = DatabaseLibraryProvider.instance;
        final previousDataRoot = AppPaths.cachedDataRootPath;
        final previousSliceMs = DatabaseLibraryProvider.catalogTreeSliceMs;
        final previousLibraryPath = Settings.getValue<String>(
          SettingsRepository.keyLibraryPath,
        );
        final previousFolderName = Settings.getValue<String>(
          SettingsRepository.keyLibraryFolderName,
        );
        final previousEffectiveDbPath = Settings.getValue<String>(
          SettingsRepository.keyDbEffectivePath,
        );

        try {
          await provider.sqliteProvider.dispose();
          await UserBooksDatabaseHolder.instance.close();
          AppPaths.debugOverrideDataRootPath(path.join(tempDir.path, 'data'));
          provider.clearCache();
          await repository.ensureInitialized();
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryPath,
            tempDir.path,
          );
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryFolderName,
            '',
          );
          await Settings.setValue<String>(
            SettingsRepository.keyDbEffectivePath,
            '',
          );

          final sourceId = await repository.insertSource('local-test', -10);
          Future<int> category(String title, {int? parentId}) =>
              repository.insertCategory(
                migration_models.Category(
                  title: title,
                  parentId: parentId,
                  level: parentId == null ? 0 : 1,
                ),
              );
          final tanachId = await category('תנ"ך');
          final torahId = await category('תורה', parentId: tanachId);
          final neviimId = await category('נביאים', parentId: tanachId);
          final halachaId = await category('הלכה');
          final booksByCategory = {
            torahId: ['בראשית', 'שמות'],
            neviimId: ['יהושע'],
            tanachId: ['מבוא לתנ"ך'],
            halachaId: ['משנה ברורה'],
          };
          var bookId = 0;
          for (final MapEntry(key: categoryId, value: titles)
              in booksByCategory.entries) {
            for (final title in titles) {
              bookId++;
              await repository.insertBook(
                migration_models.Book(
                  id: bookId,
                  categoryId: categoryId,
                  sourceId: sourceId,
                  title: title,
                  filePath: path.join(tempDir.path, 'book_$bookId.txt'),
                  fileType: 'txt',
                ),
              );
            }
          }

          await provider.initialize();
          final library = await provider.buildLibraryCatalog({}, tempDir.path);
          final books = {
            for (final book in library.getAllBooks())
              if (book.source.isOfficial) book.title: book,
          };

          const expectedPaths = {
            'בראשית': 'תנ"ך, תורה',
            'שמות': 'תנ"ך, תורה',
            'יהושע': 'תנ"ך, נביאים',
            'מבוא לתנ"ך': 'תנ"ך',
            'משנה ברורה': 'הלכה',
          };
          for (final MapEntry(key: title, value: expected)
              in expectedPaths.entries) {
            expect(books[title]?.categoryPath, expected, reason: title);
            expect(books[title]?.topics, expected, reason: title);
          }
          final [bereshit, shemot] = [books['בראשית']!, books['שמות']!];
          expect(identical(bereshit.categoryPath, shemot.categoryPath), isTrue);
          expect(identical(bereshit.topics, shemot.topics), isTrue);
          expect(
            await provider.findCategoryPathForBook(
              'יהושע',
              categoryId: neviimId,
            ),
            'תנ"ך, נביאים',
          );

          // מסירת חוט ה-UI לפני כל ספר (#7646) לא משנה את העץ.
          String shape(library_models.Library library) => [
            for (final book in library.getAllBooks())
              if (book.source.isOfficial) '${book.categoryPath}/${book.title}',
          ].join('|');
          final expectedShape = shape(library);
          final expectedTitles = await provider.getDatabaseOnlyBookTitles();
          DatabaseLibraryProvider.catalogTreeSliceMs = 0;
          var ticks = 0;
          final ticker = Timer.periodic(Duration.zero, (_) => ticks++);
          addTearDown(ticker.cancel);
          provider.populateUserBooksCategoryForTesting(
            targetCategory: shemot.category!,
            dbCategory: migration_models.Category(id: torahId, title: 'אישי'),
            booksByCategory: const {},
            categoriesByParent: const {},
            authorsByBookId: const {},
            metadata: const {},
          );
          final textBook = shemot as TextBook;
          final routeDuringBuild = Completer<(BookSource?, bool)>();
          final metadata = _TickRecordingMetadata(
            () => ticks,
            onLookup: (title) {
              if (title != 'בראשית') return;
              Timer.run(() {
                final source = provider.resolvedSourceForBook(textBook);
                routeDuringBuild.complete(
                  provider
                      .hasBook(textBook.title, torahId, 'txt')
                      .then(
                        (hasBook) => (source, hasBook),
                      ),
                );
              });
            },
          );
          final sliced = await provider.buildLibraryCatalog(
            metadata,
            tempDir.path,
          );
          ticker.cancel();
          expect(await routeDuringBuild.future, (BookSource.official, true));
          expect(shape(sliced), expectedShape);
          expect(await provider.getDatabaseOnlyBookTitles(), expectedTitles);
          // בין כל שני ספרים בעץ עבר סבב של לולאת האירועים.
          final ticksAtBooks = [
            for (final title in expectedPaths.keys) metadata.tickAt[title]!,
          ];
          expect(ticksAtBooks.toSet(), hasLength(ticksAtBooks.length));

          // ניקוי באמצע הבנייה לא משאיר מפתחות חלקיים שמסומנים כמלאים.
          final clearing = _TickRecordingMetadata(
            () => 0,
            onLookup: (title) {
              if (title == 'שמות') provider.clearCache();
            },
          );
          await provider.buildLibraryCatalog(clearing, tempDir.path);
          expect(await provider.getDatabaseOnlyBookTitles(), expectedTitles);

          final current = BookCompositeKey.create(
            title: 'ספר מהדור החדש',
            categoryId: torahId,
            fileType: 'txt',
          );
          final replacement = Completer<void>();
          final superseded = _TickRecordingMetadata(
            () => 0,
            onLookup: (title) {
              if (title != 'בראשית') return;
              Timer.run(() {
                provider.seedCacheForTesting(keys: {current});
                replacement.complete();
              });
            },
          );
          await provider.buildLibraryCatalog(superseded, tempDir.path);
          await replacement.future;
          expect(
            await provider.getDatabaseOnlyBookTitles(),
            {current.toStorageKey()},
          );
        } finally {
          DatabaseLibraryProvider.catalogTreeSliceMs = previousSliceMs;
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryPath,
            previousLibraryPath ?? '',
          );
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryFolderName,
            previousFolderName ?? '',
          );
          await Settings.setValue<String>(
            SettingsRepository.keyDbEffectivePath,
            previousEffectiveDbPath ?? '',
          );
          await provider.sqliteProvider.dispose();
          provider.clearCache();
          database.close();
          await UserBooksDatabaseHolder.instance.close();
          AppPaths.debugOverrideDataRootPath(previousDataRoot);
          try {
            await tempDir.delete(recursive: true);
          } catch (_) {}
        }
      },
    );

    test(
      'getLinksForBookRange מחזיר קישורים דרך Isolate.run ללא קריסת "object is unsendable"',
      () async {
        // רגרסיה: הסגירה של Isolate.run לכדה את this (עם FfiDatabase).
        // התיקון: חילוץ _sqliteProvider.dbPath למשתנה מקומי לפני הסגירה.
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria_db_links_isolate',
        );
        final dbPath = path.join(
          tempDir.path,
          DatabaseConstants.databaseFileName,
        );
        final database = MyDatabase.withPath(dbPath);
        final repository = SeforimRepository(database);
        final provider = DatabaseLibraryProvider.instance;
        final previousLibraryPath = Settings.getValue<String>(
          SettingsRepository.keyLibraryPath,
        );
        final previousEffectiveDbPath = Settings.getValue<String>(
          SettingsRepository.keyDbEffectivePath,
        );

        try {
          await provider.sqliteProvider.dispose();
          provider.clearCache();
          await repository.ensureInitialized();

          // connection_type נוצר אוטומטית ע"י ensureInitialized — REFERENCE=5
          final sourceId = await repository.insertSource('local', -10);
          final catId = await repository.insertCategory(
            const migration_models.Category(
              title: 'כללי',
              parentId: null,
              level: 0,
            ),
          );

          await Settings.setValue<String>(
            SettingsRepository.keyLibraryPath,
            tempDir.path,
          );
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryFolderName,
            '',
          );
          await Settings.setValue<String>(
            SettingsRepository.keyDbEffectivePath,
            '',
          );
          await provider.initialize();

          final db = await database.database;
          db.execute(
            "INSERT INTO book (id, categoryId, sourceId, title, orderIndex, totalLines, filePath, fileType) VALUES (1, $catId, $sourceId, 'בראשית', 1, 10, '/tmp/b.txt', 'txt')",
          );
          db.execute(
            "INSERT INTO book (id, categoryId, sourceId, title, orderIndex, totalLines, filePath, fileType) VALUES (2, $catId, $sourceId, 'מפרש', 1, 5, '/tmp/m.txt', 'txt')",
          );
          db.execute(
            "INSERT INTO line (id, bookId, lineIndex, content, heRef) VALUES (10, 1, 2, 'ב', 'ב')",
          );
          db.execute(
            "INSERT INTO line (id, bookId, lineIndex, content, heRef) VALUES (20, 2, 0, 'א', 'א')",
          );
          db.execute(
            'INSERT INTO link (sourceBookId, sourceLineId, targetLineId, targetBookId, connectionTypeId) VALUES (1, 10, 20, 2, 5)',
          );

          final links = await provider.getLinksForBookRange(
            'בראשית',
            1,
            'txt',
            startLineIndex: 0,
            endLineIndex: 5,
          );

          expect(links, hasLength(1));
          expect(links.first.path2, 'מפרש');
        } finally {
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryPath,
            previousLibraryPath ?? '',
          );
          await Settings.setValue<String>(
            SettingsRepository.keyDbEffectivePath,
            previousEffectiveDbPath ?? '',
          );
          await provider.sqliteProvider.dispose();
          provider.clearCache();
          database.close();
          await tempDir.delete(recursive: true);
        }
      },
    );

    test(
      'getAlternativeStructuresForBook מחזיר נתונים דרך Isolate.run ללא קריסת "object is unsendable"',
      () async {
        // רגרסיה: הסגירה של Isolate.run לכדה את this (עם FfiDatabase).
        // התיקון: חילוץ _sqliteProvider.dbPath למשתנה מקומי לפני הסגירה.
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria_db_alt_isolate',
        );
        final dbPath = path.join(
          tempDir.path,
          DatabaseConstants.databaseFileName,
        );
        final database = MyDatabase.withPath(dbPath);
        final repository = SeforimRepository(database);
        final provider = DatabaseLibraryProvider.instance;
        final previousLibraryPath = Settings.getValue<String>(
          SettingsRepository.keyLibraryPath,
        );
        final previousEffectiveDbPath = Settings.getValue<String>(
          SettingsRepository.keyDbEffectivePath,
        );

        try {
          await provider.sqliteProvider.dispose();
          provider.clearCache();
          await repository.ensureInitialized();

          await Settings.setValue<String>(
            SettingsRepository.keyLibraryPath,
            tempDir.path,
          );
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryFolderName,
            '',
          );
          await Settings.setValue<String>(
            SettingsRepository.keyDbEffectivePath,
            '',
          );

          final sourceId = await repository.insertSource('local', -10);
          final catId = await repository.insertCategory(
            const migration_models.Category(
              title: 'כללי',
              parentId: null,
              level: 0,
            ),
          );

          await provider.initialize();

          final db = await database.database;
          db.execute(
            "INSERT INTO book (id, categoryId, sourceId, title, orderIndex, totalLines, filePath, fileType) VALUES (1, $catId, $sourceId, 'בראשית', 1, 10, '/tmp/b.txt', 'txt')",
          );
          db.execute(
            "INSERT INTO alt_toc_structure (id, bookId, key, title, heTitle) VALUES (1, 1, 'chapters', 'Chapters', 'פרקים')",
          );
          db.execute("INSERT INTO tocText (id, text) VALUES (1, 'פרק א')");
          db.execute(
            'INSERT INTO alt_toc_entry (id, structureId, textId, level, isLastChild, hasChildren) '
            'VALUES (1, 1, 1, 0, 1, 0)',
          );

          final structures = await provider.getAlternativeStructuresForBook(
            TextBook(title: 'בראשית', categoryId: catId),
          );

          expect(structures, hasLength(1));
          expect(structures.first.heTitle, 'פרקים');
        } finally {
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryPath,
            previousLibraryPath ?? '',
          );
          await Settings.setValue<String>(
            SettingsRepository.keyDbEffectivePath,
            previousEffectiveDbPath ?? '',
          );
          await provider.sqliteProvider.dispose();
          provider.clearCache();
          database.close();
          await tempDir.delete(recursive: true);
        }
      },
    );

    test(
      'getAltTocEntriesWithLineIndex מחזיר lineIndex לערכים עם שורה ו-null לכותרות-אב, מסונן לפי structureId',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria_db_alt_entries',
        );
        final dbPath = path.join(
          tempDir.path,
          DatabaseConstants.databaseFileName,
        );
        final database = MyDatabase.withPath(dbPath);
        final repository = SeforimRepository(database);
        final provider = DatabaseLibraryProvider.instance;
        final previousLibraryPath = Settings.getValue<String>(
          SettingsRepository.keyLibraryPath,
        );
        final previousEffectiveDbPath = Settings.getValue<String>(
          SettingsRepository.keyDbEffectivePath,
        );

        try {
          await provider.sqliteProvider.dispose();
          provider.clearCache();
          await repository.ensureInitialized();

          await Settings.setValue<String>(
            SettingsRepository.keyLibraryPath,
            tempDir.path,
          );
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryFolderName,
            '',
          );
          await Settings.setValue<String>(
            SettingsRepository.keyDbEffectivePath,
            '',
          );

          final sourceId = await repository.insertSource('local', -10);
          final catId = await repository.insertCategory(
            const migration_models.Category(
              title: 'כללי',
              parentId: null,
              level: 0,
            ),
          );

          await provider.initialize();

          final db = await database.database;
          db.execute(
            "INSERT INTO book (id, categoryId, sourceId, title, orderIndex, totalLines, filePath, fileType) VALUES (1, $catId, $sourceId, 'בראשית', 1, 10, '/tmp/b.txt', 'txt')",
          );
          db.execute(
            "INSERT INTO alt_toc_structure (id, bookId, key, title, heTitle) VALUES (1, 1, 'Parasha', 'Parasha', 'פרשה')",
          );
          db.execute(
            "INSERT INTO alt_toc_structure (id, bookId, key, title, heTitle) VALUES (2, 1, 'Topic', 'Topic', 'נושא')",
          );
          db.execute(
            "INSERT INTO tocText (id, text) VALUES (1, 'ספר בראשית'), (2, 'פרשת בראשית'), (3, 'ערך זר')",
          );
          db.execute(
            "INSERT INTO line (id, bookId, lineIndex, content) VALUES (50, 1, 5, 'שורה')",
          );
          // מבנה 1: כותרת-אב בלי שורה + ילד עם שורה; מבנה 2: ערך שחייב להיות מסונן.
          db.execute(
            'INSERT INTO alt_toc_entry (id, structureId, parentId, textId, level, lineId) VALUES (1, 1, NULL, 1, 1, NULL)',
          );
          db.execute(
            'INSERT INTO alt_toc_entry (id, structureId, parentId, textId, level, lineId) VALUES (2, 1, 1, 2, 2, 50)',
          );
          db.execute(
            'INSERT INTO alt_toc_entry (id, structureId, parentId, textId, level, lineId) VALUES (3, 2, NULL, 3, 1, 50)',
          );

          final rows = await provider.getAltTocEntriesWithLineIndex(1);

          expect(rows, hasLength(2));
          expect(rows[0].id, 1);
          expect(rows[0].parentId, isNull);
          expect(rows[0].lineIndex, isNull);
          expect(rows[0].text, 'ספר בראשית');
          expect(rows[1].id, 2);
          expect(rows[1].parentId, 1);
          expect(rows[1].lineIndex, 5);
          expect(rows[1].level, 2);
        } finally {
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryPath,
            previousLibraryPath ?? '',
          );
          await Settings.setValue<String>(
            SettingsRepository.keyDbEffectivePath,
            previousEffectiveDbPath ?? '',
          );
          await provider.sqliteProvider.dispose();
          provider.clearCache();
          database.close();
          await tempDir.delete(recursive: true);
        }
      },
    );

    test(
      'כותרות ההדפסה מהמסד שומרות רמות ומקדימות הורה לילד באותה שורה',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria_db_alt_line_indices',
        );
        final dbPath = path.join(
          tempDir.path,
          DatabaseConstants.databaseFileName,
        );
        final database = MyDatabase.withPath(dbPath);
        final repository = SeforimRepository(database);
        final provider = DatabaseLibraryProvider.instance;
        final previousLibraryPath = Settings.getValue<String>(
          SettingsRepository.keyLibraryPath,
        );
        final previousEffectiveDbPath = Settings.getValue<String>(
          SettingsRepository.keyDbEffectivePath,
        );

        try {
          await provider.sqliteProvider.dispose();
          provider.clearCache();
          await repository.ensureInitialized();

          await Settings.setValue<String>(
            SettingsRepository.keyLibraryPath,
            tempDir.path,
          );
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryFolderName,
            '',
          );
          await Settings.setValue<String>(
            SettingsRepository.keyDbEffectivePath,
            '',
          );

          final sourceId = await repository.insertSource('local', -10);
          final catId = await repository.insertCategory(
            const migration_models.Category(
              title: 'כללי',
              parentId: null,
              level: 0,
            ),
          );

          await provider.initialize();

          final db = await database.database;
          db.execute(
            "INSERT INTO book (id, categoryId, sourceId, title, orderIndex, totalLines, filePath, fileType) VALUES (1, $catId, $sourceId, 'ספר', 1, 20, '/tmp/b.txt', 'txt')",
          );
          db.execute(
            "INSERT INTO alt_toc_structure (id, bookId, key, title, heTitle) VALUES (1, 1, 'Topic', 'Topic', 'נושא')",
          );
          db.execute(
            "INSERT INTO tocText (id, text) VALUES (1, 'הלכות א'), (2, 'סימן א'), (3, 'סימן ב'), (4, 'הלכות ב')",
          );
          db.execute(
            "INSERT INTO line (id, bookId, lineIndex, content) VALUES (50, 1, 5, 'א'), (80, 1, 8, 'ב'), (120, 1, 12, 'ג')",
          );
          // הילד נוסף לפני ההורה שחולק איתו שורה — הסדר חייב לא להיות תלוי ב-id.
          db.execute(
            'INSERT INTO alt_toc_entry (id, structureId, parentId, textId, level, lineId) VALUES '
            '(1, 1, 2, 2, 2, 50), (2, 1, NULL, 1, 1, 50), (3, 1, 2, 3, 2, 80), (4, 1, NULL, 4, 1, 120)',
          );

          final rows = await provider.getAltTocEntriesWithLineIndex(1);
          final headers = buildAltHeaderEntries(rows);

          expect(
            [for (final h in headers) (h.index, h.level, h.text)],
            [
              (5, 1, 'הלכות א'),
              (5, 2, 'הלכות א, סימן א'),
              (8, 2, 'הלכות א, סימן ב'),
              (12, 1, 'הלכות ב'),
            ],
          );
        } finally {
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryPath,
            previousLibraryPath ?? '',
          );
          await Settings.setValue<String>(
            SettingsRepository.keyDbEffectivePath,
            previousEffectiveDbPath ?? '',
          );
          await provider.sqliteProvider.dispose();
          provider.clearCache();
          database.close();
          await tempDir.delete(recursive: true);
        }
      },
    );

    test(
      'buildLibraryCatalog: הנושאים הם נתיב הקטגוריה, ושם עם פסיק או רווח בקצה מנורמל',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria_db_category_topics',
        );
        final dbPath = path.join(
          tempDir.path,
          DatabaseConstants.databaseFileName,
        );
        final database = MyDatabase.withPath(dbPath);
        final repository = SeforimRepository(database);
        final provider = DatabaseLibraryProvider.instance;
        final previousLibraryPath = Settings.getValue<String>(
          SettingsRepository.keyLibraryPath,
        );
        final previousFolderName = Settings.getValue<String>(
          SettingsRepository.keyLibraryFolderName,
        );
        final previousEffectiveDbPath = Settings.getValue<String>(
          SettingsRepository.keyDbEffectivePath,
        );

        try {
          await provider.sqliteProvider.dispose();
          provider.clearCache();
          await repository.ensureInitialized();
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryPath,
            tempDir.path,
          );
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryFolderName,
            '',
          );
          await Settings.setValue<String>(
            SettingsRepository.keyDbEffectivePath,
            '',
          );

          final sourceId = await repository.insertSource('local-test', -10);
          Future<int> category(String title, {int? parentId}) =>
              repository.insertCategory(
                migration_models.Category(
                  title: title,
                  parentId: parentId,
                  level: parentId == null ? 0 : 1,
                ),
              );
          final torahId = await category(
            'תורה',
            parentId: await category('תנ"ך'),
          );
          final responsaId = await category('שו"ת,חלק ב');
          final poskimId = await category(
            'פוסקים ',
            parentId: await category('הלכה'),
          );
          final musarId = await category(
            '\u00a0ספרי מוסר',
            parentId: await category('מוסר'),
          );
          final titleByCategory = {
            torahId: 'בראשית',
            responsaId: 'ספר תשובות',
            poskimId: 'ספר פסקים',
            musarId: 'מסילת ישרים',
          };
          var bookId = 0;
          for (final MapEntry(key: categoryId, value: title)
              in titleByCategory.entries) {
            bookId++;
            await repository.insertBook(
              migration_models.Book(
                id: bookId,
                categoryId: categoryId,
                sourceId: sourceId,
                title: title,
                filePath: path.join(tempDir.path, 'book_$bookId.txt'),
                fileType: 'txt',
              ),
            );
          }

          await provider.initialize();
          final library = await provider.buildLibraryCatalog({}, tempDir.path);
          final books = {
            for (final book in library.getAllBooks())
              if (book.source.isOfficial) book.title: book,
          };

          const expected = {
            'בראשית': (path: 'תנ"ך, תורה', topics: 'תנ"ך, תורה'),
            'ספר תשובות': (path: 'שו"ת,חלק ב', topics: 'שו"ת, חלק ב'),
            'ספר פסקים': (path: 'הלכה, פוסקים ', topics: 'הלכה, פוסקים'),
            'מסילת ישרים': (
              path: 'מוסר, \u00a0ספרי מוסר',
              topics: 'מוסר, ספרי מוסר',
            ),
          };
          for (final MapEntry(key: title, value: want) in expected.entries) {
            expect(books[title]?.categoryPath, want.path, reason: title);
            expect(books[title]?.topics, want.topics, reason: title);
          }
        } finally {
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryPath,
            previousLibraryPath ?? '',
          );
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryFolderName,
            previousFolderName ?? '',
          );
          await Settings.setValue<String>(
            SettingsRepository.keyDbEffectivePath,
            previousEffectiveDbPath ?? '',
          );
          await provider.sqliteProvider.dispose();
          provider.clearCache();
          database.close();
          await tempDir.delete(recursive: true);
        }
      },
    );

    test(
      'getLinkContent של קישור מוטמע בטקסט ("<כותרת>.txt" בלי תיקייה) מוצא את '
      'הספר הרשמי (issue #1997)',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria_inline_link_content',
        );
        final dbPath = path.join(
          tempDir.path,
          DatabaseConstants.databaseFileName,
        );
        final database = MyDatabase.withPath(dbPath);
        final repository = SeforimRepository(database);
        final provider = DatabaseLibraryProvider.instance;
        final previousLibraryPath = Settings.getValue<String>(
          SettingsRepository.keyLibraryPath,
        );
        final previousEffectiveDbPath = Settings.getValue<String>(
          SettingsRepository.keyDbEffectivePath,
        );

        try {
          await provider.sqliteProvider.dispose();
          provider.clearCache();
          await repository.ensureInitialized();
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryPath,
            tempDir.path,
          );
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryFolderName,
            '',
          );
          await Settings.setValue<String>(
            SettingsRepository.keyDbEffectivePath,
            '',
          );
          final sourceId = await repository.insertSource('local', -10);
          final catId = await repository.insertCategory(
            const migration_models.Category(
              title: 'כללי',
              parentId: null,
              level: 0,
            ),
          );
          await provider.initialize();

          final db = await database.database;
          db.execute(
            "INSERT INTO book (id, categoryId, sourceId, title, orderIndex, totalLines) VALUES (1, $catId, $sourceId, 'שמירת שבת כהלכתה - א', 1, 2)",
          );
          db.execute(
            "INSERT INTO line (id, bookId, lineIndex, content) VALUES (10, 1, 0, 'סעיף א'), (11, 1, 1, 'סעיף ב')",
          );

          final manager = LibraryProviderManager.instance;
          addTearDown(manager.resetForTesting);
          manager.seedMappingsForTesting(mapping: {}, providers: [provider]);
          for (final suffix in ['.txt', '.text', '.TXT']) {
            final link = inlineLinkFromPreviewUrl(
              'otzaria://inline-link?path='
              '${Uri.encodeComponent('שמירת שבת כהלכתה - א$suffix')}&index=2',
            )!;
            final before = DbReadWorker.sentMessageCount;
            expect(await manager.getLinkContent(link), 'סעיף ב');
            expect(DbReadWorker.sentMessageCount, greaterThan(before));
          }
        } finally {
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryPath,
            previousLibraryPath ?? '',
          );
          await Settings.setValue<String>(
            SettingsRepository.keyDbEffectivePath,
            previousEffectiveDbPath ?? '',
          );
          await provider.sqliteProvider.dispose();
          provider.clearCache();
          database.close();
          await tempDir.delete(recursive: true);
        }
      },
    );

    test(
      'buildLibraryCatalog ממזג ספרים אישיים קיימים מול user_books',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria_user_books_merge',
        );
        final libraryPath = path.join(tempDir.path, 'library');
        final dataRootPath = path.join(tempDir.path, 'data_root');
        final dbPath = path.join(
          libraryPath,
          DatabaseConstants.databaseFileName,
        );
        final database = MyDatabase.withPath(dbPath);
        final repository = SeforimRepository(database);
        final provider = DatabaseLibraryProvider.instance;
        final previousLibraryPath = Settings.getValue<String>(
          SettingsRepository.keyLibraryPath,
        );
        final previousFolderName = Settings.getValue<String>(
          SettingsRepository.keyLibraryFolderName,
        );
        final previousEffectiveDbPath = Settings.getValue<String>(
          SettingsRepository.keyDbEffectivePath,
        );
        final previousDataRootPath = AppPaths.cachedDataRootPath;

        // ניקיון בעזרת addTearDown במקום try/finally: כל קריאה רצה
        // בנפרד גם אם הקודמת זורקת, ולכן הטסט לא משאיר Settings מלוכלכים
        // לטסטים הבאים גם אם רק חלק מהשלבים מצליחים.
        // addTearDown מבצע ב-LIFO — נרשום בסדר הפוך לרצוי, כדי שתחילה
        // ייסגרו ה-DBs ואחר כך תימחק התיקייה הזמנית.
        addTearDown(() => tempDir.delete(recursive: true));
        addTearDown(() => database.close());
        addTearDown(() => provider.clearCache());
        addTearDown(() => provider.sqliteProvider.dispose());
        addTearDown(
          () => AppPaths.debugOverrideDataRootPath(previousDataRootPath),
        );
        addTearDown(() => UserBooksDatabaseHolder.instance.close());
        addTearDown(() async {
          await Settings.setValue<String>(
            SettingsRepository.keyDbEffectivePath,
            previousEffectiveDbPath ?? '',
          );
        });
        addTearDown(() async {
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryFolderName,
            previousFolderName ?? '',
          );
        });
        addTearDown(() async {
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryPath,
            previousLibraryPath ?? '',
          );
        });

        await Directory(libraryPath).create(recursive: true);
        await provider.sqliteProvider.dispose();
        provider.clearCache();
        await UserBooksDatabaseHolder.instance.close();
        AppPaths.debugOverrideDataRootPath(dataRootPath);
        await repository.ensureInitialized();

        await Settings.setValue<String>(
          SettingsRepository.keyLibraryPath,
          libraryPath,
        );
        await Settings.setValue<String>(
          SettingsRepository.keyLibraryFolderName,
          '',
        );
        await Settings.setValue<String>(
          SettingsRepository.keyDbEffectivePath,
          '',
        );

        final sourceId = await repository.insertSource('local-test', -10);
        final personalCategoryId = await repository.insertCategory(
          const migration_models.Category(
            title: 'ספרים אישיים',
            parentId: null,
            level: 0,
            orderIndex: 1,
          ),
        );
        final existingFolderId = await repository.insertCategory(
          migration_models.Category(
            title: 'תיקייה קיימת',
            parentId: personalCategoryId,
            level: 1,
            orderIndex: 1,
          ),
        );

        await repository.insertBook(
          migration_models.Book(
            id: 1,
            categoryId: existingFolderId,
            sourceId: sourceId,
            title: 'ספר ראשי',
            filePath: path.join(tempDir.path, 'main_book.txt'),
            fileType: 'txt',
          ),
        );

        final userBooksRepository =
            await UserBooksDatabaseHolder.instance.repository;
        final userSourceId = await userBooksRepository.insertSource(
          'user-test',
          -20,
        );
        final userPersonalCategoryId = await userBooksRepository.insertCategory(
          const migration_models.Category(
            title: 'ספרים אישיים',
            parentId: null,
            level: 0,
            orderIndex: 1,
          ),
        );
        final userExistingFolderId = await userBooksRepository.insertCategory(
          migration_models.Category(
            title: 'תיקייה קיימת',
            parentId: userPersonalCategoryId,
            level: 1,
            orderIndex: 1,
          ),
        );
        final nestedFolderId = await userBooksRepository.insertCategory(
          migration_models.Category(
            title: 'תת קטגוריה',
            parentId: userExistingFolderId,
            level: 2,
            orderIndex: 1,
          ),
        );

        await userBooksRepository.insertBook(
          migration_models.Book(
            categoryId: userExistingFolderId,
            sourceId: userSourceId,
            title: 'ספר משתמש',
            filePath: path.join(tempDir.path, 'user_book.txt'),
            fileType: 'txt',
          ),
        );
        await userBooksRepository.insertBook(
          migration_models.Book(
            categoryId: nestedFolderId,
            sourceId: userSourceId,
            title: 'ספר פנימי',
            filePath: path.join(tempDir.path, 'nested_user_book.txt'),
            fileType: 'txt',
          ),
        );

        await provider.initialize();
        final library = await provider.buildLibraryCatalog({}, libraryPath);

        final personalCategories = library.subCategories.where(
          (c) => c.title == 'ספרים אישיים',
        );
        expect(personalCategories, hasLength(1));

        final personalCategory = personalCategories.single;
        final mergedCategories = personalCategory.subCategories.where(
          (c) => c.title == 'תיקייה קיימת',
        );
        expect(mergedCategories, hasLength(1));

        final mergedCategory = mergedCategories.single;
        expect(mergedCategory.parent, same(personalCategory));
        expect(
          mergedCategory.books.map((book) => book.title),
          containsAll(['ספר ראשי', 'ספר משתמש']),
        );

        final mainBook = mergedCategory.books.firstWhere(
          (book) => book.title == 'ספר ראשי',
        );
        final userBook = mergedCategory.books.firstWhere(
          (book) => book.title == 'ספר משתמש',
        );
        expect(mainBook.category, same(mergedCategory));
        expect(userBook.category, same(mergedCategory));

        final nestedCategories = mergedCategory.subCategories.where(
          (c) => c.title == 'תת קטגוריה',
        );
        expect(nestedCategories, hasLength(1));

        final nestedCategory = nestedCategories.single;
        expect(nestedCategory.parent, same(mergedCategory));
        expect(nestedCategory.path, '/ספרים אישיים/תיקייה קיימת/תת קטגוריה');
        expect(nestedCategory.books, hasLength(1));
        expect(nestedCategory.books.single.title, 'ספר פנימי');
        expect(nestedCategory.books.single.category, same(nestedCategory));
      },
    );

    test(
      'getLinkContent קורא מהקובץ עבור ספר משתמש file-backed (ללא שורות ב-DB)',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria_file_backed_link_content',
        );
        final libraryPath = path.join(tempDir.path, 'library');
        final dataRootPath = path.join(tempDir.path, 'data_root');
        final dbPath = path.join(
          libraryPath,
          DatabaseConstants.databaseFileName,
        );
        final database = MyDatabase.withPath(dbPath);
        final repository = SeforimRepository(database);
        final provider = DatabaseLibraryProvider.instance;
        final previousLibraryPath = Settings.getValue<String>(
          SettingsRepository.keyLibraryPath,
        );
        final previousFolderName = Settings.getValue<String>(
          SettingsRepository.keyLibraryFolderName,
        );
        final previousEffectiveDbPath = Settings.getValue<String>(
          SettingsRepository.keyDbEffectivePath,
        );
        final previousDataRootPath = AppPaths.cachedDataRootPath;

        addTearDown(() => tempDir.delete(recursive: true));
        addTearDown(() => provider.clearCache());
        addTearDown(() => provider.sqliteProvider.dispose());
        addTearDown(
          () => AppPaths.debugOverrideDataRootPath(previousDataRootPath),
        );
        // cache.db נפתח תחת ה-dataRoot הזמני ע"י מטמון ה-docx — חובה לסגור
        // לפני מחיקת התיקייה.
        addTearDown(() => CacheDatabaseHolder.instance.close());
        addTearDown(() => UserBooksDatabaseHolder.instance.close());
        addTearDown(() async {
          await Settings.setValue<String>(
            SettingsRepository.keyDbEffectivePath,
            previousEffectiveDbPath ?? '',
          );
        });
        addTearDown(() async {
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryFolderName,
            previousFolderName ?? '',
          );
        });
        addTearDown(() async {
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryPath,
            previousLibraryPath ?? '',
          );
        });

        await Directory(libraryPath).create(recursive: true);
        await provider.sqliteProvider.dispose();
        provider.clearCache();
        await UserBooksDatabaseHolder.instance.close();
        AppPaths.debugOverrideDataRootPath(dataRootPath);
        // יוצר את סכימת ה-DB הרשמי ונסגר מיד — provider.initialize פותח את
        // אותו קובץ, וחיבור פתוח מקביל גורם ל-"database is locked".
        await repository.ensureInitialized();
        final officialDb = await database.database;
        officialDb.execute(
          "INSERT INTO source (id, name) VALUES (1, 'official-test')",
        );
        officialDb.execute(
          "INSERT INTO category (id, title, level) "
          "VALUES (1, 'כללי', 0), (2, 'מהדורה אחרת', 0)",
        );
        officialDb.execute(
          "INSERT INTO book (id, categoryId, sourceId, title, totalLines) "
          "VALUES (1, 1, 1, 'הערות לבדיקה', 2)",
        );
        officialDb.execute(
          "INSERT INTO book (id, categoryId, sourceId, title, totalLines, fileType, filePath) "
          "VALUES (2, 1, 1, 'מפרש רשמי עם נתיב חסר', 4, 'txt', ?1), "
          "(3, 2, 1, 'מפרש רשמי עם נתיב חסר', 1, 'txt', ?1)",
          [path.join(tempDir.path, 'missing_official.txt')],
        );
        officialDb.execute(
          "INSERT INTO line (id, bookId, lineIndex, content) "
          "VALUES (1, 1, 0, 'כותרת רשמית'), (2, 1, 1, 'תוכן רשמי'), "
          "(3, 2, 0, 'שורה רשמית ראשונה'), (4, 2, 1, 'שורה רשמית שנייה'), "
          "(5, 2, 3, '<b>תוכן</b><br>המשך'), (6, 3, 0, 'תוכן מהמהדורה האחרת')",
        );
        database.close();

        await Settings.setValue<String>(
          SettingsRepository.keyLibraryPath,
          libraryPath,
        );
        await Settings.setValue<String>(
          SettingsRepository.keyLibraryFolderName,
          '',
        );
        await Settings.setValue<String>(
          SettingsRepository.keyDbEffectivePath,
          '',
        );

        // קובץ טקסט בסגנון תיקייה מותאמת בלי "הוסף למסד הנתונים" — CRLF,
        // והספר נרשם ב-user_books.db עם filePath בלבד (totalLines=0).
        final bookFile = File(path.join(tempDir.path, 'הערות לבדיקה.txt'));
        await bookFile.writeAsString(
          'שורה ראשונה\r\nשורה שנייה\r\nשורה שלישית',
        );

        final userBooksRepository =
            await UserBooksDatabaseHolder.instance.repository;
        final userSourceId = await userBooksRepository.insertSource(
          'user-test',
          -20,
        );
        final userCategoryId = await userBooksRepository.insertCategory(
          const migration_models.Category(
            title: 'ספרים אישיים',
            parentId: null,
            level: 0,
            orderIndex: 1,
          ),
        );
        await userBooksRepository.insertBook(
          migration_models.Book(
            categoryId: userCategoryId,
            sourceId: userSourceId,
            title: 'הערות לבדיקה',
            filePath: bookFile.path,
            fileType: 'txt',
          ),
        );

        // ספר שני באותה כותרת בקטגוריה אחרת — לאימות הבחנה לפי targetCategoryId.
        final otherFile = File(path.join(tempDir.path, 'הערות אחרות.txt'));
        await otherFile.writeAsString('תוכן מהקטגוריה השנייה');
        final otherCategoryId = await userBooksRepository.insertCategory(
          const migration_models.Category(
            title: 'תיקייה שנייה',
            parentId: null,
            level: 0,
            orderIndex: 2,
          ),
        );
        await userBooksRepository.insertBook(
          migration_models.Book(
            categoryId: otherCategoryId,
            sourceId: userSourceId,
            title: 'הערות לבדיקה',
            filePath: otherFile.path,
            fileType: 'txt',
          ),
        );

        await provider.initialize();

        final manager = LibraryProviderManager.instance;
        addTearDown(manager.resetForTesting);
        for (final suffix in ['.txt', '.text']) {
          final titleFile = File(
            path.join(tempDir.path, 'הערות לבדיקה$suffix.txt'),
          );
          await titleFile.writeAsString('כותרת מקורית\nתוכן של $suffix');
          final title = getTitleFromPath(titleFile.path);
          expect(title, 'הערות לבדיקה$suffix');
          await userBooksRepository.insertBook(
            migration_models.Book(
              categoryId: userCategoryId,
              sourceId: userSourceId,
              title: title,
              filePath: titleFile.path,
              fileType: 'txt',
            ),
          );
          final key = BookCompositeKey.create(
            title: title,
            categoryId: userCategoryId,
            fileType: 'txt',
            source: BookSource.user,
          );
          // גם כששם מנורמל ממופה לספק, ה-Link המקורי קובע את הכותרת.
          for (final mapping in [
            <BookCompositeKey, DatabaseLibraryProvider>{},
            {key: provider},
            {
              key: provider,
              BookCompositeKey.create(
                title: 'הערות לבדיקה',
                categoryId: userCategoryId,
                source: BookSource.user,
              ): provider,
            },
          ]) {
            manager.seedMappingsForTesting(
              mapping: mapping,
              providers: [provider],
            );
            for (final source in [BookSource.user, BookSource.official]) {
              expect(
                await manager.getLinkContent(
                  Link(
                    heRef: title,
                    index1: 1,
                    path2: title,
                    index2: 2,
                    connectionType: 'commentary',
                    targetSource: source,
                    targetCategoryId: userCategoryId,
                    targetFileType: 'txt',
                  ),
                ),
                source.isUser ? 'תוכן של $suffix' : 'תוכן רשמי',
              );
            }
          }
        }

        final single = await provider.getLinkContent(
          Link(
            heRef: 'הערות',
            index1: 1,
            path2: 'הערות לבדיקה',
            index2: 2,
            connectionType: 'commentary',
            targetSource: BookSource.user,
          ),
        );
        expect(single, 'שורה שנייה');

        expect(
          await provider.getLinkContent(
            Link(
              heRef: 'הערות',
              index1: 1,
              path2: 'הערות לבדיקה.txt',
              index2: 3,
              connectionType: 'commentary',
              targetSource: BookSource.user,
            ),
          ),
          'שגיאה: אינדקס מחוץ לטווח',
        );

        final range = await provider.getLinkContent(
          Link(
            heRef: 'הערות',
            index1: 1,
            path2: 'הערות לבדיקה',
            index2: 2,
            index2End: 3,
            connectionType: 'commentary',
            targetSource: BookSource.user,
          ),
        );
        expect(range, 'שורה שנייה<br>שורה שלישית');

        final outOfRange = await provider.getLinkContent(
          Link(
            heRef: 'הערות',
            index1: 1,
            path2: 'הערות לבדיקה',
            index2: 99,
            connectionType: 'commentary',
            targetSource: BookSource.user,
          ),
        );
        expect(outOfRange, 'שגיאה: אינדקס מחוץ לטווח');

        // targetCategoryId מבחין בין שני ספרים בעלי אותה כותרת.
        final fromOtherCategory = await provider.getLinkContent(
          Link(
            heRef: 'הערות',
            index1: 1,
            path2: 'הערות לבדיקה',
            index2: 1,
            connectionType: 'commentary',
            targetSource: BookSource.user,
            targetCategoryId: otherCategoryId,
          ),
        );
        expect(fromOtherCategory, 'תוכן מהקטגוריה השנייה');

        // ספר docx file-backed — התוכן עובר דרך ממיר ה-docx, ושורה 1 היא
        // תמיד <h1> עם כותרת הספר.
        final docxFile = File(path.join(tempDir.path, 'ספר דוקס.docx'));
        await docxFile.writeAsBytes(_buildMinimalDocx('תוכן פסקה'));
        await userBooksRepository.insertBook(
          migration_models.Book(
            categoryId: userCategoryId,
            sourceId: userSourceId,
            title: 'ספר דוקס',
            filePath: docxFile.path,
            fileType: 'docx',
          ),
        );
        final docxContent = await provider.getLinkContent(
          Link(
            heRef: 'דוקס',
            index1: 1,
            path2: 'ספר דוקס',
            index2: 1,
            connectionType: 'commentary',
            targetSource: BookSource.user,
          ),
        );
        expect(docxContent, '<h1>ספר דוקס</h1>');

        // ספר PDF file-backed — קובץ בינארי לא מועבר למפענח הטקסט; נופל
        // למסלול ה-DB (שאין בו שורות) ומחזיר את הודעת השגיאה הרגילה.
        final pdfFile = File(path.join(tempDir.path, 'ספר סרוק.pdf'));
        await pdfFile.writeAsBytes([0x25, 0x50, 0x44, 0x46, 0x00, 0xFF, 0xFE]);
        await userBooksRepository.insertBook(
          migration_models.Book(
            categoryId: userCategoryId,
            sourceId: userSourceId,
            title: 'ספר סרוק',
            filePath: pdfFile.path,
            fileType: 'pdf',
          ),
        );
        final pdfContent = await provider.getLinkContent(
          Link(
            heRef: 'סרוק',
            index1: 1,
            path2: 'ספר סרוק',
            index2: 1,
            connectionType: 'commentary',
            targetSource: BookSource.user,
          ),
        );
        expect(pdfContent, 'שגיאה: אינדקס מחוץ לטווח');

        for (final identity in [
          (source: BookSource.user, categoryId: 1, bookId: 2, fileType: 'txt'),
          (
            source: BookSource.official,
            categoryId: 9,
            bookId: 2,
            fileType: 'txt',
          ),
          (
            source: BookSource.official,
            categoryId: 1,
            bookId: 9,
            fileType: 'txt',
          ),
          (
            source: BookSource.official,
            categoryId: 1,
            bookId: 2,
            fileType: 'docx',
          ),
        ]) {
          expect(
            await provider.getLinkContent(
              Link(
                heRef: 'מפרש רשמי',
                index1: 1,
                path2: 'מפרש רשמי עם נתיב חסר',
                index2: 2,
                connectionType: 'commentary',
                targetSource: identity.source,
                targetCategoryId: identity.categoryId,
                targetBookId: identity.bookId,
                targetFileType: identity.fileType,
              ),
            ),
            'שגיאה: הקובץ לא נמצא',
            reason: 'יעד שונה: $identity',
          );
        }

        // ספר רשמי עם filePath חסר ושורות שמורות במסד: גם פתיחת הספר וגם
        // חלונית המפרשים נופלים לשורות שב-DB במקום להחזיר "הקובץ לא נמצא".
        final missingFileReports = <Map<String, String?>>[];
        var reportArrived = Completer<void>();
        MissingLinkFileLog.reportForTesting = (details) {
          missingFileReports.add(details);
          if (!reportArrived.isCompleted) reportArrived.complete();
        };
        addTearDown(MissingLinkFileLog.resetForTesting);
        expect(
          await provider.getBookText(
            'מפרש רשמי עם נתיב חסר',
            1,
            'txt',
            preferSource: BookSource.official,
          ),
          'שורה רשמית ראשונה\nשורה רשמית שנייה\n<b>תוכן</b><br>המשך',
        );
        final officialLink = Link(
          heRef: 'מפרש רשמי',
          index1: 1,
          path2: 'מפרש רשמי עם נתיב חסר',
          index2: 1,
          index2End: 4,
          connectionType: 'commentary',
          targetSource: BookSource.official,
          targetCategoryId: 1,
        );
        expect(await provider.getLinkContentLines(officialLink), [
          (lineIndex: 0, content: 'שורה רשמית ראשונה'),
          (lineIndex: 1, content: 'שורה רשמית שנייה'),
          (lineIndex: 3, content: '<b>תוכן</b><br>המשך'),
        ]);
        // קישור לשם קודם של ספר רשמי נפתר לפי מזהה הספר (#7831).
        expect(
          await provider.getLinkContentLines(
            Link(
              heRef: 'מפרש רשמי',
              index1: 1,
              path2: 'שם קודם של המפרש הרשמי',
              index2: 1,
              index2End: 2,
              connectionType: 'commentary',
              targetSource: BookSource.official,
              targetCategoryId: 1,
              targetBookId: 2,
              targetFileType: 'txt',
            ),
          ),
          [
            (lineIndex: 0, content: 'שורה רשמית ראשונה'),
            (lineIndex: 1, content: 'שורה רשמית שנייה'),
          ],
        );
        expect(missingFileReports, isEmpty);
        expect(
          await provider.getLinkContent(officialLink.withTargetRange(3, 4)),
          'שגיאה: אינדקס מחוץ לטווח',
        );
        await reportArrived.future.timeout(const Duration(seconds: 1));
        expect(
          await provider.getLinkContent(
            Link(
              heRef: officialLink.heRef,
              index1: 1,
              path2: officialLink.path2,
              index2: 1,
              connectionType: 'commentary',
            ),
          ),
          'שגיאה: הקובץ לא נמצא',
        );

        MissingLinkFileLog.resetForTesting();
        missingFileReports.clear();
        reportArrived = Completer<void>();
        MissingLinkFileLog.reportForTesting = (details) {
          missingFileReports.add(details);
          if (!reportArrived.isCompleted) reportArrived.complete();
        };

        // ספר אישי עם filePath וגם שורות שמורות: כשהקובץ קיים הוא קודם;
        // כשהקובץ נמחק, גם חלונית המפרשים נופלת לשורות שבמסד כמו פתיחת הספר.
        final fallbackUserFile = File(path.join(tempDir.path, 'מפרש אישי.txt'));
        await fallbackUserFile.writeAsString('מהקובץ 1\nמהקובץ 2');
        final fallbackUserBookId = await userBooksRepository.insertBook(
          migration_models.Book(
            categoryId: userCategoryId,
            sourceId: userSourceId,
            title: 'מפרש אישי עם גיבוי',
            filePath: fallbackUserFile.path,
            fileType: 'txt',
            totalLines: 2,
          ),
        );
        await userBooksRepository.insertLinesBatch([
          migration_models.Line(
            bookId: fallbackUserBookId,
            lineIndex: 0,
            content: 'מהמסד 1',
          ),
          migration_models.Line(
            bookId: fallbackUserBookId,
            lineIndex: 1,
            content: 'מהמסד 2',
          ),
        ]);
        final userFallbackLink = Link(
          heRef: 'מפרש אישי',
          index1: 1,
          path2: 'מפרש אישי עם גיבוי',
          index2: 2,
          connectionType: 'commentary',
          targetSource: BookSource.user,
        );
        expect(await provider.getLinkContent(userFallbackLink), 'מהקובץ 2');
        await fallbackUserFile.delete();
        expect(
          await provider.getBookText(
            'מפרש אישי עם גיבוי',
            userCategoryId,
            'txt',
            preferSource: BookSource.user,
          ),
          'מהמסד 1\nמהמסד 2',
        );
        expect(await provider.getLinkContent(userFallbackLink), 'מהמסד 2');
        expect(missingFileReports, isEmpty);

        await Directory(fallbackUserFile.path).create();
        expect(
          await provider.getLinkContent(userFallbackLink),
          'שגיאה בטעינת תוכן המפרש',
        );

        // ספר אישי עם filePath חסר וללא שורות שמורות ממשיך להחזיר "הקובץ לא נמצא".
        await userBooksRepository.insertBook(
          migration_models.Book(
            categoryId: userCategoryId,
            sourceId: userSourceId,
            title: 'מפרש אישי חסר לגמרי',
            filePath: path.join(tempDir.path, 'does_not_exist.txt'),
            fileType: 'txt',
          ),
        );
        expect(
          await provider.getLinkContent(
            Link(
              heRef: 'חסר',
              index1: 1,
              path2: 'מפרש אישי חסר לגמרי',
              index2: 1,
              connectionType: 'commentary',
              targetSource: BookSource.user,
            ),
          ),
          'שגיאה: הקובץ לא נמצא',
        );
        await reportArrived.future.timeout(const Duration(seconds: 1));
        expect(missingFileReports, hasLength(1));
        expect(
          missingFileReports.single,
          containsPair('Resolved source', BookSource.user.wireKey),
        );

        MissingLinkFileLog.resetForTesting();
        final logStarted = Completer<void>();
        final logGate = Completer<void>();
        addTearDown(() {
          if (!logGate.isCompleted) logGate.complete();
          MissingLinkFileLog.resetForTesting();
        });
        MissingLinkFileLog.reportForTesting = (_) {
          logStarted.complete();
          return logGate.future;
        };
        final pendingLogResult = provider.getLinkContent(
          Link(
            heRef: 'חסר',
            index1: 1,
            path2: 'מפרש אישי חסר לגמרי',
            index2: 1,
            connectionType: 'commentary',
            targetSource: BookSource.user,
          ),
        );
        expect(await pendingLogResult, 'שגיאה: הקובץ לא נמצא');
        await logStarted.future.timeout(const Duration(seconds: 1));
        expect(logGate.isCompleted, isFalse);
        logGate.completeError(StateError('diagnostic callback failed'));
        await Future<void>.delayed(Duration.zero);
      },
    );

    test(
      'buildLibraryCatalog ממזג ספרים אישיים לעץ הראשי לפי שם כשההגדרה מופעלת',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria_user_books_root_merge',
        );
        final libraryPath = path.join(tempDir.path, 'library');
        final dataRootPath = path.join(tempDir.path, 'data_root');
        final dbPath = path.join(
          libraryPath,
          DatabaseConstants.databaseFileName,
        );
        final database = MyDatabase.withPath(dbPath);
        final repository = SeforimRepository(database);
        final provider = DatabaseLibraryProvider.instance;
        final previousLibraryPath = Settings.getValue<String>(
          SettingsRepository.keyLibraryPath,
        );
        final previousFolderName = Settings.getValue<String>(
          SettingsRepository.keyLibraryFolderName,
        );
        final previousEffectiveDbPath = Settings.getValue<String>(
          SettingsRepository.keyDbEffectivePath,
        );
        final previousMergeFlag = Settings.getValue<bool>(
          SettingsRepository.keyMergeUserBooksIntoLibrary,
        );
        final previousDataRootPath = AppPaths.cachedDataRootPath;

        addTearDown(() => tempDir.delete(recursive: true));
        addTearDown(() => database.close());
        addTearDown(() => provider.clearCache());
        addTearDown(() => provider.sqliteProvider.dispose());
        addTearDown(
          () => AppPaths.debugOverrideDataRootPath(previousDataRootPath),
        );
        addTearDown(() => UserBooksDatabaseHolder.instance.close());
        addTearDown(() async {
          await Settings.setValue<bool>(
            SettingsRepository.keyMergeUserBooksIntoLibrary,
            previousMergeFlag ?? false,
          );
        });
        addTearDown(() async {
          await Settings.setValue<String>(
            SettingsRepository.keyDbEffectivePath,
            previousEffectiveDbPath ?? '',
          );
        });
        addTearDown(() async {
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryFolderName,
            previousFolderName ?? '',
          );
        });
        addTearDown(() async {
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryPath,
            previousLibraryPath ?? '',
          );
        });

        await Directory(libraryPath).create(recursive: true);
        await provider.sqliteProvider.dispose();
        provider.clearCache();
        await UserBooksDatabaseHolder.instance.close();
        AppPaths.debugOverrideDataRootPath(dataRootPath);
        await repository.ensureInitialized();

        await Settings.setValue<String>(
          SettingsRepository.keyLibraryPath,
          libraryPath,
        );
        await Settings.setValue<String>(
          SettingsRepository.keyLibraryFolderName,
          '',
        );
        await Settings.setValue<String>(
          SettingsRepository.keyDbEffectivePath,
          '',
        );
        // הפעלת מצב המיזוג שאנו רוצים לבדוק.
        await Settings.setValue<bool>(
          SettingsRepository.keyMergeUserBooksIntoLibrary,
          true,
        );

        // seforim.db: קטגוריית-שורש "חסידות" עם תת "ברסלב" וספר ראשי בתוכה.
        final sourceId = await repository.insertSource('local-test', -10);
        final hasidutCategoryId = await repository.insertCategory(
          const migration_models.Category(
            title: 'חסידות',
            parentId: null,
            level: 0,
            orderIndex: 1,
          ),
        );
        final breslevCategoryId = await repository.insertCategory(
          migration_models.Category(
            title: 'ברסלב',
            parentId: hasidutCategoryId,
            level: 1,
            orderIndex: 1,
          ),
        );
        await repository.insertBook(
          migration_models.Book(
            id: 1,
            categoryId: breslevCategoryId,
            sourceId: sourceId,
            title: 'ליקוטי מוהר"ן',
            filePath: path.join(tempDir.path, 'main_book.txt'),
            fileType: 'txt',
          ),
        );

        // user_books.db: המשתמש בחר תיקיית-שורש "מסמכים" (זו לא צריכה
        // להופיע בעץ במצב מיזוג). בתוכה:
        //   חסידות/ברסלב/ספר ברסלב אישי  →  אמור להתמזג עם "חסידות/ברסלב"
        //   שיעורים/שיעור שבועי         →  אמור להופיע בשורש (אין התאמה)
        //   קובץ ישיר בתוך "מסמכים"      →  אמור להופיע בשורש הספרייה
        final userBooksRepository =
            await UserBooksDatabaseHolder.instance.repository;
        final userSourceId = await userBooksRepository.insertSource(
          'user-test',
          -20,
        );
        final userPersonalCategoryId = await userBooksRepository.insertCategory(
          const migration_models.Category(
            title: 'ספרים אישיים',
            parentId: null,
            level: 0,
            orderIndex: 1,
          ),
        );
        // "מסמכים" — התיקייה שהמשתמש בחר.
        final pickedFolderId = await userBooksRepository.insertCategory(
          migration_models.Category(
            title: 'מסמכים',
            parentId: userPersonalCategoryId,
            level: 1,
            orderIndex: 1,
          ),
        );
        final userHasidutId = await userBooksRepository.insertCategory(
          migration_models.Category(
            title: 'חסידות',
            parentId: pickedFolderId,
            level: 2,
            orderIndex: 1,
          ),
        );
        final userBreslevId = await userBooksRepository.insertCategory(
          migration_models.Category(
            title: 'ברסלב',
            parentId: userHasidutId,
            level: 3,
            orderIndex: 1,
          ),
        );
        final unmatchedCategoryId = await userBooksRepository.insertCategory(
          migration_models.Category(
            title: 'שיעורים',
            parentId: pickedFolderId,
            level: 2,
            orderIndex: 2,
          ),
        );
        await userBooksRepository.insertBook(
          migration_models.Book(
            categoryId: userBreslevId,
            sourceId: userSourceId,
            title: 'ספר ברסלב אישי',
            filePath: path.join(tempDir.path, 'user_breslev_book.txt'),
            fileType: 'txt',
          ),
        );
        await userBooksRepository.insertBook(
          migration_models.Book(
            categoryId: unmatchedCategoryId,
            sourceId: userSourceId,
            title: 'שיעור שבועי',
            filePath: path.join(tempDir.path, 'shiur.txt'),
            fileType: 'txt',
          ),
        );
        // קובץ שיושב ישירות בתוך "מסמכים" — צריך להגיע לשורש הספרייה.
        await userBooksRepository.insertBook(
          migration_models.Book(
            categoryId: pickedFolderId,
            sourceId: userSourceId,
            title: 'מכתב אישי',
            filePath: path.join(tempDir.path, 'letter.txt'),
            fileType: 'txt',
          ),
        );

        await provider.initialize();
        final library = await provider.buildLibraryCatalog({}, libraryPath);

        // "מסמכים" נעקפה. "ספרים אישיים" נשארת רק כבית לספרים בודדים.
        expect(
          library.subCategories.where((c) => c.title == 'מסמכים'),
          isEmpty,
          reason: 'התיקייה שהמשתמש בחר ("מסמכים") לא אמורה להופיע בעץ',
        );

        // "חסידות" מהמשתמש מוזגה ל-"חסידות" הקיימת ב-seforim — ללא כפילות.
        final hasidutCategories = library.subCategories.where(
          (c) => c.title == 'חסידות',
        );
        expect(hasidutCategories, hasLength(1));
        final hasidutCategory = hasidutCategories.single;

        // "ברסלב" — קטגוריה ממוזגת אחת המכילה את שני הספרים.
        final breslevCategories = hasidutCategory.subCategories.where(
          (c) => c.title == 'ברסלב',
        );
        expect(breslevCategories, hasLength(1));
        final breslevCategory = breslevCategories.single;
        expect(
          breslevCategory.books.map((b) => b.title),
          containsAll(['ליקוטי מוהר"ן', 'ספר ברסלב אישי']),
        );

        // הספר האישי מסומן ב-isUserBook=true.
        final userBook = breslevCategory.books.firstWhere(
          (b) => b.title == 'ספר ברסלב אישי',
        );
        expect(userBook.isUserBook, isTrue);
        final mainBook = breslevCategory.books.firstWhere(
          (b) => b.title == 'ליקוטי מוהר"ן',
        );
        expect(mainBook.isUserBook, isFalse);

        // תיקייה ללא התאמה בעץ הראשי — מופיעה בשורש הספרייה (לא תחת "מסמכים").
        final unmatchedCategories = library.subCategories.where(
          (c) => c.title == 'שיעורים',
        );
        expect(
          unmatchedCategories,
          hasLength(1),
          reason: 'תיקייה ללא התאמה אמורה להופיע בשורש הספרייה',
        );
        final unmatchedCategory = unmatchedCategories.single;
        expect(
          unmatchedCategory.books.map((b) => b.title),
          contains('שיעור שבועי'),
        );

        // קובץ שיושב ישירות בתוך התיקייה הנבחרת — אין לו תת-תיקייה
        // להתמזג אליה, ולכן הוא מקבל בית תחת "ספרים אישיים".
        expect(
          library.books.map((b) => b.title),
          isNot(contains('מכתב אישי')),
          reason: 'ספר בודד לא אמור להתפזר בשורש הספרייה',
        );
        final personalCategories = library.subCategories.where(
          (c) => c.title == 'ספרים אישיים',
        );
        expect(personalCategories, hasLength(1));
        expect(
          personalCategories.single.books.map((b) => b.title),
          contains('מכתב אישי'),
        );
        expect(
          personalCategories.single.subCategories,
          isEmpty,
          reason: 'התיקיות עצמן ממוזגות — רק הספר הבודד נשאר כאן',
        );
      },
    );

    test(
      'PDF בבלי של שקלים ועדיות מוצב בסדר שלו גם באיפוס בזמן הבדיקה',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria_talmud_pdf_seder',
        );
        final libraryPath = path.join(tempDir.path, 'library');
        final dataRootPath = path.join(tempDir.path, 'data_root');
        final dbPath = path.join(
          libraryPath,
          DatabaseConstants.databaseFileName,
        );
        final database = MyDatabase.withPath(dbPath);
        final repository = SeforimRepository(database);
        final provider = DatabaseLibraryProvider.instance;
        final previousLibraryPath = Settings.getValue<String>(
          SettingsRepository.keyLibraryPath,
        );
        final previousFolderName = Settings.getValue<String>(
          SettingsRepository.keyLibraryFolderName,
        );
        final previousEffectiveDbPath = Settings.getValue<String>(
          SettingsRepository.keyDbEffectivePath,
        );
        final previousDataRootPath = AppPaths.cachedDataRootPath;

        addTearDown(() => tempDir.delete(recursive: true));
        addTearDown(() => database.close());
        addTearDown(() => provider.clearCache());
        addTearDown(() => provider.sqliteProvider.dispose());
        addTearDown(
          () => AppPaths.debugOverrideDataRootPath(previousDataRootPath),
        );
        addTearDown(() => UserBooksDatabaseHolder.instance.close());
        addTearDown(() async {
          await Settings.setValue<String>(
            SettingsRepository.keyDbEffectivePath,
            previousEffectiveDbPath ?? '',
          );
        });
        addTearDown(() async {
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryFolderName,
            previousFolderName ?? '',
          );
        });
        addTearDown(() async {
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryPath,
            previousLibraryPath ?? '',
          );
        });

        final talmudDir = Directory(
          path.join(libraryPath, DatabaseConstants.talmudBavliFolderName),
        );
        await talmudDir.create(recursive: true);
        for (final title in [
          'פסחים',
          'שקלים',
          'יומא',
          'שבועות',
          'עדיות',
          'עבודה זרה',
        ]) {
          await File(path.join(talmudDir.path, '$title.pdf')).writeAsString('');
        }
        await provider.sqliteProvider.dispose();
        provider.clearCache();
        await UserBooksDatabaseHolder.instance.close();
        AppPaths.debugOverrideDataRootPath(dataRootPath);
        await repository.ensureInitialized();

        await Settings.setValue<String>(
          SettingsRepository.keyLibraryPath,
          libraryPath,
        );
        await Settings.setValue<String>(
          SettingsRepository.keyLibraryFolderName,
          '',
        );
        await Settings.setValue<String>(
          SettingsRepository.keyDbEffectivePath,
          '',
        );

        final sourceId = await repository.insertSource('local-test', -10);
        final talmudCategoryId = await repository.insertCategory(
          const migration_models.Category(
            title: DatabaseConstants.talmudBavliFolderName,
            parentId: null,
            level: 0,
            orderIndex: 1,
          ),
        );
        var bookId = 1;
        for (final (seder, sederOrder, tractates) in [
          ('סדר מועד', 10, ['פסחים', 'יומא']),
          ('סדר נזיקין', 20, ['שבועות', 'עבודה זרה']),
          ('סדר טהרות', 30, <String>[]),
        ]) {
          final sederId = await repository.insertCategory(
            migration_models.Category(
              title: seder,
              parentId: talmudCategoryId,
              level: 1,
              orderIndex: sederOrder,
            ),
          );
          for (final (i, title) in tractates.indexed) {
            await repository.insertBook(
              migration_models.Book(
                id: bookId++,
                categoryId: sederId,
                sourceId: sourceId,
                title: title,
                order: (sederOrder + i).toDouble(),
                filePath: path.join(tempDir.path, '$title.txt'),
                fileType: 'txt',
              ),
            );
          }
        }

        await provider.initialize();
        final pendingLibrary = provider.buildLibraryCatalog({}, libraryPath);
        provider.clearCache();
        final library = await pendingLibrary;
        final talmud = library.subCategories.singleWhere(
          (c) => c.title == DatabaseConstants.talmudBavliFolderName,
        );
        List<String> tractateOrder(String seder) {
          final books =
              talmud.subCategories
                  .singleWhere((c) => c.title == seder)
                  .books
                  .toList()
                ..sort((a, b) => a.order.compareTo(b.order));
          // The ordering assertion measures each tractate's position, even
          // when the catalog contains both an installed PDF and a text edition.
          return books.map((b) => b.title).toSet().toList();
        }

        expect(tractateOrder('סדר מועד'), ['פסחים', 'שקלים', 'יומא']);
        expect(tractateOrder('סדר נזיקין'), ['שבועות', 'עדיות', 'עבודה זרה']);
        final nezikin = talmud.subCategories.singleWhere(
          (category) => category.title == 'סדר נזיקין',
        );
        final rows = buildFlatLibraryRows(
          category: nezikin,
          expandedPaths: const {},
        );
        expect(
          rows.map((row) => row.book!.title).toSet().toList(),
          ['שבועות', 'עדיות', 'עבודה זרה'],
        );
        final pdfs = talmud.getAllBooks().whereType<PdfBook>();
        expect(
          pdfs.map((book) => book.title),
          unorderedEquals([
            'פסחים',
            'שקלים',
            'יומא',
            'שבועות',
            'עדיות',
            'עבודה זרה',
          ]),
        );
        expect(
          talmud.subCategories.where((c) => c.title == 'מסכתות נוספות'),
          isEmpty,
        );

        final preferredPdfPath = path.join(
          libraryPath,
          'books',
          DatabaseConstants.talmudBavliFolderName,
          'שקלים.pdf',
        );
        await File(preferredPdfPath).parent.create(recursive: true);
        await Settings.setValue<String>(
          SettingsRepository.keyLibraryFolderName,
          'books',
        );
        final fromFallback = await provider.buildLibraryCatalog(
          {},
          libraryPath,
        );
        expect(
          fromFallback
              .getAllBooks()
              .whereType<PdfBook>()
              .singleWhere((book) => book.title == 'שקלים')
              .filePath,
          path.join(talmudDir.path, 'שקלים.pdf'),
        );
        await File(preferredPdfPath).create();
        final updatedLibrary = await provider.buildLibraryCatalog(
          {},
          libraryPath,
        );
        final shekalim = updatedLibrary
            .getAllBooks()
            .whereType<PdfBook>()
            .singleWhere((book) => book.title == 'שקלים');
        expect(shekalim.filePath, preferredPdfPath);
      },
    );

    test(
      'populateUserBooksCategoryForTesting ממלא קטגוריה קיימת בלי לשבור parent ו-category',
      () {
        final provider = DatabaseLibraryProvider.instance;
        provider.clearCache();

        final library = library_models.Library(categories: []);
        final personalCategory = library_models.Category(
          title: 'ספרים אישיים',
          description: '',
          shortDescription: '',
          order: 1,
          subCategories: [],
          books: [],
          parent: library,
        );
        library.subCategories.add(personalCategory);

        final existingCategory = library_models.Category(
          title: 'תיקייה קיימת',
          description: '',
          shortDescription: '',
          order: 1,
          subCategories: [],
          books: [],
          parent: personalCategory,
        );
        personalCategory.subCategories.add(existingCategory);

        provider.populateUserBooksCategoryForTesting(
          targetCategory: existingCategory,
          dbCategory: const migration_models.Category(
            id: 10,
            parentId: 1,
            title: 'תיקייה קיימת',
            level: 1,
            orderIndex: 1,
          ),
          booksByCategory: {
            10: [
              {
                'id': 100,
                'title': 'ספר קיים בעץ',
                'categoryId': 10,
                'orderIndex': 1,
                'fileType': 'txt',
              },
            ],
            11: [
              {
                'id': 101,
                'title': 'ספר פנימי',
                'categoryId': 11,
                'orderIndex': 1,
                'fileType': 'txt',
              },
            ],
          },
          categoriesByParent: {
            10: const [
              migration_models.Category(
                id: 11,
                parentId: 10,
                title: 'תת קטגוריה',
                level: 2,
                orderIndex: 1,
              ),
            ],
          },
          authorsByBookId: const {},
          metadata: const {},
        );

        expect(existingCategory.books, hasLength(1));
        expect(existingCategory.books.single.category, same(existingCategory));

        expect(existingCategory.subCategories, hasLength(1));
        final nestedCategory = existingCategory.subCategories.single;
        expect(nestedCategory.parent, same(existingCategory));
        expect(nestedCategory.path, '/ספרים אישיים/תיקייה קיימת/תת קטגוריה');
        expect(nestedCategory.books, hasLength(1));
        expect(nestedCategory.books.single.category, same(nestedCategory));
      },
    );

    test(
      'בניית עץ הספרים האישיים אינה בודקת קבצים ב-isolate הקורא (#3380)',
      () {
        final provider = DatabaseLibraryProvider.instance;
        provider.clearCache();
        final category = library_models.Category(
          title: 'תיקייה',
          description: '',
          shortDescription: '',
          order: 1,
          subCategories: [],
          books: [],
          parent: library_models.Library(categories: []),
        );
        final filePath = path.join(
          Directory.systemTemp.path,
          'missing',
          'א.pdf',
        );
        final touched = <String>[];

        IOOverrides.runZoned(
          () => provider.populateUserBooksCategoryForTesting(
            targetCategory: category,
            dbCategory: const migration_models.Category(
              id: 30,
              parentId: null,
              title: 'תיקייה',
              level: 0,
              orderIndex: 1,
            ),
            booksByCategory: {
              30: [
                {
                  'id': 300,
                  'title': 'א',
                  'categoryId': 30,
                  'orderIndex': 1,
                  'fileType': 'pdf',
                  'filePath': filePath,
                },
              ],
            },
            categoriesByParent: const {},
            authorsByBookId: const {},
            metadata: const {},
          ),
          createFile: (filePath) {
            touched.add(filePath);
            return Zone.root.run(() => File(filePath));
          },
        );

        expect(touched, isEmpty);
        expect((category.books.single as PdfBook).path, filePath);
      },
    );

    // #3515: קריאת קטלוג של 18 אלף ספרים אישיים בחיבור הראשי תקעה את ה-UI.
    test('קטלוג הספרים האישיים נקרא בחיבור נפרד, לא בחיבור הראשי', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'otzaria_user_books_off_ui',
      );
      final libraryPath = path.join(tempDir.path, 'library');
      final database = MyDatabase.withPath(
        path.join(libraryPath, DatabaseConstants.databaseFileName),
      );
      final repository = SeforimRepository(database);
      final provider = DatabaseLibraryProvider.instance;
      final previousLibraryPath = Settings.getValue<String>(
        SettingsRepository.keyLibraryPath,
      );
      final previousDataRootPath = AppPaths.cachedDataRootPath;

      addTearDown(() => tempDir.delete(recursive: true));
      addTearDown(() => database.close());
      addTearDown(() => provider.clearCache());
      addTearDown(() => provider.sqliteProvider.dispose());
      addTearDown(
        () => AppPaths.debugOverrideDataRootPath(previousDataRootPath),
      );
      addTearDown(() => UserBooksDatabaseHolder.instance.close());
      addTearDown(
        () => Settings.setValue<String>(
          SettingsRepository.keyLibraryPath,
          previousLibraryPath ?? '',
        ),
      );

      await Directory(libraryPath).create(recursive: true);
      await provider.sqliteProvider.dispose();
      provider.clearCache();
      await UserBooksDatabaseHolder.instance.close();
      AppPaths.debugOverrideDataRootPath(path.join(tempDir.path, 'data'));
      await repository.ensureInitialized();
      await Settings.setValue<String>(
        SettingsRepository.keyLibraryPath,
        libraryPath,
      );

      final userRepo = await UserBooksDatabaseHolder.instance.repository;
      final sourceId = await userRepo.insertSource('user-test', -20);
      final personalId = await userRepo.insertCategory(
        const migration_models.Category(
          title: 'ספרים אישיים',
          parentId: null,
          level: 0,
          orderIndex: 1,
        ),
      );
      Future<void> addBook(String title) => userRepo.insertBook(
        migration_models.Book(
          categoryId: personalId,
          sourceId: sourceId,
          title: title,
          filePath: path.join(tempDir.path, '$title.txt'),
          fileType: 'txt',
        ),
      );
      await addBook('נשמר');

      // רק החיבור הראשי רואה שורה שטרם נכתבה סופית.
      final connection = await userRepo.database.database;
      connection.execute('BEGIN');
      try {
        await addBook('טרם נשמר');
        await provider.initialize();
        final library = await provider.buildLibraryCatalog({}, libraryPath);
        final personal = library.subCategories.singleWhere(
          (c) => c.title == 'ספרים אישיים',
        );
        expect(personal.books.map((b) => b.title), ['נשמר']);
      } finally {
        connection.execute('COMMIT');
      }
    });

    test(
      'resolveMovedFilePathsInBackground פותר כמו resolveMovedFileBookPath',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('otzaria_moved');
        final activeLibrary = path.join(tempDir.path, 'new', 'books');
        final stalePath = path.join(tempDir.path, 'old', 'books', 'ב.pdf');
        final activePath = path.join(activeLibrary, 'ב.pdf');
        final previousLibraryPath = Settings.getValue<String>(
          SettingsRepository.keyLibraryPath,
        );
        addTearDown(() async {
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryPath,
            previousLibraryPath ?? '',
          );
          await tempDir.delete(recursive: true);
        });
        await Directory(activeLibrary).create(recursive: true);
        await File(activePath).writeAsBytes([1]);
        await Settings.setValue<String>(
          SettingsRepository.keyLibraryPath,
          activeLibrary,
        );

        final rows =
            await DatabaseLibraryProvider.resolveMovedFilePathsInBackground([
              {'id': 1, 'filePath': stalePath},
              {'id': 2, 'filePath': null},
              {'id': 3},
            ]);

        expect(rows[0], {'id': 1, 'filePath': activePath});
        expect(rows[1], {'id': 2, 'filePath': null});
        expect(rows[2], {'id': 3});
      },
    );

    test('תיקייה אישית "תנך" מתמזגת לקטגוריה "תנ״ך" (issue #1382)', () {
      final provider = DatabaseLibraryProvider.instance;
      provider.clearCache();

      final library = library_models.Library(categories: []);
      final parentCategory = library_models.Category(
        title: 'שורש',
        description: '',
        shortDescription: '',
        order: 1,
        subCategories: [],
        books: [],
        parent: library,
      );
      final tanachCategory = library_models.Category(
        title: 'תנ״ך',
        description: '',
        shortDescription: '',
        order: 1,
        subCategories: [],
        books: [],
        parent: parentCategory,
      );
      parentCategory.subCategories.add(tanachCategory);

      provider.populateUserBooksCategoryForTesting(
        targetCategory: parentCategory,
        dbCategory: const migration_models.Category(
          id: 20,
          parentId: null,
          title: 'שורש',
          level: 0,
          orderIndex: 1,
        ),
        booksByCategory: {
          21: [
            {
              'id': 200,
              'title': 'פירוש אישי',
              'categoryId': 21,
              'orderIndex': 1,
              'fileType': 'txt',
            },
          ],
        },
        categoriesByParent: {
          20: const [
            migration_models.Category(
              id: 21,
              parentId: 20,
              title: 'תנך',
              level: 1,
              orderIndex: 1,
            ),
          ],
        },
        authorsByBookId: const {},
        metadata: const {},
      );

      expect(parentCategory.subCategories, hasLength(1));
      expect(tanachCategory.books.map((b) => b.title), ['פירוש אישי']);
    });

    // חיפוש יעד מיזוג לכל תיקייה חייב להיות במפה: סריקת האחיות ריבועית באלפי תיקיות.
    test('אלפי תיקיות אחיות נבנות בלי סריקה חוזרת של האחיות', () {
      final provider = DatabaseLibraryProvider.instance;
      provider.clearCache();
      const folderCount = 400;
      final siblings = _CountingCategoryList();
      final parentCategory = library_models.Category(
        title: 'שורש',
        description: '',
        shortDescription: '',
        order: 1,
        subCategories: siblings,
        books: [],
        parent: library_models.Library(categories: []),
      );

      provider.populateUserBooksCategoryForTesting(
        targetCategory: parentCategory,
        dbCategory: const migration_models.Category(
          id: 20,
          parentId: null,
          title: 'שורש',
          level: 0,
          orderIndex: 1,
        ),
        booksByCategory: const {},
        categoriesByParent: {
          20: [
            for (var i = 0; i < folderCount; i++)
              migration_models.Category(
                id: 1000 + i,
                parentId: 20,
                title: 'תיקייה $i',
                level: 1,
                orderIndex: i,
              ),
            // שם זהה בלי גרשיים מתמזג לתיקייה הקיימת.
            const migration_models.Category(
              id: 5000,
              parentId: 20,
              title: 'תיקי"יה 0',
              level: 1,
              orderIndex: folderCount,
            ),
          ],
        },
        authorsByBookId: const {},
        metadata: const {},
      );

      expect(siblings, hasLength(folderCount));
      expect(siblings.reads, lessThan(folderCount * 4));
    });

    test(
      'mergeLinksForTesting ממזג קישורים בלי כפילויות ושומר קישורים קודמים',
      () {
        final existing = [
          Link(
            heRef: 'א',
            index1: 75,
            path2: 'מפרש א',
            index2: 3,
            connectionType: 'reference',
          ),
          Link(
            heRef: 'ב',
            index1: 100,
            path2: 'מפרש ב',
            index2: 5,
            connectionType: 'reference',
          ),
        ];

        final incoming = [
          Link(
            heRef: 'ב',
            index1: 100,
            path2: 'מפרש ב',
            index2: 5,
            connectionType: 'reference',
          ),
          Link(
            heRef: 'ג',
            index1: 200,
            path2: 'מפרש ג',
            index2: 7,
            connectionType: 'reference',
          ),
        ];

        final merged = TextBookBloc.mergeLinksForTesting(existing, incoming);

        expect(merged, hasLength(3));
        expect(merged.map((link) => link.index1), [75, 100, 200]);
      },
    );
  });
}

/// סופרת קריאות איברים, כדי לזהות סריקה חוזרת של הרשימה.
class _CountingCategoryList extends ListBase<library_models.Category> {
  final _items = <library_models.Category>[];
  int reads = 0;

  @override
  int get length => _items.length;

  @override
  set length(int value) => _items.length = value;

  @override
  library_models.Category operator [](int index) {
    reads++;
    return _items[index];
  }

  @override
  void operator []=(int index, library_models.Category value) =>
      _items[index] = value;

  @override
  void add(library_models.Category element) => _items.add(element);
}

/// רושם את מונה סבבי לולאת האירועים בעת שליפת המטא-דאטה של כל ספר.
class _TickRecordingMetadata extends MapBase<String, Map<String, dynamic>> {
  _TickRecordingMetadata(this._ticks, {this.onLookup});

  final int Function() _ticks;
  final void Function(String title)? onLookup;
  final tickAt = <String, int>{};

  @override
  Map<String, dynamic>? operator [](Object? key) {
    if (key is String) {
      tickAt.putIfAbsent(key, _ticks);
      onLookup?.call(key);
    }
    return null;
  }

  @override
  void operator []=(String key, Map<String, dynamic> value) {}

  @override
  void clear() {}

  @override
  Iterable<String> get keys => const [];

  @override
  Map<String, dynamic>? remove(Object? key) => null;
}
