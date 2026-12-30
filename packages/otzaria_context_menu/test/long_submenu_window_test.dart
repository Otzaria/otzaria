import 'dart:async';
import 'dart:math';
import 'dart:ui' show ImageByteFormat, SemanticsAction;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria_context_menu/otzaria_context_menu.dart';

MenuPresentation _presentation({bool compact = false}) => MenuPresentation(
  metrics: AppMenuMetrics.create(compactMenus: compact),
  borderRadius: BorderRadius.circular(8),
  iconBuilder: (context, icon, size, color, mirrorForRtl) =>
      Icon(icon, size: size, color: color),
  selectedMarkBuilder: (context, size, color) => const Text('✓'),
  submenuArrowBuilder: (context, openToRight, size, color) =>
      Text(openToRight ? '›' : '‹'),
  downArrowBuilder: (context, size, color) => const Text('⌄'),
);

/// תפריט "קישורים" (בגופן הבדיקות כל אות ריבוע): שורת פתיחה, מפריד, וקבוצות קישורים עם מפרידים ביניהן.
class _Harness {
  _Harness(
    this.count, {
    this.compact = false,
    this.textScale = 1.0,
    this.brightness = Brightness.light,
    this.size = const Size(800, 600),
    this.longAt = -1,
    List<int> lateAt = const [],
  }) : late = {for (final i in lateAt) i: Completer<String>()};

  int count;
  final bool compact;
  final double textScale;
  final Brightness brightness;
  final Size size;
  final int longAt;
  final key = GlobalKey<ContextMenuRegionState>();
  final taps = <int>[];
  final refresh = StreamController<void>.broadcast();
  final Map<int, Completer<String>> late;

  String label(int i) => i == longAt ? '${'ק' * 12}$i' : 'ק$i';

  AppContextMenuEntry _link(int i) {
    final future = late[i]?.future;
    return AppContextMenuEntry(
      label: label(i),
      labelWidget: future == null
          ? null
          : FutureBuilder<String>(
              future: future,
              builder: (context, snapshot) => Text(
                snapshot.data ?? label(i),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
      labelFuture: future,
      enabled: i % 97 != 50,
      onTap: () => taps.add(i),
    );
  }

  List<AppContextMenuEntry> _children() => [
    AppContextMenuEntry(
      label: 'חלונית',
      icon: Icons.view_sidebar,
      onTap: () => taps.add(-1),
    ),
    const AppContextMenuEntry.divider(),
    for (var i = 0; i < count; i++) ...[
      if (i > 0 && i % 40 == 0) const AppContextMenuEntry.divider(),
      _link(i),
    ],
  ];

  Future<void> mount(WidgetTester tester) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: brightness),
        home: MediaQuery(
          data: MediaQueryData(
            size: size,
            textScaler: TextScaler.linear(textScale),
          ),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: ContextMenuRegion(
                key: key,
                presentation: _presentation(compact: compact),
                registerEscape: (handler) {
                  FocusManager.instance.addEarlyKeyEventHandler(handler);
                  return () =>
                      FocusManager.instance.removeEarlyKeyEventHandler(handler);
                },
                menuBuilder: (_, _) => [
                  AppContextMenuEntry(label: 'העתק', onTap: () {}),
                  AppContextMenuEntry(
                    label: 'קישורים',
                    childrenBuilder: _children,
                    childrenRefreshStream: refresh.stream,
                  ),
                ],
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      ),
    );
    await key.currentState!.openMenuAt(Offset(size.width - 200, 100));
    await tester.pumpAndSettle();
    await tester.tap(find.text('קישורים'));
    await tester.pumpAndSettle();
  }

  Future<void> enterSubmenuByKeyboard(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
  }

  // תת־התפריט נפתח אחרי התפריט הראשי; שורת הפתיחה אינה תמיד בנויה.
  Finder get _submenuScrollable => find.byType(Scrollable).last;

  ScrollPosition position(WidgetTester tester) =>
      tester.state<ScrollableState>(_submenuScrollable).position;

  Rect panel(WidgetTester tester) => tester.getRect(_submenuScrollable);

  int builtRows() =>
      find.byType(MenuItemButton, skipOffstage: false).evaluate().length;

  Future<Uint8List> pixels(WidgetTester tester) async {
    final image = await captureImage(
      find.byType(Overlay).evaluate().first,
    );
    final bytes = await tester.runAsync(
      () => image.toByteData(format: ImageByteFormat.rawRgba),
    );
    image.dispose();
    return bytes!.buffer.asUint8List();
  }

  Future<void> dispose() => refresh.close();
}

/// אותו תרחיש פעמיים: כשכל השורות נבנות (כמו לפני החלון) ובחלון.
Future<List<T>> _bothPaths<T>(
  WidgetTester tester,
  _Harness Function() create,
  Future<T> Function(_Harness h) run,
) async {
  final results = <T>[];
  addTearDown(() => debugBuildAllMenuRows = false);
  for (final all in [true, false]) {
    debugBuildAllMenuRows = all;
    final h = create();
    await h.mount(tester);
    results.add(await run(h));
    await h.dispose();
    await tester.pumpWidget(const SizedBox());
  }
  return results;
}

void main() {
  testWidgets('a long submenu builds only the rows near the visible area', (
    tester,
  ) async {
    final h = _Harness(1000);
    await h.mount(tester);
    expect(h.builtRows(), lessThan(80));
    final position = h.position(tester);
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(h.builtRows(), lessThan(80));
    expect(find.text('ק999'), findsOneWidget);
    await h.dispose();
  });

  testWidgets('a long label off screen sets the width', (tester) async {
    final widths = <double>[];
    for (final longAt in [-1, 900]) {
      final h = _Harness(946, longAt: longAt);
      await h.mount(tester);
      widths.add(h.panel(tester).width);
      await h.dispose();
    }
    expect(widths[1], greaterThan(widths[0]));
  });

  testWidgets('at the threshold every row is built as before', (tester) async {
    // שורת הפתיחה, 2 מפרידים ו-57 קישורים: 60 שורות.
    final h = _Harness(57);
    await h.mount(tester);
    expect(h.builtRows(), 1 + 1 + 57);
    await h.dispose();
  });

  for (final variant in <String, _Harness Function()>{
    'normal': () => _Harness(946),
    'compact': () => _Harness(946, compact: true),
    'text scale 1.5': () => _Harness(374, textScale: 1.5),
    'dark': () => _Harness(165, brightness: Brightness.dark),
    'small window': () => _Harness(946, size: const Size(800, 600)),
    'large window': () => _Harness(946, size: const Size(1280, 800)),
    'long label far below': () => _Harness(946, longAt: 900),
    'long label at the top': () => _Harness(946, longAt: 3),
  }.entries) {
    testWidgets('same pixels, size and extent as the full build: '
        '${variant.key}', (tester) async {
      final results = await _bothPaths(tester, variant.value, (h) async {
        final shots = <Object>[
          h.panel(tester),
          h.position(tester).maxScrollExtent,
        ];
        for (final f in [0.0, 0.37, 0.5, 1.0]) {
          final position = h.position(tester);
          position.jumpTo(position.maxScrollExtent * f);
          await tester.pump();
          shots.add(await h.pixels(tester));
          await tester.pump(const Duration(milliseconds: 200));
          shots.add(await h.pixels(tester));
        }
        return shots;
      });
      expect(results[1], results[0]);
    });
  }

  testWidgets('a label that arrives later widens the menu at the same frame', (
    tester,
  ) async {
    final results = await _bothPaths(
      tester,
      () => _Harness(400, lateAt: [5, 350]),
      (h) async {
        final position = h.position(tester);
        position.jumpTo(position.maxScrollExtent / 2);
        await tester.pump();
        final widths = [h.panel(tester).width];
        for (final (i, label) in [(350, 'ק' * 10), (5, 'ק' * 13)]) {
          // כמו באפליקציה: התשובה מגיעה בין פריימים.
          h.late[i]!.complete(label);
          await tester.idle();
          for (var frame = 0; frame < 3; frame++) {
            await tester.pump();
            widths.add(h.panel(tester).width);
          }
        }
        return [...widths, await h.pixels(tester)];
      },
    );
    expect(results[0][6], greaterThan(results[0][3] as double));
    expect(results[0][3], greaterThan(results[0][0] as double));
    expect(results[1], results[0]);
  });

  testWidgets('the keyboard walks every row the same way', (tester) async {
    final results = await _bothPaths(tester, () => _Harness(300), (h) async {
      final steps = <Object?>[];
      Future<void> key(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        steps.add(h.key.currentState!.debugKeyboardActiveId);
        final open = find.text('חלונית').evaluate().isNotEmpty;
        steps.add(open ? h.position(tester).pixels : null);
      }

      await key(LogicalKeyboardKey.arrowDown);
      await key(LogicalKeyboardKey.arrowDown);
      await key(LogicalKeyboardKey.arrowLeft);
      await key(LogicalKeyboardKey.arrowUp); // מהראשונה לאחרונה
      for (var i = 0; i < 320; i++) {
        await key(LogicalKeyboardKey.arrowDown);
      }
      await key(LogicalKeyboardKey.end);
      await key(LogicalKeyboardKey.home);
      for (var i = 0; i < 40; i++) {
        await key(LogicalKeyboardKey.arrowUp);
      }
      await key(LogicalKeyboardKey.enter);
      steps.add(h.taps.toList());
      return steps;
    });
    expect(results[1], results[0]);
  });

  testWidgets('End and Home paint the same first frame as eager rows', (
    tester,
  ) async {
    final results = await _bothPaths(
      tester,
      () => _Harness(300, textScale: 1.5, size: const Size(360, 600)),
      (h) async {
        await h.enterSubmenuByKeyboard(tester);
        final frames = <Uint8List>[];
        for (final (key, expected) in [
          (LogicalKeyboardKey.end, 'ק299'),
          (LogicalKeyboardKey.home, 'חלונית'),
        ]) {
          await tester.sendKeyEvent(key);
          await tester.pump();
          frames.add(await h.pixels(tester));
          await tester.pumpAndSettle();
          expect(find.text(expected).hitTestable(), findsOneWidget);
          if (!debugBuildAllMenuRows) expect(h.builtRows(), lessThan(80));
        }
        return frames;
      },
    );
    for (final (i, eagerFrame) in results[0].indexed) {
      expect(listEquals(results[1][i], eagerFrame), isTrue);
    }
  });

  testWidgets('End then Enter before the next frame closes safely', (
    tester,
  ) async {
    await _bothPaths(tester, () => _Harness(300), (h) async {
      await h.enterSubmenuByKeyboard(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(h.taps, [299]);
    });
  });

  testWidgets('a click after a fast scroll opens the row under the pointer', (
    tester,
  ) async {
    final results = await _bothPaths(tester, () => _Harness(946), (h) async {
      final position = h.position(tester);
      for (final f in [0.9, 0.1, 0.63]) {
        position.jumpTo(position.maxScrollExtent * f);
        await tester.pump();
      }
      await tester.tapAt(h.panel(tester).center);
      await tester.pumpAndSettle();
      return h.taps.toList();
    });
    expect(results[0], hasLength(1));
    expect(results[1], results[0]);
  });

  testWidgets('a refresh while scrolled keeps the rows and the offset', (
    tester,
  ) async {
    final results = await _bothPaths(tester, () => _Harness(400), (h) async {
      final position = h.position(tester);
      position.jumpTo(position.maxScrollExtent / 2);
      await tester.pumpAndSettle();
      h.refresh.add(null);
      await tester.pumpAndSettle();
      return [h.position(tester).pixels, await h.pixels(tester)];
    });
    expect(results[1], results[0]);
  });
  for (final (from, scrolled, to) in [
    (400, 1.0, 100),
    (946, 0.5, 300),
    (400, 1.0, 59),
  ]) {
    testWidgets('a refresh that shortens the list from $from to $to rows', (
      tester,
    ) async {
      final results = await _bothPaths(tester, () => _Harness(from), (h) async {
        final position = h.position(tester);
        position.jumpTo(position.maxScrollExtent * scrolled);
        await tester.pumpAndSettle();
        h.count = to;
        h.refresh.add(null);
        await tester.pump();
        final shots = <Object?>[await h.pixels(tester)];
        await tester.pumpAndSettle();
        shots.addAll([
          h.position(tester).pixels,
          h.panel(tester),
          await h.pixels(tester),
        ]);
        return shots;
      });
      expect(results[1], results[0]);
    });
  }

  group('screen reader', () {
    testWidgets('scroll actions reach and activate the last row', (
      tester,
    ) async {
      final results = await _bothPaths(tester, () => _Harness(946), (h) async {
        final positions = <double>[];
        final built = <int>[];
        final position = h.position(tester);
        while (position.pixels < position.maxScrollExtent) {
          tester.semantics.scrollUp(scrollable: find.semantics.scrollable());
          await tester.pumpAndSettle();
          positions.add(position.pixels);
          built.add(h.builtRows());
          expect(positions.length, lessThan(300));
        }
        tester.semantics.tap(find.semantics.byLabel('ק945').first);
        await tester.pumpAndSettle();
        return [positions, h.taps.toList(), built];
      });
      expect(results[0][1], [945]);
      expect(results[1].sublist(0, 2), results[0].sublist(0, 2));
      expect((results[1][2] as List<int>).every((n) => n < 80), isTrue);
    });

    testWidgets('the keyboard reaches and activates the last row', (
      tester,
    ) async {
      final h = _Harness(946);
      await h.mount(tester);
      for (final key in [
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowLeft,
        LogicalKeyboardKey.arrowUp, // מהראשונה לאחרונה
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }
      expect(find.semantics.byLabel('ק945'), findsAny);
      expect(h.builtRows(), lessThan(80));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(h.taps, [945]);
      await h.dispose();
    });

    testWidgets('showOnScreen on the last built row builds the next rows', (
      tester,
    ) async {
      final h = _Harness(946);
      await h.mount(tester);
      var next = 0;
      while (find.semantics.byLabel('ק945').evaluate().isEmpty) {
        final labels = [
          for (final n in find.semantics.byLabel(RegExp(r'^ק\d+$')).evaluate())
            int.parse(n.label.substring(1)),
        ];
        final last = labels.reduce(max);
        expect(last, greaterThan(next));
        next = last;
        tester.semantics.showOnScreen(find.semantics.byLabel('ק$last').first);
        await tester.pumpAndSettle();
        expect(h.builtRows(), lessThan(80));
      }
      tester.semantics.tap(find.semantics.byLabel('ק945').first);
      await tester.pumpAndSettle();
      expect(h.taps, [945]);
      await h.dispose();
    });

    testWidgets('a focused row that leaves the window causes no error', (
      tester,
    ) async {
      final h = _Harness(946);
      await h.mount(tester);
      final row = find.semantics.byLabel('ק1').first;
      tester.semantics.performAction(
        row,
        SemanticsAction.didGainAccessibilityFocus,
        checkForAction: false,
      );
      tester.semantics.performAction(row, SemanticsAction.focus);
      await tester.pumpAndSettle();
      final position = h.position(tester);
      for (final f in [1.0, 0.5, 0.0, 1.0]) {
        position.jumpTo(position.maxScrollExtent * f);
        await tester.pump();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      expect(find.semantics.byLabel('ק945'), findsAny);
      expect(find.semantics.byLabel('ק1'), findsNothing);
      position.jumpTo(0);
      await tester.pumpAndSettle();
      tester.semantics.tap(find.semantics.byLabel('ק1').first);
      await tester.pumpAndSettle();
      expect(h.taps, [1]);
      await h.dispose();
    });

    testWidgets('the hidden template row is not in the semantics tree', (
      tester,
    ) async {
      final h = _Harness(946, longAt: 900);
      await h.mount(tester);
      final long = h.label(900);
      expect(find.text(long, skipOffstage: false), findsOneWidget);
      expect(find.semantics.byLabel(long), findsNothing);
      final position = h.position(tester);
      position.jumpTo(position.maxScrollExtent * 900 / 946);
      await tester.pumpAndSettle();
      expect(find.semantics.byLabel(long), findsAny);
      await h.dispose();
    });
  });
}
