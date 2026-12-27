import 'package:otzaria/semantic_search/models/semantic_search_request.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/library_update/mirror/library_mirror.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:otzaria/search_feedback/search_feedback_api.dart';
import 'package:otzaria/semantic_search/models/semantic_availability.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_import_layout.dart';
import 'package:otzaria/semantic_search/repository/semantic_data_ownership.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/models/semantic_model_identity.dart';
import 'package:otzaria/semantic_search/models/semantic_paths.dart';
import 'package:otzaria/semantic_search/models/semantic_vectors_family.dart';
import 'package:otzaria/semantic_search/models/semantic_vectors_release.dart';
import 'package:otzaria/semantic_search/repository/semantic_release_locator.dart';
import 'package:otzaria/library_update/mirror/mirror_read_monitor.dart';
import 'package:otzaria/semantic_search/repository/semantic_drive_files.dart';
import 'package:otzaria/semantic_search/repository/semantic_mirror_source.dart';
import 'package:otzaria/semantic_search/repository/semantic_search_repository.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart'
    show PatchDownloadCancelled;

import 'semantic_test_support.dart';

const _releaseTag = 'vectors-qa491-v31-20260930165019';
const _installedDigest =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

final _installedV30 = SemanticVectorsSummary(
  present: true,
  modelFamilyId: installedV30.modelFamilyId,
  libraryVersion: installedV30.libraryVersion,
  libraryReleaseTag: installedV30.libraryReleaseTag,
  segments: installedV30.segments,
  identityDigest: _installedDigest,
);

SemanticVectorsSummary _windowedSet(int version, String digest) =>
    SemanticVectorsSummary(
      present: true,
      modelFamilyId: kTestModelFamilyId,
      chunkingIdentity: SemanticModelIdentity.parse(
        bundledModelJson(SemanticVectorsFamily.windows),
      ).chunkingIdentity,
      identityDigest: digest,
      libraryVersion: version,
    );

/// מנוע שהכונן נשלף בזמן ההתקנה שלו.
class _DrivePullingBackend extends FakeBackend {
  _DrivePullingBackend(this.file);

  final File file;

  @override
  Future<SemanticInstallSummary> installVectors(
    SemanticInstallRequest request, {
    required SemanticCancelHandle cancel,
  }) async {
    installRequests.add(request);
    file.deleteSync();
    throw const SemanticFailure(SemanticFailureKind.artifactMissing);
  }
}

/// התקנה שממתינה לביטול ונעצרת בו, כמו המנוע.
class _CancellableInstallBackend extends FakeBackend {
  final installing = Completer<void>();
  final sawCancel = Completer<void>();

  @override
  Future<SemanticInstallSummary> installVectors(
    SemanticInstallRequest request, {
    required SemanticCancelHandle cancel,
  }) async {
    installRequests.add(request);
    installing.complete();
    cancel.onCancel(sawCancel.complete);
    await sawCancel.future;
    throw const SemanticFailure(SemanticFailureKind.cancelled);
  }
}

typedef _Subject = ({
  SemanticSearchRepository repository,
  FakeBackend backend,
  FakeSettingsStore settings,
  SemanticMirrorSource source,
  FakeLocator locator,
  FakeDownloads downloads,
});

/// מנוע שקריאת הסט המותקן נכשלת בו כשל קובץ מקומי.
class _LocalFailureBackend extends FakeBackend {
  @override
  Future<SemanticVectorsSummary> vectorsInfo(String vectorsDir) async =>
      throw const FileSystemException('disk full', '/data');
}

/// התקנה שאינה חוזרת עד ש-[release] מושלם ואינה מגיבה לביטול.
class _StuckInstallBackend extends FakeBackend {
  final installing = Completer<void>();
  final release = Completer<void>();

  /// הכשל שההתקנה מסתיימת בו אחרי [release]; כשל "מותר" מסמן את התג כמדולג.
  Object failure = const SemanticFailure(SemanticFailureKind.cancelled);

  @override
  Future<SemanticInstallSummary> installVectors(
    SemanticInstallRequest request, {
    required SemanticCancelHandle cancel,
  }) async {
    installRequests.add(request);
    installing.complete();
    await release.future;
    throw failure;
  }
}

Matcher _failedWith(String message) => isA<CompanionItemFailed>().having(
  (failure) => failure.message,
  'message',
  message,
);

final _unreadable = isA<CompanionSourceUnreadable>();

class _ThrowingLocator extends FakeLocator {
  _ThrowingLocator(this.error);

  final Object error;

  @override
  Future<SemanticVectorsRelease?> findForLibraryVersion(
    int libraryVersion, {
    String? libraryTag,
    required List<SemanticVectorsCandidate> candidates,
  }) async => throw error;
}

/// מקור שההורדה שלו מחכה ל-[gate], ו-[started] נסגר כשהתחילה.
SemanticMirrorSource _blockedDownload(
  _Subject f,
  Completer<void> started,
  Completer<void> gate,
) => SemanticMirrorSource(
  mirror: f.source.mirror,
  locator: f.locator,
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
        if (!started.isCompleted) started.complete();
        await gate.future;
        await File(destPath).create(recursive: true);
      },
);

void main() {
  late Directory root;
  late Directory driveDir;
  final segment = utf8.encode('vectors segment bytes ' * 50);

  setUp(() {
    root = Directory.systemTemp.createTempSync('semantic_mirror_');
    driveDir = Directory.systemTemp.createTempSync('semantic_drive_');
    File(p.join(driveDir.path, 'vectors', 'seg.zst'))
      ..createSync(recursive: true)
      ..writeAsBytesSync(segment);
  });

  tearDown(() {
    root.deleteSync(recursive: true);
    driveDir.deleteSync(recursive: true);
  });

  String downloadDirectory() =>
      SemanticPaths(p.join(root.path, 'otzaria')).vectorsDownloadDirectory;

  String driveRoot() => p.normalize(p.absolute(driveDir.path));
  String segmentOnDrive() => p.joinAll([driveRoot(), 'vectors', 'seg.zst']);

  LibraryMirror mirror({
    String segmentPath = 'vectors/seg.zst',
    List<int>? bytes,
  }) => LibraryMirror.parse(driveRoot(), {
    'formatVersion': 1,
    'repositories': <String, Object?>{},
    'files': {
      'https://github.test/vectors/0': {
        'path': segmentPath,
        'size': (bytes ?? segment).length,
      },
    },
  });

  SemanticVectorsRelease release({
    int version = 31,
    int parts = 1,
    String? digest = 'ab',
    String name = 'seg.zst',
    int uncompressed = 10,
    List<int>? bytes,
    SemanticVectorsFamily family = SemanticVectorsFamily.anchor,
    String identityDigest = '',
  }) => SemanticVectorsRelease(
    libraryTag: 'v$version-20260930165019',
    releaseTag: 'vectors-qa491-v$version-20260930165019',
    toLibraryVersion: version,
    kind: 'base',
    manifestJson: '{"kind":"base"}',
    publishedManifestSha256: digest == null ? null : 'ab' * 32,
    files: [
      for (var i = 0; i < parts; i++)
        SemanticVectorsFile(
          name: parts == 1 ? name : '$name.part-00$i',
          downloadUrl: 'https://github.test/vectors/$i',
          size: (bytes ?? segment).length,
          sha256: sha256.convert(bytes ?? segment).toString(),
          assetId: '$i',
        ),
    ],
    segmentUncompressedSize: uncompressed,
    family: family,
    identityDigest: identityDigest,
  );

  const installed31 = SemanticInstallSummary(
    kind: 'base',
    libraryVersion: 31,
    segments: 1,
    bytesOnDisk: 10,
    needsCompaction: false,
    alreadyApplied: false,
  );

  SemanticMirrorSource sourceOf(
    _Subject f, {
    DriveRead read = untrackedDriveRead,
    Duration abandonGrace = const Duration(milliseconds: 50),
    Duration stallTimeout = const Duration(minutes: 2),
  }) => SemanticMirrorSource(
    mirror: f.source.mirror,
    locator: f.locator,
    download: f.downloads.call,
    read: read,
    abandonGrace: abandonGrace,
    stallTimeout: stallTimeout,
  );

  _Subject subject({
    SemanticVectorsRelease? found,
    FakeLocator? locator,
    FakeBackend? backend,
    LibraryMirror? drive,
    bool enabled = true,
    bool installed = true,
    bool offline = false,
    bool paused = false,
    SearchFeedbackConsent consent = SearchFeedbackConsent.granted,
    int? libraryVersion = 31,
    int freeBytes = -1,
    SemanticVectorsReleaseLocator? networkLocator,
  }) {
    installModelFiles(root);
    final settings = FakeSettingsStore()
      ..dataEnabled = enabled
      ..isOfflineMode = offline
      ..downloadPaused = paused;
    final engine = backend ?? FakeBackend();
    engine
      ..vectors = installed ? _installedV30 : SemanticVectorsSummary.absent
      ..installResults.add(installed31);
    final finder = locator ?? FakeLocator(found ?? release());
    final downloads = FakeDownloads();
    return (
      repository: buildRepository(
        root: root,
        backend: engine,
        settings: settings,
        consent: FakeConsentStore(consent),
        libraryVersion: libraryVersion,
        freeBytes: freeBytes,
        locator: networkLocator,
      ),
      backend: engine,
      settings: settings,
      source: SemanticMirrorSource(
        mirror: drive ?? mirror(),
        locator: finder,
        download: downloads.call,
      ),
      locator: finder,
      downloads: downloads,
    );
  }

  group('ההצעה מול הכונן', () {
    test('סט חדש מהמותקן: מוצע עם תג ה-release וה-digest', () async {
      final f = subject();

      final offered = await f.repository.mirrorVectorsOffer(f.source);

      expect(offered?.releaseTag, _releaseTag);
      expect(offered?.publishedManifestSha256, 'ab' * 32);
      expect(f.locator.lookups, [31]);
    });

    test('מצב לא מקוון אינו מונע עדכון מהכונן', () async {
      final f = subject(offline: true);

      expect(await f.repository.mirrorVectorsOffer(f.source), isNotNull);
    });

    for (final (name, make) in <(String, _Subject Function())>[
      ('החיפוש החכם לא הופעל', () => subject(enabled: false)),
      ('התקנה ראשונה נשארת בהורדה מהרשת', () => subject(installed: false)),
      ('ההורדה הושהתה ידנית', () => subject(paused: true)),
      (
        'אין הסכמה',
        () => subject(consent: SearchFeedbackConsent.declined),
      ),
    ]) {
      test('לא מוצע כש$name', () async {
        final f = make();

        expect(await f.repository.mirrorVectorsOffer(f.source), isNull);
        expect(f.locator.lookups, isEmpty);
      });
    }

    for (final version in [30, 29]) {
      test(
        'ספרייה בגרסה $version מול 30 מותקנת: בלי קריאה מהכונן ובלי התקנה',
        () async {
          final f = subject(
            found: release(version: version),
            libraryVersion: version,
          );

          expect(await f.repository.mirrorVectorsOffer(f.source), isNull);
          await f.repository.updateVectorsFromMirror(source: f.source);

          expect(f.locator.lookups, isEmpty);
          expect(f.backend.installRequests, isEmpty);
          expect(f.backend.vectors, _installedV30);
        },
      );
    }

    test('מעודכן: אין אזהרה על תחילית לא מוכרת', () async {
      final locator = FakeLocator()
        ..unrecognizedTag = 'vectors-other-v30-20260930165019';
      final f = subject(locator: locator, libraryVersion: 30);

      expect(await f.repository.mirrorVectorsOffer(f.source), isNull);
    });

    test('סט בגרסה 0 אינו מעודכן מהכונן', () async {
      final f = subject();
      f.backend.vectors = const SemanticVectorsSummary(
        present: true,
        modelFamilyId: kTestModelFamilyId,
        libraryReleaseTag: 'v0-x',
      );

      expect(await f.repository.mirrorVectorsOffer(f.source), isNull);
      expect(f.locator.lookups, isEmpty);
    });

    test('גרסת הספרייה אינה ידועה: לא מציעים בלי הוכחה', () async {
      final f = subject(libraryVersion: null);

      expect(await f.repository.mirrorVectorsOffer(f.source), isNull);
      expect(f.locator.lookups, isEmpty);
    });

    test('בכונן אין סט לגרסה: אין מה להציע', () async {
      final f = subject(locator: FakeLocator());

      expect(await f.repository.mirrorVectorsOffer(f.source), isNull);
    });

    test('release שדולג (המנוע דחה אותו): אינו מוצע שוב', () async {
      final f = subject();
      f.settings.skippedVectorsRelease = _releaseTag;

      expect(await f.repository.mirrorVectorsOffer(f.source), isNull);
    });

    test('כונן שהוכן לתחילית לא מוכרת: כשל שמוצג למשתמש', () async {
      final locator = FakeLocator()
        ..unrecognizedTag = 'vectors-other-v31-20260930165019';
      final f = subject(locator: locator);

      await expectLater(
        f.repository.mirrorVectorsOffer(f.source),
        throwsA(_failedWith(LibraryMessages.mirrorSemanticIncompatible)),
      );
    });

    for (final (kind, matcher) in <(SemanticFailureKind, Matcher)>[
      (SemanticFailureKind.releaseMalformed, _unreadable),
      (SemanticFailureKind.artifactNotPublished, _unreadable),
      (
        SemanticFailureKind.artifactIncompatible,
        _failedWith(LibraryMessages.mirrorSemanticIncompatible),
      ),
      (
        SemanticFailureKind.network,
        _failedWith(LibraryMessages.mirrorSemanticFailed),
      ),
    ]) {
      test('כשל ${kind.name} של המאתר מסווג נכון', () async {
        final f = subject(locator: _ThrowingLocator(SemanticFailure(kind)));

        await expectLater(
          f.repository.mirrorVectorsOffer(f.source),
          throwsA(matcher),
        );
      });
    }

    test('עבודה אחרת רצה: כשל עם הודעה ולא דילוג שקט', () async {
      final f = subject(found: release(parts: 2));
      final started = Completer<void>();
      final gate = Completer<void>();
      final running = f.repository.updateVectorsFromMirror(
        source: _blockedDownload(f, started, gate),
      );
      await started.future;

      await expectLater(
        f.repository.mirrorVectorsOffer(f.source),
        throwsA(_failedWith(LibraryMessages.mirrorSemanticBusy)),
      );
      await expectLater(
        f.repository.updateVectorsFromMirror(source: f.source),
        throwsA(_failedWith(LibraryMessages.mirrorSemanticBusy)),
      );
      expect(f.downloads.urls, isEmpty, reason: 'לא התחילה עבודה שנייה');

      gate.complete();
      await running;
      expect(f.backend.installRequests, hasLength(1));
    });

    test('עבודה אחרת רצה ואין מה לעדכן: אין כשל', () async {
      final f = subject(found: release(version: 30), libraryVersion: 30);
      final started = Completer<void>();
      final gate = Completer<void>();
      final running = f.repository.updateVectorsFromMirror(
        source: _blockedDownload(f, started, gate),
      );
      // העבודה הנוכחית אינה מוצאת סט חדש ונגמרת מיד.
      await running;

      expect(await f.repository.mirrorVectorsOffer(f.source), isNull);
      gate.complete();
    });

    test('עדכון רשת שהתבקש בזמן עדכון מהכונן רץ אחריו, לא במקביל', () async {
      final f = subject(found: release(parts: 2));
      final started = Completer<void>();
      final gate = Completer<void>();
      final running = f.repository.updateVectorsFromMirror(
        source: _blockedDownload(f, started, gate),
      );
      await started.future;

      f.repository.scheduleVectorsUpdate();
      expect(f.backend.installRequests, isEmpty, reason: 'לא במקביל');

      gate.complete();
      await running;
      await f.repository.pendingJob;
      expect(f.backend.installRequests, hasLength(1), reason: 'לא פעמיים');
    });
  });

  group('התקנה מהכונן', () {
    test('segment יחיד: מאומת ומותקן במקום, בלי העתקה', () async {
      final f = subject();
      final statuses = <String>[];

      final installed = await f.repository.updateVectorsFromMirror(
        source: f.source,
        onStatus: (message, _) => statuses.add(message),
      );

      expect(installed, isTrue);
      expect(f.backend.installRequests.single.segmentPath, segmentOnDrive());
      expect(
        f.backend.installRequests.single.publishedManifestSha256,
        hasLength(64),
      );
      expect(f.downloads.urls, isEmpty);
      expect(f.backend.vectors.libraryVersion, 31);
      expect(f.settings.lastVectorsUpdate, isNotNull);
      expect(statuses, [
        LibraryMessages.mirrorSemanticVerifying,
        LibraryMessages.mirrorSemanticInstalling,
      ]);
    });

    test('segment יחיד בסיומת אחרת מהנכס: מועתק בשם הנכס', () async {
      File(p.join(driveDir.path, 'vectors', 'seg.bin'))
          .writeAsBytesSync(segment);
      final f = subject(drive: mirror(segmentPath: 'vectors/seg.bin'));

      await f.repository.updateVectorsFromMirror(source: f.source);

      expect(f.downloads.urls, ['https://github.test/vectors/0']);
      expect(f.backend.installRequests.single.segmentPath, endsWith('seg.zst'));
    });

    test('segment מפוצל: מועתק דרך מוריד המראה ומדווח התקדמות', () async {
      final f = subject(found: release(parts: 2));
      final progress = <(int, int?)>[];

      await f.repository.updateVectorsFromMirror(
        source: f.source,
        onProgress: (received, total) => progress.add((received, total)),
      );

      expect(f.downloads.urls, [
        'https://github.test/vectors/0',
        'https://github.test/vectors/1',
      ]);
      expect(f.backend.vectors.libraryVersion, 31);
      expect(progress, isNotEmpty);
      expect(progress.last.$1, progress.last.$2);
    });

    for (final parts in [1, 2]) {
      test('סירוב אטומי במנוע מדלג על עדכון הכונן ($parts חלקים)', () async {
        final backend = FakeBackend()..supportsLongLineWindows = true;
        final f = subject(
          backend: backend,
          found: release(
            parts: parts,
            family: SemanticVectorsFamily.windows,
            identityDigest: 'ef' * 32,
          ),
        );
        backend.vectors = _windowedSet(30, _installedDigest);
        final paths = SemanticPaths(p.join(root.path, 'otzaria'));
        await markSemanticDirectory(paths.vectorsDirectory);
        final marker = File(
          p.join(paths.vectorsDirectory, kSemanticWindowsIdentityFileName),
        );
        await marker.writeAsString(_installedV30.identityDigest);
        backend.installFailures.add(
          const SemanticFailure(
            SemanticFailureKind.artifactIncompatible,
            'CURRENT advanced after preflight',
            'update_from_identity_digest',
          ),
        );

        expect(
          await f.repository.updateVectorsFromMirror(source: f.source),
          isFalse,
        );
        expect(
          backend.installRequests.single.updateFromIdentityDigest,
          _installedV30.identityDigest,
        );
        expect(await marker.readAsString(), _installedV30.identityDigest);
        expect(f.settings.lastVectorsUpdate, isNull);
        expect(f.settings.skippedVectorsRelease, isNull);
      });
    }

    for (final hasOldMarker in [false, true]) {
      test(
        'המשפחה מזוהה אחרי שינוי זהות האחסון (סימון ישן: $hasOldMarker)',
        () async {
          final nextDigest = 'ef' * 32;
          final backend = FakeBackend()..supportsLongLineWindows = true;
          final f = subject(
            backend: backend,
            found: release(
              family: SemanticVectorsFamily.windows,
              identityDigest: nextDigest,
            ),
          );
          backend
            ..vectors = _windowedSet(30, _installedDigest)
            ..installedIdentityDigest = nextDigest;
          final paths = SemanticPaths(p.join(root.path, 'otzaria'));
          await markSemanticDirectory(paths.vectorsDirectory);
          final marker = File(
            p.join(paths.vectorsDirectory, kSemanticWindowsIdentityFileName),
          );
          if (hasOldMarker) await marker.writeAsString(_installedDigest);

          expect(
            await f.repository.updateVectorsFromMirror(source: f.source),
            isTrue,
          );
          expect(backend.vectors.identityDigest, nextDigest);
          expect(await marker.exists(), hasOldMarker);
          if (hasOldMarker) {
            expect(await marker.readAsString(), _installedDigest);
          }
          await f.repository.search(
            const SemanticSearchRequest(query: 'חסד', facets: ['/']),
          );
          expect(
            backend.openRequests.single.modelIdentityJson,
            bundledModelJson(SemanticVectorsFamily.windows),
          );
        },
      );
    }

    for (final fails in [false, true]) {
      test('הורדה אחרת נשמרת אחרי עדכון מפוצל מהכונן (כשל: $fails)', () async {
        final f = subject(found: release(parts: 2));
        await markSemanticDirectory(downloadDirectory());
        final earlier = File(p.join(downloadDirectory(), 'other.oxv.zst'))
          ..createSync(recursive: true)
          ..writeAsStringSync('partial network download');
        final resume = File('${earlier.path}.resume')
          ..writeAsStringSync('resume');
        if (fails) f.downloads.error = StateError('drive pulled');

        final update = f.repository.updateVectorsFromMirror(source: f.source);
        if (fails) {
          await expectLater(update, throwsA(isA<CompanionItemFailed>()));
        } else {
          expect(await update, isTrue);
        }

        expect(earlier.existsSync(), isTrue);
        expect(earlier.readAsStringSync(), 'partial network download');
        expect(resume.readAsStringSync(), 'resume');
      });
    }

    test(
      'עדכון מפוצל דורש מקום להעתקה גם אם הוכנה הורדה תואמת באותו כונן',
      () async {
        final f = subject(found: release(parts: 2), freeBytes: 10);
        for (var i = 0; i < 2; i++) {
          File(
              p.join(
                root.path,
                kSemanticImportFolderName,
                kSemanticImportVectorsFolderName,
                'seg.zst.part-00$i',
              ),
            )
            ..createSync(recursive: true)
            ..writeAsBytesSync(segment);
        }

        await expectLater(
          f.repository.updateVectorsFromMirror(source: f.source),
          throwsA(_failedWith(LibraryMessages.mirrorSemanticNoDiskSpace)),
        );
        expect(f.backend.installRequests, isEmpty);
        expect(f.downloads.urls, isEmpty);
      },
    );

    test('מסלול מפוצל: סט חדש שהותקן בזמן ההורדה אינו נדרס', () async {
      final f = subject(found: release(parts: 2));
      const newer = SemanticVectorsSummary(
        present: true,
        modelFamilyId: kTestModelFamilyId,
        libraryVersion: 31,
        identityDigest: _installedDigest,
        libraryReleaseTag: 'v31-20260930165019',
      );
      final installing = SemanticMirrorSource(
        mirror: f.source.mirror,
        locator: f.locator,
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
              await File(destPath).create(recursive: true);
              f.backend.vectors = newer;
            },
      );

      final installed = await f.repository.updateVectorsFromMirror(
        source: installing,
      );

      expect(installed, isFalse, reason: 'לא הותקן דבר');
      expect(f.settings.lastVectorsUpdate, isNull);
      expect(f.backend.installRequests, isEmpty);
      expect(f.backend.vectors, newer);
    });

    test('מסלול מפוצל שנכשל: שאריות ההורדה נמחקות', () async {
      final f = subject(found: release(parts: 2));
      f.downloads.error = StateError('drive pulled');

      await expectLater(
        f.repository.updateVectorsFromMirror(source: f.source),
        throwsA(isA<CompanionItemFailed>()),
      );

      expect(Directory(downloadDirectory()).existsSync(), isFalse);
    });

    test('מסלול מפוצל שבוטל באמצע ההורדה: שאריות נמחקות', () async {
      final f = subject(found: release(parts: 2));
      var cancelled = false;
      final interrupted = SemanticMirrorSource(
        mirror: f.source.mirror,
        locator: f.locator,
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
              await File(destPath).create(recursive: true);
              cancelled = true;
              // הביטול מגיע לעבודה דרך ה-watchdog; ממתינים לו באירועים.
              while (!isCancelled!()) {
                await pumpEventQueue();
              }
              throw const PatchDownloadCancelled();
            },
      );

      await f.repository.updateVectorsFromMirror(
        source: interrupted,
        isCancelled: () => cancelled,
      );

      expect(f.backend.installRequests, isEmpty);
      expect(Directory(downloadDirectory()).existsSync(), isFalse);
    });

    test('תוכן שונה מהמניפסט: הכונן אינו נקרא, והסט הישן נשאר', () async {
      File(segmentOnDrive()).writeAsBytesSync(List.filled(segment.length, 0));
      final f = subject();

      await expectLater(
        f.repository.updateVectorsFromMirror(source: f.source),
        throwsA(_unreadable),
      );
      expect(f.backend.installRequests, isEmpty);
      expect(f.backend.vectors, _installedV30);
    });

    test('קובץ שחסר בכונן: הכונן אינו נקרא', () async {
      File(segmentOnDrive()).deleteSync();
      final f = subject();

      await expectLater(
        f.repository.updateVectorsFromMirror(source: f.source),
        throwsA(_unreadable),
      );
      expect(f.backend.installRequests, isEmpty);
    });

    test('כונן שנשלף באמצע ההתקנה: אינו נקרא, והסט הישן נשאר', () async {
      final backend = _DrivePullingBackend(File(segmentOnDrive()));
      final f = subject(backend: backend);

      await expectLater(
        f.repository.updateVectorsFromMirror(source: f.source),
        throwsA(_unreadable),
      );
      expect(backend.vectors, _installedV30);
    });

    test('סט חדש שהותקן בזמן האימות אינו נדרס בישן', () async {
      final f = subject();
      const newer = SemanticVectorsSummary(
        present: true,
        modelFamilyId: kTestModelFamilyId,
        libraryVersion: 31,
        identityDigest: _installedDigest,
        libraryReleaseTag: 'v31-20260930165019',
      );

      final installed = await f.repository.updateVectorsFromMirror(
        source: f.source,
        onStatus: (message, _) {
          if (message == LibraryMessages.mirrorSemanticInstalling) {
            f.backend.vectors = newer;
          }
        },
      );

      expect(installed, isFalse, reason: 'לא הותקן דבר');
      expect(f.settings.lastVectorsUpdate, isNull);
      expect(f.backend.installRequests, isEmpty);
      expect(f.backend.vectors, newer);
    });

    test('אין מקום פנוי: כשל עם הודעה, בלי התקנה', () async {
      final f = subject(freeBytes: 5);

      await expectLater(
        f.repository.updateVectorsFromMirror(source: f.source),
        throwsA(_failedWith(LibraryMessages.mirrorSemanticNoDiskSpace)),
      );
      expect(f.backend.installRequests, isEmpty);
    });

    test('המנוע דוחה את הסט כשדה שאינו נקרא: כשל עם הודעה', () async {
      final f = subject();
      f.backend.installFailures.add(
        const SemanticFailure(
          SemanticFailureKind.artifactIncompatible,
          'precision',
          'store.vector_precision',
        ),
      );

      await expectLater(
        f.repository.updateVectorsFromMirror(source: f.source),
        throwsA(_failedWith(LibraryMessages.mirrorSemanticIncompatible)),
      );
      expect(f.settings.skippedVectorsRelease, isNull, reason: 'לא ננעל');
      expect(f.settings.lastVectorsUpdate, isNull, reason: 'לא הותקן דבר');
    });

    test('כשל התקנה אחר: כשל עם הודעה, והסט הישן נשאר', () async {
      final f = subject();
      f.backend.installFailures.add(
        const SemanticFailure(SemanticFailureKind.internal),
      );

      await expectLater(
        f.repository.updateVectorsFromMirror(source: f.source),
        throwsA(_failedWith(LibraryMessages.mirrorSemanticFailed)),
      );
      expect(f.backend.vectors, _installedV30);
    });

    test('ביטול לפני ההתקנה: לא מותקן ואינו כשל', () async {
      final f = subject();
      var cancelled = false;

      await f.repository.updateVectorsFromMirror(
        source: f.source,
        isCancelled: () => cancelled,
        onStatus: (message, _) {
          if (message == LibraryMessages.mirrorSemanticInstalling) {
            cancelled = true;
          }
        },
      );

      expect(f.backend.installRequests, isEmpty);
      expect(f.settings.lastVectorsUpdate, isNull);
    });

    test('ביטול בזמן ההתקנה מגיע למנוע, ואינו כשל', () async {
      final backend = _CancellableInstallBackend();
      final f = subject(backend: backend);
      var cancelled = false;

      final running = f.repository.updateVectorsFromMirror(
        source: f.source,
        isCancelled: () => cancelled,
      );
      await backend.installing.future;
      cancelled = true;
      await running;

      expect(backend.sawCancel.isCompleted, isTrue);
      expect(f.settings.lastVectorsUpdate, isNull);
    });

    test('סט שנעלם בזמן האימות: אין התקנה ראשונה במקום עדכון', () async {
      final f = subject();

      final installed = await f.repository.updateVectorsFromMirror(
        source: f.source,
        onStatus: (message, _) {
          if (message == LibraryMessages.mirrorSemanticInstalling) {
            f.backend.vectors = SemanticVectorsSummary.absent;
          }
        },
      );

      expect(installed, isFalse, reason: 'לא הותקן דבר');
      expect(f.backend.installRequests, isEmpty);
    });

    test('המנוע תפוס: הודעת "פעולה אחרת רצה" ולא כשל התקנה', () async {
      final f = subject();
      f.backend.installFailures.add(
        const SemanticFailure(SemanticFailureKind.vectorsBusy),
      );

      await expectLater(
        f.repository.updateVectorsFromMirror(source: f.source),
        throwsA(_failedWith(LibraryMessages.mirrorSemanticBusy)),
      );
    });

    test('כשל קובץ מקומי בהצעה אינו כשל כונן', () async {
      final f = subject(backend: _LocalFailureBackend());

      await expectLater(
        f.repository.mirrorVectorsOffer(f.source),
        throwsA(_failedWith(LibraryMessages.mirrorSemanticFailed)),
      );
    });

    test('התקדמות האימות מדווחת גם במסלול במקום', () async {
      final big = List<int>.generate(2 * 1024 * 1024 + 7, (i) => i % 251);
      File(segmentOnDrive()).writeAsBytesSync(big);
      final f = subject(
        found: release(bytes: big),
        drive: mirror(bytes: big),
      );
      final progress = <(int, int?)>[];

      await f.repository.updateVectorsFromMirror(
        source: f.source,
        onProgress: (received, total) => progress.add((received, total)),
      );

      expect(progress, isNotEmpty);
      expect(progress.every((p) => p.$2 == big.length), isTrue);
    });

    test(
      'סט שדחה המנוע בשדה מותר: אין כתיבת זמן עדכון, גם במסלול מפוצל',
      () async {
        final f = subject(found: release(parts: 2));
        final before = DateTime(2020);
        f.settings.lastVectorsUpdate = before;
        f.backend.installFailures.add(
          const SemanticFailure(
            SemanticFailureKind.artifactIncompatible,
            'precision',
            'store.vector_precision',
          ),
        );

        await expectLater(
          f.repository.updateVectorsFromMirror(source: f.source),
          throwsA(_failedWith(LibraryMessages.mirrorSemanticIncompatible)),
        );

        expect(f.settings.lastVectorsUpdate, before);
        expect(f.settings.skippedVectorsRelease, isNull);
      },
    );

    test('מסלול מפוצל שנכשל: קובץ הורדה קיים מלפני כן אינו נמחק', () async {
      final f = subject(found: release(parts: 2));
      await markSemanticDirectory(downloadDirectory());
      final earlier = File(p.join(downloadDirectory(), 'seg.zst.part-000'))
        ..createSync(recursive: true);
      f.downloads.error = StateError('drive pulled');

      await expectLater(
        f.repository.updateVectorsFromMirror(source: f.source),
        throwsA(isA<CompanionItemFailed>()),
      );

      expect(earlier.existsSync(), isTrue);
      expect(
        File(p.join(downloadDirectory(), 'seg.zst.part-001')).existsSync(),
        isFalse,
      );
    });

    test('isCancelled שזורק: העבודה נעצרת ואינה מפילה את הריצה', () async {
      final f = subject();

      await f.repository.updateVectorsFromMirror(
        source: f.source,
        isCancelled: () => throw StateError('cancel check failed'),
      );

      expect(f.backend.installRequests, isEmpty);
    });

    test('קישור סמלי מחוץ למראה: הכונן אינו נקרא ואינו מותקן ממנו', () async {
      final outside = File(p.join(root.path, 'outside.zst'))
        ..writeAsBytesSync(segment);
      File(segmentOnDrive()).deleteSync();
      Link(segmentOnDrive()).createSync(outside.path);
      final f = subject();

      await expectLater(
        f.repository.updateVectorsFromMirror(source: f.source),
        throwsA(_unreadable),
      );
      expect(f.backend.installRequests, isEmpty);
    });

    test('קובץ שהשתנה בין האימות להתקנה: לא מותקן', () async {
      final f = subject();

      await expectLater(
        f.repository.updateVectorsFromMirror(
          source: f.source,
          onStatus: (message, _) {
            if (message == LibraryMessages.mirrorSemanticInstalling) {
              File(segmentOnDrive()).setLastModifiedSync(DateTime(2001));
            }
          },
        ),
        throwsA(_unreadable),
      );
      expect(f.backend.installRequests, isEmpty);
    });

    test('התקנה שאינה מגיבה לביטול: השליטה חוזרת, והכונן נשאר רשום', () async {
      final backend = _StuckInstallBackend();
      final f = subject(backend: backend);
      final monitor = MirrorReadMonitor();
      var cancelled = false;

      final result = f.repository.updateVectorsFromMirror(
        source: sourceOf(f, read: monitor.track),
        isCancelled: () => cancelled,
      );
      await backend.installing.future;
      expect(monitor.pendingSourceReads(), isNotNull, reason: 'בזמן ההתקנה');
      cancelled = true;

      expect(await result, isFalse, reason: 'ביטול אינו כשל');
      expect(monitor.pendingSourceReads(), isNotNull, reason: 'עוד לא הסתיימה');

      backend.release.complete();
      await monitor.pendingSourceReads();
      expect(monitor.pendingSourceReads(), isNull);
    });

    test('סיומת .ZST בכונן: מועתק בשם שהמנוע מזהה', () async {
      final upperCase = p.join(p.dirname(segmentOnDrive()), 'seg.ZST');
      File(segmentOnDrive()).renameSync(upperCase);
      final f = subject(drive: mirror(segmentPath: 'vectors/seg.ZST'));

      expect(
        await f.repository.updateVectorsFromMirror(source: f.source),
        isTrue,
      );
      expect(f.downloads.urls, ['https://github.test/vectors/0']);
      expect(f.backend.installRequests.single.segmentPath, endsWith('seg.zst'));
      expect(File(upperCase).existsSync(), isTrue);
    });

    test(
      'פתיחת הקובץ בכונן תקועה: הכונן אינו נקרא, והפתיחה נשארת רשומה',
      () async {
        final f = subject();
        final monitor = MirrorReadMonitor();
        final hung = Completer<File>();
        final source = SemanticMirrorSource(
          mirror: f.source.mirror,
          locator: f.locator,
          download: f.downloads.call,
          read: monitor.track,
          stallTimeout: const Duration(milliseconds: 50),
          openFile: (_) => hung.future,
        );

        await expectLater(
          f.repository.updateVectorsFromMirror(source: source),
          throwsA(_unreadable),
        );
        expect(monitor.pendingSourceReads(), isNotNull);

        hung.complete(File(segmentOnDrive()));
        await monitor.pendingSourceReads();
        expect(monitor.pendingSourceReads(), isNull);
        expect(f.backend.installRequests, isEmpty);
      },
    );

    test(
      'מסלול מפוצל שדחה המנוע: זמן העדכון אינו נכתב גם כשלא היה קודם',
      () async {
        final f = subject(found: release(parts: 2));
        f.backend.installFailures.add(
          const SemanticFailure(
            SemanticFailureKind.artifactIncompatible,
            'precision',
            'store.vector_precision',
          ),
        );

        await expectLater(
          f.repository.updateVectorsFromMirror(source: f.source),
          throwsA(isA<CompanionItemFailed>()),
        );

        expect(f.settings.lastVectorsUpdate, isNull);
      },
    );

    test('התקנה נזנחת בביטול: העבודה נשארת תפוסה עד שהיא מסתיימת', () async {
      final backend = _StuckInstallBackend();
      final f = subject(backend: backend);
      var cancelled = false;
      final result = f.repository.updateVectorsFromMirror(
        source: sourceOf(f),
        isCancelled: () => cancelled,
      );
      await backend.installing.future;
      cancelled = true;
      expect(await result, isFalse);

      await expectLater(
        f.repository.mirrorVectorsOffer(f.source),
        throwsA(_failedWith(LibraryMessages.mirrorSemanticBusy)),
        reason: 'ההתקנה הנטושה עוד רצה',
      );
      f.repository.scheduleVectorsUpdate();
      expect(backend.installRequests, hasLength(1), reason: 'לא במקביל');

      backend.release.complete();
      await f.repository.pendingJob;
      // עדכון הרשת שנדחה רץ עכשיו, אחרי שההתקנה הנטושה הסתיימה.
      await f.repository.pendingJob;
      expect(await f.repository.mirrorVectorsOffer(f.source), isNotNull);
    });

    test(
      'ביטול בזמן התקנה תקועה חוזר תוך פחות מעצירת הריצה (2 שניות)',
      () async {
        final backend = _StuckInstallBackend();
        final f = subject(backend: backend);
        var cancelled = false;
        final result = f.repository.updateVectorsFromMirror(
          source: sourceOf(f, abandonGrace: const Duration(seconds: 1)),
          isCancelled: () => cancelled,
        );
        await backend.installing.future;
        final stopwatch = Stopwatch()..start();
        cancelled = true;
        await result;

        expect(stopwatch.elapsed, lessThan(const Duration(seconds: 2)));
        backend.release.complete();
      },
    );

    test('התקדמות האימות מגיעה גם למצב הזמינות של החיפוש', () async {
      final big = List<int>.generate(2 * 1024 * 1024 + 7, (i) => i % 251);
      File(segmentOnDrive()).writeAsBytesSync(big);
      final f = subject(
        found: release(bytes: big),
        drive: mirror(bytes: big),
      );
      final received = <int>[];
      final subscription = f.repository.availabilityChanges.listen((state) {
        final progress = state.progress;
        if (state.phase == SemanticAvailabilityPhase.downloading &&
            progress?.item == SemanticDownloadItem.vectors) {
          received.add(progress!.receivedBytes);
        }
      });
      addTearDown(subscription.cancel);

      await f.repository.updateVectorsFromMirror(source: f.source);

      expect(received.any((bytes) => bytes > 0), isTrue);
    });

    test('התקנה נטושה שהמנוע דוחה אחרי הויתור: התג אינו ננעל', () async {
      final backend = _StuckInstallBackend()
        ..failure = const SemanticFailure(
          SemanticFailureKind.artifactIncompatible,
          'precision',
          'store.vector_precision',
        );
      final f = subject(backend: backend);
      var cancelled = false;
      final result = f.repository.updateVectorsFromMirror(
        source: sourceOf(f),
        isCancelled: () => cancelled,
      );
      await backend.installing.future;
      cancelled = true;
      expect(await result, isFalse);

      backend.release.complete();
      await f.repository.pendingJob;
      await f.repository.pendingJob;

      expect(f.settings.skippedVectorsRelease, isNull);
    });

    test(
      'כשל בשחרור התג אחרי התקנה נטושה אינו משאיר את העבודה תפוסה',
      () async {
        final backend = _StuckInstallBackend()
          ..failure = const SemanticFailure(
            SemanticFailureKind.artifactIncompatible,
            'precision',
            'store.vector_precision',
          );
        final f = subject(backend: backend);
        f.settings.failSkippedClear = true;
        var cancelled = false;
        final result = f.repository.updateVectorsFromMirror(
          source: sourceOf(f),
          isCancelled: () => cancelled,
        );
        await backend.installing.future;
        cancelled = true;
        expect(await result, isFalse);

        backend.release.complete();
        await f.repository.pendingJob;

        expect(f.repository.pendingJob, completes);
      },
    );

    group('סט שאינו מהמשפחה המועדפת אינו מתעדכן מהכונן', () {
      for (final refreshed in [false, true]) {
        test('סט ישן ומנוע חלונות, '
            '${refreshed ? 'אחרי רענון' : 'בלי רענון'}', () async {
          final backend = FakeBackend()..supportsLongLineWindows = true;
          final f = subject(backend: backend);
          if (refreshed) await f.repository.refresh();

          expect(await f.repository.mirrorVectorsOffer(f.source), isNull);
          expect(f.locator.lookups, isEmpty);
        });
      }

      test('אותו סט ומנוע ללא חלונות: מוצע', () async {
        final f = subject();
        await f.repository.refresh();

        expect(await f.repository.mirrorVectorsOffer(f.source), isNotNull);
      });

      for (final choice in SemanticModelChoice.values) {
        test('בחירת מודל ${choice.name} וסט ישן', () async {
          final backend = FakeBackend()..supportsLongLineWindows = true;
          final f = subject(backend: backend);
          f.settings.modelChoice = choice;

          expect(await f.repository.mirrorVectorsOffer(f.source), isNull);
          expect(f.locator.lookups, isEmpty);
        });
      }
    });

    test('העברת ספרייה מתבצעת: לא מעדכנים מהכונן עד סיומה', () async {
      final f = subject();
      await f.repository.releaseForLibraryMove();

      expect(await f.repository.mirrorVectorsOffer(f.source), isNull);

      f.repository.finishLibraryMove();
      expect(await f.repository.mirrorVectorsOffer(f.source), isNotNull);
    });

    test('עדכון רשת שהתבקש בזמן עבודת כונן שבוטלה רץ בסיומה', () async {
      final network = FakeLocator(release());
      final f = subject(found: release(parts: 2), networkLocator: network);
      final started = Completer<void>();
      var cancelled = false;
      final interrupted = SemanticMirrorSource(
        mirror: f.source.mirror,
        locator: f.locator,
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
              started.complete();
              while (!isCancelled!()) {
                await pumpEventQueue();
              }
              throw const PatchDownloadCancelled();
            },
      );
      final running = f.repository.updateVectorsFromMirror(
        source: interrupted,
        isCancelled: () => cancelled,
      );
      await started.future;
      f.repository.scheduleVectorsUpdate();
      expect(network.lookups, isEmpty, reason: 'לא במקביל');

      cancelled = true;
      await running;
      await f.repository.pendingJob;
      // עדכון הרשת שנדחה רץ עכשיו.
      await f.repository.pendingJob;

      expect(network.lookups, [31]);
    });

    test('העבודה מסומנת כנתונים מוכנים: הממשק אינו מציג הורדה מהרשת', () async {
      final big = List<int>.generate(2 * 1024 * 1024 + 7, (i) => i % 251);
      File(segmentOnDrive()).writeAsBytesSync(big);
      final f = subject(
        found: release(bytes: big),
        drive: mirror(bytes: big),
      );
      final staged = <bool>[];
      final subscription = f.repository.availabilityChanges.listen((state) {
        final progress = state.progress;
        if (progress != null) staged.add(progress.staged);
      });
      addTearDown(subscription.cancel);

      await f.repository.updateVectorsFromMirror(source: f.source);

      expect(staged, isNotEmpty);
      expect(staged.every((value) => value), isTrue);
    });
  });
}
