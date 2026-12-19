import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/theme/heading_levels.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

const _needle = 'כותרת';

typedef _R = ({Rect box, Rect text, TextStyle style, TextAlign align});

/// [h2Count] — מספר כותרות h2 בספר (עטיפת HeadingBookScope); null — בלי עטיפה.
Future<_R> _render(
  WidgetTester tester,
  String html, {
  Brightness brightness = Brightness.light,
  int? h2Count = 5,
}) async {
  final key = GlobalKey();
  Widget body = SizedBox(
    width: 400,
    child: SmartTextWidget(
      key: key,
      text: html,
      settings: const RenderSettings(fontSize: 20),
    ),
  );
  if (h2Count != null) {
    body = HeadingBookScope(topSectionCount: h2Count, child: body);
  }
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(brightness: brightness),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: Align(alignment: Alignment.topCenter, child: body),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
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
    align: rich.textAlign,
  );
}

double _top(_R r) => r.text.top - r.box.top;
double _after(_R r) => r.box.bottom - r.text.bottom;

void main() {
  setUp(() {
    HeadingLevels.debugEnabledOverride = true;
    HeadingLevels.debugCenterOverride = false;
  });
  tearDown(() {
    HeadingLevels.debugEnabledOverride = null;
    HeadingLevels.debugCenterOverride = null;
  });

  group('h2 בספר שבו היא כותרת פרק (עד 30 כותרות h2)', () {
    for (final html in ['<h2>כותרת</h2>', '<h2 class="x">כותרת</h2>']) {
      testWidgets('גודל מלא וצבע הטקסט הרגיל, לא ממורכזת כברירת מחדל: $html', (
        tester,
      ) async {
        final r = await _render(tester, html);
        expect(r.align, isNot(TextAlign.center));
        expect(r.style.fontSize, closeTo(20 * 1.75, 0.5));
        expect(_top(r), greaterThanOrEqualTo(18));
        expect(r.style.shadows, anyOf(isNull, isEmpty));
      });
    }

    testWidgets('עם מתג המרכוז: ממורכזת', (tester) async {
      HeadingLevels.debugCenterOverride = true;
      final r = await _render(tester, '<h2>כותרת</h2>');
      expect(r.align, TextAlign.center);
    });

    testWidgets('גבול: 30 — גודל מלא, 31 — צפופה', (tester) async {
      final at30 = await _render(tester, '<h2>כותרת</h2>', h2Count: 30);
      expect(at30.style.fontSize, closeTo(20 * 1.75, 0.5));
      final at31 = await _render(tester, '<h2>כותרת</h2>', h2Count: 31);
      expect(at31.style.fontSize, closeTo(20 * 1.4, 0.5));
    });
  });

  group('h2 כתווית של קטע (ספר עם הרבה h2, או בלי הקשר ספר)', () {
    for (final count in <int?>[120, null, -1]) {
      testWidgets('אפורה, לא ממורכזת, צפופה (h2Count=$count)', (tester) async {
        final r = await _render(tester, '<h2>כותרת</h2>', h2Count: count);
        expect(r.align, isNot(TextAlign.center));
        expect(r.style.fontSize, closeTo(20 * 1.4, 0.5));
        expect(_top(r), inInclusiveRange(12, 13));
      });
    }
  });

  testWidgets('h2 צפופה אינה ממורכזת גם כשהמתג פעיל', (tester) async {
    HeadingLevels.debugCenterOverride = true;
    final r = await _render(tester, '<h2>כותרת</h2>', h2Count: 120);
    expect(r.align, isNot(TextAlign.center));
  });

  testWidgets('h1: 1.9; ממורכזת רק עם מתג המרכוז', (tester) async {
    final plain = await _render(tester, '<h1>כותרת</h1>');
    expect(plain.align, isNot(TextAlign.center));
    HeadingLevels.debugCenterOverride = true;
    final r = await _render(tester, '<h1>כותרת</h1>');
    expect(r.align, TextAlign.center);
    expect(r.style.fontSize, closeTo(20 * 1.9, 0.5));
    expect(r.style.shadows, anyOf(isNull, isEmpty));
  });

  testWidgets('ההדרגה: גדלים יורדים, h4 אינו גדול מהגוף', (tester) async {
    final sizes = <double>[];
    for (final t in ['h1', 'h2', 'h3', 'h4', 'h5', 'h6']) {
      sizes.add((await _render(tester, '<$t>כותרת</$t>')).style.fontSize!);
    }
    expect(sizes[3], lessThanOrEqualTo(20.0001));
    for (var i = 1; i < sizes.length; i++) {
      expect(sizes[i], lessThan(sizes[i - 1]));
    }
  });

  testWidgets('h3–h5: צבע מתבהר, ריווח מתון ויורד, אחרי h5 קטן', (
    tester,
  ) async {
    final r = <String, _R>{};
    for (final t in ['h3', 'h4', 'h5']) {
      r[t] = await _render(tester, '<$t>כותרת</$t>');
    }
    double lum(String t) => r[t]!.style.color!.computeLuminance();
    expect(lum('h3'), lessThan(lum('h4')));
    expect(lum('h4'), lessThan(lum('h5')));
    expect(_top(r['h3']!), inInclusiveRange(12, 13));
    expect(_top(r['h4']!), inInclusiveRange(8, 9));
    expect(_top(r['h5']!), inInclusiveRange(6, 7));
    expect(_after(r['h5']!), lessThan(_after(r['h4']!)));
  });

  testWidgets('טקסט רגיל אינו מושפע', (tester) async {
    final p = await _render(tester, 'כותרת רגילה');
    expect(_top(p), lessThan(5));
  });

  testWidgets('כבוי כברירת מחדל: אין עיצוב ואין רווח', (tester) async {
    HeadingLevels.debugEnabledOverride = null; // ההגדרות לא מאותחלות => כבוי
    final r = await _render(tester, '<h2>כותרת</h2>');
    expect(_top(r), lessThan(5));
  });

  group('headingTopSectionCount', () {
    TocEntry root(int children) {
      final r = TocEntry(text: 'ספר', index: 0, level: 1);
      for (var i = 0; i < children; i++) {
        r.children.add(TocEntry(text: 'פרק $i', index: i, level: 2, parent: r));
      }
      return r;
    }

    test('עץ ריק — לא ידוע', () => expect(headingTopSectionCount([]), -1));
    test('שורש שם הספר — מספר ילדיו', () {
      expect(headingTopSectionCount([root(3)]), 3);
    });
    test('בלי שורש שם הספר — מספר השורשים', () {
      final a = TocEntry(text: 'א', index: 0, level: 2);
      final b = TocEntry(text: 'ב', index: 1, level: 2);
      expect(headingTopSectionCount([a, b]), 2);
    });
  });
}
