import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/core/diagnostics/native_incident_context.dart';
import 'package:otzaria/core/foreground_work.dart';
import 'package:otzaria/core/download_network_policy.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/empty_library/bloc/empty_library_bloc.dart';
import 'package:otzaria/empty_library/bloc/empty_library_event.dart';
import 'package:otzaria/empty_library/bloc/empty_library_state.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/search/magic_dictionary_downloader.dart';
import 'package:otzaria/utils/file/disk_free_space.dart';
import 'package:otzaria/utils/file/zstd_stream_extractor.dart';
import 'package:path/path.dart' as path;
import 'package:seforim_library_updater/seforim_library_updater.dart';

import '../test_helpers/memory_cache_provider.dart';
import 'library_release_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const libraryUpdateBit = 1 << 29;

  // ההורדות והגיבוי נכתבים לשמות קבועים ב-temp, והניקוי מוחק כל
  // otzaria_db_backup שם: בלי בידוד, ריצה מקבילה דורסת או מוחקת אותם.
  final realTemp = Directory.systemTemp;
  late Directory isolatedTemp;
  setUp(() {
    isolatedTemp = realTemp.createTempSync('otzaria-elb-test-');
    IOOverrides.global = _IsolatedTempOverrides(isolatedTemp);
    EmptyLibraryBloc.tempRootOverride = isolatedTemp.path;
  });
  tearDown(() async {
    EmptyLibraryBloc.tempRootOverride = null;
    IOOverrides.global = null;
    try {
      await isolatedTemp.delete(recursive: true);
    } catch (_) {}
  });

  group('EmptyLibraryBloc', () {
    test(
      'הורדת ספרייה ראשונית במצב מנותק ממתינה ל־WiFi וניתנת לביטול',
      () async {
        await Settings.init(cacheProvider: MemoryCacheProvider());
        await SettingsRepository().updateOfflineMode(true);
        final previous = DownloadNetworkPolicy.instance;
        final network = StreamController<bool>.broadcast(sync: true);
        final policy = DownloadNetworkPolicy(
          isAndroid: true,
          wifiOnlyReader: () => true,
          wifiChanges: () => network.stream,
        );
        DownloadNetworkPolicy.instance = policy;
        addTearDown(() async {
          DownloadNetworkPolicy.instance = previous;
          await policy.dispose();
          await network.close();
        });
        final ready = policy.refresh();
        network.add(false);
        await ready;
        final target = await Directory.systemTemp.createTemp('wifi-library-');
        final inner = fakeLibraryReleaseClient(() => 'new db');
        var fileRequests = 0;
        final bloc = EmptyLibraryBloc(
          verifyDatabase: verifyFixtureDatabase,
          httpClient: MockClient((request) async {
            if (request.method == 'GET' &&
                (request.url.path.endsWith('.zst') ||
                    request.url.path.endsWith('.db'))) {
              fileRequests++;
            }
            final response = await inner.send(
              http.Request(request.method, request.url)
                ..headers.addAll(request.headers),
            );
            return http.Response.fromStream(response);
          }),
          defaultLibraryPathOverride: target.path,
          extractCompressedDatabase: copyAsExtracted,
          extractTarArchive: ignoreTarArchive,
        );
        addTearDown(bloc.close);
        final waiting = bloc.stream.firstWhere(
          (state) => state is EmptyLibraryDownloading && state.cancellable,
        );
        bloc.add(DownloadLibraryRequested());
        expect(
          (await waiting.timeout(
            const Duration(seconds: 5),
          ) as EmptyLibraryDownloading).message,
          CommonMessages.waitingForWifi,
        );
        expect(fileRequests, 0);
        expect(NativeIncidentContext.word & libraryUpdateBit, libraryUpdateBit);
        final cancelled = bloc.stream.firstWhere(
          (state) => state is EmptyLibraryError,
        );
        bloc.add(CancelLibraryImportRequested());
        await cancelled.timeout(const Duration(seconds: 2));
        expect(fileRequests, 0);
        expect(
          await File(path.join(target.path, 'seforim.db')).exists(),
          isFalse,
        );
        expect(SettingsRepository().readSettings()['isOfflineMode'], isTrue);
      },
    );

    group('מקום פנוי בהורדה ראשונית (#6443)', () {
      Future<EmptyLibraryState> download({
        Future<DiskSpaceInfo> Function(String dirPath)? diskSpaceProvider,
        Future<String?> Function(int?)? downloadSpaceChecker,
        LibraryDownloadExtractor extract = copyAsExtracted,
        required Directory target,
      }) async {
        await Settings.init(cacheProvider: MemoryCacheProvider());
        final bloc = EmptyLibraryBloc(
          verifyDatabase: verifyFixtureDatabase,
          httpClient: fakeLibraryReleaseClient(() => 'new db'),
          defaultLibraryPathOverride: target.path,
          diskSpaceProvider: diskSpaceProvider,
          downloadSpaceChecker: downloadSpaceChecker,
          extractCompressedDatabase: extract,
          extractTarArchive: ignoreTarArchive,
        );
        addTearDown(bloc.close);
        final done = bloc.stream.firstWhere(
          (state) =>
              state is EmptyLibraryError && state.errorMessage != null ||
              state is EmptyLibraryDirectorySelected,
        );
        bloc.add(DownloadLibraryRequested());
        return done.timeout(const Duration(seconds: 30));
      }

      test('אין די מקום בכונן → נחסם לפני ההורדה עם הודעה ברורה', () async {
        final target = await Directory.systemTemp.createTemp('no-space-');
        final state = await download(
          target: target,
          diskSpaceProvider: (_) async =>
              const DiskSpaceInfo(volumeId: 'C:\\', freeBytes: 1 << 20),
        );
        expect(state, isA<EmptyLibraryError>());
        expect(
          (state as EmptyLibraryError).errorMessage,
          startsWith('אין מספיק מקום פנוי.'),
        );
        expect(File(path.join(target.path, 'seforim.db')).existsSync(), false);
      });

      test('ספרייה בכונן אחר מ-temp מורדת לכונן שלה, גם כש-temp קטן', () async {
        final target = await Directory.systemTemp.createTemp('split-volume-');
        final archives = <String>[];
        final state = await download(
          target: target,
          diskSpaceProvider: (dirPath) async =>
              dirPath == Directory.systemTemp.path
              ? const DiskSpaceInfo(volumeId: 'C:\\', freeBytes: 1 << 20)
              : const DiskSpaceInfo(volumeId: 'D:\\', freeBytes: 1 << 40),
          extract:
              (
                archivePath,
                outputPath,
                onProgress, {
                required maxOutputBytes,
                isCancelled,
              }) {
                archives.add(archivePath);
                return copyAsExtracted(archivePath, outputPath, onProgress);
              },
        );
        expect(state, isA<EmptyLibraryDirectorySelected>());
        expect(archives, isNotEmpty);
        for (final archive in archives) {
          expect(path.dirname(archive), '${target.path}.download');
        }
        final cache = Directory('${target.path}.download');
        expect(
          await cache.list().any((entry) => !entry.path.endsWith('.lock')),
          isFalse,
        );
      });

      test('שומר קבצים שהיו בתיקיית ההורדה לפני ההתקנה', () async {
        final target = await Directory.systemTemp.createTemp('existing-cache-');
        final cache = await Directory('${target.path}.download').create();
        final personal = await File(
          path.join(cache.path, 'personal.txt'),
        ).writeAsString('personal data');

        final state = await download(
          target: target,
          diskSpaceProvider: (dirPath) async => DiskSpaceInfo(
            volumeId: dirPath == Directory.systemTemp.path ? 'system' : 'books',
            freeBytes: 1 << 40,
          ),
        );

        expect(state, isA<EmptyLibraryDirectorySelected>());
        expect(await personal.readAsString(), 'personal data');
      });

      test('ספרייה שהיא נקודת עגינה אינה משתמשת בכונן האב', () async {
        final target = await Directory.systemTemp.createTemp('mount-root-');
        final state = await download(
          target: target,
          diskSpaceProvider: (dirPath) async =>
              dirPath == target.path || path.isWithin(target.path, dirPath)
              ? const DiskSpaceInfo(volumeId: 'external', freeBytes: 1 << 40)
              : const DiskSpaceInfo(volumeId: 'system', freeBytes: 1 << 20),
          extract:
              (
                archivePath,
                outputPath,
                onProgress, {
                required maxOutputBytes,
                isCancelled,
              }) {
                expect(path.isWithin(target.path, archivePath), isTrue);
                return copyAsExtracted(archivePath, outputPath, onProgress);
              },
        );

        expect(state, isA<EmptyLibraryDirectorySelected>());
      });

      test('סגירה בזמן בדיקת הכרך אינה מתחילה הורדה', () async {
        await Settings.init(cacheProvider: MemoryCacheProvider());
        final target = await Directory.systemTemp.createTemp('close-probe-');
        final started = Completer<void>();
        final release = Completer<DiskSpaceInfo>();
        final eventFinished = Completer<void>();
        final network = <Uri>[];
        final bloc = EmptyLibraryBloc(
          defaultLibraryPathOverride: target.path,
          httpClient: MockClient((request) async {
            network.add(request.url);
            throw StateError('נשלחה בקשה לאחר סגירה');
          }),
          diskSpaceProvider: (_) {
            if (!started.isCompleted) started.complete();
            return release.future;
          },
          logError: (_, _, _) => eventFinished.complete(),
        );
        bloc.add(DownloadLibraryRequested());
        await started.future;
        final closed = bloc.close();
        release.complete(DiskSpaceInfo.unknown);
        await eventFinished.future.timeout(const Duration(seconds: 2));
        await closed;
        expect(network, isEmpty);
      });

      test('גיבוי שנקטע בין כרכים משאיר את הספרייה המקורית', () async {
        await Settings.init(cacheProvider: MemoryCacheProvider());
        final target = await Directory.systemTemp.createTemp('backup-full-');
        final original = await File(
          path.join(target.path, DatabaseConstants.databaseFileName),
        ).writeAsString('complete original');
        final io = IOOverrides.current!;
        Object? backupError;
        final state = await IOOverrides.runZoned(
          () async {
            final bloc = EmptyLibraryBloc(
              defaultLibraryPathOverride: target.path,
              httpClient: fakeLibraryReleaseClient(() => 'new db'),
              logError: (_, error, _) => backupError = error,
            );
            addTearDown(bloc.close);
            final result = bloc.stream.firstWhere(
              (s) => s is EmptyLibraryError,
            );
            bloc.add(
              UpdateLibraryRequested(
                targetPath: target.path,
                existingLibraryPath: target.path,
              ),
            );
            return result.timeout(const Duration(seconds: 5));
          },
          createFile: (filePath) => filePath == original.path
              ? _InterruptedBackupFile(original)
              : io.createFile(filePath),
        );

        expect(
          state.errorMessage,
          LibraryMessages.libraryDownloadDiskFull,
          reason: "$backupError",
        );
        expect(await original.readAsString(), 'complete original');
        expect(
          await Directory(EmptyLibraryBloc.dbBackupDirPath).exists(),
          isFalse,
        );
      });

      test('כשאי אפשר ליצור תיקייה ליד הספרייה, ההורדה נשארת ב-temp', () async {
        final target = await Directory.systemTemp.createTemp(
          'blocked-sibling-',
        );
        await File('${target.path}.download').writeAsString('not a folder');
        final archives = <String>[];
        final state = await download(
          target: target,
          diskSpaceProvider: (dirPath) async => DiskSpaceInfo(
            volumeId: dirPath == Directory.systemTemp.path ? 'C:\\' : 'D:\\',
            freeBytes: 1 << 40,
          ),
          extract:
              (
                archivePath,
                outputPath,
                onProgress, {
                required maxOutputBytes,
                isCancelled,
              }) {
                archives.add(archivePath);
                return copyAsExtracted(archivePath, outputPath, onProgress);
              },
        );
        expect(state, isA<EmptyLibraryDirectorySelected>());
        expect(archives, isNotEmpty);
        for (final archive in archives) {
          expect(path.dirname(archive), Directory.systemTemp.path);
        }
      });

      test('יצירת ה-bloc אינה בודקת מקום פנוי בכונן', () async {
        await Settings.init(cacheProvider: MemoryCacheProvider());
        var probes = 0;
        final bloc = EmptyLibraryBloc(
          diskSpaceProvider: (_) async {
            probes++;
            return DiskSpaceInfo.unknown;
          },
        );
        addTearDown(bloc.close);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(probes, 0);
      });

      test('מקום פנוי לא ידוע אינו חוסם את ההורדה', () async {
        final target = await Directory.systemTemp.createTemp('unknown-space-');
        final state = await download(
          target: target,
          diskSpaceProvider: (_) async => DiskSpaceInfo.unknown,
        );
        expect(state, isA<EmptyLibraryDirectorySelected>());
      });

      test(
        'הכונן התמלא בחיבור/חילוץ → הודעת חוסר מקום ולא שגיאה גולמית',
        () async {
          final target = await Directory.systemTemp.createTemp('disk-full-');
          final state = await download(
            target: target,
            downloadSpaceChecker: (_) async => null,
            extract:
                (
                  archivePath,
                  outputPath,
                  onProgress, {
                  required maxOutputBytes,
                  isCancelled,
                }) async => throw FileSystemException(
                  'writeFrom failed',
                  outputPath,
                  OSError(
                    'There is not enough space on the disk',
                    Platform.isWindows ? 112 : 28,
                  ),
                ),
          );
          expect(
            (state as EmptyLibraryError).errorMessage,
            LibraryMessages.libraryDownloadDiskFull,
          );
        },
      );
    });

    for (final backupState in ['none', 'orphaned', 'committed']) {
      test(
        'redownload preserves existing Talmud content (backup: $backupState)',
        () async {
          await Settings.init(cacheProvider: MemoryCacheProvider());
          final target = await Directory.systemTemp.createTemp(
            'talmud-preserve-',
          );
          await File(
            path.join(target.path, 'seforim.db'),
          ).writeAsString('old db');
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryPath,
            target.path,
          );
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryFolderName,
            '',
          );
          await Settings.setValue<String>(
            SettingsRepository.keyDbEffectivePath,
            '',
          );
          final talmud = path.join(
            target.path,
            DatabaseConstants.talmudBavliFolderName,
          );
          for (final name in [
            'הערות.pdf',
            'תוספות/שלי.pdf',
            'תוספות/משותף.pdf',
          ]) {
            final file = File(path.join(talmud, name));
            await file.parent.create(recursive: true);
            await file.writeAsString('user content');
          }
          if (backupState == 'orphaned') {
            await Directory(talmud).rename('$talmud.replaced');
          } else if (backupState == 'committed') {
            final backup = Directory('$talmud.replaced');
            await backup.create();
            await File(
              path.join(backup.path, 'הערות.pdf'),
            ).writeAsString('user content');
            await File(
              path.join(backup.path, 'משותף.pdf'),
            ).writeAsString('old release');
          }
          var tarExtractions = 0;
          final requestedUrls = <String>[];
          final inner = fakeLibraryReleaseClient(() => 'new db');
          final bloc = EmptyLibraryBloc(
            verifyDatabase: verifyFixtureDatabase,
            httpClient: MockClient((request) async {
              requestedUrls.add(request.url.toString());
              return http.Response.fromStream(
                await inner.send(
                  http.Request(request.method, request.url)
                    ..headers.addAll(request.headers),
                ),
              );
            }),
            defaultLibraryPathOverride: target.path,
            extractCompressedDatabase: copyAsExtracted,
            extractTarArchive:
                (_, output, _, {required maxOutputBytes, isCancelled}) async {
                  tarExtractions++;
                  final replacement = File(
                    path.join(
                      output,
                      DatabaseConstants.talmudBavliFolderName,
                      'תוספות',
                      'משותף.pdf',
                    ),
                  );
                  await replacement.parent.create(recursive: true);
                  await replacement.writeAsString('release content');
                },
          );
          addTearDown(bloc.close);
          final finished = bloc.stream
              .where(
                (s) =>
                    s is EmptyLibraryDirectorySelected ||
                    s is EmptyLibraryError,
              )
              .first;
          bloc.add(DownloadLibraryRequested());
          expect(
            await finished.timeout(const Duration(seconds: 10)),
            isA<EmptyLibraryDirectorySelected>(),
          );
          expect(
            await File(path.join(target.path, 'seforim.db')).readAsString(),
            'new db',
          );
          expect(
            await File(path.join(talmud, 'הערות.pdf')).readAsString(),
            'user content',
          );
          expect(
            await File(path.join(talmud, 'תוספות', 'שלי.pdf')).readAsString(),
            'user content',
          );
          expect(
            await File(path.join(talmud, 'תוספות', 'משותף.pdf')).readAsString(),
            'user content',
          );
          expect(tarExtractions, 0);
          expect(
            requestedUrls.where((url) => url.contains('talmud_bavli')),
            isEmpty,
          );
          expect(await Directory('$talmud.replaced').exists(), isFalse);
        },
      );
    }

    for (final missingDb in [false, true]) {
      test(
        'PDF conflict keeps both entries and the ${missingDb ? 'restored' : 'active'} DB',
        () async {
          final target = await Directory.systemTemp.createTemp(
            'legacy-pdf-conflict-',
          );
          final db = File(path.join(target.path, 'seforim.db'));
          final originalDb = missingDb
              ? File(path.join(EmptyLibraryBloc.dbBackupDirPath, 'seforim.db'))
              : db;
          await originalDb.parent.create(recursive: true);
          await originalDb.writeAsString('original db');
          final talmud = path.join(
            target.path,
            DatabaseConstants.talmudBavliFolderName,
          );
          await Directory(talmud).create();
          final active = await File(path.join(talmud, 'notes'))
              .writeAsString('active file');
          final backedUp = File(
            path.join('$talmud.replaced', 'notes', 'personal.pdf'),
          );
          await backedUp.parent.create(recursive: true);
          await backedUp.writeAsString('personal backup');
          await EmptyLibraryBloc.recoverOrphanedDbBackup(
            target.path,
            onlyIfDbMissing: missingDb,
          );
          expect(await backedUp.readAsString(), 'personal backup');
          expect(await active.readAsString(), 'active file');
          expect(await db.readAsString(), 'original db');
        },
      );
    }

    for (final download in [false, true]) {
      test(
        'PDF backup conflict leaves both trees intact during ${download ? 'download' : 'import'}',
        () async {
          await Settings.init(cacheProvider: MemoryCacheProvider());
          final target = await Directory.systemTemp.createTemp('pdf-conflict-');
          addTearDown(() => target.delete(recursive: true));
          final db = File(path.join(target.path, 'seforim.db'));
          await db.writeAsString('old db');
          final name = DatabaseConstants.talmudBavliFolderName;
          final active = Directory(path.join(target.path, name));
          final backup = Directory('${active.path}.replaced');
          await active.create();
          await backup.create();
          final activeNotes = File(path.join(active.path, 'notes'));
          await activeNotes.writeAsString('active');
          final backupNotes = File(
            path.join(backup.path, download ? 'notes' : 'notes/personal.pdf'),
          );
          await backupNotes.parent.create(recursive: true);
          await backupNotes.writeAsString('backup');
          final backupOnly = File(path.join(backup.path, 'backup-only.pdf'));
          await backupOnly.writeAsString('preserve in backup');

          if (download) {
            var extractedTalmud = false;
            final bloc = EmptyLibraryBloc(
              verifyDatabase: verifyFixtureDatabase,
              httpClient: fakeLibraryReleaseClient(() => 'new db'),
              defaultLibraryPathOverride: target.path,
              extractCompressedDatabase: copyAsExtracted,
              extractTarArchive:
                  (_, _, _, {required maxOutputBytes, isCancelled}) async {
                    extractedTalmud = true;
                  },
            );
            addTearDown(bloc.close);
            final finished = bloc.stream
                .where(
                  (s) =>
                      s is EmptyLibraryDirectorySelected ||
                      s is EmptyLibraryError,
                )
                .first;
            bloc.add(DownloadLibraryRequested());
            expect(
              await finished.timeout(const Duration(seconds: 10)),
              isA<EmptyLibraryDirectorySelected>(),
            );
            expect(extractedTalmud, isFalse);
          } else {
            final staging = await target.createTemp('staging-');
            await File(path.join(staging.path, 'seforim.db'))
                .writeAsString('new db');
            final imported = File(path.join(staging.path, name, 'notes'));
            await imported.parent.create(recursive: true);
            await imported.writeAsString('imported');
            expect(
              await EmptyLibraryBloc.promoteStagedImport(
                staging.path,
                target.path,
              ),
              isFalse,
            );
          }
          expect(await db.readAsString(), 'new db');
          expect(await activeNotes.readAsString(), 'active');
          expect(await backupNotes.readAsString(), 'backup');
          expect(await backupOnly.readAsString(), 'preserve in backup');
          expect(
            await File(path.join(active.path, 'backup-only.pdf')).exists(),
            isFalse,
          );
        },
      );
    }

    test(
      'redownload leaves oversized existing PDF untouched without extracting it',
      () async {
        await Settings.init(cacheProvider: MemoryCacheProvider());
        final target = await Directory.systemTemp.createTemp('talmud-limit-');
        final db = File(path.join(target.path, 'seforim.db'));
        await db.writeAsString('old db');
        final talmud = path.join(
          target.path,
          DatabaseConstants.talmudBavliFolderName,
        );
        final userFile = File(path.join(talmud, 'הערות.pdf'));
        await userFile.parent.create();
        await userFile.writeAsBytes(List.filled(128, 7));
        var tarExtractions = 0;
        final bloc = EmptyLibraryBloc(
          verifyDatabase: verifyFixtureDatabase,
          httpClient: fakeLibraryReleaseClient(() => 'new db'),
          defaultLibraryPathOverride: target.path,
          extractCompressedDatabase: copyAsExtracted,
          extractTarArchive:
              (_, _, _, {required maxOutputBytes, isCancelled}) async {
                tarExtractions++;
              },
          maxExtractedBytes: 64,
        );
        addTearDown(bloc.close);
        final finished = bloc.stream
            .where(
              (s) =>
                  s is EmptyLibraryDirectorySelected || s is EmptyLibraryError,
            )
            .first;
        bloc.add(DownloadLibraryRequested());
        expect(
          await finished.timeout(const Duration(seconds: 10)),
          isA<EmptyLibraryDirectorySelected>(),
        );
        expect(await userFile.readAsBytes(), List.filled(128, 7));
        expect(await db.readAsString(), 'new db');
        expect(tarExtractions, 0);
        expect(await Directory('$talmud.replaced').exists(), isFalse);
        expect(
          await target.list().any(
            (e) => path.basename(e.path).startsWith('.talmud-extract-'),
          ),
          isFalse,
        );
      },
    );

    test('UseLibraryInPlaceRequested שומר את הנתיב בלי להעתיק דבר', () async {
      DbReadWorker.corruptDatabaseDetected.value = true;
      addTearDown(() => DbReadWorker.corruptDatabaseDetected.value = false);
      final libDir = await Directory.systemTemp.createTemp('otzaria-inplace-');
      addTearDown(() async {
        if (await libDir.exists()) await libDir.delete(recursive: true);
      });

      final dbName = DatabaseConstants.databaseFileName;
      await File(path.join(libDir.path, dbName)).writeAsString('existing-db');

      await Settings.init(cacheProvider: MemoryCacheProvider());

      final bloc = EmptyLibraryBloc();
      addTearDown(bloc.close);

      final selectedFuture = bloc.stream
          .where((s) => s is EmptyLibraryDirectorySelected)
          .cast<EmptyLibraryDirectorySelected>()
          .first;

      bloc.add(UseLibraryInPlaceRequested(libDir.path));

      final selected = await selectedFuture.timeout(const Duration(seconds: 5));

      expect(selected.selectedPath, libDir.path);
      expect(DbReadWorker.corruptDatabaseDetected.value, isTrue);
      expect(
        Settings.getValue<String>(SettingsRepository.keyLibraryPath),
        libDir.path,
      );
      // התיקייה נשארה כפי שהייתה — אין תת-תיקיית "books" ואין עותק נוסף.
      expect(libDir.listSync().map((e) => path.basename(e.path)), [dbName]);
    });

    test('UseLibraryInPlaceRequested נכשל כשאין seforim.db בתיקייה', () async {
      final emptyDir = await Directory.systemTemp.createTemp(
        'otzaria-inplace-empty-',
      );
      addTearDown(() async {
        if (await emptyDir.exists()) await emptyDir.delete(recursive: true);
      });

      await Settings.init(cacheProvider: MemoryCacheProvider());

      final bloc = EmptyLibraryBloc();
      addTearDown(bloc.close);

      final errorFuture = bloc.stream
          .where((s) => s is EmptyLibraryError && s.errorMessage != null)
          .cast<EmptyLibraryError>()
          .first;

      bloc.add(UseLibraryInPlaceRequested(emptyDir.path));

      final error = await errorFuture.timeout(const Duration(seconds: 5));
      expect(error.errorMessage, contains(DatabaseConstants.databaseFileName));
    });

    test('parseLatestDatabaseAsset מחזיר את asset של seforim.db.zst', () {
      final asset = EmptyLibraryBloc.parseLatestDatabaseAsset({
        'assets': [
          {
            'name': '1-2.DIFF.zst',
            'browser_download_url': 'https://example.com/1-2.DIFF.zst',
          },
          {
            'name': 'seforim.db.zst',
            'browser_download_url': 'https://example.com/seforim.db.zst',
          },
        ],
      });

      expect(asset, isNotNull);
      expect(asset!.assetName, 'seforim.db.zst');
      expect(asset.downloadUrl, 'https://example.com/seforim.db.zst');
    });

    test(
      'parseLatestDatabaseAsset מזהה DB מפוצל; קובץ יחיד גובר באותה סכמה',
      () {
        final split = EmptyLibraryBloc.parseLatestDatabaseAsset({
          'assets': [
            {
              'name': 'seforim-schema6.db.zst.manifest.json',
              'browser_download_url': 'https://example.com/s6.manifest',
            },
            {
              'name': 'seforim-schema6.db.zst.part-000',
              'browser_download_url': 'https://example.com/s6.part-000',
            },
            {
              'name': 'seforim.db.zst',
              'browser_download_url': 'https://example.com/legacy',
            },
          ],
        });
        expect(split!.assetName, 'seforim-schema6.db.zst');
        expect(split.isSplitManifest, isTrue);
        expect(split.downloadUrl, 'https://example.com/s6.manifest');

        final single = EmptyLibraryBloc.parseLatestDatabaseAsset({
          'assets': [
            {
              'name': 'seforim-schema6.db.zst.manifest.json',
              'browser_download_url': 'https://example.com/s6.manifest',
            },
            {
              'name': 'seforim-schema6.db.zst',
              'browser_download_url': 'https://example.com/s6',
            },
          ],
        });
        expect(single!.isSplitManifest, isFalse);
        expect(single.downloadUrl, 'https://example.com/s6');
      },
    );

    test(
      'parseLatestDatabaseAsset מעדיף ארכיון בסכמה נתמכת ומדלג על חדשה ממנה',
      () {
        final asset = EmptyLibraryBloc.parseLatestDatabaseAsset({
          'assets': [
            {
              'name': 'seforim-schema99.db.zst',
              'browser_download_url': 'https://example.com/s99',
            },
            {
              'name': 'seforim.db.zst',
              'browser_download_url': 'https://example.com/legacy',
            },
            {
              'name': 'seforim-schema6.db.zst',
              'browser_download_url': 'https://example.com/s6',
            },
          ],
        });

        expect(asset!.assetName, 'seforim-schema6.db.zst');
        expect(asset.downloadUrl, 'https://example.com/s6');
        expect(
          EmptyLibraryBloc.parseLatestDatabaseAsset({
            'assets': [
              {
                'name': 'seforim-schema99.db.zst',
                'browser_download_url': 'https://example.com/s99',
              },
            ],
          }),
          isNull,
        );
      },
    );

    for (final splitManifest in [false, true]) {
      final source = splitManifest ? 'מניפסט הפיצול' : 'פרטי הגרסה';
      test('תשובת HTML במקום $source מציגה אפשרויות המשך', () async {
        await Settings.init(cacheProvider: MemoryCacheProvider());
        const manifestUrl = 'https://example.com/seforim.db.zst.manifest.json';
        final urls = <Uri>[];
        final bloc = EmptyLibraryBloc(
          defaultLibraryPathOverride: isolatedTemp.path,
          httpClient: MockClient((request) async {
            urls.add(request.url);
            if (splitManifest && request.url.host == 'api.github.com') {
              return http.Response(
                jsonEncode({
                  'tag_name': 'v31',
                  'assets': [
                    {
                      'name': 'seforim.db.zst.manifest.json',
                      'browser_download_url': manifestUrl,
                    },
                  ],
                }),
                200,
              );
            }
            return http.Response('<html>login', 200);
          }),
        );
        addTearDown(bloc.close);
        final error = bloc.stream
            .where((s) => s is EmptyLibraryError)
            .cast<EmptyLibraryError>()
            .first;
        bloc.add(DownloadLibraryRequested());
        expect(
          (await error.timeout(const Duration(seconds: 5))).errorMessage,
          LibraryMessages.invalidLibraryReleaseResponse,
        );
        expect(urls.map((uri) => uri.host), [
          'api.github.com',
          if (splitManifest) 'example.com',
        ]);
      });
    }

    test('קריאת release API נקטעת ב-connect timeout', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'otzaria-release-timeout-',
      );
      addTearDown(() => tempDir.delete(recursive: true));
      await Settings.init(cacheProvider: MemoryCacheProvider());
      final client = MockClient((request) async {
        await Future<void>.delayed(const Duration(seconds: 1));
        return http.Response('late', 200);
      });
      final bloc = EmptyLibraryBloc(
        verifyDatabase: verifyFixtureDatabase,
        httpClient: client,
        defaultLibraryPathOverride: tempDir.path,
        downloadConnectTimeout: const Duration(milliseconds: 20),
        extractCompressedDatabase: (
          a,
          o,
          p, {
          required maxOutputBytes,
          isCancelled,
        }) async {},
        extractTarArchive: (
          a,
          o,
          p, {
          required maxOutputBytes,
          isCancelled,
        }) async {},
      );
      addTearDown(bloc.close);

      final error = bloc.stream
          .where((state) => state is EmptyLibraryError)
          .cast<EmptyLibraryError>()
          .first;
      bloc.add(DownloadLibraryRequested());
      final state = await error.timeout(const Duration(seconds: 1));

      expect(state.errorMessage, LibraryMessages.libraryDownloadFailed);
    });

    test('releaseTagFromUrl מחלץ תג מנתיב redirect של GitHub', () {
      expect(
        EmptyLibraryBloc.releaseTagFromUrl(
          '/Otzaria/SeforimMagicIndexer/releases/download/v0.3.0/lexical.db',
        ),
        'v0.3.0',
      );
      // הנתיב לפני ה-redirect (latest) והנתיב הסופי ב-CDN — ללא תג.
      expect(
        EmptyLibraryBloc.releaseTagFromUrl(
          '/Otzaria/SeforimMagicIndexer/releases/latest/download/lexical.db',
        ),
        isNull,
      );
      expect(
        EmptyLibraryBloc.releaseTagFromUrl(
          '/github-production-release-asset/123/456',
        ),
        isNull,
      );
    });

    test('חילוץ הורדה מקבל תקרה; חריגה משמרת מקור וספרייה קיימת', () async {
      await Settings.init(cacheProvider: MemoryCacheProvider());
      final target = await Directory.systemTemp.createTemp('download-limit-');
      final database = File(path.join(target.path, 'seforim.db'))
        ..writeAsStringSync('previous library');
      final bloc = EmptyLibraryBloc(
        verifyDatabase: verifyFixtureDatabase,
        httpClient: fakeLibraryReleaseClient(() => 'compressed db'),
        defaultLibraryPathOverride: target.path,
        maxExtractedBytes: 4096,
        extractCompressedDatabase:
            (
              archive,
              output,
              onProgress, {
              required maxOutputBytes,
              isCancelled,
            }) async {
              expect(maxOutputBytes, 4096);
              expect(isCancelled?.call(), isFalse);
              await File(output).writeAsBytes(List.filled(maxOutputBytes, 1));
              onProgress?.call(0.5);
              throw ZstdOutputLimitExceeded(maxOutputBytes);
            },
        extractTarArchive: ignoreTarArchive,
      );
      addTearDown(bloc.close);
      final failed = bloc.stream.where((s) => s is EmptyLibraryError).first;
      bloc.add(DownloadLibraryRequested());
      await failed.timeout(const Duration(seconds: 5));
      expect(database.readAsStringSync(), 'previous library');
      expect(File('${database.path}.new').existsSync(), isFalse);
      expect(
        File(
          path.join(isolatedTemp.path, 'otzaria_seforim.db.zst'),
        ).readAsStringSync(),
        'compressed db',
      );
    });

    test('ביטול תוך חילוץ הורדה מגיע למחלץ לפני פרסום וניקוי המקור', () async {
      await Settings.init(cacheProvider: MemoryCacheProvider());
      final target = await Directory.systemTemp.createTemp('download-cancel-');
      final database = File(path.join(target.path, 'seforim.db'))
        ..writeAsStringSync('previous library');
      final entered = Completer<void>();
      final resume = Completer<void>();
      bool Function()? workerCancelled;
      final bloc = EmptyLibraryBloc(
        verifyDatabase: verifyFixtureDatabase,
        httpClient: fakeLibraryReleaseClient(() => 'compressed db'),
        defaultLibraryPathOverride: target.path,
        maxExtractedBytes: 4096,
        extractCompressedDatabase:
            (
              archive,
              output,
              onProgress, {
              required maxOutputBytes,
              isCancelled,
            }) async {
              workerCancelled = isCancelled;
              await File(output).writeAsString('partial');
              onProgress?.call(0.5);
              entered.complete();
              await resume.future;
              if (isCancelled?.call() ?? false) {
                throw const PatchDownloadCancelled();
              }
              fail('cancellation was not forwarded to the active extractor');
            },
        extractTarArchive: ignoreTarArchive,
      );
      addTearDown(bloc.close);
      addTearDown(() {
        if (!resume.isCompleted) resume.complete();
      });
      final failed = bloc.stream.where((s) => s is EmptyLibraryError).first;
      bloc.add(DownloadLibraryRequested());
      await entered.future.timeout(const Duration(seconds: 5));
      expect(
        bloc.state,
        isA<EmptyLibraryExtracting>().having(
          (s) => s.cancellable,
          'cancellable',
          isTrue,
        ),
      );
      bloc.add(CancelLibraryImportRequested());
      await _eventually(() => workerCancelled?.call() ?? false);
      resume.complete();
      await failed.timeout(const Duration(seconds: 5));
      expect(database.readAsStringSync(), 'previous library');
      expect(File('${database.path}.new').existsSync(), isFalse);
      expect(
        File(
          path.join(isolatedTemp.path, 'otzaria_seforim.db.zst'),
        ).readAsStringSync(),
        'compressed db',
      );
    });

    test('hash דחוס שגוי ב־release נכשל לפני חילוץ או החלפת הספרייה', () async {
      await Settings.init(cacheProvider: MemoryCacheProvider());
      final target = await Directory.systemTemp.createTemp('download-hash-');
      final database = File(path.join(target.path, 'seforim.db'))
        ..writeAsStringSync('previous library');
      var extracted = false;
      final bloc = EmptyLibraryBloc(
        verifyDatabase: verifyFixtureDatabase,
        httpClient: fakeLibraryReleaseClient(
          () => 'compressed db',
          compressedSha256: '0' * 64,
        ),
        defaultLibraryPathOverride: target.path,
        extractCompressedDatabase:
            (
              archive,
              output,
              onProgress, {
              required maxOutputBytes,
              isCancelled,
            }) async {
              extracted = true;
            },
        extractTarArchive: ignoreTarArchive,
      );
      addTearDown(bloc.close);
      final failed = bloc.stream.where((s) => s is EmptyLibraryError).first;
      bloc.add(DownloadLibraryRequested());
      await failed.timeout(const Duration(seconds: 5));
      expect(extracted, isFalse);
      expect(database.readAsStringSync(), 'previous library');
      expect(
        File(
          path.join(isolatedTemp.path, 'otzaria_seforim.db.zst'),
        ).existsSync(),
        isFalse,
      );
    });

    test('DownloadLibraryRequested מוריד DB מהרליס האחרון ומחלץ אותו', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'otzaria-empty-library-test-',
      );
      final lexicalPath = path.join(tempDir.path, 'lexical.db');
      await File('$lexicalPath.next').writeAsString('staged-old');
      await File('$lexicalPath.next.version').writeAsString('old-digest');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      await Settings.init(cacheProvider: MemoryCacheProvider());
      await Settings.setValue<String>(SettingsRepository.keyLibraryPath, '');
      await Settings.setValue<String>(
        SettingsRepository.keyLibraryFolderName,
        '',
      );

      final downloadedBytes = utf8.encode('compressed-db');
      final talmudBytes = utf8.encode('compressed-talmud');
      final talmudDigest = sha256.convert(talmudBytes).toString();
      final catalogBytes = utf8.encode('compressed-catalog');
      final lexicalBytes = utf8.encode('lexical-dictionary');
      final lexicalDigest = sha256.convert(lexicalBytes).toString();
      final client = MockClient((request) async {
        // ה-API של המילון: הנכס המועדף lexical-v2.db עם ה-digest שלו.
        if (request.url.path.contains(
          '/repos/Otzaria/SeforimMagicIndexer/releases/latest',
        )) {
          const base =
              'https://github.com/Otzaria/SeforimMagicIndexer/releases/download/v0.3.1';
          return http.Response(
            jsonEncode({
              'tag_name': 'v0.3.1',
              'assets': [
                {
                  'browser_download_url': '$base/lexical.db',
                  'digest': 'sha256:${'0' * 64}',
                },
                {
                  'browser_download_url': '$base/lexical-v2.db',
                  'digest': 'sha256:$lexicalDigest',
                  'size': lexicalBytes.length,
                },
              ],
            }),
            200,
          );
        }

        // ה-API של otzaria-library — איתור release התלמוד (כולל digest).
        if (request.url.path.contains(
          '/repos/Otzaria/otzaria-library/releases/latest',
        )) {
          return http.Response(
            jsonEncode({
              'tag_name': 'v5.0.0',
              'assets': [
                {
                  'name': DatabaseConstants.talmudBavliArchiveFileName,
                  'browser_download_url': 'https://github.com/Otzaria/otzaria-library/releases/download/v5.0.0/talmud_bavli_latest.tar.zst',
                  'digest': 'sha256:$talmudDigest',
                  'size': talmudBytes.length,
                },
              ],
            }),
            200,
          );
        }

        if (request.url.path.endsWith('/releases/latest')) {
          return http.Response(
            jsonEncode({
              'assets': [
                {
                  'name': '2-3.DIFF.zst',
                  'browser_download_url':
                      'https://example.com/releases/2-3.DIFF.zst',
                },
                {
                  'name': 'seforim.db.zst',
                  'browser_download_url':
                      'https://example.com/releases/seforim.db.zst',
                },
              ],
            }),
            200,
            headers: const {'content-type': 'application/json'},
          );
        }

        if (request.url.toString() ==
            'https://example.com/releases/seforim.db.zst') {
          return http.Response.bytes(downloadedBytes, 200);
        }

        if (request.url.host == 'github.com' &&
            request.url.path.endsWith('talmud_bavli_latest.tar.zst')) {
          return http.Response.bytes(talmudBytes, 200);
        }

        if (request.url.host == 'github.com' &&
            request.url.path.endsWith('otzar-HB_catalog.db.zst')) {
          return http.Response.bytes(catalogBytes, 200);
        }

        // כמו GitHub: releases/latest/download מפנה לנתיב עם תג ה-release.
        if (request.url.host == 'github.com' &&
            request.url.path.contains('/releases/latest/download/') &&
            request.url.path.endsWith('/lexical-v2.db')) {
          return http.Response(
            '',
            302,
            headers: const {
              'location': 'https://github.com/Otzaria/SeforimMagicIndexer/releases/download/v0.3.0/lexical-v2.db',
            },
          );
        }

        if (request.url.host == 'github.com' &&
            request.url.path.endsWith('/lexical-v2.db')) {
          return http.Response.bytes(lexicalBytes, 200);
        }

        return http.Response('not found', 404);
      });

      final bloc = EmptyLibraryBloc(
        verifyDatabase: verifyFixtureDatabase,
        httpClient: client,
        defaultLibraryPathOverride: tempDir.path,
        extractCompressedDatabase:
            (
              archivePath,
              outputPath,
              onProgress, {
              required maxOutputBytes,
              isCancelled,
            }) async {
              // הקובץ הזמני חייב להיות בתיקיית temp של המערכת
              expect(archivePath, startsWith(Directory.systemTemp.path));
              // יכול להיות גם seforim.db.zst וגם otzar-HB_catalog.db.zst
              final basename = path.basename(archivePath);
              if (basename == 'otzaria_seforim.db.zst') {
                expect(await File(archivePath).readAsBytes(), downloadedBytes);
                // הכתיבה אטומית: לשם הסופי מגיעים רק ב-rename שבסיום.
                expect(
                  outputPath,
                  path.join(
                    tempDir.path,
                    '${DatabaseConstants.databaseFileName}.new',
                  ),
                );
                await File(
                  outputPath,
                ).writeAsBytes(const [1, 2, 3], flush: true);
              } else if (basename == 'otzaria_otzar-HB_catalog.db.zst') {
                expect(await File(archivePath).readAsBytes(), catalogBytes);
                await File(
                  outputPath,
                ).writeAsBytes(const [4, 5, 6], flush: true);
              } else {
                fail('Unexpected archive: $archivePath');
              }
            },
        extractTarArchive:
            (
              archivePath,
              outputDir,
              onProgress, {
              required maxOutputBytes,
              isCancelled,
            }) async {
              expect(archivePath, startsWith(Directory.systemTemp.path));
              expect(
                path.basename(archivePath),
                'otzaria_talmud_bavli.tar.zst',
              );
              expect(await File(archivePath).readAsBytes(), talmudBytes);
              // מדמים חילוץ: הארכיון האמיתי יוצר את תיקיית התלמוד ביעד.
              Directory(
                path.join(outputDir, DatabaseConstants.talmudBavliFolderName),
              ).createSync(recursive: true);
            },
      );
      addTearDown(bloc.close);

      final directorySelectedFuture = bloc.stream
          .where((state) => state is EmptyLibraryDirectorySelected)
          .cast<EmptyLibraryDirectorySelected>()
          .first;

      bloc.add(DownloadLibraryRequested());

      final selectedState = await directorySelectedFuture.timeout(
        const Duration(seconds: 5),
      );

      expect(selectedState.selectedPath, tempDir.path);
      expect(
        File(
          path.join(tempDir.path, DatabaseConstants.databaseFileName),
        ).readAsBytesSync(),
        const [1, 2, 3],
      );
      expect(
        Settings.getValue<String>(SettingsRepository.keyLibraryPath),
        tempDir.path,
      );
      expect(
        Settings.getValue<String>(SettingsRepository.keyLibraryFolderName),
        '',
      );
      // הקובץ הזמני נמחק אוטומטית
      expect(
        File(
          path.join(Directory.systemTemp.path, 'otzaria_seforim.db.zst'),
        ).existsSync(),
        isFalse,
      );
      await MagicDictionaryDownloader.installStagedBeforeAttach(lexicalPath);
      expect(File('$lexicalPath.next').existsSync(), isFalse);
      expect(File('$lexicalPath.next.version').existsSync(), isFalse);
      // מילון החיפוש המקורב (לא דחוס) הועתק לתיקיית הספרייה ליד seforim.db.
      expect(File(path.join(tempDir.path, 'lexical.db')).existsSync(), isTrue);
      // סימון הגרסה הוא ה-digest של lexical-v2.db — בלעדיו בדיקת העדכון
      // הבאה תוריד את המילון מחדש.
      expect(
        File(path.join(tempDir.path, 'lexical.db')).readAsBytesSync(),
        lexicalBytes,
      );
      expect(
        File(path.join(tempDir.path, 'lexical.db.version')).readAsStringSync(),
        lexicalDigest,
      );
      expect(
        Directory(
          path.join(tempDir.path, DatabaseConstants.talmudBavliFolderName),
        ).existsSync(),
        isFalse,
      );
    });

    test(
      'DownloadLibraryRequested מוריד DB מפוצל ומחלץ אותו ישירות מהחלקים',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria-empty-library-split-',
        );
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
        await Settings.init(cacheProvider: MemoryCacheProvider());
        await Settings.setValue<String>(SettingsRepository.keyLibraryPath, '');
        await Settings.setValue<String>(
          SettingsRepository.keyLibraryFolderName,
          '',
        );

        const name = 'seforim-schema6.db.zst';
        final whole = utf8.encode('compressed-library-in-two-parts');
        final parts = [whole.sublist(0, 12), whole.sublist(12)];
        String partName(int i) => '$name.part-00$i';
        final manifest = jsonEncode({
          'schemaVersion': 1,
          'archive': name,
          'size': whole.length,
          'sha256': sha256.convert(whole).toString(),
          'parts': [
            for (var i = 0; i < parts.length; i++)
              {
                'name': partName(i),
                'size': parts[i].length,
                'sha256': sha256.convert(parts[i]).toString(),
              },
          ],
        });
        final checkedSizes = <int>[];
        final requested = <String>[];
        final client = MockClient((request) async {
          final url = request.url.toString();
          requested.add(url);
          if (request.url.path.endsWith('/SeforimLibrary/releases/latest')) {
            return http.Response(
              jsonEncode({
                'tag_name': 'v31',
                'assets': [
                  {
                    'name': '$name.manifest.json',
                    'browser_download_url': 'https://example.com/v31/manifest',
                    'size': manifest.length,
                  },
                  for (var i = 0; i < parts.length; i++)
                    {
                      'name': partName(i),
                      'browser_download_url': 'https://example.com/v31/part$i',
                      'size': parts[i].length,
                    },
                ],
              }),
              200,
            );
          }
          if (url == 'https://example.com/v31/manifest') {
            return http.Response(manifest, 200);
          }
          for (var i = 0; i < parts.length; i++) {
            if (url == 'https://example.com/v31/part$i') {
              return http.Response.bytes(parts[i], 200);
            }
          }
          // התלמוד, הקטלוגים והמילון — תוכן כלשהו, אינם עניין הבדיקה.
          if (request.url.host == 'github.com') {
            return http.Response.bytes(utf8.encode('other'), 200);
          }
          return http.Response('not found', 404);
        });

        List<int>? extractedDb;
        final bloc = EmptyLibraryBloc(
          verifyDatabase: verifyFixtureDatabase,
          httpClient: client,
          downloadSpaceChecker: (size) async {
            if (size != null) checkedSizes.add(size);
            return null;
          },
          defaultLibraryPathOverride: tempDir.path,
          extractCompressedDatabase:
              (
                archivePath,
                outputPath,
                onProgress, {
                required maxOutputBytes,
                isCancelled,
              }) async {
                expect(path.basename(archivePath), isNot('otzaria_$name'));
                await File(outputPath).writeAsBytes(const [1], flush: true);
              },
          extractCompressedParts:
              (
                archivePaths,
                outputPath, {
                required expectedSize,
                required expectedSha256,
                onProgress,
                required maxOutputBytes,
                isCancelled,
              }) async {
                expect(archivePaths.map(path.basename), [
                  for (var i = 0; i < parts.length; i++)
                    'otzaria_${partName(i)}',
                ]);
                // אין עותק מחובר של הארכיון ליד החלקים.
                expect(
                  File(
                    path.join(
                      path.dirname(archivePaths.first),
                      'otzaria_$name',
                    ),
                  ).existsSync(),
                  isFalse,
                );
                expect(expectedSize, whole.length);
                expect(expectedSha256, sha256.convert(whole).toString());
                extractedDb = [
                  for (final part in archivePaths)
                    ...await File(part).readAsBytes(),
                ];
                await File(outputPath).writeAsBytes(const [1], flush: true);
              },
          extractTarArchive: ignoreTarArchive,
        );
        addTearDown(bloc.close);

        final selected = bloc.stream
            .where((state) => state is EmptyLibraryDirectorySelected)
            .first;
        bloc.add(DownloadLibraryRequested());
        await selected.timeout(const Duration(seconds: 5));

        // החלקים אינם מחוברים לעותק נוסף: השיא הוא החלקים ושני הנכסים
        // הנלווים (הקטלוגים והמילון, 'other' כל אחד).
        expect(checkedSizes.single, whole.length + 2 * 'other'.length);
        expect(extractedDb, whole);
        expect(requested, contains('https://example.com/v31/part1'));
        // רק קובצי הנעילה הקבועים נשארים, כדי לשמור על אותו inode
        // בין בעלי נעילה; אין חלקים, sidecars של חידוש או ארכיון מחובר.
        final leftovers = Directory.systemTemp
            .listSync()
            .where((e) => path.basename(e.path).startsWith('otzaria_$name'))
            .toList();
        expect(
          leftovers.map((e) => path.basename(e.path)),
          unorderedEquals([
            'otzaria_$name.lock',
            for (var i = 0; i < parts.length; i++)
              'otzaria_${partName(i)}.lock',
          ]),
        );
        for (final lock in leftovers) {
          expect(
            FileSystemEntity.typeSync(lock.path, followLinks: false),
            FileSystemEntityType.file,
          );
          expect(File(lock.path).lengthSync(), 0);
        }
      },
    );

    test(
      'sha256 של השלם שגוי בחילוץ מהחלקים → אין DB; החלקים נשמרים ומאומתים '
      'מחדש, והניסיון הבא אינו מוריד אותם שוב',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria-empty-library-split-mismatch-',
        );
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
        await Settings.init(cacheProvider: MemoryCacheProvider());
        await Settings.setValue<String>(SettingsRepository.keyLibraryPath, '');
        await Settings.setValue<String>(
          SettingsRepository.keyLibraryFolderName,
          '',
        );

        const name = 'seforim-schema6.db.zst';
        final whole = utf8.encode('compressed-library-mismatch-in-parts');
        final parts = [whole.sublist(0, 12), whole.sublist(12)];
        String partName(int i) => '$name.part-00$i';
        final manifest = jsonEncode({
          'schemaVersion': 1,
          'archive': name,
          'size': whole.length,
          'sha256': sha256.convert(whole).toString(),
          'parts': [
            for (var i = 0; i < parts.length; i++)
              {
                'name': partName(i),
                'size': parts[i].length,
                'sha256': sha256.convert(parts[i]).toString(),
              },
          ],
        });
        final partRequests = <String>[];
        final client = MockClient((request) async {
          final url = request.url.toString();
          if (request.url.path.endsWith('/SeforimLibrary/releases/latest')) {
            return http.Response(
              jsonEncode({
                'tag_name': 'v31',
                'assets': [
                  {
                    'name': '$name.manifest.json',
                    'browser_download_url': 'https://example.com/v31/manifest',
                    'size': manifest.length,
                  },
                  for (var i = 0; i < parts.length; i++)
                    {
                      'name': partName(i),
                      'browser_download_url': 'https://example.com/v31/part$i',
                      'size': parts[i].length,
                    },
                ],
              }),
              200,
            );
          }
          if (url == 'https://example.com/v31/manifest') {
            return http.Response(manifest, 200);
          }
          for (var i = 0; i < parts.length; i++) {
            if (url == 'https://example.com/v31/part$i') {
              partRequests.add(url);
              return http.Response.bytes(parts[i], 200);
            }
          }
          if (request.url.host == 'github.com') {
            return http.Response.bytes(utf8.encode('other'), 200);
          }
          return http.Response('not found', 404);
        });

        var attempt = 0;
        List<String>? sources;
        final bloc = EmptyLibraryBloc(
          verifyDatabase: verifyFixtureDatabase,
          httpClient: client,
          downloadSpaceChecker: (_) async => null,
          defaultLibraryPathOverride: tempDir.path,
          extractCompressedDatabase:
              (
                archivePath,
                outputPath,
                onProgress, {
                required maxOutputBytes,
                isCancelled,
              }) async {
                await File(outputPath).writeAsBytes(const [1], flush: true);
              },
          extractCompressedParts:
              (
                archivePaths,
                outputPath, {
                required expectedSize,
                required expectedSha256,
                onProgress,
                required maxOutputBytes,
                isCancelled,
              }) async {
                sources = archivePaths;
                await File(outputPath).writeAsBytes(const [1], flush: true);
                if (++attempt == 1) {
                  // כמו המחלץ האמיתי: הפלט נמחק לפני הזריקה.
                  await File(outputPath).delete();
                  throw PatchDownloadException(
                    LibraryUpdaterMessages.current.joinedArchiveHashMismatch,
                  );
                }
              },
          extractTarArchive: ignoreTarArchive,
        );
        addTearDown(bloc.close);
        final dbPath = path.join(
          tempDir.path,
          DatabaseConstants.databaseFileName,
        );

        final failed = bloc.stream
            .where((state) => state is EmptyLibraryError)
            .first;
        bloc.add(DownloadLibraryRequested());
        await failed.timeout(const Duration(seconds: 5));

        expect(attempt, 1);
        expect(File(dbPath).existsSync(), isFalse);
        expect(partRequests, hasLength(parts.length));
        for (var i = 0; i < parts.length; i++) {
          // הבתים נשמרים, סימון האימות נמחק: הניסיון הבא מחשב hash לכל חלק.
          expect(File(sources![i]).readAsBytesSync(), parts[i]);
          expect(
            File(PatchDownloader.resumeSidecarPath(sources![i])).existsSync(),
            isFalse,
          );
        }

        final selected = bloc.stream
            .where((state) => state is EmptyLibraryDirectorySelected)
            .first;
        bloc.add(DownloadLibraryRequested());
        await selected.timeout(const Duration(seconds: 5));

        expect(attempt, 2);
        expect(partRequests, hasLength(parts.length));
        expect(File(dbPath).existsSync(), isTrue);
        for (final source in sources!) {
          expect(File(source).existsSync(), isFalse);
        }
      },
    );

    test(
      'חלק שנמחק בין ההורדה לחילוץ → שגיאה בלי DB; הניסיון הבא מוריד רק '
      'אותו ומחלץ',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria-empty-library-split-missing-',
        );
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
        await Settings.init(cacheProvider: MemoryCacheProvider());
        await Settings.setValue<String>(SettingsRepository.keyLibraryPath, '');
        await Settings.setValue<String>(
          SettingsRepository.keyLibraryFolderName,
          '',
        );

        const name = 'seforim-schema6.db.zst';
        final whole = utf8.encode('compressed-library-part-vanished');
        final parts = [whole.sublist(0, 12), whole.sublist(12)];
        String partName(int i) => '$name.part-00$i';
        final manifest = jsonEncode({
          'schemaVersion': 1,
          'archive': name,
          'size': whole.length,
          'sha256': sha256.convert(whole).toString(),
          'parts': [
            for (var i = 0; i < parts.length; i++)
              {
                'name': partName(i),
                'size': parts[i].length,
                'sha256': sha256.convert(parts[i]).toString(),
              },
          ],
        });
        final partRequests = <String>[];
        final client = MockClient((request) async {
          final url = request.url.toString();
          if (request.url.path.endsWith('/SeforimLibrary/releases/latest')) {
            return http.Response(
              jsonEncode({
                'tag_name': 'v31',
                'assets': [
                  {
                    'name': '$name.manifest.json',
                    'browser_download_url': 'https://example.com/v31/manifest',
                    'size': manifest.length,
                  },
                  for (var i = 0; i < parts.length; i++)
                    {
                      'name': partName(i),
                      'browser_download_url': 'https://example.com/v31/part$i',
                      'size': parts[i].length,
                    },
                ],
              }),
              200,
            );
          }
          if (url == 'https://example.com/v31/manifest') {
            return http.Response(manifest, 200);
          }
          for (var i = 0; i < parts.length; i++) {
            if (url == 'https://example.com/v31/part$i') {
              partRequests.add(url);
              return http.Response.bytes(parts[i], 200);
            }
          }
          if (request.url.host == 'github.com') {
            return http.Response.bytes(utf8.encode('other'), 200);
          }
          return http.Response('not found', 404);
        });

        var attempt = 0;
        List<String>? sources;
        final bloc = EmptyLibraryBloc(
          verifyDatabase: verifyFixtureDatabase,
          httpClient: client,
          downloadSpaceChecker: (_) async => null,
          defaultLibraryPathOverride: tempDir.path,
          extractCompressedDatabase:
              (
                archivePath,
                outputPath,
                onProgress, {
                required maxOutputBytes,
                isCancelled,
              }) async {
                await File(outputPath).writeAsBytes(const [1], flush: true);
              },
          extractCompressedParts:
              (
                archivePaths,
                outputPath, {
                required expectedSize,
                required expectedSha256,
                onProgress,
                required maxOutputBytes,
                isCancelled,
              }) async {
                sources = archivePaths;
                // אנטי-וירוס או ניקוי של המשתמש מוחקים את החלק השני אחרי
                // שאומת; המחלץ האמיתי קורא קודם את אורך כל החלקים.
                if (++attempt == 1) await File(archivePaths[1]).delete();
                for (final part in archivePaths) {
                  await File(part).length();
                }
                await File(outputPath).writeAsBytes(const [1], flush: true);
              },
          extractTarArchive: ignoreTarArchive,
        );
        addTearDown(bloc.close);
        final dbPath = path.join(
          tempDir.path,
          DatabaseConstants.databaseFileName,
        );

        final failed = bloc.stream
            .where((state) => state is EmptyLibraryError)
            .first;
        bloc.add(DownloadLibraryRequested());
        await failed.timeout(const Duration(seconds: 5));

        expect(attempt, 1);
        expect(File(dbPath).existsSync(), isFalse);
        expect(partRequests, hasLength(parts.length));
        expect(File(sources![0]).readAsBytesSync(), parts[0]);

        final selected = bloc.stream
            .where((state) => state is EmptyLibraryDirectorySelected)
            .first;
        bloc.add(DownloadLibraryRequested());
        await selected.timeout(const Duration(seconds: 5));

        expect(attempt, 2);
        // רק החלק החסר ירד שוב.
        expect(partRequests, [
          'https://example.com/v31/part0',
          'https://example.com/v31/part1',
          'https://example.com/v31/part1',
        ]);
        expect(File(dbPath).existsSync(), isTrue);
        for (final source in sources!) {
          expect(File(source).existsSync(), isFalse);
        }
      },
    );

    test(
      'נכס התלמוד לא קיים באף release → מדלגים בלי לפנות לכתובת ה-latest',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria-talmud-missing-',
        );
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });
        await Settings.init(cacheProvider: MemoryCacheProvider());
        await Settings.setValue<String>(SettingsRepository.keyLibraryPath, '');
        await Settings.setValue<String>(
          SettingsRepository.keyLibraryFolderName,
          '',
        );

        final downloadedBytes = utf8.encode('compressed-db');
        final catalogBytes = utf8.encode('compressed-catalog');
        final requested = <Uri>[];
        final client = MockClient((request) async {
          requested.add(request.url);
          // otzaria-library: אין נכס תלמוד ב-latest וגם לא ברשימת ה-releases.
          if (request.url.path.contains(
            '/repos/Otzaria/otzaria-library/releases/latest',
          )) {
            return http.Response(
              jsonEncode({'tag_name': 'fordb-latest', 'assets': []}),
              200,
            );
          }
          if (request.url.path.endsWith(
            '/repos/Otzaria/otzaria-library/releases',
          )) {
            return http.Response(jsonEncode([]), 200);
          }
          if (request.url.path.endsWith('/releases/latest')) {
            return http.Response(
              jsonEncode({
                'assets': [
                  {
                    'name': 'seforim.db.zst',
                    'browser_download_url':
                        'https://example.com/releases/seforim.db.zst',
                  },
                ],
              }),
              200,
              headers: const {'content-type': 'application/json'},
            );
          }
          if (request.url.toString() ==
              'https://example.com/releases/seforim.db.zst') {
            return http.Response.bytes(downloadedBytes, 200);
          }
          if (request.url.host == 'github.com' &&
              request.url.path.endsWith('otzar-HB_catalog.db.zst')) {
            return http.Response.bytes(catalogBytes, 200);
          }
          // המילון (אופציונלי) — 404 מדלג עליו.
          return http.Response('not found', 404);
        });

        final bloc = EmptyLibraryBloc(
          verifyDatabase: verifyFixtureDatabase,
          httpClient: client,
          defaultLibraryPathOverride: tempDir.path,
          extractCompressedDatabase:
              (
                archivePath,
                outputPath,
                onProgress, {
                required maxOutputBytes,
                isCancelled,
              }) async {
                await File(
                  outputPath,
                ).writeAsBytes(const [1, 2, 3], flush: true);
              },
          extractTarArchive: (
            a,
            o,
            p, {
            required maxOutputBytes,
            isCancelled,
          }) async => fail('אסור לחלץ תלמוד כשהנכס לא קיים באף release'),
        );
        addTearDown(bloc.close);

        final selected = bloc.stream
            .where((state) => state is EmptyLibraryDirectorySelected)
            .cast<EmptyLibraryDirectorySelected>()
            .first;
        bloc.add(DownloadLibraryRequested());
        await selected.timeout(const Duration(seconds: 5));

        expect(
          requested.where(
            (u) => u.path.endsWith('talmud_bavli_latest.tar.zst'),
          ),
          isEmpty,
          reason: 'הנכס לא קיים — אין לפנות לכתובת latest/download שתחזיר 404',
        );
      },
    );

    test('פס ההתקדמות מאוחד על פני כל הקבצים — רק הכותרת מתחלפת', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'otzaria-combined-progress-',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      await Settings.init(cacheProvider: MemoryCacheProvider());
      await Settings.setValue<String>(SettingsRepository.keyLibraryPath, '');
      await Settings.setValue<String>(
        SettingsRepository.keyLibraryFolderName,
        '',
      );

      // גדלים שונים בכוונה, כדי לוודא שכולם נספרים יחד.
      final seforimBytes = utf8.encode('A' * 100);
      final talmudBytes = utf8.encode('B' * 200);
      final catalogBytes = utf8.encode('C' * 700);
      final lexicalBytes = utf8.encode('D' * 300);
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/releases/latest')) {
          return http.Response(
            jsonEncode({
              'assets': [
                {
                  'name': 'seforim.db.zst',
                  'browser_download_url':
                      'https://example.com/releases/seforim.db.zst',
                },
              ],
            }),
            200,
            headers: const {'content-type': 'application/json'},
          );
        }
        if (request.url.toString() ==
            'https://example.com/releases/seforim.db.zst') {
          return http.Response.bytes(seforimBytes, 200);
        }
        if (request.url.host == 'github.com' &&
            request.url.path.endsWith('talmud_bavli_latest.tar.zst')) {
          return http.Response.bytes(talmudBytes, 200);
        }
        if (request.url.host == 'github.com' &&
            request.url.path.endsWith('otzar-HB_catalog.db.zst')) {
          return http.Response.bytes(catalogBytes, 200);
        }
        if (request.url.host == 'github.com' &&
            request.url.path.endsWith('/lexical-v2.db')) {
          return http.Response.bytes(lexicalBytes, 200);
        }
        return http.Response('not found', 404);
      });

      final bloc = EmptyLibraryBloc(
        verifyDatabase: verifyFixtureDatabase,
        httpClient: client,
        defaultLibraryPathOverride: tempDir.path,
        extractCompressedDatabase:
            (
              archivePath,
              outputPath,
              onProgress, {
              required maxOutputBytes,
              isCancelled,
            }) async {
              await File(outputPath).writeAsBytes(const [1], flush: true);
            },
        extractTarArchive: ignoreTarArchive,
      );
      addTearDown(bloc.close);

      final downloading = <EmptyLibraryDownloading>[];
      final sub = bloc.stream.listen((state) {
        if (state is EmptyLibraryDownloading) downloading.add(state);
      });
      addTearDown(sub.cancel);

      final done = bloc.stream
          .where((s) => s is EmptyLibraryDirectorySelected)
          .first;
      bloc.add(DownloadLibraryRequested());
      await done.timeout(const Duration(seconds: 5));

      // כל הכותרות הופיעו (רק הכותרת מתחלפת בין הקבצים).
      final titles = downloading
          .map((s) => s.message.split('\n').first)
          .toSet();
      expect(
        titles,
        containsAll(<String>[
          'מוריד את ספריית אוצריא',
          'מוריד את הקטלוגים',
          'מוריד מילון לחיפוש המקורב',
        ]),
      );

      // הפס מאוחד: בזמן הצגת הכותרת של הקובץ הראשון הוא לא מגיע ל-100%
      // (סימן שהוא מתייחס לסכום שלושת הקבצים ולא לקובץ בודד).
      final seforimStates = downloading.where(
        (s) => s.message.startsWith('מוריד את ספריית אוצריא'),
      );
      expect(seforimStates, isNotEmpty);
      expect(
        seforimStates.map((s) => s.progress).reduce((a, b) => a > b ? a : b),
        lessThan(0.5),
      );

      // ההתקדמות לא יורדת ומגיעה ל-100% בסוף — כולל מילון החיפוש המקורב,
      // שהוא כעת חלק מהפס המאוחד ולא שלב נפרד.
      final progresses = downloading.map((s) => s.progress).toList();
      for (var i = 1; i < progresses.length; i++) {
        expect(progresses[i], greaterThanOrEqualTo(progresses[i - 1]));
      }
      expect(progresses.last, closeTo(1.0, 1e-9));
    });

    test(
      'מילון קצר מהגודל שדווח נדחה (best-effort) והפס עדיין מגיע ל-100%',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria-lexical-fail-',
        );
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        await Settings.init(cacheProvider: MemoryCacheProvider());
        await Settings.setValue<String>(SettingsRepository.keyLibraryPath, '');
        await Settings.setValue<String>(
          SettingsRepository.keyLibraryFolderName,
          '',
        );

        final seforimBytes = utf8.encode('A' * 100);
        final talmudBytes = utf8.encode('B' * 200);
        final catalogBytes = utf8.encode('C' * 700);
        // HEAD מדווח 10 בייט, אך גוף ה-GET קטוע אחרי 5 — אסור להתקין DB חלקי.
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/releases/latest')) {
            return http.Response(
              jsonEncode({
                'assets': [
                  {
                    'name': 'seforim.db.zst',
                    'browser_download_url':
                        'https://example.com/releases/seforim.db.zst',
                  },
                ],
              }),
              200,
              headers: const {'content-type': 'application/json'},
            );
          }
          if (request.url.toString() ==
              'https://example.com/releases/seforim.db.zst') {
            return http.Response.bytes(seforimBytes, 200);
          }
          if (request.url.host == 'github.com' &&
              request.url.path.endsWith('talmud_bavli_latest.tar.zst')) {
            return http.Response.bytes(talmudBytes, 200);
          }
          if (request.url.host == 'github.com' &&
              request.url.path.endsWith('otzar-HB_catalog.db.zst')) {
            return http.Response.bytes(catalogBytes, 200);
          }
          if (request.url.host == 'github.com' &&
              request.url.path.endsWith('/lexical-v2.db')) {
            return request.method == 'HEAD'
                ? http.Response.bytes(List.filled(10, 0), 200)
                : http.Response.bytes(List.filled(5, 1), 200);
          }
          return http.Response('not found', 404);
        });

        final bloc = EmptyLibraryBloc(
          verifyDatabase: verifyFixtureDatabase,
          httpClient: client,
          defaultLibraryPathOverride: tempDir.path,
          extractCompressedDatabase:
              (
                archivePath,
                outputPath,
                onProgress, {
                required maxOutputBytes,
                isCancelled,
              }) async {
                await File(outputPath).writeAsBytes(const [1], flush: true);
              },
          extractTarArchive: ignoreTarArchive,
        );
        addTearDown(bloc.close);

        final downloading = <EmptyLibraryDownloading>[];
        final sub = bloc.stream.listen((state) {
          if (state is EmptyLibraryDownloading) downloading.add(state);
        });
        addTearDown(sub.cancel);

        final done = bloc.stream
            .where((s) => s is EmptyLibraryDirectorySelected)
            .first;
        bloc.add(DownloadLibraryRequested());
        await done.timeout(const Duration(seconds: 5));

        // כשל המילון לא חסם — הספרייה נבחרה.
        expect(
          Settings.getValue<String>(SettingsRepository.keyLibraryPath),
          tempDir.path,
        );
        // המילון לא הותקן (הורדתו נכשלה), אך פס ההורדה עדיין הגיע ל-100%.
        expect(
          File(path.join(tempDir.path, 'lexical.db')).existsSync(),
          isFalse,
        );
        expect(downloading.last.progress, closeTo(1.0, 1e-9));
      },
    );

    test(
      'קובץ temp חלקי → GET נשלח עם Range, ותגובת 206 מצרפת להמשך הקובץ',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria-resume-206-',
        );
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
        await _cleanDownloadTemps();
        await Settings.init(cacheProvider: MemoryCacheProvider());
        await Settings.setValue<String>(SettingsRepository.keyLibraryPath, '');
        await Settings.setValue<String>(
          SettingsRepository.keyLibraryFolderName,
          '',
        );

        const seforimUrl = 'https://example.com/releases/seforim.db.zst';
        // שריד חלקי של 50 בייטים + sidecar תואם לזהות הנוכחית (etag+גודל),
        // כדי שקישור-הגרסה לא ימחק את השריד וה-resume ימשיך.
        final seforimTemp = File(
          path.join(Directory.systemTemp.path, 'otzaria_seforim.db.zst'),
        );
        await seforimTemp.writeAsBytes(List.filled(50, 9), flush: true);
        await File(
          '${seforimTemp.path}.resume',
        ).writeAsString('seforim-v1|100\nseforim-v1', flush: true);

        String? seforimGetRange;
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/releases/latest')) {
            return http.Response(
              jsonEncode({
                'assets': [
                  {
                    'name': 'seforim.db.zst',
                    'browser_download_url': seforimUrl,
                  },
                ],
              }),
              200,
              headers: const {'content-type': 'application/json'},
            );
          }
          if (request.url.toString() == seforimUrl) {
            if (request.method == 'HEAD') {
              return http.Response.bytes(
                List.filled(100, 0),
                200,
                headers: const {'etag': 'seforim-v1'},
              );
            }
            seforimGetRange = request.headers['range'];
            return http.Response.bytes(
              List.filled(50, 2),
              206,
              headers: const {'content-range': 'bytes 50-99/100'},
            );
          }
          if (request.url.host == 'github.com') {
            return http.Response.bytes(List.filled(10, 7), 200);
          }
          return http.Response('not found', 404);
        });

        int? seforimArchiveLen;
        final bloc = EmptyLibraryBloc(
          verifyDatabase: verifyFixtureDatabase,
          httpClient: client,
          downloadSpaceChecker: (_) async => null,
          defaultLibraryPathOverride: tempDir.path,
          extractCompressedDatabase:
              (
                archivePath,
                outputPath,
                onProgress, {
                required maxOutputBytes,
                isCancelled,
              }) async {
                if (path.basename(archivePath) == 'otzaria_seforim.db.zst') {
                  seforimArchiveLen = await File(archivePath).length();
                }
                await File(outputPath).writeAsBytes(const [1], flush: true);
              },
          extractTarArchive: ignoreTarArchive,
        );
        addTearDown(bloc.close);

        final done = bloc.stream
            .where((s) => s is EmptyLibraryDirectorySelected)
            .first;
        bloc.add(DownloadLibraryRequested());
        await done.timeout(const Duration(seconds: 5));

        // (a) ה-GET נשא Range מהנקודה שנעצרה.
        expect(seforimGetRange, 'bytes=50-');
        // (b) 50 הבייטים הקיימים + 50 מהתגובה = 100 בייט.
        expect(seforimArchiveLen, 100);
      },
    );

    test('416 שאינו מוכיח שלמות גורר הורדה מלאה נקייה', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'otzaria-resume-416-mismatch-',
      );
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      await _cleanDownloadTemps();
      addTearDown(_cleanDownloadTemps);
      await Settings.init(cacheProvider: MemoryCacheProvider());
      await Settings.setValue<String>(SettingsRepository.keyLibraryPath, '');
      await Settings.setValue<String>(
        SettingsRepository.keyLibraryFolderName,
        '',
      );

      const seforimUrl = 'https://example.com/releases/seforim.db.zst';
      final seforimTemp = File(
        path.join(Directory.systemTemp.path, 'otzaria_seforim.db.zst'),
      );
      await seforimTemp.writeAsBytes(List.filled(50, 9), flush: true);
      await File(
        '${seforimTemp.path}.resume',
      ).writeAsString('seforim-v1|100\nseforim-v1', flush: true);

      final ranges = <String?>[];
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/releases/latest')) {
          return http.Response(
            jsonEncode({
              'assets': [
                {'name': 'seforim.db.zst', 'browser_download_url': seforimUrl},
              ],
            }),
            200,
            headers: const {'content-type': 'application/json'},
          );
        }
        if (request.url.toString() == seforimUrl) {
          if (request.method == 'HEAD') {
            return http.Response.bytes(
              List.filled(100, 0),
              200,
              headers: const {'etag': 'seforim-v1'},
            );
          }
          final range = request.headers['range'];
          ranges.add(range);
          if (range != null) {
            return http.Response.bytes(
              const [],
              416,
              headers: const {'content-range': 'bytes */100'},
            );
          }
          return http.Response.bytes(List.filled(100, 4), 200);
        }
        if (request.url.host == 'github.com') {
          return http.Response.bytes(List.filled(10, 7), 200);
        }
        return http.Response('not found', 404);
      });

      List<int>? archiveBytes;
      final bloc = EmptyLibraryBloc(
        verifyDatabase: verifyFixtureDatabase,
        httpClient: client,
        downloadSpaceChecker: (_) async => null,
        defaultLibraryPathOverride: tempDir.path,
        extractCompressedDatabase:
            (
              archivePath,
              outputPath,
              onProgress, {
              required maxOutputBytes,
              isCancelled,
            }) async {
              if (path.basename(archivePath) == 'otzaria_seforim.db.zst') {
                archiveBytes = await File(archivePath).readAsBytes();
              }
              await File(outputPath).writeAsBytes(const [1], flush: true);
            },
        extractTarArchive: ignoreTarArchive,
      );
      addTearDown(bloc.close);

      final done = bloc.stream
          .where((s) => s is EmptyLibraryDirectorySelected)
          .first;
      bloc.add(DownloadLibraryRequested());
      await done.timeout(const Duration(seconds: 5));

      expect(ranges, ['bytes=50-', null]);
      expect(archiveBytes, hasLength(100));
      expect(archiveBytes!.every((byte) => byte == 4), isTrue);
    });

    test('קובץ temp חלקי אך השרת מחזיר 200 → מוחקים ומתחילים מ-0', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'otzaria-resume-200-',
      );
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      await _cleanDownloadTemps();
      await Settings.init(cacheProvider: MemoryCacheProvider());
      await Settings.setValue<String>(SettingsRepository.keyLibraryPath, '');
      await Settings.setValue<String>(
        SettingsRepository.keyLibraryFolderName,
        '',
      );

      const seforimUrl = 'https://example.com/releases/seforim.db.zst';
      final seforimTemp = File(
        path.join(Directory.systemTemp.path, 'otzaria_seforim.db.zst'),
      );
      await seforimTemp.writeAsBytes(List.filled(50, 9), flush: true);
      await File(
        '${seforimTemp.path}.resume',
      ).writeAsString('seforim-v1|100\nseforim-v1', flush: true);

      final client = MockClient((request) async {
        if (request.url.path.endsWith('/releases/latest')) {
          return http.Response(
            jsonEncode({
              'assets': [
                {'name': 'seforim.db.zst', 'browser_download_url': seforimUrl},
              ],
            }),
            200,
            headers: const {'content-type': 'application/json'},
          );
        }
        if (request.url.toString() == seforimUrl) {
          if (request.method == 'HEAD') {
            return http.Response.bytes(
              List.filled(100, 0),
              200,
              headers: const {'etag': 'seforim-v1'},
            );
          }
          // השרת מתעלם מ-Range ומחזיר את הקובץ המלא מ-0.
          return http.Response.bytes(List.filled(100, 3), 200);
        }
        if (request.url.host == 'github.com') {
          return http.Response.bytes(List.filled(10, 7), 200);
        }
        return http.Response('not found', 404);
      });

      int? seforimArchiveLen;
      int? seforimFirstByte;
      final bloc = EmptyLibraryBloc(
        verifyDatabase: verifyFixtureDatabase,
        httpClient: client,
        defaultLibraryPathOverride: tempDir.path,
        extractCompressedDatabase:
            (
              archivePath,
              outputPath,
              onProgress, {
              required maxOutputBytes,
              isCancelled,
            }) async {
              if (path.basename(archivePath) == 'otzaria_seforim.db.zst') {
                final bytes = await File(archivePath).readAsBytes();
                seforimArchiveLen = bytes.length;
                seforimFirstByte = bytes.first;
              }
              await File(outputPath).writeAsBytes(const [1], flush: true);
            },
        extractTarArchive: ignoreTarArchive,
      );
      addTearDown(bloc.close);

      final done = bloc.stream
          .where((s) => s is EmptyLibraryDirectorySelected)
          .first;
      bloc.add(DownloadLibraryRequested());
      await done.timeout(const Duration(seconds: 5));

      // (c) הקובץ אותחל מ-0: 100 בייט בלבד, כולם מהתגובה החדשה (לא צירוף).
      expect(seforimArchiveLen, 100);
      expect(seforimFirstByte, 3);
    });

    test(
      'temp שלם-אך-פגום שחילוצו נכשל נמחק, וההרצה הבאה מורידה מחדש (בלי Range)',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria-extract-fail-',
        );
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
        await _cleanDownloadTemps();
        addTearDown(_cleanDownloadTemps);
        await Settings.init(cacheProvider: MemoryCacheProvider());
        await Settings.setValue<String>(SettingsRepository.keyLibraryPath, '');
        await Settings.setValue<String>(
          SettingsRepository.keyLibraryFolderName,
          '',
        );

        const seforimUrl = 'https://example.com/releases/seforim.db.zst';
        final seforimTemp = File(
          path.join(Directory.systemTemp.path, 'otzaria_seforim.db.zst'),
        );
        // שריד שלם משריד קודם — 100 בייט, בדיוק כמו שה-HEAD מדווח, עם sidecar
        // תואם כדי שקישור-הגרסה לא ימחק אותו וייווצר מסלול "כבר שלם".
        await seforimTemp.writeAsBytes(List.filled(100, 9), flush: true);
        await File(
          '${seforimTemp.path}.resume',
        ).writeAsString('seforim-v1|100\nseforim-v1', flush: true);

        final seforimGetRanges = <String?>[];
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/releases/latest')) {
            return http.Response(
              jsonEncode({
                'assets': [
                  {
                    'name': 'seforim.db.zst',
                    'browser_download_url': seforimUrl,
                  },
                ],
              }),
              200,
              headers: const {'content-type': 'application/json'},
            );
          }
          if (request.url.toString() == seforimUrl) {
            if (request.method == 'HEAD') {
              return http.Response.bytes(
                List.filled(100, 0),
                200,
                headers: const {'etag': 'seforim-v1'},
              );
            }
            seforimGetRanges.add(request.headers['range']);
            return http.Response.bytes(List.filled(100, 4), 200);
          }
          if (request.url.host == 'github.com') {
            return http.Response.bytes(List.filled(10, 7), 200);
          }
          return http.Response('not found', 404);
        });

        EmptyLibraryBloc makeBloc({required bool failSeforim}) =>
            EmptyLibraryBloc(
              verifyDatabase: verifyFixtureDatabase,
              httpClient: client,
              downloadSpaceChecker: (_) async => null,
              defaultLibraryPathOverride: tempDir.path,
              extractCompressedDatabase:
                  (
                    archivePath,
                    outputPath,
                    onProgress, {
                    required maxOutputBytes,
                    isCancelled,
                  }) async {
                    if (failSeforim &&
                        path.basename(archivePath) ==
                            'otzaria_seforim.db.zst') {
                      throw const FormatException('החילוץ נכשל — הקובץ פגום');
                    }
                    await File(outputPath).writeAsBytes(const [1], flush: true);
                  },
              extractTarArchive: ignoreTarArchive,
            );

        // הרצה 1: ההורדה מדולגת (temp שלם), החילוץ נכשל → ה-temp חייב להימחק,
        // אחרת ההרצה הבאה תדלג שוב על ההורדה ותיתקע בלולאה.
        final bloc1 = makeBloc(failSeforim: true);
        addTearDown(bloc1.close);
        final failed = bloc1.stream.where((s) => s is EmptyLibraryError).first;
        bloc1.add(DownloadLibraryRequested());
        await failed.timeout(const Duration(seconds: 5));
        expect(
          seforimGetRanges,
          isEmpty,
          reason: 'temp שלם → אין הורדה בהרצה הראשונה',
        );
        expect(
          seforimTemp.existsSync(),
          isFalse,
          reason: 'כשל בחילוץ חייב למחוק את ה-temp השלם-אך-פגום',
        );

        // הרצה 2: ה-temp נמחק → הורדה טרייה מלאה (בלי Range) והחילוץ מצליח.
        final bloc2 = makeBloc(failSeforim: false);
        addTearDown(bloc2.close);
        final done = bloc2.stream
            .where((s) => s is EmptyLibraryDirectorySelected)
            .first;
        bloc2.add(DownloadLibraryRequested());
        await done.timeout(const Duration(seconds: 5));
        expect(seforimGetRanges, [
          null,
        ], reason: 'הורדה מחדש מ-0 — בלי Range כי ה-temp נמחק');
      },
    );

    test('כשל הרשאה בכתיבה ליעד אינו מוחק את ה-temp שהורד (#2097)', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'otzaria-target-denied-',
      );
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      await _cleanDownloadTemps();
      addTearDown(_cleanDownloadTemps);
      await Settings.init(cacheProvider: MemoryCacheProvider());
      await Settings.setValue<String>(SettingsRepository.keyLibraryPath, '');

      const seforimUrl = 'https://example.com/releases/seforim.db.zst';
      final seforimTemp = File(
        path.join(Directory.systemTemp.path, 'otzaria_seforim.db.zst'),
      );
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/releases/latest')) {
          return http.Response(
            jsonEncode({
              'assets': [
                {'name': 'seforim.db.zst', 'browser_download_url': seforimUrl},
              ],
            }),
            200,
            headers: const {'content-type': 'application/json'},
          );
        }
        if (request.url.toString() == seforimUrl) {
          return http.Response.bytes(
            List.filled(100, 4),
            200,
            headers: const {'etag': 'seforim-v1'},
          );
        }
        if (request.url.host == 'github.com') {
          return http.Response.bytes(List.filled(10, 7), 200);
        }
        return http.Response('not found', 404);
      });

      final bloc = EmptyLibraryBloc(
        verifyDatabase: verifyFixtureDatabase,
        httpClient: client,
        defaultLibraryPathOverride: tempDir.path,
        extractCompressedDatabase:
            (
              archivePath,
              outputPath,
              onProgress, {
              required maxOutputBytes,
              isCancelled,
            }) async {
              if (path.basename(archivePath) == 'otzaria_seforim.db.zst') {
                throw PathAccessException(
                  outputPath,
                  const OSError('Operation not permitted', 1),
                  'Cannot open file',
                );
              }
              await File(outputPath).writeAsBytes(const [1], flush: true);
            },
        extractTarArchive: ignoreTarArchive,
      );
      addTearDown(bloc.close);
      final failed = bloc.stream.where((s) => s is EmptyLibraryError).first;
      bloc.add(DownloadLibraryRequested());
      await failed.timeout(const Duration(seconds: 5));
      expect(
        seforimTemp.existsSync(),
        isTrue,
        reason:
            'היעד אינו כתיב, הארכיון תקין — ניסיון חוזר לא צריך להוריד מחדש',
      );
    });

    test(
      '206 עם Content-Range מ-offset לא צפוי → בקשה שנייה בלי Range, קובץ תקין מ-0',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria-206-bogus-',
        );
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
        await _cleanDownloadTemps();
        addTearDown(_cleanDownloadTemps);
        await Settings.init(cacheProvider: MemoryCacheProvider());
        await Settings.setValue<String>(SettingsRepository.keyLibraryPath, '');
        await Settings.setValue<String>(
          SettingsRepository.keyLibraryFolderName,
          '',
        );

        const seforimUrl = 'https://example.com/releases/seforim.db.zst';
        // שריד חלקי 50 בייט + sidecar תואם → resume מנוסה, אך השרת מחזיר 206
        // מ-offset 30 (לא 50 ולא 0) — append היה פוגם, ולכן נדרשת הורדה מ-0.
        final seforimTemp = File(
          path.join(Directory.systemTemp.path, 'otzaria_seforim.db.zst'),
        );
        await seforimTemp.writeAsBytes(List.filled(50, 9), flush: true);
        await File(
          '${seforimTemp.path}.resume',
        ).writeAsString('seforim-v1|100\nseforim-v1', flush: true);

        final seforimGetRanges = <String?>[];
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/releases/latest')) {
            return http.Response(
              jsonEncode({
                'assets': [
                  {
                    'name': 'seforim.db.zst',
                    'browser_download_url': seforimUrl,
                  },
                ],
              }),
              200,
              headers: const {'content-type': 'application/json'},
            );
          }
          if (request.url.toString() == seforimUrl) {
            if (request.method == 'HEAD') {
              return http.Response.bytes(
                List.filled(100, 0),
                200,
                headers: const {'etag': 'seforim-v1'},
              );
            }
            seforimGetRanges.add(request.headers['range']);
            if (request.headers['range'] != null) {
              // 206 מ-offset שגוי — הקוד חייב לנקז, למחוק ולנסות מ-0.
              return http.Response.bytes(
                List.filled(70, 1),
                206,
                headers: const {'content-range': 'bytes 30-99/100'},
              );
            }
            return http.Response.bytes(List.filled(100, 7), 200);
          }
          if (request.url.host == 'github.com') {
            return http.Response.bytes(List.filled(10, 7), 200);
          }
          return http.Response('not found', 404);
        });

        List<int>? seforimArchiveBytes;
        final bloc = EmptyLibraryBloc(
          verifyDatabase: verifyFixtureDatabase,
          httpClient: client,
          downloadSpaceChecker: (_) async => null,
          defaultLibraryPathOverride: tempDir.path,
          extractCompressedDatabase:
              (
                archivePath,
                outputPath,
                onProgress, {
                required maxOutputBytes,
                isCancelled,
              }) async {
                if (path.basename(archivePath) == 'otzaria_seforim.db.zst') {
                  seforimArchiveBytes = await File(archivePath).readAsBytes();
                }
                await File(outputPath).writeAsBytes(const [1], flush: true);
              },
          extractTarArchive: ignoreTarArchive,
        );
        addTearDown(bloc.close);

        final done = bloc.stream
            .where((s) => s is EmptyLibraryDirectorySelected)
            .first;
        bloc.add(DownloadLibraryRequested());
        await done.timeout(const Duration(seconds: 5));

        expect(seforimGetRanges, [
          'bytes=50-',
          null,
        ], reason: 'ניסיון resume ואז בקשה שנייה בלי Range');
        expect(seforimArchiveBytes, hasLength(100));
        expect(
          seforimArchiveBytes!.every((b) => b == 7),
          isTrue,
          reason: 'הקובץ נכתב מ-0 מהגוף השלם, בלי צירוף לשריד הישן',
        );
      },
    );

    test(
      'temp חלקי + זהות שהשתנתה → מוחקים ומורידים מחדש מ-0 (בלי Range)',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria-identity-change-',
        );
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
        await _cleanDownloadTemps();
        addTearDown(_cleanDownloadTemps);
        await Settings.init(cacheProvider: MemoryCacheProvider());
        await Settings.setValue<String>(SettingsRepository.keyLibraryPath, '');
        await Settings.setValue<String>(
          SettingsRepository.keyLibraryFolderName,
          '',
        );

        const seforimUrl = 'https://example.com/releases/seforim.db.zst';
        // שריד חלקי מגרסה ישנה (sidecar עם etag ישן) → השרת מפרסם etag חדש,
        // ולכן יש למחוק את השריד ולהוריד את הגרסה החדשה מ-0.
        final seforimTemp = File(
          path.join(Directory.systemTemp.path, 'otzaria_seforim.db.zst'),
        );
        await seforimTemp.writeAsBytes(List.filled(50, 9), flush: true);
        await File(
          '${seforimTemp.path}.resume',
        ).writeAsString('seforim-OLD|100\nseforim-OLD', flush: true);

        final seforimGetRanges = <String?>[];
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/releases/latest')) {
            return http.Response(
              jsonEncode({
                'assets': [
                  {
                    'name': 'seforim.db.zst',
                    'browser_download_url': seforimUrl,
                  },
                ],
              }),
              200,
              headers: const {'content-type': 'application/json'},
            );
          }
          if (request.url.toString() == seforimUrl) {
            if (request.method == 'HEAD') {
              return http.Response.bytes(
                List.filled(100, 0),
                200,
                headers: const {'etag': 'seforim-NEW'},
              );
            }
            seforimGetRanges.add(request.headers['range']);
            return http.Response.bytes(List.filled(100, 5), 200);
          }
          if (request.url.host == 'github.com') {
            return http.Response.bytes(List.filled(10, 7), 200);
          }
          return http.Response('not found', 404);
        });

        List<int>? seforimArchiveBytes;
        final bloc = EmptyLibraryBloc(
          verifyDatabase: verifyFixtureDatabase,
          httpClient: client,
          downloadSpaceChecker: (_) async => null,
          defaultLibraryPathOverride: tempDir.path,
          extractCompressedDatabase:
              (
                archivePath,
                outputPath,
                onProgress, {
                required maxOutputBytes,
                isCancelled,
              }) async {
                if (path.basename(archivePath) == 'otzaria_seforim.db.zst') {
                  seforimArchiveBytes = await File(archivePath).readAsBytes();
                }
                await File(outputPath).writeAsBytes(const [1], flush: true);
              },
          extractTarArchive: ignoreTarArchive,
        );
        addTearDown(bloc.close);

        final done = bloc.stream
            .where((s) => s is EmptyLibraryDirectorySelected)
            .first;
        bloc.add(DownloadLibraryRequested());
        await done.timeout(const Duration(seconds: 5));

        expect(seforimGetRanges, [
          null,
        ], reason: 'זהות שונה → השריד נמחק והורדה מ-0 בלי Range');
        expect(seforimArchiveBytes, hasLength(100));
        expect(
          seforimArchiveBytes!.every((b) => b == 5),
          isTrue,
          reason: 'התקבל התוכן החדש, לא שריד הגרסה הישנה',
        );
      },
    );

    test(
      '206 בלי Content-Range → בקשה שנייה בלי Range, קובץ תקין מ-0',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria-206-nocr-',
        );
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
        await _cleanDownloadTemps();
        addTearDown(_cleanDownloadTemps);
        await Settings.init(cacheProvider: MemoryCacheProvider());
        await Settings.setValue<String>(SettingsRepository.keyLibraryPath, '');
        await Settings.setValue<String>(
          SettingsRepository.keyLibraryFolderName,
          '',
        );

        const seforimUrl = 'https://example.com/releases/seforim.db.zst';
        // שריד חלקי 50 בייט + sidecar תואם → resume מנוסה, אך השרת מחזיר 206 ללא
        // Content-Range — offset הגוף לא מאומת, ולכן נדרשת הורדה מ-0.
        final seforimTemp = File(
          path.join(Directory.systemTemp.path, 'otzaria_seforim.db.zst'),
        );
        await seforimTemp.writeAsBytes(List.filled(50, 9), flush: true);
        await File(
          '${seforimTemp.path}.resume',
        ).writeAsString('seforim-v1|100\nseforim-v1', flush: true);

        final seforimGetRanges = <String?>[];
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/releases/latest')) {
            return http.Response(
              jsonEncode({
                'assets': [
                  {
                    'name': 'seforim.db.zst',
                    'browser_download_url': seforimUrl,
                  },
                ],
              }),
              200,
              headers: const {'content-type': 'application/json'},
            );
          }
          if (request.url.toString() == seforimUrl) {
            if (request.method == 'HEAD') {
              return http.Response.bytes(
                List.filled(100, 0),
                200,
                headers: const {'etag': 'seforim-v1'},
              );
            }
            seforimGetRanges.add(request.headers['range']);
            if (request.headers['range'] != null) {
              // 206 ללא Content-Range — הקוד חייב לנקז, למחוק ולנסות מ-0.
              return http.Response.bytes(List.filled(50, 1), 206);
            }
            return http.Response.bytes(List.filled(100, 7), 200);
          }
          if (request.url.host == 'github.com') {
            return http.Response.bytes(List.filled(10, 7), 200);
          }
          return http.Response('not found', 404);
        });

        List<int>? seforimArchiveBytes;
        final bloc = EmptyLibraryBloc(
          verifyDatabase: verifyFixtureDatabase,
          httpClient: client,
          downloadSpaceChecker: (_) async => null,
          defaultLibraryPathOverride: tempDir.path,
          extractCompressedDatabase:
              (
                archivePath,
                outputPath,
                onProgress, {
                required maxOutputBytes,
                isCancelled,
              }) async {
                if (path.basename(archivePath) == 'otzaria_seforim.db.zst') {
                  seforimArchiveBytes = await File(archivePath).readAsBytes();
                }
                await File(outputPath).writeAsBytes(const [1], flush: true);
              },
          extractTarArchive: ignoreTarArchive,
        );
        addTearDown(bloc.close);

        final done = bloc.stream
            .where((s) => s is EmptyLibraryDirectorySelected)
            .first;
        bloc.add(DownloadLibraryRequested());
        await done.timeout(const Duration(seconds: 5));

        expect(seforimGetRanges, [
          'bytes=50-',
          null,
        ], reason: 'ניסיון resume ואז בקשה שנייה בלי Range');
        expect(seforimArchiveBytes, hasLength(100));
        expect(
          seforimArchiveBytes!.every((b) => b == 7),
          isTrue,
          reason: 'הקובץ נכתב מ-0 מהגוף השלם, בלי צירוף לשריד הישן',
        );
      },
    );

    test('בקשת resume נושאת If-Range כשה-etag חזק', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'otzaria-ifrange-strong-',
      );
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      await _cleanDownloadTemps();
      addTearDown(_cleanDownloadTemps);
      await Settings.init(cacheProvider: MemoryCacheProvider());
      await Settings.setValue<String>(SettingsRepository.keyLibraryPath, '');
      await Settings.setValue<String>(
        SettingsRepository.keyLibraryFolderName,
        '',
      );

      const seforimUrl = 'https://example.com/releases/seforim.db.zst';
      final seforimTemp = File(
        path.join(Directory.systemTemp.path, 'otzaria_seforim.db.zst'),
      );
      await seforimTemp.writeAsBytes(List.filled(50, 9), flush: true);
      await File(
        '${seforimTemp.path}.resume',
      ).writeAsString('seforim-v1|100\nseforim-v1', flush: true);

      String? seforimIfRange;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/releases/latest')) {
          return http.Response(
            jsonEncode({
              'assets': [
                {'name': 'seforim.db.zst', 'browser_download_url': seforimUrl},
              ],
            }),
            200,
            headers: const {'content-type': 'application/json'},
          );
        }
        if (request.url.toString() == seforimUrl) {
          if (request.method == 'HEAD') {
            return http.Response.bytes(
              List.filled(100, 0),
              200,
              headers: const {'etag': 'seforim-v1'},
            );
          }
          seforimIfRange = request.headers['if-range'];
          return http.Response.bytes(
            List.filled(50, 2),
            206,
            headers: const {'content-range': 'bytes 50-99/100'},
          );
        }
        if (request.url.host == 'github.com') {
          return http.Response.bytes(List.filled(10, 7), 200);
        }
        return http.Response('not found', 404);
      });

      final bloc = EmptyLibraryBloc(
        verifyDatabase: verifyFixtureDatabase,
        httpClient: client,
        defaultLibraryPathOverride: tempDir.path,
        extractCompressedDatabase:
            (
              archivePath,
              outputPath,
              onProgress, {
              required maxOutputBytes,
              isCancelled,
            }) async {
              await File(outputPath).writeAsBytes(const [1], flush: true);
            },
        extractTarArchive: ignoreTarArchive,
      );
      addTearDown(bloc.close);

      final done = bloc.stream
          .where((s) => s is EmptyLibraryDirectorySelected)
          .first;
      bloc.add(DownloadLibraryRequested());
      await done.timeout(const Duration(seconds: 5));

      expect(
        seforimIfRange,
        'seforim-v1',
        reason: 'etag חזק → If-Range נשלח יחד עם Range',
      );
    });

    test('שריד עם etag חלש נמחק ומורד מחדש בלי Range/If-Range', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'otzaria-ifrange-weak-',
      );
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      await _cleanDownloadTemps();
      addTearDown(_cleanDownloadTemps);
      await Settings.init(cacheProvider: MemoryCacheProvider());
      await Settings.setValue<String>(SettingsRepository.keyLibraryPath, '');
      await Settings.setValue<String>(
        SettingsRepository.keyLibraryFolderName,
        '',
      );

      const seforimUrl = 'https://example.com/releases/seforim.db.zst';
      const weakEtag = 'W/"seforim-v1"';
      final seforimTemp = File(
        path.join(Directory.systemTemp.path, 'otzaria_seforim.db.zst'),
      );
      await seforimTemp.writeAsBytes(List.filled(50, 9), flush: true);
      await File(
        '${seforimTemp.path}.resume',
      ).writeAsString('$weakEtag|100\n$weakEtag', flush: true);

      String? seforimRange;
      String? seforimIfRange;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/releases/latest')) {
          return http.Response(
            jsonEncode({
              'assets': [
                {'name': 'seforim.db.zst', 'browser_download_url': seforimUrl},
              ],
            }),
            200,
            headers: const {'content-type': 'application/json'},
          );
        }
        if (request.url.toString() == seforimUrl) {
          if (request.method == 'HEAD') {
            return http.Response.bytes(
              List.filled(100, 0),
              200,
              headers: const {'etag': weakEtag},
            );
          }
          seforimRange = request.headers['range'];
          seforimIfRange = request.headers['if-range'];
          return http.Response.bytes(List.filled(100, 2), 200);
        }
        if (request.url.host == 'github.com') {
          return http.Response.bytes(List.filled(10, 7), 200);
        }
        return http.Response('not found', 404);
      });

      final bloc = EmptyLibraryBloc(
        verifyDatabase: verifyFixtureDatabase,
        httpClient: client,
        defaultLibraryPathOverride: tempDir.path,
        extractCompressedDatabase:
            (
              archivePath,
              outputPath,
              onProgress, {
              required maxOutputBytes,
              isCancelled,
            }) async {
              await File(outputPath).writeAsBytes(const [1], flush: true);
            },
        extractTarArchive: ignoreTarArchive,
      );
      addTearDown(bloc.close);

      final done = bloc.stream
          .where((s) => s is EmptyLibraryDirectorySelected)
          .first;
      bloc.add(DownloadLibraryRequested());
      await done.timeout(const Duration(seconds: 5));

      expect(seforimRange, isNull, reason: 'אין resume ללא validator חזק');
      expect(seforimIfRange, isNull, reason: 'etag חלש אינו חוקי ב-If-Range');
    });
    test('שרת מחזיר 200 ל-If-Range (הקובץ השתנה) → התחלה נקייה מ-0', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'otzaria-ifrange-200-',
      );
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      await _cleanDownloadTemps();
      addTearDown(_cleanDownloadTemps);
      await Settings.init(cacheProvider: MemoryCacheProvider());
      await Settings.setValue<String>(SettingsRepository.keyLibraryPath, '');
      await Settings.setValue<String>(
        SettingsRepository.keyLibraryFolderName,
        '',
      );

      const seforimUrl = 'https://example.com/releases/seforim.db.zst';
      final seforimTemp = File(
        path.join(Directory.systemTemp.path, 'otzaria_seforim.db.zst'),
      );
      await seforimTemp.writeAsBytes(List.filled(50, 9), flush: true);
      await File(
        '${seforimTemp.path}.resume',
      ).writeAsString('seforim-v1|100\nseforim-v1', flush: true);

      String? seforimIfRange;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/releases/latest')) {
          return http.Response(
            jsonEncode({
              'assets': [
                {'name': 'seforim.db.zst', 'browser_download_url': seforimUrl},
              ],
            }),
            200,
            headers: const {'content-type': 'application/json'},
          );
        }
        if (request.url.toString() == seforimUrl) {
          if (request.method == 'HEAD') {
            return http.Response.bytes(
              List.filled(100, 0),
              200,
              headers: const {'etag': 'seforim-v1'},
            );
          }
          seforimIfRange = request.headers['if-range'];
          // הקובץ המרוחק השתנה — If-Range גורם ל-200 עם הגוף המלא מ-0.
          return http.Response.bytes(List.filled(100, 3), 200);
        }
        if (request.url.host == 'github.com') {
          return http.Response.bytes(List.filled(10, 7), 200);
        }
        return http.Response('not found', 404);
      });

      int? seforimArchiveLen;
      int? seforimFirstByte;
      final bloc = EmptyLibraryBloc(
        verifyDatabase: verifyFixtureDatabase,
        httpClient: client,
        defaultLibraryPathOverride: tempDir.path,
        extractCompressedDatabase:
            (
              archivePath,
              outputPath,
              onProgress, {
              required maxOutputBytes,
              isCancelled,
            }) async {
              if (path.basename(archivePath) == 'otzaria_seforim.db.zst') {
                final bytes = await File(archivePath).readAsBytes();
                seforimArchiveLen = bytes.length;
                seforimFirstByte = bytes.first;
              }
              await File(outputPath).writeAsBytes(const [1], flush: true);
            },
        extractTarArchive: ignoreTarArchive,
      );
      addTearDown(bloc.close);

      final done = bloc.stream
          .where((s) => s is EmptyLibraryDirectorySelected)
          .first;
      bloc.add(DownloadLibraryRequested());
      await done.timeout(const Duration(seconds: 5));

      expect(seforimIfRange, 'seforim-v1');
      // התחלה נקייה: 100 בייט מהגוף החדש בלבד (לא צירוף לשריד).
      expect(seforimArchiveLen, 100);
      expect(seforimFirstByte, 3);
    });

    test(
      'DownloadLibraryRequested עם targetPath מוריד אל היעד ולא לברירת המחדל',
      () async {
        final defaultDir = await Directory.systemTemp.createTemp(
          'otzaria-dl-default-',
        );
        final targetDir = await Directory.systemTemp.createTemp(
          'otzaria-dl-target-',
        );
        addTearDown(() async {
          for (final d in [defaultDir, targetDir]) {
            if (await d.exists()) await d.delete(recursive: true);
          }
        });

        await Settings.init(cacheProvider: MemoryCacheProvider());
        await Settings.setValue<String>(SettingsRepository.keyLibraryPath, '');

        final client = MockClient((request) async {
          if (request.url.path.endsWith('/releases/latest')) {
            return http.Response(
              jsonEncode({
                'assets': [
                  {
                    'name': 'seforim.db.zst',
                    'browser_download_url':
                        'https://example.com/releases/seforim.db.zst',
                  },
                ],
              }),
              200,
              headers: const {'content-type': 'application/json'},
            );
          }
          if (request.url.toString() ==
              'https://example.com/releases/seforim.db.zst') {
            return http.Response.bytes(utf8.encode('db'), 200);
          }
          if (request.url.host == 'github.com' &&
              request.url.path.endsWith('talmud_bavli_latest.tar.zst')) {
            return http.Response.bytes(utf8.encode('talmud'), 200);
          }
          if (request.url.host == 'github.com' &&
              request.url.path.endsWith('otzar-HB_catalog.db.zst')) {
            return http.Response.bytes(utf8.encode('catalog'), 200);
          }
          return http.Response('not found', 404);
        });

        final bloc = EmptyLibraryBloc(
          verifyDatabase: verifyFixtureDatabase,
          httpClient: client,
          defaultLibraryPathOverride: defaultDir.path,
          extractCompressedDatabase:
              (
                archivePath,
                outputPath,
                onProgress, {
                required maxOutputBytes,
                isCancelled,
              }) async {
                await File(outputPath).writeAsBytes(const [1], flush: true);
              },
          extractTarArchive: ignoreTarArchive,
        );
        addTearDown(bloc.close);

        final selectedFuture = bloc.stream
            .where((s) => s is EmptyLibraryDirectorySelected)
            .cast<EmptyLibraryDirectorySelected>()
            .first;

        bloc.add(DownloadLibraryRequested(targetPath: targetDir.path));

        final selected = await selectedFuture.timeout(
          const Duration(seconds: 5),
        );

        expect(selected.selectedPath, targetDir.path);
        expect(
          Settings.getValue<String>(SettingsRepository.keyLibraryPath),
          targetDir.path,
        );
      },
    );

    test(
      'UpdateLibraryRequested מוריד DB חדש ומוחק את הגיבוי בהצלחה',
      () async {
        DbReadWorker.corruptDatabaseDetected.value = true;
        addTearDown(() => DbReadWorker.corruptDatabaseDetected.value = false);
        final libDir = await Directory.systemTemp.createTemp(
          'otzaria-update-lib-',
        );
        addTearDown(() async {
          if (await libDir.exists()) await libDir.delete(recursive: true);
        });

        final dbName = DatabaseConstants.databaseFileName;
        await File(path.join(libDir.path, dbName)).writeAsString('old-db');

        await Settings.init(cacheProvider: MemoryCacheProvider());
        await Settings.setValue<String>(
          SettingsRepository.keyLibraryPath,
          libDir.path,
        );

        final bloc = _updateBloc(() => 'new-db');
        addTearDown(bloc.close);

        final selectedFuture = bloc.stream
            .where((s) => s is EmptyLibraryDirectorySelected)
            .cast<EmptyLibraryDirectorySelected>()
            .first;

        final updated = bloc.update(
          UpdateLibraryRequested(
            targetPath: libDir.path,
            existingLibraryPath: libDir.path,
          ),
        );

        await Future.wait([
          selectedFuture,
          updated,
        ]).timeout(const Duration(seconds: 5));

        // הקובץ החדש הוחלף במקום הישן, והגיבוי הזמני נמחק.
        expect(
          await File(path.join(libDir.path, dbName)).readAsString(),
          'new-db',
        );
        expect(
          Directory(EmptyLibraryBloc.dbBackupDirPath).existsSync(),
          isFalse,
        );
        expect(DbReadWorker.corruptDatabaseDetected.value, isFalse);
      },
    );

    group('promoteStagedImport', () {
      final dbName = DatabaseConstants.databaseFileName;
      late Directory staging;
      late Directory target;

      setUp(() async {
        staging = await Directory.systemTemp.createTemp('otzaria-staging-');
        target = await Directory.systemTemp.createTemp('otzaria-target-');
      });
      tearDown(() async {
        for (final d in [staging, target]) {
          if (await d.exists()) await d.delete(recursive: true);
        }
      });

      test(
        'דורס התנגשות שם, ממזג תיקיות מקוננות ומשמר קבצים שרק ביעד',
        () async {
          await File(
            path.join(staging.path, 'lexical.db'),
          ).writeAsString('new');
          await Directory(
            path.join(staging.path, 'talmud', 'shas'),
          ).create(recursive: true);
          await File(
            path.join(staging.path, 'talmud', 'shas', 'brachot.txt'),
          ).writeAsString('new-brachot');
          await File(path.join(staging.path, dbName)).writeAsString('new-db');

          await File(path.join(target.path, 'lexical.db')).writeAsString('old');
          await Directory(
            path.join(target.path, 'talmud', 'shas'),
          ).create(recursive: true);
          await File(
            path.join(target.path, 'talmud', 'shas', 'brachot.txt'),
          ).writeAsString('old-brachot');
          await File(
            path.join(target.path, 'talmud', 'keep.txt'),
          ).writeAsString('mine');
          await File(path.join(target.path, dbName)).writeAsString('old-db');
          await File(
            path.join(target.path, '$dbName-wal'),
          ).writeAsString('wal');

          await EmptyLibraryBloc.promoteStagedImport(staging.path, target.path);

          String read(List<String> parts) => File(
            path.join(target.path, path.joinAll(parts)),
          ).readAsStringSync();
          expect(read(['lexical.db']), 'new');
          expect(read(['talmud', 'shas', 'brachot.txt']), 'new-brachot');
          expect(read(['talmud', 'keep.txt']), 'mine');
          expect(read([dbName]), 'new-db');
          // לוואי ישן של ה-DB שהוחלף היה מבלבל את SQLite — נמחק.
          expect(
            File(path.join(target.path, '$dbName-wal')).existsSync(),
            isFalse,
          );
          expect(staging.listSync(), isEmpty);
        },
      );

      test('מילון חדש ב-ZIP מבטל עותק ממתין ישן לפני פתיחה ללא רשת', () async {
        final dest = path.join(target.path, 'lexical.db');
        await File(path.join(staging.path, 'lexical.db')).writeAsString('new');
        await File(dest).writeAsString('old');
        await File('$dest.next').writeAsString('staged-old');
        await File('$dest.next.version').writeAsString('old-digest');

        await EmptyLibraryBloc.promoteStagedImport(staging.path, target.path);
        await MagicDictionaryDownloader.installStagedBeforeAttach(dest);

        expect(await File(dest).readAsString(), 'new');
        expect(
          await File('$dest.version').readAsString(),
          sha256.convert(utf8.encode('new')).toString(),
        );
        expect(File('$dest.next').existsSync(), isFalse);
        expect(File('$dest.next.version').existsSync(), isFalse);
      });

      test('ZIP בלי מילון אינו מבטל עותק ממתין תקין', () async {
        final dest = path.join(target.path, 'lexical.db');
        await File(path.join(staging.path, dbName)).writeAsString('new-db');
        await File(dest).writeAsString('old');
        await File('$dest.next').writeAsString('staged-new');
        await File('$dest.next.version').writeAsString('new-digest');

        await EmptyLibraryBloc.promoteStagedImport(staging.path, target.path);

        expect(await File('$dest.next').readAsString(), 'staged-new');
        expect(await File('$dest.next.version').readAsString(), 'new-digest');
        await MagicDictionaryDownloader.installStagedBeforeAttach(dest);
        expect(await File(dest).readAsString(), 'staged-new');
      });

      test('כשל בייבוא ZIP לפני העברת קבצים אינו מבטל עותק ממתין', () async {
        final dest = path.join(target.path, 'lexical.db');
        await File(dest).writeAsString('old');
        await File('$dest.next').writeAsString('staged-new');
        await File('$dest.next.version').writeAsString('new-digest');
        await staging.delete();

        await expectLater(
          EmptyLibraryBloc.promoteStagedImport(staging.path, target.path),
          throwsA(isA<FileSystemException>()),
        );

        expect(await File(dest).readAsString(), 'old');
        expect(await File('$dest.next').readAsString(), 'staged-new');
        expect(await File('$dest.next.version').readAsString(), 'new-digest');
      });

      test('בלי seforim.db בביניים — שאר הפריטים עוברים והיעד נשמר', () async {
        await File(path.join(staging.path, 'lexical.db')).writeAsString('new');
        await File(path.join(target.path, dbName)).writeAsString('old-db');

        await EmptyLibraryBloc.promoteStagedImport(staging.path, target.path);

        expect(
          File(path.join(target.path, 'lexical.db')).readAsStringSync(),
          'new',
        );
        expect(
          File(path.join(target.path, dbName)).readAsStringSync(),
          'old-db',
        );
      });

      test('כשל בהעברת התוכן — ה-DB שביעד שלם, כי הוא עובר אחרון', () async {
        if (Platform.isWindows) return;
        await File(path.join(staging.path, dbName)).writeAsString('new-db');
        await Directory(path.join(staging.path, 'talmud')).create();
        await File(
          path.join(staging.path, 'talmud', 'a.txt'),
        ).writeAsString('new');
        final blocked = await Directory(
          path.join(target.path, 'talmud'),
        ).create();
        await File(path.join(target.path, dbName)).writeAsString('old-db');
        await Process.run('chmod', ['555', blocked.path]);
        addTearDown(() => Process.run('chmod', ['755', blocked.path]));
        try {
          File(path.join(blocked.path, 'probe')).writeAsStringSync('x');
          return; // ההרשאות אינן נאכפות (root) — אין מה לבדוק
        } catch (_) {}

        await expectLater(
          EmptyLibraryBloc.promoteStagedImport(staging.path, target.path),
          throwsA(isA<FileSystemException>()),
        );

        expect(
          File(path.join(target.path, dbName)).readAsStringSync(),
          'old-db',
        );
        expect(File(path.join(staging.path, dbName)).existsSync(), isTrue);
      });
    });

    group('גיבוי DB יתום מריצה שנהרגה', () {
      final dbName = DatabaseConstants.databaseFileName;

      // תיקיית temp פרטית לכל טסט: הגיבוי הוא שם קבוע אחד, וריצה שנהרגה
      // הייתה מותירה אותו לריצה הבאה.
      late Directory tempRoot;

      /// תיקיות גיבוי בכל שם שהוא (גם עם timestamp) — כדי לתפוס הצטברות.
      Iterable<Directory> backupDirs() => tempRoot
          .listSync()
          .whereType<Directory>()
          .where((d) => path.basename(d.path).startsWith('otzaria_db_backup'));

      Future<void> createOrphan(
        String content, {
        String? dirPath,
        DateTime? modified,
      }) async {
        final orphan = Directory(dirPath ?? EmptyLibraryBloc.dbBackupDirPath);
        await orphan.create(recursive: true);
        final db = File(path.join(orphan.path, dbName));
        await db.writeAsString(content);
        if (modified != null) await db.setLastModified(modified);
        await File(path.join(orphan.path, '$dbName-wal')).writeAsString('wal');
      }

      setUp(() async {
        tempRoot = await Directory.systemTemp.createTemp('otzaria-temp-root-');
        EmptyLibraryBloc.tempRootOverride = tempRoot.path;
      });
      tearDown(() async {
        EmptyLibraryBloc.tempRootOverride = null;
        if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
      });

      for (final lockDatabase in [true, false]) {
        test(
          'recovery אינו מוחק staging של פעולה נעולה: db=$lockDatabase',
          () async {
            final libDir = await Directory.systemTemp.createTemp(
              'active-recovery-',
            );
            final stagedDb = File(path.join(libDir.path, '$dbName.new'))
              ..writeAsStringSync('in-progress db');
            final stagedDir = Directory('${libDir.path}.import')..createSync();
            final stagedAsset = File(path.join(stagedDir.path, 'asset'))
              ..writeAsStringSync('in-progress asset');
            final lockPath = lockDatabase
                ? path.join(libDir.path, dbName)
                : path.join(tempRoot.path, 'library-acquisition');
            await withFileOperationLock(lockPath, () async {
              await expectLater(
                EmptyLibraryBloc.recoverOrphanedDbBackup(libDir.path),
                throwsA(isA<PatchDownloadException>()),
              );
              expect(stagedDb.readAsStringSync(), 'in-progress db');
              expect(stagedAsset.readAsStringSync(), 'in-progress asset');
            });
            await EmptyLibraryBloc.recoverOrphanedDbBackup(libDir.path);
            expect(stagedDb.existsSync(), isFalse);
            expect(stagedDir.existsSync(), isFalse);
          },
        );
      }

      test(
        'בעלייה: ספרייה בלי DB + יתום עם DB → ה-DB חוזר והיתום נעלם',
        () async {
          final libDir = await Directory.systemTemp.createTemp(
            'otzaria-orphan-',
          );
          addTearDown(() => libDir.delete(recursive: true));
          await createOrphan('orphaned-db');

          final recovery = EmptyLibraryBloc.recoverOrphanedDbBackup(
            libDir.path,
            onlyIfDbMissing: true,
          );
          final contextDuringRecovery = NativeIncidentContext.word;
          await recovery;

          expect(contextDuringRecovery & libraryUpdateBit, 0);
          expect(
            await File(path.join(libDir.path, dbName)).readAsString(),
            'orphaned-db',
          );
          expect(
            File(path.join(libDir.path, '$dbName-wal')).existsSync(),
            isTrue,
          );
          expect(backupDirs(), isEmpty);
        },
      );

      test(
        'בעלייה: גם תיקיות ישנות עם timestamp — ה-DB חוזר מהחדשה לפי mtime, '
        'הכול נמחק',
        () async {
          final libDir = await Directory.systemTemp.createTemp(
            'otzaria-orphan-',
          );
          addTearDown(() => libDir.delete(recursive: true));
          final tmp = tempRoot.path;
          final now = DateTime.now();
          // השם הנמוך ביותר מחזיק את הקובץ החדש ביותר — כדי לוודא שהבחירה
          // היא לפי mtime ולא לפי סדר השמות.
          await createOrphan(
            'newest-db',
            dirPath: path.join(tmp, 'otzaria_db_backup_100'),
            modified: now,
          );
          await createOrphan(
            'older-db',
            dirPath: path.join(tmp, 'otzaria_db_backup_900'),
            modified: now.subtract(const Duration(hours: 1)),
          );
          await createOrphan(
            'oldest-db',
            modified: now.subtract(const Duration(days: 1)),
          );

          await EmptyLibraryBloc.recoverOrphanedDbBackup(libDir.path);

          expect(
            await File(path.join(libDir.path, dbName)).readAsString(),
            'newest-db',
          );
          expect(backupDirs(), isEmpty);
        },
      );

      test(
        'בעלייה: ההחזרה נכשלת (יעד לא קיים) → אף גיבוי לא נמחק',
        () async {
          final tmp = tempRoot.path;
          final now = DateTime.now();
          await createOrphan(
            'newest-db',
            modified: now,
          );
          await createOrphan(
            'older-db',
            dirPath: path.join(tmp, 'otzaria_db_backup_1'),
            modified: now.subtract(const Duration(hours: 1)),
          );
          // תיקייה שאינה קיימת (כונן שהוסר) — ההזזה תזרוק.
          final missing = path.join(tmp, 'otzaria-missing-lib', 'books');

          await expectLater(
            EmptyLibraryBloc.recoverOrphanedDbBackup(missing),
            throwsA(isA<FileSystemException>()),
          );

          expect(backupDirs().length, 2);
        },
      );

      test(
        'בעלייה: `.new` חלקי אינו נחשב DB — היתום שורד וההחזרה מתבצעת',
        () async {
          final libDir = await Directory.systemTemp.createTemp(
            'otzaria-orphan-',
          );
          addTearDown(() => libDir.delete(recursive: true));
          await File(
            path.join(libDir.path, '$dbName.new'),
          ).writeAsString('partial');
          await createOrphan('orphaned-db');

          await EmptyLibraryBloc.recoverOrphanedDbBackup(libDir.path);

          expect(
            await File(path.join(libDir.path, dbName)).readAsString(),
            'orphaned-db',
          );
          expect(
            File(path.join(libDir.path, '$dbName.new')).existsSync(),
            isFalse,
          );
          expect(backupDirs(), isEmpty);
        },
      );

      test('בעלייה: תיקיית `.import` יתומה מייבוא שנקטע נמחקת', () async {
        final libDir = await Directory.systemTemp.createTemp('otzaria-orphan-');
        addTearDown(() => libDir.delete(recursive: true));
        await File(path.join(libDir.path, dbName)).writeAsString('good-db');
        final staging = Directory(EmptyLibraryBloc.stagingDirFor(libDir.path));
        addTearDown(() async {
          if (await staging.exists()) await staging.delete(recursive: true);
        });
        await staging.create(recursive: true);
        await File(path.join(staging.path, dbName)).writeAsString('partial');

        await EmptyLibraryBloc.recoverOrphanedDbBackup(libDir.path);

        expect(staging.existsSync(), isFalse);
        expect(
          await File(path.join(libDir.path, dbName)).readAsString(),
          'good-db',
        );
      });

      test(
        'עלייה (#3669): DB קיים → לא סורקים את temp, אבל `.new` ו-`.import` '
        'נמחקים',
        () async {
          final libDir = await Directory.systemTemp.createTemp(
            'otzaria-orphan-',
          );
          addTearDown(() => libDir.delete(recursive: true));
          await File(path.join(libDir.path, dbName)).writeAsString('good-db');
          await File(
            path.join(libDir.path, '$dbName.new'),
          ).writeAsString('partial');
          final staging = Directory(
            EmptyLibraryBloc.stagingDirFor(libDir.path),
          );
          addTearDown(() async {
            if (await staging.exists()) await staging.delete(recursive: true);
          });
          await staging.create(recursive: true);
          // תיקיית temp שאינה קיימת: כל סריקה שלה הייתה זורקת.
          EmptyLibraryBloc.tempRootOverride = path.join(
            tempRoot.path,
            'missing',
          );

          await EmptyLibraryBloc.recoverOrphanedDbBackup(
            libDir.path,
            onlyIfDbMissing: true,
          );

          expect(
            await File(path.join(libDir.path, dbName)).readAsString(),
            'good-db',
          );
          expect(
            File(path.join(libDir.path, '$dbName.new')).existsSync(),
            isFalse,
          );
          expect(staging.existsSync(), isFalse);
        },
      );

      test(
        'עלייה (#3669): DB קיים → הגיבוי בשם הקבוע נמחק, שם ישן נשאר '
        'לגיבוי הבא',
        () async {
          final libDir = await Directory.systemTemp.createTemp(
            'otzaria-orphan-',
          );
          addTearDown(() => libDir.delete(recursive: true));
          await File(path.join(libDir.path, dbName)).writeAsString('good-db');
          await createOrphan('stale-db');
          final legacy = path.join(tempRoot.path, 'otzaria_db_backup_1');
          await createOrphan('legacy-db', dirPath: legacy);

          await EmptyLibraryBloc.recoverOrphanedDbBackup(
            libDir.path,
            onlyIfDbMissing: true,
          );

          expect(
            await File(path.join(libDir.path, dbName)).readAsString(),
            'good-db',
          );
          expect(backupDirs().map((d) => d.path), [legacy]);
        },
      );

      test('עלייה (#3669): DB חסר → ה-DB חוזר מהגיבוי היתום', () async {
        final libDir = await Directory.systemTemp.createTemp('otzaria-orphan-');
        addTearDown(() => libDir.delete(recursive: true));
        await createOrphan('orphaned-db');

        await EmptyLibraryBloc.recoverOrphanedDbBackup(
          libDir.path,
          onlyIfDbMissing: true,
        );

        expect(
          await File(path.join(libDir.path, dbName)).readAsString(),
          'orphaned-db',
        );
        expect(backupDirs(), isEmpty);
      });

      test(
        'לפני גיבוי: יתום כשיש DB תקין בספרייה → היתום נמחק וה-DB לא נדרס',
        () async {
          final libDir = await Directory.systemTemp.createTemp(
            'otzaria-orphan-',
          );
          addTearDown(() => libDir.delete(recursive: true));
          await File(path.join(libDir.path, dbName)).writeAsString('good-db');
          await createOrphan('stale-db');

          await EmptyLibraryBloc.recoverOrphanedDbBackup(libDir.path);

          expect(
            await File(path.join(libDir.path, dbName)).readAsString(),
            'good-db',
          );
          expect(backupDirs(), isEmpty);
        },
      );

      test(
        'עדכון אחרי ריצה שנהרגה: ה-DB היתום משוחזר, מגובה שוב, ולא מצטבר',
        () async {
          final libDir = await Directory.systemTemp.createTemp(
            'otzaria-orphan-',
          );
          addTearDown(() async {
            if (await libDir.exists()) await libDir.delete(recursive: true);
          });
          // הריצה הקודמת נהרגה אחרי ההזזה: הספרייה ריקה, ה-DB בגיבוי.
          await createOrphan('old-db');
          // ההורדה תיכשל, והגיבוי (שהוא ה-DB היתום) חייב לחזור.
          String? served;
          await Settings.init(cacheProvider: MemoryCacheProvider());
          await Settings.setValue<String>(
            SettingsRepository.keyLibraryPath,
            libDir.path,
          );
          final bloc = _updateBloc(() => served);
          addTearDown(bloc.close);
          final errorFuture = bloc.stream
              .where((s) => s is EmptyLibraryError)
              .first;

          final failedUpdate = bloc.update(
            UpdateLibraryRequested(
              targetPath: libDir.path,
              existingLibraryPath: libDir.path,
            ),
          );
          await Future.wait([
            errorFuture,
            failedUpdate,
          ]).timeout(const Duration(seconds: 5));

          expect(
            await File(path.join(libDir.path, dbName)).readAsString(),
            'old-db',
          );
          expect(backupDirs(), isEmpty);

          // ריצה שנייה שנהרגה שוב (יתום לצד DB תקין) ואחריה עדכון מוצלח —
          // לא נשארת אף תיקיית גיבוי, לא ישנה ולא חדשה.
          await createOrphan('stale-db');
          served = 'new-db';
          final selectedFuture = bloc.stream
              .where((s) => s is EmptyLibraryDirectorySelected)
              .first;
          final updated = bloc.update(
            UpdateLibraryRequested(
              targetPath: libDir.path,
              existingLibraryPath: libDir.path,
            ),
          );
          await Future.wait([
            selectedFuture,
            updated,
          ]).timeout(const Duration(seconds: 5));

          expect(
            await File(path.join(libDir.path, dbName)).readAsString(),
            'new-db',
          );
          expect(backupDirs(), isEmpty);
        },
      );
    });

    test(
      'UpdateLibraryRequested משחזר את הגיבוי כשההורדה נכשלת',
      () async {
        DbReadWorker.corruptDatabaseDetected.value = true;
        addTearDown(() => DbReadWorker.corruptDatabaseDetected.value = false);
        final libDir = await Directory.systemTemp.createTemp(
          'otzaria-update-lib2-',
        );
        addTearDown(() async {
          if (await libDir.exists()) await libDir.delete(recursive: true);
        });

        final dbName = DatabaseConstants.databaseFileName;
        await File(path.join(libDir.path, dbName)).writeAsString('old-db');

        await Settings.init(cacheProvider: MemoryCacheProvider());
        await Settings.setValue<String>(
          SettingsRepository.keyLibraryPath,
          libDir.path,
        );

        final bloc = _updateBloc(() => null);
        addTearDown(bloc.close);

        final errorFuture = bloc.stream
            .where((s) => s is EmptyLibraryError)
            .cast<EmptyLibraryError>()
            .first;

        final updated = bloc.update(
          UpdateLibraryRequested(
            targetPath: libDir.path,
            existingLibraryPath: libDir.path,
          ),
        );

        await Future.wait([
          errorFuture,
          updated,
        ]).timeout(const Duration(seconds: 5));

        expect(DbReadWorker.corruptDatabaseDetected.value, isTrue);
        // הקובץ הישן שוחזר, והגיבוי נוקה.
        expect(
          await File(path.join(libDir.path, dbName)).readAsString(),
          'old-db',
        );
        expect(
          Directory(EmptyLibraryBloc.dbBackupDirPath).existsSync(),
          isFalse,
        );
      },
    );

    test(
      'הגיבוי יושב ליד המסד ועובר ב-rename בלבד, בלי עותק בתיקייה הזמנית',
      () async {
        final libDir = await Directory.systemTemp.createTemp(
          'otzaria-backup-next-to-db-',
        );
        addTearDown(() async {
          if (await libDir.exists()) await libDir.delete(recursive: true);
        });
        final dbName = DatabaseConstants.databaseFileName;
        final db = File(path.join(libDir.path, dbName));
        await db.writeAsString('old-db');
        // rename שומר את זמן השינוי; העתקה יוצרת קובץ חדש.
        final modified = DateTime(2020, 1, 2);
        await db.setLastModified(modified);
        await Settings.init(cacheProvider: MemoryCacheProvider());
        await Settings.setValue<String>(
          SettingsRepository.keyLibraryPath,
          libDir.path,
        );
        final backup = File(
          path.join(libDir.path, '.otzaria_db_backup', dbName),
        );
        DateTime? backupModified;
        List<String>? tempBackups;
        final bloc = _updateBloc(() {
          backupModified = backup.existsSync()
              ? backup.lastModifiedSync()
              : null;
          tempBackups = [
            for (final entry in isolatedTemp.listSync())
              if (path.basename(entry.path).startsWith('otzaria_db_backup'))
                entry.path,
          ];
          return null;
        });
        addTearDown(bloc.close);
        final errorFuture = bloc.stream.firstWhere(
          (s) => s is EmptyLibraryError,
        );

        await Future.wait([
          errorFuture,
          bloc.update(
            UpdateLibraryRequested(
              targetPath: libDir.path,
              existingLibraryPath: libDir.path,
            ),
          ),
        ]).timeout(const Duration(seconds: 5));

        expect(backupModified, modified);
        expect(tempBackups, isEmpty);
        expect(await db.readAsString(), 'old-db');
        expect(await db.lastModified(), modified);
        expect(backup.parent.existsSync(), isFalse);
      },
    );

    test('בעלייה: גיבוי יתום ליד המסד חוזר כשהמסד חסר', () async {
      final libDir = await Directory.systemTemp.createTemp(
        'otzaria-orphan-next-to-db-',
      );
      addTearDown(() => libDir.delete(recursive: true));
      final dbName = DatabaseConstants.databaseFileName;
      final orphan = Directory(path.join(libDir.path, '.otzaria_db_backup'));
      await orphan.create();
      await File(path.join(orphan.path, dbName)).writeAsString('orphaned-db');
      await File(path.join(orphan.path, '$dbName-wal')).writeAsString('wal');

      await EmptyLibraryBloc.recoverOrphanedDbBackup(
        libDir.path,
        onlyIfDbMissing: true,
      );

      expect(
        await File(path.join(libDir.path, dbName)).readAsString(),
        'orphaned-db',
      );
      expect(File(path.join(libDir.path, '$dbName-wal')).existsSync(), isTrue);
      expect(orphan.existsSync(), isFalse);
    });

    test(
      'StorageLocationSelected שומר את שורש הספרייה ומרענן מצב התחלה',
      () async {
        await Settings.init(cacheProvider: MemoryCacheProvider());

        final bloc = EmptyLibraryBloc();
        addTearDown(bloc.close);

        const sdRoot = '/storage/ABCD-1234/Android/data/pkg/files';
        final done = bloc.stream
            .where(
              (s) =>
                  s is EmptyLibraryInitial &&
                  Settings.getValue<String>(
                        SettingsRepository.keyAndroidLibraryRoot,
                      ) ==
                      sdRoot,
            )
            .first;
        bloc.add(StorageLocationSelected(sdRoot));
        await done.timeout(const Duration(seconds: 5));

        expect(
          Settings.getValue<String>(SettingsRepository.keyAndroidLibraryRoot),
          sdRoot,
        );
      },
    );

    test(
      'משתמש בכתובות DB קטלוג ומילון ואינו מוריד תלמוד בבלי',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'otzaria-exact-urls-',
        );
        final lexicalPath = path.join(tempDir.path, 'lexical.db');
        await File('$lexicalPath.next').writeAsString('staged-old');
        await File('$lexicalPath.next.version').writeAsString('old-digest');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
        await _cleanDownloadTemps();
        addTearDown(_cleanDownloadTemps);
        await Settings.init(cacheProvider: MemoryCacheProvider());
        await Settings.setValue<String>(SettingsRepository.keyLibraryPath, '');
        await Settings.setValue<String>(
          SettingsRepository.keyLibraryFolderName,
          '',
        );

        const seforimUrl = 'https://example.com/releases/seforim.db.zst';
        const talmudUrl =
            'https://github.com/Otzaria/otzaria-library/releases/latest/download/talmud_bavli_latest.tar.zst';
        const catalogUrl =
            'https://github.com/Otzaria/otzar-HB_catalog/releases/latest/download/otzar-HB_catalog.db.zst';
        const lexicalUrl =
            'https://github.com/Otzaria/SeforimMagicIndexer/releases/latest/download/lexical-v2.db';
        final requestedUrls = <String>[];

        final client = MockClient((request) async {
          requestedUrls.add(request.url.toString());
          if (request.url.path.endsWith('/releases/latest')) {
            return http.Response(
              jsonEncode({
                'assets': [
                  {
                    'name': 'seforim.db.zst',
                    'browser_download_url': seforimUrl,
                  },
                ],
              }),
              200,
              headers: const {'content-type': 'application/json'},
            );
          }
          if (request.url.toString() == talmudUrl ||
              request.url.toString() == catalogUrl ||
              request.url.toString() == lexicalUrl) {
            return http.Response.bytes(utf8.encode('ok'), 200);
          }
          if (request.url.toString() == seforimUrl) {
            return http.Response.bytes(utf8.encode('ok'), 200);
          }
          return http.Response('not found', 404);
        });

        final bloc = EmptyLibraryBloc(
          verifyDatabase: verifyFixtureDatabase,
          httpClient: client,
          defaultLibraryPathOverride: tempDir.path,
          extractCompressedDatabase:
              (
                archivePath,
                outputPath,
                onProgress, {
                required maxOutputBytes,
                isCancelled,
              }) async {
                await File(outputPath).writeAsBytes(const [1], flush: true);
              },
          extractTarArchive: ignoreTarArchive,
        );
        addTearDown(bloc.close);

        final done = bloc.stream
            .where((s) => s is EmptyLibraryDirectorySelected)
            .first;
        final error = bloc.stream
            .where((s) => s is EmptyLibraryError)
            .cast<EmptyLibraryError>();
        bloc.add(DownloadLibraryRequested());

        final result = await Future.any([
          done.then((_) => 'success'),
          error.first.then((e) => 'error: ${e.errorMessage}'),
        ]).timeout(const Duration(seconds: 5));

        expect(result, 'success');
        await MagicDictionaryDownloader.installStagedBeforeAttach(lexicalPath);
        expect(await File(lexicalPath).readAsString(), 'ok');
        expect(
          await File('$lexicalPath.version').readAsString(),
          sha256.convert(utf8.encode('ok')).toString(),
        );
        expect(File('$lexicalPath.next').existsSync(), isFalse);
        expect(File('$lexicalPath.next.version').existsSync(), isFalse);
        expect(
          requestedUrls,
          containsAll([seforimUrl, catalogUrl, lexicalUrl]),
        );
        expect(requestedUrls, isNot(contains(talmudUrl)));
      },
    );

    group('שירות חזית בהורדה הראשונית', () {
      const seforimUrl = 'https://example.com/releases/seforim.db.zst';
      late Directory tempDir;
      late _FakeForegroundPlatform platform;
      late ForegroundWork foregroundWork;
      late List<Object> loggedErrors;

      setUp(() async {
        tempDir = await Directory.systemTemp.createTemp('otzaria-fgs-');
        await _cleanDownloadTemps();
        await Settings.init(cacheProvider: MemoryCacheProvider());
        await Settings.setValue<String>(SettingsRepository.keyLibraryPath, '');
        platform = _FakeForegroundPlatform();
        loggedErrors = [];
        foregroundWork = ForegroundWork(
          platform: platform,
          isAndroid: true,
          logFailure: (_, _, _) {},
        );
      });
      tearDown(() async {
        await _cleanDownloadTemps();
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      /// [seforimBody] — גוף ה-GET של ה-DB; [onSeforimHead] נקרא ב-HEAD שלו.
      EmptyLibraryBloc build({
        required Stream<List<int>> Function() seforimBody,
        void Function()? onSeforimHead,
        bool failExtract = false,
      }) {
        final client = MockClient.streaming((request, _) async {
          if (request.url.path.endsWith('/releases/latest')) {
            return http.StreamedResponse(
              Stream.value(
                utf8.encode(
                  jsonEncode({
                    'assets': [
                      {
                        'name': 'seforim.db.zst',
                        'browser_download_url': seforimUrl,
                      },
                    ],
                  }),
                ),
              ),
              200,
              headers: const {'content-type': 'application/json'},
            );
          }
          if (request.url.toString() == seforimUrl) {
            if (request.method == 'HEAD') {
              onSeforimHead?.call();
              return http.StreamedResponse(
                const Stream.empty(),
                200,
                contentLength: 100,
                headers: const {'etag': '"seforim-v1"'},
              );
            }
            return http.StreamedResponse(
              seforimBody(),
              200,
              contentLength: 100,
              headers: const {'etag': '"seforim-v1"'},
            );
          }
          if (request.url.host == 'github.com') {
            return http.StreamedResponse(
              Stream.value(List.filled(10, 7)),
              200,
              contentLength: 10,
            );
          }
          return http.StreamedResponse(const Stream.empty(), 404);
        });
        final bloc = EmptyLibraryBloc(
          verifyDatabase: verifyFixtureDatabase,
          httpClient: client,
          defaultLibraryPathOverride: tempDir.path,
          foregroundWork: foregroundWork,
          logError: (_, error, _) => loggedErrors.add(error),
          extractCompressedDatabase:
              (
                archivePath,
                outputPath,
                onProgress, {
                required maxOutputBytes,
                isCancelled,
              }) async {
                if (failExtract &&
                    path.basename(archivePath) == 'otzaria_seforim.db.zst') {
                  throw Exception('החילוץ נכשל');
                }
                await File(outputPath).writeAsBytes(const [1], flush: true);
              },
          extractTarArchive: ignoreTarArchive,
        );
        addTearDown(bloc.close);
        return bloc;
      }

      Stream<List<int>> fullBody() => Stream.value(List.filled(100, 4));

      test('הורדה שהצליחה: השירות עולה בתחילתה ונעצר בסופה', () async {
        final bloc = build(seforimBody: fullBody);
        final done = bloc.stream
            .where((s) => s is EmptyLibraryDirectorySelected)
            .first;
        bloc.add(DownloadLibraryRequested());
        await done.timeout(const Duration(seconds: 10));
        await foregroundWork.settled;
        expect(platform.calls, ['start', 'stop']);
        expect(platform.permissionRequests, [true]);
        expect(loggedErrors, isEmpty);
      });

      test('כשל שאינו קטיעה: נעצר, וההודעה אינה מבטיחה המשך', () async {
        final bloc = build(seforimBody: fullBody, failExtract: true);
        final failed = bloc.stream
            .where((s) => s is EmptyLibraryError)
            .cast<EmptyLibraryError>()
            .first;
        bloc.add(DownloadLibraryRequested());
        final state = await failed.timeout(const Duration(seconds: 10));
        await foregroundWork.settled;
        expect(platform.calls, ['start', 'stop']);
        expect(state.errorMessage, LibraryMessages.libraryDownloadFailed);
        expect(
          state.errorMessage,
          isNot(contains(LibraryMessages.downloadPausedResumable)),
        );
      });

      test(
        'מכסת הזמן באמצע ההורדה: נעצרת, והקובץ החלקי מוצע להמשך',
        () async {
          Stream<List<int>> interruptedBody() async* {
            yield List.filled(40, 4);
            platform.timeout();
            await Future<void>.delayed(const Duration(milliseconds: 10));
            yield List.filled(60, 4);
          }

          final bloc = build(seforimBody: interruptedBody);
          final failed = bloc.stream
              .where((s) => s is EmptyLibraryError)
              .cast<EmptyLibraryError>()
              .first;
          bloc.add(DownloadLibraryRequested());
          final state = await failed.timeout(const Duration(seconds: 10));
          expect(
            state.errorMessage,
            '${LibraryMessages.downloadPausedResumable}\n'
            '${LibraryMessages.backgroundTimeLimitReached}',
          );
          final temp = File(
            path.join(Directory.systemTemp.path, 'otzaria_seforim.db.zst'),
          );
          expect(temp.existsSync(), isTrue);
          expect(
            loggedErrors,
            [isA<PatchDownloadCancelled>()],
            reason: 'ההודעה הקצרה אינה מציגה את החריגה — היא חייבת להירשם',
          );
          await foregroundWork.settled;
          expect(platform.calls, ['start'], reason: 'המערכת כבר עצרה אותו');
        },
      );

      test('מכסת הזמן לפני שירד בייט: אין הבטחת המשך', () async {
        final bloc = build(
          seforimBody: fullBody,
          onSeforimHead: () => platform.timeout(),
        );
        final failed = bloc.stream
            .where((s) => s is EmptyLibraryError)
            .cast<EmptyLibraryError>()
            .first;
        bloc.add(DownloadLibraryRequested());
        final state = await failed.timeout(const Duration(seconds: 10));
        expect(
          state.errorMessage,
          isNot(contains(LibraryMessages.downloadPausedResumable)),
        );
      });
    });
  });
}

class _FakeForegroundPlatform implements ForegroundWorkPlatform {
  final calls = <String>[];
  void Function()? _onTimeout;

  void timeout() => _onTimeout!();

  @override
  void setHandlers({
    required void Function() onTimeout,
    required void Function(String reason) onStartFailed,
  }) => _onTimeout = onTimeout;

  final permissionRequests = <bool>[];

  @override
  Future<void> start(
    ForegroundWorkNotice notice, {
    required bool requestPermission,
  }) async {
    calls.add('start');
    permissionRequests.add(requestPermission);
  }

  @override
  Future<void> stop() async => calls.add('stop');
}

/// מוחק שרידי קבצי temp של הורדות קודמות כדי שבדיקות resume לא יושפעו מהם.
Future<void> _cleanDownloadTemps() async {
  const names = [
    'otzaria_seforim.db.zst',
    'otzaria_talmud_bavli.tar.zst',
    'otzaria_otzar-HB_catalog.db.zst',
    'otzaria_lexical.db',
  ];
  for (final name in names) {
    final f = File(path.join(Directory.systemTemp.path, name));
    if (await f.exists()) await f.delete();
    final meta = File(path.join(Directory.systemTemp.path, '$name.meta'));
    if (await meta.exists()) await meta.delete();
    final resume = File(path.join(Directory.systemTemp.path, '$name.resume'));
    if (await resume.exists()) await resume.delete();
  }
}

/// bloc לעדכון ספרייה בהורדה; [db] null — ההורדה נכשלת.
_UpdateLibraryBloc _updateBloc(String? Function() db) => _UpdateLibraryBloc(db);

class _UpdateLibraryBloc extends EmptyLibraryBloc {
  _UpdateLibraryBloc(String? Function() db)
    : super(
        httpClient: fakeLibraryReleaseClient(db),
        verifyDatabase: verifyFixtureDatabase,
        extractCompressedDatabase: copyAsExtracted,
        extractTarArchive: ignoreTarArchive,
      );

  final _updates = Map<UpdateLibraryRequested, Completer<void>>.identity();

  // המצב הסופי נפלט לפני ניקוי הגיבוי ושחרור הנעילה ב-finally.
  Future<void> update(UpdateLibraryRequested event) {
    final done = Completer<void>();
    _updates[event] = done;
    add(event);
    return done.future;
  }

  @override
  void onDone(
    EmptyLibraryEvent event, [
    Object? error,
    StackTrace? stackTrace,
  ]) {
    super.onDone(event, error, stackTrace);
    final done = _updates.remove(event);
    if (error == null) {
      done?.complete();
    } else {
      done?.completeError(error, stackTrace);
    }
  }
}

final class _InterruptedBackupFile implements File {
  _InterruptedBackupFile(this.original);

  final File original;

  @override
  String get path => original.path;

  @override
  bool existsSync() => original.existsSync();

  @override
  Future<bool> exists() => original.exists();

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) =>
      original.delete(recursive: recursive);

  @override
  File renameSync(String newPath) => original.renameSync(newPath);

  @override
  Future<File> rename(String newPath) async => throw FileSystemException(
    'Cross-device rename',
    path,
    OSError('Cross-device rename', Platform.isWindows ? 17 : 18),
  );

  @override
  Future<File> copy(String newPath) async {
    await File(newPath).writeAsString('partial');
    throw FileSystemException(
      'Short write',
      newPath,
      OSError('Disk full', Platform.isWindows ? 112 : 28),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _IsolatedTempOverrides extends IOOverrides {
  _IsolatedTempOverrides(this.root);

  final Directory root;

  @override
  Directory getSystemTempDirectory() => root;
}

Future<void> _eventually(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('התנאי לא התקיים תוך 5 שניות');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
