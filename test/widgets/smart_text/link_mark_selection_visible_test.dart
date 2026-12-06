import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/utils/source_text_highlight.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

const _text = 'ואם הלוה אומר שפרע לו בפני עדים ויש לו עדים';
const _marked = 'שפרע לו בפני עדים';

/// #6756: הדגשת טקסט מקישור (markText) היא רקע של ספאן, ובחירה מעליה צריכה
/// להיראות כמו בחירה מעל הדגשת סעיף שלם — הבחירה מעל רקע ההדגשה.
void main() {
  for (final brightness in Brightness.values) {
    testWidgets('בחירה נראית מעל הדגשת טקסט מקישור: $brightness (#6756)', (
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
      final scheme = AppThemeData.createColorScheme(
        dark ? AppSeedColors.defaultDark : AppSeedColors.defaultLight,
        brightness,
      );
      final theme = dark
          ? AppThemeData.dark(scheme, compactMenuMode: false)
          : AppThemeData.light(scheme, compactMenuMode: false);
      const background = Colors.white;
      final start = _text.indexOf(_marked);
      // אותו מסלול כמו buildReaderLineSpec לקישור עם טווח (m=).
      final settings = RenderSettings(
        fontFamily: 'NotoRashiHebrew',
        fontSize: 22,
        fontWeight: FontWeight.normal,
        highlightYellowBackground: true,
        sourceHighlight: SourceTextHighlight(
          source: _text,
          start: start,
          end: start + _marked.length,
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
                            text: _text,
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
      final markStart = plain.indexOf(_marked);
      expect(markStart, greaterThanOrEqualTo(0));
      final box = paragraph
          .getBoxesForSelection(
            TextSelection(
              baseOffset: markStart,
              extentOffset: markStart + _marked.length,
            ),
            boxHeightStyle: ui.BoxHeightStyle.tight,
          )
          .first
          .toRect();
      // בפינת התיבה אין גליף, כך שהפיקסל מודד רקע בלבד.
      final probe = paragraph.localToGlobal(
        box.topLeft + const Offset(2, 2),
        ancestor: boundary,
      );
      Future<Color> pixel() async {
        final color = await tester.runAsync(() async {
          final image = await boundary.toImage();
          final bytes = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          final offset =
              (probe.dy.round() * image.width + probe.dx.round()) * 4;
          final result = Color.fromARGB(
            bytes.getUint8(offset + 3),
            bytes.getUint8(offset),
            bytes.getUint8(offset + 1),
            bytes.getUint8(offset + 2),
          );
          image.dispose();
          return result;
        });
        return color!;
      }

      final mark = AppSurfaces.permanentMark(scheme);
      final unselected = await pixel();
      expect(
        _distance(unselected, Color.alphaBlend(mark, background)),
        lessThanOrEqualTo(3),
        reason: 'ההדגשה עצמה לא משתנה',
      );

      tester
          .state<SelectionAreaState>(find.byType(SelectionArea))
          .selectableRegion
          .selectAll();
      await tester.pumpAndSettle();
      expect(paragraph.selections, isNotEmpty);
      final selected = await pixel();
      // כמו בהדגשת סעיף: הבחירה מצוירת מעל רקע ההדגשה.
      final selection =
          DefaultSelectionStyle.of(
            tester.element(find.byWidgetPredicate((w) => w is RichText)),
          ).selectionColor ??
          DefaultSelectionStyle.defaultColor;
      final expected = Color.alphaBlend(
        selection,
        Color.alphaBlend(mark, background),
      );
      expect(
        _distance(selected, expected),
        lessThanOrEqualTo(3),
        reason: 'selected=$selected expected=$expected',
      );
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
