import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/semantic_search/engine/semantic_engine_backend.dart';
import 'package:otzaria/semantic_search/models/semantic_availability.dart';
import 'package:otzaria/semantic_search/models/semantic_paths.dart';
import 'package:otzaria/semantic_search/repository/semantic_search_repository.dart';
import 'package:otzaria/semantic_search/view/semantic_mode_panel.dart';
import 'package:otzaria/settings/panels/semantic_data_panel.dart';
import 'package:otzaria/utils/file/disk_free_space.dart';
import 'package:path/path.dart' as p;

import '../../semantic_search/semantic_test_support.dart';

/// אחרי עדכון מ-0.9.98.3 תיקיית הווקטורים מחזיקה סט בפורמט הקודם (OXV), שהמנוע
/// אינו פותח. הטקסט לא יאמר שהנתונים "עוד לא הורדו": הם הורדו, בפורמט ישן.
void main() {
  late Directory root;
  late String vectors;

  setUp(() {
    root = Directory.systemTemp.createTempSync('semantic_previous_format_');
    vectors = p.join(root.path, 'vectors');
  });
  tearDown(() async {
    for (var attempt = 0; attempt < 5 && root.existsSync(); attempt++) {
      try {
        root.deleteSync(recursive: true);
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  });

  /// סט של הגרסה הקודמת של התוכנה: המנוע מזהה אותו כפורמט `oxv`.
  void installPreviousSet() {
    Directory(vectors).createSync(recursive: true);
    File(p.join(vectors, 'CURRENT')).writeAsStringSync('oxv');
  }

  String? formatOf(String dir) {
    final current = File(p.join(dir, 'CURRENT'));
    return current.existsSync() ? current.readAsStringSync() : null;
  }

  SemanticSearchRepository repository() => SemanticSearchRepository(
    backend: RoutingSemanticBackend(
      keyed: FakeBackend(),
      other: const UnavailableSemanticEngineBackend(),
      isKeyed: (dir) async => formatOf(dir) == 'keyed',
      isPreviousFormat: (dir) async => formatOf(dir) == 'oxv',
    ),
    // כמו באפליקציה: הסט מתעדכן דרך המנוע, ולא נשלחת בקשה בבדיקה הזו.
    vectorsUpdate: (_) => Future.error(StateError('no update in this test')),
    settings: FakeSettingsStore()..dataEnabled = true,
    consent: FakeConsentStore.new,
    paths: () async => SemanticPaths(p.join(root.path, 'otzaria')),
    libraryVersion: () async => 45,
    onnxRuntimePath: () => '/app/onnxruntime',
    isPlatformSupported: () => true,
    diskSpace: (_) async =>
        const DiskSpaceInfo(volumeId: 'test', freeBytes: 1 << 40),
  );

  Future<void> pumpPanels(
    WidgetTester tester,
    SemanticSearchRepository repository,
  ) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('he', 'IL'),
          home: Scaffold(
            body: SingleChildScrollView(
              child: SemanticDataPanel(
                repository: repository,
                platformSupported: true,
                isOfflineMode: false,
              ),
            ),
          ),
        ),
      );
      await waitFor(
        () =>
            repository.availability.phase ==
            SemanticAvailabilityPhase.needsDownload,
      );
    });
    await tester.pump();
  }

  Future<void> pumpNotices(
    WidgetTester tester,
    SemanticAvailability availability,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('he', 'IL'),
        home: Scaffold(
          body: SemanticModeNotices(
            availability: availability,
            onGrantConsent: () {},
            onDeclineConsent: () {},
            onDownload: () {},
            onCancelDownload: () {},
          ),
        ),
      ),
    );
  }

  const previous =
      'נתוני חיפוש חכם הם של גרסה קודמת של התוכנה. יש להוריד אותם מחדש כדי להשתמש בו.';

  testWidgets('סט בפורמט הקודם: ההגדרות לא אומרות "הנתונים עוד לא הורדו"', (
    tester,
  ) async {
    installPreviousSet();
    final repo = repository();
    await pumpPanels(tester, repo);

    expect(find.text('הנתונים עוד לא הורדו'), findsNothing);
    expect(find.text(previous), findsOneWidget);
    expect(
      find.byKey(const ValueKey('semantic-data-download')),
      findsOneWidget,
    );

    await pumpNotices(tester, repo.availability);
    expect(
      find.text(
        'כדי להשתמש בחיפוש חכם יש להוריד תחילה את הנתונים שלו (כ-3GB).',
      ),
      findsNothing,
    );
    expect(find.text(previous), findsOneWidget);
  });

  testWidgets('בלי סט בכלל: הטקסט הרגיל נשאר', (tester) async {
    final repo = repository();
    await pumpPanels(tester, repo);

    expect(find.text('הנתונים עוד לא הורדו'), findsOneWidget);
    expect(find.text(previous), findsNothing);

    await pumpNotices(tester, repo.availability);
    expect(
      find.text(
        'כדי להשתמש בחיפוש חכם יש להוריד תחילה את הנתונים שלו (כ-3GB).',
      ),
      findsOneWidget,
    );
  });
}
