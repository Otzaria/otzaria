import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

// שורת הסיום מביצה לה ע״ב, lineIndex=1061 בספרייה v41.
const _hadran =
    '<br><br><big><strong>הֲדַרַן עֲלָךְ הַמֵּבִיא</strong></big><br>';
const _screenshot = String.fromEnvironment('ISSUE5471_SCREENSHOT');

Future<({double before, double after})> _spacing(
  WidgetTester tester, {
  String html = _hadran,
  double fontSize = 22,
  double scale = 1,
  bool removeNikud = false,
  bool forceHtml = false,
}) async {
  SmartTextWidget.debugForceHtmlWidget = forceHtml;
  addTearDown(() => SmartTextWidget.debugForceHtmlWidget = false);
  final settings = RenderSettings(
    fontSize: fontSize,
    lineHeight: 1.5,
    removeNikud: removeNikud,
    fontFamily: _screenshot.isEmpty ? null : AppFonts.defaultFont,
  );
  final surface = GlobalKey();
  await tester.pumpWidget(
    MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: 360,
                height:
                    _screenshot.isNotEmpty &&
                        fontSize == 18 &&
                        !removeNikud &&
                        !forceHtml
                    ? 260
                    : null,
                child: RepaintBoundary(
                  key: surface,
                  child: ColoredBox(
                    color: Colors.white,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: SelectionArea(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final (key, text) in [
                              ('previous', 'סיום הפרק הקודם'),
                              ('hadran', html),
                              ('next', 'תחילת הפרק הבא'),
                            ])
                              SmartTextWidget(
                                key: ValueKey(key),
                                text: text,
                                settings: settings,
                              ),
                          ],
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
  expect(tester.takeException(), isNull);
  if (_screenshot.isNotEmpty && fontSize == 18 && !removeNikud && !forceHtml) {
    await tester.runAsync(() async {
      final boundary =
          surface.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final capture = await boundary.toImage(pixelRatio: 2);
      final bytes = await capture.toByteData(format: ui.ImageByteFormat.png);
      await File(_screenshot).parent.create(recursive: true);
      await File(_screenshot).writeAsBytes(bytes!.buffer.asUint8List());
      capture.dispose();
    });
  }

  Rect visibleText(String key) {
    Rect? result;
    final paragraphs = tester.renderObjectList<RenderParagraph>(
      find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byWidgetPredicate((widget) => widget is RichText),
      ),
    );
    for (final paragraph in paragraphs) {
      final text = paragraph.text.toPlainText();
      for (var i = 0; i < text.length; i++) {
        if (!RegExp('[א-ת]').hasMatch(text[i])) continue;
        for (final box in paragraph.getBoxesForSelection(
          TextSelection(baseOffset: i, extentOffset: i + 1),
        )) {
          final rect = box.toRect().shift(paragraph.localToGlobal(Offset.zero));
          result = result?.expandToInclude(rect) ?? rect;
        }
      }
    }
    expect(result, isNotNull, reason: key);
    return result!;
  }

  final before = visibleText('previous');
  final end = visibleText('hadran');
  final after = visibleText('next');
  return (
    before: math.max(0.0, end.top - before.bottom),
    after: math.max(0.0, after.top - end.bottom),
  );
}

void main() {
  setUpAll(() async {
    if (_screenshot.isEmpty) return;
    await (FontLoader(AppFonts.defaultFont)
          ..addFont(rootBundle.load('fonts/FrankRuehlCLM-Medium.ttf'))
          ..addFont(rootBundle.load('fonts/FrankRuehlCLM-Bold.ttf')))
        .load();
  });
  for (final forceHtml in [false, true]) {
    for (final removeNikud in [false, true]) {
      for (final fontSize in [18.0, 28.0]) {
        testWidgets(
          'הדרן צמוד לפרק הקודם: html=$forceHtml ניקוד=$removeNikud גודל=$fontSize',
          (tester) async {
            final gap = await _spacing(
              tester,
              forceHtml: forceHtml,
              removeNikud: removeNikud,
              fontSize: fontSize,
              scale: 1.3,
            );
            expect(gap.after, greaterThan(gap.before + fontSize));
          },
        );
      }
    }
    for (final (source, html) in const [
      (
        'פסחים כא ע״א',
        '<br><br><big><strong>הַדְרָן עֲלָךְ אוֹר לְאַרְבָּעָה עָשָׂר'
            '<br><br></strong></big>',
      ),
      (
        'בבא קמא נה ע״א',
        '<br><big><strong>הֲדַרַן עֲלָךְ שׁוֹר שֶׁנָּגַח אֶת הַפָּרָה'
            '</big></strong>',
      ),
    ]) {
      testWidgets('ריווח הדרן מתוך הספרייה: $source html=$forceHtml', (
        tester,
      ) async {
        final gap = await _spacing(tester, html: html, forceHtml: forceHtml);
        expect(gap.after, greaterThan(gap.before + 22), reason: '$gap');
      });
    }
  }

  testWidgets('מעברי שורה רגילים וציטוט הדרן בפירוש אינם משתנים', (
    tester,
  ) async {
    for (final text in [
      'כותרת אחרת',
      'פירוש המילים הדרן עלך המביא',
      '״הדרן עלך המביא״',
    ]) {
      final gap = await _spacing(
        tester,
        html: '<br><br><big><strong>$text</strong></big><br>',
      );
      expect(gap.before, greaterThan(gap.after + 22));
    }
  });
}
