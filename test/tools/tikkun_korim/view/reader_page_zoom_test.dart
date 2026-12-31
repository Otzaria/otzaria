/// הזום של עמוד התיקון: הגדלה בלבד, בלי שינוי בפריסה, עם גלילה לרוחב.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/tools/tikkun_korim/models/tikkun_models.dart';
import 'package:otzaria/tools/tikkun_korim/settings/tikkun_settings.dart';
import 'package:otzaria/tools/tikkun_korim/view/tikkun_render_metrics.dart';
import 'package:otzaria/tools/tikkun_korim/view/widgets/reader_page.dart';

import '../support/tikkun_fixtures.dart';

List<TikkunLine> _lines([int count = 6]) => [
  for (var i = 0; i < count; i++)
    TikkunLine(
      words: [
        for (var w = 0; w < 5; w++) LayoutWord(stam: 'אבגד', nikud: 'אָבְגָד'),
      ],
      startTokenIdx: i,
    ),
];

Future<void> _pump(
  WidgetTester tester,
  TikkunSettings settings, {
  void Function(double)? onZoomChanged,
  double width = 1200,
  int lineCount = 6,
  TextScaler systemTextScaler = TextScaler.noScaling,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: systemTextScaler),
        child: child!,
      ),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              height: 800,
              child: ReaderPage(
                lineWidthEm: kTestLineWidthEm,
                lines: _lines(lineCount),
                settings: settings,
                hideStam: false,
                hideNikud: false,
                onZoomChanged: onZoomChanged,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// גודל הגופן שבו השורות מצוירות בפועל.
double _renderedFontSize(WidgetTester tester) {
  for (final rt in tester.widgetList<RichText>(find.byType(RichText))) {
    final size = rt.text.style?.fontSize;
    if (size != null && size > 0) return size;
  }
  fail('לא נמצא טקסט מצויר');
}

/// מארח שמחזיר את הזום לעמוד, כמו המסך — מחוות רצופות מתחילות מהזום החדש.
class _ZoomHost extends StatefulWidget {
  final double initialZoom;
  final List<double> changes;

  const _ZoomHost(this.initialZoom, this.changes);

  @override
  State<_ZoomHost> createState() => _ZoomHostState();
}

class _ZoomHostState extends State<_ZoomHost> {
  late double _zoom = widget.initialZoom;

  @override
  Widget build(BuildContext context) => ReaderPage(
    lineWidthEm: kTestLineWidthEm,
    lines: _lines(40),
    settings: TikkunSettings(zoom: _zoom),
    hideStam: false,
    hideNikud: false,
    onZoomChanged: (zoom) {
      widget.changes.add(zoom);
      setState(() => _zoom = zoom);
    },
  );
}

/// עמוד ברוחב 600 — בזום 2 הוא רחב מהחלון ונגלל לרוחב.
Future<void> _pumpHost(
  WidgetTester tester,
  double zoom,
  List<double> changes,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: Center(
            child: SizedBox(
              width: 600,
              height: 800,
              child: _ZoomHost(zoom, changes),
            ),
          ),
        ),
      ),
    ),
  );
}

/// מחוות לוח מגע של Windows: [scale] ו-[pan] מצטברים מתחילת המחווה.
Future<void> _trackpadGesture(
  WidgetTester tester, {
  double scaleStep = 0,
  Offset panStep = Offset.zero,
  int steps = 40,
}) async {
  final center = tester.getCenter(find.byType(ReaderPage));
  final pointer = TestPointer(1, PointerDeviceKind.trackpad);
  await tester.sendEventToBinding(pointer.panZoomStart(center));
  for (var i = 1; i <= steps; i++) {
    await tester.sendEventToBinding(
      pointer.panZoomUpdate(
        center,
        pan: panStep * i.toDouble(),
        scale: 1 + scaleStep * i,
      ),
    );
    await tester.pump();
  }
  await tester.sendEventToBinding(pointer.panZoomEnd());
  await tester.pump();
}

ScrollPosition _scrollPosition(WidgetTester tester, Axis axis) => tester
    .stateList<ScrollableState>(find.byType(Scrollable))
    .firstWhere((s) => s.position.axis == axis)
    .position;

void main() {
  testWidgets('הזום מגדיל את הכתב ביחס ישר', (tester) async {
    await _pump(tester, const TikkunSettings());
    final base = _renderedFontSize(tester);

    await _pump(tester, const TikkunSettings(zoom: 1.5));
    expect(_renderedFontSize(tester), closeTo(base * 1.5, 0.01));

    await _pump(tester, const TikkunSettings(zoom: 0.5));
    expect(_renderedFontSize(tester), closeTo(base * 0.5, 0.01));
  });

  testWidgets('הפריסה אינה משתנה עם הזום', (tester) async {
    // רוחב השורה ביחידות em הוא מה שקובע את חיתוך השורות, והוא אינו תלוי בזום.
    const settings = TikkunSettings();
    final plain = TikkunRenderMetrics.forWidth(
      kTikkunReferenceWidth,
      settings,
      lineWidthEm: kTestLineWidthEm,
    );
    for (final zoom in [0.5, 1.0, 2.0, 3.0]) {
      final zoomed = TikkunRenderMetrics.forWidth(
        kTikkunReferenceWidth,
        settings,
        zoom: zoom,
        lineWidthEm: kTestLineWidthEm,
      );
      expect(zoomed.scale, closeTo(plain.scale * zoom, 1e-9));
      expect(
        zoomed.markersWidth / zoomed.stamFontSize,
        closeTo(plain.markersWidth / plain.stamFontSize, 1e-9),
        reason: 'כל המידות נשארות באותו יחס ל-em',
      );
    }
  });

  testWidgets('עמוד רחב מהחלון נגלל לרוחב', (tester) async {
    ScrollController horizontal() => tester
        .widget<SingleChildScrollView>(find.byType(SingleChildScrollView))
        .controller!;

    await _pump(tester, const TikkunSettings(), width: 1200);
    expect(horizontal().position.maxScrollExtent, 0);

    await _pump(tester, const TikkunSettings(zoom: 2), width: 1200);
    final scroll = tester.widget<SingleChildScrollView>(
      find.byType(SingleChildScrollView),
    );
    expect(scroll.scrollDirection, Axis.horizontal);
    expect(horizontal().position.maxScrollExtent, greaterThan(0));
  });

  testWidgets('גרירה בעכבר גוללת את העמוד בשני הצירים', (tester) async {
    await _pump(tester, const TikkunSettings(zoom: 2), width: 600);
    final horizontal = tester.widget<SingleChildScrollView>(
      find.byType(SingleChildScrollView),
    );
    final before = horizontal.controller!.offset;

    // ב-RTL העמוד מתחיל בקצה הימני, כך שגרירה ימינה היא זו שמקדמת אותו.
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(120, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(
      horizontal.controller!.offset,
      isNot(before),
      reason: 'גרירה אופקית בעכבר מזיזה את העמוד',
    );
  });

  testWidgets('Ctrl+גלגלת מקפיצה מדרגת זום, בלי Ctrl לא', (tester) async {
    final changes = <double>[];
    await _pump(
      tester,
      const TikkunSettings(),
      onZoomChanged: changes.add,
    );

    final center = tester.getCenter(find.byType(ReaderPage));
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.hover(center));

    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -50)));
    expect(changes, isEmpty, reason: 'גלגלת בלי Ctrl גוללת ולא מזימה');

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -50)));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 50)));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);

    expect(changes, [1.1, 0.9], reason: 'מדרגה אחת מעל 1.0 ואחת מתחתיה');
  });

  testWidgets('ב-Mac גם Cmd+גלגלת מקפיצה זום ונועלת את הגלילה', (tester) async {
    ShortcutHelper.isMacForTesting = true;
    addTearDown(() => ShortcutHelper.isMacForTesting = null);
    final changes = <double>[];
    await _pump(
      tester,
      const TikkunSettings(),
      onZoomChanged: changes.add,
      lineCount: 80,
    );
    final vertical = _scrollPosition(tester, Axis.vertical);
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(
      pointer.hover(tester.getCenter(find.byType(ReaderPage))),
    );

    for (final modifier in [
      LogicalKeyboardKey.metaLeft,
      LogicalKeyboardKey.controlLeft,
    ]) {
      changes.clear();
      await tester.sendKeyDownEvent(modifier);
      await tester.pump();
      await tester.sendEventToBinding(pointer.scroll(const Offset(0, 50)));
      await tester.pump();
      await tester.sendKeyUpEvent(modifier);
      await tester.pump();
      expect(changes, [0.9], reason: '${modifier.debugName}');
      expect(vertical.pixels, 0, reason: '${modifier.debugName}');
    }
  });

  testWidgets('צביטה בשתי אצבעות משנה את הזום', (tester) async {
    final changes = <double>[];
    await _pump(tester, const TikkunSettings(), onZoomChanged: changes.add);

    final center = tester.getCenter(find.byType(ReaderPage));
    final a = await tester.startGesture(center - const Offset(0, 40));
    final b = await tester.startGesture(center + const Offset(0, 40));
    for (var i = 0; i < 5; i++) {
      await a.moveBy(const Offset(0, -20));
      await b.moveBy(const Offset(0, 20));
      await tester.pump();
    }
    await a.up();
    await b.up();

    expect(changes, isNotEmpty);
    expect(changes.last, greaterThan(1.0), reason: 'פישוק האצבעות מגדיל');
  });

  testWidgets('לחיצות עכבר קודמות אינן הופכות גרירה באצבע אחת לזום', (
    tester,
  ) async {
    final changes = <double>[];
    await _pump(
      tester,
      const TikkunSettings(),
      onZoomChanged: changes.add,
      lineCount: 80,
    );
    final center = tester.getCenter(find.byType(ReaderPage));
    final vertical = tester
        .stateList<ScrollableState>(find.byType(Scrollable))
        .firstWhere((s) => s.position.axis == Axis.vertical)
        .position;

    // לחיצת גלגלת ולחיצה רגילה השאירו את המזהה פתוח לכל מצביע שבא אחריהן.
    for (final buttons in [kMiddleMouseButton, kPrimaryMouseButton]) {
      final mouse = await tester.startGesture(
        center,
        kind: PointerDeviceKind.mouse,
        buttons: buttons,
      );
      await mouse.moveBy(const Offset(0, 30));
      await tester.pump();
      await mouse.up();
      await mouse.removePointer();
    }
    final before = vertical.pixels;
    await tester.drag(find.byType(ReaderPage), const Offset(0, -200));
    await tester.pumpAndSettle();

    expect(changes, isEmpty);
    expect(vertical.pixels, greaterThan(before), reason: 'אצבע אחת גוללת');
  });

  testWidgets('גודל הטקסט של המערכת אינו מגדיל את השורות מעבר למדוד', (
    tester,
  ) async {
    // #1921: המילים נמדדות בלי גודל הטקסט של המערכת; ציור מוגדל גולש מהטור.
    await _pump(
      tester,
      const TikkunSettings(),
      systemTextScaler: const TextScaler.linear(1.5),
    );
    final texts = tester.widgetList<RichText>(find.byType(RichText)).toList();
    expect(texts, isNotEmpty);
    for (final text in texts) {
      expect(text.textScaler.scale(10), 10);
    }
  });

  group('צביטה בלוח מגע (#6607)', () {
    for (final start in [1.0, 2.0]) {
      for (final dx in [0.0, 3.0, -3.0]) {
        testWidgets('מגדילה ומקטינה מזום $start, סחיפה אופקית $dx', (
          tester,
        ) async {
          final changes = <double>[];
          await _pumpHost(tester, start, changes);
          final h = _scrollPosition(tester, Axis.horizontal);
          final hBefore = h.pixels;

          // אצבעות נפתחות כשהמרכז ביניהן זז מעט — כמו בלוח מגע אמיתי.
          await _trackpadGesture(
            tester,
            scaleStep: 0.005,
            panStep: Offset(dx, 0),
          );
          expect(changes.last, closeTo(start * 1.2, 1e-9));

          changes.clear();
          await _trackpadGesture(
            tester,
            scaleStep: -0.005,
            panStep: Offset(dx, 0),
          );
          expect(
            changes.last,
            closeTo(start * 1.2 * 0.8, 1e-9),
            reason: 'הצביטה חזרה מקטינה גם כשהעמוד המוגדל נגלל לרוחב',
          );
          expect(h.pixels, hBefore, reason: 'הצביטה אינה גוללת את העמוד');
        });
      }
    }

    testWidgets('גלילה בשתי אצבעות בעמוד מוגדל גוללת ואינה מזימה', (
      tester,
    ) async {
      final changes = <double>[];
      await _pumpHost(tester, 2, changes);
      final h = _scrollPosition(tester, Axis.horizontal);
      final v = _scrollPosition(tester, Axis.vertical);

      final hBefore = h.pixels;
      await _trackpadGesture(tester, panStep: const Offset(5, 0), steps: 20);
      expect(h.pixels, isNot(hBefore), reason: 'גלילה אופקית');

      final vBefore = v.pixels;
      await _trackpadGesture(tester, panStep: const Offset(0, -10), steps: 20);
      expect(v.pixels, greaterThan(vBefore), reason: 'גלילה אנכית');
      expect(changes, isEmpty);
    });

    testWidgets('Ctrl+גלגלת בשני הכיוונים גם מעמוד מוגדל', (tester) async {
      final changes = <double>[];
      await _pumpHost(tester, 2, changes);
      final center = tester.getCenter(find.byType(ReaderPage));
      final pointer = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(pointer.hover(center));

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      for (final dy in [50.0, 50.0, -50.0]) {
        await tester.sendEventToBinding(pointer.scroll(Offset(0, dy)));
        await tester.pump();
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);

      expect(changes, [1.75, 1.5, 1.75]);
    });
  });
}
