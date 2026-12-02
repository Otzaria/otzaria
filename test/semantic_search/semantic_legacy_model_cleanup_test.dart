import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:otzaria/semantic_search/models/semantic_availability.dart';
import 'package:otzaria/semantic_search/models/semantic_model_identity.dart';
import 'package:otzaria/semantic_search/models/semantic_model_release.dart';
import 'package:otzaria/semantic_search/models/semantic_paths.dart';
import 'package:otzaria/semantic_search/models/semantic_update_frequency.dart';
import 'package:otzaria/semantic_search/repository/semantic_data_ownership.dart';
import 'package:otzaria/semantic_search/repository/semantic_search_repository.dart';
import 'package:path/path.dart' as p;

import 'semantic_test_support.dart';

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('semantic_legacy_'));
  tearDown(() => root.deleteSync(recursive: true));

  SemanticPaths paths() => SemanticPaths(p.join(root.path, 'otzaria'));

  final release = testModelReleases[SemanticQuantization.int8]!;
  SemanticModelFile fakeAsset(SemanticModelFile file) => SemanticModelFile(
    name: file.name,
    size: 1,
    sha256: sha256.convert('x'.codeUnits).toString(),
  );
  final verifiedModelReleases = {
    SemanticQuantization.int8: SemanticModelRelease(
      baseUrl: release.baseUrl,
      graph: fakeAsset(release.graph),
      tokenizer: fakeAsset(release.tokenizer),
      license: fakeAsset(release.license),
      identity: release.identity,
    ),
  };

  void installVerifiedModel() {
    installModelFiles(root);
    File(paths().modelFile(SemanticQuantization.int8)).writeAsStringSync('x');
    File(paths().tokenizerFile).writeAsStringSync('x');
    File(paths().licenseFile).writeAsStringSync('x');
  }

  /// תיקיית מודל של גרסה קודמת, עם סימון הבעלות או בלעדיו.
  Directory legacyModel({required bool owned}) {
    final dir = Directory(paths().legacyModelDirectories.first);
    File(p.join(dir.path, 'model.onnx')).createSync(recursive: true);
    if (owned) File(p.join(dir.path, kSemanticOwnerMarker)).createSync();
    return dir;
  }

  /// תיקיית מודל ישנה ללא סימון בעלות, עם `model.json` ו-`tokenizer.json` מאומתים.
  Directory verifiedLegacyModel({
    String tokenizerContent = 'legacy-tokenizer',
  }) {
    final dir = legacyModel(owned: false);
    final rawIdentity = File(
      'assets/semantic/meivin-round2-onnx/model.json',
    ).readAsStringSync();
    final expectedSha = sha256.convert('legacy-tokenizer'.codeUnits).toString();
    final identity = rawIdentity.replaceFirst(
      RegExp(r'"tokenizer_checksum":\s*"[^"]+"'),
      '"tokenizer_checksum": "$expectedSha"',
    );
    File(p.join(dir.path, kSemanticModelIdentityFileName))
        .writeAsStringSync(identity);
    File(p.join(dir.path, kSemanticTokenizerFileName))
        .writeAsStringSync(tokenizerContent);
    return dir;
  }

  test('יש תיקיית מודל ישנה לבדוק', () {
    expect(
      kLegacySemanticModelFolderNames,
      isNot(contains(kSemanticModelFolderName)),
    );
    expect(kLegacySemanticModelFolderNames, contains('meivin-round2-onnx'));
  });

  group('אחרי התקנה מוצלחת של המודל', () {
    test('תיקיית מודל ישנה שלנו נמחקת', () async {
      final legacy = legacyModel(owned: true);
      final repository = buildRepository(
        root: root,
        locator: FakeLocator(releaseV30()),
        modelReleases: verifiedModelReleases,
      );

      await repository.enableAndDownload();

      expect(repository.availability.phase, SemanticAvailabilityPhase.ready);
      expect(legacy.existsSync(), isFalse);
      expect(Directory(paths().modelDirectory).existsSync(), isTrue);
    });

    test('תיקייה זרה באותו שם נשארת', () async {
      final legacy = legacyModel(owned: false);
      final repository = buildRepository(
        root: root,
        locator: FakeLocator(releaseV30()),
      );

      await repository.enableAndDownload();

      expect(repository.availability.phase, SemanticAvailabilityPhase.ready);
      expect(legacy.existsSync(), isTrue);
    });

    test('הורדת מודל שנכשלה אינה מוחקת את הישן', () async {
      final legacy = legacyModel(owned: true);
      final service = CompanionAssetsService(
        clientFactory: () =>
            MockClient((_) async => http.Response.bytes([1, 2, 3], 200)),
      );
      final repository = buildRepository(
        root: root,
        download: service.downloadVerifiedFile,
        locator: FakeLocator(releaseV30()),
      );

      await repository.enableAndDownload();

      expect(repository.availability.phase, SemanticAvailabilityPhase.failed);
      expect(legacy.existsSync(), isTrue);
    });
  });

  group('ניקוי כשהווקטורים ממתינים לתדירות', () {
    FakeSettingsStore settings([
      SemanticUpdateFrequency frequency = SemanticUpdateFrequency.manual,
    ]) => FakeSettingsStore()
      ..dataEnabled = true
      ..updateFrequency = frequency
      ..lastVectorsUpdate = DateTime.now();

    for (final frequency in [
      SemanticUpdateFrequency.manual,
      SemanticUpdateFrequency.monthly,
    ]) {
      for (final modelInstalled in [false, true]) {
        test('מנקה בבטחה: $frequency, מותקן=$modelInstalled', () async {
          if (modelInstalled) installVerifiedModel();
          final legacy = legacyModel(owned: true);
          final backend = FakeBackend()..vectors = installedV30;
          final locator = FakeLocator();
          final downloads = FakeDownloads();
          final repository = buildRepository(
            root: root,
            backend: backend,
            locator: locator,
            download: downloads.call,
            settings: settings(frequency),
            modelReleases: verifiedModelReleases,
            libraryVersion: 31,
          );

          repository.scheduleVectorsUpdate();
          await repository.pendingJob;

          expect(
            repository.availability.phase,
            SemanticAvailabilityPhase.ready,
          );
          expect(legacy.existsSync(), isFalse);
          expect(Directory(paths().modelDirectory).existsSync(), isTrue);
          expect(locator.lookups, isEmpty);
          expect(backend.installRequests, isEmpty);
          expect(downloads.urls.isEmpty, modelInstalled);
          expect(
            downloads.urls.every(
              (url) => url.startsWith('https://models.test/'),
            ),
            isTrue,
          );
        });
      }
    }

    test('מודל ישן ללא סימון נשמר גם עם זהות מוכרת', () async {
      installModelFiles(root);
      final legacy = legacyModel(owned: false);
      final identity = File('assets/semantic/meivin-round2-onnx/model.json')
          .readAsStringSync();
      File(p.join(legacy.path, kSemanticModelIdentityFileName))
          .writeAsStringSync(identity);
      final repository = buildRepository(
        root: root,
        backend: FakeBackend()..vectors = installedV30,
        settings: settings(),
        libraryVersion: 31,
      );

      repository.scheduleVectorsUpdate();
      await repository.pendingJob;

      expect(legacy.existsSync(), isTrue);
      expect(
        File(p.join(legacy.path, kSemanticOwnerMarker)).existsSync(),
        isFalse,
      );
      expect(
        File(p.join(legacy.path, kSemanticModelIdentityFileName))
            .readAsStringSync(),
        identity,
      );
    });

    test('סימוני וקטורים אינם מעידים על בעלות בתיקיית מודל', () async {
      installVerifiedModel();
      final legacy = legacyModel(owned: false);
      for (final marker in ['CURRENT', 'PREVIOUS']) {
        File(p.join(legacy.path, marker)).writeAsStringSync('vector-data');
      }
      final repository = buildRepository(
        root: root,
        backend: FakeBackend()..vectors = installedV30,
        settings: settings(),
        modelReleases: verifiedModelReleases,
        libraryVersion: 31,
      );

      repository.scheduleVectorsUpdate();
      await repository.pendingJob;

      expect(File(p.join(legacy.path, 'model.onnx')).existsSync(), isTrue);
    });

    for (final badFile in ['query', 'tokenizer']) {
      test('תוכן פגום של $badFile משמר את המודל הישן', () async {
        installVerifiedModel();
        final path = badFile == 'query'
            ? paths().modelFile(SemanticQuantization.int8)
            : paths().tokenizerFile;
        File(path).writeAsStringSync('y');
        final legacy = legacyModel(owned: true);
        final downloads = FakeDownloads();
        final repository = buildRepository(
          root: root,
          backend: FakeBackend()..vectors = installedV30,
          settings: settings(),
          download: downloads.call,
          modelReleases: verifiedModelReleases,
          libraryVersion: 31,
        );

        repository.scheduleVectorsUpdate();
        await repository.pendingJob;

        expect(File(p.join(legacy.path, 'model.onnx')).existsSync(), isTrue);
        expect(downloads.urls, isEmpty);
      });
    }

    test('מודל נוכחי שמקושר לתיקייה ישנה נשמר', () async {
      installVerifiedModel();
      final current = paths().modelDirectory;
      final legacy = paths().legacyModelDirectories.first;
      await Directory(current).rename(legacy);
      if (Platform.isWindows) {
        final result = await Process.run('cmd', [
          '/c',
          'mklink',
          '/J',
          current,
          legacy,
        ]);
        expect(result.exitCode, 0, reason: '${result.stdout} ${result.stderr}');
      } else {
        await Link(current).create(legacy);
      }
      final repository = buildRepository(
        root: root,
        backend: FakeBackend()..vectors = installedV30,
        settings: settings(),
        modelReleases: verifiedModelReleases,
        libraryVersion: 31,
      );

      repository.scheduleVectorsUpdate();
      await repository.pendingJob;

      expect(
        File(paths().modelFile(SemanticQuantization.int8)).readAsStringSync(),
        'x',
      );
      expect(repository.availability.phase, SemanticAvailabilityPhase.ready);
    });

    test('אין ניקוי אם תיקיית המודל הנוכחי אינה בבעלות האפליקציה', () async {
      installModelFiles(root);
      final marker = File(p.join(paths().modelDirectory, kSemanticOwnerMarker));
      marker.deleteSync();
      final legacy = legacyModel(owned: true);
      final repository = buildRepository(
        root: root,
        backend: FakeBackend()..vectors = installedV30,
        settings: settings(),
        libraryVersion: 31,
      );

      repository.scheduleVectorsUpdate();
      await repository.pendingJob;

      expect(legacy.existsSync(), isTrue);
      expect(marker.existsSync(), isFalse);
    });

    test('שינוי דיוק מותקן בתיקייה זרה משאיר את החיפוש זמין', () async {
      installVerifiedModel();
      const selected = SemanticQuantization.fp32;
      File(paths().modelFile(selected)).writeAsStringSync('x');
      File(p.join(paths().modelDirectory, kSemanticOwnerMarker)).deleteSync();
      final legacy = legacyModel(owned: true);
      final downloads = FakeDownloads();
      final repository = buildRepository(
        root: root,
        backend: FakeBackend()..vectors = installedV30,
        settings: settings(),
        download: downloads.call,
        modelReleases: {
          ...verifiedModelReleases,
          selected: verifiedModelReleases[SemanticQuantization.int8]!,
        },
        libraryVersion: 31,
      );

      await repository.setQuantization(selected);

      expect(repository.availability.phase, SemanticAvailabilityPhase.ready);
      expect(legacy.existsSync(), isTrue);
      expect(downloads.urls, isEmpty);
    });

    test('זהות קיימת שאינה תואמת לנכס נשמרת יחד עם המודל הישן', () async {
      installVerifiedModel();
      final identity = File(paths().identityFile)..writeAsStringSync('{}');
      final legacy = legacyModel(owned: true);
      final repository = buildRepository(
        root: root,
        backend: FakeBackend()..vectors = installedV30,
        settings: settings(),
        modelReleases: verifiedModelReleases,
        libraryVersion: 31,
      );

      repository.scheduleVectorsUpdate();
      await repository.pendingJob;

      expect(legacy.existsSync(), isTrue);
      expect(identity.readAsStringSync(), '{}');
    });

    test('כשל בהורדת מודל בלבד משמר את המודל הישן', () async {
      final legacy = legacyModel(owned: true);
      final downloads = FakeDownloads()
        ..error = const FileSystemException('model download failed');
      final repository = buildRepository(
        root: root,
        backend: FakeBackend()..vectors = installedV30,
        settings: settings(),
        download: downloads.call,
        libraryVersion: 31,
      );

      repository.scheduleVectorsUpdate();
      await repository.pendingJob;

      expect(downloads.urls, isNotEmpty);
      expect(legacy.existsSync(), isTrue);
      expect(
        File(paths().modelFile(SemanticQuantization.int8)).existsSync(),
        isFalse,
      );
    });

    test('ביטול הורדת מודל בלבד משמר את המודל הישן', () async {
      final legacy = legacyModel(owned: true);
      final gate = Completer<void>();
      final downloads = FakeDownloads()..gate = gate;
      final repository = buildRepository(
        root: root,
        backend: FakeBackend()..vectors = installedV30,
        settings: settings(),
        download: downloads.call,
        libraryVersion: 31,
      );

      repository.scheduleVectorsUpdate();
      try {
        await waitFor(() => downloads.urls.isNotEmpty);
        expect(downloads.urls, isNotEmpty);
        await repository.cancelDownload();
      } finally {
        gate.complete();
        await repository.pendingJob;
      }

      expect(legacy.existsSync(), isTrue);
      expect(
        File(paths().modelFile(SemanticQuantization.int8)).existsSync(),
        isFalse,
      );
    });

    test('ביטול אחרי ההורדה האחרונה ולפני הניקוי משמר את הישן', () async {
      final legacy = legacyModel(owned: true);
      final downloads = FakeDownloads();
      final store = settings();
      late final SemanticSearchRepository repository;
      repository = buildRepository(
        root: root,
        backend: FakeBackend()..vectors = installedV30,
        settings: store,
        libraryVersion: 31,
        download:
            ({
              required url,
              required destPath,
              required resumeIdentity,
              expectedSize,
              expectedSha256,
              onProgress,
              isCancelled,
            }) async {
              await downloads.call(
                url: url,
                destPath: destPath,
                resumeIdentity: resumeIdentity,
                expectedSize: expectedSize,
                expectedSha256: expectedSha256,
                onProgress: onProgress,
                isCancelled: isCancelled,
              );
              if (url.endsWith('/model.json')) {
                await repository.cancelDownload();
              }
            },
      );

      repository.scheduleVectorsUpdate();
      await repository.pendingJob;

      expect(store.downloadPaused, isTrue);
      expect(
        File(paths().modelFile(SemanticQuantization.int8)).existsSync(),
        isTrue,
      );
      expect(File(paths().identityFile).readAsStringSync(), bundledModelJson());
      expect(legacy.existsSync(), isTrue);
    });

    test('כשל ניקוי אינו פוגע בזמינות וניסיון נוסף מנקה', () async {
      installVerifiedModel();
      final legacy = legacyModel(owned: true);
      final denied = _CleanupDenied(legacy.path);
      final repository = buildRepository(
        root: root,
        backend: FakeBackend()..vectors = installedV30,
        settings: settings(),
        modelReleases: verifiedModelReleases,
        libraryVersion: 31,
      );

      await IOOverrides.runWithIOOverrides(() async {
        repository.scheduleVectorsUpdate();
        await repository.pendingJob;
      }, denied);

      expect(denied.listAttempts, 1);
      expect(repository.availability.phase, SemanticAvailabilityPhase.ready);
      expect(
        File(p.join(legacy.path, kSemanticOwnerMarker)).existsSync(),
        isTrue,
      );
      expect(File(p.join(legacy.path, 'model.onnx')).existsSync(), isTrue);

      repository.scheduleVectorsUpdate();
      await repository.pendingJob;

      expect(repository.availability.phase, SemanticAvailabilityPhase.ready);
      expect(legacy.existsSync(), isFalse);
    });
  });

  group('מחיקת הנתונים', () {
    test('מוחקת תיקיית מודל ישנה שלנו', () async {
      installModelFiles(root);
      final legacy = legacyModel(owned: true);
      final repository = buildRepository(root: root);

      await repository.removeData();

      expect(legacy.existsSync(), isFalse);
      expect(Directory(paths().modelDirectory).existsSync(), isFalse);
    });

    test('אינה נוגעת בתיקייה זרה באותו שם', () async {
      installModelFiles(root);
      final legacy = legacyModel(owned: false);
      final repository = buildRepository(root: root);

      await repository.removeData();

      expect(legacy.existsSync(), isTrue);
      expect(Directory(paths().modelDirectory).existsSync(), isFalse);
    });

    test('מוחקת תיקיית מודל ישנה מאומתת ללא סימון', () async {
      installModelFiles(root);
      final legacy = verifiedLegacyModel();
      final repository = buildRepository(root: root);

      await repository.removeData();

      expect(legacy.existsSync(), isFalse);
      expect(Directory(paths().modelDirectory).existsSync(), isFalse);
    });
  });

  group('מודל ישן מאומת ללא סימון בעלות', () {
    test('נמחק אחרי התקנה מוצלחת של המודל הנוכחי', () async {
      final legacy = verifiedLegacyModel();
      final repository = buildRepository(
        root: root,
        locator: FakeLocator(releaseV30()),
        modelReleases: verifiedModelReleases,
      );

      await repository.enableAndDownload();

      expect(repository.availability.phase, SemanticAvailabilityPhase.ready);
      expect(legacy.existsSync(), isFalse);
      expect(Directory(paths().modelDirectory).existsSync(), isTrue);
    });

    test('נמחק גם כשהתקנה כבר מעודכנת וממתינה לתדירות', () async {
      installVerifiedModel();
      final legacy = verifiedLegacyModel();
      final settings = FakeSettingsStore()
        ..dataEnabled = true
        ..updateFrequency = SemanticUpdateFrequency.manual
        ..lastVectorsUpdate = DateTime.now();
      final repository = buildRepository(
        root: root,
        backend: FakeBackend()..vectors = installedV30,
        settings: settings,
        modelReleases: verifiedModelReleases,
        libraryVersion: 31,
      );

      repository.scheduleVectorsUpdate();
      await repository.pendingJob;

      expect(repository.availability.phase, SemanticAvailabilityPhase.ready);
      expect(legacy.existsSync(), isFalse);
    });

    test('נשמר כש-tokenizer אינו תואם ל-checksum', () async {
      final legacy = verifiedLegacyModel(tokenizerContent: 'tampered');
      final repository = buildRepository(
        root: root,
        locator: FakeLocator(releaseV30()),
        modelReleases: verifiedModelReleases,
      );

      await repository.enableAndDownload();

      expect(repository.availability.phase, SemanticAvailabilityPhase.ready);
      expect(legacy.existsSync(), isTrue);
    });

    test('נשמר כש-model.json פגום', () async {
      final legacy = verifiedLegacyModel();
      File(
        p.join(legacy.path, kSemanticModelIdentityFileName),
      ).writeAsStringSync('{not-json');
      final repository = buildRepository(
        root: root,
        locator: FakeLocator(releaseV30()),
        modelReleases: verifiedModelReleases,
      );

      await repository.enableAndDownload();

      expect(repository.availability.phase, SemanticAvailabilityPhase.ready);
      expect(legacy.existsSync(), isTrue);
    });

    test('הורדת מודל שנכשלה אינה מוחקת את הישן המאומת', () async {
      final legacy = verifiedLegacyModel();
      final service = CompanionAssetsService(
        clientFactory: () =>
            MockClient((_) async => http.Response.bytes([1, 2, 3], 200)),
      );
      final repository = buildRepository(
        root: root,
        download: service.downloadVerifiedFile,
        locator: FakeLocator(releaseV30()),
      );

      await repository.enableAndDownload();

      expect(repository.availability.phase, SemanticAvailabilityPhase.failed);
      expect(legacy.existsSync(), isTrue);
    });

    test('קישור לתיקיית מודל ישנה ללא סימון אינו נמחק', () async {
      final target = Directory(p.join(root.path, 'external-legacy-target'));
      target.createSync(recursive: true);
      final rawIdentity = File(
        'assets/semantic/meivin-round2-onnx/model.json',
      ).readAsStringSync();
      final expectedSha = sha256
          .convert('legacy-tokenizer'.codeUnits)
          .toString();
      final identity = rawIdentity.replaceFirst(
        RegExp(r'"tokenizer_checksum":\s*"[^"]+"'),
        '"tokenizer_checksum": "$expectedSha"',
      );
      File(
        p.join(target.path, kSemanticModelIdentityFileName),
      ).writeAsStringSync(identity);
      File(
        p.join(target.path, kSemanticTokenizerFileName),
      ).writeAsStringSync('legacy-tokenizer');

      final legacyLinkPath = paths().legacyModelDirectories.first;
      Directory(p.dirname(legacyLinkPath)).createSync(recursive: true);
      if (Platform.isWindows) {
        final result = await Process.run('cmd', [
          '/c',
          'mklink',
          '/J',
          legacyLinkPath,
          target.path,
        ]);
        expect(result.exitCode, 0, reason: '${result.stdout} ${result.stderr}');
      } else {
        await Link(legacyLinkPath).create(target.path);
      }

      final repository = buildRepository(
        root: root,
        locator: FakeLocator(releaseV30()),
        modelReleases: verifiedModelReleases,
      );

      await repository.enableAndDownload();

      expect(repository.availability.phase, SemanticAvailabilityPhase.ready);
      expect(await FileSystemEntity.isLink(legacyLinkPath), isTrue);
      expect(
        File(p.join(target.path, kSemanticTokenizerFileName)).existsSync(),
        isTrue,
      );
    });
  });
}

final class _CleanupDenied extends IOOverrides {
  _CleanupDenied(this.legacyPath);

  final String legacyPath;
  int listAttempts = 0;

  @override
  Directory createDirectory(String path) {
    final directory = super.createDirectory(path);
    return p.equals(path, legacyPath)
        ? _DeniedListingDirectory(directory, () => listAttempts++)
        : directory;
  }
}

class _DeniedListingDirectory implements Directory {
  _DeniedListingDirectory(this.directory, this.onList);

  final Directory directory;
  final void Function() onList;

  @override
  Future<bool> exists() => directory.exists();

  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) {
    onList();
    return Stream.error(FileSystemException('access denied', directory.path));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
