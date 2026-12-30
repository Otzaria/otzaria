import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria_context_menu/otzaria_context_menu.dart';

MenuPresentation _presentation() => MenuPresentation(
  metrics: AppMenuMetrics.create(compactMenus: false),
  borderRadius: BorderRadius.circular(8),
  iconBuilder: (context, icon, size, color, mirrorForRtl) =>
      Icon(icon, size: size, color: color),
  selectedMarkBuilder: (context, size, color) => const Text('✓'),
  submenuArrowBuilder: (context, openToRight, size, color) =>
      Text(openToRight ? '›' : '‹'),
  downArrowBuilder: (context, size, color) => const Text('⌄'),
);

/// כמו ה-harness של long_submenu_window_test, אבל גודל החלון והגדלת הטקסט
/// מגיעים מה-view ומ-ValueNotifier, כדי לשנות אותם כשהתפריט פתוח.
class _H {
  _H(this.count, this.size);
  final int count;
  Size size;
  final key = GlobalKey<ContextMenuRegionState>();
  final textScale = ValueNotifier<double>(1);

  List<AppContextMenuEntry> _children() => [
    for (var i = 0; i < count; i++) ...[
      if (i > 0 && i % 40 == 0) const AppContextMenuEntry.divider(),
      AppContextMenuEntry(label: 'ק$i', onTap: () {}),
    ],
  ];

  Future<void> mount(WidgetTester tester) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder<double>(
          valueListenable: textScale,
          builder: (context, scale, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: ContextMenuRegion(
                key: key,
                presentation: _presentation(),
                registerEscape: (handler) {
                  FocusManager.instance.addEarlyKeyEventHandler(handler);
                  return () => FocusManager.instance.removeEarlyKeyEventHandler(
                    handler,
                  );
                },
                menuBuilder: (_, _) => [
                  AppContextMenuEntry(label: 'העתק', onTap: () {}),
                  AppContextMenuEntry(
                    label: 'קישורים',
                    childrenBuilder: _children,
                  ),
                ],
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      ),
    );
    await key.currentState!.openMenuAt(Offset(size.width - 200, 60));
    await tester.pumpAndSettle();
    await tester.tap(find.text('קישורים'));
    await tester.pumpAndSettle();
  }

  Finder get scrollable => find.byType(Scrollable).last;
  ScrollPosition position(WidgetTester t) =>
      t.state<ScrollableState>(scrollable).position;
}

/// הגובה הכי גדול בתוך התצוגה של תת־התפריט שאין בו שורה בנויה (במצב הנוכחי
/// של עץ הרינדור, כלומר מה שצויר בפריים האחרון).
double _largestHole(WidgetTester t, _H h) {
  final view = t.getRect(h.scrollable);
  bool inSpacer(Element e) {
    var found = false;
    e.visitAncestorElements((x) {
      if (x.widget.runtimeType.toString() == '_RowsSpacer') found = true;
      return !found && x.widget is! Scrollable;
    });
    return found;
  }

  final rows = <Rect>[
    for (final e in find.byType(MenuItemButton, skipOffstage: false).evaluate())
      if (!inSpacer(e))
        (e.renderObject! as RenderBox).localToGlobal(Offset.zero) &
            (e.renderObject! as RenderBox).size,
  ]..sort((a, b) => a.top.compareTo(b.top));
  var covered = view.top;
  var hole = 0.0;
  for (final r in rows) {
    if (r.bottom <= view.top || r.top >= view.bottom) continue;
    if (r.top > covered) hole = hole > r.top - covered ? hole : r.top - covered;
    if (r.bottom > covered) covered = r.bottom;
  }
  if (view.bottom > covered && view.bottom - covered > hole) {
    hole = view.bottom - covered;
  }
  return hole;
}

/// התרחיש בחלון: אחרי כל שלב (פריים אחד) אין בתצוגה חור גדול ממפריד (9).
Future<void> _same(
  WidgetTester tester,
  Size size,
  List<Future<void> Function(WidgetTester, _H)> steps,
) async {
  addTearDown(() => debugBuildAllMenuRows = false);
  final holes = <bool, List<double>>{};
  for (final all in [true, false]) {
    debugBuildAllMenuRows = all;
    final h = _H(946, size);
    await h.mount(tester);
    for (final step in steps) {
      await step(tester, h);
      (holes[all] ??= []).add(_largestHole(tester, h));
    }
    await tester.pumpWidget(const SizedBox());
    tester.view.reset();
  }
  expect(holes[false], holes[true]);
}

Future<void> _jump(WidgetTester t, _H h, double fraction) async {
  final p = h.position(t);
  p.jumpTo(p.maxScrollExtent * fraction);
  await t.pump();
}

void main() {
  testWidgets(
    'window enlarged while open in the middle: no hole beyond the full build',
    (
      tester,
    ) async {
      await _same(tester, const Size(800, 360), [
        (t, h) => _jump(t, h, 0.5),
        (t, h) async {
          t.view.physicalSize = const Size(800, 1000);
          await t.pump();
        },
        (t, h) async => t.pump(),
        (t, h) async => t.pump(),
        (t, h) async {
          await t.pump(const Duration(seconds: 1));
        },
      ]);
    },
  );

  testWidgets(
    'window shrunk while open near the end: no hole beyond the full build',
    (
      tester,
    ) async {
      await _same(tester, const Size(800, 1000), [
        (t, h) => _jump(t, h, 1.0),
        (t, h) async {
          t.view.physicalSize = const Size(800, 360);
          await t.pump();
        },
        (t, h) async => t.pump(),
      ]);
    },
  );

  testWidgets(
    'fast wheel, one frame per event: no hole beyond the full build',
    (tester) async {
      Future<void> wheel(WidgetTester t, _H h, double dy) async {
        final center = t.getCenter(h.scrollable);
        t.binding.handlePointerEvent(
          PointerScrollEvent(position: center, scrollDelta: Offset(0, dy)),
        );
        await t.pump();
      }

      await _same(tester, const Size(800, 600), [
        (t, h) => wheel(t, h, 4000),
        (t, h) => wheel(t, h, 9000),
        (t, h) => wheel(t, h, -2500),
        (t, h) => wheel(t, h, 100000),
        (t, h) => wheel(t, h, -100000),
      ]);
    },
  );

  testWidgets(
    'text scale changed while open in the middle: no hole beyond the full build',
    (
      tester,
    ) async {
      await _same(tester, const Size(800, 600), [
        (t, h) => _jump(t, h, 0.5),
        (t, h) async {
          h.textScale.value = 1.5;
          await t.pump();
        },
        (t, h) async => t.pump(),
        (t, h) => _jump(t, h, 0.9),
      ]);
    },
  );

  testWidgets('window enlarged while open at the end: no hole beyond the '
      'full build', (tester) async {
    await _same(tester, const Size(800, 360), [
      (t, h) => _jump(t, h, 1.0),
      (t, h) async {
        t.view.physicalSize = const Size(800, 1000);
        await t.pump();
      },
      (t, h) async => t.pump(),
    ]);
  });

  testWidgets('text scale lowered while open in the middle: no hole beyond '
      'the full build', (tester) async {
    await _same(tester, const Size(800, 600), [
      (t, h) async {
        h.textScale.value = 1.5;
        await t.pump();
      },
      (t, h) => _jump(t, h, 0.5),
      (t, h) async {
        h.textScale.value = 0.8;
        await t.pump();
      },
      (t, h) async => t.pump(),
    ]);
  });
}
