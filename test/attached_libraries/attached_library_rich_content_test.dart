import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/repository/attached_libraries_repository.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_probe.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/file_system_library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/data_providers/missing_link_file_log.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/migration/database/untrusted_database.dart';
import 'package:otzaria/personal_notes/personal_notes_system.dart';
import 'package:otzaria/plugins/services/plugin_ref_line_resolver.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/text_book/utils/dibburim_structure.dart';
import 'package:otzaria/book_common/utils/default_commentators.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../helpers/seforim_fixture_db.dart';
import '../test_helpers/memory_cache_provider.dart';

const _personalRoot = 'ספרים אישיים';

Category? _child(Category parent, String title) =>
    parent.subCategories.where((c) => c.title == title).firstOrNull;

/// תוכן עשיר בספר ממסד מצורף — קישורים, מפרשים, דורות, מפרשי ברירת מחדל,
/// 'כותרות', דיבורי-המתחיל, מהדורות וספרי PDF — נקרא מהמסד של הספר, ומסד
/// שחסרות בו הטבלאות נותן תשובה ריקה בלי לזרוק.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late String libraryPath;
  late AttachedLibraryRegistry registry;
  late AttachedLibrariesRepository attached;
  final provider = DatabaseLibraryProvider.instance;
  final previousRegistry = AttachedLibraryRegistry.instance;
  final previousRepository = AttachedLibrariesRepository.instance;
  final previousDataRoot = AppPaths.cachedDataRootPath;

  /// מסד מצורף מלא, שנבדל מהרשמי בכל נתון שנבדק כאן.
  String fullAttached(String name) {
    final dir = Directory(p.join(tempDir.path, 'attached', name))
      ..createSync(recursive: true);
    final path = p.join(dir.path, '$name.db');
    File(
      SeforimFixtureDb.create(dir, SeforimFixtureVariant.full),
    ).renameSync(path);
    final db = sqlite3.sqlite3.open(path);
    db.execute("UPDATE line SET content = '$name: ' || content");
    db.execute("UPDATE generation SET name = 'אחרונים'");
    db.execute("UPDATE tocText SET text = 'פרשה מצורפת' WHERE id = 2");
    db.execute("UPDATE line_dh SET dhDisplay = 'דיבור מצורף'");
    db.execute("UPDATE version_line SET content = 'נוסח מצורף'");
    db.close();
    return path;
  }

  String minimalAttached(String name) {
    final dir = Directory(p.join(tempDir.path, 'attached', name))
      ..createSync(recursive: true);
    final path = p.join(dir.path, '$name.db');
    File(
      SeforimFixtureDb.create(dir, SeforimFixtureVariant.minimal),
    ).renameSync(path);
    return path;
  }

  Future<AttachedLibrary> attach(String path) async {
    final result = await attached.importFile(path);
    expect(result.isOk, isTrue, reason: '${result.problem}');
    return result.library!;
  }

  Future<Library> buildCatalog() async {
    provider.clearCache();
    await provider.initialize();
    return provider.buildLibraryCatalog({}, libraryPath);
  }

  Future<TextBook> attachedBook(AttachedLibrary library, String title) async {
    final catalog = await buildCatalog();
    final root = _child(_child(catalog, _personalRoot)!, library.displayName)!;
    return root.getAllBooks().whereType<TextBook>().firstWhere(
      (b) => b.title == title,
    );
  }

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    tempDir = await Directory.systemTemp.createTemp('otzaria_attached_rich');
    libraryPath = p.join(tempDir.path, 'library');
    Directory(libraryPath).createSync();
    File(
      SeforimFixtureDb.create(
        Directory(libraryPath),
        SeforimFixtureVariant.full,
      ),
    ).renameSync(p.join(libraryPath, DatabaseConstants.databaseFileName));

    await provider.sqliteProvider.dispose();
    provider.clearCache();
    await UserBooksDatabaseHolder.instance.close();
    AppPaths.debugOverrideDataRootPath(p.join(tempDir.path, 'data_root'));
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryPath,
      libraryPath,
    );
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryFolderName,
      '',
    );
    await Settings.setValue<String>(SettingsRepository.keyDbEffectivePath, '');
    CommentaryService.clearEraCache();

    registry = AttachedLibraryRegistry(idleTimeout: null);
    AttachedLibraryRegistry.instance = registry;
    attached = AttachedLibrariesRepository(
      registry: registry,
      probe: (path) async => AttachedLibraryProbe.probeSync(path),
      copyByDefault: false,
    );
    AttachedLibrariesRepository.instance = attached;
    await LibraryProviderManager.instance.initialize();
  });

  tearDown(() async {
    CommentaryService.clearEraCache();
    LibraryProviderManager.instance.resetForTesting();
    FileSystemLibraryProvider.instance.resetForTesting();
    provider.clearCache();
    await provider.sqliteProvider.dispose();
    await registry.closeAll();
    AttachedLibraryRegistry.instance = previousRegistry;
    AttachedLibrariesRepository.instance = previousRepository;
    await UserBooksDatabaseHolder.instance.close();
    AppPaths.debugOverrideDataRootPath(previousDataRoot);
    await attached.dispose();
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  TextBookRepository repository() =>
      TextBookRepository(fileSystem: FileSystemData.instance);

  test('חיפוש מדויק במסדים מצורפים שומר סדר ומתעדכן ברענון', () async {
    const title = 'כותרת משותפת למסדים מצורפים';
    Future<AttachedLibrary> addBook(String sourceName) async {
      final path = fullAttached(sourceName);
      final db = sqlite3.sqlite3.open(path);
      db.execute(
        'UPDATE book SET title = ? WHERE id = ?',
        [title, SeforimFixtureIds.bereshitId],
      );
      db.close();
      return attach(path);
    }

    final first = await addBook('ראשון');
    final second = await addBook('שני');
    const categoryId = SeforimFixtureIds.torahCategoryId;
    await buildCatalog();

    expect(await provider.hasBook(title, categoryId, ' TXT '), isTrue);
    expect(await provider.hasBook(title, categoryId, 'pdf'), isFalse);
    expect(
      await provider.getBookText(title, categoryId, 'txt'),
      startsWith('ראשון:'),
    );
    expect(
      await provider.findCategoryPathForBook(title),
      contains(first.displayName),
    );

    await attached.move(second, -1);
    await buildCatalog();
    expect(
      await provider.getBookText(title, categoryId, 'txt'),
      startsWith('שני:'),
    );
    expect(
      await provider.findCategoryPathForBook(title),
      contains(second.displayName),
    );

    await attached.setHidden(second, true);
    await buildCatalog();
    expect(
      await provider.getBookText(title, categoryId, 'txt'),
      startsWith('ראשון:'),
    );
    expect(
      await provider.findCategoryPathForBook(title),
      contains(first.displayName),
    );
  });

  group('מסד מצורף מלא', () {
    test('קישורים: חלון, כל הקישורים ותוכן המפרש — מהמסד המצורף', () async {
      final library = await attach(fullAttached('מלא'));
      final book = await attachedBook(library, SeforimFixtureIds.bereshitTitle);

      final window = await repository().getBookLinksInRange(
        book,
        startIndex: 0,
        endIndex: 2,
      );
      final commentary = window.singleWhere(
        (l) => l.path2 == SeforimFixtureIds.rashiTitle,
      );
      expect(commentary.targetSource, library.source);
      expect(await commentary.content, startsWith('מלא: '));

      final all = await book.links;
      expect(all.map((l) => l.targetSource).toSet(), {library.source});

      final summary = await provider.getBookLinkTargetsSummary(
        book.title,
        book.categoryId!,
        source: book.source,
      );
      expect(
        summary!.targets.map((t) => t.targetTitle),
        contains(SeforimFixtureIds.rashiTitle),
      );
    });

    test('קישור לספר מצורף עם נתיב נלווה קורא את השורות מהמסד', () async {
      final path = fullAttached('מקור');
      const title = SeforimFixtureIds.rashiTitle;
      final db = sqlite3.sqlite3.open(path);
      db.execute('ALTER TABLE book ADD COLUMN fileType TEXT');
      db.execute('ALTER TABLE book ADD COLUMN filePath TEXT');
      db.execute(
        "UPDATE book SET fileType = 'txt', filePath = 'companion.txt' WHERE id = ?",
        [SeforimFixtureIds.rashiId],
      );
      db.close();

      final library = await attach(path);
      final book = await attachedBook(library, title);
      final manager = LibraryProviderManager.instance;
      manager.seedMappingsForTesting(mapping: {}, providers: [provider]);
      final link = Link(
        heRef: title,
        index1: 1,
        path2: title,
        index2: 1,
        index2End: 2,
        connectionType: 'commentary',
        targetSource: library.source!,
      );
      final text = await provider.getBookText(
        title,
        book.categoryId!,
        'txt',
        preferSource: library.source!,
      );
      expect(text, 'מקור: דיבור ראשון\nמקור: דיבור שני');
      final expected = [
        (lineIndex: 0, content: 'מקור: דיבור ראשון'),
        (lineIndex: 1, content: 'מקור: דיבור שני'),
      ];
      expect(await manager.getLinkContentLines(link), expected);

      // גם כשיש קובץ נלווה קריא, הקישור מצביע לאותה שורה כמו הקורא.
      File(p.join(p.dirname(path), 'companion.txt')).writeAsStringSync(
        'אחד\nשניים\nשלוש',
      );
      expect(await manager.getLinkContentLines(link), expected);
      expect(
        await provider.getLinkContent(link.withTargetRange(3, 3)),
        'שגיאה: אינדקס מחוץ לטווח',
      );
    });

    test('תוכן קישור שומר כותרת מצורפת שמסתיימת בסיומת', () async {
      final dbPath = fullAttached('כותרות');
      final db = sqlite3.sqlite3.open(dbPath);
      const title = '${SeforimFixtureIds.rashiTitle}.txt';
      db.execute('UPDATE book SET title = ? WHERE id = ?', [
        title,
        SeforimFixtureIds.rashiId,
      ]);
      db.close();
      final library = await attach(dbPath);
      await buildCatalog();
      final manager = LibraryProviderManager.instance;
      manager.seedMappingsForTesting(mapping: {}, providers: [provider]);
      for (final target in [title, '$title.txt', '/תיקייה/$title.text']) {
        expect(
          await manager.getLinkContent(
            Link(
              heRef: title,
              index1: 1,
              path2: target,
              index2: 1,
              connectionType: 'commentary',
              targetSource: library.source!,
            ),
          ),
          startsWith('כותרות: '),
        );
      }
    });

    test('רשימת המפרשים ומפרשים בטווח שורות', () async {
      final library = await attach(fullAttached('מפרשים'));
      final book = await attachedBook(library, SeforimFixtureIds.bereshitTitle);

      final detailed = await repository().getCommentatorsDetailed(book);
      final rashi = detailed.commentators.singleWhere(
        (c) => c.title == SeforimFixtureIds.rashiTitle,
      );
      expect(rashi.author, SeforimFixtureIds.authorName);
      expect(rashi.linkCount, 1);

      final inRange = await repository().getCommentatorsInLineRange(
        book,
        startLine: 0,
        endLine: 0,
      );
      expect(inRange.map((c) => c.title), [SeforimFixtureIds.rashiTitle]);
    });

    test(
      'דורות לפי book_generation של המסד המצורף, ומפרשי ברירת מחדל',
      () async {
        final library = await attach(fullAttached('דורות'));
        final book = await attachedBook(
          library,
          SeforimFixtureIds.bereshitTitle,
        );

        final attachedEras = await utils.splitByEra([
          SeforimFixtureIds.rashiTitle,
        ], source: library.source!);
        expect(attachedEras['אחרונים'], [SeforimFixtureIds.rashiTitle]);
        final officialEras = await utils.splitByEra([
          SeforimFixtureIds.rashiTitle,
        ]);
        expect(officialEras['ראשונים'], [SeforimFixtureIds.rashiTitle]);

        await CommentaryService.preloadEras([
          SeforimFixtureIds.rashiTitle,
        ], source: library.source!);
        expect(
          CommentaryService.getCachedBookEra(
            SeforimFixtureIds.rashiTitle,
            source: library.source!,
          ),
          CommentaryEra.acharonim,
        );

        expect(await DefaultCommentators.getBaseCommentators(book), [
          SeforimFixtureIds.rashiTitle,
        ]);
      },
    );

    test('טעינה איטית של מסד מצורף אינה מקבעת דורות מהמסד הרשמי', () async {
      final library = await attach(fullAttached('דורות מושהים'));
      final source = library.source!;
      const title = SeforimFixtureIds.rashiTitle;
      final official = await utils.splitByEra([title]);
      expect(official['ראשונים'], [title]);

      final gate = Completer<void>();
      final previousGate = AttachedLibraryRegistry.startupGate;
      final previousTimeout = AttachedLibraryRegistry.openTimeout;
      var reads = 0;
      AttachedLibraryRegistry.startupGate = () {
        reads++;
        return gate.future;
      };
      AttachedLibraryRegistry.openTimeout = const Duration(milliseconds: 20);
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
        AttachedLibraryRegistry.startupGate = previousGate;
        AttachedLibraryRegistry.openTimeout = previousTimeout;
      });

      await CommentaryService.preloadEras([
        title,
      ], source: source).timeout(const Duration(seconds: 3));
      expect(
        CommentaryService.getCachedBookEra(title, source: source),
        CommentaryEra.other,
      );
      await CommentaryService.preloadEras([title], source: source);
      expect(reads, 1);

      AttachedLibraryRegistry.openTimeout = previousTimeout;
      gate.complete();
      await CommentaryService.preloadEras([title], source: source);
      expect(
        CommentaryService.getCachedBookEra(title, source: source),
        CommentaryEra.acharonim,
      );
      expect(reads, 1);
    });

    test('איפוס מטמון בזמן טעינה מונע פרסום של דור מיושן', () async {
      final library = await attach(fullAttached('דורות לאחר איפוס'));
      final source = library.source!;
      const title = SeforimFixtureIds.rashiTitle;
      await utils.splitByEra([title]);

      final entered = Completer<void>();
      final gate = Completer<void>();
      final previousGate = AttachedLibraryRegistry.startupGate;
      AttachedLibraryRegistry.startupGate = () {
        if (!entered.isCompleted) entered.complete();
        return gate.future;
      };
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
        AttachedLibraryRegistry.startupGate = previousGate;
      });

      final stale = CommentaryService.preloadEras([title], source: source);
      await entered.future;
      CommentaryService.clearEraCache();
      // מוודאים שהדור הרשמי החדש כבר זמין לפני שהטעינה הישנה חוזרת.
      await utils.splitByEra([title]);
      gate.complete();
      await stale;
      expect(
        CommentaryService.getCachedBookEra(title, source: source),
        CommentaryEra.other,
      );
      await CommentaryService.preloadEras([title], source: source);
      expect(
        CommentaryService.getCachedBookEra(title, source: source),
        CommentaryEra.acharonim,
      );
    });

    test("'כותרות': עוגן מאוחר נבדק מול הבן במסד המצורף", () async {
      final path = fullAttached('עוגן מאוחר');
      final db = sqlite3.sqlite3.open(path);
      db.execute('UPDATE alt_toc_entry SET lineId = 3, hasChildren = 1');
      db.execute('INSERT INTO tocText VALUES (3, ?)', ['בן מצורף']);
      db.execute(
        'INSERT INTO alt_toc_entry (id, structureId, parentId, textId, level, '
        'lineId) VALUES (2, 1, 1, 3, 2, 2)',
      );
      db.execute('DELETE FROM line_alt_toc');
      db.execute('INSERT INTO line_alt_toc VALUES (2, 1, 2)');
      db.close();
      final library = await attach(path);
      final source = library.source!;

      expect(
        await provider.getLinksForAltTocEntry(1, 1, source: source),
        isEmpty,
      );
      final child = await provider.getLinksForAltTocEntry(
        1,
        2,
        source: source,
      );
      expect(child.single.index2, 2);
      expect(child.single.targetSource, source);
      await provider.initialize();
      final official = await provider.getLinksForAltTocEntry(1, 1);
      expect(official.single.index2, 1);
      expect(official.single.targetSource, BookSource.official);
    });

    test("'כותרות': מבנים, ערכים, קישורי ערך וערך לשורה", () async {
      final library = await attach(fullAttached('כותרות'));
      final book = await attachedBook(library, SeforimFixtureIds.bereshitTitle);

      final structures = await provider.getAlternativeStructuresForBook(book);
      expect(structures, hasLength(1));
      final structure = structures.single;
      expect(structure.source, library.source);

      final entries = await provider.getAllAlternativeEntries(
        structure.id,
        source: structure.source,
      );
      expect(entries.map((e) => e.text), ['פרשה מצורפת']);
      final withLines = await provider.getAltTocEntriesWithLineIndex(
        structure.id,
        source: structure.source,
      );
      expect(withLines.single.lineIndex, 0);
      final entryLinks = await provider.getLinksForAltTocEntry(
        structure.id,
        entries.single.id,
        source: structure.source,
      );
      expect(entryLinks.single.targetSource, library.source);
      expect(
        await provider.getAltTocEntryForLine(
          book.title,
          0,
          structure.id,
          source: structure.source,
        ),
        entries.single.id,
      );
      final marks = await provider.getInlineSectionMarksByLineIndex(
        book.title,
        categoryId: book.categoryId,
        source: book.source,
      );
      expect(marks.markers, isEmpty);
    });

    test('דיבורי-המתחיל של מפרש מצורף', () async {
      final library = await attach(fullAttached('דיבורים'));
      final rashi = await attachedBook(library, SeforimFixtureIds.rashiTitle);
      expect(await loadDibburimForBook(rashi), {0: 'דיבור מצורף'});
    });

    test('מהדורות: רשימה, תפריט ונוסח המהדורה', () async {
      final library = await attach(fullAttached('מהדורות'));
      final book = await attachedBook(library, SeforimFixtureIds.bereshitTitle);

      final versions = await provider.getBookVersions(
        book.title,
        book.categoryId!,
        source: book.source,
      );
      expect(versions.map((v) => v.versionTitle), ['Alt']);
      expect(
        await provider.hasSelectableBookVersions(
          book.title,
          book.categoryId!,
          source: book.source,
        ),
        isTrue,
      );
      final range = await repository().getBookContentRange(
        book.copyWith(versionTitle: 'Alt'),
        startLine: 0,
        endLine: 0,
      );
      expect(range?.lines, ['נוסח מצורף']);
    });
  });

  test('מסד מינימלי: כל התוכן העשיר ריק, בלי חריגה', () async {
    final library = await attach(minimalAttached('מינימלי'));
    final catalog = await buildCatalog();
    final root = _child(_child(catalog, _personalRoot)!, library.displayName)!;
    final book = root.getAllBooks().whereType<TextBook>().first;
    final source = library.source!;

    expect(
      await repository().getBookLinksInRange(book, startIndex: 0, endIndex: 5),
      isEmpty,
    );
    expect((await repository().getCommentatorsDetailed(book)).commentators, [
      ...const <CommentatorInfo>[],
    ]);
    expect(await provider.getAlternativeStructuresForBook(book), isEmpty);
    expect(
      await provider.getAllAlternativeEntries(1, source: source),
      isEmpty,
    );
    expect(
      await provider.getAltTocEntryForLine(book.title, 0, 1, source: source),
      isNull,
    );
    expect(await loadDibburimForBook(book), isEmpty);
    expect(
      await provider.getBookVersions(book.title, 0, source: source),
      isEmpty,
    );
    expect(
      await provider.hasSelectableBookVersions(book.title, 0, source: source),
      isFalse,
    );
    expect(await DefaultCommentators.getBaseCommentators(book), isEmpty);
    expect(
      (await utils.splitByEra(['x'], source: source))['מפרשים נוספים'],
      ['x'],
    );
  });

  test('ספר PDF במסד מצורף: נתיב יחסי מוצג, נתיב שבורח מהתיקייה לא', () async {
    final dir = Directory(p.join(tempDir.path, 'attached', 'קבצים'))
      ..createSync(recursive: true);
    final path = p.join(dir.path, 'קבצים.db');
    File(
      SeforimFixtureDb.create(dir, SeforimFixtureVariant.full),
    ).renameSync(path);
    Directory(p.join(dir.path, 'pdf')).createSync();
    File(p.join(dir.path, 'pdf', 'ספר.pdf')).writeAsBytesSync([1, 2, 3]);
    File(p.join(tempDir.path, 'בחוץ.pdf')).writeAsBytesSync([1, 2, 3]);
    final db = sqlite3.sqlite3.open(path);
    db.execute('ALTER TABLE book ADD COLUMN fileType TEXT');
    db.execute('ALTER TABLE book ADD COLUMN filePath TEXT');
    final outside = p.join(tempDir.path, 'בחוץ.pdf');
    for (final (id, title, filePath) in [
      (10, 'ספר קובץ', 'pdf/ספר.pdf'),
      (11, 'בורח', '../../בחוץ.pdf'),
      (12, 'מוחלט', outside),
      (13, 'חסר', 'pdf/אין.pdf'),
    ]) {
      db.execute(
        'INSERT INTO book (id, categoryId, sourceId, title, fileType, filePath) '
        "VALUES (?, 2, 1, ?, 'pdf', ?)",
        [id, title, filePath],
      );
    }
    Directory(p.join(dir.path, 'txt')).createSync();
    File(p.join(dir.path, 'txt', 'a.txt')).writeAsStringSync('תוכן מהקובץ');
    db.execute(
      'INSERT INTO book (id, categoryId, sourceId, title, fileType, filePath) '
      "VALUES (14, 2, 1, 'קובץ טקסט', 'txt', 'txt/a.txt')",
    );
    db.close();
    final library = await attach(path);

    final catalog = await buildCatalog();
    final root = _child(_child(catalog, _personalRoot)!, library.displayName)!;
    final pdfs = root.getAllBooks().whereType<PdfBook>().toList();
    expect(pdfs.map((b) => b.title), ['ספר קובץ']);
    expect(pdfs.single.path, p.join(dir.path, 'pdf', 'ספר.pdf'));
    expect(pdfs.single.source, library.source);

    // המאגר של המסד מחזיר נתיב מוחלט בתוך התיקייה, ונתיב אסור כ-null.
    final repo = (await registry.repositoryFor(library.slug))!;
    expect(
      (await repo.getBookByTitle('ספר קובץ'))!.filePath,
      p.join(dir.path, 'pdf', 'ספר.pdf'),
    );
    expect((await repo.getBookByTitle('בורח'))!.filePath, isNull);
    expect((await repo.getBookByTitle('מוחלט'))!.filePath, isNull);

    // ספר טקסט מבוסס-קובץ בלי שורות במסד נקרא מהקובץ שבתיקייה.
    final text = await provider.getBookText(
      'קובץ טקסט',
      2,
      'txt',
      preferSource: library.source!,
    );
    expect(text, contains('תוכן מהקובץ'));
    final link = Link(
      heRef: 'קובץ טקסט',
      index1: 1,
      path2: 'קובץ טקסט',
      index2: 1,
      connectionType: 'commentary',
      targetSource: library.source!,
    );
    expect(await provider.getLinkContent(link), 'תוכן מהקובץ');
    File(p.join(dir.path, 'txt', 'a.txt')).deleteSync();
    final reports = <Map<String, String?>>[];
    final reportArrived = Completer<void>();
    MissingLinkFileLog.reportForTesting = (details) {
      reports.add(details);
      if (!reportArrived.isCompleted) reportArrived.complete();
    };
    addTearDown(MissingLinkFileLog.resetForTesting);
    expect(await provider.getLinkContent(link), 'שגיאה: הקובץ לא נמצא');
    // רשומת אבחון אחת לספר, גם כשכמה כרטיסי מפרש נכשלים עליו.
    expect(await provider.getLinkContent(link), 'שגיאה: הקובץ לא נמצא');
    await reportArrived.future.timeout(const Duration(seconds: 1));
    expect(reports, hasLength(1));
    expect(reports.single, containsPair('Link target', 'קובץ טקסט'));
    expect(
      reports.single,
      containsPair('Link source', library.source!.wireKey),
    );
    expect(
      reports.single,
      containsPair('Resolved source', library.source!.wireKey),
    );
    expect(reports.single, containsPair('Resolved fileType', 'txt'));
    expect(reports.single, containsPair('Resolved by legacy title', 'false'));
    expect(
      reports.single,
      containsPair('File path', p.join(dir.path, 'txt', 'a.txt')),
    );
    expect(reports.single, containsPair('Parent folder exists', 'true'));
  });

  test('בידוד: חיבור מוקשח ב-isolate דוחה כתיבה', () async {
    final path = fullAttached('כתיבה');
    final error = await _tryWriteInIsolate(path);
    expect(error, contains('readonly'));
  });

  test('personal notes of an attached book anchor to its own text', () async {
    addTearDown(PersonalNotesDatabase.instance.close);
    final library = await attach(fullAttached('notes'));
    final book = await attachedBook(library, SeforimFixtureIds.bereshitTitle);
    final key = personalNotesBookKey(book);
    expect(key, '${book.title}|db:${library.slug}');

    final repository = PersonalNotesRepository();
    Future<PersonalNote> add(String bookId) async => (await repository.addNote(
      bookId: bookId,
      lineNumber: 2,
      content: 'x',
      contentPlain: 'x',
      contentFormat: PersonalNoteContentFormat.plain,
      categoryId: book.categoryId,
    )).single;

    expect((await add(key)).displayTitle, contains('notes'));
    expect((await add(book.title)).displayTitle, isNot(contains('notes')));
    expect(await repository.loadNotes(key), hasLength(1));
  });

  test('עריכת טקסט מצורף אחרי טעינת הערות אינה משאירה עוגן ישן', () async {
    addTearDown(PersonalNotesDatabase.instance.close);
    final path = fullAttached('notes-updated');
    final library = await attach(path);
    final book = await attachedBook(library, SeforimFixtureIds.bereshitTitle);
    final key = personalNotesBookKey(book);
    final repository = PersonalNotesRepository();
    await repository.loadNotes(key, categoryId: book.categoryId);
    final writer = sqlite3.sqlite3.open(path);
    try {
      writer.execute(
        "UPDATE line SET content = 'טקסט חדש לעיגון' WHERE bookId = 1 AND lineIndex = 1",
      );
    } finally {
      writer.close();
    }
    final notes = await repository.addNote(
      bookId: key,
      lineNumber: 2,
      content: 'הערה',
      contentPlain: 'הערה',
      contentFormat: PersonalNoteContentFormat.plain,
      selectedText: 'חדש',
      categoryId: book.categoryId,
    );

    expect(notes.single.anchorText, 'חדש');
    expect(notes.single.anchorPrefix, contains('טקסט'));
    expect(notes.single.anchorSuffix, contains('לעיגון'));
  });

  test('plugin ref resolver reads line_ref from the attached DB', () async {
    final path = fullAttached('refs');
    SeforimFixtureDb.fillLineRef(path);
    final library = await attach(path);
    final book = await attachedBook(library, SeforimFixtureIds.bereshitTitle);
    expect(book.source, library.source);

    // השורה השנייה של בראשית: הפניה "א ב".
    final line = await PluginRefLineResolver().resolve(
      book: book,
      ref: 'א ב',
    );
    expect(line, 1);
  });
}

/// top-level: closure בתוך הבדיקה היה לוכד את כל ה-scope.
Future<String> _tryWriteInIsolate(String path) => Isolate.run(() {
  final db = openReadOnlyTarget((
    path: path,
    untrusted: true,
    immutable: false,
  ));
  try {
    db.execute('DELETE FROM line');
    return 'written';
  } on sqlite3.SqliteException catch (e) {
    return e.toString().toLowerCase();
  } finally {
    db.close();
  }
});
