import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/semantic_search/models/semantic_paths.dart';
import 'package:otzaria/settings/panels/semantic_data_panel.dart';
import 'package:path/path.dart' as p;

import '../../semantic_search/semantic_test_support.dart';
import 'semantic_data_panel_paths_test.dart' show pumpSemanticPanel;

void main() {
  late Directory root;
  setUp(
    () =>
        root = Directory.systemTemp.createTempSync('semantic_folder_actions_'),
  );
  tearDown(() {
    UiSnack.hide();
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  Future<void> open(WidgetTester tester, String key) async {
    final button = find.byKey(ValueKey('$key-open'));
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(button);
      await Future<void>.delayed(const Duration(milliseconds: 30));
    });
    await tester.pumpAndSettle();
  }

  testWidgets('שתי הפעולות פותחות את התיקיות המדויקות, גם ללא רשת', (
    tester,
  ) async {
    final paths = SemanticPaths(p.join(root.path, 'otzaria'));
    Directory(paths.modelDirectory).createSync(recursive: true);
    Directory(paths.vectorsDirectory).createSync(recursive: true);
    final opened = <String>[];
    final repository = buildRepository(
      root: root,
      settings: FakeSettingsStore()..isOfflineMode = true,
    );
    await pumpSemanticPanel(
      tester,
      repository: repository,
      panel: SemanticDataPanel(
        repository: repository,
        platformSupported: true,
        openFolder: (path) async => opened.add(path),
      ),
    );
    await open(tester, 'semantic-data-model-folder');
    await open(tester, 'semantic-data-vectors-folder');
    expect(opened, [paths.modelDirectory, paths.vectorsDirectory]);
  });

  testWidgets('תיקייה חסרה מדווחת בלי ליצור אותה או לפתוח יעד אחר', (
    tester,
  ) async {
    final opened = <String>[];
    final repository = buildRepository(root: root);
    await pumpSemanticPanel(
      tester,
      repository: repository,
      panel: SemanticDataPanel(
        repository: repository,
        platformSupported: true,
        openFolder: (path) async => opened.add(path),
      ),
    );
    await open(tester, 'semantic-data-model-folder');
    expect(opened, isEmpty);
    expect(root.listSync(), isEmpty);
    expect(find.text(CommonMessages.locationNotFound), findsOneWidget);
  });

  testWidgets('כשל פתיחה מוצג כהודעה והפעולה זמינה לניסיון נוסף', (
    tester,
  ) async {
    final paths = SemanticPaths(p.join(root.path, 'otzaria'));
    Directory(paths.modelDirectory).createSync(recursive: true);
    var attempts = 0;
    final repository = buildRepository(root: root);
    await pumpSemanticPanel(
      tester,
      repository: repository,
      panel: SemanticDataPanel(
        repository: repository,
        platformSupported: true,
        openFolder: (path) async {
          attempts++;
          if (attempts == 1) {
            throw const ProcessException('explorer', [], 'test');
          }
        },
      ),
    );
    await open(tester, 'semantic-data-model-folder');
    expect(find.text(CommonMessages.cannotOpenLocation), findsOneWidget);
    UiSnack.hide();
    await tester.pumpAndSettle();
    await open(tester, 'semantic-data-model-folder');
    expect(attempts, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('במובייל הנתיבים מוצגים ללא פעולת פתיחה שאינה נתמכת', (
    tester,
  ) async {
    final repository = buildRepository(root: root);
    await pumpSemanticPanel(
      tester,
      repository: repository,
      theme: ThemeData(platform: TargetPlatform.android),
    );
    expect(
      find.byKey(const ValueKey('semantic-data-model-folder')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('semantic-data-model-folder-open')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('semantic-data-vectors-folder-open')),
      findsNothing,
    );
  });
}
