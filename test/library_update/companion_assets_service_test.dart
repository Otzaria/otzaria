import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/external_catalog/repository/external_catalog_repository.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:otzaria/search/magic_dictionary_downloader.dart';
import 'package:otzaria/tools/biographies/data/biographies_downloader.dart';
import 'package:otzaria/utils/file/zstd_stream_extractor.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('companion-assets'));
  tearDown(() => tmp.deleteSync(recursive: true));
  String dbForSchema(int? schema, {bool legacy = false}) {
    final file = '${tmp.path}/seforim.db';
    final db = sqlite3.open(file);
    try {
      if (legacy) {
        for (final table in ['category', 'book', 'line']) {
          db.execute('CREATE TABLE $table (id INTEGER PRIMARY KEY)');
        }
      } else {
        db.execute('CREATE TABLE schema_meta (key TEXT, value TEXT)');
        if (schema != null) {
          db.execute(
            "INSERT INTO schema_meta VALUES ('db_schema_version', ?)",
            [schema],
          );
        }
      }
    } finally {
      db.dispose();
    }
    return file;
  }

  CompanionAssetsService service({
    _FakeCatalogRepository? catalog,
    _FakeDictionaryDownloader? dictionary,
    void Function()? invalidate,
    List<Uri>? requests,
    CompanionTarExtractor? extract,
    http.Response Function(http.Request)? respond,
    String? database,
  }) => CompanionAssetsService(
    clientFactory: () => MockClient((r) async {
      requests?.add(r.url);
      return respond?.call(r) ?? http.Response('', 404);
    }),
    databasePath: () => database ?? '${tmp.path}/missing.db',
    talmudDirsProvider: () => [
      '${tmp.path}/${DatabaseConstants.talmudBavliFolderName}',
    ],
    extractTarArchive: extract,
    invalidateLibraryCaches: () {},
    catalogRepository: () => catalog ?? _FakeCatalogRepository(exists: true),
    dictionaryFactory: () => dictionary ?? _FakeDictionaryDownloader(),
    biographiesFactory: _FakeBiographiesDownloader.new,
    invalidateExternalBooksCache: invalidate ?? () {},
  );
  group('קטלוג otzar-HB', () {
    test('קיים → בודק עדכון; עדכון בפועל מרענן את הקאש', () async {
      final catalog = _FakeCatalogRepository(exists: true, updateResult: true);
      final phases = <CompanionAssetPhase>[];
      var invalidated = 0;
      final changed = await service(
        catalog: catalog,
        invalidate: () => invalidated++,
      ).verifyAndUpdate(onStatus: (_, phase) => phases.add(phase));

      expect(catalog.updateCalled, isTrue);
      expect(catalog.downloadCalled, isFalse);
      expect(invalidated, 1);
      expect(changed, isTrue);
      expect(phases, contains(CompanionAssetPhase.checking));
      expect(phases, contains(CompanionAssetPhase.downloading));
    });

    test('קיים ומעודכן → לא מדווח שינוי', () async {
      final catalog = _FakeCatalogRepository(exists: true);
      final changed = await service(catalog: catalog).verifyAndUpdate();
      expect(changed, isFalse);
    });

    test('חסר → מוריד', () async {
      final catalog = _FakeCatalogRepository(exists: false);
      final changed = await service(catalog: catalog).verifyAndUpdate();
      expect(catalog.downloadCalled, isTrue);
      expect(changed, isTrue);
    });
  });

  test('המילון: ensureLatest נקרא ו-dispose משוחרר', () async {
    final dictionary = _FakeDictionaryDownloader();
    await service(dictionary: dictionary).verifyAndUpdate();
    expect(dictionary.ensureCalled, isTrue);
    expect(dictionary.disposed, isTrue);
  });
  test(
    'no Bavli or separate page database is requested and existing PDFs remain',
    () async {
      final folder = Directory('${tmp.path}/תלמוד בבלי')..createSync();
      final pdf = File('${folder.path}/ברכות.pdf')
        ..writeAsStringSync('existing PDF');
      final marker = File('${folder.path}/.version')
        ..writeAsStringSync('old release');
      final requests = <Uri>[];
      await service(
        requests: requests,
        database: dbForSchema(8),
      ).verifyAndUpdate();
      expect(requests, isEmpty);
      expect(pdf.readAsStringSync(), 'existing PDF');
      expect(marker.readAsStringSync(), 'old release');
    },
  );
  test(
    'unrecognized metadata skips network; schema 8 still recovers old PDFs',
    () async {
      final requests = <Uri>[];
      final dbPath = dbForSchema(null);
      final repository = service(requests: requests, database: dbPath);
      expect(await repository.verifyAndUpdate(), isFalse);
      expect(requests, isEmpty);

      final db = sqlite3.open(dbPath);
      db.execute("INSERT INTO schema_meta VALUES ('db_schema_version', '8')");
      db.dispose();
      final targetPath =
          '${tmp.path}/${DatabaseConstants.talmudBavliFolderName}';
      final backup = Directory('$targetPath.update-old')..createSync();
      File('${backup.path}/ברכות.pdf').writeAsStringSync('old PDF');
      final discovered = await DatabaseConstants.findBundledTalmudBavliPdfs([
        targetPath,
      ]);
      expect(discovered.files, ['$targetPath/ברכות.pdf']);
      expect(backup.existsSync(), isFalse);
      expect(requests, isEmpty);
    },
  );

  for (final schema in [6, 7, null]) {
    test(
      'schema ${schema ?? "legacy without metadata"} installs Bavli PDFs',
      () async {
        final dbPath = dbForSchema(schema, legacy: schema == null);
        final requests = <Uri>[];
        final serviceWithArchive = service(
          database: dbPath,
          requests: requests,
          respond: (request) => request.url.path.endsWith('/latest')
              ? http.Response(
                  jsonEncode({
                    'tag_name': 'bavli-fixture',
                    'assets': [
                      {
                        'name': DatabaseConstants.talmudBavliArchiveFileName,
                        'browser_download_url': 'https://example.test/bavli',
                        'size': 3,
                      },
                    ],
                  }),
                  200,
                )
              : http.Response('pdf', 200),
          extract:
              (
                archive,
                stage,
                progress, {
                required maxOutputBytes,
                isCancelled,
              }) async {
                expect(File(archive).readAsStringSync(), 'pdf');
                final folder = Directory(
                  '$stage/${DatabaseConstants.talmudBavliFolderName}',
                )..createSync();
                File('${folder.path}/ברכות.pdf').writeAsStringSync('installed');
              },
        );
        final changed = await IOOverrides.runZoned(
          serviceWithArchive.verifyAndUpdate,
          getSystemTempDirectory: () => tmp,
        );
        expect(changed, isTrue);
        expect(requests.map((uri) => uri.path), contains('/bavli'));
        final folder = '${tmp.path}/${DatabaseConstants.talmudBavliFolderName}';
        expect(File('$folder/ברכות.pdf').readAsStringSync(), 'installed');
        expect(File('$folder/.version').readAsStringSync(), 'bavli-fixture');
      },
    );
  }

  test('offline preservation still copies personal nested files with its output limit', () async {
    final source = Directory('${tmp.path}/source')..createSync();
    final nested = Directory('${source.path}/notes')..createSync();
    File('${nested.path}/personal.pdf').writeAsStringSync('123456');
    final staged = Directory('${tmp.path}/staged')..createSync();
    await expectLater(
      CompanionAssetsService.preserveTalmudEntries(
        source.list(),
        staged,
        maxOutputBytes: 5,
        isCancelled: () => false,
      ),
      throwsA(isA<ZstdOutputLimitExceeded>()),
    );
    expect(File('${nested.path}/personal.pdf').readAsStringSync(), '123456');
  });
}

class _FakeCatalogRepository extends ExternalCatalogRepository {
  _FakeCatalogRepository({required this.exists, this.updateResult = false})
    : super(httpClient: MockClient((_) async => http.Response('', 404)));

  final bool exists;
  final bool updateResult;
  bool updateCalled = false;
  bool downloadCalled = false;

  @override
  Future<bool> databaseExists() async => exists;

  @override
  Future<bool> updateDatabaseIfNeeded({
    void Function()? onUpdateAvailable,
    bool Function()? isCancelled,
    void Function(int received, int? total)? onDownloadProgress,
    void Function(double)? onExtractionProgress,
    void Function()? onWaitingForWifi,
  }) async {
    updateCalled = true;
    if (updateResult) onUpdateAvailable?.call();
    return updateResult;
  }

  @override
  Future<void> downloadLatestDatabase({
    bool Function()? isCancelled,
    void Function(int received, int? total)? onDownloadProgress,
    void Function(double)? onExtractionProgress,
    void Function()? onWaitingForWifi,
  }) async {
    downloadCalled = true;
  }
}

class _FakeBiographiesDownloader extends BiographiesDownloader {
  _FakeBiographiesDownloader()
    : super(client: MockClient((_) async => http.Response('', 404)));

  @override
  Future<bool> ensureLatest({
    bool force = false,
    void Function()? checkCancelled,
    void Function()? onWaitingForWifi,
  }) async => false;
}

class _FakeDictionaryDownloader extends MagicDictionaryDownloader {
  _FakeDictionaryDownloader()
    : super(client: MockClient((_) async => http.Response('', 404)));

  bool ensureCalled = false;
  bool disposed = false;

  @override
  Future<bool> ensureLatest({
    void Function(double progress)? onProgress,
    bool force = false,
    void Function()? checkCancelled,
    void Function()? onWaitingForWifi,
  }) async {
    ensureCalled = true;
    return true;
  }

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}
