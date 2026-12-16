import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/tab_drag_preview.dart';
import 'package:otzaria/navigation/view/reading_tab_strip.dart';
import 'package:otzaria/navigation/view/tab_visuals.dart';
import 'package:otzaria/tabs/models/tab.dart';

const _colors = [Color(0xFFFF0000), Color(0xFF00FF00), Color(0xFF0000FF)];

class _Tab extends OpenedTab {
  _Tab(super.title);

  @override
  OpenedTab clone() => _Tab(title);

  @override
  Map<String, dynamic> toJson() => {'type': '_Tab', 'title': title};
}

class _Page extends StatefulWidget {
  const _Page({
    super.key,
    required this.tab,
    required this.color,
    required this.onBuild,
  });

  final OpenedTab tab;
  final Color color;
  final VoidCallback onBuild;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    widget.onBuild();
    return TabContentBoundary(
      key: AppWindowKeys.of(context).tabContentBoundaries.keyFor(widget.tab),
      child: ColoredBox(color: widget.color),
    );
  }
}

class _Host extends StatefulWidget {
  const _Host({
    super.key,
    required this.tabs,
    required this.builds,
    this.vertical = false,
    this.collapsed = false,
    this.onSnapshot,
  });

  final List<OpenedTab> tabs;
  final Map<OpenedTab, int> builds;
  final bool vertical;
  final bool collapsed;
  final void Function(OpenedTab, TabWindowPreview, Object)? onSnapshot;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  final _pages = PageController();
  late List<OpenedTab> tabs = List.of(widget.tabs);
  int selected = 0;
  int activations = 0;

  /// מסך שאינו עיון: הרצועה יורדת מהעץ והתוכן נשאר חי בלי להצטייר.
  bool reading = true;

  void setReading(bool value) => setState(() => reading = value);

  void select(int index) {
    setState(() {
      selected = index;
      activations++;
    });
    _pages.jumpToPage(index);
  }

  void remove(OpenedTab tab) {
    setState(() {
      final current = tabs[selected];
      tabs = List.of(tabs)..remove(tab);
      selected = tabs.contains(current) ? tabs.indexOf(current) : 0;
    });
    _pages.jumpToPage(selected);
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strip = ReadingTabStrip(
      tabs: tabs,
      selectedIndex: selected,
      widths: [for (final _ in tabs) widget.vertical ? 40 : 100],
      axis: widget.vertical ? Axis.vertical : Axis.horizontal,
      crossExtent: widget.vertical ? (widget.collapsed ? 48 : 120) : null,
      stripColor: const Color(0xFFF2EBE0),
      onReorder: (_, _) {},
      onTabSnapshot: widget.onSnapshot,
      tabBuilder: (tab, index, extent) => SizedBox(
        width: widget.vertical ? (widget.collapsed ? 48 : 120) : extent,
        height: widget.vertical ? extent : 40,
        child: TabTitleTooltip(
          title: tab.title,
          message: 'הספר ${tab.title}',
          alwaysShow: widget.collapsed,
          child: GestureDetector(
            key: ObjectKey(tab),
            onTap: () => select(index),
            child: Center(
              child: widget.collapsed
                  ? const Icon(Icons.book)
                  : Text(tab.title),
            ),
          ),
        ),
      ),
    );
    final pages = Expanded(
      child: Offstage(
        offstage: !reading,
        child: RepaintBoundary(
          key: AppWindowKeys.current.windowContentBoundary,
          child: PageView(
            controller: _pages,
            children: [
              for (final tab in tabs)
                _Page(
                  key: ObjectKey(tab),
                  tab: tab,
                  color: _colors[widget.tabs.indexOf(tab)],
                  onBuild: () => widget.builds.update(
                    tab,
                    (count) => count + 1,
                    ifAbsent: () => 1,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    return MaterialApp(
      theme: ThemeData(
        platform: TargetPlatform.windows,
        tooltipTheme: const TooltipThemeData(waitDuration: Duration.zero),
      ),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: widget.vertical
              ? Row(
                  children: [
                    SizedBox(width: widget.collapsed ? 48 : 120, child: strip),
                    pages,
                  ],
                )
              : Column(
                  children: [
                    SizedBox(
                      height: 40,
                      child: reading ? strip : const Text('ספרייה'),
                    ),
                    pages,
                  ],
                ),
        ),
      ),
    );
  }
}

Finder _tab(OpenedTab tab) => find.byWidgetPredicate(
  (widget) => widget is GestureDetector && widget.key == ObjectKey(tab),
);

Future<void> _nativeFrames(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(done(), isTrue, reason: 'native image work must complete');
}

Future<TestGesture> _hover(WidgetTester tester, OpenedTab tab) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: const Offset(5, 700));
  addTearDown(mouse.removePointer);
  await mouse.moveTo(tester.getCenter(_tab(tab)));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return mouse;
}

Future<ui.Image> _shownImage(WidgetTester tester) async {
  await _nativeFrames(
    tester,
    () => find.byType(RawImage).evaluate().isNotEmpty,
  );
  return tester.widget<RawImage>(find.byType(RawImage).first).image!;
}

Future<Color> _centerColor(WidgetTester tester, ui.Image image) async {
  return (await tester.runAsync(() async {
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final offset = ((image.height ~/ 2) * image.width + image.width ~/ 2) * 4;
    return Color.fromARGB(
      data!.getUint8(offset + 3),
      data.getUint8(offset),
      data.getUint8(offset + 1),
      data.getUint8(offset + 2),
    );
  }))!;
}

void main() {
  setUp(AppWindowKeys.current.tabContentBoundaries.debugClear);

  Future<GlobalKey<_HostState>> mount(
    WidgetTester tester,
    List<OpenedTab> tabs,
    Map<OpenedTab, int> builds, {
    bool vertical = false,
    bool collapsed = false,
    void Function(OpenedTab, TabWindowPreview, Object)? onSnapshot,
  }) async {
    tester.view.physicalSize = const Size(800, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final key = GlobalKey<_HostState>();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      AppWindowKeys.current.tabContentBoundaries.debugClear();
      for (final tab in tabs) {
        tab.dispose();
      }
    });
    await tester.pumpWidget(
      _Host(
        key: key,
        tabs: tabs,
        builds: builds,
        vertical: vertical,
        collapsed: collapsed,
        onSnapshot: onSnapshot,
      ),
    );
    await tester.pumpAndSettle();
    return key;
  }

  for (final layout in [
    (name: 'horizontal', vertical: false, collapsed: false),
    (name: 'vertical', vertical: true, collapsed: false),
    (name: 'collapsed vertical', vertical: true, collapsed: true),
  ]) {
    testWidgets('a painted tab has a bounded real thumbnail: ${layout.name}', (
      tester,
    ) async {
      final tabs = [_Tab('א'), _Tab('ב'), _Tab('ג')];
      final host = await mount(
        tester,
        tabs,
        {},
        vertical: layout.vertical,
        collapsed: layout.collapsed,
      );
      host.currentState!.select(1);
      await tester.pumpAndSettle();
      await _hover(tester, tabs[0]);
      final image = await _shownImage(tester);
      expect(await _centerColor(tester, image), _colors[0]);
      expect(image.width, lessThanOrEqualTo(240));
      expect(image.height, lessThanOrEqualTo(170));
      expect(find.text('הספר א'), findsOneWidget);
      expect(host.currentState!.selected, 1);
      expect(host.currentState!.activations, 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'hovering a visited inactive tab keeps its own content and selection',
    (
      tester,
    ) async {
      final tabs = [_Tab('א'), _Tab('ב'), _Tab('ג')];
      final host = await mount(tester, tabs, {});
      await tester.tap(_tab(tabs[1]));
      await tester.pumpAndSettle();
      final mouse = await _hover(tester, tabs[0]);
      expect(await _centerColor(tester, await _shownImage(tester)), _colors[0]);
      await mouse.moveTo(const Offset(5, 700));
      await tester.pumpAndSettle();
      await tester.tap(_tab(tabs[0]));
      await tester.pumpAndSettle();
      await mouse.moveTo(tester.getCenter(_tab(tabs[1])));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(await _centerColor(tester, await _shownImage(tester)), _colors[1]);
      expect(host.currentState!.selected, 0);
      expect(host.currentState!.activations, 2);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a visited tab has a thumbnail after leaving without hovering', (
    tester,
  ) async {
    final tabs = [_Tab('א'), _Tab('ב'), _Tab('ג')];
    final host = await mount(tester, tabs, {});
    await tester.tap(_tab(tabs[1]));
    await tester.pumpAndSettle();
    await tester.tap(_tab(tabs[0]));
    await tester.pumpAndSettle();

    await _hover(tester, tabs[1]);
    expect(await _centerColor(tester, await _shownImage(tester)), _colors[1]);
    expect(host.currentState!.selected, 0);
    expect(host.currentState!.activations, 2);
  });

  testWidgets('thumbnails survive leaving the reading screen and returning', (
    tester,
  ) async {
    final tabs = [_Tab('א'), _Tab('ב'), _Tab('ג')];
    final host = await mount(tester, tabs, {});
    host.currentState!.select(1);
    await tester.pumpAndSettle();
    host.currentState!.select(2);
    await tester.pumpAndSettle();
    host.currentState!.setReading(false);
    await tester.pumpAndSettle();
    host.currentState!.setReading(true);
    await tester.pumpAndSettle();

    final mouse = await _hover(tester, tabs[0]);
    expect(await _centerColor(tester, await _shownImage(tester)), _colors[0]);
    await mouse.moveTo(tester.getCenter(_tab(tabs[1])));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(await _centerColor(tester, await _shownImage(tester)), _colors[1]);
  });

  testWidgets('a capture before the resize frame must not use the old layer', (
    tester,
  ) async {
    final tabs = [_Tab('א')];
    await mount(tester, tabs, {});
    final boundaries = AppWindowKeys.current.tabContentBoundaries;
    tester.view.physicalSize = const Size(900, 800);

    final stale = await tester.runAsync(
      () => boundaries.captureThumbnail(tabs.single),
    );
    addTearDown(() => stale?.dispose());
    expect(stale, isNull);

    await tester.pumpAndSettle();
    final current = await tester.runAsync(
      () => boundaries.captureThumbnail(tabs.single),
    );
    addTearDown(() => current?.dispose());
    expect(current, isNotNull);
  });

  testWidgets('the same physical size at a new DPR invalidates the image', (
    tester,
  ) async {
    final tabs = [_Tab('א')];
    await mount(tester, tabs, {});
    final cache = AppWindowKeys.current.tabThumbnails;
    await tester.runAsync(() => cache.refresh(tabs.single));
    final original = cache.cloneFor(tabs.single);
    addTearDown(() => original?.dispose());
    expect(original, isNotNull);

    tester.view.devicePixelRatio = 2;
    await tester.pumpAndSettle();
    final stale = cache.cloneFor(tabs.single);
    addTearDown(() => stale?.dispose());
    expect(stale, isNull);
  });

  testWidgets('hovering the selected tab shows its title without a thumbnail', (
    tester,
  ) async {
    final tabs = [_Tab('א'), _Tab('ב'), _Tab('ג')];
    final host = await mount(tester, tabs, {});
    await _hover(tester, tabs[0]);
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }

    expect(find.text('הספר א'), findsOneWidget);
    expect(find.byType(RawImage), findsNothing);
    expect(host.currentState!.selected, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a never opened tab shows its title without creating its page', (
    tester,
  ) async {
    final tabs = [_Tab('א'), _Tab('ב'), _Tab('ג')];
    final builds = <OpenedTab, int>{};
    final host = await mount(tester, tabs, builds);
    expect(builds[tabs[2]], isNull);
    expect(
      AppWindowKeys.current.tabContentBoundaries.maybeKeyFor(tabs[2]),
      isNull,
    );
    await _hover(tester, tabs[2]);
    await tester.pumpAndSettle();

    expect(find.text('הספר ג'), findsOneWidget);
    expect(find.byType(RawImage), findsNothing);
    expect(builds[tabs[2]], isNull);
    expect(
      AppWindowKeys.current.tabContentBoundaries.maybeKeyFor(tabs[2]),
      isNull,
    );
    expect(host.currentState!.selected, 0);
    expect(host.currentState!.activations, 0);
  });

  testWidgets('closing the hovered tab releases its displayed clone', (
    tester,
  ) async {
    final tabs = [_Tab('א'), _Tab('ב'), _Tab('ג')];
    final host = await mount(tester, tabs, {});
    host.currentState!.select(1);
    await tester.pumpAndSettle();
    await _hover(tester, tabs[0]);
    final image = await _shownImage(tester);
    host.currentState!.remove(tabs[0]);
    await tester.pumpAndSettle();

    expect(image.debugDisposed, isTrue);
    expect(find.text('הספר א'), findsNothing);
    expect(host.currentState!.tabs, [tabs[1], tabs[2]]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ending a drag does not dispose a later hover thumbnail', (
    tester,
  ) async {
    final tabs = [_Tab('א'), _Tab('ב'), _Tab('ג')];
    final snapshots = <TabWindowPreview>[];
    addTearDown(() {
      for (final preview in snapshots) {
        if (!preview.image.debugDisposed) preview.image.dispose();
      }
    });
    final host = await mount(
      tester,
      tabs,
      {},
      onSnapshot: (_, preview, _) => snapshots.add(preview),
    );
    host.currentState!.select(1);
    await tester.pumpAndSettle();
    final mouse = await _hover(tester, tabs[0]);
    final before = await _shownImage(tester);
    expect(await _centerColor(tester, before), _colors[0]);
    await mouse.moveTo(const Offset(5, 700));
    await tester.pumpAndSettle();

    final start = tester.getCenter(_tab(tabs[0]));
    final drag = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
    );
    try {
      await drag.moveBy(const Offset(-150, 0));
      await tester.pump();
      await _nativeFrames(tester, () => snapshots.isNotEmpty);
    } finally {
      await drag.up();
      await tester.pumpAndSettle();
    }
    for (final preview in snapshots) {
      preview.image.dispose();
    }
    await mouse.moveTo(tester.getCenter(_tab(tabs[0])));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final after = await _shownImage(tester);

    expect(after.debugDisposed, isFalse);
    expect(await _centerColor(tester, after), _colors[0]);
    expect(tester.takeException(), isNull);
  });
}
