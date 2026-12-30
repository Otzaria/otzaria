import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/simple_inline_html.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

const _needle = 'כותרת';
const _tags = ['h1', 'h2', 'h3', 'h4', 'h5', 'h6'];

typedef _R = ({Rect box, Rect text, TextStyle style});

Future<_R> _render(
  WidgetTester tester,
  String html, {
  String fontFamily = 'Rubik',
  FontWeight? fontWeight,
  bool forceHtmlWidget = false,
}) async {
  SmartTextWidget.debugForceHtmlWidget = forceHtmlWidget;
  addTearDown(() => SmartTextWidget.debugForceHtmlWidget = false);
  final key = GlobalKey();
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.brown),
      ),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: 400,
              child: SmartTextWidget(
                key: key,
                text: html,
                settings: RenderSettings(
                  fontSize: 20,
                  fontFamily: fontFamily,
                  fontWeight: fontWeight,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (forceHtmlWidget) expect(find.byType(HtmlWidget), findsOneWidget);
  final finder = find.descendant(
    of: find.byKey(key),
    matching: find.byWidgetPredicate(
      (w) => w is RichText && w.text.toPlainText().contains(_needle),
    ),
  );
  final rich = tester.widget<RichText>(finder);
  TextStyle? style;
  void visit(InlineSpan span, TextStyle inherited) {
    if (style != null || span is! TextSpan) return;
    final merged = span.style == null ? inherited : inherited.merge(span.style);
    if (span.text?.contains(_needle) ?? false) {
      style = merged;
      return;
    }
    for (final c in span.children ?? const <InlineSpan>[]) {
      visit(c, merged);
    }
  }

  visit(rich.text, const TextStyle());
  return (
    box: tester.getRect(find.byKey(key)),
    text: tester.getRect(finder),
    style: style!,
  );
}

/// המשקל שבו האותיות מצוירות: ציר `wght` מפורש גובר על [FontWeight].
double _paintedWeight(TextStyle style) {
  for (final v in style.fontVariations ?? const <FontVariation>[]) {
    if (v.axis == 'wght') return v.value;
  }
  return (style.fontWeight ?? FontWeight.normal).value.toDouble();
}

double _top(_R r) => r.text.top - r.box.top;
double _after(_R r) => r.box.bottom - r.text.bottom;

void main() {
  for (final force in [false, true]) {
    final path = force ? 'HtmlWidget' : 'המסלול המהיר';

    testWidgets('$path: הגודל יורד עם הרמה, ו-h4 גדולה מהגוף', (
      tester,
    ) async {
      final sizes = <double>[];
      for (final t in _tags) {
        final r = await _render(
          tester,
          '<$t>כותרת</$t>',
          forceHtmlWidget: force,
        );
        sizes.add(r.style.fontSize!);
        expect(sizes.last, closeTo(20 * AppFonts.headingScale[t]!, 0.6));
      }
      for (var i = 1; i < sizes.length; i++) {
        expect(sizes[i], lessThan(sizes[i - 1]), reason: _tags[i]);
      }
      expect(sizes[3], greaterThan(20));
    });

    testWidgets('$path: המשקל יורד עם הרמה (גופן בלי face בולד נפרד)', (
      tester,
    ) async {
      final weights = <int>[];
      for (final t in _tags) {
        final r = await _render(
          tester,
          '<$t>כותרת</$t>',
          forceHtmlWidget: force,
        );
        weights.add((r.style.fontWeight ?? FontWeight.normal).value);
      }
      for (var i = 1; i < weights.length; i++) {
        expect(weights[i], lessThanOrEqualTo(weights[i - 1]), reason: _tags[i]);
      }
      expect(weights.first, greaterThan(weights.last));
    });

    testWidgets('$path: "כתב מודגש" בגופן משתנה אינו מבטל את הדרגת המשקל', (
      tester,
    ) async {
      Future<double> weightOf(String html) async => _paintedWeight(
        (await _render(
          tester,
          html,
          fontWeight: FontWeight.bold,
          forceHtmlWidget: force,
        )).style,
      );
      const expected = [700, 700, 700, 500, 400, 400];
      for (var i = 0; i < _tags.length; i++) {
        final t = _tags[i];
        expect(await weightOf('<$t>כותרת</$t>'), expected[i], reason: t);
      }
      expect(await weightOf('<h5>לפני <b>כותרת</b></h5>'), 700);
      expect(await weightOf('כותרת רגילה'), 700);
    });

    testWidgets('$path: שורה עם שתי כותרות וטקסט ביניהן בלי רווח', (
      tester,
    ) async {
      final r = await _render(
        tester,
        '<h2>כותרת</h2>תוכן<h2>שנייה</h2>',
        forceHtmlWidget: force,
      );
      expect(_top(r), lessThan(5));
    });

    testWidgets('$path: רווח לפני ואחרי לפי רמה', (tester) async {
      for (final t in _tags) {
        final r = await _render(
          tester,
          '<$t>כותרת</$t>',
          forceHtmlWidget: force,
        );
        final (top, bottom) = AppFonts.headingSpacing(t);
        expect(_top(r), greaterThanOrEqualTo(top), reason: '$t לפני');
        expect(_after(r), greaterThanOrEqualTo(bottom), reason: '$t אחרי');
      }
    });
  }

  testWidgets('גופן עם face בולד נפרד: הכותרת במשקל רגיל, ובגודל המדורג', (
    tester,
  ) async {
    final r = await _render(
      tester,
      '<h1>כותרת</h1>',
      fontFamily: 'FrankRuhlCLM',
    );
    expect(r.style.fontWeight, FontWeight.w400);
    expect(r.style.fontSize, closeTo(20 * AppFonts.headingScale['h1']!, 0.6));
  });

  testWidgets('כותרת מוזרקת וציון עלייה אינם מקבלים רווח', (tester) async {
    for (final classes in const [
      'section-heading',
      'section-heading aliyah-heading',
    ]) {
      final r = await _render(tester, '<h3 class="$classes">כותרת</h3>');
      expect(_top(r), lessThan(5), reason: classes);
      expect(_after(r), lessThan(3), reason: classes);
    }
  });

  testWidgets('טקסט רגיל אינו מקבל רווח', (tester) async {
    final p = await _render(tester, 'כותרת רגילה');
    expect(_top(p), lessThan(5));
  });

  test('שורת כותרת: כותרת אחת בלבד, עם attributes או בלעדיהם', () {
    const cases = {
      '<h2>א</h2>': 'h2',
      ' <h2 id="x">א <b>ב</b></h2>\n': 'h2',
      '<h2>א</h2>תוכן<h2>ב</h2>': null,
      '<h2>א</h2><h2>ב</h2>': null,
      '<h2 id="x">א</h2>תוכן<h2 id="y">ב</h2>': null,
      '<h2>א</h2>תוכן<h3>ב</h3>': null,
      '<h2>א</h2>תוכן': null,
      'תוכן': null,
    };
    cases.forEach((html, tag) {
      expect(SimpleInlineHtml.wholeLineHeadingTag(html), tag, reason: html);
    });
  });

  test('הרווח יורד עם הרמה (מ-h2 ומטה; h1 כבפיילוט)', () {
    final tops = [for (final t in _tags.skip(1)) AppFonts.headingSpacing(t).$1];
    for (var i = 1; i < tops.length; i++) {
      expect(tops[i], lessThanOrEqualTo(tops[i - 1]));
    }
  });
}
