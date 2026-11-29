import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/attached_libraries/repository/attached_libraries_repository.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_probe.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/file_system_library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_targum_metadata.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import '../../../helpers/seforim_fixture_db.dart';
import '../../../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final book = TextBook(title: 'בראשית', id: 1, categoryId: 2);
  const targum = LinkTargetSummary(
    targetTitle: 'אונקלוס',
    connectionType: 'TARGUM',
    linkCount: 100,
  );

  test('הסוג נקרא מסיכום הספר, ולא מהשם או מחלון הקישורים', () async {
    var calls = 0;
    final metadata = PageShapeTargumMetadata(
      loadSummary: (_) async {
        calls++;
        return [
          targum,
          const LinkTargetSummary(
            targetTitle: 'תרגום בשם בלבד',
            connectionType: 'COMMENTARY',
            linkCount: 1,
          ),
        ];
      },
    );
    expect(await metadata.load(book), isTrue);
    expect(metadata.sourcesFor(book, 'אונקלוס'), {BookSource.official});
    expect(metadata.sourcesFor(book, 'תרגום בשם בלבד'), isEmpty);
    for (var window = 0; window < 4; window++) {
      metadata.rememberLinks(book, const []);
      expect(await metadata.load(book), isFalse);
    }
    expect(calls, 1);
    expect(metadata.sourcesFor(book, 'אונקלוס'), {BookSource.official});
  });

  test('targetSource ריק יורש ממסד הבסיס, ומקור מפורש נשאר נפרד', () async {
    final source = BookSource.attached('source');
    final target = BookSource.attached('target');
    final attached = TextBook(
      title: book.title,
      id: book.id,
      categoryId: book.categoryId,
      source: source,
    );
    final metadata = PageShapeTargumMetadata(
      loadSummary: (_) async => [
        targum,
        LinkTargetSummary(
          targetTitle: 'מפרש משותף',
          connectionType: ' targum ',
          linkCount: 1,
          targetSource: target,
        ),
      ],
    );
    await metadata.load(attached);
    expect(metadata.sourcesFor(attached, 'אונקלוס'), {source});
    expect(metadata.sourcesFor(attached, 'מפרש משותף'), {target});
    expect(metadata.sourcesFor(book, 'אונקלוס'), isEmpty);
  });

  test('תוצאה מאוחרת ממסד קודם אינה חלה על ספר בעל אותו שם', () async {
    final old = Completer<List<LinkTargetSummary>?>();
    final attached = TextBook(
      title: book.title,
      id: book.id,
      categoryId: book.categoryId,
      source: BookSource.attached('second'),
    );
    final metadata = PageShapeTargumMetadata(
      loadSummary: (current) async =>
          current.source.isOfficial ? old.future : const [],
    );
    final pending = metadata.load(book);
    expect(await metadata.load(attached), isTrue);
    old.complete([targum]);
    expect(await pending, isFalse);
    expect(metadata.sourcesFor(attached, 'אונקלוס'), isEmpty);
    expect(metadata.sourcesFor(book, 'אונקלוס'), isEmpty);
  });

  test('גם מעבר A→B→A אינו מחזיר תוצאה ישנה של A', () async {
    final old = Completer<List<LinkTargetSummary>?>();
    var calls = 0;
    final metadata = PageShapeTargumMetadata(
      loadSummary: (_) async => ++calls == 1 ? old.future : const [],
    );
    final pending = metadata.load(book);
    await metadata.load(TextBook(title: 'שמות', categoryId: 2));
    await metadata.load(book);
    old.complete([targum]);
    expect(await pending, isFalse);
    expect(metadata.sourcesFor(book, 'אונקלוס'), isEmpty);
    expect(calls, 3);
  });

  test('סיכום חסר וקישורים לא מסווגים שומרים על ברירת המחדל', () async {
    final metadata = PageShapeTargumMetadata(loadSummary: (_) async => null);
    await metadata.load(book);
    metadata.rememberLinks(book, [
      Link(
        heRef: '',
        index1: 1,
        path2: 'אונקלוס',
        index2: 1,
        connectionType: 'COMMENTARY',
      ),
    ]);
    expect(metadata.sourcesFor(book, 'אונקלוס'), isEmpty);
  });

  test(
    'ספר אישי: קישור TARGUM נשמר אחרי חלון ריק, ואינו זולג לספר אחר',
    () async {
      final personal = TextBook(title: 'ספר אישי', source: BookSource.user);
      final metadata = PageShapeTargumMetadata(loadSummary: (_) async => null);
      await metadata.load(personal);
      expect(
        metadata.rememberLinks(personal, [
          Link(
            heRef: '',
            index1: 1,
            path2: 'טור א',
            index2: 1,
            connectionType: 'targum',
            targetSource: BookSource.user,
          ),
        ]),
        isTrue,
      );
      expect(metadata.rememberLinks(personal, const []), isFalse);
      expect(metadata.sourcesFor(personal, 'טור א'), {BookSource.user});
      await metadata.load(book);
      expect(metadata.sourcesFor(book, 'טור א'), isEmpty);
      expect(metadata.sourcesFor(personal, 'טור א'), isEmpty);
    },
  );

  test('מסך חדש טוען מטא־נתונים מחדש', () async {
    var calls = 0;
    Future<List<LinkTargetSummary>?> load(TextBook _) async {
      calls++;
      return [targum];
    }

    await PageShapeTargumMetadata(loadSummary: load).load(book);
    final reopened = PageShapeTargumMetadata(loadSummary: load);
    await reopened.load(book);
    expect(calls, 2);
    expect(reopened.sourcesFor(book, 'אונקלוס'), {BookSource.official});
  });

  test('סוג TARGUM נקרא מ-SQLite אמיתי ונשמר גם אחרי פתיחה מחדש', () async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    final directory = await Directory.systemTemp.createTemp(
      'page_shape_targum',
    );
    final libraryPath = p.join(directory.path, 'library');
    final library = Directory(libraryPath)..createSync();
    final dbPath = File(
      SeforimFixtureDb.create(library, SeforimFixtureVariant.full),
    ).renameSync(p.join(libraryPath, DatabaseConstants.databaseFileName)).path;
    final db = sqlite3.sqlite3.open(dbPath);
    try {
      db.execute("INSERT INTO connection_type VALUES (3, 'TARGUM')");
      db.execute(
        "INSERT INTO book (id, categoryId, sourceId, title, totalLines) "
        "VALUES (3, 2, 1, 'אונקלוס', 1)",
      );
      db.execute(
        "INSERT INTO line (id, bookId, lineIndex, content) "
        "VALUES (6, 3, 0, 'תַּרְגּוּם')",
      );
      // נמצא בשורה אחרת מהקישור הקיים לרש"י, ולא בחלון הגלילה הראשוני.
      db.execute(
        'INSERT INTO link (id, sourceBookId, targetBookId, sourceLineId, '
        'targetLineId, connectionTypeId) VALUES (2, 1, 3, 2, 6, 3)',
      );
    } finally {
      db.close();
    }

    final provider = DatabaseLibraryProvider.instance;
    final previousRoot = AppPaths.cachedDataRootPath;
    final previousRegistry = AttachedLibraryRegistry.instance;
    final previousAttached = AttachedLibrariesRepository.instance;
    final registry = AttachedLibraryRegistry(idleTimeout: null);
    final attached = AttachedLibrariesRepository(
      registry: registry,
      probe: (path) async => AttachedLibraryProbe.probeSync(path),
      copyByDefault: false,
    );
    addTearDown(() async {
      LibraryProviderManager.instance.resetForTesting();
      FileSystemLibraryProvider.instance.resetForTesting();
      provider.clearCache();
      await provider.sqliteProvider.dispose();
      await registry.closeAll();
      AttachedLibraryRegistry.instance = previousRegistry;
      AttachedLibrariesRepository.instance = previousAttached;
      await UserBooksDatabaseHolder.instance.close();
      AppPaths.debugOverrideDataRootPath(previousRoot);
      await attached.dispose();
      await directory.delete(recursive: true);
    });
    await provider.sqliteProvider.dispose();
    provider.clearCache();
    await UserBooksDatabaseHolder.instance.close();
    AppPaths.debugOverrideDataRootPath(p.join(directory.path, 'data'));
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryPath,
      libraryPath,
    );
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryFolderName,
      '',
    );
    await Settings.setValue<String>(SettingsRepository.keyDbEffectivePath, '');
    AttachedLibraryRegistry.instance = registry;
    AttachedLibrariesRepository.instance = attached;
    LibraryProviderManager.instance.resetForTesting();
    await LibraryProviderManager.instance.initialize();

    final metadata = PageShapeTargumMetadata();
    expect(await metadata.load(book), isTrue);
    expect(metadata.sourcesFor(book, 'אונקלוס'), {BookSource.official});
    expect(metadata.sourcesFor(book, SeforimFixtureIds.rashiTitle), isEmpty);
    metadata.rememberLinks(book, const []);
    expect(metadata.sourcesFor(book, 'אונקלוס'), {BookSource.official});

    await provider.sqliteProvider.dispose();
    provider.clearCache();
    await provider.initialize();
    final reopened = PageShapeTargumMetadata();
    expect(await reopened.load(book), isTrue);
    expect(reopened.sourcesFor(book, 'אונקלוס'), {BookSource.official});
    expect(reopened.sourcesFor(book, SeforimFixtureIds.rashiTitle), isEmpty);
  });
}
