import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_surface_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/selection_fill_text.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

// #8484: מרקר של Word בספר אישי (docx_to_otzaria כותב אותו כ-background-color)
// אטום, ורקע של ספאן מצויר עם הגליפים — מעל הבחירה. הבחירה צריכה להיראות
// עליו, כמו מעל הסימון מקישור (#6756).
const _word = 'מודגש';
const _source =
    'טקסט לפני <span style="background-color:yellow">$_word</span> ואחרי';

void main() {
  const cases = [
    (Brightness.light, AppSeedColors.defaultLight),
    (Brightness.dark, AppSeedColors.defaultDark),
    (Brightness.dark, AppSeedColors.white),
  ];
  for (final (brightness, seed) in cases) {
    testWidgets('בחירה נראית מעל רקע מהספר: $brightness/$seed (#8484)', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final loader = FontLoader('NotoRashiHebrew')
          ..addFont(
            Future.value(
              ByteData.sublistView(
                await File('fonts/NotoRashiHebrew-VariableFont_wght.ttf')
                    .readAsBytes(),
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
                      child: const Padding(
                        padding: EdgeInsets.all(20),
                        child: SelectionArea(
                          child: SmartTextWidget(
                            text: _source,
                            settings: RenderSettings(
                              fontFamily: 'NotoRashiHebrew',
                              fontSize: 22,
                              fontWeight: FontWeight.normal,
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
      final start = plain.indexOf(_word);
      expect(start, isNonNegative);
      final probe =
          glyphBoxesForSelection(
                paragraph,
                TextSelection(
                  baseOffset: start,
                  extentOffset: start + _word.length,
                ),
              )
              .map((box) => box.toRect())
              .reduce((a, b) => a.expandToInclude(b))
              .shift(paragraph.localToGlobal(Offset.zero, ancestor: boundary));

      Future<int> yellowPixels() async {
        final count = await tester.runAsync(() async {
          const scale = 2.0;
          final image = await boundary.toImage(pixelRatio: scale);
          final bytes = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          var n = 0;
          for (
            var y = (probe.top * scale).ceil();
            y < (probe.bottom * scale).floor();
            y++
          ) {
            for (
              var x = (probe.left * scale).ceil();
              x < (probe.right * scale).floor();
              x++
            ) {
              final o = (y * image.width + x) * 4;
              if (bytes.getUint8(o) == 255 &&
                  bytes.getUint8(o + 1) == 255 &&
                  bytes.getUint8(o + 2) == 0) {
                n++;
              }
            }
          }
          image.dispose();
          return n;
        });
        return count!;
      }

      final before = await yellowPixels();
      expect(before, greaterThan(0), reason: 'המרקר מצויר כשאין בחירה');

      tester
          .state<SelectionAreaState>(find.byType(SelectionArea))
          .selectableRegion
          .selectAll();
      await tester.pumpAndSettle();
      expect(paragraph.selections, isNotEmpty);
      final canvas = TestRecordingCanvas();
      paragraph.paint(TestRecordingPaintingContext(canvas), Offset.zero);
      expect(
        canvas.invocations.map((call) => call.invocation.memberName),
        isNot(contains(#saveLayer)),
        reason: 'מרקר של הספר אינו זקוק למסכת הניגודיות של סימון קישור',
      );
      expect(
        await yellowPixels(),
        0,
        reason: 'הבחירה צריכה לצבוע את כל רקע המרקר',
      );
    });
  }
}
