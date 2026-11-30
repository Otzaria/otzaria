import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/tools/biographies/models/biography.dart';
import 'package:otzaria/tools/biographies/widgets/biography_card.dart';

import '../support/golden_fonts.dart';

const _examples = [
  // Source fields from the public v0.3.1 bundle; the complete-date entry is a
  // deliberately labelled synthetic example, not a claimed historical date.
  Biography(
    id: 'Q723557',
    name: 'שמואל',
    born: LifeEvent(gregorian: '165 (או: 160) (או: 177)', place: 'נהרדעא'),
  ),
  Biography(
    id: 'Q958426',
    name: 'רבי יוסף אבן צדיק',
    born: LifeEvent(gregorian: 'בערך 1075 (או: 1075)', place: 'קורדובה'),
  ),
  Biography(
    id: 'full-date-fixture',
    name: 'דוגמת תאריך מלא',
    born: LifeEvent(gregorian: '2024-10-03'),
  ),
];

void main() {
  final capturePhase =
      Platform.environment['OTZARIA_BIOGRAPHY_DATE_CAPTURE_PHASE'];
  if (capturePhase != null &&
      capturePhase != 'before' &&
      capturePhase != 'after') {
    throw StateError('Capture phase must be before or after.');
  }
  final before = capturePhase == 'before';
  setUpAll(() async {
    final root = AppPaths.debugProfileDataRootPath;
    expect(root, isNotNull);
    expect(root, startsWith(Directory.systemTemp.path));
    expect(root, contains('otzaria_test_data_'));
    expect(await Directory(root!).exists(), isTrue);
    debugPrint('CAPTURE_ISOLATED_PROFILE=$root');
    await loadGoldenFonts();
  });

  for (final mode in ['light', 'dark', 'white']) {
    for (final width in [360.0, 1200.0]) {
      for (final scale in [1.0, 1.3]) {
        testWidgets('biography dates fit RTL $mode $width scale $scale', (
          tester,
        ) async {
          final previousPlatform = debugDefaultTargetPlatformOverride;
          debugDefaultTargetPlatformOverride = TargetPlatform.windows;
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 900);
          addTearDown(tester.view.reset);
          try {
            final scheme = AppThemeData.createColorScheme(
              mode == 'white'
                  ? AppSeedColors.white
                  : AppSeedColors.defaultLight,
              mode == 'dark' ? Brightness.dark : Brightness.light,
            );
            final theme = mode == 'dark'
                ? AppThemeData.dark(scheme, compactMenuMode: false)
                : AppThemeData.light(
                    scheme,
                    compactMenuMode: false,
                    variant: mode == 'white'
                        ? AppThemeVariant.white
                        : AppThemeVariant.standard,
                  );
            final captureKey = GlobalKey();
            await tester.pumpWidget(
              MaterialApp(
                theme: theme,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: Directionality(
                    textDirection: TextDirection.rtl,
                    child: RepaintBoundary(key: captureKey, child: child!),
                  ),
                ),
                home: Scaffold(
                  body: SingleChildScrollView(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final example in _examples)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: BiographyCard(biography: example),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            final events = tester
                .renderObjectList<RenderParagraph>(find.byType(RichText))
                .where(
                  (paragraph) =>
                      paragraph.text.toPlainText().startsWith('נולד  '),
                )
                .toList();
            expect(events, hasLength(3));
            for (var index = 0; index < events.length; index++) {
              final paragraph = events[index];
              final displayed = paragraph.text.toPlainText();
              expect(displayed, contains(_examples[index].born!.gregorian!));
              expect(displayed.contains('עברית מחושבת'), !before);
              expect(paragraph.didExceedMaxLines, isFalse);
              expect(paragraph.maxLines, isNull);
              final rect =
                  paragraph.localToGlobal(Offset.zero) & paragraph.size;
              expect(rect.left, greaterThanOrEqualTo(0));
              expect(rect.right, lessThanOrEqualTo(width));
              expect(rect.bottom, lessThanOrEqualTo(900));
            }
            if (capturePhase != null) {
              await tester.runAsync(() async {
                final boundary =
                    captureKey.currentContext!.findRenderObject()!
                        as RenderRepaintBoundary;
                final image = await boundary.toImage(pixelRatio: 1);
                try {
                  final bytes = await image.toByteData(
                    format: ui.ImageByteFormat.png,
                  );
                  final folder = Directory('build/issue6433-visual');
                  await folder.create(recursive: true);
                  await File(
                    '${folder.path}/$capturePhase-$mode-${width.toInt()}-x$scale.png',
                  ).writeAsBytes(bytes!.buffer.asUint8List());
                } finally {
                  image.dispose();
                }
              });
            }
            await tester.pumpWidget(const SizedBox.shrink());
          } finally {
            debugDefaultTargetPlatformOverride = previousPlatform;
          }
        });
      }
    }
  }
}
