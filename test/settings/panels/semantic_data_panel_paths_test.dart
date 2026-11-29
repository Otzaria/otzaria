import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/semantic_search/models/semantic_availability.dart';
import 'package:otzaria/semantic_search/models/semantic_model_identity.dart';
import 'package:otzaria/semantic_search/models/semantic_paths.dart';
import 'package:otzaria/semantic_search/repository/semantic_search_repository.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/panels/semantic_data_panel.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:path/path.dart' as p;

import '../../helpers/memory_settings_cache.dart';
import '../../semantic_search/semantic_test_support.dart';

class _NotifyingCache extends MemorySettingsCache {
  final controller = StreamController<String>.broadcast();
  @override
  Stream<String> get changes => controller.stream;
  @override
  Future<void> setObject<T>(String key, T? value) async {
    await super.setObject(key, value);
    controller.add(key);
  }
}

Finder semanticPathText(String path) => find.byWidgetPredicate(
  (widget) => widget is Text && widget.data?.replaceAll('\u200e', '') == path,
);

Future<void> pumpSemanticPanel(
  WidgetTester tester, {
  required SemanticSearchRepository repository,
  Widget? panel,
  SettingsLanguage language = SettingsLanguage.hebrew,
  ThemeData? theme,
  double width = 900,
  double scale = 1,
}) async {
  await tester.binding.setSurfaceSize(Size(width, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.runAsync(() async {
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        theme:
            theme ??
            AppThemeData.light(
              ColorScheme.fromSeed(seedColor: Colors.blue),
              compactMenuMode: false,
            ).copyWith(platform: TargetPlatform.windows),
        home: Directionality(
          textDirection: language.textDirection,
          child: SettingsTextScope(
            language: language,
            child: MediaQuery(
              data: MediaQueryData(
                size: Size(width, 900),
                textScaler: TextScaler.linear(scale),
              ),
              child: Scaffold(
                body: SingleChildScrollView(
                  child:
                      panel ??
                      SemanticDataPanel(
                        repository: repository,
                        platformSupported: true,
                      ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await repository.refresh();
  });
  await tester.pumpAndSettle();
}

void main() {
  late Directory root;
  late _NotifyingCache cache;
  setUp(() async {
    root = Directory.systemTemp.createTempSync('semantic_panel_paths_');
    cache = _NotifyingCache();
    await Settings.init(cacheProvider: cache);
  });
  tearDown(() async {
    UiSnack.hide();
    await cache.controller.close();
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  testWidgets('מוצגים נתיבי המודל והווקטורים שנפתרים בפועל', (tester) async {
    final repository = buildRepository(root: root);
    await pumpSemanticPanel(tester, repository: repository);
    final paths = SemanticPaths(p.join(root.path, 'otzaria'));
    expect(
      find.byKey(const ValueKey('semantic-data-model-folder')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('semantic-data-vectors-folder')),
      findsOneWidget,
    );
    for (final path in [paths.modelDirectory, paths.vectorsDirectory]) {
      expect(semanticPathText(path), findsOneWidget);
      expect(
        tester.widget<Text>(semanticPathText(path)).textDirection,
        TextDirection.ltr,
      );
    }
    expect(root.listSync(), isEmpty);
  });

  testWidgets('בחירת מודל חדש מעדכנת נתיב בלי הורדה', (tester) async {
    final settings = FakeSettingsStore()..isOfflineMode = true;
    final downloads = FakeDownloads();
    final repository = buildRepository(
      root: root,
      settings: settings,
      backend: FakeBackend()..supportsLongLineWindows = true,
      download: downloads.call,
    );
    await pumpSemanticPanel(tester, repository: repository);
    await tester.tap(find.text('פרדס (ניסיוני)'));
    await tester.runAsync(
      () => waitFor(
        () => settings.modelChoice == SemanticModelChoice.pardesQa491,
      ),
    );
    await tester.pumpAndSettle();
    final paths = SemanticPaths(p.join(root.path, 'otzaria'))
        .forModel(SemanticModelChoice.pardesQa491);
    expect(semanticPathText(paths.modelDirectory), findsOneWidget);
    expect(downloads.urls, isEmpty);
  });

  testWidgets('בחירה ממתינה אינה מציגה תיקיית מודל שטרם הופעל', (tester) async {
    installModelFiles(root);
    final settings = FakeSettingsStore()
      ..modelChoice = SemanticModelChoice.pardesQa491;
    final repository = buildRepository(
      root: root,
      settings: settings,
      backend: FakeBackend()..vectors = installedV30,
    );
    await pumpSemanticPanel(tester, repository: repository);
    expect(repository.availability.phase, SemanticAvailabilityPhase.ready);
    final paths = SemanticPaths(p.join(root.path, 'otzaria'));
    expect(semanticPathText(paths.modelDirectory), findsOneWidget);
    expect(
      semanticPathText(
        paths.forModel(SemanticModelChoice.pardesQa491).modelDirectory,
      ),
      findsNothing,
    );
  });

  testWidgets('שינוי שורש או תיקיית מסד מרענן נתיבים בלי פתיחה מחדש', (
    tester,
  ) async {
    await Settings.setValue(
      SettingsRepository.keyLibraryPath,
      p.join(root.path, 'old', 'library'),
    );
    final repository = SemanticSearchRepository(
      backend: FakeBackend(),
      settings: FakeSettingsStore(),
      consent: () => FakeConsentStore(),
      isPlatformSupported: () => true,
    );
    await pumpSemanticPanel(tester, repository: repository);
    final old = p.join(root.path, 'old', 'library', kSemanticModelFolderName);
    expect(semanticPathText(old), findsOneWidget);
    await Settings.setValue(
      SettingsRepository.keyLibraryPath,
      p.join(root.path, 'new', 'library'),
    );
    await Settings.setValue(SettingsRepository.keyLibraryFolderName, 'ספרים');
    await tester.pumpAndSettle();
    expect(semanticPathText(old), findsNothing);
    expect(
      semanticPathText(
        p.join(root.path, 'new', 'library', 'ספרים', kSemanticModelFolderName),
      ),
      findsOneWidget,
    );
    expect(
      semanticPathText(p.join(root.path, 'new', 'vectors')),
      findsOneWidget,
    );
  });

  testWidgets('שגיאת פתרון נתיב מציגה ניסיון חוזר ואינה מציגה נתיב ישן', (
    tester,
  ) async {
    var failing = true;
    final repository = SemanticSearchRepository(
      backend: FakeBackend(),
      settings: FakeSettingsStore(),
      consent: () => FakeConsentStore(),
      isPlatformSupported: () => true,
      paths: () async {
        if (failing) throw const FileSystemException('test');
        return SemanticPaths(root.path);
      },
    );
    await pumpSemanticPanel(tester, repository: repository);
    expect(find.text('לא ניתן לטעון את המיקום'), findsOneWidget);
    failing = false;
    await tester.tap(
      find
          .descendant(
            of: find.byType(SemanticDataPanel),
            matching: find.text('נסה שוב'),
          )
          .last,
    );
    await tester.pumpAndSettle();
    expect(
      semanticPathText(SemanticPaths(root.path).modelDirectory),
      findsOneWidget,
    );
    expect(find.text('לא ניתן לטעון את המיקום'), findsNothing);
  });

  for (final variant in ['light', 'dark', 'white']) {
    for (final width in [360.0, 900.0]) {
      testWidgets('נתיבים ארוכים ב־$variant, רוחב $width וטקסט מוגדל', (
        tester,
      ) async {
        final cs = ColorScheme.fromSeed(
          seedColor: Colors.blue,
          brightness: variant == 'dark' ? Brightness.dark : Brightness.light,
        );
        final theme = AppThemeData.light(
          cs,
          compactMenuMode: false,
          variant: variant == 'white'
              ? AppThemeVariant.white
              : AppThemeVariant.standard,
        ).copyWith(platform: TargetPlatform.windows);
        final repository = buildRepository(
          root: Directory(
            p.join(root.path, 'תיקיית נתונים עם שם ארוך', 'x' * 100),
          ),
        );
        await pumpSemanticPanel(
          tester,
          repository: repository,
          width: width,
          scale: 1.3,
          theme: theme,
        );
        expect(
          find.byKey(const ValueKey('semantic-data-model-folder')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('semantic-data-vectors-folder')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('כותרות המיקומים ופעולות הפתיחה מתורגמות לאנגלית', (
    tester,
  ) async {
    await pumpSemanticPanel(
      tester,
      repository: buildRepository(root: root),
      language: SettingsLanguage.english,
    );
    expect(find.text('Search model folder'), findsOneWidget);
    expect(find.text('Search data folder'), findsOneWidget);
    expect(find.text('Open Folder'), findsNWidgets(2));
  });
}
