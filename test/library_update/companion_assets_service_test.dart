import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/external_catalog/repository/external_catalog_repository.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:otzaria/search/magic_dictionary_downloader.dart';
import 'package:otzaria/tools/biographies/data/biographies_downloader.dart';
import 'package:otzaria/utils/file/zstd_stream_extractor.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('companion-assets'));
  tearDown(() => tmp.deleteSync(recursive: true));
  CompanionAssetsService service({
    _FakeCatalogRepository? catalog,
    _FakeDictionaryDownloader? dictionary,
    void Function()? invalidate,
    List<Uri>? requests,
  }) => CompanionAssetsService(
    clientFactory: () => MockClient((r) async {
      requests?.add(r.url);
      return http.Response('', 404);
    }),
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

  group('רישום כשל ב-errors.txt', () {
    Future<String> logAfterFailure(Object failure) async {
      AppPaths.debugOverrideDataRootPath(tmp.path);
      addTearDown(() => AppPaths.debugOverrideDataRootPath(null));
      await service(
        dictionary: _FakeDictionaryDownloader(failure: failure),
      ).verifyAndUpdate();
      await ErrorLogFile.flushPending();
      final file = ErrorLogFile.resolveFile();
      return file.existsSync() ? file.readAsStringSync() : '';
    }

    test('כשל אמיתי נרשם', () async {
      expect(
        await logAfterFailure(StateError('boom')),
        contains('dictionary update failed'),
      );
    });

    test('ביטול אינו נרשם ככשל', () async {
      expect(
        await logAfterFailure(http.RequestAbortedException()),
        isNot(contains('update failed')),
      );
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
      final folder = Directory(
        p.join(tmp.path, DatabaseConstants.talmudBavliFolderName),
      )..createSync();
      final pdf = File(p.join(folder.path, 'ברכות.pdf'))
        ..writeAsStringSync('existing PDF');
      final marker = File(p.join(folder.path, '.version'))
        ..writeAsStringSync('old release');
      final requests = <Uri>[];
      await service(requests: requests).verifyAndUpdate();
      expect(requests, isEmpty);
      expect(pdf.readAsStringSync(), 'existing PDF');
      expect(marker.readAsStringSync(), 'old release');
    },
  );
  test(
    'library discovery recovers the Bavli backup from an interrupted swap',
    () async {
      final target = p.join(tmp.path, DatabaseConstants.talmudBavliFolderName);
      final backup = Directory('$target.update-old')..createSync();
      File(p.join(backup.path, 'ברכות.pdf')).writeAsStringSync('existing PDF');

      final discovered = await DatabaseConstants.findBundledTalmudBavliPdfs([
        target,
      ]);

      expect(discovered.path, target);
      expect(discovered.files, [p.join(target, 'ברכות.pdf')]);
      expect(backup.existsSync(), isFalse);
      expect(File(discovered.files.single).readAsStringSync(), 'existing PDF');
    },
  );

  test('offline preservation still copies personal nested files with its output limit', () async {
    final source = Directory(p.join(tmp.path, 'source'))..createSync();
    final nested = Directory(p.join(source.path, 'notes'))..createSync();
    File(p.join(nested.path, 'personal.pdf')).writeAsStringSync('123456');
    final staged = Directory(p.join(tmp.path, 'staged'))..createSync();
    await expectLater(
      CompanionAssetsService.preserveTalmudEntries(
        source.list(),
        staged,
        maxOutputBytes: 5,
        isCancelled: () => false,
      ),
      throwsA(isA<ZstdOutputLimitExceeded>()),
    );
    expect(
      File(p.join(nested.path, 'personal.pdf')).readAsStringSync(),
      '123456',
    );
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
  _FakeDictionaryDownloader({this.failure})
    : super(client: MockClient((_) async => http.Response('', 404)));

  final Object? failure;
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
    if (failure != null) throw failure!;
    return true;
  }

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}
