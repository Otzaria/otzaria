import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/core/local_source_client.dart';
import 'package:otzaria/core/download_network_policy.dart';
import 'package:otzaria/core/http_client_registry.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/external_catalog/repository/external_catalog_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/models/plugin_book_identity.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:path/path.dart' as path;
import 'package:sqlite3/sqlite3.dart';
import 'package:otzaria/utils/file/zstd_stream_extractor.dart';
import 'package:seforim_library_updater/seforim_library_updater.dart';

import '../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('רישום הלקוח לסגירה', () {
    setUp(HttpClientRegistry.clearForTest);
    tearDown(HttpClientRegistry.clearForTest);

    test('לקוח שהוזרק נשאר בבעלות מי שהזריק, ואינו נרשם', () {
      ExternalCatalogRepository(
        httpClient: MockClient((_) async => http.Response('', 200)),
      );

      expect(HttpClientRegistry.registeredCount, 0);
    });

    test('לקוח פנימי נרשם לסגירה', () {
      ExternalCatalogRepository();

      expect(HttpClientRegistry.registeredCount, 1);
    });
  });

  group('ExternalCatalogRepository', () {
    late Directory tempDir;
    late Directory libraryDir;
    late ExternalCatalogRepository repository;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp(
        'otzaria-external-catalog-test-',
      );
      libraryDir = Directory(path.join(tempDir.path, 'Otzaria'));
      await libraryDir.create(recursive: true);

      await Settings.init(cacheProvider: MemoryCacheProvider());
      await Settings.setValue<String>(
        SettingsRepository.keyLibraryPath,
        tempDir.path,
      );
      await Settings.setValue<String>(
        SettingsRepository.keyLibraryFolderName,
        'Otzaria',
      );

      repository = ExternalCatalogRepository();
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('parseLatestDatabaseAsset מעדיף את הקובץ הדחוס', () {
      final asset = ExternalCatalogRepository.parseLatestDatabaseAsset({
        'assets': [
          {
            'name': DatabaseConstants.externalCatalogDatabaseFileName,
            'browser_download_url': 'https://example.com/catalog.db',
          },
          {
            'name': DatabaseConstants.externalCatalogArchiveFileName,
            'browser_download_url': 'https://example.com/catalog.db.zst',
          },
        ],
      });

      expect(asset, isNotNull);
      expect(asset!.fileName, DatabaseConstants.externalCatalogArchiveFileName);
      expect(asset.isCompressed, isTrue);
    });

    test('parseLatestVersionAsset מזהה את version.txt', () {
      final asset = ExternalCatalogRepository.parseLatestVersionAsset({
        'assets': [
          {
            'name': DatabaseConstants.externalCatalogArchiveFileName,
            'browser_download_url': 'https://example.com/catalog.db.zst',
          },
          {
            'name': DatabaseConstants.externalCatalogVersionFileName,
            'browser_download_url': 'https://example.com/version.txt',
          },
        ],
      });

      expect(asset, isNotNull);
      expect(asset!.fileName, DatabaseConstants.externalCatalogVersionFileName);
      expect(asset.downloadUrl, 'https://example.com/version.txt');
    });

    test('getCurrentDatabaseVersion קורא את db_meta.version', () async {
      await _createCatalogDatabase(repository.databasePath, version: 3);

      expect(await repository.getCurrentDatabaseVersion(), 3);
    });

    test('updateDatabaseIfNeeded מוריד DB חדש רק כשיש גרסה חדשה', () async {
      await _createCatalogDatabase(repository.databasePath, version: 3);

      final remoteDbPath = path.join(tempDir.path, 'remote_catalog.db');
      await _createCatalogDatabase(remoteDbPath, version: 4);
      final remoteDbBytes = await File(remoteDbPath).readAsBytes();

      repository = ExternalCatalogRepository(
        httpClient: MockClient((request) async {
          final url = request.url.toString();
          if (url == ExternalCatalogRepository.releaseApiUrl) {
            return http.Response(
              jsonEncode({
                'tag_name': 'db-v4',
                'assets': [
                  {
                    'name': DatabaseConstants.externalCatalogDatabaseFileName,
                    'browser_download_url': 'https://example.com/catalog.db',
                  },
                  {
                    'name': DatabaseConstants.externalCatalogVersionFileName,
                    'browser_download_url': 'https://example.com/version.txt',
                  },
                ],
              }),
              200,
            );
          }
          if (url == 'https://example.com/version.txt') {
            return http.Response('4\n', 200);
          }
          if (url == 'https://example.com/catalog.db') {
            return http.Response.bytes(remoteDbBytes, 200);
          }
          return http.Response('Not found', 404);
        }),
      );

      expect(await repository.updateDatabaseIfNeeded(), isTrue);
      expect(await repository.getCurrentDatabaseVersion(), 4);
    });

    test('updateDatabaseIfNeeded מחתים גרסה כשה-DB שהורד חסר אותה, '
        'ולא מוריד שוב בקריאה הבאה', () async {
      // רגרסיה: DB שהורד בלי מפתח version ב-db_meta השאיר את הגרסה
      // המקומית null, מה שגרם להורדה מחדש של הקטלוג בכל עליית אפליקציה.
      await _createCatalogDatabase(repository.databasePath, version: 3);

      // DB "מרוחק" בלי טבלת db_meta בכלל.
      final remoteDbPath = path.join(tempDir.path, 'remote_no_version.db');
      final remoteDb = sqlite3.open(remoteDbPath);
      remoteDb.execute('CREATE TABLE hebrew_books (id_book INTEGER)');
      remoteDb.close();
      final remoteDbBytes = await File(remoteDbPath).readAsBytes();

      var dbDownloadCount = 0;
      repository = ExternalCatalogRepository(
        httpClient: MockClient((request) async {
          final url = request.url.toString();
          if (url == ExternalCatalogRepository.releaseApiUrl) {
            return http.Response(
              jsonEncode({
                'tag_name': 'db-v4',
                'assets': [
                  {
                    'name': DatabaseConstants.externalCatalogDatabaseFileName,
                    'browser_download_url': 'https://example.com/catalog.db',
                  },
                  {
                    'name': DatabaseConstants.externalCatalogVersionFileName,
                    'browser_download_url': 'https://example.com/version.txt',
                  },
                ],
              }),
              200,
            );
          }
          if (url == 'https://example.com/version.txt') {
            return http.Response('4\n', 200);
          }
          if (url == 'https://example.com/catalog.db') {
            dbDownloadCount++;
            return http.Response.bytes(remoteDbBytes, 200);
          }
          return http.Response('Not found', 404);
        }),
      );

      expect(await repository.updateDatabaseIfNeeded(), isTrue);
      expect(dbDownloadCount, 1);
      expect(await repository.getCurrentDatabaseVersion(), 4);

      // קריאה שנייה — הגרסה המקומית כבר עדכנית, אסור להוריד שוב.
      expect(await repository.updateDatabaseIfNeeded(), isFalse);
      expect(dbDownloadCount, 1);
    });

    test('downloadLatestDatabase מחתים גרסה בהורדה ראשונית כשה-DB שהורד '
        'חסר אותה', () async {
      // רגרסיה: ההורדה הראשונית (בלי DB מקומי קודם) לא החתימה גרסה, כך
      // ש-DB בלי db_meta.version נשאר עם גרסה null והסנכרון האוטומטי הוריד
      // אותו שוב בעלייה הבאה.
      final remoteDbPath = path.join(tempDir.path, 'remote_initial.db');
      final remoteDb = sqlite3.open(remoteDbPath);
      remoteDb.execute('CREATE TABLE hebrew_books (id_book INTEGER)');
      remoteDb.close();
      final remoteDbBytes = await File(remoteDbPath).readAsBytes();

      var dbDownloadCount = 0;
      repository = ExternalCatalogRepository(
        httpClient: MockClient((request) async {
          final url = request.url.toString();
          if (url == ExternalCatalogRepository.releaseApiUrl) {
            return http.Response(
              jsonEncode({
                'tag_name': 'db-v4',
                'assets': [
                  {
                    'name': DatabaseConstants.externalCatalogDatabaseFileName,
                    'browser_download_url': 'https://example.com/catalog.db',
                  },
                  {
                    'name': DatabaseConstants.externalCatalogVersionFileName,
                    'browser_download_url': 'https://example.com/version.txt',
                  },
                ],
              }),
              200,
            );
          }
          if (url == 'https://example.com/version.txt') {
            return http.Response('4\n', 200);
          }
          if (url == 'https://example.com/catalog.db') {
            dbDownloadCount++;
            return http.Response.bytes(remoteDbBytes, 200);
          }
          return http.Response('Not found', 404);
        }),
      );

      expect(await repository.databaseExists(), isFalse);
      await repository.downloadLatestDatabase();

      expect(dbDownloadCount, 1);
      expect(await repository.getCurrentDatabaseVersion(), 4);

      // הסנכרון האוטומטי בעלייה הבאה — הגרסה כבר מוחתמת, אסור להוריד שוב.
      expect(await repository.updateDatabaseIfNeeded(), isFalse);
      expect(dbDownloadCount, 1);
    });

    group('DB דחוס', () {
      late List<int> remoteDbBytes;

      setUp(() async {
        final remoteDbPath = path.join(tempDir.path, 'remote_zst.db');
        await _createCatalogDatabase(remoteDbPath, version: 5);
        remoteDbBytes = await File(remoteDbPath).readAsBytes();
      });

      http.Client client() => MockClient((request) async {
        final url = request.url.toString();
        if (url == ExternalCatalogRepository.releaseApiUrl) {
          return http.Response(
            jsonEncode({
              'tag_name': 'db-v5',
              'assets': [
                {
                  'name': DatabaseConstants.externalCatalogArchiveFileName,
                  'browser_download_url': 'https://example.com/catalog.db.zst',
                },
                {
                  'name': DatabaseConstants.externalCatalogVersionFileName,
                  'browser_download_url': 'https://example.com/version.txt',
                },
              ],
            }),
            200,
          );
        }
        if (url == 'https://example.com/version.txt') {
          return http.Response('5\n', 200);
        }
        if (url == 'https://example.com/catalog.db.zst') {
          return http.Response.bytes(remoteDbBytes, 200);
        }
        return http.Response('Not found', 404);
      });

      test('נפרס מקובץ בדיסק אל ה-DB, והארכיון נמחק', () async {
        String? extractedFrom;
        repository = ExternalCatalogRepository(
          httpClient: client(),
          extractZst:
              (
                archivePath,
                outputPath, {
                required maxOutputBytes,
                isCancelled,
                onProgress,
              }) async {
                extractedFrom = archivePath;
                expect(await File(archivePath).readAsBytes(), remoteDbBytes);
                await File(archivePath).copy(outputPath);
              },
        );

        await repository.downloadLatestDatabase();

        expect(await repository.getCurrentDatabaseVersion(), 5);
        expect(extractedFrom, isNotNull);
        expect(File(extractedFrom!).existsSync(), isFalse);
        expect(
          File('${repository.databasePath}.download').existsSync(),
          isFalse,
        );
      });

      group('מדיניות Wi-Fi בלבד בלי Wi-Fi', () {
        late DownloadNetworkPolicy savedPolicy;
        late DownloadNetworkPolicy wifiOnly;

        setUp(() {
          savedPolicy = DownloadNetworkPolicy.instance;
          wifiOnly = DownloadNetworkPolicy(
            isAndroid: true,
            wifiOnlyReader: () => true,
            wifiChanges: () => const Stream<bool>.empty(),
          );
          DownloadNetworkPolicy.instance = wifiOnly;
        });

        tearDown(() async {
          DownloadNetworkPolicy.instance = savedPolicy;
          await wifiOnly.dispose();
        });

        Future<void> copyExtract(
          String archivePath,
          String outputPath, {
          required int maxOutputBytes,
          bool Function()? isCancelled,
          void Function(double)? onProgress,
        }) async => File(archivePath).copy(outputPath);

        test('מקור מקומי מתקין בלי להמתין', () async {
          var waited = false;
          repository = ExternalCatalogRepository(
            httpClient: _LocalSourceClient(client()),
            extractZst: copyExtract,
          );

          await repository
              .downloadLatestDatabase(onWaitingForWifi: () => waited = true)
              .timeout(const Duration(seconds: 20));

          expect(waited, isFalse);
          expect(await repository.getCurrentDatabaseVersion(), 5);
        });

        test('בקרה: אותו לקוח בלי סימון מקור מקומי ממתין', () async {
          var waited = false;
          repository = ExternalCatalogRepository(
            httpClient: client(),
            extractZst: copyExtract,
          );

          await expectLater(
            repository.downloadLatestDatabase(
              onWaitingForWifi: () => waited = true,
              isCancelled: () => waited,
            ),
            throwsA(isA<PatchDownloadCancelled>()),
          );

          expect(waited, isTrue);
        });
      });

      group('קריאה תקועה של הארכיון', () {
        var attempts = 0;

        setUp(() => attempts = 0);

        http.Client stalling() {
          final inner = client();
          return MockClient.streaming((request, body) async {
            if (request.url.toString() !=
                'https://example.com/catalog.db.zst') {
              return inner.send(http.Request(request.method, request.url));
            }
            attempts++;
            return http.StreamedResponse(
              Stream.error(TimeoutException('stalled')),
              200,
              contentLength: remoteDbBytes.length,
            );
          });
        }

        test('ממקור מקומי: בלי ניסיון חוזר', () async {
          repository = ExternalCatalogRepository(
            httpClient: _LocalSourceClient(stalling()),
          );

          await expectLater(
            repository.downloadLatestDatabase().timeout(
              const Duration(seconds: 1),
            ),
            throwsA(isNot(isA<TimeoutException>())),
          );
          expect(attempts, 1);
        });

        test('ברשת: הניסיון החוזר נשמר', () async {
          repository = ExternalCatalogRepository(httpClient: stalling());

          await expectLater(
            repository.downloadLatestDatabase(isCancelled: () => attempts > 1),
            throwsA(isA<PatchDownloadCancelled>()),
          );
          expect(attempts, 2);
        });
      });

      test('כשל בפריסה משאיר את ה-DB הקיים', () async {
        await _createCatalogDatabase(repository.databasePath, version: 3);
        repository = ExternalCatalogRepository(
          httpClient: client(),
          extractZst: (
            _,
            _, {
            required maxOutputBytes,
            isCancelled,
            onProgress,
          }) async => throw const FormatException('corrupt'),
        );

        await expectLater(repository.downloadLatestDatabase(), throwsException);

        expect(await repository.getCurrentDatabaseVersion(), 3);
        expect(
          File('${repository.databasePath}.download.zst').existsSync(),
          isFalse,
        );
      });

      test('ביטול בדיווח האחרון משמר DB והורדה ומנקה staging', () async {
        await _createCatalogDatabase(repository.databasePath, version: 3);
        var cancelled = false;
        repository = ExternalCatalogRepository(
          httpClient: client(),
          extractZst:
              (
                archive,
                output, {
                required maxOutputBytes,
                isCancelled,
                onProgress,
              }) async {
                expect(maxOutputBytes, kDefaultMaxExtractedBytes);
                expect(isCancelled, isNotNull);
                await File(archive).copy(output);
                onProgress?.call(1);
              },
        );

        await expectLater(
          repository.downloadLatestDatabase(
            isCancelled: () => cancelled,
            onExtractionProgress: (_) => cancelled = true,
          ),
          throwsA(isA<PatchDownloadCancelled>()),
        );

        expect(await repository.getCurrentDatabaseVersion(), 3);
        expect(
          File('${repository.databasePath}.download').existsSync(),
          isFalse,
        );
        expect(
          File('${repository.databasePath}.download.zst').existsSync(),
          isTrue,
        );
      });

      test('מגבלת הפלט מועברת למחלץ לפני החלפת הקטלוג', () async {
        await _createCatalogDatabase(repository.databasePath, version: 3);
        repository = ExternalCatalogRepository(
          httpClient: client(),
          maxOutputBytes: 128,
          extractZst:
              (_, _, {required maxOutputBytes, isCancelled, onProgress}) async {
                expect(maxOutputBytes, 128);
                throw ZstdOutputLimitExceeded(maxOutputBytes);
              },
        );

        await expectLater(
          repository.downloadLatestDatabase(),
          throwsA(isA<ZstdOutputLimitExceeded>()),
        );
        expect(await repository.getCurrentDatabaseVersion(), 3);
        expect(
          File('${repository.databasePath}.download').existsSync(),
          isFalse,
        );
      });

      test('פלט שאינו SQLite נדחה לפני החלפת מסד תקין', () async {
        await _createCatalogDatabase(repository.databasePath, version: 3);
        repository = ExternalCatalogRepository(
          httpClient: client(),
          extractZst:
              (
                _,
                output, {
                required maxOutputBytes,
                isCancelled,
                onProgress,
              }) async {
                await File(output).writeAsString('invalid database');
              },
        );

        await expectLater(
          repository.downloadLatestDatabase(),
          throwsA(isA<FormatException>()),
        );
        expect(await repository.getCurrentDatabaseVersion(), 3);
        expect(
          File('${repository.databasePath}.download').existsSync(),
          isFalse,
        );
        expect(
          File('${repository.databasePath}.download.zst').existsSync(),
          isFalse,
        );
      });

      test('פלט ריק אינו הופך לקטלוג חדש בהחתמת גרסה', () async {
        await _createCatalogDatabase(repository.databasePath, version: 3);
        repository = ExternalCatalogRepository(
          httpClient: client(),
          extractZst:
              (
                _,
                output, {
                required maxOutputBytes,
                isCancelled,
                onProgress,
              }) async {
                await File(output).writeAsBytes(const []);
              },
        );

        await expectLater(
          repository.downloadLatestDatabase(),
          throwsA(isA<FormatException>()),
        );
        expect(await repository.getCurrentDatabaseVersion(), 3);
        expect(
          File('${repository.databasePath}.download').existsSync(),
          isFalse,
        );
      });

      test('מגבלת הורדה עוצרת את הזרם לפני חילוץ ושומרת DB קיים', () async {
        await _createCatalogDatabase(repository.databasePath, version: 3);
        var extractionStarted = false;
        repository = ExternalCatalogRepository(
          httpClient: client(),
          maxDownloadBytes: 128,
          extractZst:
              (_, _, {required maxOutputBytes, isCancelled, onProgress}) async {
                extractionStarted = true;
              },
        );

        await expectLater(
          repository.downloadLatestDatabase(),
          throwsA(isA<PatchDownloadException>()),
        );
        expect(extractionStarted, isFalse);
        expect(await repository.getCurrentDatabaseVersion(), 3);
        expect(
          File('${repository.databasePath}.download.zst').existsSync(),
          isFalse,
        );
      });
    });

    group('החלפת משפחת SQLite', () {
      late List<int> remoteDbBytes;

      setUp(() async {
        final remote = path.join(tempDir.path, 'remote_family.db');
        await _createCatalogDatabase(remote, version: 5);
        remoteDbBytes = File(remote).readAsBytesSync();
      });

      http.Client client() => MockClient((request) async {
        final url = request.url.toString();
        if (url == ExternalCatalogRepository.releaseApiUrl) {
          return http.Response(
            jsonEncode({
              'tag_name': 'db-v5',
              'assets': [
                {
                  'name': DatabaseConstants.externalCatalogDatabaseFileName,
                  'browser_download_url': 'https://example.com/family.db',
                  'size': remoteDbBytes.length,
                },
                {
                  'name': DatabaseConstants.externalCatalogVersionFileName,
                  'browser_download_url': 'https://example.com/version.txt',
                },
              ],
            }),
            200,
          );
        }
        if (url == 'https://example.com/version.txt') {
          return http.Response('5', 200);
        }
        if (url == 'https://example.com/family.db') {
          return http.Response.bytes(remoteDbBytes, 200);
        }
        return http.Response('Not found', 404);
      });

      test('WAL ישן אינו מוחל על המסד החדש', () async {
        await _createOrphanWalCatalog(repository.databasePath);
        expect(File('${repository.databasePath}-wal').existsSync(), isTrue);
        repository = ExternalCatalogRepository(httpClient: client());

        await repository.downloadLatestDatabase();

        expect(await repository.getCurrentDatabaseVersion(), 5);
        _expectCatalogIntegrity(repository.databasePath);
        expect(File('${repository.databasePath}-wal').existsSync(), isFalse);
        expect(
          Directory(
            '${repository.databasePath}.catalog-update-backup',
          ).existsSync(),
          isFalse,
        );
      });

      test('קורא WAL פעיל מעכב החלפה ושומר את התוכן הישן', () async {
        await _createCatalogDatabase(repository.databasePath, version: 3);
        final reader = sqlite3.open(repository.databasePath);
        reader.execute('PRAGMA journal_mode=WAL');
        reader.execute('PRAGMA wal_autocheckpoint=0');
        reader.execute("UPDATE db_meta SET value='4' WHERE key='version'");
        reader.execute('BEGIN');
        expect(reader.select('SELECT value FROM db_meta').single['value'], '4');
        repository = ExternalCatalogRepository(httpClient: client());
        try {
          await expectLater(
            repository.downloadLatestDatabase(),
            throwsA(isA<ExternalCatalogDatabaseBusyException>()),
          );
          expect(
            reader.select('SELECT value FROM db_meta').single['value'],
            '4',
          );
          expect(
            Directory(
              '${repository.databasePath}.catalog-update-backup',
            ).existsSync(),
            isFalse,
          );
          expect(
            File('${repository.databasePath}.download.zst').existsSync(),
            isTrue,
          );
        } finally {
          reader.execute('ROLLBACK');
          reader.close();
        }
        await repository.downloadLatestDatabase();
        expect(await repository.getCurrentDatabaseVersion(), 5);
        _expectCatalogIntegrity(repository.databasePath);
      });

      test('cursor פעיל מאפשר קוראים נוספים ודוחה החלפה עד סגירתו', () async {
        await _createCatalogDatabase(repository.databasePath, version: 3);
        final writer = sqlite3.open(repository.databasePath);
        writer.execute(
          "INSERT INTO otzar_hahochma VALUES (1, 'Alpha'), (2, 'beta')",
        );
        writer.close();
        final reader = sqlite3.open(
          repository.databasePath,
          mode: OpenMode.readOnly,
        );
        final statement = reader.prepare(
          'SELECT * FROM otzar_hahochma ORDER BY title COLLATE NOCASE',
        );
        repository = ExternalCatalogRepository(httpClient: client());
        try {
          final cursor = statement.selectCursor();
          expect(cursor.moveNext(), isTrue);
          expect(cursor.current['title'], 'Alpha');
          final concurrent = await Future.wait([
            repository.getOtzarBooks(),
            repository.getOtzarBooks(),
            repository.getHebrewBooks(),
          ]);
          expect(concurrent[0].map((book) => book.title), ['Alpha', 'beta']);
          expect(concurrent[1].map((book) => book.title), ['Alpha', 'beta']);
          expect(concurrent[2], isEmpty);
          await expectLater(
            repository.downloadLatestDatabase(),
            throwsA(isA<ExternalCatalogDatabaseBusyException>()),
          );
          expect(await repository.getCurrentDatabaseVersion(), 3);
          expect(
            File('${repository.databasePath}.download.zst').existsSync(),
            isTrue,
          );
          expect(cursor.moveNext(), isTrue);
          expect(cursor.current['title'], 'beta');
        } finally {
          statement.close();
          reader.close();
        }
        await repository.downloadLatestDatabase();
        expect(await repository.getCurrentDatabaseVersion(), 5);
        _expectCatalogIntegrity(repository.databasePath);
      });

      test('כשל אחרי העברת המסד החדש משחזר את הקטלוג הקודם', () async {
        await _createOrphanWalCatalog(repository.databasePath);
        var reachedCommit = false;
        repository = ExternalCatalogRepository(
          httpClient: client(),
          beforeFileRename: (source, destination) {
            if (path.basename(source) == 'committed.tmp') {
              reachedCommit = true;
              throw StateError('injected commit decision failure');
            }
          },
        );

        await expectLater(
          repository.downloadLatestDatabase(),
          throwsStateError,
        );

        expect(reachedCommit, isTrue);
        expect(await repository.getCurrentDatabaseVersion(), 4);
        _expectCatalogIntegrity(repository.databasePath);
        expect(
          Directory(
            '${repository.databasePath}.catalog-update-backup',
          ).existsSync(),
          isFalse,
        );
      });

      test('כשל בשחזור נשמר ביומן ומתאושש לפני פנייה לרשת', () async {
        await _createCatalogDatabase(repository.databasePath, version: 3);
        final target = repository.databasePath;
        final backup = '$target.catalog-update-backup';
        var failedCommit = false;
        repository = ExternalCatalogRepository(
          httpClient: client(),
          beforeFileRename: (source, destination) {
            if (path.basename(source) == 'committed.tmp') {
              failedCommit = true;
              throw StateError('injected commit failure');
            }
            if (failedCommit && source == path.join(backup, '0')) {
              throw StateError('injected rollback failure');
            }
          },
        );

        await expectLater(
          repository.downloadLatestDatabase(),
          throwsStateError,
        );
        expect(File(path.join(backup, '0')).existsSync(), isTrue);
        expect(File(path.join(backup, 'state.json')).existsSync(), isTrue);
        expect(File(target).existsSync(), isFalse);
        var restoredBeforeNetwork = false;
        repository = ExternalCatalogRepository(
          httpClient: MockClient((_) async {
            restoredBeforeNetwork =
                File(target).existsSync() && !Directory(backup).existsSync();
            return http.Response('unavailable', 404);
          }),
        );

        await expectLater(repository.downloadLatestDatabase(), throwsException);

        expect(restoredBeforeNetwork, isTrue);
        expect(await repository.getCurrentDatabaseVersion(), 3);
        _expectCatalogIntegrity(target);
      });

      test('יומן שנקטע משחזר גם WAL שטרם נכתב לקובץ הראשי', () async {
        final target = repository.databasePath;
        await _createOrphanWalCatalog(target);
        final backup = Directory('$target.catalog-update-backup')..createSync();
        const suffixes = ['', '-wal', '-shm', '-journal'];
        final existed = [
          for (final suffix in suffixes) File('$target$suffix').existsSync(),
        ];
        expect(existed[1], isTrue);
        File(
          path.join(backup.path, 'state.json'),
        ).writeAsStringSync(jsonEncode(existed), flush: true);
        for (var i = 0; i < suffixes.length; i++) {
          if (existed[i]) {
            File(
              '$target${suffixes[i]}',
            ).renameSync(path.join(backup.path, '$i'));
          }
        }
        await _createCatalogDatabase(target, version: 9);
        File('$target-journal').writeAsBytesSync([1, 2, 3]);
        repository = ExternalCatalogRepository(
          httpClient: MockClient(
            (_) async => http.Response('unavailable', 404),
          ),
        );

        await expectLater(repository.downloadLatestDatabase(), throwsException);

        expect(await repository.getCurrentDatabaseVersion(), 4);
        _expectCatalogIntegrity(target);
        expect(File('$target-journal').existsSync(), isFalse);
        expect(backup.existsSync(), isFalse);
      });

      test('החלטת commit נשמרת גם כאשר ניקוי הגיבוי נקטע', () async {
        final target = repository.databasePath;
        await _createCatalogDatabase(target, version: 5);
        final backup = Directory('$target.catalog-update-backup')..createSync();
        await _createCatalogDatabase(path.join(backup.path, '0'), version: 3);
        File(
          path.join(backup.path, 'state.json'),
        ).writeAsStringSync('[true,false,false,false]', flush: true);
        File(
          path.join(backup.path, 'committed'),
        ).writeAsStringSync('1', flush: true);
        repository = ExternalCatalogRepository(
          httpClient: MockClient(
            (_) async => http.Response('unavailable', 404),
          ),
        );

        await expectLater(repository.downloadLatestDatabase(), throwsException);

        expect(await repository.getCurrentDatabaseVersion(), 5);
        _expectCatalogIntegrity(target);
        expect(backup.existsSync(), isFalse);
      });
    });

    test('גיבוי מ-swap שנקטע משוחזר גם כשהרשת אינה זמינה', () async {
      await _createCatalogDatabase(repository.databasePath, version: 3);
      await File(
        repository.databasePath,
      ).rename('${repository.databasePath}.bak');
      repository = ExternalCatalogRepository(
        httpClient: MockClient((_) async => http.Response('unavailable', 404)),
      );

      await expectLater(repository.downloadLatestDatabase(), throwsException);
      expect(await repository.getCurrentDatabaseVersion(), 3);
      expect(File(repository.databasePath).existsSync(), isTrue);
    });

    test(
      'updateDatabaseIfNeeded זורק שגיאה ידידותית כשה-DB נעול ב-Windows',
      () async {
        if (!Platform.isWindows) {
          return;
        }

        await _createCatalogDatabase(repository.databasePath, version: 4);

        final remoteDbPath = path.join(tempDir.path, 'remote_catalog_busy.db');
        await _createCatalogDatabase(remoteDbPath, version: 5);
        final remoteDbBytes = await File(remoteDbPath).readAsBytes();

        repository = ExternalCatalogRepository(
          httpClient: MockClient((request) async {
            final url = request.url.toString();
            if (url == ExternalCatalogRepository.releaseApiUrl) {
              return http.Response(
                jsonEncode({
                  'tag_name': 'db-v5',
                  'assets': [
                    {
                      'name': DatabaseConstants.externalCatalogDatabaseFileName,
                      'browser_download_url':
                          'https://example.com/catalog_busy.db',
                    },
                    {
                      'name': DatabaseConstants.externalCatalogVersionFileName,
                      'browser_download_url': 'https://example.com/version.txt',
                    },
                  ],
                }),
                200,
              );
            }
            if (url == 'https://example.com/version.txt') {
              return http.Response('5\n', 200);
            }
            if (url == 'https://example.com/catalog_busy.db') {
              return http.Response.bytes(remoteDbBytes, 200);
            }
            return http.Response('Not found', 404);
          }),
        );

        final lock = File(
          repository.databasePath,
        ).openSync(mode: FileMode.read);
        addTearDown(() async {
          await lock.close();
        });

        await expectLater(
          repository.updateDatabaseIfNeeded(),
          throwsA(isA<ExternalCatalogDatabaseBusyException>()),
        );
        expect(await repository.getCurrentDatabaseVersion(), 4);
      },
    );

    test(
      'getOtzarBooks ו-getHebrewBooks מחזירים ספרים מה-DB החיצוני',
      () async {
        final db = sqlite3.open(repository.databasePath);
        db.execute('''
            CREATE TABLE otzar_hahochma (
              book_id INTEGER PRIMARY KEY,
              title TEXT,
              authors TEXT,
              volume TEXT,
              from_year TEXT,
              to_year TEXT,
              places TEXT,
              subjects TEXT,
              pages INTEGER
            )
          ''');
        db.execute('''
            CREATE TABLE hebrew_books (
              id_book INTEGER PRIMARY KEY,
              title TEXT,
              author TEXT,
              printing_place TEXT,
              printing_year TEXT,
              pub_date INTEGER,
              pages INTEGER,
              tags TEXT
            )
          ''');
        db.execute(
          'INSERT INTO otzar_hahochma (book_id, title, authors, from_year, to_year, places, subjects, pages) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
          [
            42,
            'ספר אוצר',
            '["מחבר א","מחבר ב"]',
            'תש"ס',
            'תשס"א',
            'ירושלים',
            'הלכה, מוסר',
            200,
          ],
        );
        db.execute(
          'INSERT INTO hebrew_books (id_book, title, author, printing_place, printing_year, pub_date, pages, tags) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
          [
            77,
            'ספר היברו',
            'מחבר ג',
            'ורשה',
            'תרצ"ד',
            1934,
            120,
            '["שו\\"ת","הלכה"]',
          ],
        );
        db.close();

        final otzarBooks = await repository.getOtzarBooks();
        final hebrewBooks = await repository.getHebrewBooks();

        expect(otzarBooks, hasLength(1));
        expect(otzarBooks.first.title, 'ספר אוצר');
        expect(otzarBooks.first.author, 'מחבר א, מחבר ב');
        expect(otzarBooks.first.pubDate, 'תש"ס-תשס"א');
        expect(otzarBooks.first.pubPlace, 'ירושלים');
        expect(otzarBooks.first.topics, 'הלכה, מוסר');
        expect(
          otzarBooks.first.link,
          'https://tablet.otzar.org/book/book.php?book=42',
        );
        expect(otzarBooks.first.externalLibraryId, 'oh:42');

        expect(hebrewBooks, hasLength(1));
        final hebrewBook = hebrewBooks.first;
        expect(hebrewBook.title, 'ספר היברו');
        expect(hebrewBook.author, 'מחבר ג');
        expect(hebrewBook.pubDate, 'תרצ"ד');
        expect(hebrewBook.pubPlace, 'ורשה');
        expect(hebrewBook.topics, 'שו"ת, הלכה');
        expect((hebrewBook as dynamic).link, 'https://hebrewbooks.org/77');
        expect(hebrewBook.externalLibraryId, 'hb:77');
      },
    );

    test('getHebrewBooksByIds מחזיר רק את המזהים המבוקשים', () async {
      final db = sqlite3.open(repository.databasePath);
      db.execute('''
            CREATE TABLE hebrew_books (
              id_book INTEGER PRIMARY KEY,
              title TEXT,
              author TEXT,
              printing_place TEXT,
              printing_year TEXT,
              pub_date INTEGER,
              pages INTEGER,
              tags TEXT
            )
          ''');
      for (final id in [1, 2, 3, 4]) {
        db.execute(
          'INSERT INTO hebrew_books (id_book, title, author, printing_place, printing_year, pub_date, pages, tags) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
          [id, 'ספר $id', 'מחבר', 'מקום', 'שנה', 1900, 10, '[]'],
        );
      }
      db.close();

      final books = await repository.getHebrewBooksByIds([1, 3]);

      expect(books, hasLength(2));
      expect(books.map((b) => b.id).toSet(), {1, 3});
      expect(books.map((b) => b.externalLibraryId).toSet(), {'hb:1', 'hb:3'});
    });

    test('getHebrewBooksByIds מחזיר רשימה ריקה לקבוצת מזהים ריקה', () async {
      final db = sqlite3.open(repository.databasePath);
      db.execute('''
            CREATE TABLE hebrew_books (
              id_book INTEGER PRIMARY KEY,
              title TEXT,
              author TEXT,
              printing_place TEXT,
              printing_year TEXT,
              pub_date INTEGER,
              pages INTEGER,
              tags TEXT
            )
          ''');
      db.close();

      expect(await repository.getHebrewBooksByIds(const []), isEmpty);
    });

    void createMappingTable(Database db) => db.execute(
      'CREATE TABLE otzaria_hebrew_books (hb_id INTEGER NOT NULL, '
      'otzaria_id INTEGER NOT NULL, otzaria_title TEXT NOT NULL, '
      'is_best INTEGER NOT NULL DEFAULT 0, confidence TEXT NOT NULL, '
      'PRIMARY KEY (hb_id, otzaria_id))',
    );

    test(
      'מיפוי היברובוקס מחזיר מזהים לפי איכות ההתאמה, בשני הכיוונים',
      () async {
        final db = sqlite3.open(repository.databasePath);
        createMappingTable(db);
        db.execute(
          "INSERT INTO otzaria_hebrew_books VALUES (10, 1, 'א', 0, 'high'), "
          "(11, 1, 'א', 1, 'low'), (12, 1, 'א', 0, 'medium'), "
          "(10, 2, 'ב', 1, 'high')",
        );
        db.close();

        expect(await repository.getHebrewBookIdsForOtzariaId(1), [11, 12, 10]);
        expect(await repository.getOtzariaIdsForHebrewBookId(10), [2, 1]);
        expect(await repository.getHebrewBookIdsForOtzariaId(99), isEmpty);
      },
    );

    test('מיפויים מדורגים לכל ספר היברובוקס בכמה אצוות', () async {
      final db = sqlite3.open(repository.databasePath);
      createMappingTable(db);
      db.execute(
        "INSERT INTO otzaria_hebrew_books VALUES (10, 1, 'א', 0, 'high'), "
        "(10, 2, 'ב', 1, 'low'), (11, 3, 'ג', 0, 'high'), "
        "(11, 4, 'ד', 0, 'high'), (9000, 9, 'ט', 1, 'high')",
      );
      db.close();

      expect(
        await repository.getOtzariaMappingsForHebrewBookIds([
          10,
          11,
          10,
          ...List.generate(1000, (i) => i + 100),
          9000,
        ]),
        {
          10: [2, 1],
          11: [3, 4],
          9000: [9],
        },
      );
      expect(
        await repository.getOtzariaMappingsForHebrewBookIds(const []),
        isEmpty,
      );
    });

    test('מיפוי היברובוקס מרובה מזהים שומר סדר ותקרה לכל ספר', () async {
      final db = sqlite3.open(repository.databasePath);
      createMappingTable(db);
      for (var id = 1; id <= 21; id++) {
        db.execute(
          "INSERT INTO otzaria_hebrew_books VALUES (?, 1, 'א', 1, ?)",
          [id, id.toString().padLeft(2, '0')],
        );
      }
      db.execute(
        "INSERT INTO otzaria_hebrew_books VALUES (100, 2, 'ב', 1, 'high')",
      );
      db.close();

      expect(await repository.getHebrewBookIdsForOtzariaIds([2, 99, 1]), [
        100,
        for (var id = 21; id >= 2; id--) id,
      ]);
      expect(await repository.getHebrewBookIdsForOtzariaIds(const []), isEmpty);
    });

    test('כשל SQLite במיפוי היברובוקס מדלג רק על המזהה שנכשל', () async {
      final db = sqlite3.open(repository.databasePath);
      try {
        db.execute('''
          CREATE TABLE mappings (otzaria_id, hb_id, is_best, confidence);
          INSERT INTO mappings VALUES (1, 11, 0, 'high'), (1, 12, 1, 'low'),
            (2, 21, 1, 'high'), (2, NULL, 0, 'low'), (3, 31, 1, 'high');
          CREATE INDEX mapping_order ON mappings (
            otzaria_id, is_best DESC, confidence DESC
          );
          CREATE VIEW otzaria_hebrew_books AS
            SELECT otzaria_id, is_best, confidence,
              CASE WHEN hb_id IS NULL THEN abs(-9223372036854775808)
                ELSE hb_id END AS hb_id
            FROM mappings;
        ''');
      } finally {
        db.close();
      }

      expect(await repository.getHebrewBookIdsForOtzariaId(2), isEmpty);
      expect(await repository.getHebrewBookIdsForOtzariaIds([3, 2, 1]), [
        31,
        12,
        11,
      ]);
      _expectExclusiveCatalogAccess(repository.databasePath);
    });

    group('מיפוי אוצר החכמה', () {
      void createOtzarTables(Database db) {
        db.execute(
          'CREATE TABLE otzar_hahochma (book_id INTEGER PRIMARY KEY, '
          'title TEXT, authors TEXT, volume TEXT, from_year TEXT, '
          'to_year TEXT, places TEXT, subjects TEXT)',
        );
        db.execute(
          'CREATE TABLE otzaria_otzar_hahochma (oh_id INTEGER NOT NULL, '
          'otzaria_id INTEGER NOT NULL, otzaria_title TEXT NOT NULL, '
          'is_best INTEGER NOT NULL DEFAULT 0, confidence TEXT NOT NULL, '
          'PRIMARY KEY (oh_id, otzaria_id))',
        );
      }

      test(
        'מסודר לפי is_best ואז confidence, עם הכרך, ומזהה חסר נשמט',
        () async {
          final db = sqlite3.open(repository.databasePath);
          createOtzarTables(db);
          db.execute(
            "INSERT INTO otzar_hahochma (book_id, title, volume) VALUES "
            "(10, 'ספר', 'כרך א'), (11, 'ספר', ' '), (12, 'ספר', 'כרך ג'), "
            "(13, 'ספר', 'כרך ד'), (20, 'אחר', NULL)",
          );
          db.execute(
            "INSERT INTO otzaria_otzar_hahochma VALUES "
            "(10, 1, 'א', 0, 'likely'), (11, 1, 'א', 0, 'certain'), "
            "(12, 1, 'א', 1, 'likely'), (13, 1, 'א', 0, 'other'), "
            "(99, 1, 'א', 1, 'certain'), (20, 2, 'ב', 1, 'certain')",
          );
          db.close();

          final books = await repository.getOtzarBooksForOtzariaId(1);

          expect(books.map((b) => b.id), [12, 11, 10, 13]);
          expect(books.map((b) => b.volume), ['כרך ג', null, 'כרך א', 'כרך ד']);
          expect(books.first.externalLibraryId, 'oh:12');
          expect(
            books.first.link,
            'https://tablet.otzar.org/book/book.php?book=12',
          );
          expect(await repository.getOtzarBooksForOtzariaId(5), isEmpty);
        },
      );

      test('החלפת קטלוג ממתינה לשאילתת אוצר החכמה הפתוחה', () async {
        await _createCatalogDatabase(repository.databasePath, version: 3);
        final db = sqlite3.open(repository.databasePath);
        for (var id = 1; id <= 20; id++) {
          db.execute('INSERT INTO otzar_hahochma VALUES (?, ?)', [id, 'ספר']);
        }
        // המיון לפני LIMIT קורא את כל השורות, ולכן השאילתה נשארת פתוחה.
        db.execute('''
          CREATE VIEW otzaria_otzar_hahochma AS
          WITH RECURSIVE numbers(x) AS (
            VALUES(1) UNION ALL SELECT x + 1 FROM numbers WHERE x < 2000000
          )
          SELECT x AS oh_id, 1 AS otzaria_id, 0 AS is_best,
            'likely' AS confidence FROM numbers
        ''');
        db.close();
        final remotePath = path.join(tempDir.path, 'replacement.db');
        await _createCatalogDatabase(remotePath, version: 4);
        var mappingFinished = false;
        final mapping = repository
            .getOtzarBooksForOtzariaId(1)
            .whenComplete(() => mappingFinished = true);
        addTearDown(() async => await mapping);
        await _waitForCatalogReader(repository.databasePath);
        final updater = ExternalCatalogRepository(
          httpClient: _catalogClient(await File(remotePath).readAsBytes()),
          beforeFileRename: (_, _) => expect(mappingFinished, isTrue),
        );

        expect(await updater.updateDatabaseIfNeeded(), isTrue);
        expect((await mapping).map((b) => b.id), [
          for (var id = 1; id <= 20; id++) id,
        ]);
        expect(await updater.getCurrentDatabaseVersion(), 4);
        _expectExclusiveCatalogAccess(updater.databasePath);
      });

      test('קטלוג ישן בלי טבלת המיפוי מחזיר רשימה ריקה', () async {
        final db = sqlite3.open(repository.databasePath);
        db.execute(
          'CREATE TABLE otzar_hahochma (book_id INTEGER PRIMARY KEY, '
          'title TEXT)',
        );
        db.execute("INSERT INTO otzar_hahochma VALUES (10, 'ספר')");
        db.close();

        expect(await repository.getOtzarBooksForOtzariaId(1), isEmpty);
      });

      test('בלי קובץ קטלוג מחזיר רשימה ריקה', () async {
        expect(await repository.databaseExists(), isFalse);
        expect(await repository.getOtzarBooksForOtzariaId(1), isEmpty);
      });
    });

    group('Otzar volume shown (issue #2091)', () {
      void createCatalog({required bool withVolume}) {
        final db = sqlite3.open(repository.databasePath);
        db.execute(
          'CREATE TABLE otzar_hahochma (book_id INTEGER PRIMARY KEY, '
          'title TEXT, authors TEXT, ${withVolume ? 'volume TEXT, ' : ''}'
          'from_year TEXT, to_year TEXT, places TEXT, subjects TEXT)',
        );
        db.execute(
          withVolume
              ? "INSERT INTO otzar_hahochma (book_id, title, volume) VALUES "
                    "(1, 'ערוך השלחן', 'אורח חיים א'), "
                    "(2, 'ערוך השלחן', 'אורח חיים ב'), "
                    "(3, 'ערוך השלחן הקצר', NULL), (4, 'ספר אחר', ' '), "
                    "(5, 'כרך יחיד', 'כרך יחיד')"
              : "INSERT INTO otzar_hahochma (book_id, title) VALUES "
                    "(1, 'ערוך השלחן'), (2, 'ערוך השלחן')",
        );
        db.close();
      }

      test('כרכים של אותו ספר מוצגים בשמות נבדלים', () async {
        createCatalog(withVolume: true);

        final books = await repository.getOtzarBooks();

        expect(
          {for (final book in books) book.id: book.title},
          {
            1: 'ערוך השלחן – אורח חיים א',
            2: 'ערוך השלחן – אורח חיים ב',
            3: 'ערוך השלחן הקצר',
            4: 'ספר אחר',
            5: 'כרך יחיד',
          },
        );
        expect(
          books.firstWhere((book) => book.id == 1).externalLibraryId,
          'oh:1',
        );
      });

      test('קטלוג ישן בלי עמודת volume נטען כרגיל', () async {
        createCatalog(withVolume: false);

        final books = await repository.getOtzarBooks();

        expect(books.map((book) => book.title), ['ערוך השלחן', 'ערוך השלחן']);
      });

      test('זהות התוסף נשארת שם הספר בקטלוג, בלי הכרך', () async {
        createCatalog(withVolume: true);

        final books = await repository.getOtzarBooks();

        expect(
          books
              .where((book) => book.id! <= 2)
              .map((book) => PluginBookIdentity.keyOf(book).bookId),
          ['ערוך השלחן', 'ערוך השלחן'],
        );
        final volume = books.firstWhere((book) => book.id == 1);
        expect(PluginBookIdentity.toJson(volume)['bookId'], 'ערוך השלחן');
        expect(
          PluginBookIdentity.matches(volume, id: 1, bookId: 'ערוך השלחן'),
          isTrue,
        );
      });

      test('שמירה ב-JSON וטעינה ממנו אינן מכפילות את הכרך', () async {
        createCatalog(withVolume: true);
        final book = (await repository.getOtzarBooks()).firstWhere(
          (book) => book.id == 1,
        );

        final restored = ExternalLibraryBook.fromJson(book.toJson());

        expect(restored.title, 'ערוך השלחן – אורח חיים א');
        expect(PluginBookIdentity.keyOf(restored).bookId, 'ערוך השלחן');
      });

      test('חיפוש בשם הספר מוצא את הכרך לפי מילות הכרך', () async {
        createCatalog(withVolume: true);
        final data = _CatalogDataRepository(repository);
        addTearDown(data.bookSearchWorkerForTesting.dispose);

        final found = await data.findBooks(
          'ערוך השלחן אורח חיים ב',
          Library(categories: []),
          includeOtzar: true,
          includeLocalHebrewBooks: false,
        );

        expect(found.map((book) => book.id), [2]);
      });

      test('השם המקורי המדויק קודם לשמות שרק מכילים אותו', () async {
        createCatalog(withVolume: true);
        final data = _CatalogDataRepository(repository);
        addTearDown(data.bookSearchWorkerForTesting.dispose);

        final found = await data.findBooks(
          'ערוך השלחן',
          Library(categories: []),
          includeOtzar: true,
          includeLocalHebrewBooks: false,
        );

        expect(found.map((book) => book.id), [1, 2, 3]);
      });

      test('הוספת הכרך אינה מורידה את הדירוג בהתאמה חלקית לשם', () async {
        createCatalog(withVolume: true);
        final data = _CatalogDataRepository(repository);
        addTearDown(data.bookSearchWorkerForTesting.dispose);

        final found = await data.findBooks(
          'ערוך',
          Library(categories: []),
          includeOtzar: true,
          includeLocalHebrewBooks: false,
        );

        expect(found.map((book) => book.id), [1, 2, 3]);
      });
    });

    test('שאילתת מיפוי איטית לא חוסמת את ה-isolate הראשי', () async {
      // אלפי התאמות לאותו ספר: המיון לפני LIMIT קורא את כולן.
      const rowCount = 300000;
      final db = sqlite3.open(repository.databasePath);
      createMappingTable(db);
      db.execute('BEGIN');
      final insert = db.prepare(
        "INSERT INTO otzaria_hebrew_books VALUES (?, 1, 'א', 0, ?)",
      );
      for (var i = 0; i < rowCount; i++) {
        insert.execute([i, 'c$i']);
      }
      insert.close();
      db.execute('COMMIT');
      db.close();

      var maxGap = Duration.zero;
      final gapWatch = Stopwatch()..start();
      final ticker = Timer.periodic(const Duration(milliseconds: 2), (_) {
        if (gapWatch.elapsed > maxGap) maxGap = gapWatch.elapsed;
        gapWatch.reset();
      });
      final total = Stopwatch()..start();
      final ids = await repository.getHebrewBookIdsForOtzariaId(1);
      total.stop();
      ticker.cancel();
      if (gapWatch.elapsed > maxGap) maxGap = gapWatch.elapsed;

      expect(ids, hasLength(20));
      expect(
        maxGap.inMicroseconds,
        lessThan(total.elapsedMicroseconds ~/ 2),
        reason: 'max gap $maxGap of total ${total.elapsed}',
      );
    });

    for (final (failQuery, failSwap) in [
      (false, false),
      (true, false),
      (false, true),
    ]) {
      test('החלפת קטלוג ממתינה לקורא מיפוי ממופע אחר '
          '(query fails: $failQuery, swap fails: $failSwap)', () async {
        await _createCatalogDatabase(repository.databasePath, version: 3);
        _createSlowMappingView(repository.databasePath, failQuery: failQuery);
        final remotePath = path.join(tempDir.path, 'replacement.db');
        await _createCatalogDatabase(remotePath, version: 4);
        final bytes = await File(remotePath).readAsBytes();
        var mappingFinished = false;
        final mapping = repository
            .getHebrewBookIdsForOtzariaId(1)
            .whenComplete(
              () => mappingFinished = true,
            );
        addTearDown(() async => await mapping);
        await _waitForCatalogReader(repository.databasePath);
        final updater = ExternalCatalogRepository(
          httpClient: _catalogClient(bytes),
          beforeFileRename: (_, _) {
            expect(mappingFinished, isTrue);
            if (failSwap) {
              throw const FileSystemException('Injected swap failure');
            }
          },
        );

        if (failSwap) {
          await expectLater(
            updater.updateDatabaseIfNeeded(),
            throwsA(isA<FileSystemException>()),
          );
        } else {
          expect(await updater.updateDatabaseIfNeeded(), isTrue);
        }
        expect(await mapping, failQuery ? isEmpty : hasLength(20));
        expect(await updater.getCurrentDatabaseVersion(), failSwap ? 3 : 4);
        expect(
          await repository.getHebrewBookIdsForOtzariaId(1),
          failSwap ? hasLength(20) : isEmpty,
        );
        _expectExclusiveCatalogAccess(updater.databasePath);
      });
    }

    test('קורא מיפוי אינו מעכב החלפת קטלוג בנתיב אחר', () async {
      await _createCatalogDatabase(repository.databasePath, version: 3);
      _createSlowMappingView(repository.databasePath, rowCount: 20000000);
      var mappingFinished = false;
      final originalPath = repository.databasePath;
      final mapping = repository
          .getHebrewBookIdsForOtzariaId(1)
          .whenComplete(
            () => mappingFinished = true,
          );
      addTearDown(() async => await mapping);
      await _waitForCatalogReader(originalPath);
      await Settings.setValue<String>(
        SettingsRepository.keyLibraryFolderName,
        'Other',
      );
      await Directory(path.dirname(repository.databasePath)).create();
      await _createCatalogDatabase(repository.databasePath, version: 3);
      final remotePath = path.join(tempDir.path, 'replacement.db');
      await _createCatalogDatabase(remotePath, version: 4);
      final updater = ExternalCatalogRepository(
        httpClient: _catalogClient(await File(remotePath).readAsBytes()),
        beforeFileRename: (_, _) => expect(mappingFinished, isFalse),
      );

      expect(await updater.updateDatabaseIfNeeded(), isTrue);
      expect(await updater.getCurrentDatabaseVersion(), 4);
      expect(await mapping, hasLength(20));
      _expectExclusiveCatalogAccess(originalPath);
    });

    test('שחזור קטלוג שנקטע ממתין לסיום קורא המיפוי', () async {
      final target = repository.databasePath;
      await _createCatalogDatabase(target, version: 9);
      _createSlowMappingView(target);
      final backup = Directory('$target.catalog-update-backup')..createSync();
      await _createCatalogDatabase(path.join(backup.path, '0'), version: 3);
      File(path.join(backup.path, 'state.json')).writeAsStringSync(
        '[true,false,false,false]',
        flush: true,
      );
      var mappingFinished = false;
      final mapping = repository
          .getHebrewBookIdsForOtzariaId(1)
          .whenComplete(
            () => mappingFinished = true,
          );
      addTearDown(() async => await mapping);
      await _waitForCatalogReader(target);
      final updater = ExternalCatalogRepository(
        httpClient: MockClient((_) async => http.Response('unavailable', 404)),
        beforeFileRename: (_, _) => expect(mappingFinished, isTrue),
      );

      await expectLater(updater.downloadLatestDatabase(), throwsException);
      expect(await mapping, hasLength(20));
      expect(await updater.getCurrentDatabaseVersion(), 3);
      expect(backup.existsSync(), isFalse);
      expect(await repository.getHebrewBookIdsForOtzariaId(1), isEmpty);
      _expectExclusiveCatalogAccess(target);
    });

    test('הורדת קטלוג אינה מעכבת קריאת מיפוי מהקטלוג הקיים', () async {
      await _createCatalogDatabase(repository.databasePath, version: 3);
      final db = sqlite3.open(repository.databasePath);
      createMappingTable(db);
      db.execute(
        "INSERT INTO otzaria_hebrew_books VALUES (10, 1, 'א', 1, 'high')",
      );
      db.close();
      final remotePath = path.join(tempDir.path, 'replacement.db');
      await _createCatalogDatabase(remotePath, version: 4);
      final downloadStarted = Completer<void>();
      final finishDownload = Completer<void>();
      final updater = ExternalCatalogRepository(
        httpClient: _catalogClient(
          await File(remotePath).readAsBytes(),
          downloadGate: finishDownload.future,
          onDownload: downloadStarted.complete,
        ),
      );
      final update = updater.updateDatabaseIfNeeded();
      await downloadStarted.future;
      try {
        expect(
          await repository
              .getHebrewBookIdsForOtzariaId(1)
              .timeout(
                const Duration(seconds: 5),
              ),
          [10],
        );
      } finally {
        finishDownload.complete();
        expect(await update, isTrue);
      }
    });

    test('טעינת קטלוג גדול לא חוסמת את ה-isolate הראשי (perf)', () async {
      const rowCount = 80000;
      final db = sqlite3.open(repository.databasePath);
      db.execute(
        'CREATE TABLE otzar_hahochma (book_id INTEGER PRIMARY KEY, title TEXT, '
        'authors TEXT, from_year TEXT, to_year TEXT, places TEXT, subjects TEXT)',
      );
      db.execute('BEGIN');
      final insert = db.prepare(
        'INSERT INTO otzar_hahochma VALUES (?, ?, ?, ?, ?, ?, ?)',
      );
      for (var i = 0; i < rowCount; i++) {
        insert.execute([
          i,
          'ספר $i',
          '["מחבר $i","מחבר ב"]',
          'תש"ס',
          'תשס"א',
          'ירושלים',
          'הלכה, מוסר',
        ]);
      }
      insert.close();
      db.execute('COMMIT');
      db.close();

      var maxGap = Duration.zero;
      final gapWatch = Stopwatch()..start();
      final ticker = Timer.periodic(const Duration(milliseconds: 2), (_) {
        if (gapWatch.elapsed > maxGap) maxGap = gapWatch.elapsed;
        gapWatch.reset();
      });
      final total = Stopwatch()..start();
      final books = await repository.getOtzarBooks();
      total.stop();
      ticker.cancel();
      if (gapWatch.elapsed > maxGap) maxGap = gapWatch.elapsed;

      expect(books, hasLength(rowCount));
      expect(
        maxGap.inMicroseconds,
        lessThan(total.elapsedMicroseconds ~/ 2),
        reason: 'max gap $maxGap of total ${total.elapsed}',
      );
    });

    test('טעינת הקטלוג שומרת על מיפוי, סדר ומקור זהים', () async {
      final db = sqlite3.open(repository.databasePath);
      db.execute(
        'CREATE TABLE otzar_hahochma (book_id INTEGER PRIMARY KEY, title TEXT, '
        'authors TEXT, from_year TEXT, to_year TEXT, places TEXT, subjects TEXT)',
      );
      db.execute(
        'CREATE TABLE hebrew_books (id_book INTEGER PRIMARY KEY, title TEXT, '
        'author TEXT, printing_place TEXT, printing_year TEXT, '
        'pub_date INTEGER, tags TEXT)',
      );
      final otzarRows = [
        [4, null, null, null, null, null, null],
        [3, 'beta', 'א, ב', 'תש"ס', 'תש"ס', ' ', null],
        [1, 'Alpha', null, null, 'תר"ן', 'ורשה', '["x"," ","y"]'],
        [2, 'גמרא', '["ג"]', 'תק"ע', 'תק"פ', null, 'z'],
      ];
      for (final row in otzarRows) {
        db.execute(
          'INSERT INTO otzar_hahochma VALUES (?, ?, ?, ?, ?, ?, ?)',
          row,
        );
      }
      final hebrewRows = [
        [10, null, null, null, null, null, null],
        [9, 'b', ' מחבר ', null, null, 1900, 'שו"ת, הלכה'],
        [8, 'A', null, 'וילנא', 'תרל"ה', 1875, '[bad json'],
      ];
      for (final row in hebrewRows) {
        db.execute(
          'INSERT INTO hebrew_books VALUES (?, ?, ?, ?, ?, ?, ?)',
          row,
        );
      }
      db.close();

      List<Map<String, dynamic>> dump(List<Book> books) => [
        for (final book in books) (book as ExternalLibraryBook).toJson(),
      ];
      Map<String, dynamic> expected(
        int id,
        String title,
        String? author,
        String? place,
        String? date,
        String topics,
        String link,
        String externalId,
      ) => {
        'title': title,
        'type': 'ExternalLibraryBook',
        'otzarId': id,
        'author': author,
        'pubPlace': place,
        'pubDate': date,
        'topics': topics,
        'link': link,
        'filePath': null,
        'categoryPath': null,
        'fileType': 'link',
        'heCategories': null,
        'source': 'o',
        'isUserBook': false,
        'externalLibraryId': externalId,
      };
      const otzarLink = 'https://tablet.otzar.org/book/book.php?book=';

      final otzar = await repository.getOtzarBooks();
      final hebrew = await repository.getHebrewBooks();
      final byIds = await repository.getHebrewBooksByIds([9, 8]);

      expect(
        otzar.every((b) => identical(b.source, BookSource.official)),
        isTrue,
      );
      expect(dump(otzar), [
        expected(4, '', null, null, null, '', '${otzarLink}4', 'oh:4'),
        expected(
          1,
          'Alpha',
          null,
          'ורשה',
          'תר"ן',
          'x, y',
          '${otzarLink}1',
          'oh:1',
        ),
        expected(3, 'beta', 'א, ב', null, 'תש"ס', '', '${otzarLink}3', 'oh:3'),
        expected(
          2,
          'גמרא',
          'ג',
          null,
          'תק"ע-תק"פ',
          'z',
          '${otzarLink}2',
          'oh:2',
        ),
      ]);
      final hebrewA = expected(
        8,
        'A',
        null,
        'וילנא',
        'תרל"ה',
        '[bad json',
        'https://hebrewbooks.org/8',
        'hb:8',
      );
      final hebrewB = expected(
        9,
        'b',
        'מחבר',
        null,
        '1900',
        'שו"ת, הלכה',
        'https://hebrewbooks.org/9',
        'hb:9',
      );
      expect(dump(hebrew), [
        expected(
          10,
          '',
          null,
          null,
          null,
          '',
          'https://hebrewbooks.org/10',
          'hb:10',
        ),
        hebrewA,
        hebrewB,
      ]);
      expect(
        dump(
          byIds,
        )..sort((a, b) => (a['otzarId'] as int).compareTo(b['otzarId'] as int)),
        [hebrewA, hebrewB],
      );
    });

    for (final (tableName, idColumn, load)
        in <(String, String, Future<List<Book>> Function())>[
          ('otzar_hahochma', 'book_id', () => repository.getOtzarBooks()),
          ('hebrew_books', 'id_book', () => repository.getHebrewBooks()),
        ]) {
      test('$tableName שומר ברירות מחדל, סדר ורשימה באורך קבוע', () async {
        final db = sqlite3.open(repository.databasePath);
        db.execute('CREATE TABLE $tableName ($idColumn INTEGER, title TEXT)');
        db.close();
        expect(await load(), isEmpty);
        final writer = sqlite3.open(repository.databasePath);
        writer.execute(
          "INSERT INTO $tableName VALUES (3, 'beta'), (1, NULL), "
          "(2, 'Alpha'), (4, 'alpha')",
        );
        final expectedIds = writer
            .select('SELECT * FROM $tableName ORDER BY title COLLATE NOCASE')
            .map((row) => row[idColumn])
            .toList();
        writer.close();
        final books = await load();
        expect(
          books.map((book) => (book as ExternalLibraryBook).id),
          expectedIds,
        );
        expect(books.map((book) => book.title), ['', 'Alpha', 'alpha', 'beta']);
        for (final book in books.cast<ExternalLibraryBook>()) {
          expect(book.author, isNull);
          expect(book.pubPlace, isNull);
          expect(book.pubDate, isNull);
          expect(book.topics, '');
        }
        expect(() => books.clear(), throwsUnsupportedError);
        _expectExclusiveCatalogAccess(repository.databasePath);
      });

      test(
        '$tableName כשל מיפוי מבטל גם תוצאות קודמות ומשחרר נעילות',
        () async {
          final db = sqlite3.open(repository.databasePath);
          db.execute('CREATE TABLE $tableName ($idColumn, title TEXT)');
          db.execute(
            "INSERT INTO $tableName VALUES (1, 'a'), ('invalid', 'b')",
          );
          db.close();
          expect(await load(), isEmpty);
          _expectExclusiveCatalogAccess(repository.databasePath);
          final repair = sqlite3.open(repository.databasePath);
          repair.execute(
            "UPDATE $tableName SET $idColumn = 2 WHERE title = 'b'",
          );
          repair.close();
          expect((await load()).map((book) => book.title), ['a', 'b']);
        },
      );

      test(
        '$tableName שגיאת SQLite באמצע הקריאה אינה משאירה תוצאות או נעילה',
        () async {
          final db = sqlite3.open(repository.databasePath);
          db.execute('CREATE TABLE source_catalog (id INTEGER, title TEXT)');
          db.execute("INSERT INTO source_catalog VALUES (1, 'a'), (2, 'b')");
          db.execute(
            'CREATE INDEX titles ON source_catalog(title COLLATE NOCASE)',
          );
          db.execute(
            'CREATE VIEW $tableName AS SELECT title, '
            'CASE WHEN id = 2 THEN abs(-9223372036854775808) '
            'ELSE id END AS $idColumn FROM source_catalog',
          );
          final probe = db.prepare(
            'SELECT * FROM $tableName ORDER BY title COLLATE NOCASE',
          );
          try {
            final cursor = probe.selectCursor();
            expect(cursor.moveNext(), isTrue);
            expect(cursor.current[idColumn], 1);
            expect(() => cursor.moveNext(), throwsA(isA<SqliteException>()));
          } finally {
            probe.close();
            db.close();
          }
          expect(await load(), isEmpty);
          _expectExclusiveCatalogAccess(repository.databasePath);
        },
      );

      test('$tableName כשל בהכנת השאילתה משחרר את המסד', () async {
        final db = sqlite3.open(repository.databasePath);
        db.execute('CREATE TABLE unrelated (id INTEGER)');
        db.close();
        expect(await load(), isEmpty);
        _expectExclusiveCatalogAccess(repository.databasePath);
      });
    }

    test('getOtzarBooks מחזיר רשימה ריקה כשה-DB לא קיים', () async {
      expect(await repository.databaseExists(), isFalse);
      expect(await repository.getOtzarBooks(), isEmpty);
      expect(await repository.getHebrewBooks(), isEmpty);
    });
  });
}

void _createSlowMappingView(
  String dbPath, {
  bool failQuery = false,
  int rowCount = 2000000,
}) {
  final db = sqlite3.open(dbPath);
  try {
    db.execute('''
      CREATE VIEW otzaria_hebrew_books AS
      WITH RECURSIVE numbers(x) AS (
        VALUES(1) UNION ALL SELECT x + 1 FROM numbers WHERE x < $rowCount
      )
      SELECT ${failQuery ? 'abs(-9223372036854775808 + (x != $rowCount))' : 'x'} AS hb_id,
        1 AS otzaria_id, 0 AS is_best, x AS confidence FROM numbers, db_meta
    ''');
  } finally {
    db.close();
  }
}

http.Client _catalogClient(
  List<int> bytes, {
  Future<void>? downloadGate,
  void Function()? onDownload,
}) => MockClient((request) async {
  if (request.url.toString() == ExternalCatalogRepository.releaseApiUrl) {
    return http.Response(
      jsonEncode({
        'tag_name': 'db-v4',
        'assets': [
          {
            'name': DatabaseConstants.externalCatalogDatabaseFileName,
            'browser_download_url': 'https://example.com/catalog.db',
          },
          {
            'name': DatabaseConstants.externalCatalogVersionFileName,
            'browser_download_url': 'https://example.com/version.txt',
          },
        ],
      }),
      200,
    );
  }
  if (request.url.path == '/version.txt') return http.Response('4', 200);
  onDownload?.call();
  if (downloadGate != null) {
    await downloadGate;
  }
  return http.Response.bytes(bytes, 200);
});

Future<void> _waitForCatalogReader(String dbPath) async {
  final probe = sqlite3.open(dbPath);
  final watch = Stopwatch()..start();
  try {
    while (watch.elapsed < const Duration(seconds: 5)) {
      try {
        probe.execute('BEGIN EXCLUSIVE');
        probe.execute('ROLLBACK');
      } on SqliteException catch (error) {
        if (error.resultCode == 5) return;
        rethrow;
      }
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    fail('Mapping reader never acquired its SQLite lock');
  } finally {
    probe.close();
  }
}

void _expectExclusiveCatalogAccess(String dbPath) {
  final db = sqlite3.open(dbPath);
  try {
    db.execute('PRAGMA busy_timeout=0');
    db.execute('BEGIN EXCLUSIVE');
    db.execute('ROLLBACK');
  } finally {
    db.close();
  }
}

Future<void> _createCatalogDatabase(
  String dbPath, {
  required int version,
}) async {
  final db = sqlite3.open(dbPath);
  db.execute('''
        CREATE TABLE db_meta (
          key TEXT PRIMARY KEY,
          value TEXT NOT NULL
        )
      ''');
  db.execute('''
        CREATE TABLE otzar_hahochma (
          book_id INTEGER PRIMARY KEY,
          title TEXT
        )
      ''');
  db.execute('''
        CREATE TABLE hebrew_books (
          id_book INTEGER PRIMARY KEY,
          title TEXT
        )
      ''');
  db.execute('INSERT INTO db_meta (key, value) VALUES (?, ?)', [
    'version',
    version.toString(),
  ]);
  db.close();
}

Future<void> _createOrphanWalCatalog(String target) async {
  await _createCatalogDatabase(target, version: 3);
  final db = sqlite3.open(target);
  final files = <String, List<int>>{};
  try {
    db.execute('PRAGMA journal_mode=WAL');
    db.execute('PRAGMA wal_autocheckpoint=0');
    db.execute("UPDATE db_meta SET value='4' WHERE key='version'");
    for (final suffix in ['', '-wal', '-shm']) {
      final file = File('$target$suffix');
      if (file.existsSync()) files[suffix] = file.readAsBytesSync();
    }
  } finally {
    db.close();
  }
  // משחזר snapshot עקבי של קריסה לפני checkpoint, ללא handle חי.
  for (final entry in files.entries) {
    File('$target${entry.key}').writeAsBytesSync(entry.value, flush: true);
  }
}

void _expectCatalogIntegrity(String target) {
  final db = sqlite3.open(target, mode: OpenMode.readOnly);
  try {
    expect(db.select('PRAGMA quick_check').single.values.single, 'ok');
  } finally {
    db.close();
  }
}

class _LocalSourceClient extends http.BaseClient implements LocalSourceClient {
  _LocalSourceClient(this._inner);

  final http.Client _inner;

  @override
  bool get isLocalSource => true;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _inner.send(request);
}

class _CatalogDataRepository extends DataRepository {
  _CatalogDataRepository(this.catalog);

  final ExternalCatalogRepository catalog;

  @override
  Future<List<ExternalLibraryBook>> getOtzarBooks() => catalog.getOtzarBooks();
}
