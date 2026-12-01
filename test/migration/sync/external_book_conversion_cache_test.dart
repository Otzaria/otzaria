import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/query_loader.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/services/external_book_import.dart';
import 'package:otzaria/migration/sync/background_db_sync_worker.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/custom_folders/custom_folder.dart';
import 'package:otzaria/utils/file/document_converter.dart';
import 'package:otzaria/utils/file/document_format.dart';
import 'package:otzaria/utils/file/docx_cache.dart';
import 'package:otzaria/utils/file/toc_parser.dart';
import 'package:path/path.dart' as path;

import '../../utils/file/docx_golden_fixtures.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../../../tool/src/document_fixtures/word_binary_builder.dart';

List<int> _archive(Map<String, String> entries) {
  final archive = Archive();
  for (final entry in entries.entries) {
    final bytes = utf8.encode(entry.value);
    archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
  }
  return ZipEncoder().encode(archive);
}

List<int> _largeDocx() {
  final random = Random(6187);
  final body = List.generate(800, (index) {
    final text = String.fromCharCodes(
      List.generate(40, (_) => 65 + random.nextInt(26)),
    );
    return para('$index $text');
  }).join();
  return buildDocx(document: documentXml(body));
}

List<int> _additionalFixture(DocumentFormat format) => switch (format) {
  DocumentFormat.doc ||
  DocumentFormat.dot ||
  DocumentFormat.wbk => buildWordBinary([
    const WordPiece('שלום עולם\rתוכן הספר\r'),
  ], template: format == DocumentFormat.dot),
  DocumentFormat.rtf => utf8.encode(
    r'{\rtf1\ansi\par Sample paragraph\par More text}',
  ),
  DocumentFormat.xml => utf8.encode(
    '<w:wordDocument xmlns:w="http://schemas.microsoft.com/office/word/2003/wordml">'
    '<w:body><w:p><w:r><w:t>שלום עולם</w:t></w:r></w:p></w:body></w:wordDocument>',
  ),
  DocumentFormat.odt => _archive({
    'mimetype': 'application/vnd.oasis.opendocument.text',
    'content.xml':
        '<office:document-content '
        'xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" '
        'xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0">'
        '<office:body><office:text><text:h text:outline-level="1">פרק א</text:h>'
        '<text:p>תוכן עברי</text:p></office:text></office:body></office:document-content>',
  }),
  DocumentFormat.epub => _archive({
    'mimetype': 'application/epub+zip',
    'META-INF/container.xml':
        '<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
        '<rootfiles><rootfile full-path="content.opf" media-type="application/oebps-package+xml"/>'
        '</rootfiles></container>',
    'content.opf':
        '<package xmlns="http://www.idpf.org/2007/opf" version="3.0">'
        '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>ספר</dc:title></metadata>'
        '<manifest><item id="chapter" href="chapter.xhtml" media-type="application/xhtml+xml"/></manifest>'
        '<spine><itemref idref="chapter"/></spine></package>',
    'chapter.xhtml':
        '<html xmlns="http://www.w3.org/1999/xhtml"><body><h2>פרק א</h2>'
        '<p>תוכן עברי</p></body></html>',
  }),
  _ => throw ArgumentError.value(format),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late String cachePath;
  late Map<String, Map<String, String>> queries;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('import-conversion-cache-');
    cachePath = path.join(root.path, 'custom-cache.db');
    await QueryLoader.initialize();
    queries = QueryLoader.cacheSnapshot;
  });

  tearDown(() async => root.delete(recursive: true));

  List<Object?> toc(PreparedExternalBook book) => [
    for (final entry in book.tocEntries ?? [])
      (
        entry.text,
        entry.level,
        entry.lineIndex,
        entry.parentId,
        entry.hasChildren,
        entry.isLastChild,
      ),
  ];

  Future<PreparedExternalBook> import(File file, DocumentFormat format) async {
    final filePath = file.path;
    final stat = await file.stat();
    final dbPath = cachePath;
    final querySnapshot = queries;
    return Isolate.run(() async {
      QueryLoader.seedCache(querySnapshot);
      return withImportConversionCache(
        dbPath,
        () => prepareExternalBookInIsolate(filePath, stat, format),
        minimumSourceBytes: 0,
      );
    });
  }

  Future<String?> cachedText(String key) async {
    final database = MyDatabase.withPath(cachePath);
    try {
      final repository = SeforimRepository(database);
      await repository.ensureInitialized();
      return (await repository.getDocxTextCacheEntry(key))?.text;
    } finally {
      database.close();
    }
  }

  for (final format in [
    DocumentFormat.epub,
    DocumentFormat.odt,
    DocumentFormat.rtf,
    DocumentFormat.xml,
    DocumentFormat.doc,
    DocumentFormat.dot,
    DocumentFormat.wbk,
  ]) {
    test('שקילות ייבוא ואינדוקס בפורמט $format', () async {
      final file = File(path.join(root.path, 'ספר.${format.extension}'));
      await file.writeAsBytes(_additionalFixture(format));
      final canonical = await convertDocumentFile(
        file.path,
        embedImages: false,
      );
      final baseline = await PreparedExternalBook.prepare(
        file.path,
        await file.stat(),
        format,
      );
      final prepared = await import(file, format);
      expect(toc(prepared), toc(baseline));
      final indexed = await withImportConversionCache(
        cachePath,
        () => convertDocumentForIndex(file, 'ספר', format),
      );
      expect(indexed, canonical);
      expect(await File(cachePath).exists(), isTrue);
    });
  }

  test(
    'אינדוקס אחרי יציאת worker משתמש בתוצאה השמורה ללא המרה חוזרת',
    () async {
      final file = File(path.join(root.path, 'ספר.docx'));
      final bytes = buildDocx(
        document: documentXml(styledPara('Heading1', 'פרק א') + para('תוכן')),
      );
      await file.writeAsBytes(bytes);
      final canonical = await convertDocumentFile(
        file.path,
        embedImages: false,
      );
      await import(file, DocumentFormat.docx);
      final stat = await file.stat();
      // אותו מפתח תוקף, אבל הממיר אינו מסוגל לקרוא את המקור — הצלחה מוכיחה cache-hit.
      await file.writeAsBytes(List.filled(bytes.length, 0));
      await file.setLastModified(stat.modified);
      final indexed = await withImportConversionCache(
        cachePath,
        () => convertDocumentForIndex(file, 'ספר', DocumentFormat.docx),
      );
      expect(indexed, canonical);
    },
  );

  test('worker הסנכרון האמיתי כותב למטמון שבנתיב ההגדרות המבודד', () async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await Settings.setValue(SettingsRepository.keyDatabasesPath, root.path);
    cachePath = path.join(root.path, 'cache.db');
    final officialPath = path.join(root.path, 'official.db');
    final userPath = path.join(root.path, 'user_books.db');
    for (final dbPath in [officialPath, userPath]) {
      final db = MyDatabase.withPath(dbPath);
      try {
        await SeforimRepository(db).ensureInitialized();
      } finally {
        await db.closeInBackground();
      }
    }
    final folder = await Directory(path.join(root.path, 'books')).create();
    final file = File(path.join(folder.path, 'ספר.docx'));
    await file.writeAsBytes(_largeDocx());
    expect((await file.stat()).size, greaterThanOrEqualTo(8192));
    final result = await runCustomFoldersDbSyncInIsolate(
      dbPath: officialPath,
      userBooksDbPath: userPath,
      customFolders: [
        CustomFolder(
          path: folder.path,
          addToDatabase: false,
          addedAt: DateTime(2026),
        ),
      ],
    );
    expect(result.errors, isEmpty);
    expect(result.addedBooks, 1);
    expect(
      await cachedText('${file.path}#ooxml-without-images'),
      await convertDocumentFile(file.path, embedImages: false),
    );
  });

  test('סורק ההוספה משתמש במטמון ב-worker ושומר תוצאה לפני החזרה', () async {
    final folder = await Directory(path.join(root.path, 'scan')).create();
    final file = File(path.join(folder.path, 'ספר.docx'));
    await file.writeAsBytes(_largeDocx());
    expect((await file.stat()).size, greaterThanOrEqualTo(8192));
    final discovered = await scanExternalFolderForTest(
      folder.path,
      'תיקייה',
      path.join(root.path, 'missing-user.db'),
      conversionCachePath: cachePath,
    );
    expect(discovered.single['path'], file.path);
    expect(
      await cachedText('${file.path}#ooxml-without-images'),
      await convertDocumentFile(file.path, embedImages: false),
    );
  });

  for (final format in [
    DocumentFormat.docx,
    DocumentFormat.docm,
    DocumentFormat.dotx,
    DocumentFormat.dotm,
    DocumentFormat.html,
    DocumentFormat.htm,
    DocumentFormat.xhtml,
  ]) {
    test('ייבוא $format שומר פלט שקול במטמון לפני יציאת worker', () async {
      final file = File(path.join(root.path, 'ספר.${format.extension}'));
      if (format.isOoxmlWord) {
        await file.writeAsBytes(
          buildDocx(
            document: documentXml(
              styledPara('Heading1', 'פרק א') + para('תוכן עברי'),
            ),
          ),
        );
      } else {
        await file.writeAsString(
          '<html><body><h2>פרק א</h2>'
          '<p>תוכן עברי</p></body></html>',
        );
      }
      final canonical = await convertDocumentFile(
        file.path,
        embedImages: false,
      );
      final baseline = await PreparedExternalBook.prepare(
        file.path,
        await file.stat(),
        format,
      );
      final prepared = await import(file, format);
      expect(toc(prepared), toc(baseline));
      final variant = format.isOoxmlWord
          ? 'ooxml-without-images'
          : 'html-without-images';
      expect(await cachedText('${file.path}#$variant'), canonical);
      // המטמון משמש את האינדוקס אחרי שה-worker שכתב אותו הסתיים.
      final indexed = await withImportConversionCache(
        cachePath,
        () => convertDocumentForIndex(file, 'ספר', format),
      );
      expect(indexed, canonical);
      expect(
        externalBookTocEntries(TocParser.parseEntriesFromContent(indexed))
            .map((e) => e.lineIndex),
        prepared.tocEntries!.map((e) => e.lineIndex),
      );
    });
  }

  test('שינוי מסמך מחליף את המטמון ואת תוכן העניינים', () async {
    final file = File(path.join(root.path, 'ספר.html'));
    await file.writeAsString('<h2>ראשון</h2><p>תוכן</p>');
    final first = await import(file, DocumentFormat.html);
    await file.writeAsString('<h2>פרק חדש וארוך</h2><p>תוכן שונה</p>');
    final second = await import(file, DocumentFormat.html);
    expect(toc(second), isNot(toc(first)));
    expect(
      await cachedText('${file.path}#html-without-images'),
      await convertDocumentFile(file.path, embedImages: false),
    );
  });

  test('מטמון שאינו כתיב אינו מונע ייבוא ואינו משנה כותרות', () async {
    final file = await File(path.join(root.path, 'ספר.html'))
        .writeAsString('<h2>פרק</h2><p>תוכן</p>');
    final baseline = await PreparedExternalBook.prepare(
      file.path,
      await file.stat(),
      DocumentFormat.html,
    );
    cachePath = root.path;
    expect(toc(await import(file, DocumentFormat.html)), toc(baseline));
  });

  test('טקסט רגיל ו-Markdown אינם יוצרים מטמון מסמכים', () async {
    for (final format in [DocumentFormat.txt, DocumentFormat.md]) {
      final file = await File(path.join(root.path, 'ספר.${format.extension}'))
          .writeAsString('# כותרת\nתוכן');
      final baseline = await PreparedExternalBook.prepare(
        file.path,
        await file.stat(),
        format,
      );
      expect(toc(await import(file, format)), toc(baseline));
    }
    expect(await File(cachePath).exists(), isFalse);
  });

  test('ייבואים מקבילים לאותו קובץ שומרים כל מטמון בנתיבו', () async {
    final file = await File(path.join(root.path, 'shared.html'))
        .writeAsString('<h2>פרק</h2><p>תוכן</p>');
    final stat = await file.stat();
    final secondCache = path.join(root.path, 'second-cache.db');
    final prepared = await Future.wait([
      for (final target in [cachePath, secondCache])
        withImportConversionCache(
          target,
          () => PreparedExternalBook.prepare(
            file.path,
            stat,
            DocumentFormat.html,
          ),
          minimumSourceBytes: 0,
        ),
    ]);
    expect(toc(prepared.first), toc(prepared.last));
    final expected = await cachedText('${file.path}#html-without-images');
    expect(expected, isNotNull);
    cachePath = secondCache;
    expect(await cachedText('${file.path}#html-without-images'), expected);
  });

  test('סף ברירת המחדל הוא 8KiB ואינו פותח מטמון ללא המרה', () async {
    expect(canCacheImportedDocument(8192), isFalse);
    await withImportConversionCache(cachePath, () async {
      expect(canCacheImportedDocument(8191), isFalse);
      expect(canCacheImportedDocument(8192), isTrue);
      expect(canCacheImportedDocument(8193), isTrue);
    });
    expect(await File(cachePath).exists(), isFalse);
  });

  for (final large in [false, true]) {
    test(
      'הכנת DOCX ${large ? 'גדול' : 'קטן'} מכבדת את סף ברירת המחדל',
      () async {
        final file = File(path.join(root.path, 'ספר.docx'));
        await file.writeAsBytes(
          large ? _largeDocx() : buildDocx(document: documentXml(para('תוכן'))),
        );
        final stat = await file.stat();
        expect(stat.size >= 8192, large);
        final baseline = await PreparedExternalBook.prepare(
          file.path,
          stat,
          DocumentFormat.docx,
        );
        final prepared = await withImportConversionCache(
          cachePath,
          () => PreparedExternalBook.prepare(
            file.path,
            stat,
            DocumentFormat.docx,
          ),
        );
        expect(toc(prepared), toc(baseline));
        expect(await File(cachePath).exists(), large);
        if (large) {
          expect(
            await cachedText('${file.path}#ooxml-without-images'),
            await convertDocumentFile(file.path, embedImages: false),
          );
        }
      },
    );
  }
}
