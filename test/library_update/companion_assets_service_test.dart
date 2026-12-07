import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/download_network_policy.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/external_catalog/repository/external_catalog_repository.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:otzaria/search/magic_dictionary_downloader.dart';
import 'package:otzaria/tools/biographies/data/biographies_downloader.dart';
import 'package:otzaria/utils/file/zstd_stream_extractor.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart';

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('companion_assets_test');
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  const tag = 'v2.0.0';
  const assetUrl = 'https://x/talmud_bavli_latest.tar.zst';

  MockClient releaseClient({List<Uri>? requested}) {
    return MockClient((request) async {
      requested?.add(request.url);
      if (request.url.path.contains('releases/latest')) {
        return http.Response(
          jsonEncode({
            'tag_name': tag,
            'assets': [
              {
                'name': DatabaseConstants.talmudBavliArchiveFileName,
                'browser_download_url': assetUrl,
              },
            ],
          }),
          200,
        );
      }
      if (request.url.toString() == assetUrl) {
        return http.Response.bytes([1, 2, 3], 200);
      }
      return http.Response('not found', 404);
    });
  }

  Future<void> createValidExtractedTalmud(String outputDir) async {
    final extracted = Directory(
      p.join(outputDir, DatabaseConstants.talmudBavliFolderName),
    );
    await extracted.create(recursive: true);
    await File(p.join(extracted.path, 'new.pdf')).writeAsString('new');
  }

  CompanionAssetsService service({
    http.Client? client,
    _FakeCatalogRepository? catalog,
    _FakeDictionaryDownloader? dictionary,
    List<({String archive, String outputDir})>? extractions,
    List<String>? talmudDirs,
    void Function()? invalidate,
    void Function()? invalidateLibrary,
    bool failExtraction = false,
    Object? extractionError,
    CompanionTarExtractor? extractor,
    int maxExtractedBytes = kDefaultMaxExtractedBytes,
  }) {
    return CompanionAssetsService(
      clientFactory: () => client ?? releaseClient(),
      catalogRepository: () => catalog ?? _FakeCatalogRepository(exists: true),
      dictionaryFactory: () => dictionary ?? _FakeDictionaryDownloader(),
      biographiesFactory: _FakeBiographiesDownloader.new,
      maxExtractedBytes: maxExtractedBytes,
      extractTarArchive:
          extractor ??
          (
            archive,
            outputDir,
            onProgress, {
            required maxOutputBytes,
            isCancelled,
          }) async {
            if (failExtraction) throw const FormatException('הארכיון פגום');
            if (extractionError != null) throw extractionError;
            extractions?.add((archive: archive, outputDir: outputDir));
            onProgress?.call(0.5);
            onProgress?.call(1.0);
            await createValidExtractedTalmud(outputDir);
          },
      talmudDirsProvider: () =>
          talmudDirs ??
          [p.join(tmp.path, DatabaseConstants.talmudBavliFolderName)],
      invalidateExternalBooksCache: invalidate ?? () {},
      invalidateLibraryCaches: invalidateLibrary ?? () {},
    );
  }

  String talmudDir() =>
      p.join(tmp.path, DatabaseConstants.talmudBavliFolderName);

  void createTalmudDir({String? markerTag}) {
    final dir = Directory(talmudDir())..createSync(recursive: true);
    File(p.join(dir.path, 'ברכות.pdf')).writeAsStringSync('pdf');
    if (markerTag != null) {
      File(
        p.join(dir.path, CompanionAssetsService.talmudVersionFileName),
      ).writeAsStringSync(markerTag);
    }
  }

  String? readMarker() {
    final f = File(
      p.join(talmudDir(), CompanionAssetsService.talmudVersionFileName),
    );
    return f.existsSync() ? f.readAsStringSync().trim() : null;
  }

  void writeResumeState(File file, String identity, {String etag = '"e1"'}) {
    File('${file.path}.resume').writeAsStringSync('$identity\n$etag');
  }

  void cleanupTalmudTemp(File file) {
    if (file.existsSync()) file.deleteSync();
    for (final suffix in const ['.meta', '.resume']) {
      final sidecar = File('${file.path}$suffix');
      if (sidecar.existsSync()) sidecar.deleteSync();
    }
  }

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
      createTalmudDir(markerTag: tag);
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
        clientFactory: releaseClient,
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
        talmudDirsProvider: () => [talmudDir()],
        invalidateExternalBooksCache: () {},
        invalidateLibraryCaches: () {},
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

  group('תלמוד בבלי', () {
    test('תיקייה חסרה → מחלץ ל-staging ומתקין עם סימון גרסה', () async {
      final extractions = <({String archive, String outputDir})>[];
      final statuses = <({String message, CompanionAssetPhase phase})>[];
      final progress = <int>[];
      var libraryInvalidated = 0;
      final changed =
          await service(
            extractions: extractions,
            invalidateLibrary: () => libraryInvalidated++,
          ).verifyAndUpdate(
            onStatus: (message, phase) =>
                statuses.add((message: message, phase: phase)),
            onDownloadProgress: (done, total) => progress.add(done),
          );

      expect(extractions, hasLength(1));
      expect(p.dirname(extractions.single.outputDir), tmp.path);
      expect(Directory(extractions.single.outputDir).existsSync(), isFalse);
      expect(readMarker(), tag);
      expect(
        changed,
        isTrue,
        reason: 'התקנת תלמוד משנה את הספרייה — נדרש ריענון',
      );
      expect(
        libraryInvalidated,
        1,
        reason: 'בלי ניקוי ה-cache הריענון לא יגלה את התיקייה החדשה',
      );
      // מד בזמן החילוץ (שלב ה-zst), ומעבר לספינר בשלב פריסת ה-tar.
      expect(
        statuses,
        contains((
          message: 'מחלץ את התלמוד הבבלי',
          phase: CompanionAssetPhase.extracting,
        )),
      );
      expect(
        statuses,
        contains((
          message: 'פורס את קבצי התלמוד',
          phase: CompanionAssetPhase.extracting,
        )),
      );
      expect(progress, contains(5000));
    });

    test('תיקייה קיימת ללא סימון → מוריד ומחתים את התג', () async {
      createTalmudDir();
      final requested = <Uri>[];
      final extractions = <({String archive, String outputDir})>[];
      final changed = await service(
        client: releaseClient(requested: requested),
        extractions: extractions,
      ).verifyAndUpdate();

      expect(readMarker(), tag);
      expect(extractions, hasLength(1));
      expect(requested.map((u) => u.toString()), contains(assetUrl));
      expect(changed, isTrue);
    });

    test('סימון גרסה ללא PDF → מוריד ומתקין מחדש (#5974)', () async {
      final dir = await Directory(talmudDir()).create(recursive: true);
      await File(
        p.join(dir.path, CompanionAssetsService.talmudVersionFileName),
      ).writeAsString(tag);
      final requested = <Uri>[];
      final extractions = <({String archive, String outputDir})>[];

      final changed = await service(
        client: releaseClient(requested: requested),
        extractions: extractions,
        extractor:
            (
              archive,
              outputDir,
              onProgress, {
              required maxOutputBytes,
              isCancelled,
            }) async {
              extractions.add((archive: archive, outputDir: outputDir));
              final extracted = await Directory(
                p.join(
                  outputDir,
                  DatabaseConstants.talmudBavliFolderName,
                ),
              ).create(recursive: true);
              await File(
                p.join(extracted.path, 'ברכות.pdf'),
              ).writeAsString('pdf');
            },
      ).verifyAndUpdate();

      expect(changed, isTrue);
      expect(extractions, hasLength(1));
      expect(requested.map((u) => u.toString()), contains(assetUrl));
      expect(File(p.join(talmudDir(), 'ברכות.pdf')).readAsStringSync(), 'pdf');
      expect(readMarker(), tag);
    });

    test('PDF אמיתי בסיומת אותיות גדולות מונע הורדה מיותרת', () async {
      final dir = await Directory(talmudDir()).create(recursive: true);
      await File(p.join(dir.path, 'ברכות.PDF')).writeAsString('pdf');
      await File(
        p.join(dir.path, CompanionAssetsService.talmudVersionFileName),
      ).writeAsString(tag);
      final requested = <Uri>[];
      final extractions = <({String archive, String outputDir})>[];

      final changed = await service(
        client: releaseClient(requested: requested),
        extractions: extractions,
      ).verifyAndUpdate();

      expect(changed, isFalse);
      expect(extractions, isEmpty);
      expect(requested.map((u) => u.toString()), isNot(contains(assetUrl)));
    });

    test('נתיב ראשי ללא PDF אינו מסתיר התקנה תקינה בנתיב החלופי', () async {
      final primary = p.join(tmp.path, 'primary');
      final fallback = p.join(tmp.path, 'fallback');
      await Directory(primary).create();
      await Directory(fallback).create();
      await File(
        p.join(primary, CompanionAssetsService.talmudVersionFileName),
      ).writeAsString('v1.0.0');
      await File(p.join(primary, 'notes.txt')).writeAsString('not a pdf');
      await File(p.join(fallback, 'ברכות.pdf')).writeAsString('pdf');
      await File(
        p.join(fallback, CompanionAssetsService.talmudVersionFileName),
      ).writeAsString(tag);
      final requested = <Uri>[];
      final extractions = <({String archive, String outputDir})>[];

      final changed = await service(
        client: releaseClient(requested: requested),
        talmudDirs: [primary, fallback],
        extractions: extractions,
      ).verifyAndUpdate();

      expect(changed, isFalse);
      expect(extractions, isEmpty);
      expect(requested.map((u) => u.toString()), isNot(contains(assetUrl)));
      expect(
        File(
          p.join(primary, CompanionAssetsService.talmudVersionFileName),
        ).readAsStringSync(),
        'v1.0.0',
      );
      expect(File(p.join(fallback, 'ברכות.pdf')).readAsStringSync(), 'pdf');
    });

    test('סימון תואם לתג → לא מוריד ולא נוגע', () async {
      createTalmudDir(markerTag: tag);
      final extractions = <({String archive, String outputDir})>[];
      await service(extractions: extractions).verifyAndUpdate();
      expect(extractions, isEmpty);
    });

    test('סימון ישן → מוריד ומעדכן את הסימון', () async {
      createTalmudDir(markerTag: 'v1.0.0');
      final extractions = <({String archive, String outputDir})>[];
      await service(extractions: extractions).verifyAndUpdate();

      expect(extractions, hasLength(1));
      expect(readMarker(), tag);
    });

    test('חילוץ שנכשל משמר את ההתקנה הישנה ומאפשר ניסיון נוסף', () async {
      createTalmudDir(markerTag: 'v1.0.0');
      await service(failExtraction: true).verifyAndUpdate();
      expect(readMarker(), 'v1.0.0');
      expect(File(p.join(talmudDir(), 'ברכות.pdf')).readAsStringSync(), 'pdf');

      final extractions = <({String archive, String outputDir})>[];
      await service(extractions: extractions).verifyAndUpdate();
      expect(extractions, hasLength(1));
      expect(readMarker(), tag);
    });

    test(
      'כשל בחילוץ (קובץ שלם-אך-פגום) מוחק את ה-temp, וההרצה הבאה מורידה מחדש',
      () async {
        final talmudTemp = File(
          p.join(
            Directory.systemTemp.path,
            'otzaria_${DatabaseConstants.talmudBavliArchiveFileName}',
          ),
        );
        cleanupTalmudTemp(talmudTemp);
        addTearDown(() => cleanupTalmudTemp(talmudTemp));

        final assetRanges = <String?>[];
        final client = MockClient((request) async {
          if (request.url.path.contains('releases/latest')) {
            return http.Response(
              jsonEncode({
                'tag_name': tag,
                'assets': [
                  {
                    'name': DatabaseConstants.talmudBavliArchiveFileName,
                    'browser_download_url': assetUrl,
                  },
                ],
              }),
              200,
            );
          }
          if (request.url.toString() == assetUrl) {
            assetRanges.add(request.headers['range']);
            return http.Response.bytes(List.filled(100, 5), 200);
          }
          return http.Response('not found', 404);
        });

        // הרצה 1: ההורדה מצליחה אך החילוץ נכשל — ה-temp השלם-אך-פגום חייב להימחק,
        // אחרת ההרצה הבאה תזהה 416 (קובץ שלם) ותיתקע בלולאה בלי להוריד מחדש.
        await service(client: client, failExtraction: true).verifyAndUpdate();
        expect(
          talmudTemp.existsSync(),
          isFalse,
          reason: 'כשל בחילוץ חייב למחוק את ה-temp כדי לכפות הורדה מחדש',
        );

        // הרצה 2: הורדה טרייה מלאה (בלי Range), החילוץ מצליח וה-temp נמחק.
        final extractions = <({String archive, String outputDir})>[];
        await service(
          client: client,
          extractions: extractions,
        ).verifyAndUpdate();
        expect(assetRanges, [
          null,
          null,
        ], reason: 'שתי ההרצות מורידות מ-0 — אין Range על קובץ שנמחק');
        expect(extractions, hasLength(1));
        expect(
          talmudTemp.existsSync(),
          isFalse,
          reason: 'אחרי חילוץ מוצלח הקובץ הזמני נמחק',
        );
      },
    );

    test('FileSystemException בשלב החילוץ משאיר את ה-temp — '
        'בלי הורדת גוף מלאה חוזרת', () async {
      createTalmudDir(markerTag: 'v1.0.0');
      final talmudTemp = File(
        p.join(
          Directory.systemTemp.path,
          'otzaria_${DatabaseConstants.talmudBavliArchiveFileName}',
        ),
      );
      cleanupTalmudTemp(talmudTemp);
      addTearDown(() => cleanupTalmudTemp(talmudTemp));

      final ranges = <String?>[];
      final client = MockClient((request) async {
        if (request.url.path.contains('releases/latest')) {
          return http.Response(
            jsonEncode({
              'tag_name': tag,
              'assets': [
                {
                  'name': DatabaseConstants.talmudBavliArchiveFileName,
                  'browser_download_url': assetUrl,
                  'size': 100,
                  'id': 1,
                  'updated_at': 't1',
                },
              ],
            }),
            200,
          );
        }
        if (request.url.toString() == assetUrl) {
          ranges.add(request.headers['range']);
          if (request.headers['range'] != null) {
            return http.Response(
              '',
              416,
              headers: const {'content-range': 'bytes */100'},
            );
          }
          return http.Response.bytes(
            List.filled(100, 5),
            200,
            headers: const {'etag': '"e1"'},
          );
        }
        return http.Response('not found', 404);
      });

      // הרצה 1: ההורדה מצליחה אך המחלץ זורק FileSystemException (מדמה קובץ
      // יעד נעול) — הארכיון הזמני נשמר כדי שההרצה הבאה לא תוריד שוב ~440MB.
      await service(
        client: client,
        extractionError: const FileSystemException('קובץ נעול'),
      ).verifyAndUpdate();
      expect(readMarker(), 'v1.0.0');
      expect(
        talmudTemp.existsSync(),
        isTrue,
        reason: 'כשל נעילה אינו ארכיון פגום — אין למחוק את ההורדה',
      );

      // הרצה 2: הנעילה שוחררה — החילוץ מצליח מהשריד, בלי הורדת גוף נוספת.
      final extractions = <({String archive, String outputDir})>[];
      await service(client: client, extractions: extractions).verifyAndUpdate();
      expect(extractions, hasLength(1));
      expect(readMarker(), tag);
      expect(
        ranges.where((r) => r == null),
        hasLength(1),
        reason: 'הגוף המלא הורד פעם אחת בלבד — ההרצה השנייה השתמשה בשריד',
      );
      expect(
        talmudTemp.existsSync(),
        isFalse,
        reason: 'אחרי חילוץ מוצלח הקובץ הזמני נמחק',
      );
    });

    test(
      'קובץ יעד נעול בזמן החלפת התיקייה משאיר את ההתקנה ואת ה-temp',
      skip: Platform.isWindows ? null : 'נעילת קבצים חוסמת מחיקה רק ב-Windows',
      () async {
        final talmudTemp = File(
          p.join(
            Directory.systemTemp.path,
            'otzaria_${DatabaseConstants.talmudBavliArchiveFileName}',
          ),
        );
        cleanupTalmudTemp(talmudTemp);
        addTearDown(() => cleanupTalmudTemp(talmudTemp));

        // handle פתוח על קובץ קיים — Windows אינו מאפשר להחליף את תיקייתו.
        createTalmudDir(markerTag: 'v1.0.0');
        final lock = File(p.join(talmudDir(), 'ברכות.pdf')).openSync();
        var locked = true;
        addTearDown(() {
          if (locked) lock.closeSync();
        });

        await service().verifyAndUpdate();
        expect(readMarker(), 'v1.0.0');
        expect(
          talmudTemp.existsSync(),
          isTrue,
          reason: 'הנעילה נכשלה אחרי ההורדה — הארכיון חייב להישמר ל-resume',
        );

        lock.closeSync();
        locked = false;
        final extractions = <({String archive, String outputDir})>[];
        await service(extractions: extractions).verifyAndUpdate();
        expect(extractions, hasLength(1));
        expect(readMarker(), tag);
      },
    );

    test(
      'temp חלקי + 206 בלי Content-Range → בקשה שנייה בלי Range, קובץ תקין מ-0',
      () async {
        final talmudTemp = File(
          p.join(
            Directory.systemTemp.path,
            'otzaria_${DatabaseConstants.talmudBavliArchiveFileName}',
          ),
        );
        // שריד חלקי של 50 בייטים + sidecar תואם לזהות (תג+גודל=0 כי אין size
        // ב-JSON), כדי שקישור-הגרסה לא ימחק את השריד וה-resume ימשיך.
        talmudTemp.writeAsBytesSync(List.filled(50, 9));
        writeResumeState(talmudTemp, '$tag|0||');
        addTearDown(() => cleanupTalmudTemp(talmudTemp));

        final ranges = <String?>[];
        final ifRanges = <String?>[];
        final client = MockClient((request) async {
          if (request.url.path.contains('releases/latest')) {
            return http.Response(
              jsonEncode({
                'tag_name': tag,
                'assets': [
                  {
                    'name': DatabaseConstants.talmudBavliArchiveFileName,
                    'browser_download_url': assetUrl,
                  },
                ],
              }),
              200,
            );
          }
          if (request.url.toString() == assetUrl) {
            ranges.add(request.headers['range']);
            ifRanges.add(request.headers['if-range']);
            if (request.headers['range'] != null) {
              // 206 ללא Content-Range — offset הגוף לא מאומת; יש לנקז ולהוריד מ-0.
              return http.Response.bytes(List.filled(50, 5), 206);
            }
            return http.Response.bytes(List.filled(100, 7), 200);
          }
          return http.Response('not found', 404);
        });

        List<int>? archiveBytes;
        final svc = CompanionAssetsService(
          clientFactory: () => client,
          catalogRepository: () => _FakeCatalogRepository(exists: true),
          dictionaryFactory: () => _FakeDictionaryDownloader(),
          biographiesFactory: _FakeBiographiesDownloader.new,
          extractTarArchive:
              (
                archive,
                outputDir,
                onProgress, {
                required maxOutputBytes,
                isCancelled,
              }) async {
                archiveBytes = File(archive).readAsBytesSync();
                await createValidExtractedTalmud(outputDir);
              },
          talmudDirsProvider: () => [
            p.join(tmp.path, DatabaseConstants.talmudBavliFolderName),
          ],
          invalidateExternalBooksCache: () {},
          invalidateLibraryCaches: () {},
        );
        await svc.verifyAndUpdate();

        expect(ranges, [
          'bytes=50-',
          null,
        ], reason: 'ניסיון resume ואז בקשה שנייה בלי Range');
        expect(ifRanges, ['"e1"', null]);
        expect(archiveBytes, hasLength(100));
        expect(
          archiveBytes!.every((b) => b == 7),
          isTrue,
          reason: 'הקובץ נכתב מ-0 מהגוף השלם, בלי צירוף לשריד הישן',
        );
      },
    );

    test(
      'temp שלם מגרסה ישנה + תג חדש → לא מחלץ ישן; מוריד מחדש ומחתים תג חדש',
      () async {
        createTalmudDir(markerTag: 'v1.0.0');
        final talmudTemp = File(
          p.join(
            Directory.systemTemp.path,
            'otzaria_${DatabaseConstants.talmudBavliArchiveFileName}',
          ),
        );
        // שריד שלם מגרסה קודמת + sidecar עם זהות ישנה — חייב להימחק כדי שלא
        // יזוהה כשלם (416) ויוחתם בתג החדש בלי להוריד את התוכן העדכני.
        talmudTemp.writeAsBytesSync(List.filled(100, 9));
        writeResumeState(talmudTemp, 'v1.0.0|3');
        addTearDown(() => cleanupTalmudTemp(talmudTemp));

        final ranges = <String?>[];
        final client = MockClient((request) async {
          if (request.url.path.contains('releases/latest')) {
            return http.Response(
              jsonEncode({
                'tag_name': tag,
                'assets': [
                  {
                    'name': DatabaseConstants.talmudBavliArchiveFileName,
                    'browser_download_url': assetUrl,
                    'size': 3,
                  },
                ],
              }),
              200,
            );
          }
          if (request.url.toString() == assetUrl) {
            ranges.add(request.headers['range']);
            // התנהגות שרת לקובץ-שלם: Range → 416. הקוד הישן היה מדלג ומחלץ ישן.
            if (request.headers['range'] != null) {
              return http.Response('', 416);
            }
            return http.Response.bytes(List.filled(3, 5), 200);
          }
          return http.Response('not found', 404);
        });

        List<int>? archiveBytes;
        final svc = CompanionAssetsService(
          clientFactory: () => client,
          catalogRepository: () => _FakeCatalogRepository(exists: true),
          dictionaryFactory: () => _FakeDictionaryDownloader(),
          biographiesFactory: _FakeBiographiesDownloader.new,
          extractTarArchive:
              (
                archive,
                outputDir,
                onProgress, {
                required maxOutputBytes,
                isCancelled,
              }) async {
                archiveBytes = File(archive).readAsBytesSync();
                await createValidExtractedTalmud(outputDir);
              },
          talmudDirsProvider: () => [
            p.join(tmp.path, DatabaseConstants.talmudBavliFolderName),
          ],
          invalidateExternalBooksCache: () {},
          invalidateLibraryCaches: () {},
        );
        await svc.verifyAndUpdate();

        expect(
          ranges,
          [null],
          reason: 'זהות שונה → השריד נמחק, בקשה טרייה בלי Range (לא 416/דילוג)',
        );
        expect(archiveBytes, [
          5,
          5,
          5,
        ], reason: 'חולץ התוכן החדש, לא שריד הגרסה הישנה');
        expect(readMarker(), tag);
      },
    );

    test(
      '206 מ-offset לא צפוי → בקשה שנייה בלי Range, קובץ תקין מ-0',
      () async {
        final talmudTemp = File(
          p.join(
            Directory.systemTemp.path,
            'otzaria_${DatabaseConstants.talmudBavliArchiveFileName}',
          ),
        );
        // שריד חלקי 50 בייט + sidecar תואם → resume מנוסה, אך השרת מחזיר 206
        // מ-offset 30 (לא 50 ולא 0) — append היה פוגם, ולכן נדרשת הורדה מ-0.
        talmudTemp.writeAsBytesSync(List.filled(50, 9));
        writeResumeState(talmudTemp, '$tag|0||');
        addTearDown(() => cleanupTalmudTemp(talmudTemp));

        final ranges = <String?>[];
        final client = MockClient((request) async {
          if (request.url.path.contains('releases/latest')) {
            return http.Response(
              jsonEncode({
                'tag_name': tag,
                'assets': [
                  {
                    'name': DatabaseConstants.talmudBavliArchiveFileName,
                    'browser_download_url': assetUrl,
                  },
                ],
              }),
              200,
            );
          }
          if (request.url.toString() == assetUrl) {
            ranges.add(request.headers['range']);
            if (request.headers['range'] != null) {
              return http.Response.bytes(
                List.filled(70, 1),
                206,
                headers: const {'content-range': 'bytes 30-99/100'},
              );
            }
            return http.Response.bytes(List.filled(100, 7), 200);
          }
          return http.Response('not found', 404);
        });

        List<int>? archiveBytes;
        final svc = CompanionAssetsService(
          clientFactory: () => client,
          catalogRepository: () => _FakeCatalogRepository(exists: true),
          dictionaryFactory: () => _FakeDictionaryDownloader(),
          biographiesFactory: _FakeBiographiesDownloader.new,
          extractTarArchive:
              (
                archive,
                outputDir,
                onProgress, {
                required maxOutputBytes,
                isCancelled,
              }) async {
                archiveBytes = File(archive).readAsBytesSync();
                await createValidExtractedTalmud(outputDir);
              },
          talmudDirsProvider: () => [
            p.join(tmp.path, DatabaseConstants.talmudBavliFolderName),
          ],
          invalidateExternalBooksCache: () {},
          invalidateLibraryCaches: () {},
        );
        await svc.verifyAndUpdate();

        expect(ranges, [
          'bytes=50-',
          null,
        ], reason: 'ניסיון resume ואז בקשה שנייה בלי Range');
        expect(archiveBytes, hasLength(100));
        expect(
          archiveBytes!.every((b) => b == 7),
          isTrue,
          reason: 'הקובץ נכתב מ-0 מהגוף השלם, בלי צירוף לשריד הישן',
        );
      },
    );

    test('416 שסותר את אורך החלקי גורם להורדה מלאה מחדש', () async {
      createTalmudDir(markerTag: 'v1.0.0');
      final talmudTemp = File(
        p.join(
          Directory.systemTemp.path,
          'otzaria_${DatabaseConstants.talmudBavliArchiveFileName}',
        ),
      );
      cleanupTalmudTemp(talmudTemp);
      talmudTemp.writeAsBytesSync(List.filled(5, 9));
      writeResumeState(talmudTemp, '$tag|10|1|t1');
      addTearDown(() => cleanupTalmudTemp(talmudTemp));

      final ranges = <String?>[];
      final client = MockClient((request) async {
        if (request.url.path.contains('releases/latest')) {
          return http.Response(
            jsonEncode({
              'tag_name': tag,
              'assets': [
                {
                  'name': DatabaseConstants.talmudBavliArchiveFileName,
                  'browser_download_url': assetUrl,
                  'size': 10,
                  'id': 1,
                  'updated_at': 't1',
                },
              ],
            }),
            200,
          );
        }
        if (request.url.toString() == assetUrl) {
          ranges.add(request.headers['range']);
          if (request.headers['range'] != null) {
            return http.Response(
              '',
              416,
              headers: const {'content-range': 'bytes */10'},
            );
          }
          return http.Response.bytes(
            List.filled(10, 5),
            200,
            headers: const {'etag': '"e1"'},
          );
        }
        return http.Response('not found', 404);
      });

      List<int>? archiveBytes;
      final svc = CompanionAssetsService(
        clientFactory: () => client,
        catalogRepository: () => _FakeCatalogRepository(exists: true),
        dictionaryFactory: () => _FakeDictionaryDownloader(),
        biographiesFactory: _FakeBiographiesDownloader.new,
        extractTarArchive:
            (
              archive,
              outputDir,
              onProgress, {
              required maxOutputBytes,
              isCancelled,
            }) async {
              archiveBytes = File(archive).readAsBytesSync();
              await createValidExtractedTalmud(outputDir);
            },
        talmudDirsProvider: () => [
          p.join(tmp.path, DatabaseConstants.talmudBavliFolderName),
        ],
        invalidateExternalBooksCache: () {},
        invalidateLibraryCaches: () {},
      );
      await svc.verifyAndUpdate();

      expect(ranges, ['bytes=5-', null]);
      expect(archiveBytes, hasLength(10));
      expect(readMarker(), tag);
    });

    test(
      'אותו תג+גודל אך asset id שונה (העלאה-מחדש) → מוחק את ה-temp ומוריד מחדש',
      () async {
        final talmudTemp = File(
          p.join(
            Directory.systemTemp.path,
            'otzaria_${DatabaseConstants.talmudBavliArchiveFileName}',
          ),
        );
        // שריד שלם התואם תג+גודל, אך sidecar עם id ישן — העלאה-מחדש תחת אותו תג
        // וגודל שינתה את ה-id, ולכן יש למחוק את השריד ולהוריד את התוכן העדכני.
        talmudTemp.writeAsBytesSync(List.filled(3, 9));
        writeResumeState(talmudTemp, '$tag|3|111|old-ts');
        addTearDown(() => cleanupTalmudTemp(talmudTemp));

        final ranges = <String?>[];
        final client = MockClient((request) async {
          if (request.url.path.contains('releases/latest')) {
            return http.Response(
              jsonEncode({
                'tag_name': tag,
                'assets': [
                  {
                    'name': DatabaseConstants.talmudBavliArchiveFileName,
                    'browser_download_url': assetUrl,
                    'size': 3,
                    'id': 222,
                    'updated_at': 'new-ts',
                  },
                ],
              }),
              200,
            );
          }
          if (request.url.toString() == assetUrl) {
            ranges.add(request.headers['range']);
            // שריד שלם יחזיר 416 ב-Range — אם הזהות לא נבדקה יחולץ תוכן ישן.
            if (request.headers['range'] != null) {
              return http.Response('', 416);
            }
            return http.Response.bytes(List.filled(3, 5), 200);
          }
          return http.Response('not found', 404);
        });

        List<int>? archiveBytes;
        final svc = CompanionAssetsService(
          clientFactory: () => client,
          catalogRepository: () => _FakeCatalogRepository(exists: true),
          dictionaryFactory: () => _FakeDictionaryDownloader(),
          biographiesFactory: _FakeBiographiesDownloader.new,
          extractTarArchive:
              (
                archive,
                outputDir,
                onProgress, {
                required maxOutputBytes,
                isCancelled,
              }) async {
                archiveBytes = File(archive).readAsBytesSync();
                await createValidExtractedTalmud(outputDir);
              },
          talmudDirsProvider: () => [
            p.join(tmp.path, DatabaseConstants.talmudBavliFolderName),
          ],
          invalidateExternalBooksCache: () {},
          invalidateLibraryCaches: () {},
        );
        await svc.verifyAndUpdate();

        expect(ranges, [
          null,
        ], reason: 'id שונה → השריד נמחק, בקשה טרייה בלי Range (לא 416/דילוג)');
        expect(archiveBytes, [
          5,
          5,
          5,
        ], reason: 'חולץ התוכן החדש שהועלה-מחדש, לא שריד הזהות הישנה');
      },
    );

    test(
      'עדכון משמר תיקיות משנה קיימות בלי לשמר קבצים ישירים שהוסרו',
      () async {
        createTalmudDir(markerTag: 'v1.0.0');
        final userFile = File(p.join(talmudDir(), 'תוספות', 'הערות.pdf'));
        await userFile.parent.create();
        await userFile.writeAsString('user content');

        await service().verifyAndUpdate();

        expect(userFile.readAsStringSync(), 'user content');
        expect(File(p.join(talmudDir(), 'ברכות.pdf')).existsSync(), isFalse);
        expect(readMarker(), tag);
      },
    );

    test('שמירת תתי־תיקיות מוגבלת יחד עם תוכן הארכיון החדש', () async {
      createTalmudDir(markerTag: 'v1.0.0');
      final userFile = File(p.join(talmudDir(), 'תוספות', 'notes.pdf'));
      await userFile.parent.create();
      await userFile.writeAsString('123456');
      String? stagedPath;
      final archive = File(
        p.join(
          Directory.systemTemp.path,
          'otzaria_${DatabaseConstants.talmudBavliArchiveFileName}',
        ),
      );
      cleanupTalmudTemp(archive);
      addTearDown(() => cleanupTalmudTemp(archive));
      final changed = await service(
        maxExtractedBytes: 7,
        extractor: (_, stage, _, {required maxOutputBytes, isCancelled}) async {
          stagedPath = stage;
          final next = Directory(
            p.join(stage, DatabaseConstants.talmudBavliFolderName),
          );
          await next.create();
          await File(p.join(next.path, 'new.pdf')).writeAsString('12');
        },
      ).verifyAndUpdate();

      expect(changed, isFalse);
      expect(readMarker(), 'v1.0.0');
      expect(await userFile.readAsString(), '123456');
      expect(File(p.join(talmudDir(), 'ברכות.pdf')).existsSync(), isTrue);
      expect(Directory(stagedPath!).existsSync(), isFalse);
      expect(archive.existsSync(), isTrue);
    });

    test('ביטול במהלך העתקת תת־תיקייה משמר מקור ומוחק staging', () async {
      createTalmudDir(markerTag: 'v1.0.0');
      final userFile = File(p.join(talmudDir(), 'תוספות', 'notes.pdf'));
      await userFile.parent.create();
      await userFile.writeAsBytes(List<int>.filled(256 << 10, 7));
      var cancelled = false;
      var copied = 0;
      String? stagedPath;
      final archive = File(
        p.join(
          Directory.systemTemp.path,
          'otzaria_${DatabaseConstants.talmudBavliArchiveFileName}',
        ),
      );
      cleanupTalmudTemp(archive);
      addTearDown(() => cleanupTalmudTemp(archive));
      final changed =
          await service(
            extractor:
                (_, stage, _, {required maxOutputBytes, isCancelled}) async {
                  stagedPath = stage;
                  await createValidExtractedTalmud(stage);
                },
          ).verifyAndUpdate(
            isCancelled: () => cancelled,
            onDownloadProgress: (received, total) {
              if (total == null && received > 0) {
                copied = received;
                cancelled = true;
              }
            },
          );

      expect(cancelled, isTrue);
      expect(copied, greaterThan(0));
      expect(copied, lessThan(256 << 10));
      expect(changed, isFalse);
      expect(readMarker(), 'v1.0.0');
      expect(await userFile.length(), 256 << 10);
      expect((await userFile.readAsBytes()).every((b) => b == 7), isTrue);
      expect(Directory(stagedPath!).existsSync(), isFalse);
      expect(archive.existsSync(), isTrue);
    });

    for (final cancelDuringExtraction in [true, false]) {
      test(
        'ביטול ${cancelDuringExtraction ? 'בחילוץ' : 'לפני commit'} משמר את התוכן והסימון הישנים',
        () async {
          createTalmudDir(markerTag: 'v1.0.0');
          var cancelled = false;
          String? stagePath;
          final archive = File(
            p.join(
              Directory.systemTemp.path,
              'otzaria_${DatabaseConstants.talmudBavliArchiveFileName}',
            ),
          );
          cleanupTalmudTemp(archive);
          addTearDown(() => cleanupTalmudTemp(archive));
          final changed =
              await service(
                extractor:
                    (
                      source,
                      stage,
                      progress, {
                      required maxOutputBytes,
                      isCancelled,
                    }) async {
                      expect(maxOutputBytes, kDefaultMaxExtractedBytes);
                      expect(isCancelled?.call(), isFalse);
                      stagePath = stage;
                      final output = Directory(
                        p.join(stage, DatabaseConstants.talmudBavliFolderName),
                      );
                      await output.create(recursive: true);
                      await File(
                        p.join(output.path, 'new.pdf'),
                      ).writeAsString('new');
                      if (cancelDuringExtraction) cancelled = true;
                    },
              ).verifyAndUpdate(
                isCancelled: () => cancelled,
                onStatus: (message, phase) {
                  if (!cancelDuringExtraction &&
                      phase == CompanionAssetPhase.applying &&
                      message == 'מתקין את התלמוד הבבלי') {
                    cancelled = true;
                  }
                },
              );

          expect(cancelled, isTrue);
          expect(changed, isFalse);
          expect(readMarker(), 'v1.0.0');
          expect(
            File(p.join(talmudDir(), 'ברכות.pdf')).readAsStringSync(),
            'pdf',
          );
          expect(File(p.join(talmudDir(), 'new.pdf')).existsSync(), isFalse);
          expect(stagePath, isNotNull);
          expect(Directory(stagePath!).existsSync(), isFalse);
          expect(archive.existsSync(), isTrue);
        },
      );
    }

    test('חריגה ממגבלת הפלט משאירה התקנה ישנה שלמה', () async {
      createTalmudDir(markerTag: 'v1.0.0');
      final archive = File(
        p.join(
          Directory.systemTemp.path,
          'otzaria_${DatabaseConstants.talmudBavliArchiveFileName}',
        ),
      );
      cleanupTalmudTemp(archive);
      addTearDown(() => cleanupTalmudTemp(archive));
      var checked = false;
      final changed = await service(
        maxExtractedBytes: 123,
        extractor: (_, _, _, {required maxOutputBytes, isCancelled}) async {
          checked = true;
          expect(maxOutputBytes, 123);
          throw ZstdOutputLimitExceeded(maxOutputBytes);
        },
      ).verifyAndUpdate();

      expect(checked, isTrue);
      expect(changed, isFalse);
      expect(readMarker(), 'v1.0.0');
      expect(File(p.join(talmudDir(), 'ברכות.pdf')).readAsStringSync(), 'pdf');
    });

    test('תיקייה מגיבוי swap משוחזרת לפני ניסיון רשת שנכשל', () async {
      createTalmudDir(markerTag: 'v1.0.0');
      await Directory(talmudDir()).rename('${talmudDir()}.update-old');

      await service(
        client: MockClient((_) async => http.Response('unavailable', 404)),
      ).verifyAndUpdate();

      expect(readMarker(), 'v1.0.0');
      expect(File(p.join(talmudDir(), 'ברכות.pdf')).readAsStringSync(), 'pdf');
    });

    test('גיבוי PDF מתנגש דוחה את החלפת התלמוד בעדכון נלווים', () async {
      createTalmudDir(markerTag: 'v1.0.0');
      final backup = Directory(p.join('${talmudDir()}.replaced', 'ברכות.pdf'));
      await backup.create(recursive: true);
      final personal = File(p.join(backup.path, 'הערות.pdf'));
      await personal.writeAsString('personal backup');
      final extractions = <({String archive, String outputDir})>[];

      await service(extractions: extractions).verifyAndUpdate();

      expect(extractions, isEmpty);
      expect(readMarker(), 'v1.0.0');
      expect(File(p.join(talmudDir(), 'ברכות.pdf')).readAsStringSync(), 'pdf');
      expect(await personal.readAsString(), 'personal backup');
    });

    test('עדכון מנקה קובץ ישן שהוסר ב-release החדש', () async {
      createTalmudDir(markerTag: 'v1.0.0');
      final stale = File(p.join(talmudDir(), 'מסכת_שהוסרה.pdf'))
        ..writeAsStringSync('old');

      await service().verifyAndUpdate();

      expect(
        stale.existsSync(),
        isFalse,
        reason: 'קבצים ישנים לא אמורים לשרוד עדכון',
      );
      expect(readMarker(), tag);
    });

    test('בדיקת התיקייה וניקוי הקבצים הישנים לא משתמשים ב-IO סינכרוני '
        '(#3654)', () async {
      createTalmudDir(markerTag: 'v1.0.0');
      final stale = File(p.join(talmudDir(), 'מסכת_שהוסרה.pdf'))
        ..writeAsStringSync('old');
      final syncCalls = <String>[];

      await IOOverrides.runZoned(
        () => service().verifyAndUpdate(),
        createDirectory: (path) {
          final real = Zone.root.run(() => Directory(path));
          return p.equals(path, talmudDir())
              ? _AsyncOnlyDirectory(real, syncCalls)
              : real;
        },
      );

      expect(
        syncCalls,
        isEmpty,
        reason: 'IO סינכרוני על תיקיית התלמוד חוסם את ה-UI',
      );
      expect(stale.existsSync(), isFalse);
      expect(
        File(p.join(talmudDir(), 'ברכות.pdf')).existsSync(),
        isFalse,
        reason: 'קבצים שהוסרו אינם שורדים התקנה מוצלחת',
      );
      expect(readMarker(), tag);
    });

    test(
      'הנכס חסר ב-release האחרון → נלקח מה-release הקודם שמכיל אותו',
      () async {
        final requested = <Uri>[];
        final client = MockClient((request) async {
          requested.add(request.url);
          // release אחרון בסגנון fordb — בלי נכס תלמוד.
          if (request.url.path.endsWith('/releases/latest')) {
            return http.Response(
              jsonEncode({
                'tag_name': 'fordb-latest',
                'assets': [
                  {
                    'name': 'fordb_latest.zip',
                    'browser_download_url': 'https://x/fordb_latest.zip',
                  },
                ],
              }),
              200,
            );
          }
          if (request.url.path.endsWith('/releases')) {
            return http.Response(
              jsonEncode([
                {
                  'tag_name': 'fordb-latest',
                  'prerelease': false,
                  'assets': [
                    {
                      'name': 'fordb_latest.zip',
                      'browser_download_url': 'https://x/fordb_latest.zip',
                    },
                  ],
                },
                {
                  'tag_name': tag,
                  'prerelease': false,
                  'assets': [
                    {
                      'name': DatabaseConstants.talmudBavliArchiveFileName,
                      'browser_download_url': assetUrl,
                    },
                  ],
                },
              ]),
              200,
            );
          }
          if (request.url.toString() == assetUrl) {
            return http.Response.bytes([1, 2, 3], 200);
          }
          return http.Response('not found', 404);
        });

        final extractions = <({String archive, String outputDir})>[];
        await service(
          client: client,
          extractions: extractions,
        ).verifyAndUpdate();

        expect(extractions, hasLength(1));
        expect(readMarker(), tag);
        expect(
          requested.any((u) => u.path.endsWith('/releases')),
          isTrue,
          reason: 'הנכס חסר ב-latest — נדרשת סריקת רשימת ה-releases',
        );
      },
    );

    test('הנכס נמצא רק בעמוד השני של רשימת ה-releases', () async {
      Map<String, dynamic> fordbRelease(String tagName) => {
        'tag_name': tagName,
        'prerelease': false,
        'assets': [
          {
            'name': 'fordb_latest.zip',
            'browser_download_url': 'https://x/fordb_latest.zip',
          },
        ],
      };
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/releases/latest')) {
          return http.Response(jsonEncode(fordbRelease('fordb-latest')), 200);
        }
        if (request.url.path.endsWith('/releases')) {
          if (request.url.queryParameters['page'] == '1') {
            return http.Response(
              jsonEncode([fordbRelease('fordb-1'), fordbRelease('fordb-2')]),
              200,
            );
          }
          return http.Response(
            jsonEncode([
              {
                'tag_name': tag,
                'prerelease': false,
                'assets': [
                  {
                    'name': DatabaseConstants.talmudBavliArchiveFileName,
                    'browser_download_url': assetUrl,
                  },
                ],
              },
            ]),
            200,
          );
        }
        return http.Response('not found', 404);
      });

      final release = await CompanionAssetsService.findLatestTalmudRelease(
        client,
      );
      expect(release.tag, tag);
      expect(release.assetUrl, assetUrl);
    });

    test('הנכס לא קיים באף release → TalmudAssetNotFoundException', () async {
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/releases/latest')) {
          return http.Response(
            jsonEncode({'tag_name': 'fordb-latest', 'assets': []}),
            200,
          );
        }
        if (request.url.path.endsWith('/releases')) {
          // עמוד ראשון בלי הנכס, עמוד שני ריק — הסריקה הסתיימה.
          final body = request.url.queryParameters['page'] == '1'
              ? [
                  {'tag_name': 'fordb-1', 'prerelease': false, 'assets': []},
                ]
              : <Object>[];
          return http.Response(jsonEncode(body), 200);
        }
        return http.Response('not found', 404);
      });

      await expectLater(
        CompanionAssetsService.findLatestTalmudRelease(client),
        throwsA(isA<TalmudAssetNotFoundException>()),
      );
    });

    test('כשל ב-API של התלמוד לא עוצר את הקטלוג והמילון', () async {
      final catalog = _FakeCatalogRepository(exists: true);
      final dictionary = _FakeDictionaryDownloader();
      final failing = MockClient((_) async => http.Response('boom', 500));
      await service(
        client: failing,
        catalog: catalog,
        dictionary: dictionary,
      ).verifyAndUpdate();

      expect(catalog.updateCalled, isTrue);
      expect(dictionary.ensureCalled, isTrue);
    });

    test('ביטול אחרי התלמוד מדלג על השאר', () async {
      createTalmudDir(markerTag: tag);
      final catalog = _FakeCatalogRepository(exists: true);
      await service(catalog: catalog).verifyAndUpdate(isCancelled: () => true);
      expect(catalog.updateCalled, isFalse);
    });
  });

  group('תלמוד בבלי — השוואת digest', () {
    // תגי otzaria-library מתחלפים כמעט יומית עם אותו קובץ תלמוד — הזיהוי חייב
    // להשוות תוכן (digest) ולא תג, אחרת כל release גורר הורדת ~440MB מיותרת.
    final bodyDigest = sha256.convert([1, 2, 3]).toString();
    const otherDigest =
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

    MockClient digestClient({
      required String latestDigest,
      String? installedTagDigest,
      List<Uri>? requested,
      List<String?>? assetRanges,
    }) {
      return MockClient((request) async {
        requested?.add(request.url);
        if (request.url.path.contains('/releases/tags/')) {
          if (installedTagDigest == null) {
            return http.Response('not found', 404);
          }
          return http.Response(
            jsonEncode({
              'tag_name': request.url.pathSegments.last,
              'assets': [
                {
                  'name': DatabaseConstants.talmudBavliArchiveFileName,
                  'browser_download_url': assetUrl,
                  'digest': 'sha256:$installedTagDigest',
                },
              ],
            }),
            200,
          );
        }
        if (request.url.path.contains('releases/latest')) {
          return http.Response(
            jsonEncode({
              'tag_name': tag,
              'assets': [
                {
                  'name': DatabaseConstants.talmudBavliArchiveFileName,
                  'browser_download_url': assetUrl,
                  'digest': 'sha256:$latestDigest',
                  'size': 3,
                },
              ],
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/releases')) {
          return http.Response('[]', 200);
        }
        if (request.url.toString() == assetUrl) {
          assetRanges?.add(request.headers['range']);
          return http.Response.bytes([1, 2, 3], 200);
        }
        return http.Response('not found', 404);
      });
    }

    File talmudTempFile() => File(
      p.join(
        Directory.systemTemp.path,
        'otzaria_${DatabaseConstants.talmudBavliArchiveFileName}',
      ),
    );

    test('תג התחלף אך ה-digest זהה → מחתים digest בלי להוריד', () async {
      createTalmudDir(markerTag: 'v1.0.0');
      final requested = <Uri>[];
      final extractions = <({String archive, String outputDir})>[];
      final changed = await service(
        client: digestClient(
          latestDigest: bodyDigest,
          installedTagDigest: bodyDigest,
          requested: requested,
        ),
        extractions: extractions,
      ).verifyAndUpdate();

      expect(extractions, isEmpty);
      expect(requested.map((u) => u.toString()), isNot(contains(assetUrl)));
      expect(readMarker(), bodyDigest);
      expect(changed, isFalse, reason: 'החתמת digest בלבד אינה שינוי בספרייה');
    });

    test('תג התחלף וה-digest שונה → מוריד ומחתים את ה-digest החדש', () async {
      createTalmudDir(markerTag: 'v1.0.0');
      cleanupTalmudTemp(talmudTempFile());
      talmudTempFile().writeAsBytesSync([9]);
      writeResumeState(talmudTempFile(), 'v1.0.0|3||');
      addTearDown(() => cleanupTalmudTemp(talmudTempFile()));
      final assetRanges = <String?>[];
      final extractions = <({String archive, String outputDir})>[];
      await service(
        client: digestClient(
          latestDigest: bodyDigest,
          installedTagDigest: otherDigest,
          assetRanges: assetRanges,
        ),
        extractions: extractions,
      ).verifyAndUpdate();

      expect(assetRanges, [null], reason: 'תוכן שונה אינו ממשיך שריד ישן');
      expect(extractions, hasLength(1));
      expect(readMarker(), bodyDigest);
    });

    test('סימון digest תואם → לא מוריד ולא פונה ל-API של התג', () async {
      createTalmudDir(markerTag: bodyDigest);
      final requested = <Uri>[];
      final extractions = <({String archive, String outputDir})>[];
      await service(
        client: digestClient(latestDigest: bodyDigest, requested: requested),
        extractions: extractions,
      ).verifyAndUpdate();

      expect(extractions, isEmpty);
      expect(
        requested.where((u) => u.path.contains('/releases/tags/')),
        isEmpty,
      );
      expect(readMarker(), bodyDigest);
    });

    test('התג המותקן כבר לא קיים ב-GitHub (404) → מוריד', () async {
      createTalmudDir(markerTag: 'v1.0.0');
      cleanupTalmudTemp(talmudTempFile());
      addTearDown(() => cleanupTalmudTemp(talmudTempFile()));
      final extractions = <({String archive, String outputDir})>[];
      await service(
        client: digestClient(latestDigest: bodyDigest),
        extractions: extractions,
      ).verifyAndUpdate();

      expect(extractions, hasLength(1));
      expect(readMarker(), bodyDigest);
    });

    test('release חדש עם אותו digest ממשיך את השריד מה-release הישן', () async {
      final full = [...List.filled(50, 9), ...List.filled(50, 7)];
      final digest = sha256.convert(full).toString();
      const oldUrl = 'https://x/v1.9.0/talmud_bavli_latest.tar.zst';
      Map<String, dynamic> releaseJson(
        String tagName,
        String url,
        String sha, {
        required int id,
      }) => {
        'tag_name': tagName,
        'assets': [
          {
            'name': DatabaseConstants.talmudBavliArchiveFileName,
            'browser_download_url': url,
            'digest': 'sha256:$sha',
            'size': 100,
            'id': id,
            'updated_at': 't$id',
          },
        ],
      };
      final latest = releaseJson(tag, assetUrl, digest, id: 2);
      final releases = [
        latest,
        {'tag_name': 'fordb-1', 'assets': []},
        releaseJson('v1.9.0', oldUrl, digest, id: 1),
        releaseJson('v1.8.0', 'https://x/v1.8.0/t', 'b' * 64, id: 0),
      ];

      final talmudTemp = talmudTempFile();
      talmudTemp.writeAsBytesSync(full.sublist(0, 50));
      writeResumeState(talmudTemp, 'v1.9.0|100|1|t1');
      addTearDown(() => cleanupTalmudTemp(talmudTemp));

      final downloads = <String>[];
      final client = MockClient((request) async {
        final url = request.url.toString();
        if (request.url.path.contains('releases/latest')) {
          return http.Response(jsonEncode(latest), 200);
        }
        if (request.url.path.endsWith('/releases')) {
          final page = request.url.queryParameters['page'];
          return http.Response(jsonEncode(page == '1' ? releases : []), 200);
        }
        if (url == oldUrl || url == assetUrl) {
          downloads.add(
            '$url ${request.headers['range']} ${request.headers['if-range']}',
          );
          if (url == oldUrl && request.headers['if-range'] == '"e1"') {
            return http.Response.bytes(
              full.sublist(50),
              206,
              headers: const {
                'content-range': 'bytes 50-99/100',
                'etag': '"e1"',
              },
            );
          }
          return http.Response.bytes(full, 200);
        }
        return http.Response('not found', 404);
      });

      final extractions = <({String archive, String outputDir})>[];
      await service(client: client, extractions: extractions).verifyAndUpdate();

      expect(downloads, [
        '$oldUrl bytes=50- "e1"',
      ], reason: 'ההמשך מאותה העלאה, בלי הורדה מאפס');
      expect(extractions, hasLength(1));
      expect(readMarker(), digest);
    });

    for (final segmented in [false, true]) {
      for (final failure in [
        (page: 1, kind: 'HTTP'),
        (page: 2, kind: 'HTTP'),
        (page: 1, kind: 'JSON'),
        (page: 2, kind: 'JSON'),
        (page: 3, kind: 'limit'),
      ]) {
        final failingPage = failure.page;
        test(
          'כשל ${failure.kind} בעמוד $failingPage בסריקת המקור משמר '
          '${segmented ? "טווחים מקבילים" : "שריד ומאפשר המשך בניסיון הבא"}',
          () async {
            final full = [...List.filled(50, 9), ...List.filled(50, 7)];
            final digest = sha256.convert(full).toString();
            final size = segmented
                ? PatchDownloader.defaultSegmentThresholdBytes
                : full.length;
            const oldUrl = 'https://x/v1.9.0/talmud_bavli_latest.tar.zst';
            final identity = 'v1.9.0|$size|1|t1';
            Map<String, dynamic> releaseJson(
              String releaseTag,
              String url,
              int id,
            ) => {
              'tag_name': releaseTag,
              'assets': [
                {
                  'name': DatabaseConstants.talmudBavliArchiveFileName,
                  'browser_download_url': url,
                  'digest': 'sha256:$digest',
                  'size': size,
                  'id': id,
                  'updated_at': 't$id',
                },
              ],
            };
            final latest = releaseJson(tag, assetUrl, 2);
            final oldest = releaseJson('v1.9.0', oldUrl, 1);
            final talmudTemp = talmudTempFile();
            cleanupTalmudTemp(talmudTemp);
            talmudTemp.writeAsBytesSync(full.sublist(0, 50));
            writeResumeState(talmudTemp, identity);
            final sidecars = <String, String>{
              '.resume': '$identity\n"e1"',
              '.meta': 'legacy sidecar',
              if (segmented)
                '.segments': jsonEncode({
                  'v': 1,
                  'token': identity,
                  'url': oldUrl,
                  'size': size,
                  'sha256': digest,
                  'bounds': [0, 50, size],
                  'assembled': 1,
                  'etag': '"e1"',
                }),
              if (segmented) '.seg-1': 'downloaded segment',
            };
            for (final entry in sidecars.entries) {
              File(
                '${talmudTemp.path}${entry.key}',
              ).writeAsStringSync(entry.value);
            }
            addTearDown(() {
              cleanupTalmudTemp(talmudTemp);
              for (final suffix in ['.segments', '.seg-1']) {
                final file = File('${talmudTemp.path}$suffix');
                if (file.existsSync()) file.deleteSync();
              }
            });

            var scanFails = true;
            final downloads = <String>[];
            final client = MockClient((request) async {
              final url = request.url.toString();
              if (request.url.path.contains('releases/latest')) {
                return http.Response(jsonEncode(latest), 200);
              }
              if (request.url.path.endsWith('/releases')) {
                final page = int.parse(request.url.queryParameters['page']!);
                if (scanFails && failure.kind == 'limit') {
                  return http.Response(
                    jsonEncode(
                      List.generate(
                        100,
                        (index) => releaseJson(
                          'window-$page-$index',
                          'https://x/window-$page-$index/talmud.tar.zst',
                          page * 100 + index,
                        ),
                      ),
                    ),
                    200,
                  );
                }
                if (scanFails && page == failingPage) {
                  return failure.kind == 'JSON'
                      ? http.Response('{}', 200)
                      : http.Response('temporarily unavailable', 503);
                }
                return http.Response(
                  jsonEncode(page == 1 ? [latest, oldest] : []),
                  200,
                );
              }
              if (request.url.host == 'x') {
                downloads.add(url);
                expect(request.headers['range'], 'bytes=50-');
                expect(request.headers['if-range'], '"e1"');
                return http.Response.bytes(
                  full.sublist(50),
                  206,
                  headers: const {
                    'content-range': 'bytes 50-99/100',
                    'etag': '"e1"',
                  },
                );
              }
              return http.Response('not found', 404);
            });
            final extractions = <({String archive, String outputDir})>[];
            final catalog = _FakeCatalogRepository(exists: true);
            final updater = service(
              client: client,
              catalog: catalog,
              extractions: extractions,
            );
            final changed = await updater.verifyAndUpdate();

            expect(
              downloads,
              isEmpty,
              reason: 'כשל סריקה אינו משנה מקור הורדה',
            );
            expect(changed, isFalse);
            expect(extractions, isEmpty);
            expect(catalog.updateCalled, isTrue);
            expect(talmudTemp.readAsBytesSync(), full.sublist(0, 50));
            for (final entry in sidecars.entries) {
              expect(
                File('${talmudTemp.path}${entry.key}').readAsStringSync(),
                entry.value,
              );
            }

            if (!segmented) {
              scanFails = false;
              await updater.verifyAndUpdate();
              expect(downloads, [oldUrl]);
              expect(extractions, hasLength(1));
              expect(readMarker(), digest);
            }
          },
        );
      }
    }

    test('תיקייה קיימת ללא סימון → מוריד ומחתים את ה-digest הנוכחי', () async {
      createTalmudDir();
      cleanupTalmudTemp(talmudTempFile());
      addTearDown(() => cleanupTalmudTemp(talmudTempFile()));
      final extractions = <({String archive, String outputDir})>[];
      await service(
        client: digestClient(latestDigest: bodyDigest),
        extractions: extractions,
      ).verifyAndUpdate();

      expect(extractions, hasLength(1));
      expect(readMarker(), bodyDigest);
    });
  });

  group('קטלוג otzar-HB', () {
    test('קיים → בודק עדכון; עדכון בפועל מרענן את הקאש', () async {
      final catalog = _FakeCatalogRepository(exists: true, updateResult: true);
      final phases = <CompanionAssetPhase>[];
      var invalidated = 0;
      createTalmudDir(markerTag: tag);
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
      createTalmudDir(markerTag: tag);
      final changed = await service(catalog: catalog).verifyAndUpdate();
      expect(changed, isFalse);
    });

    test('חסר → מוריד', () async {
      final catalog = _FakeCatalogRepository(exists: false);
      createTalmudDir(markerTag: tag);
      final changed = await service(catalog: catalog).verifyAndUpdate();
      expect(catalog.downloadCalled, isTrue);
      expect(changed, isTrue);
    });
  });

  test('המילון: ensureLatest נקרא ו-dispose משוחרר', () async {
    final dictionary = _FakeDictionaryDownloader();
    createTalmudDir(markerTag: tag);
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

/// רושם רשימה/בדיקה סינכרונית של התיקייה; המתודות המוגדרות מועברות לתיקייה
/// האמיתית, וכל השאר זורק.
class _AsyncOnlyDirectory implements Directory {
  _AsyncOnlyDirectory(this._real, this._syncCalls);

  final Directory _real;
  final List<String> _syncCalls;

  @override
  String get path => _real.path;

  @override
  Future<bool> exists() => _real.exists();

  @override
  Future<Directory> create({bool recursive = false}) =>
      _real.create(recursive: recursive);

  @override
  Future<Directory> rename(String newPath) => _real.rename(newPath);

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) =>
      _real.delete(recursive: recursive);

  // משמש את המחלץ המדומה, לא את הקוד הנבדק.
  @override
  void createSync({bool recursive = false}) =>
      _real.createSync(recursive: recursive);

  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) => _real.list(recursive: recursive, followLinks: followLinks);

  @override
  bool existsSync() {
    _syncCalls.add('existsSync');
    return _real.existsSync();
  }

  @override
  List<FileSystemEntity> listSync({
    bool recursive = false,
    bool followLinks = true,
  }) {
    _syncCalls.add('listSync');
    return _real.listSync(recursive: recursive, followLinks: followLinks);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName}');
}
