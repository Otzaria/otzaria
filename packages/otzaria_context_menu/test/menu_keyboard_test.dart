import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria_context_menu/otzaria_context_menu.dart';

MenuPresentation _presentation() => MenuPresentation(
  metrics: AppMenuMetrics.create(compactMenus: false),
  borderRadius: BorderRadius.circular(8),
  iconBuilder: (context, icon, size, color, mirrorForRtl) =>
      SizedBox.square(dimension: size),
  selectedMarkBuilder: (context, size, color) => const Text('✓'),
  submenuArrowBuilder: (context, openToRight, size, color) =>
      Text(openToRight ? '›' : '‹'),
  downArrowBuilder: (context, size, color) => const Text('⌄'),
);

class _Harness {
  _Harness({this.textDirection = TextDirection.rtl, this.withRows = false});

  final TextDirection textDirection;
  final bool withRows;
  final key = GlobalKey<ContextMenuRegionState>();
  final focus = FocusNode();
  final text = TextEditingController(text: 'טקסט עברי מסומן');
  final taps = <String>[];
  final openings = <Offset>[];

  /// מקשים שהגיעו לרכיב שמעל האזור, כלומר לא נבלעו ב-early handler.
  final reached = <KeyEvent>[];

  Iterable<LogicalKeyboardKey> reachedKeys<T extends KeyEvent>() =>
      reached.whereType<T>().map((event) => event.logicalKey);

  Future<void> mount(WidgetTester tester, {bool open = true}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: textDirection,
          child: Scaffold(
            body: Focus(
              canRequestFocus: false,
              onKeyEvent: (_, event) {
                reached.add(event);
                return KeyEventResult.ignored;
              },
              child: ContextMenuRegion(
                key: key,
                presentation: _presentation(),
                registerEscape: _registerEarly,
                menuBuilder: (_, position) {
                  openings.add(position);
                  return _entries();
                },
                child: Center(
                  child: TextField(focusNode: focus, controller: text),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    focus.requestFocus();
    text.selection = const TextSelection(baseOffset: 0, extentOffset: 4);
    await tester.pumpAndSettle();
    if (open) {
      await key.currentState!.openMenuAt(const Offset(200, 150));
      await tester.pumpAndSettle();
    }
  }

  List<AppContextMenuEntry> _entries() => [
    if (withRows) ...[
      AppContextMenuEntry.iconRow([
        AppContextMenuIconAction(
          icon: Icons.copy,
          label: 'העתק',
          onTap: () => taps.add('copy'),
        ),
        AppContextMenuIconAction(
          icon: Icons.link,
          label: 'קישור',
          submenuBuilder: () => [
            AppContextMenuSubAction(
              label: 'קישור א',
              onTap: () => taps.add('link-a'),
            ),
            AppContextMenuSubAction(
              label: 'קישור ב',
              onTap: () => taps.add('link-b'),
            ),
          ],
        ),
        const AppContextMenuIconAction(icon: Icons.share, label: 'שתף'),
        AppContextMenuIconAction(
          icon: Icons.print,
          label: 'הדפס',
          onTap: () => taps.add('print'),
        ),
      ]),
      const AppContextMenuEntry.divider(),
    ],
    AppContextMenuEntry(label: 'א', onTap: () => taps.add('א')),
    const AppContextMenuEntry.divider(),
    const AppContextMenuEntry(label: 'ב מושבת', enabled: false),
    AppContextMenuEntry(
      label: 'ג',
      children: [
        AppContextMenuEntry(label: 'ג1', onTap: () => taps.add('ג1')),
        const AppContextMenuEntry(label: 'ג2 מושבת', enabled: false),
        AppContextMenuEntry(
          label: 'ג3',
          children: [
            AppContextMenuEntry(label: 'ד1', onTap: () => taps.add('ד1')),
          ],
        ),
      ],
    ),
    AppContextMenuEntry(label: 'ה', onTap: () => taps.add('ה')),
  ];

  String? get active => key.currentState!.debugKeyboardActiveId;

  void dispose() {
    focus.dispose();
    text.dispose();
  }
}

/// מחבר את הטיפול במקשים ל-early handler האמיתי, כמו ש-EscapeLayers עושה באפליקציה.
VoidCallback _registerEarly(OnKeyEventCallback handler) {
  FocusManager.instance.addEarlyKeyEventHandler(handler);
  return () => FocusManager.instance.removeEarlyKeyEventHandler(handler);
}

Future<void> _press(
  WidgetTester tester,
  _Harness h,
  LogicalKeyboardKey logical,
) async {
  await tester.sendKeyEvent(logical);
  await tester.pumpAndSettle();
}

Color? _highlightColor(WidgetTester tester, String id) {
  final finder = find.byKey(ValueKey('menu-keyboard-highlight:$id'));
  if (finder.evaluate().isEmpty) return null;
  final box = tester.widget<DecoratedBox>(finder);
  return (box.decoration as BoxDecoration).color;
}

void main() {
  testWidgets('arrow down skips dividers and disabled rows, then wraps', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.mount(tester);
    expect(h.active, isNull);

    await _press(tester, h, LogicalKeyboardKey.arrowDown);
    expect(h.active, '0');
    await _press(tester, h, LogicalKeyboardKey.arrowDown);
    expect(h.active, '3', reason: 'מדלג על מפריד ועל פריט מושבת');
    await _press(tester, h, LogicalKeyboardKey.arrowDown);
    expect(h.active, '4');
    await _press(tester, h, LogicalKeyboardKey.arrowDown);
    expect(h.active, '0');
    expect(_highlightColor(tester, '0')?.a, greaterThan(0));
    expect(_highlightColor(tester, '4')?.a, 0);
  });

  testWidgets('arrow up from no selection starts at the last row', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.mount(tester);
    await _press(tester, h, LogicalKeyboardKey.arrowUp);
    expect(h.active, '4');
    await _press(tester, h, LogicalKeyboardKey.arrowUp);
    expect(h.active, '3');
  });

  testWidgets('Home and End jump to the first and last enabled rows', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.mount(tester);
    await _press(tester, h, LogicalKeyboardKey.end);
    expect(h.active, '4');
    await _press(tester, h, LogicalKeyboardKey.home);
    expect(h.active, '0');
  });

  testWidgets('Enter and Space activate the row and close the menu', (
    tester,
  ) async {
    for (final activator in [
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.space,
    ]) {
      final h = _Harness();
      addTearDown(h.dispose);
      await h.mount(tester);
      await _press(tester, h, LogicalKeyboardKey.arrowDown);
      await _press(tester, h, activator);
      expect(h.taps, ['א']);
      expect(find.text('ג'), findsNothing, reason: 'התפריט נסגר');
      expect(h.active, isNull);
    }
  });

  testWidgets('Enter and Space are swallowed even without a selected row', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.mount(tester);
    for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
      await _press(tester, h, key);
    }
    expect(h.reached, isEmpty, reason: 'לא מגיעים לרכיב הממוקד או לקורא');
    expect(h.taps, isEmpty);
    expect(find.text('ג'), findsOneWidget, reason: 'התפריט נשאר פתוח');
  });

  testWidgets('the key-up and repeat of the activating key are swallowed', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.mount(tester);
    await _press(tester, h, LogicalKeyboardKey.arrowDown);
    h.reached.clear();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(h.taps, ['א']);
    expect(find.text('ג'), findsNothing, reason: 'התפריט נסגר');
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    expect(h.reached, isEmpty, reason: 'ההמשך של אותה לחיצה לא מגיע לרכיב');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(
      h.reachedKeys<KeyDownEvent>(),
      contains(LogicalKeyboardKey.enter),
      reason: 'לחיצה חדשה אחרי השחרור עוברת כרגיל',
    );
  });

  testWidgets('navigation keeps the source focus and its selection', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.mount(tester);
    await _press(tester, h, LogicalKeyboardKey.arrowDown);
    await _press(tester, h, LogicalKeyboardKey.arrowDown);
    await _press(tester, h, LogicalKeyboardKey.arrowDown);
    expect(h.focus.hasPrimaryFocus, true);
    expect(
      h.text.selection,
      const TextSelection(baseOffset: 0, extentOffset: 4),
    );
  });

  testWidgets('RTL: left opens a submenu and right closes it', (tester) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.mount(tester);
    await _press(tester, h, LogicalKeyboardKey.arrowDown);
    await _press(tester, h, LogicalKeyboardKey.arrowDown);
    expect(h.active, '3');

    await _press(tester, h, LogicalKeyboardKey.arrowLeft);
    expect(find.text('ג1'), findsOneWidget);
    expect(h.active, '3/0');

    await _press(tester, h, LogicalKeyboardKey.arrowDown);
    expect(h.active, '3/2', reason: 'מדלג על ג2 המושבת');
    await _press(tester, h, LogicalKeyboardKey.arrowLeft);
    expect(find.text('ד1'), findsOneWidget);
    expect(h.active, '3/2/0');

    await _press(tester, h, LogicalKeyboardKey.arrowRight);
    expect(find.text('ד1'), findsNothing);
    expect(h.active, '3/2');
    await _press(tester, h, LogicalKeyboardKey.arrowRight);
    expect(find.text('ג1'), findsNothing);
    expect(h.active, '3');
    expect(find.text('ג'), findsOneWidget, reason: 'התפריט הראשי נשאר');
  });

  testWidgets('LTR: right opens a submenu and left closes it', (tester) async {
    final h = _Harness(textDirection: TextDirection.ltr);
    addTearDown(h.dispose);
    await h.mount(tester);
    await _press(tester, h, LogicalKeyboardKey.end);
    await _press(tester, h, LogicalKeyboardKey.arrowUp);
    expect(h.active, '3');
    await _press(tester, h, LogicalKeyboardKey.arrowRight);
    expect(h.active, '3/0');
    await _press(tester, h, LogicalKeyboardKey.arrowLeft);
    expect(h.active, '3');
    expect(find.text('ג1'), findsNothing);
  });

  testWidgets('Enter on a submenu row opens it and a child activates', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.mount(tester);
    await _press(tester, h, LogicalKeyboardKey.end);
    await _press(tester, h, LogicalKeyboardKey.arrowUp);
    await _press(tester, h, LogicalKeyboardKey.enter);
    expect(h.active, '3/0');
    await _press(tester, h, LogicalKeyboardKey.enter);
    expect(h.taps, ['ג1']);
    expect(find.text('ג'), findsNothing);
  });

  testWidgets('Escape closes only the deepest submenu and the cursor follows', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.mount(tester);
    await _press(tester, h, LogicalKeyboardKey.end);
    await _press(tester, h, LogicalKeyboardKey.arrowUp);
    await _press(tester, h, LogicalKeyboardKey.arrowLeft);
    await _press(tester, h, LogicalKeyboardKey.arrowDown);
    await _press(tester, h, LogicalKeyboardKey.arrowLeft);
    expect(h.active, '3/2/0');

    await _press(tester, h, LogicalKeyboardKey.escape);
    expect(find.text('ד1'), findsNothing);
    expect(find.text('ג1'), findsOneWidget);
    expect(h.active, '3/2');

    await _press(tester, h, LogicalKeyboardKey.escape);
    expect(find.text('ג1'), findsNothing);
    expect(find.text('ג'), findsOneWidget);
    expect(h.active, '3');

    await _press(tester, h, LogicalKeyboardKey.escape);
    expect(find.text('ג'), findsNothing);
  });

  testWidgets('moving to another row closes the submenu that was open', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.mount(tester);
    await _press(tester, h, LogicalKeyboardKey.end);
    await _press(tester, h, LogicalKeyboardKey.arrowUp);
    await _press(tester, h, LogicalKeyboardKey.arrowLeft);
    expect(find.text('ג1'), findsOneWidget);
    await _press(tester, h, LogicalKeyboardKey.arrowRight);
    await _press(tester, h, LogicalKeyboardKey.arrowDown);
    expect(h.active, '4');
    expect(find.text('ג1'), findsNothing);
  });

  testWidgets('shortcuts with Ctrl pass through while the menu is open', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.mount(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(
      h.reachedKeys<KeyDownEvent>(),
      contains(LogicalKeyboardKey.arrowDown),
    );
    expect(h.active, isNull);
  });

  testWidgets('Shift+arrow passes through so selection can still extend', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.mount(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(h.active, isNull);
    expect(
      h.text.selection,
      isNot(const TextSelection(baseOffset: 0, extentOffset: 4)),
      reason: 'שדה הטקסט קיבל את המקש והרחיב את הבחירה',
    );
  });

  testWidgets('handled arrows are swallowed including their key-up', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.mount(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(h.reached.whereType<KeyEvent>().map((e) => e.logicalKey), isEmpty);
  });

  testWidgets('arrows reach the content when no menu is open', (tester) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.mount(tester, open: false);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(
      h.text.selection.isCollapsed,
      true,
      reason: 'שדה הטקסט קיבל את החץ וצמצם את הבחירה',
    );
  });

  testWidgets('arrows are swallowed while the menu is open', (tester) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.mount(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(
      h.text.selection,
      const TextSelection(baseOffset: 0, extentOffset: 4),
      reason: 'החץ לא הגיע לשדה הטקסט',
    );
  });

  testWidgets('arrow after hovering a row continues from the hovered row', (
    tester,
  ) async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.mount(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: tester.getCenter(find.text('ג')));
    await tester.pump();
    await mouse.moveTo(tester.getCenter(find.text('ג')) + const Offset(1, 0));
    await tester.pumpAndSettle();

    await _press(tester, h, LogicalKeyboardKey.arrowDown);
    expect(h.active, '4', reason: 'ממשיך מהפריט שמתחת לעכבר ולא מהראשון');
  });

  group('icon row', () {
    testWidgets('left and right move between actions and skip disabled ones', (
      tester,
    ) async {
      final h = _Harness(withRows: true);
      addTearDown(h.dispose);
      await h.mount(tester);
      await _press(tester, h, LogicalKeyboardKey.arrowDown);
      expect(h.active, '0');
      expect(_highlightColor(tester, '0#0')?.a, greaterThan(0));

      await _press(tester, h, LogicalKeyboardKey.arrowLeft);
      expect(_highlightColor(tester, '0#1')?.a, greaterThan(0));
      await _press(tester, h, LogicalKeyboardKey.arrowLeft);
      expect(
        _highlightColor(tester, '0#3')?.a,
        greaterThan(0),
        reason: 'הפעולה השלישית ללא פעולה ולכן מדולגת',
      );
      await _press(tester, h, LogicalKeyboardKey.arrowRight);
      await _press(tester, h, LogicalKeyboardKey.arrowRight);
      expect(_highlightColor(tester, '0#0')?.a, greaterThan(0));
    });

    testWidgets('Enter runs the selected action', (tester) async {
      final h = _Harness(withRows: true);
      addTearDown(h.dispose);
      await h.mount(tester);
      await _press(tester, h, LogicalKeyboardKey.arrowDown);
      await _press(tester, h, LogicalKeyboardKey.enter);
      expect(h.taps, ['copy']);
    });

    testWidgets('a submenu action opens, navigates and activates', (
      tester,
    ) async {
      final h = _Harness(withRows: true);
      addTearDown(h.dispose);
      await h.mount(tester);
      await _press(tester, h, LogicalKeyboardKey.arrowDown);
      await _press(tester, h, LogicalKeyboardKey.arrowLeft);
      await _press(tester, h, LogicalKeyboardKey.enter);
      expect(find.text('קישור א'), findsOneWidget);
      expect(h.active, '0#1/0');
      await _press(tester, h, LogicalKeyboardKey.arrowDown);
      expect(h.active, '0#1/1');
      await _press(tester, h, LogicalKeyboardKey.enter);
      expect(h.taps, ['link-b']);
    });

    testWidgets('down leaves the row to the next row and up returns', (
      tester,
    ) async {
      final h = _Harness(withRows: true);
      addTearDown(h.dispose);
      await h.mount(tester);
      await _press(tester, h, LogicalKeyboardKey.arrowDown);
      await _press(tester, h, LogicalKeyboardKey.arrowDown);
      expect(h.active, '2');
      await _press(tester, h, LogicalKeyboardKey.arrowUp);
      expect(h.active, '0');
    });
  });

  group('open from the keyboard', () {
    for (final shift in [false, true]) {
      testWidgets(
        shift ? 'Shift+F10 opens the menu' : 'the menu key opens the menu',
        (tester) async {
          final h = _Harness();
          addTearDown(h.dispose);
          await h.mount(tester, open: false);
          expect(find.text('ג'), findsNothing);
          if (shift) {
            await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
          }
          await tester.sendKeyEvent(
            shift ? LogicalKeyboardKey.f10 : LogicalKeyboardKey.contextMenu,
          );
          if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
          await tester.pumpAndSettle();
          expect(find.text('ג'), findsOneWidget);
        },
      );
    }

    testWidgets('F10 without Shift does nothing', (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      await h.mount(tester, open: false);
      await tester.sendKeyEvent(LogicalKeyboardKey.f10);
      await tester.pumpAndSettle();
      expect(find.text('ג'), findsNothing);
    });

    testWidgets('the menu opens beside the focused field, not at the pointer', (
      tester,
    ) async {
      final h = _Harness();
      addTearDown(h.dispose);
      await h.mount(tester, open: false);
      final field = tester.getRect(find.byType(TextField));
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(h.openings, hasLength(1));
      expect(field.contains(h.openings.single), true);
    });

    testWidgets('the key while the menu is open closes it', (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      await h.mount(tester);
      final before = h.openings.length;
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(h.openings.length, before, reason: 'לא נפתח תפריט נוסף');
      expect(find.text('ג'), findsNothing);
    });

    testWidgets('focus outside the region does not open its menu', (
      tester,
    ) async {
      final h = _Harness();
      addTearDown(h.dispose);
      final outside = FocusNode();
      addTearDown(outside.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                ContextMenuRegion(
                  key: h.key,
                  presentation: _presentation(),
                  registerEscape: (handler) => () {},
                  menuBuilder: (_, _) => [
                    AppContextMenuEntry(label: 'א', onTap: () {}),
                  ],
                  child: const SizedBox(width: 100, height: 100),
                ),
                TextField(focusNode: outside),
              ],
            ),
          ),
        ),
      );
      outside.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(find.text('א'), findsNothing);
    });

    /// שלושה אזורים בגובה 100 זה מתחת לזה, כמו שורות בקורא, תחת צומת פוקוס אחד.
    Future<void> pumpThreeRegions(
      WidgetTester tester, {
      required FocusNode focus,
      Widget Function(Widget regions)? wrap,
      List<String> labels = const ['ראשון', 'אמצעי', 'אחרון'],
    }) async {
      Widget region(String label) => ContextMenuRegion(
        presentation: _presentation(),
        registerEscape: _registerEarly,
        menuBuilder: (_, _) => [
          AppContextMenuEntry(label: label, onTap: () {}),
        ],
        child: SizedBox(key: ValueKey(label), width: 200, height: 100),
      );
      final regions = Column(
        mainAxisSize: MainAxisSize.min,
        children: [for (final label in labels) region(label)],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: Focus(
                focusNode: focus,
                child: wrap == null ? regions : wrap(regions),
              ),
            ),
          ),
        ),
      );
      focus.requestFocus();
      await tester.pumpAndSettle();
    }

    testWidgets('focus above many regions opens the one under the pointer', (
      tester,
    ) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await pumpThreeRegions(tester, focus: focus);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(
        location: tester.getCenter(find.byKey(const ValueKey('אחרון'))),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(find.text('אחרון'), findsOneWidget);
      expect(find.text('ראשון'), findsNothing);
    });

    testWidgets('keyboard only: no pointer at all still opens a menu', (
      tester,
    ) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await pumpThreeRegions(tester, focus: focus);
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(
        find.text('אמצעי'),
        findsOneWidget,
        reason: 'האזור שבמרכז השטח הנראה של הצומת הממוקד',
      );
    });

    testWidgets('a pointer outside every region falls back to the center', (
      tester,
    ) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await pumpThreeRegions(tester, focus: focus);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(780, 580));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(find.text('אמצעי'), findsOneWidget);
    });

    testWidgets('the menu opens at the start of the current selection', (
      tester,
    ) async {
      final area = GlobalKey<SelectableRegionState>();
      final focus = FocusNode();
      addTearDown(focus.dispose);
      final positions = <String, Offset>{};
      Widget region(String label) => ContextMenuRegion(
        presentation: _presentation(),
        registerEscape: _registerEarly,
        menuBuilder: (_, position) {
          positions[label] = position;
          return [AppContextMenuEntry(label: 'תפריט $label', onTap: () {})];
        },
        child: SizedBox(
          height: 100,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(label),
          ),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SelectableRegion(
              key: area,
              focusNode: focus,
              selectionControls: materialTextSelectionControls,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [region('ראשון'), region('שני'), region('שלישי')],
              ),
            ),
          ),
        ),
      );
      focus.requestFocus();
      await tester.pumpAndSettle();
      area.currentState!.selectAll();
      await tester.pumpAndSettle();
      focus.requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(
        find.text('תפריט ראשון'),
        findsOneWidget,
        reason: 'תחילת הבחירה, ולא האזור שבמרכז (השני)',
      );
      expect(positions.keys, ['ראשון']);
      expect(positions['ראשון']!.dy, lessThan(100));
    });

    testWidgets('focus in another text field does not open a region menu', (
      tester,
    ) async {
      final outside = FocusNode();
      addTearDown(outside.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                ContextMenuRegion(
                  presentation: _presentation(),
                  registerEscape: _registerEarly,
                  menuBuilder: (_, _) => [
                    AppContextMenuEntry(label: 'תפריט אזור', onTap: () {}),
                  ],
                  child: const SizedBox(
                    key: ValueKey('אזור'),
                    width: 200,
                    height: 100,
                  ),
                ),
                TextField(focusNode: outside),
              ],
            ),
          ),
        ),
      );
      outside.requestFocus();
      await tester.pumpAndSettle();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(
        location: tester.getCenter(find.byKey(const ValueKey('אזור'))),
      );
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(find.text('תפריט אזור'), findsNothing);
    });

    group('multiple windows', () {
      testWidgets('only the region of the active window opens', (tester) async {
        final focusA = FocusNode();
        final focusB = FocusNode();
        addTearDown(focusA.dispose);
        addTearDown(focusB.dispose);
        final keyA = GlobalKey<ContextMenuRegionState>();
        var activeA = false;
        Widget region(String label, FocusNode node, bool Function() active) =>
            ContextMenuRegion(
              key: label == 'A' ? keyA : null,
              presentation: _presentation(),
              registerEscape: _registerEarly,
              isActiveWindow: (_) => active(),
              menuBuilder: (_, _) => [
                AppContextMenuEntry(label: 'תפריט $label', onTap: () {}),
              ],
              child: TextField(focusNode: node),
            );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  region('A', focusA, () => activeA),
                  region('B', focusB, () => !activeA),
                ],
              ),
            ),
          ),
        );

        focusA.requestFocus();
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
        await tester.pumpAndSettle();
        expect(find.text('תפריט A'), findsNothing, reason: 'חלון ברקע');

        await keyA.currentState!.openMenuAt(const Offset(100, 300));
        await tester.pumpAndSettle();
        expect(find.text('תפריט A'), findsOneWidget);
        focusB.requestFocus();
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
        await tester.pumpAndSettle();
        expect(
          find.text('תפריט B'),
          findsOneWidget,
          reason: 'תפריט פתוח בחלון אחר לא חוסם את החלון הפעיל',
        );
      });
    });

    testWidgets('a single region under the focused node opens at its center', (
      tester,
    ) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      final key = GlobalKey<ContextMenuRegionState>();
      final positions = <Offset>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Focus(
              focusNode: focus,
              child: ContextMenuRegion(
                key: key,
                presentation: _presentation(),
                registerEscape: _registerEarly,
                menuBuilder: (_, position) {
                  positions.add(position);
                  return [AppContextMenuEntry(label: 'פריט', onTap: () {})];
                },
                child: const SizedBox(width: 200, height: 100),
              ),
            ),
          ),
        ),
      );
      focus.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(find.text('פריט'), findsOneWidget);
      expect(positions.single, tester.getCenter(find.byType(SizedBox).first));
    });

    testWidgets('an empty menu stays closed and the key is not swallowed', (
      tester,
    ) async {
      final key = GlobalKey<ContextMenuRegionState>();
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ContextMenuRegion(
              key: key,
              presentation: _presentation(),
              registerEscape: (handler) => () {},
              menuBuilder: (_, _) => const [],
              child: TextField(focusNode: focus),
            ),
          ),
        ),
      );
      focus.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
