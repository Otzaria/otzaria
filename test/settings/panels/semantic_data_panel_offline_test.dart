import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/semantic_search/models/semantic_availability.dart';
import 'package:otzaria/semantic_search/models/semantic_import_layout.dart';
import 'package:otzaria/semantic_search/models/semantic_model_identity.dart';
import 'package:otzaria/semantic_search/models/semantic_paths.dart';
import 'package:otzaria/semantic_search/repository/semantic_search_repository.dart';
import 'package:otzaria/semantic_search/repository/semantic_staged_import.dart';
import 'package:otzaria/settings/panels/semantic_data_panel.dart';
import 'package:path/path.dart' as p;

import '../../semantic_search/semantic_test_support.dart';

/// issue #8173: במצב לא מקוון כפתורים שפונים לרשת אינם מוצגים.
void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('semantic_offline_'));
  tearDown(() async {
    for (var attempt = 0; attempt < 5 && root.existsSync(); attempt++) {
      try {
        root.deleteSync(recursive: true);
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  });

  Future<void> pumpPanel(
    WidgetTester tester,
    SemanticSearchRepository repository,
    SemanticAvailabilityPhase phase, {
    required bool offline,
  }) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('he', 'IL'),
          home: Scaffold(
            body: SingleChildScrollView(
              child: SemanticDataPanel(
                repository: repository,
                platformSupported: true,
                isOfflineMode: offline,
              ),
            ),
          ),
        ),
      );
      await waitFor(() => repository.availability.phase == phase);
    });
    await tester.pump();
  }

  for (final offline in [false, true]) {
    final mode = offline ? 'לא מקוון' : 'מקוון';

    testWidgets('נתונים מוכנים, מצב $mode: "בדוק עדכון"', (tester) async {
      installModelFiles(root);
      final repository = buildRepository(
        root: root,
        settings: FakeSettingsStore()
          ..dataEnabled = true
          ..isOfflineMode = offline,
        backend: FakeBackend()..vectors = installedV30,
      );
      await pumpPanel(
        tester,
        repository,
        SemanticAvailabilityPhase.ready,
        offline: offline,
      );

      expect(find.text('הנתונים מותקנים ומוכנים'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('semantic-data-update-now')),
        offline ? findsNothing : findsOneWidget,
      );
    });

    testWidgets('בלי נתונים, מצב $mode: "הורד"', (tester) async {
      final repository = buildRepository(
        root: root,
        settings: FakeSettingsStore()..isOfflineMode = offline,
      );
      await pumpPanel(
        tester,
        repository,
        SemanticAvailabilityPhase.needsDownload,
        offline: offline,
      );

      expect(find.text('הנתונים עוד לא הורדו'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('semantic-data-download')),
        offline ? findsNothing : findsOneWidget,
      );
    });
  }

  testWidgets('החלפת מצב לא מקוון כשהכרטיס פתוח מעדכנת את הכפתור מיד', (
    tester,
  ) async {
    installModelFiles(root);
    final repository = buildRepository(
      root: root,
      settings: FakeSettingsStore()..dataEnabled = true,
      backend: FakeBackend()..vectors = installedV30,
    );
    await pumpPanel(
      tester,
      repository,
      SemanticAvailabilityPhase.ready,
      offline: false,
    );
    final update = find.byKey(const ValueKey('semantic-data-update-now'));
    expect(update, findsOneWidget);

    for (final offline in [true, false]) {
      await pumpPanel(
        tester,
        repository,
        SemanticAvailabilityPhase.ready,
        offline: offline,
      );
      expect(update, offline ? findsNothing : findsOneWidget);
      expect(find.text('הנתונים מותקנים ומוכנים'), findsOneWidget);
    }
  });

  testWidgets('מצב לא מקוון עם נתונים מוכנים: "התקן" נשאר', (tester) async {
    final staged = File(
      p.join(
        SemanticStagedImport.directoryOf(
          SemanticPaths(p.join(root.path, 'otzaria')),
        ),
        'vectors.bin',
      ),
    )..createSync(recursive: true);
    staged.writeAsBytesSync([1, 2, 3]);
    final repository = buildRepository(
      root: root,
      settings: FakeSettingsStore()..isOfflineMode = true,
    );
    await pumpPanel(
      tester,
      repository,
      SemanticAvailabilityPhase.needsDownload,
      offline: true,
    );

    expect(repository.availability.stagedDataFound, isTrue);
    expect(
      find.byKey(const ValueKey('semantic-data-download')),
      findsOneWidget,
    );
  });

  /// מה שמסייע ההורדה מכין לגרסת ספרייה: segment ומניפסט.
  void stageVectors(int version, {bool missingPart = false}) {
    const segment = 'segment';
    final name = 'otzaria-vectors-0c3f95be-v$version-base.oxv.zst';
    final dir = p.join(
      SemanticStagedImport.directoryOf(
        SemanticPaths(p.join(root.path, 'otzaria')),
      ),
      kSemanticImportVectorsFolderName,
    );
    File(p.join(dir, name))
      ..createSync(recursive: true)
      ..writeAsStringSync(segment);
    File(
      p.join(dir, 'otzaria-vectors-0c3f95be-v$version-base.manifest.json'),
    ).writeAsStringSync(
      jsonEncode({
        'format': 'otzaria-vectors-release',
        'kind': 'base',
        'identity': {
          'model': {
            'family_id': kTestModelFamilyId,
            'chunking_identity': SemanticModelIdentity.parse(
              bundledModelJson(),
            ).chunkingIdentity,
          },
        },
        'fromLibraryVersion': 0,
        'toLibraryVersion': version,
        'libraryReleaseTag': 'v$version-20260930165019',
        'segment': {'sha256': 'cd' * 32, 'size': 99},
        'files': [
          {
            'file': name,
            'sha256': sha256.convert(utf8.encode(segment)).toString(),
            'size': segment.length,
          },
          if (missingPart)
            {'file': 'missing.part-001', 'sha256': 'ab' * 32, 'size': 10},
        ],
      }),
    );
  }

  testWidgets(
    'מותקן, לא מקוון, נתונים מוכנים חדשים יותר: "התקן" מתקין בלי רשת',
    (tester) async {
      installModelFiles(root);
      stageVectors(31);
      final backend = FakeBackend()..vectors = installedV30;
      final locator = FakeLocator(releaseV30());
      final downloads = FakeDownloads();
      final repository = buildRepository(
        root: root,
        settings: FakeSettingsStore()
          ..dataEnabled = true
          ..isOfflineMode = true,
        backend: backend,
        locator: locator,
        download: downloads.call,
        libraryVersion: 31,
      );
      await pumpPanel(
        tester,
        repository,
        SemanticAvailabilityPhase.ready,
        offline: true,
      );

      expect(repository.availability.stagedDataFound, isTrue);
      final install = find.byKey(const ValueKey('semantic-data-update-now'));
      expect(install, findsOneWidget);
      expect(
        find.descendant(of: install, matching: find.text('התקן')),
        findsOneWidget,
      );

      await tester.tap(install);
      await tester.runAsync(
        () => waitFor(() => backend.installRequests.isNotEmpty),
      );
      await tester.runAsync(() async => repository.pendingJob);

      expect(backend.installRequests, hasLength(1));
      expect(locator.lookups, isEmpty);
      expect(downloads.urls, isEmpty);
    },
  );

  testWidgets('נתונים מוכנים חלקית אינם זמינים להתקנה ללא רשת', (tester) async {
    installModelFiles(root);
    stageVectors(31, missingPart: true);
    final repository = buildRepository(
      root: root,
      settings: FakeSettingsStore()
        ..dataEnabled = true
        ..isOfflineMode = true,
      backend: FakeBackend()..vectors = installedV30,
      libraryVersion: 31,
    );
    await pumpPanel(
      tester,
      repository,
      SemanticAvailabilityPhase.ready,
      offline: true,
    );
    expect(repository.availability.stagedDataFound, isFalse);
    expect(
      find.byKey(const ValueKey('semantic-data-update-now')),
      findsNothing,
    );
  });

  testWidgets('רכיב מודל חסר מונע התקנה מקומית', (tester) async {
    installModelFiles(root);
    final paths = SemanticPaths(p.join(root.path, 'otzaria'));
    File(paths.licenseFile).deleteSync();
    stageVectors(31);
    final repository = buildRepository(
      root: root,
      settings: FakeSettingsStore()
        ..dataEnabled = true
        ..isOfflineMode = true,
      backend: FakeBackend()..vectors = installedV30,
      libraryVersion: 31,
    );
    await pumpPanel(
      tester,
      repository,
      SemanticAvailabilityPhase.ready,
      offline: true,
    );
    expect(repository.availability.stagedDataFound, isFalse);
    expect(
      find.byKey(const ValueKey('semantic-data-update-now')),
      findsNothing,
    );
  });

  for (final leftover in ['same version', 'other quantization']) {
    testWidgets('מותקן, לא מקוון, שארית שאינה מתקינה דבר ($leftover): '
        'אין כפתור', (tester) async {
      installModelFiles(root);
      if (leftover == 'same version') {
        stageVectors(30);
      } else {
        File(
            p.join(
              SemanticStagedImport.directoryOf(
                SemanticPaths(p.join(root.path, 'otzaria')),
              ),
              kSemanticModelFolderName,
              SemanticQuantization.fp32.modelFileName,
            ),
          )
          ..createSync(recursive: true)
          ..writeAsStringSync('fp32');
      }
      final repository = buildRepository(
        root: root,
        settings: FakeSettingsStore()
          ..dataEnabled = true
          ..isOfflineMode = true,
        backend: FakeBackend()..vectors = installedV30,
      );
      await pumpPanel(
        tester,
        repository,
        SemanticAvailabilityPhase.ready,
        offline: true,
      );

      expect(repository.availability.stagedDataFound, isFalse);
      expect(
        find.byKey(const ValueKey('semantic-data-update-now')),
        findsNothing,
      );
    });
  }
}
