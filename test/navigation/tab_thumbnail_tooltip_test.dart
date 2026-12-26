import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/tab_thumbnail_cache.dart';
import 'package:otzaria/navigation/view/tab_thumbnail_tooltip.dart';
import 'package:otzaria/navigation/view/tab_visuals.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';

import '../support/golden_fonts.dart';

final _imageHandles = <ui.Image>[];
final _caches = <TabThumbnailCache>[];

void _trackResources() {
  _imageHandles.clear();
  _caches.clear();
  addTearDown(() {
    for (final cache in _caches) {
      cache.dispose();
    }
    for (final image in _imageHandles) {
      if (!image.debugDisposed) image.dispose();
    }
  });
}

const _target = ValueKey('thumbnail-tab-target');
const _message = 'כותרת הספר המלאה — פרק ראשון, פירוש והערות';

Future<ui.Image> _image() async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    const Rect.fromLTWH(0, 0, 80, 50),
    Paint()..color = const Color(0xFF174A80),
  );
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(80, 50);
    _imageHandles.add(image);
    return image;
  } finally {
    picture.dispose();
  }
}

ThemeData _theme(String name) => AppThemeData.light(
  AppThemeData.createColorScheme(
    name == 'white' ? AppSeedColors.white : AppSeedColors.defaultLight,
    name == 'dark' ? Brightness.dark : Brightness.light,
  ),
  compactMenuMode: false,
  variant: AppThemeVariant.ofSeed(
    name == 'white' ? AppSeedColors.white : AppSeedColors.defaultLight,
  ),
).copyWith(platform: TargetPlatform.windows);

Widget _host({
  required Object tab,
  required TabThumbnailCache cache,
  ThemeData? theme,
  double textScale = 1,
  bool scoped = true,
  bool visible = true,
  VoidCallback? onTap,
  VoidCallback? onLongPress,
  VoidCallback? onActivate,
}) {
  Widget child = TabTitleTooltip(
    message: _message,
    title: 'כרטיסייה',
    child: GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: const SizedBox(
        key: _target,
        width: 120,
        height: 40,
        child: Center(child: Text('כרטיסייה')),
      ),
    ),
  );
  if (scoped) {
    child = TabThumbnailScope(
      tab: tab,
      cache: cache,
      onActivate: onActivate,
      child: child,
    );
  }
  return MaterialApp(
    theme: theme ?? _theme('light'),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(textScale),
      ),
      child: Directionality(textDirection: TextDirection.rtl, child: child!),
    ),
    home: Scaffold(
      body: TooltipVisibility(
        visible: visible,
        child: Align(alignment: Alignment.topRight, child: child),
      ),
    ),
  );
}

Future<TestGesture> _hover(WidgetTester tester) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: const Offset(0, 500));
  addTearDown(mouse.removePointer);
  await mouse.moveTo(tester.getCenter(find.byKey(_target)));
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  return mouse;
}

Future<TabThumbnailCache> _cached(
  Object tab,
  ui.Image original,
) async {
  var first = true;
  final cache = TabThumbnailCache(
    capture: (_) async {
      if (!first) return null;
      first = false;
      return original;
    },
  );
  _caches.add(cache);
  cache.retainOnly([tab]);
  await cache.refresh(tab);
  return cache;
}

void main() {
  setUpAll(loadGoldenFonts);
  setUp(_trackResources);

  testWidgets('hover shows the full title and a separately owned image', (
    tester,
  ) async {
    final tab = Object();
    final original = (await tester.runAsync(_image))!;
    final cache = await _cached(tab, original);
    var taps = 0;
    await tester.pumpWidget(
      _host(tab: tab, cache: cache, onTap: () => taps++),
    );
    final mouse = await _hover(tester);
    expect(find.text(_message), findsOneWidget);
    final shown = tester.widget<RawImage>(find.byType(RawImage)).image!;
    expect(identical(shown, original), isFalse);
    expect(shown.debugDisposed, isFalse);
    expect(taps, 0);

    await mouse.moveTo(const Offset(5, 500));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(shown.debugDisposed, isTrue);
    expect(original.debugDisposed, isFalse);
    expect(find.text(_message), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'semantics exposes the full title once without an object marker',
    (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      try {
        final tab = Object();
        final original = (await tester.runAsync(_image))!;
        final cache = await _cached(tab, original);
        await tester.pumpWidget(_host(tab: tab, cache: cache));
        await _hover(tester);

        final tooltip = find.byTooltip(_message);
        expect(tooltip, findsOneWidget);
        final announced = find.semantics.byPredicate(
          (node) => node.tooltip == _message,
        );
        expect(announced, findsOne);
        expect(announced.evaluate().single, isSemantics(tooltip: _message));
        expect(
          find.semantics.byPredicate((node) => node.label.contains(_message)),
          findsNothing,
        );
        expect(
          find.semantics.byPredicate(
            (node) =>
                node.label.contains('\uFFFC') ||
                node.tooltip.contains('\uFFFC'),
          ),
          findsNothing,
        );
        expect(
          find.ancestor(
            of: find.text(_message),
            matching: find.byType(ExcludeSemantics),
          ),
          findsWidgets,
        );
      } finally {
        try {
          await tester.pumpWidget(const SizedBox.shrink());
        } finally {
          handle.dispose();
        }
      }
    },
  );

  for (final fails in [false, true]) {
    testWidgets('missing image keeps the title available: error=$fails', (
      tester,
    ) async {
      final tab = Object();
      final cache = TabThumbnailCache(
        capture: (_) async {
          if (fails) throw StateError('no painted boundary');
          return null;
        },
      );
      _caches.add(cache);
      cache.retainOnly([tab]);
      await tester.pumpWidget(_host(tab: tab, cache: cache));
      await _hover(tester);
      expect(find.text(_message), findsOneWidget);
      expect(find.byType(RawImage), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('removing a hovered tab discards a late capture', (tester) async {
    final tab = Object();
    final pending = Completer<ui.Image?>();
    final cache = TabThumbnailCache(capture: (_) => pending.future);
    _caches.add(cache);
    cache.retainOnly([tab]);
    final arriving = (await tester.runAsync(_image))!;
    try {
      await tester.pumpWidget(_host(tab: tab, cache: cache));
      await _hover(tester);
      expect(find.text(_message), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      cache.retainOnly([]);
    } finally {
      pending.complete(arriving);
      await tester.pump();
    }
    expect(arriving.debugDisposed, isTrue);
    expect(cache.length, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'closing only the overlay keeps a late image owned by the cache',
    (
      tester,
    ) async {
      final tab = Object();
      final pending = Completer<ui.Image?>();
      var calls = 0;
      final cache = TabThumbnailCache(
        capture: (_) =>
            calls++ == 0 ? pending.future : Future<ui.Image?>.value(),
      );
      _caches.add(cache);
      cache.retainOnly([tab]);
      final arriving = (await tester.runAsync(_image))!;
      try {
        await tester.pumpWidget(_host(tab: tab, cache: cache));
        final mouse = await _hover(tester);
        await mouse.moveTo(const Offset(5, 500));
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(find.text(_message), findsNothing);
      } finally {
        pending.complete(arriving);
        await tester.pump();
      }
      expect(arriving.debugDisposed, isFalse);
      expect(cache.length, 1);
      expect(find.byType(RawImage), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('touch long press remains available to the tab context action', (
    tester,
  ) async {
    final tab = Object();
    var captures = 0;
    var longPresses = 0;
    final cache = TabThumbnailCache(
      capture: (_) async {
        captures++;
        return null;
      },
    );
    _caches.add(cache);
    cache.retainOnly([tab]);
    await tester.pumpWidget(
      _host(tab: tab, cache: cache, onLongPress: () => longPresses++),
    );
    await tester.longPress(find.byKey(_target));
    await tester.pumpAndSettle();
    expect(longPresses, 1);
    expect(captures, 0);
    expect(find.text(_message), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  // issue #7246: בלי onActivate (העמודה הצדדית) החלונית שקופה לעכבר ונסגרת
  // כשהעכבר יוצא מהכרטיסייה; עם onActivate היא נשארת, ולחיצה עליה עוברת.
  for (final activatable in [false, true]) {
    testWidgets('moving onto the preview: activatable=$activatable', (
      tester,
    ) async {
      final tab = Object();
      final original = (await tester.runAsync(_image))!;
      final cache = await _cached(tab, original);
      var activations = 0;
      await tester.pumpWidget(
        _host(
          tab: tab,
          cache: cache,
          onActivate: activatable ? () => activations++ : null,
        ),
      );
      final mouse = await _hover(tester);
      final preview = tester.getRect(find.byType(RawImage));
      await mouse.moveTo(preview.center);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(
        find.byType(RawImage),
        activatable ? findsOneWidget : findsNothing,
      );
      // PR #7417: ריחוף על החלונית מציץ בכרטיסייה באזור הקריאה.
      final peek = AppWindowKeys.current.tabPeek;
      expect(peek.value, activatable ? same(tab) : isNull);
      if (activatable) {
        await mouse.moveTo(Offset(preview.center.dx, preview.bottom + 40));
        await tester.pump();
        expect(peek.value, isNull, reason: 'יציאה מהחלונית מסיימת את ההצצה');
        await mouse.moveTo(preview.center);
        await tester.pump();
        expect(peek.value, same(tab));
      }
      if (activatable) {
        await mouse.down(preview.center);
        await tester.pump();
        await mouse.up();
        await tester.pumpAndSettle();
        expect(activations, 1);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      expect(peek.value, isNull, reason: 'סגירת החלונית מסיימת את ההצצה');
    });
  }

  testWidgets('TooltipVisibility disables both hover and thumbnail work', (
    tester,
  ) async {
    final tab = Object();
    var captures = 0;
    final cache = TabThumbnailCache(
      capture: (_) async {
        captures++;
        return null;
      },
    );
    _caches.add(cache);
    cache.retainOnly([tab]);
    await tester.pumpWidget(_host(tab: tab, cache: cache, visible: false));
    await _hover(tester);
    expect(find.text(_message), findsNothing);
    expect(find.byType(RawTooltip), findsNothing);
    expect(captures, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'a title tooltip outside a reading strip keeps its text behavior',
    (
      tester,
    ) async {
      final tab = Object();
      final cache = TabThumbnailCache(
        capture: (_) => throw StateError('outside strip must not capture'),
      );
      _caches.add(cache);
      await tester.pumpWidget(_host(tab: tab, cache: cache, scoped: false));
      await _hover(tester);
      expect(find.text(_message), findsOneWidget);
      expect(find.byType(TabThumbnailTooltip), findsNothing);
      expect(find.byType(RawImage), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final name in ['light', 'dark', 'white']) {
    for (final width in [360.0, 1440.0]) {
      for (final scale in [1.0, 1.3]) {
        testWidgets('thumbnail fits RTL $name width=$width scale=$scale', (
          tester,
        ) async {
          tester.view.physicalSize = Size(width, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final tab = Object();
          final original = (await tester.runAsync(_image))!;
          final cache = await _cached(tab, original);
          final theme = _theme(name);
          await tester.pumpWidget(
            _host(tab: tab, cache: cache, theme: theme, textScale: scale),
          );
          await _hover(tester);
          expect(find.text(_message), findsOneWidget);
          expect(find.byType(RawImage), findsOneWidget);
          for (final finder in [find.text(_message), find.byType(RawImage)]) {
            final rect = tester.getRect(finder);
            expect(rect.left, greaterThanOrEqualTo(0));
            expect(rect.right, lessThanOrEqualTo(width));
            expect(rect.top, greaterThanOrEqualTo(0));
            expect(rect.bottom, lessThanOrEqualTo(800));
          }
          final decoration = tester.widget<DecoratedBox>(
            find
                .ancestor(
                  of: find.text(_message),
                  matching: find.byType(DecoratedBox),
                )
                .first,
          );
          expect(decoration.decoration, theme.tooltipTheme.decoration);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        });
      }
    }
  }
}
