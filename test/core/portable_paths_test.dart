import 'dart:convert';
import 'dart:io';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/models/attached_library_update_source.dart';
import 'package:otzaria/attached_libraries/repository/attached_libraries_repository.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_probe.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/portable_paths.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:path/path.dart' as p;

import '../helpers/seforim_fixture_db.dart';
import '../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory exeRoot;
  late String dataRoot;

  /// מקים "דיסק-און-קי" מדומה: EXE + portable.marker, ומפעיל את הזיהוי.
  Future<void> setUpPortableEnvironment() async {
    exeRoot = await Directory.systemTemp.createTemp('otzaria_portable_');
    final exePath = p.join(exeRoot.path, 'otzaria.exe');
    await File(exePath).writeAsString('fake exe');
    await File(p.join(exeRoot.path, AppPaths.portableMarkerFileName))
        .writeAsString('');

    AppPaths.debugOverrideResolvedExecutable(exePath);
    dataRoot = await AppPaths.getDataRootPath();
    await Directory(dataRoot).create(recursive: true);
  }

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    AppPaths.debugOverrideDataRootPath(null);
    AppPaths.debugOverrideResolvedExecutable(null);
    await setUpPortableEnvironment();
    Hive.init(dataRoot);
  });

  tearDown(() async {
    await Hive.close();
    AppPaths.debugOverrideDataRootPath(null);
    AppPaths.debugOverrideResolvedExecutable(null);
    await Settings.clearCache();
    if (await exeRoot.exists()) {
      await exeRoot.delete(recursive: true);
    }
  });

  /// כותב את קובץ רשומת השורש כאילו הריצה הקודמת הייתה תחת [oldRoot].
  Future<void> writeRootRecord(String oldRoot) async {
    await File(p.join(dataRoot, '.otzaria_portable_root'))
        .writeAsString(oldRoot, flush: true);
  }

  String rootRecordContent() =>
      File(p.join(dataRoot, '.otzaria_portable_root')).readAsStringSync();

  group('מסדים מצורפים מחוץ לתיקיית הנתונים (issue #6158)', () {
    const oldRoot = r'E:\Otzaria\otzaria_data';
    const newRoot = r'F:\Otzaria\otzaria_data';
    const oldFile = r'E:\Books\extra.db';
    const newFile = r'F:\Books\extra.db';
    const oldFolder = r'E:\Books';
    const newFolder = r'F:\Books';
    const fingerprint = AttachedLibraryFingerprint(
      size: 4096,
      modifiedMs: 123456,
      dbVersion: '4',
    );
    final updateSource = AttachedLibraryUpdateSource(
      libraryId: 'extra',
      manifestUrl: 'https://example.com/manifest.json',
      publicKey: base64Encode(List.filled(32, 1)),
    );
    final matchingProbe = AttachedLibraryProbeResult(
      slug: 'extra',
      fingerprint: fingerprint,
      bookCount: 2,
      capabilities: const {AttachedLibraryCapability.toc},
      updateSource: updateSource,
    );

    Map<String, dynamic> entry({String path = oldFile, String? folder}) => {
      ...AttachedLibrary(
        slug: 'extra',
        displayName: 'ספרים אישיים',
        path: path,
        folderPath: folder,
        fingerprint: fingerprint,
        bookCount: 2,
        capabilities: const {AttachedLibraryCapability.toc},
        hidden: true,
        priority: 7,
        placement: AttachedLibraryPlacement.mergeIntoLibrary,
        addedAt: DateTime(2026, 1, 2),
        updateSource: updateSource,
        updateSourceProbed: true,
        rootFolderProbed: true,
        official: const AttachedOfficialInstall(
          libraryId: 'extra',
          dbVersion: 4,
          sha256: 'saved-digest',
        ),
      ).toJson(),
      'futureMetadata': {'path': oldFile},
    };

    Future<List<dynamic>> migrate({
      List<Map<String, dynamic>>? entries,
      List<String> folders = const [],
      Set<String> existing = const {newFile, newFolder},
      AttachedLibraryProbeResult? result,
      String previousRoot = oldRoot,
      String currentRoot = newRoot,
    }) async {
      await Settings.setValue(
        SettingsRepository.keyAttachedLibraries,
        jsonEncode(entries ?? [entry()]),
      );
      await Settings.setValue(
        SettingsRepository.keyAttachedLibraryFolders,
        jsonEncode(folders),
      );
      await PortablePaths.migrateAttachedLibrariesAfterWindowsDriveChange(
        previousRoot,
        currentRoot,
        pathExists: (path) async => existing.contains(path),
        probe: (_) async => result ?? matchingProbe,
      );
      return jsonDecode(
        Settings.getValue<String>(SettingsRepository.keyAttachedLibraries)!,
      ) as List;
    }

    test(
      'קישור יחיד עובר כונן בלי לאבד הגדרות או לשנות מחרוזות אחרות',
      () async {
        expect(await migrate(), [
          {...entry(), 'path': newFile},
        ]);
      },
    );

    test('אופן פתיחת המסד מתעדכן לפי ההרשאות במיקום החדש', () async {
      expect(
        await migrate(
          result: AttachedLibraryProbeResult(
            slug: 'extra',
            fingerprint: fingerprint,
            bookCount: 2,
            capabilities: const {AttachedLibraryCapability.toc},
            updateSource: updateSource,
            immutable: true,
          ),
        ),
        [
          {...entry(), 'path': newFile, 'immutable': true},
        ],
      );
      final saved = {...entry(), 'immutable': true};
      expect(await migrate(entries: [saved]), [
        {...saved, 'path': newFile, 'immutable': false},
      ]);
    });

    test('תיקיית מסדים וה-origin שלה עוברים יחד', () async {
      final saved = entry(folder: r'e:/Books');
      expect(await migrate(entries: [saved], folders: [oldFolder]), [
        {...saved, 'path': newFile, 'origin': 'folder:$newFolder'},
      ]);
      expect(
        jsonDecode(
          Settings.getValue<String>(
            SettingsRepository.keyAttachedLibraryFolders,
          )!,
        ),
        [newFolder],
      );
    });

    test('נתיב ישן זמין או מועמד חסר אינם משוכתבים', () async {
      for (final existing in [
        <String>{},
        {oldFile, newFile, newFolder},
      ]) {
        expect(await migrate(existing: existing), [entry()]);
      }
    });

    test('כונן שלישי, נתיב יחסי, רשת או אותה אות אינם משוכתבים', () async {
      for (final path in [
        r'G:\Books\extra.db',
        r'E:Books\extra.db',
        r'\\server\Books\extra.db',
      ]) {
        final saved = entry(path: path);
        expect(await migrate(entries: [saved]), [saved]);
      }
      expect(await migrate(currentRoot: r'e:\Other\otzaria_data'), [entry()]);
      expect(await migrate(previousRoot: '/old', currentRoot: '/new'), [
        entry(),
      ]);
    });

    test('אותו שם קובץ אינו מספיק: זהות או מטא-נתונים שונים נדחים', () async {
      for (final result in [
        const AttachedLibraryProbeResult.failure(
          AttachedLibraryProblem.notSqlite,
        ),
        AttachedLibraryProbeResult(
          slug: 'other-library',
          fingerprint: fingerprint,
          bookCount: 2,
          capabilities: const {AttachedLibraryCapability.toc},
          updateSource: updateSource,
        ),
        AttachedLibraryProbeResult(
          slug: 'extra',
          fingerprint: const AttachedLibraryFingerprint(
            size: 4097,
            modifiedMs: 123456,
            dbVersion: '4',
          ),
          bookCount: 2,
          capabilities: const {AttachedLibraryCapability.toc},
          updateSource: updateSource,
        ),
        AttachedLibraryProbeResult(
          slug: 'extra',
          fingerprint: fingerprint,
          bookCount: 3,
          capabilities: const {AttachedLibraryCapability.toc},
          updateSource: updateSource,
        ),
        const AttachedLibraryProbeResult(
          slug: 'extra',
          fingerprint: fingerprint,
          bookCount: 2,
          capabilities: {AttachedLibraryCapability.toc},
        ),
      ]) {
        expect(await migrate(result: result), [entry()]);
      }
      final noFingerprint = entry()..remove('fingerprint');
      expect(await migrate(entries: [noFingerprint]), [noFingerprint]);
    });

    test('תיקייה קיימת או עם מסד לא מזוהה אינה מועברת חלקית', () async {
      final saved = entry(folder: oldFolder);
      final missing = entry(path: r'E:\Books\missing.db', folder: oldFolder);
      expect(await migrate(entries: [saved, missing], folders: [oldFolder]), [
        saved,
        missing,
      ]);
      expect(
        await migrate(
          entries: [saved],
          folders: [oldFolder],
          existing: {oldFolder, newFile, newFolder},
        ),
        [saved],
      );
      expect(
        jsonDecode(
          Settings.getValue<String>(
            SettingsRepository.keyAttachedLibraryFolders,
          )!,
        ),
        [oldFolder],
      );
    });

    test('מועמד שכבר רשום כמסד או כתיקייה אינו יוצר רשומה כפולה', () async {
      final original = entry();
      final existing = entry(path: newFile);
      expect(await migrate(entries: [original, existing]), [
        original,
        existing,
      ]);
      final fromFolder = entry(folder: oldFolder);
      expect(
        await migrate(entries: [fromFolder], folders: [oldFolder, newFolder]),
        [fromFolder],
      );
    });

    test('Windows: מיגרציה, סריקה ופתיחת ספר במסד חיצוני', () async {
      final currentDrive = p.windows.rootPrefix(dataRoot);
      final previousDrive = p.windows.equals(currentDrive, 'Z:\\')
          ? 'Y:\\'
          : 'Z:\\';
      String oldPath(String path) =>
          previousDrive + path.substring(currentDrive.length);
      final folder = await Directory(p.join(exeRoot.path, 'מסדים חיצוניים'))
          .create();
      final file = SeforimFixtureDb.create(folder, SeforimFixtureVariant.full);
      Future<AttachedLibraryProbeResult> probe(String path) async =>
          AttachedLibraryProbe.probeSync(path);
      final before = AttachedLibraryRegistry(idleTimeout: null);
      final repository = AttachedLibrariesRepository(
        registry: before,
        probe: probe,
      );
      await repository.addFolder(folder.path);
      final library = before.libraries.single;
      await before.closeAll();
      final saved = {
        ...library.toJson(),
        'path': oldPath(file),
        'origin': 'folder:${oldPath(folder.path)}',
      };
      await Settings.setValue(
        SettingsRepository.keyAttachedLibraries,
        jsonEncode([saved]),
      );
      await Settings.setValue(
        SettingsRepository.keyAttachedLibraryFolders,
        jsonEncode([oldPath(folder.path)]),
      );
      await writeRootRecord(oldPath(dataRoot));

      await PortablePaths.migrateIfMoved();

      final after = AttachedLibraryRegistry(idleTimeout: null);
      addTearDown(after.closeAll);
      await AttachedLibrariesRepository(registry: after, probe: probe).rescan();
      expect(after.libraries.single.path, file);
      expect(after.libraries.single.folderPath, folder.path);
      expect(after.libraries.single.isOk, isTrue);
      final books = await after.repositoryFor(library.slug);
      expect(await books!.getBook(SeforimFixtureIds.bereshitId), isNotNull);
    }, skip: Platform.isWindows ? null : 'נדרשת מערכת קבצים של Windows');
  });

  group('ספרייה ניידת מחוץ לתיקיית הנתונים (issue #6081)', () {
    final testedPaths = <String>[];

    Future<String?> migrateLibrary({
      String oldRoot = r'E:\אוצריא נייד\otzaria_data',
      String newRoot = r'F:\אוצריא נייד\otzaria_data',
      String savedPath = r'e:/ספרייה',
      Set<String> pathsWithDatabase = const {r'F:\ספרייה'},
    }) => PortablePaths.libraryPathAfterWindowsDriveChange(
      savedPath,
      oldRoot,
      newRoot,
      containsDatabase: (path) async {
        testedPaths.add(path);
        return pathsWithDatabase.contains(path);
      },
    );

    setUp(testedPaths.clear);

    test('מחליף אות בכונן, כולל אות קטנה ומפריד לוכסן', () async {
      expect(await migrateLibrary(), r'F:\ספרייה');
      expect(testedPaths, [r'F:\ספרייה', r'e:/ספרייה']);
    });

    test('שינוי שם תיקיית התוכנה אינו משנה את הנתיב היחסי לכונן', () async {
      expect(
        await migrateLibrary(
          oldRoot: r'E:\otzaria_data',
          newRoot: r'F:\יישומים\otzaria_data',
        ),
        r'F:\ספרייה',
      );
    });

    test('ספרייה שנמצאת בשורש הכונן עוברת לשורש החדש', () async {
      expect(
        await migrateLibrary(
          oldRoot: r'E:\otzaria_data',
          newRoot: r'F:\otzaria_data',
          savedPath: 'E:\\',
          pathsWithDatabase: {'F:\\'},
        ),
        'F:\\',
      );
    });

    test('תיקייה על האות החדשה בלי מסד אינה נבחרת', () async {
      expect(await migrateLibrary(pathsWithDatabase: {}), isNull);
      expect(testedPaths, [r'F:\ספרייה']);
    });

    test('ספרייה תקפה בנתיב השמור נשארת בשימוש', () async {
      expect(
        await migrateLibrary(pathsWithDatabase: {r'e:/ספרייה', r'F:\ספרייה'}),
        isNull,
      );
    });

    test('נתיב יחסי, שיתוף רשת וכונן שלישי אינם נבדקים', () async {
      for (final path in [r'E:ספרייה', r'\\host\share\ספרייה', r'G:\ספרייה']) {
        expect(await migrateLibrary(savedPath: path), isNull);
      }
      expect(await migrateLibrary(newRoot: r'e:\יישומים\otzaria_data'), isNull);
      expect(testedPaths, isEmpty);
    });

    test('Windows: מעביר ספרייה עם מסד מקונן ונתיבים צמודים', () async {
      final currentDrive = p.windows.rootPrefix(dataRoot);
      final previousDrive = p.windows.equals(currentDrive, 'Z:\\')
          ? 'Y:\\'
          : 'Z:\\';
      String oldPath(String current) =>
          previousDrive + current.substring(currentDrive.length);

      await writeRootRecord(oldPath(dataRoot));
      final library = p.join(exeRoot.path, 'ספרייה');
      final nested = await Directory(p.join(library, 'מקור'))
          .create(recursive: true);
      final db = SeforimFixtureDb.create(nested, SeforimFixtureVariant.full);
      await File(db).rename(p.join(nested.path, 'seforim.db'));
      final index = await Directory(p.join(exeRoot.path, 'index')).create();
      final databases = await Directory(p.join(exeRoot.path, 'databases'))
          .create();
      final backup = await Directory(p.join(exeRoot.path, 'backups')).create();
      await Settings.setValue(
        SettingsRepository.keyLibraryPath,
        oldPath(library),
      );
      await Settings.setValue(SettingsRepository.keyLibraryFolderName, 'מקור');
      await Settings.setValue(
        SettingsRepository.keyIndexPath,
        oldPath(index.path),
      );
      await Settings.setValue(
        SettingsRepository.keyDatabasesPath,
        oldPath(databases.path),
      );
      await Settings.setValue(
        SettingsRepository.keyBackupPath,
        oldPath(backup.path),
      );

      await PortablePaths.migrateIfMoved();

      expect(
        Settings.getValue<String>(SettingsRepository.keyLibraryPath),
        library,
      );
      expect(
        Settings.getValue<String>(SettingsRepository.keyLibraryFolderName),
        'מקור',
      );
      expect(
        DatabaseConstants.getDatabasePath(),
        p.join(nested.path, 'seforim.db'),
      );
      expect(
        Settings.getValue<String>(SettingsRepository.keyIndexPath),
        index.path,
      );
      expect(
        Settings.getValue<String>(SettingsRepository.keyDatabasesPath),
        databases.path,
      );
      expect(
        Settings.getValue<String>(SettingsRepository.keyBackupPath),
        oldPath(backup.path),
      );
    }, skip: Platform.isWindows ? null : 'נדרשת מערכת קבצים של Windows');
  });

  group('PortablePaths.migrateIfMoved', () {
    test('ריצה ראשונה — רק רושם את השורש הנוכחי ולא נוגע בנתונים', () async {
      await Settings.setValue(
        SettingsRepository.keyLibraryPath,
        p.join('somewhere', 'books'),
      );

      await PortablePaths.migrateIfMoved();

      expect(p.equals(rootRecordContent(), dataRoot), isTrue);
      expect(
        Settings.getValue<String>(SettingsRepository.keyLibraryPath),
        p.join('somewhere', 'books'),
      );
    });

    test('שורש זהה — לא משכתב דבר', () async {
      await writeRootRecord(dataRoot);
      final savedPath = p.join(dataRoot, 'books');
      await Settings.setValue(SettingsRepository.keyLibraryPath, savedPath);

      await PortablePaths.migrateIfMoved();

      expect(
        Settings.getValue<String>(SettingsRepository.keyLibraryPath),
        savedPath,
      );
    });

    test('שורש זז — משכתב את כל מפתחות הנתיבים ב-settings', () async {
      final oldRoot = p.join(Directory.systemTemp.path, 'old_stick', 'data');
      await writeRootRecord(oldRoot);

      await Settings.setValue(
        SettingsRepository.keyLibraryPath,
        p.join(oldRoot, 'books'),
      );
      await Settings.setValue(
        SettingsRepository.keyIndexPath,
        p.join(oldRoot, 'index'),
      );
      await Settings.setValue(
        SettingsRepository.keyDatabasesPath,
        p.join(oldRoot, 'databases'),
      );
      await Settings.setValue(
        SettingsRepository.keyBackupPath,
        p.join(oldRoot, 'backups'),
      );
      // נתיב שאינו תחת השורש הישן — חייב להישאר כמו שהוא.
      final unrelated = p.join('another', 'drive', 'books');
      await Settings.setValue(SettingsRepository.keyHebrewBooksPath, unrelated);

      await PortablePaths.migrateIfMoved();

      expect(
        Settings.getValue<String>(SettingsRepository.keyLibraryPath),
        p.join(dataRoot, 'books'),
      );
      expect(
        Settings.getValue<String>(SettingsRepository.keyIndexPath),
        p.join(dataRoot, 'index'),
      );
      expect(
        Settings.getValue<String>(SettingsRepository.keyDatabasesPath),
        p.join(dataRoot, 'databases'),
      );
      expect(
        Settings.getValue<String>(SettingsRepository.keyBackupPath),
        p.join(dataRoot, 'backups'),
      );
      expect(
        Settings.getValue<String>(SettingsRepository.keyHebrewBooksPath),
        unrelated,
      );
      expect(p.equals(rootRecordContent(), dataRoot), isTrue);
    });

    test('שורש זז — משכתב נתיבים בתוך Hive boxes (טאבים עם PdfBook)', () async {
      final oldRoot = p.join(Directory.systemTemp.path, 'old_stick', 'data');
      await writeRootRecord(oldRoot);

      final tabsBox = await Hive.openBox<dynamic>('tabs');
      await tabsBox.put('key-tabs', [
        {
          'type': 'PdfBookTab',
          'title': 'ספר',
          'book': {'title': 'ספר', 'path': p.join(oldRoot, 'books', 'ספר.pdf')},
          'pageNumber': 3,
        },
      ]);
      await tabsBox.put('key-current-tab', 0);

      await PortablePaths.migrateIfMoved();

      final rawTabs = tabsBox.get('key-tabs') as List;
      final book = (rawTabs.first as Map)['book'] as Map;
      expect(book['path'], p.join(dataRoot, 'books', 'ספר.pdf'));
      // ערכים שאינם נתיבים נשארים כמות שהם.
      expect((rawTabs.first as Map)['pageNumber'], 3);
      expect(tabsBox.get('key-current-tab'), 0);
    });

    test('שורש זז — prefix חלקי של תיקייה אחות לא משוכתב', () async {
      final oldRoot = p.join(Directory.systemTemp.path, 'old_stick', 'data');
      await writeRootRecord(oldRoot);

      // "data2" מתחיל ב-"data" אבל אינו יושב תחתיו.
      final sibling = '${oldRoot}2${p.separator}books';
      await Settings.setValue(SettingsRepository.keyLibraryPath, sibling);

      await PortablePaths.migrateIfMoved();

      expect(
        Settings.getValue<String>(SettingsRepository.keyLibraryPath),
        sibling,
      );
    });

    test('שורש זז — משכתב נתיבים בתיקיות מותאמות אישית (JSON)', () async {
      final oldRoot = p.join(Directory.systemTemp.path, 'old_stick', 'data');
      await writeRootRecord(oldRoot);

      await Settings.setValue(
        SettingsRepository.keyCustomFolders,
        jsonEncode([
          {
            'path': p.join(oldRoot, 'my_books'),
            'addToDatabase': true,
            'addedAt': '2026-01-01T00:00:00.000',
          },
        ]),
      );

      await PortablePaths.migrateIfMoved();

      final decoded = jsonDecode(
        Settings.getValue<String>(SettingsRepository.keyCustomFolders)!,
      ) as List;
      expect((decoded.first as Map)['path'], p.join(dataRoot, 'my_books'));
      expect((decoded.first as Map)['addToDatabase'], isTrue);
    });

    test('כונן נייד שהחליף אות — מסד אישי מתיקיית מסדים נשאר זמין '
        '(issue #2479)', () async {
      await PortablePaths.migrateIfMoved();
      final folder = Directory(p.join(dataRoot, 'מסדים'))..createSync();
      final created = SeforimFixtureDb.create(
        folder,
        SeforimFixtureVariant.full,
      );
      File(created).renameSync(p.join(folder.path, 'ספרים.db'));
      Future<AttachedLibraryProbeResult> probe(String path) async =>
          AttachedLibraryProbe.probeSync(path);
      final before = AttachedLibraryRegistry(idleTimeout: null);
      await AttachedLibrariesRepository(
        registry: before,
        probe: probe,
      ).addFolder(folder.path);
      expect(before.libraries.single.isOk, isTrue);
      await before.closeAll();

      // אותה תיקייה ניידת, במחשב שבו הכונן קיבל אות אחרת.
      exeRoot = exeRoot.renameSync('${exeRoot.path}_E');
      AppPaths.debugOverrideDataRootPath(null);
      AppPaths.debugOverrideResolvedExecutable(
        p.join(exeRoot.path, 'otzaria.exe'),
      );
      dataRoot = await AppPaths.getDataRootPath();
      await PortablePaths.migrateIfMoved();

      final after = AttachedLibraryRegistry(idleTimeout: null);
      addTearDown(after.closeAll);
      final repository = AttachedLibrariesRepository(
        registry: after,
        probe: probe,
      );
      await repository.rescan();
      expect(after.libraries.single.status, AttachedLibraryStatus.ok);
      await repository.removeFolder(p.join(dataRoot, 'מסדים'));
      expect(after.libraries, isEmpty);
    });

    test('Windows: שינוי אות כונן באותיות שונות (case) עדיין מזוהה', () async {
      if (!Platform.isWindows) {
        return;
      }
      // אותו שורש ישן, אבל באות כונן קטנה — p.equals אמור להשוות נכון
      // ולכן לא תופעל מיגרציה (אין "תזוזה" אמיתית).
      final lowerCaseRoot =
          dataRoot.substring(0, 1).toLowerCase() + dataRoot.substring(1);
      await writeRootRecord(lowerCaseRoot);
      final savedPath = p.join(dataRoot, 'books');
      await Settings.setValue(SettingsRepository.keyLibraryPath, savedPath);

      await PortablePaths.migrateIfMoved();

      expect(
        Settings.getValue<String>(SettingsRepository.keyLibraryPath),
        savedPath,
      );
    });

    test('לא במצב נייד — לא עושה דבר ולא יוצר קובץ רשומה', () async {
      // מסירים את ה-marker ומאפסים את הקאש של הזיהוי.
      final exePath = p.join(exeRoot.path, 'otzaria.exe');
      await File(p.join(exeRoot.path, AppPaths.portableMarkerFileName))
          .delete();
      AppPaths.debugOverrideResolvedExecutable(exePath);
      AppPaths.debugOverrideDataRootPath(dataRoot);

      await PortablePaths.migrateIfMoved();

      expect(
        File(p.join(dataRoot, '.otzaria_portable_root')).existsSync(),
        isFalse,
      );
    });
  });
}
