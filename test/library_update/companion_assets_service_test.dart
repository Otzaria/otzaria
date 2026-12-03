import 'dart:async';
import 'dart:convert';

import 'package:otzaria/core/download_network_policy.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_data_updater.dart';

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/external_catalog/repository/external_catalog_repository.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:otzaria/search/magic_dictionary_downloader.dart';
import 'package:otzaria/tools/biographies/data/biographies_downloader.dart';
import 'package:otzaria/utils/file/zstd_stream_extractor.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart';

void main() {
  late Directory tmp;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('companion_assets_test');
    AppPaths.debugOverrideDataRootPath(tmp.path);
  });
  tearDown(() async {
    AppPaths.debugOverrideDataRootPath(null);
    await tmp.delete(recursive: true);
  });

  CompanionAssetsService service({
    http.Client? client,
    _FakeCatalogRepository? catalog,
    _FakeDictionaryDownloader? dictionary,
    void Function()? invalidate,
  }) => CompanionAssetsService(
    clientFactory: () =>
        client ?? MockClient((_) async => http.Response('', 404)),
    catalogRepository: () => catalog ?? _FakeCatalogRepository(exists: true),
    dictionaryFactory: () => dictionary ?? _FakeDictionaryDownloader(),
    biographiesFactory: _FakeBiographiesDownloader.new,
    invalidateExternalBooksCache: invalidate ?? () {},
  );

  test('library verification never requests a Bavli PDF archive', () async {
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      expect(request.method, 'GET');
      expect(request.url.toString(), DafDataUpdater.latestReleaseApi);
      return http.Response('', 404);
    });
    final catalog = _FakeCatalogRepository(exists: true);
    final dictionary = _FakeDictionaryDownloader();
    final messages = <String>[];
    expect(
      await service(
        client: client,
        catalog: catalog,
        dictionary: dictionary,
      ).verifyAndUpdate(onStatus: (message, _) => messages.add(message)),
      isFalse,
    );
    // Exact allowlist: a metadata probe is allowed, PDF/file downloads are not.
    expect(requests, [Uri.parse(DafDataUpdater.latestReleaseApi)]);
    expect(messages, contains('טרם פורסמו נתוני צורת הדף להורדה'));
    expect(catalog.updateCalled, isTrue);
    expect(catalog.downloadCalled, isFalse);
    expect(dictionary.ensureCalled, isTrue);
    expect(dictionary.disposed, isTrue);
  });

  test('general verified file downloads remain available', () async {
    final client = MockClient(
      (request) async => http.Response.bytes([1, 2, 3], 200),
    );
    final dest = p.join(tmp.path, 'data.bin');
    await service(client: client).downloadVerifiedFile(
      url: 'https://example.test/data.bin',
      destPath: dest,
      resumeIdentity: 'data-v1',
      expectedSize: 3,
    );
    expect(await File(dest).readAsBytes(), [1, 2, 3]);
  });

  test(
    'import preserves a personal PDF missing from the imported archive',
    () async {
      final source = await Directory(p.join(tmp.path, 'source')).create();
      final dest = await Directory(p.join(tmp.path, 'dest')).create();
      await File(p.join(source.path, 'personal.pdf')).writeAsBytes([1, 2, 3]);
      await File(p.join(source.path, 'existing.pdf')).writeAsBytes([9]);
      await File(p.join(dest.path, 'existing.pdf')).writeAsBytes([8]);
      await CompanionAssetsService.preserveTalmudEntries(
        source.list(),
        dest,
        maxOutputBytes: 20,
        isCancelled: () => false,
      );
      expect(await File(p.join(dest.path, 'personal.pdf')).readAsBytes(), [
        1,
        2,
        3,
      ]);
      expect(await File(p.join(dest.path, 'existing.pdf')).readAsBytes(), [8]);
      expect(await File(p.join(source.path, 'personal.pdf')).readAsBytes(), [
        1,
        2,
        3,
      ]);
    },
  );

  test(
    'import preservation honors cancellation before changing files',
    () async {
      final dest = await Directory(p.join(tmp.path, 'dest')).create();
      await expectLater(
        CompanionAssetsService.preserveTalmudEntries(
          const Stream<FileSystemEntity>.empty(),
          dest,
          maxOutputBytes: 20,
          isCancelled: () => true,
        ),
        throwsA(isA<PatchDownloadCancelled>()),
      );
      expect(await dest.list().isEmpty, isTrue);
    },
  );

  test('import preservation enforces the byte limit', () async {
    final source = await File(p.join(tmp.path, 'personal.pdf'))
        .writeAsBytes([1, 2, 3]);
    final dest = await Directory(p.join(tmp.path, 'dest')).create();
    await expectLater(
      CompanionAssetsService.preserveTalmudEntries(
        Stream<FileSystemEntity>.value(source),
        dest,
        maxOutputBytes: 2,
        isCancelled: () => false,
      ),
      throwsA(isA<ZstdOutputLimitExceeded>()),
    );
    expect(await source.readAsBytes(), [1, 2, 3]);
  });

  Future<void> withIsolatedTransfers(Future<void> Function() action) async {
    final profileRoot = AppPaths.cachedDataRootPath;
    expect(profileRoot, isNotNull);
    expect(p.basename(profileRoot!), startsWith('otzaria_test_data_'));
    expect(p.isWithin(profileRoot, ErrorLogFile.resolvePath()), isTrue);
    final transfers = Directory(p.join(tmp.path, 'isolated-transfers'));
    await transfers.create();
    try {
      await IOOverrides.runZoned(
        action,
        getSystemTempDirectory: () => transfers,
      );
    } finally {
      await ErrorLogFile.flushPending();
    }
  }

  group('Talmud archive installability', () {
    for (final layout in ['empty', 'non-PDF', 'nested-PDF']) {
      test(
        '$layout extraction preserves the previous valid installation',
        () async {
          await withIsolatedTransfers(() async {
            createTalmudDir(markerTag: 'v1.0.0');
            final original = File(p.join(talmudDir(), 'ברכות.pdf'));
            final originalBytes = await original.readAsBytes();
            final userFile = File(p.join(talmudDir(), 'הערות', 'user.pdf'));
            await userFile.parent.create();
            await userFile.writeAsString('original user content');
            final requests = <Uri>[];
            final phases = <CompanionAssetPhase>[];
            var extractionCount = 0;
            var invalidations = 0;
            String? stagePath;
            String? archivePath;
            final changed = await service(
              client: releaseClient(requested: requests),
              invalidateLibrary: () => invalidations++,
              extractor:
                  (
                    archive,
                    stage,
                    progress, {
                    required maxOutputBytes,
                    isCancelled,
                  }) async {
                    extractionCount++;
                    archivePath = archive;
                    stagePath = stage;
                    expect(p.dirname(archive), Directory.systemTemp.path);
                    final extracted = Directory(
                      p.join(stage, DatabaseConstants.talmudBavliFolderName),
                    );
                    await extracted.create();
                    if (layout == 'non-PDF') {
                      await File(p.join(extracted.path, 'README.txt'))
                          .writeAsString('no PDFs');
                      await Directory(p.join(extracted.path, 'looks-like.pdf'))
                          .create();
                    } else if (layout == 'nested-PDF') {
                      final nested = File(
                        p.join(extracted.path, 'nested', 'new.pdf'),
                      );
                      await nested.parent.create();
                      await nested.writeAsString('nested PDF');
                    }
                    progress?.call(1.0);
                  },
            ).verifyAndUpdate(onStatus: (_, phase) => phases.add(phase));

            expect(extractionCount, 1);
            expect(
              requests.where((uri) => uri.toString() == assetUrl),
              hasLength(1),
            );
            expect(
              changed,
              isFalse,
              reason: 'An archive without a direct PDF must retain the installed library.',
            );
            expect(await original.readAsBytes(), originalBytes);
            expect(readMarker(), 'v1.0.0');
            expect(await userFile.readAsString(), 'original user content');
            expect(invalidations, 0);
            expect(phases, isNot(contains(CompanionAssetPhase.applying)));
            expect(Directory(stagePath!).existsSync(), isFalse);
            expect(
              Directory('${talmudDir()}.update-old').existsSync(),
              isFalse,
            );
            for (final suffix in ['', '.meta', '.resume']) {
              expect(File('$archivePath$suffix').existsSync(), isFalse);
            }
          });
        },
      );
    }

    test(
      'a direct uppercase PDF installs while preserving user subdirectories',
      () async {
        await withIsolatedTransfers(() async {
          createTalmudDir(markerTag: 'v1.0.0');
          final userFile = File(p.join(talmudDir(), 'הערות', 'user.pdf'));
          await userFile.parent.create();
          await userFile.writeAsString('original user content');
          var invalidations = 0;
          String? stagePath;
          final changed = await service(
            invalidateLibrary: () => invalidations++,
            extractor:
                (
                  _,
                  stage,
                  progress, {
                  required maxOutputBytes,
                  isCancelled,
                }) async {
                  stagePath = stage;
                  final extracted = Directory(
                    p.join(stage, DatabaseConstants.talmudBavliFolderName),
                  );
                  await extracted.create();
                  await File(p.join(extracted.path, 'new.PDF'))
                      .writeAsString('new PDF bytes');
                  await File(p.join(extracted.path, 'README.txt'))
                      .writeAsString('release metadata');
                  progress?.call(1.0);
                },
          ).verifyAndUpdate();

          expect(changed, isTrue);
          expect(readMarker(), tag);
          expect(
            await File(p.join(talmudDir(), 'new.PDF')).readAsString(),
            'new PDF bytes',
          );
          expect(File(p.join(talmudDir(), 'ברכות.pdf')).existsSync(), isFalse);
          expect(await userFile.readAsString(), 'original user content');
          expect(invalidations, 1);
          expect(Directory(stagePath!).existsSync(), isFalse);
          expect(Directory('${talmudDir()}.update-old').existsSync(), isFalse);
        });
      },
    );
  });

  for (final asset in ['dictionary', 'biographies']) {
    test('ביטול עדכון בזמן המתנת $asset ל־WiFi מסיים בלי בקשת קובץ', () async {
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
      var fileRequests = 0;
      final metadata = MockClient((request) async {
        if (request.url.path.endsWith('/releases/latest')) {
          return http.Response(
            jsonEncode({
              'tag_name': 'new',
              'assets': [
                {
                  'browser_download_url': asset == 'dictionary'
                      ? 'https://example.com/lexical-v2.db'
                      : 'https://example.com/biographies-app.json.gz',
                  'size': 100,
                },
              ],
            }),
            200,
          );
        }
        fileRequests++;
        return http.Response('', 500);
      });
      final service = CompanionAssetsService(
        catalogRepository: () => _FakeCatalogRepository(exists: true),
        dictionaryFactory: () => asset == 'dictionary'
            ? MagicDictionaryDownloader(
                client: metadata,
                destinationProvider: () async => p.join(tmp.path, 'lexical.db'),
              )
            : _FakeDictionaryDownloader(),
        biographiesFactory: () => asset == 'biographies'
            ? BiographiesDownloader(
                client: metadata,
                destinationProvider: () async =>
                    p.join(tmp.path, 'biographies.json.gz'),
              )
            : _FakeBiographiesDownloader(),
        invalidateExternalBooksCache: () {},
      );
      var cancelled = false;
      final waiting = Completer<void>();
      final result = service.verifyAndUpdate(
        isCancelled: () => cancelled,
        onStatus: (message, phase) {
          if (message == CommonMessages.waitingForWifi &&
              !waiting.isCompleted) {
            waiting.complete();
          }
        },
      );
      await waiting.future.timeout(const Duration(seconds: 2));
      expect(fileRequests, 0);
      cancelled = true;
      expect(await result.timeout(const Duration(seconds: 1)), isFalse);
      expect(fileRequests, 0);
    });
  }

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
      final dictionary = _FakeDictionaryDownloader();
      final requests = <Uri>[];
      var invalidated = 0;
      final client = MockClient((request) async {
        requests.add(request.url);
        expect(request.url.toString(), DafDataUpdater.latestReleaseApi);
        return http.Response('', 404);
      });
      final changed = await service(
        client: client,
        catalog: catalog,
        dictionary: dictionary,
        invalidate: () => invalidated++,
      ).verifyAndUpdate();
      expect(catalog.downloadCalled, isTrue);
      expect(catalog.updateCalled, isFalse);
      expect(invalidated, 1);
      expect(dictionary.ensureCalled, isTrue);
      expect(dictionary.disposed, isTrue);
      expect(requests, [Uri.parse(DafDataUpdater.latestReleaseApi)]);
      expect(changed, isTrue);
    });
  });

  test('המילון: ensureLatest נקרא ו-dispose משוחרר', () async {
    final dictionary = _FakeDictionaryDownloader();
    await service(dictionary: dictionary).verifyAndUpdate();
    expect(dictionary.ensureCalled, isTrue);
    expect(dictionary.disposed, isTrue);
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
