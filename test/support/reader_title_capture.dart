import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/utils/text/ref_helper.dart';
import 'package:otzaria/widgets/misc/app_selection_area.dart';
import 'package:path/path.dart' as p;

import 'golden_fonts.dart';

typedef CaptureTitlePump = Future<void> Function(
  WidgetTester tester, {
  required String bookTitle,
  required String currentTitle,
  required List<TocEntry> tableOfContents,
  required Size size,
  required ThemeData theme,
  required GlobalKey captureKey,
  required double textScale,
});

void registerReaderTitleCaptures(CaptureTitlePump pump) {
  final destination = Platform.environment['ISSUE6447_CAPTURE_OUTPUT'];
  if (destination == null) return;
  final phase = Platform.environment['ISSUE6447_CAPTURE_PHASE'];
  if (!['before', 'after'].contains(phase)) {
    throw StateError('An explicit before/after capture phase is required.');
  }
  setUpAll(() async {
    await loadGoldenFonts();
    await (FontLoader(AppFonts.defaultFont)
          ..addFont(rootBundle.load('fonts/FrankRuehlCLM-Medium.ttf'))
          ..addFont(rootBundle.load('fonts/FrankRuehlCLM-Bold.ttf')))
        .load();
  });

  for (final variant in [
    (name: 'light', dark: false, seed: AppSeedColors.defaultLight),
    (name: 'dark', dark: true, seed: AppSeedColors.defaultDark),
    (name: 'white', dark: false, seed: AppSeedColors.white),
  ]) {
    for (final width in [360.0, 1200.0]) {
      testWidgets('issue6447 capture $phase ${variant.name} ${width.toInt()}', (
        tester,
      ) async {
        final previousShadows = debugDisableShadows;
        final previousPlatform = debugDefaultTargetPlatformOverride;
        final previousHitTests = WidgetController.hitTestWarningShouldBeFatal;
        debugDisableShadows = false;
        debugDefaultTargetPlatformOverride = goldenPlatform;
        WidgetController.hitTestWarningShouldBeFatal = true;
        TestGesture? hover;
        try {
          const bookTitle = 'שערי ישר חלק א - ב';
          const headings = [
            bookTitle,
            bookTitle,
            'שער ב הלכות החזקות',
            'פרק ה',
          ];
          final toc = _chain(headings);
          final raw = refFromTocList(0, toc);
          final expected = phase == 'before'
              ? raw
              : '$bookTitle, שער ב הלכות החזקות, פרק ה';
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
          await pump(
            tester,
            bookTitle: bookTitle,
            currentTitle: raw,
            tableOfContents: toc,
            size: Size(width, 620),
            theme: theme.copyWith(
              platform: goldenPlatform,
              textTheme: theme.textTheme.apply(fontFamily: goldenUiFontFamily),
            ),
            captureKey: key,
            textScale: 1.3,
          );
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull);
          expect(headingPathFromTocList(0, toc), headings);
          final title = find.descendant(
            of: find.byType(AppSelectionArea),
            matching: find.byType(Text),
          );
          final titleWidgets = tester.widgetList<Text>(title).toList();
          expect(titleWidgets, isNotEmpty);
          expect(
            titleWidgets
                .map((text) => text.semanticsLabel ?? text.data ?? '')
                .join(),
            expected,
          );
          expect(titleWidgets.first.style?.fontFamily, goldenUiFontFamily);
          final tooltip = find.byWidgetPredicate(
            (widget) => widget is Tooltip && widget.message == expected,
          );
          final tooltipAvailable = tooltip.evaluate().isNotEmpty;
          if (tooltipAvailable) {
            hover = await tester.createGesture(kind: PointerDeviceKind.mouse);
            await hover.addPointer(location: Offset(width - 2, 610));
            await hover.moveTo(tester.getCenter(title.first));
            await tester.pump(const Duration(seconds: 1));
            await tester.pump(const Duration(milliseconds: 250));
            expect(find.text(expected), findsWidgets);
          }
          expect(tester.takeException(), isNull);
          final fonts = [
            for (final family in [goldenUiFontFamily, AppFonts.defaultFont])
              for (final weight in [FontWeight.normal, FontWeight.bold])
                _fontWitness(family, weight),
          ];
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final filename = '$phase-${variant.name}-${width.toInt()}';
          await tester.runAsync(() async {
            final image = await boundary.toImage();
            try {
              final rgba = (await image.toByteData(
                format: ui.ImageByteFormat.rawRgba,
              ))!;
              var transparentPixels = 0;
              for (var offset = 3; offset < rgba.lengthInBytes; offset += 4) {
                if (rgba.getUint8(offset) != 255) transparentPixels++;
              }
              expect(
                transparentPixels,
                0,
                reason: 'The existing Scaffold is inside the capture.',
              );
              final png = (await image.toByteData(
                format: ui.ImageByteFormat.png,
              ))!;
              final output = Directory(destination);
              await output.create(recursive: true);
              await File(p.join(destination, '$filename.png'))
                  .writeAsBytes(png.buffer.asUint8List());
              final root = AppPaths.debugProfileDataRootPath!;
              await File(p.join(destination, '$filename.json')).writeAsString(
                const JsonEncoder.withIndent('  ').convert({
                  'phase': phase,
                  'theme': variant.name,
                  'width': width,
                  'height': 620,
                  'textScale': 1.3,
                  'direction': 'rtl',
                  'referencePlatform': goldenPlatform.name,
                  'rawReference': raw,
                  'displayReference': expected,
                  'tooltipShown': tooltipAvailable,
                  'transparentPixels': transparentPixels,
                  'fonts': fonts,
                  'profileRoot': root,
                  'databasePath': DatabaseConstants.getDatabasePath(),
                  'perBookSettingsPath':
                      await AppPaths.getPerBookSettingsPath(),
                }),
              );
            } finally {
              image.dispose();
            }
          });
        } finally {
          if (hover != null) await hover.removePointer();
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          debugDisableShadows = previousShadows;
          debugDefaultTargetPlatformOverride = previousPlatform;
          WidgetController.hitTestWarningShouldBeFatal = previousHitTests;
        }
      });
    }
  }
}

List<TocEntry> _chain(List<String> headings) {
  TocEntry? parent;
  final roots = <TocEntry>[];
  for (var i = 0; i < headings.length; i++) {
    final entry = TocEntry(
      text: headings[i],
      index: 0,
      level: i + 1,
      parent: parent,
    );
    (parent?.children ?? roots).add(entry);
    parent = entry;
  }
  return roots;
}

Map<String, Object> _fontWitness(String family, FontWeight weight) {
  double width(String? fontFamily) {
    final painter = TextPainter(
      text: TextSpan(
        text: 'שערי ישר אבג iW',
        style: TextStyle(
          fontFamily: fontFamily,
          fontSize: 22,
          fontWeight: weight,
        ),
      ),
      textDirection: TextDirection.rtl,
    )..layout();
    final result = painter.width;
    painter.dispose();
    return result;
  }

  final actual = width(family);
  final fallback = width(null);
  expect(actual, greaterThan(0));
  expect(
    actual,
    isNot(closeTo(fallback, 0.5)),
    reason: '$family must use the bundled font.',
  );
  return {
    'family': family,
    'weight': weight.value,
    'width': actual,
    'fallbackWidth': fallback,
  };
}
