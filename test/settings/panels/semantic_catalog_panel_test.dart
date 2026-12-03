import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/semantic_search/models/semantic_paths.dart';
import 'package:otzaria/semantic_search/repository/semantic_catalog_store.dart';
import 'package:otzaria/semantic_search/repository/semantic_search_repository.dart';
import 'package:otzaria/settings/panels/semantic_data_panel.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';

import '../../semantic_search/semantic_model_catalog_test.dart'
    show CatalogClient, catalogue;
import '../../semantic_search/semantic_test_support.dart';
import '../../support/golden_fonts.dart';

void main() {
  setUpAll(() async {
    await loadGoldenFonts();
    await (FontLoader(
      'Roboto',
    )..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'))).load();
  });

  for (final remote in [false, true]) {
    for (final width in [360.0, 820.0]) {
      for (final themeName in ['light', 'dark', 'white']) {
        testWidgets('catalog=$remote $width $themeName RTL text×1.3', (
          tester,
        ) async {
          final root = Directory.systemTemp.createTempSync('catalog_panel_');
          addTearDown(() => root.deleteSync(recursive: true));
          installModelFiles(root);
          final client = CatalogClient()..value = catalogue(empty: !remote);
          final repository = SemanticSearchRepository(
            backend: FakeBackend()
              ..vectors = installedV30
              ..supportsLongLineWindows = true,
            settings: FakeSettingsStore(),
            consent: () => FakeConsentStore(),
            paths: () async => SemanticPaths('${root.path}/otzaria'),
            identityLoader: (family) async => bundledModelJson(family),
            catalogClient: client,
            isPlatformSupported: () => true,
          );
          await tester.runAsync(() async {
            await SemanticCatalogStore(
              File('${root.path}/otzaria/semantic-model-catalog.json'),
              client,
            ).refresh();
            await repository.refresh();
          });
          final dark = themeName == 'dark';
          final white = themeName == 'white';
          final scheme = AppThemeData.createColorScheme(
            white ? AppSeedColors.white : AppSeedColors.defaultLight,
            dark ? Brightness.dark : Brightness.light,
          );
          final theme = dark
              ? AppThemeData.dark(scheme, compactMenuMode: false)
              : AppThemeData.light(
                  scheme,
                  compactMenuMode: false,
                  variant: white
                      ? AppThemeVariant.white
                      : AppThemeVariant.standard,
                );
          tester.view.physicalSize = Size(width, 1100);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final boundary = GlobalKey();
          await tester.pumpWidget(
            RepaintBoundary(
              key: boundary,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: theme,
                locale: const Locale('he', 'IL'),
                supportedLocales: const [Locale('he', 'IL')],
                localizationsDelegates: const [
                  GlobalMaterialLocalizations.delegate,
                  GlobalWidgetsLocalizations.delegate,
                  GlobalCupertinoLocalizations.delegate,
                ],
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: const TextScaler.linear(1.3)),
                  child: child!,
                ),
                home: Scaffold(
                  body: SingleChildScrollView(
                    child: SemanticDataPanel(
                      repository: repository,
                      platformSupported: true,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.runAsync(() => repository.refresh());
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('semantic-data-model')),
            findsNothing,
          );
          expect(
            find.byKey(const ValueKey('semantic-data-model-choice')),
            findsNothing,
          );
          expect(find.text('פרדס (ניסיוני)'), findsNothing);
          expect(tester.takeException(), isNull);
          const output = String.fromEnvironment('CATALOG_SCREENSHOTS');
          if (output.isNotEmpty && width == 820 && themeName == 'light') {
            await tester.runAsync(() async {
              final render =
                  boundary.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary;
              final image = await render.toImage();
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              final file = File('$output/${remote ? 'after' : 'before'}.png');
              await file.parent.create(recursive: true);
              await file.writeAsBytes(bytes!.buffer.asUint8List());
              image.dispose();
            });
          }
          await tester.pumpWidget(const SizedBox.shrink());
        }, variant: TargetPlatformVariant.only(goldenPlatform));
      }
    }
  }
}
