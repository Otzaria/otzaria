import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/semantic_search/models/semantic_availability.dart';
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
}
