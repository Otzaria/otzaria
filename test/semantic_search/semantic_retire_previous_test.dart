import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/semantic_search/models/semantic_availability.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/models/semantic_paths.dart';
import 'package:otzaria/semantic_search/repository/semantic_data_ownership.dart';
import 'package:path/path.dart' as p;

import 'semantic_test_support.dart';

class _GatedInstallBackend extends FakeBackend {
  final installStarted = Completer<void>();
  final finishInstall = Completer<void>();

  @override
  Future<SemanticInstallSummary> installVectors(
    SemanticInstallRequest request, {
    required SemanticCancelHandle cancel,
  }) async {
    installStarted.complete();
    await finishInstall.future;
    return super.installVectors(request, cancel: cancel);
  }
}

void main() {
  late Directory root;
  String vectorsDirectory() =>
      SemanticPaths(p.join(root.path, 'otzaria')).vectorsDirectory;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('semantic_retire_');
    installModelFiles(root);
    await markSemanticDirectory(vectorsDirectory());
  });
  tearDown(() async {
    if (root.existsSync()) await root.delete(recursive: true);
  });

  SemanticVectorsSummary generation(int value, {bool recovered = false}) =>
      SemanticVectorsSummary(
        present: true,
        modelFamilyId: installedV30.modelFamilyId,
        libraryVersion: installedV30.libraryVersion,
        libraryReleaseTag: installedV30.libraryReleaseTag,
        segments: installedV30.segments,
        generation: value,
        recoveredFromPrevious: recovered,
      );

  test('פתיחה מהדור החי מפנה גיבוי רק פעם אחת לסשן פעיל', () async {
    final backend = FakeBackend()..vectors = generation(7);
    final repo = buildRepository(root: root, backend: backend);

    await repo.ensureOpen();
    await waitFor(() => backend.retiredDirs.isNotEmpty);
    expect(backend.retiredDirs, [backend.openRequests.single.vectorsDir]);

    await repo.ensureOpen();
    expect(backend.openRequests, hasLength(1));
    expect(backend.retireDirs, hasLength(1));
  });

  test('פינוי מתחיל רק אחרי שחימום הסשן הסתיים', () async {
    final gate = Completer<void>();
    final backend = FakeBackend()
      ..vectors = generation(7)
      ..warmUpGate = gate;
    final repo = buildRepository(root: root, backend: backend);

    await repo.ensureOpen();
    expect(backend.searchRequests, hasLength(1));
    expect(backend.retireDirs, isEmpty);

    await repo.enableAndDownload();
    expect(backend.retireDirs, isEmpty);

    gate.complete();
    await waitFor(() => backend.retiredDirs.isNotEmpty);
    expect(backend.retiredDirs, hasLength(1));
  });

  test('חימום שהסתיים בזמן התקנה שנכשלה מפעיל פינוי אחריה', () async {
    final warmUp = Completer<void>();
    final backend = _GatedInstallBackend()
      ..vectors = SemanticVectorsSummary(
        present: true,
        modelFamilyId: installedV30.modelFamilyId,
        libraryVersion: 29,
        libraryReleaseTag: 'v29',
        generation: 7,
      )
      ..warmUpGate = warmUp
      ..installFailures.add(
        const SemanticFailure(SemanticFailureKind.internal),
      );
    final repo = buildRepository(
      root: root,
      backend: backend,
      locator: FakeLocator(releaseV30()),
    );

    await repo.ensureOpen();
    final update = repo.enableAndDownload();
    await backend.installStarted.future;
    warmUp.complete();
    await Future<void>.delayed(Duration.zero);
    expect(backend.retireDirs, isEmpty);
    backend.finishInstall.complete();
    await update;

    await waitFor(() => backend.retiredDirs.isNotEmpty);
    expect(backend.retiredDirs, hasLength(1));
  });

  test('פתיחה שנפלה לדור הקודם לא מוחקת אותו', () async {
    final backend = FakeBackend()..vectors = generation(7, recovered: true);
    final repo = buildRepository(root: root, backend: backend);

    await repo.ensureOpen();
    await waitFor(() => backend.retireDirs.isNotEmpty);
    // המנוע מחליט: סשן שמשרת את הגיבוי לא מוותר עליו.
    expect(backend.retireDirs, hasLength(1));
    expect(backend.openRequests, hasLength(1));
    expect(backend.retiredDirs, isEmpty);
  });

  test('סט תפוס מנסה שוב בעדכון הבא של אותו סשן', () async {
    final backend = FakeBackend()
      ..vectors = generation(7)
      ..retireFailures.add(
        const SemanticFailure(SemanticFailureKind.vectorsBusy),
      );
    final repo = buildRepository(
      root: root,
      backend: backend,
      busyRetryDelay: const Duration(minutes: 2),
    );

    await repo.ensureOpen();
    await waitFor(() => backend.retireDirs.isNotEmpty);
    expect(backend.retiredDirs, isEmpty);
    await repo.enableAndDownload();
    await waitFor(() => backend.retiredDirs.isNotEmpty);
    expect(backend.retireDirs, hasLength(2));
    expect(backend.openRequests, hasLength(1));
    expect((await repo.refresh()).phase, SemanticAvailabilityPhase.ready);
  });

  test('סט תפוס מנסה לפנות שוב בלי רשת וכשההורדות מושהות', () async {
    final backend = FakeBackend()
      ..vectors = generation(7)
      ..retireFailures.add(
        const SemanticFailure(SemanticFailureKind.vectorsBusy),
      );
    final locator = FakeLocator(releaseV30());
    final downloads = FakeDownloads();
    final repo = buildRepository(
      root: root,
      backend: backend,
      locator: locator,
      download: downloads.call,
      settings: FakeSettingsStore()
        ..dataEnabled = true
        ..isOfflineMode = true
        ..downloadPaused = true,
    );

    await repo.ensureOpen();
    await waitFor(() => backend.retiredDirs.isNotEmpty);
    expect(backend.retireDirs, hasLength(2));
    expect(backend.retiredDirs, hasLength(1));
    expect(locator.candidates, isEmpty);
    expect(downloads.urls, isEmpty);
  });

  test('התקנה עם סשן פעיל בודקת מחדש אם אפשר לפנות', () async {
    final backend = FakeBackend()
      ..vectors = SemanticVectorsSummary(
        present: true,
        modelFamilyId: installedV30.modelFamilyId,
        libraryVersion: 29,
        libraryReleaseTag: 'v29',
        generation: 7,
      );
    final repo = buildRepository(
      root: root,
      backend: backend,
      locator: FakeLocator(releaseV30()),
    );

    await repo.ensureOpen();
    await waitFor(() => backend.retiredDirs.isNotEmpty);
    await repo.enableAndDownload();
    await waitFor(() => backend.retiredDirs.length == 2);

    expect(backend.installRequests, hasLength(1));
    expect(backend.openRequests, hasLength(1));
    expect(backend.calls, isNot(contains('disable')));
    expect(
      backend.calls.where((call) => call == 'retire' || call == 'install'),
      orderedEquals(['retire', 'install', 'retire']),
    );
  });

  test('התקנה מבטלת פינוי פעיל ומנסה לפנות שוב אם נכשלה', () async {
    final gate = Completer<void>();
    final backend = FakeBackend()
      ..vectors = SemanticVectorsSummary(
        present: true,
        modelFamilyId: installedV30.modelFamilyId,
        libraryVersion: 29,
        libraryReleaseTag: 'v29',
        generation: 7,
      )
      ..retireGate = gate
      ..installFailures.add(
        const SemanticFailure(SemanticFailureKind.internal),
      );
    final repo = buildRepository(
      root: root,
      backend: backend,
      locator: FakeLocator(releaseV30()),
    );

    await repo.ensureOpen();
    await waitFor(() => backend.retireDirs.isNotEmpty);
    final install = repo.enableAndDownload();
    await waitFor(() => backend.retireCancel!.isCancelled);
    expect(backend.installRequests, isEmpty);
    gate.complete();
    await install;
    expect(backend.retiredDirs, isEmpty);

    await repo.enableAndDownload();
    await waitFor(() => backend.retiredDirs.isNotEmpty);
    expect(backend.retireDirs, hasLength(2));
    expect(backend.installRequests, hasLength(2));
  });

  test('פינוי שהתחיל בזמן ההורדה מבוטל לפני ההתקנה', () async {
    final warmUp = Completer<void>();
    final retire = Completer<void>();
    final download = Completer<void>();
    final backend = FakeBackend()
      ..vectors = SemanticVectorsSummary(
        present: true,
        modelFamilyId: installedV30.modelFamilyId,
        libraryVersion: 29,
        libraryReleaseTag: 'v29',
        generation: 7,
      )
      ..warmUpGate = warmUp
      ..retireGate = retire;
    final downloads = FakeDownloads()..gate = download;
    final repo = buildRepository(
      root: root,
      backend: backend,
      locator: FakeLocator(releaseV30()),
      download: downloads.call,
    );

    await repo.ensureOpen();
    final install = repo.enableAndDownload();
    await waitFor(() => downloads.urls.isNotEmpty);
    warmUp.complete();
    await waitFor(() => backend.retireDirs.isNotEmpty);
    download.complete();
    await waitFor(() => backend.retireCancel!.isCancelled);
    expect(backend.installRequests, isEmpty);
    retire.complete();
    await install;

    expect(backend.installRequests, hasLength(1));
    await waitFor(() => backend.retiredDirs.isNotEmpty);
    expect(backend.retireDirs, hasLength(2));
  });

  for (final move in [false, true]) {
    test('סגירת נתונים ממתינה לפינוי ומבטלת אותו (העברה: $move)', () async {
      final gate = Completer<void>();
      final backend = FakeBackend()
        ..vectors = generation(7)
        ..retireGate = gate;
      final repo = buildRepository(root: root, backend: backend);
      await repo.ensureOpen();
      await waitFor(() => backend.retireDirs.isNotEmpty);

      final closing = move ? repo.releaseForLibraryMove() : repo.removeData();
      await Future<void>.delayed(Duration.zero);
      expect(backend.calls, isNot(contains('disable')));
      gate.complete();
      await closing;
      expect(backend.calls, contains('disable'));
      expect(backend.retiredDirs, isEmpty);
      if (move) repo.finishLibraryMove();
    });
  }

  test('מחיקה והתקנה מחדש מאפשרות לפנות אותו מספר דור שוב', () async {
    final backend = FakeBackend()..vectors = generation(7);
    final repo = buildRepository(root: root, backend: backend);

    await repo.ensureOpen();
    await waitFor(() => backend.retiredDirs.isNotEmpty);
    await repo.removeData();

    installModelFiles(root);
    await markSemanticDirectory(vectorsDirectory());
    await repo.ensureOpen();
    await waitFor(() => backend.retiredDirs.length == 2);
    expect(backend.openRequests, hasLength(2));
  });

  test('כשל אחר נרשם בלבד, והחיפוש ממשיך לעבוד', () async {
    final backend = FakeBackend()
      ..vectors = generation(7)
      ..retireFailures.add(
        const SemanticFailure(SemanticFailureKind.artifactCorrupt),
      );
    final repo = buildRepository(root: root, backend: backend);

    await repo.ensureOpen();
    await waitFor(() => backend.retireDirs.isNotEmpty);
    expect(backend.retireDirs, hasLength(1));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect((await repo.refresh()).phase, SemanticAvailabilityPhase.ready);
    await repo.ensureOpen();
    expect(backend.openRequests, hasLength(1));
  });
}
