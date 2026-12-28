import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/view/widgets/continuous_reading_paragraph.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/selection_fill_text.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';
import 'package:otzaria/widgets/smart_text/tur_seif_gap_fit.dart';

// #4394 (סבב ז): ההקטנה בפריסה של הרווח שלפני אות הסעיף בטור נעשית בתוך
// _RenderSelectionFillParagraph, שמצייר את כל הטקסט בקורא. כאן: פסקה בלי תג
// אינה משתנה כלל; הבחירה נשמרת בבנייה מחדש ובשינוי רוחב; הסימון הקבוע
// (רקע מסומן) אינו מפריע; ובכל רוחב אות שפותחת שורה עומדת בשוליים.

const double _fontSize = 25;
const String _font = 'FrankRuhlCLM';
const RenderSettings _settings = RenderSettings(
  fontSize: _fontSize,
  fontFamily: _font,
);
const TextStyle _base = TextStyle(
  fontSize: _fontSize,
  fontFamily: _font,
  letterSpacing: 0.25,
  height: 1.5,
);

String _seif(String inner) =>
    '<b data-otzaria-tur-seif="true">[<a class="link-anchor-range" '
    'href="otzaria://anchor?ref=13_0&range=1">$inner</a>]</b>';

const String _before =
    'אחת שתים שלש ארבע חמש שש שבע שמונה תשע עשר אחת עשרה שתים עשרה ומה '
    'טוב ומה נעים ומה יפה ומה מתוק ומה נאה ובלבד שיכוין לבו בתחנוניו כי '
    'וטוב למי שמקדים שיכוין לשעות לכן';
const String _after =
    'צריך האדם להתגבר כארי לעמוד בבקר לעבודת בוראו שיהא הוא מעורר '
    'השחר ומה טוב ומה נעים';
final String _paragraph = '$_before ${_seif('סעיף א')} $_after';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader(_font)
      ..addFont(rootBundle.load(AppFonts.fontPaths[_font]!));
    await loader.load();
  });

  Widget frame(double width, Widget child) => MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.topRight,
        child: SelectionArea(
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: SizedBox(width: width, child: child),
          ),
        ),
      ),
    ),
  );

  RenderParagraph paragraphWith(WidgetTester tester, String word) => tester
      .renderObjectList<RenderParagraph>(
        find.byWidgetPredicate((widget) => widget is RichText),
      )
      .firstWhere((p) => p.text.toPlainText().contains(word));

  List<InlineSpan> continuousSpans(String html) => buildInlineHtmlSpans(
    TextRendererService.processText(html, _settings),
    _base,
    onTapUrl: (_) async => true,
    linkStyle: const TextStyle(color: Color(0xFF805610)),
  );

  /// האם האות פותחת שורה, הקצה הימני שלה, סוף השורה שלפני, והאם הרווח רחב.
  ({bool opens, bool wide, double letterRight, double previousEnd}) stateOf(
    RenderParagraph p,
  ) {
    final text = p.text.toPlainText();
    final previous = text.indexOf('לכן');
    final letter = text.indexOf('א', text.indexOf('סעיף') + 'סעיף'.length);
    TextBox box(int start, int end) => p
        .getBoxesForSelection(
          TextSelection(baseOffset: start, extentOffset: end),
        )
        .first;
    final letterBox = box(letter, letter + 1);
    final previousBox = box(previous, previous + 'לכן'.length);
    return (
      opens: letterBox.top > previousBox.top + 1,
      wide: isWideTurSeifGap(p.text, turSeifGapOffsets(text).single),
      letterRight: letterBox.right,
      previousEnd: previousBox.left,
    );
  }

  group('פסקה בלי תג סעיף: הטקסט שבפריסה הוא הטקסט שהתקבל', () {
    final cases = <String, String>{
      'טקסט רגיל': '$_before צריך $_after',
      'עם U+00A0': '$_before&nbsp;צריך $_after',
      // "סעיף" ואחריו U+00A0 בטקסט רגיל (לא תג): לא שקוף, ולכן אינו מוקטן.
      'סעיף + U+00A0 בלי תג': '$_before סעיף&nbsp;א $_after',
    };
    for (final entry in cases.entries) {
      testWidgets(entry.key, (tester) async {
        for (var width = 300.0; width <= 900; width += 7) {
          await tester.pumpWidget(
            frame(
              width,
              SmartTextWidget(
                text: entry.value,
                settings: _settings,
                onAnchorTap: (_) {},
              ),
            ),
          );
          final rich = tester
              .widgetList<RichText>(
                find.byWidgetPredicate((widget) => widget is RichText),
              )
              .firstWhere((r) => r.text.toPlainText().contains('לכן'));
          final paragraph = paragraphWith(tester, 'לכן');
          expect(
            paragraph.text.compareTo(rich.text),
            RenderComparison.identical,
            reason: '${entry.key} ברוחב $width',
          );
        }
      });
    }

    test('בדיקה זולה: בלי U+00A0 אין טקסט שטוח ואין פריסה נוספת', () {
      final span = TextSpan(
        style: _base,
        children: continuousSpans('$_before צריך $_after'),
      );
      expect(mayHaveTurSeifGap(span), isFalse);
      expect(turSeifGapOffsets('סעיף א צריך'), isEmpty);
    });
  });

  testWidgets('בכל רוחב: אות שפותחת שורה בשוליים, ואין אות בתחילת שורה עם '
      'רווח רחב', (tester) async {
    final states = <String, int>{};
    for (var width = 300.0; width <= 1200; width += 1) {
      await tester.pumpWidget(
        frame(
          width,
          SmartTextWidget(
            text: _paragraph,
            settings: _settings,
            onAnchorTap: (_) {},
          ),
        ),
      );
      final s = stateOf(paragraphWith(tester, 'לכן'));
      final key = '${s.opens ? 'פותחת' : 'באמצע'}/${s.wide ? 'רחב' : 'זעיר'}';
      states[key] = (states[key] ?? 0) + 1;
      expect(s.opens && s.wide, isFalse, reason: 'רוחב $width');
      if (s.opens) {
        expect(
          s.letterRight,
          inInclusiveRange(width - 2.5, width + 0.5),
          reason: 'רוחב $width',
        );
        expect(s.previousEnd, closeTo(0, 0.5), reason: 'רוחב $width');
      }
    }
    // ברוחבים בודדים (כאן 6 מתוך 901) הקטנת הרווח מחזירה את התג לסוף
    // השורה שלפני: האות באמצע שורה בלי הרווח הנוסף (כמו בסבב ו), והשוליים
    // ישרים. הבחירה ההפוכה (רווח רחב) הייתה מחזירה את האות לתחילת השורה,
    // כ-7px פנימה.
    expect(states['פותחת/זעיר'], greaterThan(0));
    expect(states['באמצע/זעיר'] ?? 0, lessThan(20), reason: '$states');
  });

  testWidgets('סימון קבוע (רקע מסומן) על התג: האות שפותחת שורה בשוליים', (
    tester,
  ) async {
    final mark = AppSurfaces.permanentMark(ThemeData().colorScheme);
    var found = 0;
    for (var width = 340.0; width <= 700 && found < 3; width += 1) {
      await tester.pumpWidget(
        frame(
          width,
          SelectionFillText.rich(
            TextSpan(
              style: _base,
              children: [
                TextSpan(
                  style: TextStyle(backgroundColor: mark),
                  children: continuousSpans(_paragraph),
                ),
              ],
            ),
            textAlign: TextAlign.justify,
          ),
        ),
      );
      final s = stateOf(paragraphWith(tester, 'לכן'));
      if (!s.opens) continue;
      found++;
      expect(s.wide, isFalse);
      expect(s.letterRight, inInclusiveRange(width - 2.5, width + 0.5));
      expect(s.previousEnd, closeTo(0, 0.5));
    }
    expect(found, greaterThan(0));
  });

  for (final continuous in [false, true]) {
    for (final opening in [true, false]) {
      testWidgets(
        'הבחירה נשמרת בבנייה מחדש ובשינוי רוחב (האות '
        '${opening ? 'פותחת' : 'באמצע'} שורה, '
        '${continuous ? 'קריאה רציפה' : 'תצוגה רגילה'})',
        (tester) async {
          late StateSetter rebuild;
          final spans = continuousSpans(_paragraph);
          Widget build(double width) => frame(
            width,
            StatefulBuilder(
              builder: (context, setState) {
                rebuild = setState;
                return continuous
                    ? SelectionFillText.rich(
                        // שורש חדש בכל בנייה, כמו בקורא.
                        TextSpan(style: _base, children: spans),
                        textAlign: TextAlign.justify,
                      )
                    : SmartTextWidget(
                        text: _paragraph,
                        settings: _settings,
                        onAnchorTap: (_) {},
                      );
              },
            ),
          );
          bool clean(RenderParagraph p, bool opens) {
            final s = stateOf(p);
            return s.opens == opens && s.wide == !opens;
          }

          double? width;
          for (var w = 340.0; w <= 900 && width == null; w += 1) {
            await tester.pumpWidget(build(w));
            if (clean(paragraphWith(tester, 'לכן'), opening)) width = w;
          }
          expect(width, isNotNull);

          final box = tester.getRect(find.byType(SizedBox).last);
          final gesture = await tester.startGesture(
            box.topRight + const Offset(-5, 15),
            kind: PointerDeviceKind.mouse,
          );
          await tester.pump();
          await gesture.moveTo(box.topLeft + const Offset(5, 80));
          await tester.pump();
          await gesture.up();
          await tester.pumpAndSettle();
          String selection() =>
              paragraphWith(tester, 'לכן').selections.join(',');
          final selected = selection();
          expect(selected, isNotEmpty);

          rebuild(() {});
          await tester.pumpAndSettle();
          expect(selection(), selected, reason: 'אחרי בנייה מחדש');

          double? other;
          for (var w = width!; w <= width + 300 && other == null; w += 1) {
            await tester.pumpWidget(build(w));
            if (clean(paragraphWith(tester, 'לכן'), !opening)) other = w;
          }
          expect(other, isNotNull);
          expect(
            paragraphWith(tester, 'לכן').selections,
            isNotEmpty,
            reason: 'אחרי שינוי רוחב $width → $other',
          );
        },
      );
    }
  }
}
