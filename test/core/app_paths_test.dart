import 'dart:convert';
import 'dart:io';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/semantic_search/models/semantic_paths.dart';
import 'package:otzaria/semantic_search/models/semantic_import_layout.dart';
import 'package:path/path.dart' as p;

import '../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    AppPaths.debugOverrideDataRootPath(null);
    AppPaths.debugOverrideResolvedExecutable(null);
    AppPaths.debugOverrideDocumentsRootPath(null);
    AppPaths.debugSystemWideLibraryRootPath = null;
  });

  tearDown(() async {
    AppPaths.debugOverrideDataRootPath(null);
    AppPaths.debugOverrideResolvedExecutable(null);
    AppPaths.debugOverrideDocumentsRootPath(null);
    AppPaths.debugSystemWideLibraryRootPath = null;
    await Settings.clearCache();
  });

  group('רישום נתיב הספרייה עבור ה-uninstaller (issue #1020)', () {
    test(
      'הנתיב הפעיל נכתב לקובץ, עם BOM שמאפשר קריאת עברית ב-Inno',
      () async {
        final dataRoot = await Directory.systemTemp.createTemp('otzaria_rec_');
        addTearDown(() async {
          if (await dataRoot.exists()) await dataRoot.delete(recursive: true);
        });
        AppPaths.debugOverrideDataRootPath(dataRoot.path);

        final library = p.join(dataRoot.path, 'ספרים');
        await Directory(library).create(recursive: true);
        await Settings.setValue(SettingsRepository.keyLibraryPath, library);
        await Settings.setValue(
          SettingsRepository.keyLibraryFolderName,
          'אוצריא',
        );

        await AppPaths.writeLibraryPathRecords(
          dataRoot: dataRoot.path,
          libraryPath: library,
          databaseDirectory: DatabaseConstants.getDatabaseDirectoryPath(),
        );

        final record = File(
          p.join(dataRoot.path, AppPaths.libraryPathRecordFileName),
        );
        expect(await record.exists(), isTrue);
        final bytes = await record.readAsBytes();
        expect(
          bytes.take(3),
          [0xEF, 0xBB, 0xBF],
          reason: 'בלי BOM, LoadStringsFromFile קורא ANSI ושובר נתיב בעברית',
        );
        expect(utf8.decode(bytes.skip(3).toList()), library);
        final databaseRecord = File(
          p.join(dataRoot.path, AppPaths.libraryDatabasePathRecordFileName),
        );
        expect(
          await databaseRecord.readAsBytes(),
          utf8.encode('\ufeff${p.join(library, 'אוצריא')}'),
        );
        await Settings.setValue(SettingsRepository.keyLibraryFolderName, '');
        await AppPaths.writeLibraryPathRecords(
          dataRoot: dataRoot.path,
          libraryPath: library,
          databaseDirectory: DatabaseConstants.getDatabaseDirectoryPath(),
        );
        expect(
          await databaseRecord.readAsBytes(),
          utf8.encode('\ufeff$library'),
        );
        expect(await record.readAsBytes(), bytes);
        final sharedRoot = Directory(
          p.join(dataRoot.path, 'ProgramData', 'otzaria'),
        );
        await sharedRoot.create(recursive: true);
        final movedLibrary = p.join(dataRoot.path, 'כונן אחר', 'ספרייה');
        await AppPaths.writeLibraryPathRecords(
          dataRoot: sharedRoot.path,
          libraryPath: movedLibrary,
          databaseDirectory: p.join(movedLibrary, 'Otzaria'),
        );
        expect(
          await File(
            p.join(sharedRoot.path, AppPaths.libraryPathRecordFileName),
          ).readAsBytes(),
          utf8.encode('\ufeff$movedLibrary'),
        );
        expect(
          await File(
            p.join(sharedRoot.path, AppPaths.libraryDatabasePathRecordFileName),
          ).readAsBytes(),
          utf8.encode('\ufeff${p.join(movedLibrary, 'Otzaria')}'),
        );
        await AppPaths.writeLibraryPathRecords(
          dataRoot: dataRoot.path,
          libraryPath: movedLibrary,
          databaseDirectory: p.join(movedLibrary, 'Other'),
        );
        expect(await record.readAsBytes(), utf8.encode('\ufeff$movedLibrary'));
        expect(
          await databaseRecord.readAsBytes(),
          utf8.encode('\ufeff${p.join(movedLibrary, 'Other')}'),
        );
      },
    );
  });

  test('רישום רגיל מחוץ ל-Windows אינו יוצר קובצי מתקין', () async {
    if (Platform.isWindows) return;
    final dataRoot = await Directory.systemTemp.createTemp(
      'otzaria_no_record_',
    );
    addTearDown(() => dataRoot.delete(recursive: true));
    AppPaths.debugOverrideDataRootPath(dataRoot.path);
    await Settings.setValue(
      SettingsRepository.keyLibraryPath,
      p.join(dataRoot.path, 'books'),
    );
    await AppPaths.recordLibraryPathForUninstaller();
    expect(await dataRoot.list().toList(), isEmpty);
  });

  group('AppPaths backup paths', () {
    Future<({Directory dataRoot, Directory documents})> setUpRoots() async {
      final dataRoot = await Directory.systemTemp.createTemp('otzaria_data_');
      final documents = await Directory.systemTemp.createTemp('otzaria_docs_');

      addTearDown(() async {
        if (await dataRoot.exists()) await dataRoot.delete(recursive: true);
        if (await documents.exists()) await documents.delete(recursive: true);
      });

      AppPaths.debugOverrideDataRootPath(dataRoot.path);
      AppPaths.debugOverrideDocumentsRootPath(documents.path);
      return (dataRoot: dataRoot, documents: documents);
    }

    test('ברירת המחדל היא תיקיית הגיבויים תחת מסמכי המשתמש', () async {
      final roots = await setUpRoots();

      expect(
        await AppPaths.getDefaultBackupPath(),
        p.join(roots.documents.path, 'אוצריא - גיבויים'),
      );
    });

    test('גיבויים קיימים בנתיב הישן מועברים לתיקיית המסמכים', () async {
      final roots = await setUpRoots();
      final legacyBackups = Directory(p.join(roots.dataRoot.path, 'backups'));
      await legacyBackups.create(recursive: true);
      await File(
        p.join(legacyBackups.path, 'otzaria_backup_20250101_120000.zip'),
      ).writeAsString('archive');
      // המחסן חייב לנוע יחד עם המניפסטים, אחרת הגיבויים מאבדים את ה-blobs.
      final legacyBlob = File(
        p.join(legacyBackups.path, 'store', 'objects', 'ab', 'abcd'),
      );
      await legacyBlob.parent.create(recursive: true);
      await legacyBlob.writeAsString('blob');

      final resolved = await AppPaths.getDefaultBackupPath();

      expect(resolved, p.join(roots.documents.path, 'אוצריא - גיבויים'));
      expect(
        await File(
          p.join(resolved, 'otzaria_backup_20250101_120000.zip'),
        ).readAsString(),
        'archive',
      );
      expect(
        await File(
          p.join(resolved, 'store', 'objects', 'ab', 'abcd'),
        ).readAsString(),
        'blob',
      );
      expect(await legacyBackups.exists(), isFalse);
    });

    test('כשל rename חוצה כוננים מעתיק דרך staging ומנקה את המקור', () async {
      final roots = await setUpRoots();
      final legacy = Directory(p.join(roots.dataRoot.path, 'backups'));
      final target = p.join(roots.documents.path, 'אוצריא - גיבויים');
      await legacy.create(recursive: true);
      await File(p.join(legacy.path, 'old.zip')).writeAsString('archive');

      final staleStaging = Directory('$target.migrating');
      await staleStaging.create(recursive: true);
      await File(p.join(staleStaging.path, 'partial')).writeAsString('partial');

      final resolved = await AppPaths.debugMigrateLegacyBackups(
        from: legacy.path,
        to: target,
        moveLegacyDirectory: (_, _) async {
          throw const FileSystemException('Cross-device link');
        },
      );

      expect(resolved, target);
      expect(await legacy.exists(), isFalse);
      expect(await staleStaging.exists(), isFalse);
      expect(await File(p.join(target, 'old.zip')).readAsString(), 'archive');
      expect(
        await File(
          p.join(target, '.otzaria-legacy-migration-complete'),
        ).exists(),
        isFalse,
      );
    });

    test('כשל בהעתקת fallback משאיר את המקור ומנקה staging חלקי', () async {
      final roots = await setUpRoots();
      final legacy = Directory(p.join(roots.dataRoot.path, 'backups'));
      final target = p.join(roots.documents.path, 'אוצריא - גיבויים');
      await legacy.create(recursive: true);
      final sourceFile = File(p.join(legacy.path, 'old.zip'));
      await sourceFile.writeAsString('archive');

      final resolved = await AppPaths.debugMigrateLegacyBackups(
        from: legacy.path,
        to: target,
        moveLegacyDirectory: (_, _) async {
          throw const FileSystemException('Cross-device link');
        },
        copyLegacyDirectory: (_, staging) async {
          await staging.create(recursive: true);
          await File(p.join(staging.path, 'partial')).writeAsString('partial');
          throw const FileSystemException('Disk full');
        },
      );

      expect(resolved, legacy.path);
      expect(await sourceFile.readAsString(), 'archive');
      expect(await Directory(target).exists(), isFalse);
      expect(await Directory('$target.migrating').exists(), isFalse);
    });

    test('כשל ניקוי אחרי פרסום היעד אינו מחזיר נתיב מקור חלקי', () async {
      final roots = await setUpRoots();
      final legacy = Directory(p.join(roots.dataRoot.path, 'backups'));
      final target = p.join(roots.documents.path, 'אוצריא - גיבויים');
      await legacy.create(recursive: true);
      await File(p.join(legacy.path, 'old.zip')).writeAsString('archive');

      final firstResolved = await AppPaths.debugMigrateLegacyBackups(
        from: legacy.path,
        to: target,
        moveLegacyDirectory: (_, _) async {
          throw const FileSystemException('Cross-device link');
        },
        deleteLegacyDirectory: (_) async {
          throw const FileSystemException('File is locked');
        },
      );

      expect(firstResolved, target);
      expect(await legacy.exists(), isTrue);
      expect(await File(p.join(target, 'old.zip')).readAsString(), 'archive');
      final marker = File(
        p.join(target, '.otzaria-legacy-migration-complete'),
      );
      expect(await marker.exists(), isTrue);

      // בהפעלה הבאה ה-marker מכריע שהיעד השלם הוא מקור האמת.
      final recovered = await AppPaths.debugMigrateLegacyBackups(
        from: legacy.path,
        to: target,
      );
      expect(recovered, target);
      expect(await legacy.exists(), isFalse);
      expect(await marker.exists(), isFalse);
    });

    test(
      'קישור סימבולי במקור מבטל את ההעברה ואינו נמחק',
      () async {
        final roots = await setUpRoots();
        final legacy = Directory(p.join(roots.dataRoot.path, 'backups'));
        final target = p.join(roots.documents.path, 'אוצריא - גיבויים');
        await legacy.create(recursive: true);
        final external = File(p.join(roots.dataRoot.path, 'external.zip'));
        await external.writeAsString('outside');
        final link = Link(p.join(legacy.path, 'linked.zip'));
        await link.create(external.path);

        final resolved = await AppPaths.debugMigrateLegacyBackups(
          from: legacy.path,
          to: target,
        );

        expect(resolved, legacy.path);
        expect(await link.exists(), isTrue);
        expect(await external.readAsString(), 'outside');
        expect(await Directory(target).exists(), isFalse);
      },
      skip: Platform.isWindows,
    );

    test('יעד שאינו ריק — נשארים בנתיב הישן ולא מזיזים דבר', () async {
      final roots = await setUpRoots();
      final legacyBackups = Directory(p.join(roots.dataRoot.path, 'backups'));
      await legacyBackups.create(recursive: true);
      await File(p.join(legacyBackups.path, 'old.zip')).writeAsString('old');

      final documentsBackups = Directory(
        p.join(roots.documents.path, 'אוצריא - גיבויים'),
      );
      await documentsBackups.create(recursive: true);
      await File(p.join(documentsBackups.path, 'new.zip')).writeAsString('new');

      // מיזוג שתי התיקיות אינו בתחום ההעברה; החזרת היעד הייתה מסתירה את
      // הגיבויים הישנים מהמסך.
      expect(await AppPaths.getDefaultBackupPath(), legacyBackups.path);
      expect(
        await File(p.join(legacyBackups.path, 'old.zip')).readAsString(),
        'old',
      );
      expect(
        await File(p.join(documentsBackups.path, 'new.zip')).readAsString(),
        'new',
      );
    });

    test('נתיב גיבוי מותאם אישית — ההעברה אינה רצה כלל', () async {
      // רגרסיה: העברת התיקייה הישנה כשהמשתמש בחר בה במפורש הייתה מרוקנת את
      // הנתיב ש-getBackupPath ממשיך להחזיר, וכל הגיבויים היו נעלמים מהמסך.
      final roots = await setUpRoots();
      final legacyBackups = Directory(p.join(roots.dataRoot.path, 'backups'));
      await legacyBackups.create(recursive: true);
      await File(p.join(legacyBackups.path, 'old.zip')).writeAsString('old');

      await Settings.setValue(
        SettingsRepository.keyBackupPath,
        legacyBackups.path,
      );

      expect(
        await AppPaths.getDefaultBackupPath(),
        p.join(roots.documents.path, 'אוצריא - גיבויים'),
      );
      expect(await AppPaths.getBackupPath(), legacyBackups.path);
      expect(
        await File(p.join(legacyBackups.path, 'old.zip')).readAsString(),
        'old',
      );
    });

    test('תיקייה ישנה ריקה לא מונעת מעבר למסמכי המשתמש', () async {
      final roots = await setUpRoots();
      await Directory(p.join(roots.dataRoot.path, 'backups')).create();

      expect(
        await AppPaths.getDefaultBackupPath(),
        p.join(roots.documents.path, 'אוצריא - גיבויים'),
      );
    });

    test('ללא תיקיית מסמכים — נפילה חזרה לתיקיית הנתונים', () async {
      final roots = await setUpRoots();
      AppPaths.debugOverrideDocumentsRootPath('');

      expect(
        await AppPaths.getDefaultBackupPath(),
        p.join(roots.dataRoot.path, 'backups'),
      );
    });

    test('מצב נייד — הגיבויים נשארים תחת תיקיית הנתונים', () async {
      final exeRoot = await Directory.systemTemp.createTemp('otzaria_exe_');
      final documents = await Directory.systemTemp.createTemp('otzaria_docs_');

      addTearDown(() async {
        if (await exeRoot.exists()) await exeRoot.delete(recursive: true);
        if (await documents.exists()) await documents.delete(recursive: true);
      });

      final exePath = p.join(exeRoot.path, 'otzaria.exe');
      await File(exePath).writeAsString('fake exe');
      await File(
        p.join(exeRoot.path, AppPaths.portableMarkerFileName),
      ).writeAsString('');

      AppPaths.debugOverrideResolvedExecutable(exePath);
      AppPaths.debugOverrideDocumentsRootPath(documents.path);

      expect(
        await AppPaths.getDefaultBackupPath(),
        p.join(exeRoot.path, 'otzaria_data', 'backups'),
      );
    });

    test('נתיב מותאם אישית בהגדרות גובר על ברירת המחדל', () async {
      final roots = await setUpRoots();
      final custom = p.join(roots.documents.path, 'custom_backups');
      await Settings.setValue(SettingsRepository.keyBackupPath, custom);

      expect(await AppPaths.getBackupPath(), custom);
    });
  });

  group('AppPaths index paths', () {
    test('getIndexPath מעדיף legacy index תחת data root אם הוא קיים', () async {
      final dataRoot = await Directory.systemTemp.createTemp('otzaria_data_');
      final libraryRoot = await Directory.systemTemp.createTemp(
        'otzaria_library_',
      );
      final legacyIndex = Directory(p.join(dataRoot.path, 'index'));
      await legacyIndex.create(recursive: true);

      addTearDown(() async {
        if (await dataRoot.exists()) {
          await dataRoot.delete(recursive: true);
        }
        if (await libraryRoot.exists()) {
          await libraryRoot.delete(recursive: true);
        }
      });

      AppPaths.debugOverrideDataRootPath(dataRoot.path);
      await Settings.setValue(
        SettingsRepository.keyLibraryPath,
        p.join(libraryRoot.path, 'books'),
      );

      expect(await AppPaths.getIndexPath(), legacyIndex.path);
    });

    test('getIndexPath מעדיף אינדקס מוכן הצמוד לספרייה', () async {
      final dataRoot = await Directory.systemTemp.createTemp('otzaria_data_');
      final libraryRoot = await Directory.systemTemp.createTemp(
        'otzaria_library_',
      );
      final legacyIndex = Directory(p.join(dataRoot.path, 'index'));
      final adjacentIndex = Directory(p.join(libraryRoot.path, 'index'));
      await legacyIndex.create(recursive: true);
      await adjacentIndex.create(recursive: true);
      await File(
        p.join(adjacentIndex.path, AppPaths.prebuiltIndexMarkerFileName),
      ).writeAsString('');

      addTearDown(() async {
        if (await dataRoot.exists()) {
          await dataRoot.delete(recursive: true);
        }
        if (await libraryRoot.exists()) {
          await libraryRoot.delete(recursive: true);
        }
      });

      AppPaths.debugOverrideDataRootPath(dataRoot.path);
      await Settings.setValue(
        SettingsRepository.keyLibraryPath,
        p.join(libraryRoot.path, 'books'),
      );

      expect(await AppPaths.getIndexPath(), adjacentIndex.path);
    });

    for (final folderName in ['', 'Otzaria', 'אוצריא', 'custom-books']) {
      test(
        'ספרייה עם folderName=$folderName משמרת index, model ו-import',
        () async {
          final fixture = await Directory.systemTemp.createTemp(
            'otzaria_nested_',
          );
          addTearDown(() => fixture.delete(recursive: true));
          final dataRoot = p.join(fixture.path, 'data');
          final libraryRoot = p.join(fixture.path, 'custom-root');
          final dbDirectory = folderName.isEmpty
              ? libraryRoot
              : p.join(libraryRoot, folderName);
          await Directory(dataRoot).create();
          await Directory(dbDirectory).create(recursive: true);
          await File(p.join(dbDirectory, 'seforim.db')).writeAsString('db');
          final index = Directory(p.join(fixture.path, 'index'));
          await index.create();
          await File(
            p.join(index.path, AppPaths.prebuiltIndexMarkerFileName),
          ).writeAsString('');
          AppPaths.debugOverrideDataRootPath(dataRoot);
          AppPaths.debugOverrideResolvedExecutable(
            p.join(fixture.path, 'app.exe'),
          );
          await Settings.setValue(
            SettingsRepository.keyLibraryPath,
            libraryRoot,
          );
          await Settings.setValue(
            SettingsRepository.keyLibraryFolderName,
            folderName,
          );

          expect(await AppPaths.getLibraryPath(), libraryRoot);
          expect(DatabaseConstants.getDatabaseDirectoryPath(), dbDirectory);
          expect(await AppPaths.getIndexPath(), index.path);
          final semantic = SemanticPaths(
            DatabaseConstants.getDatabaseDirectoryPath(),
          );
          expect(
            semantic.modelDirectory,
            p.join(dbDirectory, kSemanticModelFolderName),
          );
          expect(
            p.join(semantic.root, kSemanticImportFolderName),
            p.join(p.dirname(dbDirectory), 'semantic-import'),
          );
          expect(
            await File(
              p.join(index.path, AppPaths.prebuiltIndexMarkerFileName),
            ).exists(),
            isTrue,
          );
        },
      );
    }

    test('getDatabasesPath מעדיף נתיב שמור מפורש', () async {
      final dataRoot = await Directory.systemTemp.createTemp('otzaria_data_');
      final databasesRoot = await Directory.systemTemp.createTemp(
        'otzaria_databases_',
      );

      addTearDown(() async {
        if (await dataRoot.exists()) {
          await dataRoot.delete(recursive: true);
        }
        if (await databasesRoot.exists()) {
          await databasesRoot.delete(recursive: true);
        }
      });

      AppPaths.debugOverrideDataRootPath(dataRoot.path);
      await Settings.setValue(
        SettingsRepository.keyDatabasesPath,
        databasesRoot.path,
      );

      expect(await AppPaths.getDatabasesPath(), databasesRoot.path);
    });

    test(
      'getDatabasesPath מעדיף legacy databases תחת data root אם הוא קיים',
      () async {
        final dataRoot = await Directory.systemTemp.createTemp('otzaria_data_');
        final libraryRoot = await Directory.systemTemp.createTemp(
          'otzaria_library_',
        );
        final legacyDatabases = Directory(p.join(dataRoot.path, 'databases'));
        await legacyDatabases.create(recursive: true);

        addTearDown(() async {
          if (await dataRoot.exists()) {
            await dataRoot.delete(recursive: true);
          }
          if (await libraryRoot.exists()) {
            await libraryRoot.delete(recursive: true);
          }
        });

        AppPaths.debugOverrideDataRootPath(dataRoot.path);
        await Settings.setValue(
          SettingsRepository.keyLibraryPath,
          p.join(libraryRoot.path, 'books'),
        );

        expect(await AppPaths.getDatabasesPath(), legacyDatabases.path);
      },
    );

    test('getDatabasesPath ממקם התקנה חדשה ליד תיקיית הספרייה', () async {
      final dataRoot = await Directory.systemTemp.createTemp('otzaria_data_');
      final libraryRoot = await Directory.systemTemp.createTemp(
        'otzaria_library_',
      );

      addTearDown(() async {
        if (await dataRoot.exists()) {
          await dataRoot.delete(recursive: true);
        }
        if (await libraryRoot.exists()) {
          await libraryRoot.delete(recursive: true);
        }
      });

      AppPaths.debugOverrideDataRootPath(dataRoot.path);
      await Settings.setValue(
        SettingsRepository.keyLibraryPath,
        p.join(libraryRoot.path, 'books'),
      );

      expect(
        await AppPaths.getDatabasesPath(),
        p.join(libraryRoot.path, 'databases'),
      );
    });

    test('AppPaths bundled library — Linux mzhה bundle אם יש marker', () async {
      if (!Platform.isLinux) {
        return;
      }
      final dataRoot = await Directory.systemTemp.createTemp('otzaria_data_');
      final bundleRoot = await Directory.systemTemp.createTemp(
        'otzaria_bundle_',
      );

      addTearDown(() async {
        AppPaths.debugOverrideResolvedExecutable(null);
        if (await dataRoot.exists()) {
          await dataRoot.delete(recursive: true);
        }
        if (await bundleRoot.exists()) {
          await bundleRoot.delete(recursive: true);
        }
      });

      // מבנה Linux FULL bundle:
      //   bundle/app/otzaria
      //   bundle/אוצריא/seforim.db
      //   bundle/אוצריא/.otzaria_bundled_library
      final appDir = Directory(p.join(bundleRoot.path, 'app'));
      await appDir.create(recursive: true);
      final exePath = p.join(appDir.path, 'otzaria');
      await File(exePath).writeAsString('fake elf');

      final libDir = Directory(p.join(bundleRoot.path, 'אוצריא'));
      await libDir.create(recursive: true);
      await File(p.join(libDir.path, 'seforim.db')).writeAsString('db');
      await File(
        p.join(libDir.path, '.otzaria_bundled_library'),
      ).writeAsString('');

      AppPaths.debugOverrideDataRootPath(dataRoot.path);
      AppPaths.debugOverrideResolvedExecutable(exePath);

      expect(await AppPaths.getDefaultLibraryPath(), libDir.path);
    });

    test('AppPaths bundled library — Linux לא מזהה ללא קובץ marker', () async {
      if (!Platform.isLinux) {
        return;
      }
      final dataRoot = await Directory.systemTemp.createTemp('otzaria_data_');
      final bundleRoot = await Directory.systemTemp.createTemp(
        'otzaria_bundle_',
      );

      addTearDown(() async {
        AppPaths.debugOverrideResolvedExecutable(null);
        if (await dataRoot.exists()) {
          await dataRoot.delete(recursive: true);
        }
        if (await bundleRoot.exists()) {
          await bundleRoot.delete(recursive: true);
        }
      });

      final appDir = Directory(p.join(bundleRoot.path, 'app'));
      await appDir.create(recursive: true);
      final exePath = p.join(appDir.path, 'otzaria');
      await File(exePath).writeAsString('fake elf');

      final libDir = Directory(p.join(bundleRoot.path, 'אוצריא'));
      await libDir.create(recursive: true);
      await File(p.join(libDir.path, 'seforim.db')).writeAsString('db');
      // אין marker — לא אמור להיתפס כ-bundle.

      AppPaths.debugOverrideDataRootPath(dataRoot.path);
      AppPaths.debugOverrideResolvedExecutable(exePath);

      expect(
        await AppPaths.getDefaultLibraryPath(),
        p.join(dataRoot.path, 'books'),
      );
    });

    test('AppPaths bundled library — macOS מזהה bundle אם יש marker', () async {
      if (!Platform.isMacOS) {
        return;
      }
      final dataRoot = await Directory.systemTemp.createTemp('otzaria_data_');
      final bundleRoot = await Directory.systemTemp.createTemp(
        'otzaria_bundle_',
      );

      addTearDown(() async {
        AppPaths.debugOverrideResolvedExecutable(null);
        if (await dataRoot.exists()) {
          await dataRoot.delete(recursive: true);
        }
        if (await bundleRoot.exists()) {
          await bundleRoot.delete(recursive: true);
        }
      });

      // מבנה macOS FULL bundle:
      //   bundle/אוצריא.app/Contents/MacOS/אוצריא
      //   bundle/אוצריא/seforim.db
      //   bundle/אוצריא/.otzaria_bundled_library
      final macOsDir = Directory(
        p.join(bundleRoot.path, 'אוצריא.app', 'Contents', 'MacOS'),
      );
      await macOsDir.create(recursive: true);
      final exePath = p.join(macOsDir.path, 'אוצריא');
      await File(exePath).writeAsString('fake mach-o');

      final libDir = Directory(p.join(bundleRoot.path, 'אוצריא'));
      await libDir.create(recursive: true);
      await File(p.join(libDir.path, 'seforim.db')).writeAsString('db');
      await File(
        p.join(libDir.path, '.otzaria_bundled_library'),
      ).writeAsString('');

      AppPaths.debugOverrideDataRootPath(dataRoot.path);
      AppPaths.debugOverrideResolvedExecutable(exePath);

      expect(await AppPaths.getDefaultLibraryPath(), libDir.path);
    });

    test(
      'AppPaths bundled library — bundle מכבד בחירה ידנית תקפה של המשתמש',
      () async {
        if (!Platform.isLinux && !Platform.isMacOS) {
          return;
        }
        final dataRoot = await Directory.systemTemp.createTemp('otzaria_data_');
        final bundleRoot = await Directory.systemTemp.createTemp(
          'otzaria_bundle_',
        );
        // תיקייה ידנית של המשתמש: יש בה DB אמיתי אבל אין marker של FULL bundle.
        final userLibrary = await Directory.systemTemp.createTemp(
          'otzaria_userlib_',
        );

        addTearDown(() async {
          AppPaths.debugOverrideResolvedExecutable(null);
          if (await dataRoot.exists()) {
            await dataRoot.delete(recursive: true);
          }
          if (await bundleRoot.exists()) {
            await bundleRoot.delete(recursive: true);
          }
          if (await userLibrary.exists()) {
            await userLibrary.delete(recursive: true);
          }
        });

        // bundle תקף ליד ה-executable.
        String exePath;
        if (Platform.isLinux) {
          final appDir = Directory(p.join(bundleRoot.path, 'app'));
          await appDir.create(recursive: true);
          exePath = p.join(appDir.path, 'otzaria');
        } else {
          final macOsDir = Directory(
            p.join(bundleRoot.path, 'אוצריא.app', 'Contents', 'MacOS'),
          );
          await macOsDir.create(recursive: true);
          exePath = p.join(macOsDir.path, 'אוצריא');
        }
        await File(exePath).writeAsString('fake exe');

        final libDir = Directory(p.join(bundleRoot.path, 'אוצריא'));
        await libDir.create(recursive: true);
        await File(p.join(libDir.path, 'seforim.db')).writeAsString('db');
        await File(
          p.join(libDir.path, '.otzaria_bundled_library'),
        ).writeAsString('');

        // בחירה ידנית של המשתמש: תיקייה אחרת תקפה (יש בה DB, אין marker).
        await File(p.join(userLibrary.path, 'seforim.db')).writeAsString('db');

        AppPaths.debugOverrideDataRootPath(dataRoot.path);
        AppPaths.debugOverrideResolvedExecutable(exePath);
        await Settings.setValue(
          SettingsRepository.keyLibraryPath,
          userLibrary.path,
        );

        // הבחירה הידנית מנצחת — ה-bundle לא דורס אותה.
        expect(await AppPaths.getLibraryPath(), userLibrary.path);
        expect(
          Settings.getValue<String>(SettingsRepository.keyLibraryPath),
          userLibrary.path,
        );
      },
    );

    test(
      'AppPaths bundled library — bundle מכבד בחירה ידנית עם keyLibraryFolderName',
      () async {
        // תצורת משתמש חוקית: keyLibraryPath מצביע על תיקיית בסיס,
        // ו-keyLibraryFolderName מצביע על תת-תיקייה שמכילה את ה-DB.
        // ראה DatabaseConstants._buildDbPath.
        if (!Platform.isLinux && !Platform.isMacOS) {
          return;
        }
        final dataRoot = await Directory.systemTemp.createTemp('otzaria_data_');
        final bundleRoot = await Directory.systemTemp.createTemp(
          'otzaria_bundle_',
        );
        final userBase = await Directory.systemTemp.createTemp('otzaria_base_');

        addTearDown(() async {
          AppPaths.debugOverrideResolvedExecutable(null);
          if (await dataRoot.exists()) {
            await dataRoot.delete(recursive: true);
          }
          if (await bundleRoot.exists()) {
            await bundleRoot.delete(recursive: true);
          }
          if (await userBase.exists()) {
            await userBase.delete(recursive: true);
          }
        });

        // bundle תקף ליד ה-executable.
        String exePath;
        if (Platform.isLinux) {
          final appDir = Directory(p.join(bundleRoot.path, 'app'));
          await appDir.create(recursive: true);
          exePath = p.join(appDir.path, 'otzaria');
        } else {
          final macOsDir = Directory(
            p.join(bundleRoot.path, 'אוצריא.app', 'Contents', 'MacOS'),
          );
          await macOsDir.create(recursive: true);
          exePath = p.join(macOsDir.path, 'אוצריא');
        }
        await File(exePath).writeAsString('fake exe');

        final libDir = Directory(p.join(bundleRoot.path, 'אוצריא'));
        await libDir.create(recursive: true);
        await File(p.join(libDir.path, 'seforim.db')).writeAsString('db');
        await File(
          p.join(libDir.path, '.otzaria_bundled_library'),
        ).writeAsString('');

        // הבחירה הידנית: DB יושב בתת-תיקייה Otzaria תחת ה-base.
        final userDbDir = Directory(p.join(userBase.path, 'Otzaria'));
        await userDbDir.create(recursive: true);
        await File(p.join(userDbDir.path, 'seforim.db')).writeAsString('db');

        AppPaths.debugOverrideDataRootPath(dataRoot.path);
        AppPaths.debugOverrideResolvedExecutable(exePath);
        await Settings.setValue(
          SettingsRepository.keyLibraryPath,
          userBase.path,
        );
        await Settings.setValue(
          SettingsRepository.keyLibraryFolderName,
          'Otzaria',
        );

        // הבחירה הידנית עם תת-תיקייה חוקית מנצחת — ה-bundle לא דורס.
        expect(await AppPaths.getLibraryPath(), userBase.path);
        expect(
          Settings.getValue<String>(SettingsRepository.keyLibraryPath),
          userBase.path,
        );
        expect(
          Settings.getValue<String>(SettingsRepository.keyLibraryFolderName),
          'Otzaria',
        );
      },
    );

    test(
      'AppPaths bundled library — מאפס keyLibraryFolderName stale גם כש-keyLibraryPath כבר שווה ל-bundle',
      () async {
        // תרחיש: בריצה קודמת נשמר keyLibraryPath = bundle path, אבל
        // keyLibraryFolderName נשאר מערך ישן (למשל 'Otzaria') בעקבות migration
        // או baug. בלי איפוס מפורש, DatabaseConstants יחשב bundle/Otzaria/seforim.db
        // וייכשל. הקוד חייב לאפס את ה-folderName גם כש-currentPath == bundled.
        if (!Platform.isLinux && !Platform.isMacOS) {
          return;
        }
        final dataRoot = await Directory.systemTemp.createTemp('otzaria_data_');
        final bundleRoot = await Directory.systemTemp.createTemp(
          'otzaria_bundle_',
        );

        addTearDown(() async {
          AppPaths.debugOverrideResolvedExecutable(null);
          if (await dataRoot.exists()) {
            await dataRoot.delete(recursive: true);
          }
          if (await bundleRoot.exists()) {
            await bundleRoot.delete(recursive: true);
          }
        });

        String exePath;
        if (Platform.isLinux) {
          final appDir = Directory(p.join(bundleRoot.path, 'app'));
          await appDir.create(recursive: true);
          exePath = p.join(appDir.path, 'otzaria');
        } else {
          final macOsDir = Directory(
            p.join(bundleRoot.path, 'אוצריא.app', 'Contents', 'MacOS'),
          );
          await macOsDir.create(recursive: true);
          exePath = p.join(macOsDir.path, 'אוצריא');
        }
        await File(exePath).writeAsString('fake exe');

        final libDir = Directory(p.join(bundleRoot.path, 'אוצריא'));
        await libDir.create(recursive: true);
        await File(p.join(libDir.path, 'seforim.db')).writeAsString('db');
        await File(
          p.join(libDir.path, '.otzaria_bundled_library'),
        ).writeAsString('');

        AppPaths.debugOverrideDataRootPath(dataRoot.path);
        AppPaths.debugOverrideResolvedExecutable(exePath);
        // נתיב כבר שמור משווה ל-bundle, אבל folderName stale.
        await Settings.setValue(SettingsRepository.keyLibraryPath, libDir.path);
        await Settings.setValue(
          SettingsRepository.keyLibraryFolderName,
          'Otzaria',
        );

        expect(await AppPaths.getLibraryPath(), libDir.path);
        // ה-folderName אופס אוטומטית — קריאה ישירה ל-Settings תחזיר נתיב נכון.
        expect(
          Settings.getValue<String>(SettingsRepository.keyLibraryFolderName),
          '',
        );
      },
    );

    test(
      'AppPaths bundled library — bundle דורס keyLibraryPath שמור שאינו תקף (stale)',
      () async {
        if (!Platform.isLinux && !Platform.isMacOS) {
          return;
        }
        final dataRoot = await Directory.systemTemp.createTemp('otzaria_data_');
        final bundleRoot = await Directory.systemTemp.createTemp(
          'otzaria_bundle_',
        );
        final staleBundle = await Directory.systemTemp.createTemp(
          'otzaria_stalebundle_',
        );

        addTearDown(() async {
          AppPaths.debugOverrideResolvedExecutable(null);
          if (await dataRoot.exists()) {
            await dataRoot.delete(recursive: true);
          }
          if (await bundleRoot.exists()) {
            await bundleRoot.delete(recursive: true);
          }
          if (await staleBundle.exists()) {
            await staleBundle.delete(recursive: true);
          }
        });

        // הכן bundle תקף ליד ה-executable.
        String exePath;
        if (Platform.isLinux) {
          final appDir = Directory(p.join(bundleRoot.path, 'app'));
          await appDir.create(recursive: true);
          exePath = p.join(appDir.path, 'otzaria');
        } else {
          final macOsDir = Directory(
            p.join(bundleRoot.path, 'אוצריא.app', 'Contents', 'MacOS'),
          );
          await macOsDir.create(recursive: true);
          exePath = p.join(macOsDir.path, 'אוצריא');
        }
        await File(exePath).writeAsString('fake exe');

        final libDir = Directory(p.join(bundleRoot.path, 'אוצריא'));
        await libDir.create(recursive: true);
        await File(p.join(libDir.path, 'seforim.db')).writeAsString('db');
        await File(
          p.join(libDir.path, '.otzaria_bundled_library'),
        ).writeAsString('');

        AppPaths.debugOverrideDataRootPath(dataRoot.path);
        AppPaths.debugOverrideResolvedExecutable(exePath);
        // נתיב ישן שנשמר מ-bundle אחר — אמור להידרס לטובת ה-bundle הנוכחי.
        await Settings.setValue(
          SettingsRepository.keyLibraryPath,
          staleBundle.path,
        );
        await Settings.setValue(
          SettingsRepository.keyLibraryFolderName,
          'something-else',
        );

        expect(await AppPaths.getLibraryPath(), libDir.path);
        // ה-settings התעדכן כדי ש-DatabaseConstants.getDatabasePath יקבל
        // את הנתיב הנכון בקריאה ישירה.
        expect(
          Settings.getValue<String>(SettingsRepository.keyLibraryPath),
          libDir.path,
        );
        expect(
          Settings.getValue<String>(SettingsRepository.keyLibraryFolderName),
          '',
        );
      },
    );

    test(
      'AppPaths bundled library — keyLibraryPath שמור מנצח כש-executable אינו מ-bundle',
      () async {
        // כשאין marker ליד ה-executable (הפעלה רגילה, לא מ-FULL bundle),
        // הבחירה הידנית של המשתמש ב-settings מנצחת תמיד.
        final dataRoot = await Directory.systemTemp.createTemp('otzaria_data_');
        final userLibrary = await Directory.systemTemp.createTemp(
          'otzaria_userlib_',
        );
        final standaloneExeDir = await Directory.systemTemp.createTemp(
          'otzaria_standalone_',
        );

        addTearDown(() async {
          AppPaths.debugOverrideResolvedExecutable(null);
          if (await dataRoot.exists()) {
            await dataRoot.delete(recursive: true);
          }
          if (await userLibrary.exists()) {
            await userLibrary.delete(recursive: true);
          }
          if (await standaloneExeDir.exists()) {
            await standaloneExeDir.delete(recursive: true);
          }
        });

        // executable שרץ לבד, ללא תיקיית "אוצריא" ליד עם marker.
        final exePath = p.join(standaloneExeDir.path, 'otzaria');
        await File(exePath).writeAsString('fake exe');

        AppPaths.debugOverrideDataRootPath(dataRoot.path);
        AppPaths.debugOverrideResolvedExecutable(exePath);
        await Settings.setValue(
          SettingsRepository.keyLibraryPath,
          userLibrary.path,
        );

        expect(await AppPaths.getLibraryPath(), userLibrary.path);
      },
    );

    test(
      'AppPaths bundled library — Windows לא רץ גם אם marker קיים',
      () async {
        if (!Platform.isWindows) {
          return;
        }
        final dataRoot = await Directory.systemTemp.createTemp('otzaria_data_');
        final bundleRoot = await Directory.systemTemp.createTemp(
          'otzaria_bundle_',
        );

        addTearDown(() async {
          AppPaths.debugOverrideResolvedExecutable(null);
          if (await dataRoot.exists()) {
            await dataRoot.delete(recursive: true);
          }
          if (await bundleRoot.exists()) {
            await bundleRoot.delete(recursive: true);
          }
        });

        // מבנה bundle "אילו" היה Linux:
        final exePath = p.join(bundleRoot.path, 'app', 'otzaria.exe');
        await Directory(p.dirname(exePath)).create(recursive: true);
        await File(exePath).writeAsString('fake pe');

        final libDir = Directory(p.join(bundleRoot.path, 'אוצריא'));
        await libDir.create(recursive: true);
        await File(p.join(libDir.path, 'seforim.db')).writeAsString('db');
        await File(
          p.join(libDir.path, '.otzaria_bundled_library'),
        ).writeAsString('');

        AppPaths.debugOverrideDataRootPath(dataRoot.path);
        AppPaths.debugOverrideResolvedExecutable(exePath);

        // ב-Windows: ה-installer של FULL מטפל בנתיב — אין זיהוי מובנה,
        // והברירת מחדל היא תיקיית data root הסטנדרטית.
        expect(
          await AppPaths.getDefaultLibraryPath(),
          p.join(dataRoot.path, 'books'),
        );
      },
    );

    test(
      'מצב נייד — portable.marker ליד ה-EXE מפנה את dataRoot ליד ה-EXE',
      () async {
        final exeRoot = await Directory.systemTemp.createTemp('otzaria_exe_');

        addTearDown(() async {
          if (await exeRoot.exists()) {
            await exeRoot.delete(recursive: true);
          }
        });

        final exePath = p.join(exeRoot.path, 'otzaria.exe');
        await File(exePath).writeAsString('fake exe');
        await File(
          p.join(exeRoot.path, AppPaths.portableMarkerFileName),
        ).writeAsString('');

        AppPaths.debugOverrideResolvedExecutable(exePath);

        expect(AppPaths.isPortable, isTrue);
        expect(
          await AppPaths.getDataRootPath(),
          p.join(exeRoot.path, 'otzaria_data'),
        );
        expect(await AppPaths.detectInstallMode(), InstallMode.perUser);
      },
    );

    test('מצב נייד — ללא marker הזיהוי כבוי', () async {
      final exeRoot = await Directory.systemTemp.createTemp('otzaria_exe_');

      addTearDown(() async {
        if (await exeRoot.exists()) {
          await exeRoot.delete(recursive: true);
        }
      });

      final exePath = p.join(exeRoot.path, 'otzaria.exe');
      await File(exePath).writeAsString('fake exe');

      AppPaths.debugOverrideResolvedExecutable(exePath);

      expect(AppPaths.isPortable, isFalse);
    });

    test('מפתח המופע היחיד נפרד לכל עותק נייד ושם ה-EXE בעותק מותקן', () async {
      Future<String> exeIn({required bool portable}) async {
        final root = await Directory.systemTemp.createTemp('otzaria_exe_');
        addTearDown(() => root.delete(recursive: true));
        final exePath = p.join(root.path, 'otzaria.exe');
        await File(exePath).writeAsString('fake exe');
        if (portable) {
          await File(
            p.join(root.path, AppPaths.portableMarkerFileName),
          ).writeAsString('');
        }
        return exePath;
      }

      AppPaths.debugOverrideResolvedExecutable(await exeIn(portable: false));
      expect(AppPaths.singleInstanceKey(), 'otzaria');

      AppPaths.debugOverrideResolvedExecutable(await exeIn(portable: true));
      final first = AppPaths.singleInstanceKey();
      AppPaths.debugOverrideResolvedExecutable(await exeIn(portable: true));
      final second = AppPaths.singleInstanceKey();

      expect(first, startsWith('otzaria-'));
      expect(second, startsWith('otzaria-'));
      expect(first, isNot(second));
    });

    test('מצב נייד — marker גובר על system_install.marker', () async {
      if (!Platform.isWindows) {
        return;
      }
      final exeRoot = await Directory.systemTemp.createTemp('otzaria_exe_');

      addTearDown(() async {
        if (await exeRoot.exists()) {
          await exeRoot.delete(recursive: true);
        }
      });

      final exePath = p.join(exeRoot.path, 'otzaria.exe');
      await File(exePath).writeAsString('fake exe');
      await File(
        p.join(exeRoot.path, AppPaths.portableMarkerFileName),
      ).writeAsString('');
      await File(
        p.join(exeRoot.path, 'system_install.marker'),
      ).writeAsString('');

      AppPaths.debugOverrideResolvedExecutable(exePath);

      // detectInstallMode בודק את system_install.marker דרך
      // Platform.resolvedExecutable האמיתי, אבל מצב נייד חייב לנצח קודם.
      expect(await AppPaths.detectInstallMode(), InstallMode.perUser);
    });

    test('setAndroidLibraryRoot שומר את שורש הספרייה לבחירת המשתמש', () async {
      const sdRoot = '/storage/ABCD-1234/Android/data/pkg/files';
      await AppPaths.setAndroidLibraryRoot(sdRoot);

      expect(
        Settings.getValue<String>(SettingsRepository.keyAndroidLibraryRoot),
        sdRoot,
      );
    });

    test('setAndroidLibraryRoot עם null מנקה את המפתח לאחסון פנימי', () async {
      await AppPaths.setAndroidLibraryRoot('/some/sd/path');
      await AppPaths.setAndroidLibraryRoot(null);
      expect(
        Settings.getValue<String>(SettingsRepository.keyAndroidLibraryRoot),
        '',
      );
    });

    test(
      'getDefaultLibraryPath מתעלם מ-override של Android כשלא רצים על Android',
      () async {
        // ה-override תקף רק ב-Android; על מארח אחר הוא לא משנה את ברירת המחדל.
        if (Platform.isAndroid) return;
        final dataRoot = await Directory.systemTemp.createTemp('otzaria_data_');
        addTearDown(() async {
          if (await dataRoot.exists()) {
            await dataRoot.delete(recursive: true);
          }
        });

        AppPaths.debugOverrideDataRootPath(dataRoot.path);
        await AppPaths.setAndroidLibraryRoot('/storage/ABCD-1234/x');

        expect(
          await AppPaths.getDefaultLibraryPath(),
          p.join(dataRoot.path, 'books'),
        );
      },
    );

    test(
      'getStaleDefaultIndexPaths מחזיר נתיבים מנורמלים וללא הנתיב הפעיל',
      () async {
        final dataRoot = await Directory.systemTemp.createTemp('otzaria_data_');
        final libraryRoot = await Directory.systemTemp.createTemp(
          'otzaria_library_',
        );

        addTearDown(() async {
          if (await dataRoot.exists()) {
            await dataRoot.delete(recursive: true);
          }
          if (await libraryRoot.exists()) {
            await libraryRoot.delete(recursive: true);
          }
        });

        AppPaths.debugOverrideDataRootPath(dataRoot.path);
        await Settings.setValue(
          SettingsRepository.keyLibraryPath,
          p.join(libraryRoot.path, 'books'),
        );
        await Settings.setValue(
          SettingsRepository.keyIndexPath,
          p.join(dataRoot.path, 'nested', '..', 'index'),
        );

        final stalePaths = await AppPaths.getStaleDefaultIndexPaths();

        expect(
          stalePaths,
          isNot(contains(p.normalize(p.join(dataRoot.path, 'index')))),
        );
        expect(
          stalePaths,
          contains(p.normalize(p.join(libraryRoot.path, 'index'))),
        );
        expect(stalePaths, everyElement(isNot(contains('..'))));
        expect(
          stalePaths,
          everyElement(
            predicate<String>((path) {
              return path == p.normalize(path);
            }, 'normalized path'),
          ),
        );
        expect(
          stalePaths.toSet().length,
          stalePaths.length,
          reason: 'נתיבי stale צריכים להיות מנורמלים וללא כפילויות.',
        );
      },
    );
  });

  group('אינדקס בהתקנה מערכתית עם ספרייה מותאמת', () {
    late Directory root;
    late String sharedIndex;
    late String adjacentIndex;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('otzaria_system_index_');
      final systemRoot = p.join(root.path, 'ProgramData', 'otzaria');
      sharedIndex = p.join(systemRoot, 'index');
      adjacentIndex = p.join(root.path, 'custom', 'index');
      AppPaths.debugSystemWideLibraryRootPath = systemRoot;
      AppPaths.debugOverrideDataRootPath(p.join(root.path, 'user'));
      await Settings.setValue(SettingsRepository.keyIndexPath, '');
      await Settings.setValue(
        SettingsRepository.keyLibraryPath,
        p.join(root.path, 'custom', 'books'),
      );
      await Directory(adjacentIndex).create(recursive: true);
      await File(
        p.join(adjacentIndex, AppPaths.prebuiltIndexMarkerFileName),
      ).writeAsString('');
    });

    tearDown(() async {
      await root.delete(recursive: true);
    });

    Future<void> stageExistingSharedIndex() async {
      await Directory(sharedIndex).create(recursive: true);
      await File(p.join(sharedIndex, 'meta.json')).writeAsString('{}');
    }

    test('אינדקס מערכת קיים גובר על prebuilt צמוד ישן', () async {
      await stageExistingSharedIndex();
      expect(await AppPaths.getIndexPath(), sharedIndex);
    });

    test('התקנה חדשה בלי אינדקס מערכת משתמשת ב-prebuilt הצמוד', () async {
      expect(await AppPaths.getIndexPath(), adjacentIndex);
    });

    test('תיקיית מערכת ריקה מהמתקין אינה גוברת על prebuilt', () async {
      await Directory(sharedIndex).create(recursive: true);
      expect(await AppPaths.getIndexPath(), adjacentIndex);
    });

    test('ללא מסמן prebuilt נשמרת ברירת המחדל המערכתית', () async {
      await File(
        p.join(adjacentIndex, AppPaths.prebuiltIndexMarkerFileName),
      ).delete();
      expect(await AppPaths.getIndexPath(), sharedIndex);
    });

    test('נתיב אינדקס שמור גובר על שני האינדקסים', () async {
      await stageExistingSharedIndex();
      final savedIndex = p.join(root.path, 'selected', 'index');
      await Settings.setValue(SettingsRepository.keyIndexPath, savedIndex);
      expect(await AppPaths.getIndexPath(), savedIndex);
    });

    test('איפוס כולל גם את האינדקס הצמוד הישן ואינו מאמץ אותו מחדש', () async {
      await stageExistingSharedIndex();
      final paths = {
        await AppPaths.getIndexPath(),
        ...await AppPaths.getStaleDefaultIndexPaths(),
      };
      expect(paths, containsAll([sharedIndex, adjacentIndex]));
      for (final path in paths) {
        final dir = Directory(path);
        if (await dir.exists()) await dir.delete(recursive: true);
      }
      expect(await AppPaths.getIndexPath(), sharedIndex);
    });

    test('portable אינו מאמץ אינדקס מערכת קיים', () async {
      await stageExistingSharedIndex();
      final exe = File(p.join(root.path, 'app', 'otzaria.exe'));
      await exe.parent.create();
      await exe.writeAsString('');
      await File(
        p.join(exe.parent.path, AppPaths.portableMarkerFileName),
      ).writeAsString('');
      AppPaths.debugOverrideResolvedExecutable(exe.path);
      expect(await AppPaths.getIndexPath(), adjacentIndex);
    });
  });

  group('תיקיית האינדקס אינה מתחלפת כשהאינדקס של המנוע הקודם מוסר', () {
    late Directory root;
    late String adjacentIndex;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('otzaria_index_stays_');
      adjacentIndex = p.join(root.path, 'custom', 'index');
      AppPaths.debugOverrideDataRootPath(p.join(root.path, 'user'));
      await Settings.setValue(SettingsRepository.keyIndexPath, '');
      await Settings.setValue(
        SettingsRepository.keyLibraryPath,
        p.join(root.path, 'custom', 'books'),
      );
    });

    tearDown(() async => root.delete(recursive: true));

    Future<void> file(String dir, String name) =>
        File(p.join(dir, name)).create(recursive: true);

    /// אינדקס של המנוע הקודם, ולצידו זה שהפתיחה במנוע הנוכחי יוצרת.
    Future<void> upgradedIndex(String dir, {bool prebuilt = false}) async {
      await file(dir, 'meta.json');
      await file(dir, '.managed.json');
      await file(dir, p.join('library', 'meta.json'));
      if (prebuilt) await file(dir, AppPaths.prebuiltIndexMarkerFileName);
    }

    Future<void> expectStays(String dir) async {
      expect(await AppPaths.getIndexPath(), dir);
      await SeforimBackend.removeForeignIndex(dir);
      expect(File(p.join(dir, 'meta.json')).existsSync(), isFalse);
      expect(await AppPaths.getIndexPath(), dir);
    }

    test('התקנה מערכתית', () async {
      final system = p.join(root.path, 'ProgramData', 'otzaria');
      AppPaths.debugSystemWideLibraryRootPath = system;
      await file(adjacentIndex, AppPaths.prebuiltIndexMarkerFileName);
      await upgradedIndex(p.join(system, 'index'));
      await expectStays(p.join(system, 'index'));
    });

    test('התקנה מערכתית עם אינדקס מוכן ליד ספרייה מותאמת', () async {
      final system = p.join(root.path, 'ProgramData', 'otzaria');
      AppPaths.debugSystemWideLibraryRootPath = system;
      await Directory(p.join(system, 'index')).create(recursive: true);
      await upgradedIndex(adjacentIndex, prebuilt: true);
      await expectStays(adjacentIndex);
    });

    test('התקנה למשתמש עם אינדקס מוכן, ותיקיית אינדקס ישנה', () async {
      await Directory(
        p.join(root.path, 'user', 'index'),
      ).create(recursive: true);
      await upgradedIndex(adjacentIndex, prebuilt: true);
      await expectStays(adjacentIndex);
    });

    test('התקנה למשתמש עם תיקיית אינדקס ישנה בלבד', () async {
      await upgradedIndex(p.join(root.path, 'user', 'index'));
      await expectStays(p.join(root.path, 'user', 'index'));
    });
  });

  group('AppPaths זיהוי מצב התקנה — Windows', () {
    /// מכין תיקיית EXE זמנית ומכוון אליה את AppPaths.
    Future<Directory> stageExe({bool systemInstallMarker = false}) async {
      final exeRoot = await Directory.systemTemp.createTemp('otzaria_exe_');
      addTearDown(() async {
        if (await exeRoot.exists()) {
          await exeRoot.delete(recursive: true);
        }
      });

      final exePath = p.join(exeRoot.path, 'otzaria.exe');
      await File(exePath).writeAsString('fake pe');
      if (systemInstallMarker) {
        await File(
          p.join(exeRoot.path, 'system_install.marker'),
        ).writeAsString('[Install]\nMode=Admin\n');
      }
      AppPaths.debugOverrideResolvedExecutable(exePath);
      return exeRoot;
    }

    String programDataBooks() => p.join(
      Platform.environment['ProgramData'] ?? r'C:\ProgramData',
      'otzaria',
      'books',
    );

    Future<Directory> stageDataRoot() async {
      final dataRoot = await Directory.systemTemp.createTemp('otzaria_data_');
      addTearDown(() async {
        if (await dataRoot.exists()) {
          await dataRoot.delete(recursive: true);
        }
      });
      AppPaths.debugOverrideDataRootPath(dataRoot.path);
      return dataRoot;
    }

    test('system_install.marker ליד ה-EXE מזוהה כהתקנה מערכתית', () async {
      if (!Platform.isWindows) return;
      await stageExe(systemInstallMarker: true);

      expect(await AppPaths.detectInstallMode(), InstallMode.systemWide);
    });

    test('ללא marker ומחוץ ל-Program Files — התקנת משתמש', () async {
      if (!Platform.isWindows) return;
      await stageExe();

      expect(await AppPaths.detectInstallMode(), InstallMode.perUser);
    });

    test('התקנה מערכתית — ברירת המחדל של הספרייה ב-ProgramData', () async {
      if (!Platform.isWindows) return;
      await stageDataRoot();
      await stageExe(systemInstallMarker: true);

      expect(await AppPaths.getDefaultLibraryPath(), programDataBooks());
    });

    test('התקנת משתמש — ברירת המחדל של הספרייה תחת data root', () async {
      if (!Platform.isWindows) return;
      final dataRoot = await stageDataRoot();
      await stageExe();

      expect(
        await AppPaths.getDefaultLibraryPath(),
        p.join(dataRoot.path, 'books'),
      );
    });

    test('מחיקת המסמן מחזירה את ברירת המחדל ל-data root', () async {
      // המתקין מוחק את המסמן במעבר להתקנת משתמש; בלי המחיקה ברירת המחדל
      // נשארת ב-ProgramData בעוד הספרייה מחולצת ל-AppData.
      if (!Platform.isWindows) return;
      final dataRoot = await stageDataRoot();
      final exeRoot = await stageExe(systemInstallMarker: true);

      expect(await AppPaths.getDefaultLibraryPath(), programDataBooks());

      await File(p.join(exeRoot.path, 'system_install.marker')).delete();

      expect(await AppPaths.detectInstallMode(), InstallMode.perUser);
      expect(
        await AppPaths.getDefaultLibraryPath(),
        p.join(dataRoot.path, 'books'),
      );
    });

    test('מצב נייד מנצח את המסמן גם בברירת המחדל של הספרייה', () async {
      if (!Platform.isWindows) return;
      final exeRoot = await stageExe(systemInstallMarker: true);
      await File(
        p.join(exeRoot.path, AppPaths.portableMarkerFileName),
      ).writeAsString('');
      // הכתיבה נעשתה אחרי הכיוונון — מרעננים את זיהוי המצב הנייד.
      AppPaths.debugOverrideResolvedExecutable(
        p.join(exeRoot.path, 'otzaria.exe'),
      );
      AppPaths.debugOverrideDataRootPath(null);

      expect(await AppPaths.detectInstallMode(), InstallMode.perUser);
      expect(
        await AppPaths.getDefaultLibraryPath(),
        p.join(exeRoot.path, 'otzaria_data', 'books'),
      );
    });

    // מנגנון העדכון גוזר מהערך הזה את דגלי המתקין השקט — זיהוי לפי נתיב
    // בלבד פספס התקנות מנהל בנתיבי legacy ויצר התקנה כפולה (issue #886).
    test(
      'isWindowsSystemInstall — המסמן מזוהה גם מחוץ ל-Program Files',
      () async {
        if (!Platform.isWindows) return;
        await stageExe(systemInstallMarker: true);

        expect(AppPaths.isWindowsSystemInstall, isTrue);
      },
    );

    test(
      'isWindowsSystemInstall — ללא מסמן ומחוץ ל-Program Files: false',
      () async {
        if (!Platform.isWindows) return;
        await stageExe();

        expect(AppPaths.isWindowsSystemInstall, isFalse);
      },
    );

    test('isWindowsSystemInstall — מצב נייד גובר על המסמן', () async {
      if (!Platform.isWindows) return;
      final exeRoot = await stageExe(systemInstallMarker: true);
      await File(
        p.join(exeRoot.path, AppPaths.portableMarkerFileName),
      ).writeAsString('');
      // הכתיבה נעשתה אחרי הכיוונון — מרעננים את זיהוי המצב הנייד.
      AppPaths.debugOverrideResolvedExecutable(
        p.join(exeRoot.path, 'otzaria.exe'),
      );

      expect(AppPaths.isWindowsSystemInstall, isFalse);
    });
  });

  group('AppPaths.libraryRootOf', () {
    test('נתיב שמסתיים ב-books מחזיר את תיקיית האב', () {
      final root = p.join(Directory.systemTemp.path, 'otzaria_root');
      expect(AppPaths.libraryRootOf(p.join(root, 'books')), root);
    });

    test('הזיהוי אינו רגיש לאותיות גדולות', () {
      final root = p.join(Directory.systemTemp.path, 'otzaria_root');
      expect(AppPaths.libraryRootOf(p.join(root, 'BOOKS')), root);
    });

    test('נתיב שאינו books מחזיר את עצמו', () {
      final bundle = p.join(Directory.systemTemp.path, 'bundle', 'אוצריא');
      expect(AppPaths.libraryRootOf(bundle), bundle);
    });
  });

  group('אימוץ ספרייה שיושבת במיקום ברירת המחדל (issue #1436)', () {
    late Directory dataRoot;

    setUp(() async {
      dataRoot = await Directory.systemTemp.createTemp('otzaria_adopt_');
      addTearDown(() async {
        if (await dataRoot.exists()) await dataRoot.delete(recursive: true);
      });
      AppPaths.debugOverrideDataRootPath(dataRoot.path);
      // בלי הדריסה ה-executable של הרצת הבדיקות מוכרע לפי מיקומו בפועל.
      AppPaths.debugOverrideResolvedExecutable(
        p.join(dataRoot.path, 'otzaria.exe'),
      );
    });

    String defaultLibrary() => p.join(dataRoot.path, 'books');

    Future<void> placeLibraryAt(String libraryPath) async {
      await Directory(libraryPath).create(recursive: true);
      await File(p.join(libraryPath, 'seforim.db')).writeAsString('db');
    }

    test('הגדרה ריקה + ספרייה בברירת המחדל — הנתיב נשמר', () async {
      await placeLibraryAt(defaultLibrary());

      expect(await AppPaths.adoptLibraryAtDefaultPathIfNeeded(), isTrue);

      expect(
        Settings.getValue<String>(SettingsRepository.keyLibraryPath),
        defaultLibrary(),
      );
      expect(
        DatabaseConstants.getDatabasePath(),
        p.join(defaultLibrary(), 'seforim.db'),
      );
    });

    test('הגדרה ריקה ואין ספרייה בברירת המחדל — נשארת ריקה', () async {
      expect(await AppPaths.adoptLibraryAtDefaultPathIfNeeded(), isFalse);
      expect(
        Settings.getValue<String>(SettingsRepository.keyLibraryPath) ?? '',
        isEmpty,
      );
    });

    test('נתיב שמור תקף אינו מוחלף גם כשיש ספרייה בברירת המחדל', () async {
      final chosen = p.join(dataRoot.path, 'ספרייה שלי');
      await placeLibraryAt(chosen);
      await placeLibraryAt(defaultLibrary());
      await Settings.setValue(SettingsRepository.keyLibraryPath, chosen);

      expect(await AppPaths.adoptLibraryAtDefaultPathIfNeeded(), isFalse);
      expect(
        Settings.getValue<String>(SettingsRepository.keyLibraryPath),
        chosen,
      );
    });

    test('נתיב שמור ששבר מוחלף בברירת המחדל שיש בה ספרייה', () async {
      await Settings.setValue(
        SettingsRepository.keyLibraryPath,
        p.join(dataRoot.path, 'כונן שנותק'),
      );
      await placeLibraryAt(defaultLibrary());

      expect(await AppPaths.adoptLibraryAtDefaultPathIfNeeded(), isTrue);
      expect(
        Settings.getValue<String>(SettingsRepository.keyLibraryPath),
        defaultLibrary(),
      );
    });

    test('נתיב שמור ששבר נשאר כשאין ספרייה בברירת המחדל', () async {
      final broken = p.join(dataRoot.path, 'כונן שנותק');
      await Settings.setValue(SettingsRepository.keyLibraryPath, broken);

      expect(await AppPaths.adoptLibraryAtDefaultPathIfNeeded(), isFalse);
      expect(
        Settings.getValue<String>(SettingsRepository.keyLibraryPath),
        broken,
      );
    });

    test('נתיב שמור תקף עם folderName מיושן — ה-folderName מתוקן', () async {
      final chosen = p.join(dataRoot.path, 'ספרייה שלי');
      await placeLibraryAt(chosen);
      await Settings.setValue(SettingsRepository.keyLibraryPath, chosen);
      await Settings.setValue(
        SettingsRepository.keyLibraryFolderName,
        'Otzaria',
      );

      expect(await AppPaths.adoptLibraryAtDefaultPathIfNeeded(), isTrue);
      expect(
        Settings.getValue<String>(SettingsRepository.keyLibraryPath),
        chosen,
      );
      expect(
        DatabaseConstants.getDatabasePath(),
        p.join(chosen, 'seforim.db'),
      );
    });

    test('folderName שנשאר מהגדרה קודמת מתאפס לפי מיקום המסד', () async {
      await Settings.setValue(
        SettingsRepository.keyLibraryFolderName,
        'Otzaria',
      );
      await placeLibraryAt(defaultLibrary());

      expect(await AppPaths.adoptLibraryAtDefaultPathIfNeeded(), isTrue);
      expect(
        Settings.getValue<String>(SettingsRepository.keyLibraryFolderName),
        isEmpty,
      );
      expect(
        DatabaseConstants.getDatabasePath(),
        p.join(defaultLibrary(), 'seforim.db'),
      );
    });

    test('מסד בתת-תיקיית folderName מזוהה ומשמר את ההגדרה', () async {
      await Settings.setValue(
        SettingsRepository.keyLibraryFolderName,
        'Otzaria',
      );
      await placeLibraryAt(p.join(defaultLibrary(), 'Otzaria'));

      expect(await AppPaths.adoptLibraryAtDefaultPathIfNeeded(), isTrue);
      expect(
        Settings.getValue<String>(SettingsRepository.keyLibraryFolderName),
        'Otzaria',
      );
      expect(
        DatabaseConstants.getDatabasePath(),
        p.join(defaultLibrary(), 'Otzaria', 'seforim.db'),
      );
    });

    test(
      'עותק DB פנימי תקף מונע אימוץ ושומר את נתיב הספרייה החיצונית',
      () async {
        final externalLibrary = p.join(dataRoot.path, 'ספרייה חיצונית');
        final internalDb = p.join(dataRoot.path, 'פנימי', 'seforim.db');
        await Directory(p.dirname(internalDb)).create(recursive: true);
        await File(internalDb).writeAsString('db');
        await placeLibraryAt(defaultLibrary());
        await Settings.setValue(
          SettingsRepository.keyLibraryPath,
          externalLibrary,
        );
        await Settings.setValue(
          SettingsRepository.keyDbEffectivePath,
          internalDb,
        );

        expect(await AppPaths.adoptLibraryAtDefaultPathIfNeeded(), isFalse);
        expect(
          Settings.getValue<String>(SettingsRepository.keyLibraryPath),
          externalLibrary,
        );
        expect(
          Settings.getValue<String>(SettingsRepository.keyDbEffectivePath),
          internalDb,
        );
        expect(DatabaseConstants.getDatabasePath(), internalDb);
      },
    );

    test('עותק DB פנימי חסר מתנקה לפני אימוץ ספריית ברירת המחדל', () async {
      final missingInternalDb = p.join(dataRoot.path, 'פנימי', 'חסר.db');
      await placeLibraryAt(defaultLibrary());
      await Settings.setValue(
        SettingsRepository.keyLibraryPath,
        p.join(dataRoot.path, 'כונן שנותק'),
      );
      await Settings.setValue(
        SettingsRepository.keyDbEffectivePath,
        missingInternalDb,
      );

      expect(await AppPaths.adoptLibraryAtDefaultPathIfNeeded(), isTrue);
      expect(
        Settings.getValue<String>(SettingsRepository.keyLibraryPath),
        defaultLibrary(),
      );
      expect(
        Settings.getValue<String>(SettingsRepository.keyDbEffectivePath),
        isEmpty,
      );
      expect(
        DatabaseConstants.getDatabasePath(),
        p.join(defaultLibrary(), 'seforim.db'),
      );
    });

    test('עותק DB פנימי חסר מתנקה גם כשנתיב הספרייה השמור תקף', () async {
      final chosen = p.join(dataRoot.path, 'ספרייה שלי');
      await placeLibraryAt(chosen);
      await Settings.setValue(SettingsRepository.keyLibraryPath, chosen);
      await Settings.setValue(
        SettingsRepository.keyLibraryFolderName,
        'Otzaria',
      );
      await Settings.setValue(
        SettingsRepository.keyDbEffectivePath,
        p.join(dataRoot.path, 'פנימי', 'חסר.db'),
      );

      expect(await AppPaths.adoptLibraryAtDefaultPathIfNeeded(), isTrue);
      expect(
        Settings.getValue<String>(SettingsRepository.keyDbEffectivePath),
        isEmpty,
      );
      expect(
        Settings.getValue<String>(SettingsRepository.keyLibraryFolderName),
        isEmpty,
      );
      expect(
        DatabaseConstants.getDatabasePath(),
        p.join(chosen, 'seforim.db'),
      );
    });

    test('עותק DB פנימי חסר מתנקה גם בלי ספרייה לאימוץ', () async {
      final broken = p.join(dataRoot.path, 'כונן שנותק');
      await Settings.setValue(SettingsRepository.keyLibraryPath, broken);
      await Settings.setValue(
        SettingsRepository.keyDbEffectivePath,
        p.join(dataRoot.path, 'פנימי', 'חסר.db'),
      );

      expect(await AppPaths.adoptLibraryAtDefaultPathIfNeeded(), isTrue);
      expect(
        Settings.getValue<String>(SettingsRepository.keyLibraryPath),
        broken,
      );
      expect(
        Settings.getValue<String>(SettingsRepository.keyDbEffectivePath),
        isEmpty,
      );
    });
  });

  group('אנדרואיד: האינדקס נשאר באחסון הפנימי (issue #1126)', () {
    late Directory dataRoot;
    late Directory sdRoot;

    setUp(() async {
      dataRoot = await Directory.systemTemp.createTemp('otzaria_data_');
      sdRoot = await Directory.systemTemp.createTemp('otzaria_sd_');
      AppPaths.debugOverrideDataRootPath(dataRoot.path);
      AppPaths.debugIsAndroidOverride = true;
      await Settings.setValue(
        SettingsRepository.keyLibraryPath,
        p.join(sdRoot.path, 'books'),
      );
    });

    tearDown(() async {
      AppPaths.debugIsAndroidOverride = null;
      await Settings.setValue(SettingsRepository.keyIndexPath, '');
      for (final dir in [dataRoot, sdRoot]) {
        if (await dir.exists()) await dir.delete(recursive: true);
      }
    });

    test('ספרייה על כרטיס SD: ברירת המחדל של האינדקס פנימית', () async {
      expect(await AppPaths.getIndexPath(), p.join(dataRoot.path, 'index'));
    });

    test('נתיב אינדקס שמור על הכרטיס נדחה ומתנקה', () async {
      final sdIndex = p.join(sdRoot.path, 'index');
      await Settings.setValue(SettingsRepository.keyIndexPath, sdIndex);

      expect(await AppPaths.getIndexPath(), p.join(dataRoot.path, 'index'));
      expect(
        Settings.getValue<String>(SettingsRepository.keyIndexPath),
        isEmpty,
      );
    });

    test('נתיב אינדקס שמור תחת האחסון הפנימי נשמר', () async {
      final internal = p.join(dataRoot.path, 'my_index');
      await Settings.setValue(SettingsRepository.keyIndexPath, internal);

      expect(await AppPaths.getIndexPath(), internal);
    });

    test('שלא באנדרואיד: האינדקס ליד הספרייה כמו קודם', () async {
      AppPaths.debugIsAndroidOverride = false;

      expect(await AppPaths.getIndexPath(), p.join(sdRoot.path, 'index'));
    });
  });

  group('תיקיית מסדים מוגנת מכתיבה', () {
    late Directory dataRoot;
    late Directory libraryRoot;
    late Directory databases;

    setUp(() async {
      dataRoot = await Directory.systemTemp.createTemp('otzaria_ro_data_');
      libraryRoot = await Directory.systemTemp.createTemp('otzaria_ro_lib_');
      databases = Directory(p.join(libraryRoot.path, 'databases'));
      await databases.create(recursive: true);

      AppPaths.debugOverrideDataRootPath(dataRoot.path);
      await Settings.setValue(
        SettingsRepository.keyLibraryPath,
        p.join(libraryRoot.path, 'books'),
      );
    });

    tearDown(() async {
      // מחזירים הרשאות לפני המחיקה, אחרת התיקייה נשארת מאחור.
      await Process.run('chmod', ['-R', 'u+w', libraryRoot.path]);
      if (await dataRoot.exists()) await dataRoot.delete(recursive: true);
      if (await libraryRoot.exists()) await libraryRoot.delete(recursive: true);
    });

    test('תיקייה כתיבה — המסדים נשארים ליד הספרייה', () async {
      expect(
        await AppPaths.resolveNotesDbPath('personal_notes.db'),
        p.join(databases.path, 'personal_notes.db'),
      );
    });

    test('תיקייה מוגנת — המסדים נופלים לאחסון הפנימי עם הנתונים', () async {
      if (Platform.isWindows) return;
      final notes = File(p.join(databases.path, 'personal_notes.db'));
      await notes.writeAsString('notes-payload');
      final cache = File(p.join(databases.path, 'cache.db'));
      await cache.writeAsString('cache-payload');
      await Process.run('chmod', ['555', databases.path]);

      final internal = p.join(dataRoot.path, 'databases');
      expect(
        await AppPaths.resolveNotesDbPath('personal_notes.db'),
        p.join(internal, 'personal_notes.db'),
      );
      expect(
        await File(p.join(internal, 'personal_notes.db')).readAsString(),
        'notes-payload',
      );
      // cache.db הוא מטמון שנבנה מחדש — לא נגרר לאחסון הפנימי.
      expect(await File(p.join(internal, 'cache.db')).exists(), isFalse);
    });

    test('כל המסדים נופלים יחד לאותה תיקייה', () async {
      if (Platform.isWindows) return;
      await Process.run('chmod', ['555', databases.path]);

      final plugins = await AppPaths.resolvePluginsDbPath();
      final books = await AppPaths.resolveUserBooksDbPath();
      final cacheDb = await AppPaths.resolveCacheDbPath();

      expect(p.dirname(plugins), p.join(dataRoot.path, 'databases'));
      expect(p.dirname(books), p.dirname(plugins));
      expect(p.dirname(cacheDb), p.dirname(plugins));
    });
  });

  group('launchExecutable', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('launch_'));
    tearDown(() async => dir.delete(recursive: true));

    test('otzaria.bin מוחלף ב-launcher שלידו', () async {
      final bin = p.join(dir.path, 'otzaria.bin');
      await File(bin).writeAsString('');
      await File(p.join(dir.path, 'otzaria')).writeAsString('');
      AppPaths.debugOverrideResolvedExecutable(bin);

      expect(AppPaths.launchExecutable, p.join(dir.path, 'otzaria'));
    });

    test('בלי launcher נשאר קובץ ההרצה עצמו', () async {
      final bin = p.join(dir.path, 'otzaria.bin');
      await File(bin).writeAsString('');
      AppPaths.debugOverrideResolvedExecutable(bin);

      expect(AppPaths.launchExecutable, bin);
    });

    test('קובץ שאינו .bin לא משתנה', () {
      final exe = p.join(dir.path, 'otzaria.exe');
      AppPaths.debugOverrideResolvedExecutable(exe);

      expect(AppPaths.launchExecutable, exe);
    });
  });

  test(
    'נפילה מתיקיית מסדים שאינה כתיבה נרשמת ל-errors.txt (issue #4508)',
    () async {
      final dataRoot = await Directory.systemTemp.createTemp('otzaria_data_');
      addTearDown(() => dataRoot.delete(recursive: true));
      // קובץ במקום תיקייה: הנתיב המועדף אינו כתיב גם כשהבדיקה רצה כ-root.
      final blocker = File(p.join(dataRoot.path, 'blocker'))
        ..writeAsStringSync('');
      final preferred = p.join(blocker.path, 'databases');
      AppPaths.debugOverrideDataRootPath(dataRoot.path);
      await Settings.setValue(SettingsRepository.keyDatabasesPath, preferred);

      final path = await AppPaths.resolveNotesDbPath('personal_notes.db');
      await ErrorLogFile.flushPending(timeout: const Duration(seconds: 30));

      final internal = p.join(dataRoot.path, 'databases');
      expect(path, p.join(internal, 'personal_notes.db'));
      final log = ErrorLogFile.resolveFile().readAsStringSync();
      expect(log, contains(preferred));
      expect(log, contains(internal));
    },
  );
}
