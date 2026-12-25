import 'dart:async';
import 'dart:ui' show ImageByteFormat;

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

  final int count;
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

  Finder get _submenuScrollable => find
      .ancestor(
        of: find.text('חלונית'),
        matching: find.byType(Scrollable),
      )
      .first;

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

/// בלי קורא מסך, כמו אצל רוב המשתמשים; הנתיב הרגיל נבדק עם [_bothPaths].
void _test(String description, WidgetTesterCallback body) =>
    testWidgets(description, body, semanticsEnabled: false);

void main() {
  _test('a long submenu builds only the rows near the visible area', (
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

  _test('at the threshold every row is built as before', (tester) async {
    // שורת הפתיחה, 2 מפרידים ו-57 קישורים: 60 שורות.
    final h = _Harness(57);
    await h.mount(tester);
    expect(h.builtRows(), 1 + 1 + 57);
    await h.dispose();
  });
}
