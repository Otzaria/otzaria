import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:path/path.dart' as p;

import 'golden_fonts.dart';
import 'source_heading_fixture.dart';

void main() {
  final destination = Platform.environment['ISSUE6293_CAPTURE_OUTPUT'];
  if (destination == null) return;
  final phase = Platform.environment['ISSUE6293_CAPTURE_PHASE'];
  if (!['before', 'after'].contains(phase)) {
    throw StateError('An explicit before/after phase is required.');
  }
  setUpAll(() async {
    await loadGoldenFonts();
    await loadSourceHeadingFonts();
  });
  for (final variant in [
    (name: 'light', dark: false, seed: AppSeedColors.defaultLight),
    (name: 'dark', dark: true, seed: AppSeedColors.defaultDark),
    (name: 'white', dark: false, seed: AppSeedColors.white),
  ]) {
    for (final width in [360.0, 1200.0]) {
      testWidgets('issue6293 capture $phase ${variant.name} ${width.toInt()}', (
        tester,
      ) async {
        final previousShadows = debugDisableShadows;
        final previousPlatform = debugDefaultTargetPlatformOverride;
        debugDisableShadows = false;
        debugDefaultTargetPlatformOverride = goldenPlatform;
        try {
          assertSourceHeadingIsolation();
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 800);
          final key = GlobalKey();
          final scheme = AppThemeData.createColorScheme(
            variant.seed,
            variant.dark ? Brightness.dark : Brightness.light,
          );
          final theme = AppThemeData.light(
            scheme,
            compactMenuMode: true,
            variant: AppThemeVariant.ofSeed(variant.seed),
          );
          await tester.pumpWidget(
            MaterialApp(
              theme: theme.copyWith(
                platform: goldenPlatform,
                textTheme: theme.textTheme.apply(
                  fontFamily: goldenUiFontFamily,
                ),
              ),
              home: Directionality(
                textDirection: TextDirection.rtl,
                child: MediaQuery(
                  data: MediaQueryData(
                    size: Size(width, 800),
                    textScaler: const TextScaler.linear(1.3),
                  ),
                  child: RepaintBoundary(
                    key: key,
                    child: Scaffold(
                      body: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final renderer in [
                              SourceHeadingRenderer.fast,
                              SourceHeadingRenderer.continuous,
                            ]) ...[
                              Text(
                                renderer == SourceHeadingRenderer.fast
                                    ? 'תצוגת קטע'
                                    : 'טקסט רציף',
                                style: theme.textTheme.titleMedium!.copyWith(
                                  fontFamily: goldenUiFontFamily,
                                ),
                              ),
                              const SizedBox(height: 14),
                              SelectionArea(
                                child: sourceHeadingReader(
                                  renderer,
                                  key: ValueKey(renderer.name),
                                  html: sourceHeadingPreservationHtml,
                                  onLink: (_) {},
                                ),
                              ),
                              const SizedBox(height: 40),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          for (final renderer in ['fast', 'continuous']) {
            final scope = find.byKey(ValueKey(renderer));
            expect(
              sourceHeadingParagraph(
                tester,
                sourceHeadingText,
                scope: scope,
              ).text.toPlainText(),
              sourceHeadingPreservationPlain,
            );
            expect(
              sourceHeadingStyleAt(
                tester,
                sourceHeadingText,
                scope: scope,
              ).color,
              phase == 'after' ? scheme.onSurfaceVariant : scheme.onSurface,
            );
          }
          final witness = sourceHeadingFontWitness();
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final name = '$phase-${variant.name}-${width.toInt()}';
          await tester.runAsync(() async {
            final image = await boundary.toImage();
            try {
              final rgba = (await image.toByteData(
                format: ui.ImageByteFormat.rawRgba,
              ))!;
              var transparent = 0;
              for (var i = 3; i < rgba.lengthInBytes; i += 4) {
                if (rgba.getUint8(i) != 255) transparent++;
              }
              expect(
                transparent,
                0,
                reason: 'The capture includes the existing Scaffold surface.',
              );
              final png = (await image.toByteData(
                format: ui.ImageByteFormat.png,
              ))!;
              await Directory(destination).create(recursive: true);
              await File(p.join(destination, '$name.png'))
                  .writeAsBytes(png.buffer.asUint8List());
              await File(p.join(destination, '$name.json')).writeAsString(
                const JsonEncoder.withIndent('  ').convert({
                  'phase': phase,
                  'theme': variant.name,
                  'width': width,
                  'height': 800,
                  'textScale': 1.3,
                  'direction': 'rtl',
                  'renderers': [
                    'SmartText fast path',
                    'ContinuousReadingParagraph',
                  ],
                  'scope': 'Isolated real render components with neutral source markup.',
                  'sourceHtml': sourceHeadingPreservationHtml,
                  'plainText': sourceHeadingPreservationPlain,
                  'fonts': witness,
                  'profileRoot': AppPaths.debugProfileDataRootPath,
                  'transparentPixels': transparent,
                }),
              );
            } finally {
              image.dispose();
            }
          });
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          debugDisableShadows = previousShadows;
          debugDefaultTargetPlatformOverride = previousPlatform;
        }
      });
    }
  }
}
