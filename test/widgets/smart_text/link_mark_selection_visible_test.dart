import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/utils/source_text_highlight.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_surface_colors.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/selection_fill_text.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

const _text = 'ואם הלוה אומר שפרע לו בפני עדים ויש לו עדים';
const _marked = 'שפרע לו בפני עדים';

void main() {
  const splitCluster = 'אַ';
  const cases = [
    (
      Brightness.light,
      AppSeedColors.defaultLight,
      _text,
      _text,
      _marked,
      _marked,
    ),
    (
      Brightness.dark,
      AppSeedColors.defaultDark,
      _text,
      _text,
      _marked,
      _marked,
    ),
    (Brightness.dark, AppSeedColors.white, _text, _text, _marked, _marked),
    (
      Brightness.dark,
      AppSeedColors.white,
      'לפני <u>א</u>ַב אחרי',
      'לפני אַב אחרי',
      'אַב',
      splitCluster,
    ),
  ];
  for (final (brightness, seed, source, plainText, marked, probeText)
      in cases) {
    final label = '$brightness/$seed/$probeText';
    testWidgets('בחירה מעל סימון קישור שומרת על הגליפים: $label (#6756)', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final loader = FontLoader('NotoRashiHebrew')
          ..addFont(
            Future.value(
              ByteData.sublistView(
                await File(
                  'fonts/NotoRashiHebrew-VariableFont_wght.ttf',
                ).readAsBytes(),
              ),
            ),
          );
        await loader.load();
      });
      final dark = brightness == Brightness.dark;
      final scheme = AppThemeData.createColorScheme(seed, brightness);
      final theme = dark
          ? AppThemeData.dark(scheme, compactMenuMode: false)
          : AppThemeData.light(scheme, compactMenuMode: false);
      final background = theme.extension<AppSurfaceColors>()!.readerBackground;
      final start = plainText
          .substring(0, plainText.indexOf(marked))
          .characters
          .length;
      // אותו מסלול כמו buildReaderLineSpec לקישור עם טווח (m=).
      final settings = RenderSettings(
        fontFamily: 'NotoRashiHebrew',
        fontSize: 22,
        fontWeight: FontWeight.normal,
        highlightYellowBackground: true,
        sourceHighlight: SourceTextHighlight(
          source: source,
          start: start,
          end: start + marked.characters.length,
        ),
      );
      final key = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: Align(
                alignment: Alignment.topRight,
                child: RepaintBoundary(
                  key: key,
                  child: SizedBox(
                    width: 700,
                    height: 110,
                    child: ColoredBox(
                      color: background,
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: SelectionArea(
                          child: SmartTextWidget(
                            text: source,
                            settings: settings,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final paragraph = tester.renderObject<RenderParagraph>(
        find.byWidgetPredicate((w) => w is RichText),
      );
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(key),
      );
      final plain = paragraph.text.toPlainText();
      expect(plain, plainText);
      final markStart = plain.indexOf(probeText);
      expect(markStart, greaterThanOrEqualTo(0));
      if (probeText == splitCluster) {
        for (var i = markStart; i < markStart + splitCluster.length; i++) {
          expect(
            glyphBoxesForSelection(
              paragraph,
              TextSelection(baseOffset: i, extentOffset: i + 1),
            ),
            isEmpty,
          );
        }
      }
      final boxes = glyphBoxesForSelection(
        paragraph,
        TextSelection(
          baseOffset: markStart,
          extentOffset: markStart + probeText.length,
        ),
      );
      expect(boxes, isNotEmpty);
      final probe = boxes
          .map((box) => box.toRect())
          .reduce((a, b) => a.expandToInclude(b))
          .shift(paragraph.localToGlobal(Offset.zero, ancestor: boundary));
      final unmarkedProbe =
          glyphBoxesForSelection(
            paragraph,
            const TextSelection(baseOffset: 0, extentOffset: 2),
          ).first.toRect().shift(
            paragraph.localToGlobal(Offset.zero, ancestor: boundary),
          );
      Future<List<Color>> pixels([Rect? sample]) async {
        final area = sample ?? probe;
        final colors = await tester.runAsync(() async {
          const scale = 3.0;
          final image = await boundary.toImage(pixelRatio: scale);
          final bytes = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          Color pixel(int x, int y) {
            final offset = (y * image.width + x) * 4;
            return Color.fromARGB(
              bytes.getUint8(offset + 3),
              bytes.getUint8(offset),
              bytes.getUint8(offset + 1),
              bytes.getUint8(offset + 2),
            );
          }

          final top = (area.top * scale).ceil();
          final bottom = (area.bottom * scale).floor();
          final left = (area.left * scale).ceil();
          final right = (area.right * scale).floor();
          final result = [
            for (var y = top; y < bottom; y++)
              for (var x = left; x < right; x++) pixel(x, y),
          ];
          image.dispose();
          return result;
        });
        return colors!;
      }

      void expectNoOffscreenClip() {
        final layers = boundary.debugLayer!.depthFirstIterateChildren();
        expect(
          layers.whereType<ClipRectLayer>().where(
            (layer) => layer.clipBehavior == Clip.antiAliasWithSaveLayer,
          ),
          isEmpty,
        );
      }

      expectNoOffscreenClip();
      final canvas = TestRecordingCanvas();
      paragraph.paint(TestRecordingPaintingContext(canvas), Offset.zero);
      expect(
        canvas.invocations.map((call) => call.invocation.memberName),
        isNot(contains(#saveLayer)),
      );
      final mark = AppSurfaces.permanentMark(scheme);
      final markOnBackground = Color.alphaBlend(mark, background);
      final foreground = AppSurfaces.onPermanentMark(scheme);
      final unselected = await pixels();
      final unmarked = await pixels(unmarkedProbe);
      final unmarkedBackgroundIndex = unmarked.indexWhere(
        (color) => _distance(color, background) <= 3,
      );
      expect(unmarkedBackgroundIndex, isNonNegative);
      final backgroundIndex = unselected.indexWhere(
        (color) => _distance(color, markOnBackground) <= 3,
      );
      final glyphIndex = unselected.indexWhere(
        (color) => _distance(color, foreground) <= 3,
      );
      expect(backgroundIndex, isNonNegative, reason: 'נדרש פיקסל מרקע הסימון');
      expect(glyphIndex, isNonNegative, reason: 'נדרש פיקסל מגוף הגליף');

      final region = tester
          .state<SelectionAreaState>(find.byType(SelectionArea))
          .selectableRegion;
      region.selectAll();
      await tester.pumpAndSettle();
      expect(paragraph.selections, isNotEmpty);
      expectNoOffscreenClip();
      final selected = await pixels();
      final selection =
          DefaultSelectionStyle.of(
            tester.element(find.byWidgetPredicate((w) => w is RichText)),
          ).selectionColor ??
          DefaultSelectionStyle.defaultColor;
      final expected = Color.alphaBlend(selection, markOnBackground);
      final ratio =
          (foreground.computeLuminance() + 0.05) /
          (expected.computeLuminance() + 0.05);
      final needsMask = ratio > 1 / 4.5 && ratio < 4.5;
      final selectionCanvas = TestRecordingCanvas();
      paragraph.paint(
        TestRecordingPaintingContext(selectionCanvas),
        Offset.zero,
      );
      final layerBounds = selectionCanvas.invocations
          .where((call) => call.invocation.memberName == #saveLayer)
          .map((call) => call.invocation.positionalArguments.first as Rect);
      if (needsMask) {
        final selectionBounds = paragraph.selections
            .expand(paragraph.getBoxesForSelection)
            .map((box) => box.toRect())
            .reduce((a, b) => a.expandToInclude(b));
        expect(layerBounds, [selectionBounds]);
        expect(
          (selected[glyphIndex].computeLuminance() + 0.05) /
              (selected[backgroundIndex].computeLuminance() + 0.05),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _distance(selected[backgroundIndex], markOnBackground),
          greaterThan(3),
          reason: 'הבחירה נשארת גלויה מעל הסימון',
        );
      } else {
        expect(layerBounds, isEmpty);
        expect(
          _distance(selected[backgroundIndex], expected),
          lessThanOrEqualTo(3),
          reason: 'צבע הבחירה מצויר מעל רקע הסימון',
        );
      }
      final selectedUnmarked = await pixels(unmarkedProbe);
      expect(
        _distance(
          selectedUnmarked[unmarkedBackgroundIndex],
          Color.alphaBlend(selection, background),
        ),
        lessThanOrEqualTo(3),
        reason: 'אזור מחוץ לסימון שומר על צבע הבחירה הרגיל',
      );
      expect(
        _distance(selected[glyphIndex], unselected[glyphIndex]),
        lessThanOrEqualTo(3),
        reason: 'צבע הגליף נשמר בזמן הבחירה',
      );
      region.clearSelection();
      await tester.pumpAndSettle();
      expectNoOffscreenClip();
      expect(await pixels(), unselected);
    });
  }
  for (final overflow in [TextOverflow.clip, TextOverflow.fade]) {
    testWidgets('סימון מקישור שומר על הפריסה סביב WidgetSpan: $overflow', (
      tester,
    ) async {
      final scheme = AppThemeData.createColorScheme(
        AppSeedColors.white,
        Brightness.dark,
      );
      final theme = AppThemeData.dark(scheme, compactMenuMode: false);
      final selection = AppThemeData.textSelection(scheme);
      final key = GlobalKey();
      final text = TextSpan(
        style: TextStyle(
          fontSize: 20,
          color: AppSurfaces.onPermanentMark(scheme),
        ),
        children: [
          const TextSpan(text: 'before '),
          const WidgetSpan(
            alignment: ui.PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: Text('W', style: TextStyle(fontSize: 28)),
          ),
          TextSpan(
            text: ' marked text',
            style: TextStyle(
              backgroundColor: AppSurfaces.permanentMark(scheme),
            ),
          ),
        ],
      );

      Future<void> pumpParagraph({required bool fill}) => tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            backgroundColor: theme
                .extension<AppSurfaceColors>()!
                .readerBackground,
            body: Align(
              alignment: Alignment.topLeft,
              child: RepaintBoundary(
                key: key,
                child: SizedBox(
                  width: 170,
                  height: overflow == TextOverflow.fade ? 38 : null,
                  child: SelectionArea(
                    child: Builder(
                      builder: (context) => fill
                          ? SelectionFillRichText(
                              text: text,
                              overflow: overflow,
                              selectionRegistrar: SelectionContainer.maybeOf(
                                context,
                              ),
                              selectionColor: selection,
                            )
                          : RichText(
                              text: text,
                              overflow: overflow,
                              selectionRegistrar: SelectionContainer.maybeOf(
                                context,
                              ),
                              selectionColor: selection,
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      Future<Uint8List> pixels() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(key),
        );
        return (await tester.runAsync(() async {
          final image = await boundary.toImage();
          try {
            final data = await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            );
            return data!.buffer.asUint8List();
          } finally {
            image.dispose();
          }
        }))!;
      }

      await pumpParagraph(fill: false);
      final reference = await pixels();
      final childPosition = tester.getTopLeft(find.text('W'));
      await pumpParagraph(fill: true);
      final paragraph = tester.renderObject<RenderParagraph>(
        find.byType(SelectionFillRichText),
      );
      expect(paragraph.debugHasOverflowShader, overflow == TextOverflow.fade);
      expect(tester.getTopLeft(find.text('W')), childPosition);
      final marked = await pixels();
      expect(marked.length, reference.length);
      final differentPixels = [
        for (var i = 0; i < reference.length; i++)
          if ((reference[i] - marked[i]).abs() > 3) i ~/ 4,
      ];
      expect(differentPixels, isEmpty);
      tester
          .state<SelectionAreaState>(find.byType(SelectionArea))
          .selectableRegion
          .selectAll();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('W')), childPosition);
      expect(await pixels(), isNot(marked));
    });
  }
}

double _distance(Color a, Color b) =>
    [
      (a.r - b.r).abs(),
      (a.g - b.g).abs(),
      (a.b - b.b).abs(),
    ].reduce((x, y) => x > y ? x : y) *
    255;
