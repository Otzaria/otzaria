import 'dart:ui' as ui;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/navigation/nav_rail_column.dart';
import 'package:otzaria/widgets/navigation/nav_rail_item.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

import '../../support/golden_fonts.dart';

const navigationBoundary = ValueKey('navigation-consumer-surface');
const navigationThemes = ['light', 'dark', 'white'];
const navigationWidths = [360.0, 1200.0];
const _roles = [
  (
    'library',
    'ספרייה',
    FluentIcons.library_24_regular,
    FluentIcons.library_24_filled,
  ),
  (
    'find',
    'איתור',
    OtzariaIcons.book_search_24_regular,
    OtzariaIcons.book_search_24_filled,
  ),
  (
    'reading',
    'עיון',
    OtzariaIcons.otzaria_icon_2_page_24_regular,
    OtzariaIcons.otzaria_icon_2_page_24_filled,
  ),
  (
    'search',
    'חיפוש',
    OtzariaIcons.search_24_regular,
    OtzariaIcons.search_24_filled,
  ),
  ('tools', 'כלים', FluentIcons.apps_24_regular, FluentIcons.apps_24_filled),
];

class _NavigationConsumer extends StatefulWidget {
  const _NavigationConsumer();

  @override
  State<_NavigationConsumer> createState() => _NavigationConsumerState();
}

class _NavigationConsumerState extends State<_NavigationConsumer> {
  String selected = 'reading';
  final taps = <String>[];

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface,
    child: Row(
      children: [
        Material(
          color: AppSurfaces.navPanelBackground(context),
          child: SizedBox(
            width: NavRailItem.width,
            child: NavRailColumn(
              items: [
                for (final role in _roles)
                  NavRailItem(
                    key: ValueKey('navigation-${role.$1}'),
                    icon: role.$3,
                    iconFilled: role.$4,
                    label: role.$2,
                    isSelected: selected == role.$1,
                    onTap: () => setState(() {
                      taps.add(role.$1);
                      selected = role.$1;
                    }),
                  ),
              ],
              bottomItem: NavRailItem(
                icon: FluentIcons.settings_24_regular,
                label: 'הגדרות',
                isSelected: false,
                onTap: () {},
              ),
            ),
          ),
        ),
        const Expanded(child: Center(child: Text('תוכן הספר'))),
      ],
    ),
  );
}

Future<void> mountNavigationConsumer(
  WidgetTester tester, {
  required String theme,
  required double width,
}) async {
  tester.view.physicalSize = Size(width, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final brightness = theme == 'dark' ? Brightness.dark : Brightness.light;
  final seed = theme == 'white'
      ? Colors.white
      : theme == 'dark'
      ? AppSeedColors.defaultDark
      : AppSeedColors.defaultLight;
  final colors = AppThemeData.createColorScheme(seed, brightness);
  final themeData = brightness == Brightness.dark
      ? AppThemeData.dark(colors, compactMenuMode: false)
      : AppThemeData.light(
          colors,
          compactMenuMode: false,
          variant: AppThemeVariant.ofSeed(seed),
        );
  await tester.pumpWidget(
    RepaintBoundary(
      key: navigationBoundary,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: themeData,
        locale: const Locale('he', 'IL'),
        supportedLocales: const [Locale('he', 'IL')],
        localizationsDelegates: const [
          GlobalCupertinoLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.3)),
          child: child!,
        ),
        home: const _NavigationConsumer(),
      ),
    ),
  );
  await tester.pumpAndSettle(
    const Duration(milliseconds: 50),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 10),
  );
  expect(tester.takeException(), isNull);
  expect(
    Directionality.of(tester.element(find.byType(NavRailColumn))),
    TextDirection.rtl,
  );
  expect(find.byType(NavRailItem), findsNWidgets(6));
  for (final role in _roles) {
    expect(find.text(role.$2), findsOneWidget);
  }
  final viewport = Offset.zero & Size(width, 640);
  for (final item in find.byType(NavRailItem).evaluate()) {
    final bounds = tester.getRect(find.byWidget(item.widget));
    expect(viewport.contains(bounds.topLeft), isTrue);
    expect(bounds.right, lessThanOrEqualTo(viewport.right));
    expect(bounds.bottom, lessThanOrEqualTo(viewport.bottom));
  }
  navigationLabelGeometry(tester);
}

Map<String, Object> navigationLabelGeometry(WidgetTester tester) {
  final viewport = tester.getRect(find.byKey(navigationBoundary));
  final result = <String, Object>{};
  for (final label in [..._roles.map((role) => role.$2), 'הגדרות']) {
    final text = find.text(label);
    expect(text, findsOneWidget);
    final richText = find.descendant(of: text, matching: find.byType(RichText));
    expect(richText, findsOneWidget);
    final paragraph = tester.renderObject<RenderParagraph>(richText);
    final rect = tester.getRect(richText);
    expect(
      paragraph.didExceedMaxLines,
      isFalse,
      reason: 'Navigation labels must remain fully readable.',
    );
    expect(viewport.contains(rect.topLeft), isTrue);
    expect(rect.right, lessThanOrEqualTo(viewport.right));
    expect(rect.bottom, lessThanOrEqualTo(viewport.bottom));
    result[label] = {
      'rect': [rect.left, rect.top, rect.width, rect.height],
      'didExceedMaxLines': paragraph.didExceedMaxLines,
    };
  }
  return result;
}

Finder navigationRole(String role) => find.byKey(ValueKey('navigation-$role'));

Future<void> tapNavigationRole(WidgetTester tester, String role) async {
  final button = find.descendant(
    of: navigationRole(role),
    matching: find.byType(IconButton),
  );
  expect(button, findsOneWidget);
  await tester.tap(button);
  await tester.pumpAndSettle(
    const Duration(milliseconds: 50),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 10),
  );
  expect(tester.takeException(), isNull);
  expect(tester.widget<NavRailItem>(navigationRole(role)).isSelected, isTrue);
  final state = tester.state<_NavigationConsumerState>(
    find.byType(_NavigationConsumer),
  );
  expect(state.taps.last, role);
}

class NavigationGlyphPixels {
  NavigationGlyphPixels(this.mask, this.width, this.height, this.rect);
  final Uint8List mask;
  final int width;
  final int height;
  final Rect rect;

  List<({int area, bool edge, double centerX})> regions(bool ink) {
    final visited = Uint8List(mask.length);
    final result = <({int area, bool edge, double centerX})>[];
    for (var start = 0; start < mask.length; start++) {
      if (visited[start] != 0 || (mask[start] != 0) != ink) {
        continue;
      }
      final pending = <int>[start];
      visited[start] = 1;
      var left = start % width;
      var right = left;
      var edge = false;
      for (var cursor = 0; cursor < pending.length; cursor++) {
        final index = pending[cursor];
        final x = index % width;
        final y = index ~/ width;
        if (x < left) {
          left = x;
        }
        if (x > right) {
          right = x;
        }
        edge |= x == 0 || y == 0 || x == width - 1 || y == height - 1;
        for (var dy = -1; dy <= 1; dy++) {
          for (var dx = -1; dx <= 1; dx++) {
            if ((dx == 0 && dy == 0) || (!ink && dx != 0 && dy != 0)) {
              continue;
            }
            final nx = x + dx;
            final ny = y + dy;
            if (nx < 0 || ny < 0 || nx >= width || ny >= height) {
              continue;
            }
            final next = ny * width + nx;
            if (visited[next] == 0 && (mask[next] != 0) == ink) {
              visited[next] = 1;
              pending.add(next);
            }
          }
        }
      }
      if (pending.length >= 8) {
        result.add((
          area: pending.length,
          edge: edge,
          centerX: (left + right) / 2,
        ));
      }
    }
    return result;
  }

  List<({int area, bool edge, double centerX})> get strokes => regions(true);
  List<({int area, bool edge, double centerX})> get holes =>
      regions(false).where((r) => !r.edge).toList();

  Map<String, Object> toJson() => {
    'logicalRect': [rect.left, rect.top, rect.width, rect.height],
    'raster': [width, height],
    'strokeAreas': [for (final r in strokes) r.area],
    'holeAreas': [for (final r in holes) r.area],
    'holeCenters': [for (final r in holes) r.centerX],
  };
}

Future<NavigationGlyphPixels> measureNavigationGlyph(
  WidgetTester tester,
  String role,
) async {
  final iconFinder = find.descendant(
    of: navigationRole(role),
    matching: find.byType(Icon),
  );
  expect(iconFinder, findsOneWidget);
  final icon = tester.widget<Icon>(iconFinder);
  expect(icon.size, 24);
  expect(icon.icon!.fontPackage, OtzariaIcons.fontPackage);
  expect(icon.color, isNotNull);
  final surface = find.byKey(navigationBoundary);
  final rect = tester.getRect(iconFinder).shift(-tester.getTopLeft(surface));
  final boundary = tester.renderObject<RenderRepaintBoundary>(surface);
  final pixels = await tester.runAsync(() async {
    const scale = 4.0;
    final image = await boundary.toImage(pixelRatio: scale);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) {
        throw StateError('Actual NavRail icon returned no pixels.');
      }
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      final left = (rect.left * scale).floor();
      final top = (rect.top * scale).floor();
      final width = (rect.right * scale).ceil() - left;
      final height = (rect.bottom * scale).ceil() - top;
      expect(left, greaterThanOrEqualTo(0));
      expect(top, greaterThanOrEqualTo(0));
      expect(left + width, lessThanOrEqualTo(image.width));
      expect(top + height, lessThanOrEqualTo(image.height));
      final argb = icon.color!.toARGB32();
      final fg = [(argb >> 16) & 255, (argb >> 8) & 255, argb & 255];
      final origin = (top * image.width + left) * 4;
      final bg = [bytes[origin], bytes[origin + 1], bytes[origin + 2]];
      final contrast = [for (var c = 0; c < 3; c++) fg[c] - bg[c]];
      final contrastSquared = contrast.fold<int>(
        0,
        (sum, value) => sum + value * value,
      );
      expect(contrastSquared, greaterThan(1000));
      final mask = Uint8List(width * height);
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          final offset = ((top + y) * image.width + left + x) * 4;
          expect(bytes[offset + 3], 255);
          var projection = 0;
          for (var c = 0; c < 3; c++) {
            projection += (bytes[offset + c] - bg[c]) * contrast[c];
          }
          mask[y * width + x] = projection / contrastSquared >= 0.5 ? 1 : 0;
        }
      }
      return NavigationGlyphPixels(mask, width, height, rect);
    } finally {
      image.dispose();
    }
  });
  expect(pixels, isNotNull);
  final actual = pixels!;
  expect(actual.strokes, isNotEmpty);
  expect(
    actual.strokes.every((r) => !r.edge),
    isTrue,
    reason: 'Actual icon ink must not be clipped.',
  );
  expect(
    actual.strokes.fold<int>(0, (sum, r) => sum + r.area),
    greaterThan(100),
  );
  return actual;
}

void expectNavigationShape(
  NavigationGlyphPixels pixels, {
  required String role,
  required bool selected,
}) {
  if (role == 'search') {
    expect(
      pixels.strokes,
      hasLength(1),
      reason: 'The app search magnifier has no isolated inner mark.',
    );
    expect(
      pixels.holes,
      hasLength(1),
      reason: 'The app search magnifier has one clear lens.',
    );
  } else if (selected) {
    expect(
      pixels.strokes,
      hasLength(3),
      reason: 'The selected book has two page faces and an enclosing edge.',
    );
    expect(pixels.holes, hasLength(1));
  } else {
    expect(pixels.strokes, hasLength(1));
    expect(
      pixels.holes,
      hasLength(2),
      reason:
          'The app reading icon has two page interiors and no stacked cover.',
    );
    final centers = pixels.holes.map((r) => r.centerX).toList()..sort();
    expect(centers.first, lessThan(pixels.width / 2));
    expect(centers.last, greaterThan(pixels.width / 2));
  }
}

void main() {
  setUpAll(loadGoldenFonts);

  for (final theme in navigationThemes) {
    for (final width in navigationWidths) {
      testWidgets(
        'actual NavRail glyphs and selection $theme width${width.toInt()} RTL1.3',
        (tester) async {
          final originalPlatform = debugDefaultTargetPlatformOverride;
          debugDefaultTargetPlatformOverride = goldenPlatform;
          try {
            await mountNavigationConsumer(tester, theme: theme, width: width);
            final readingSelected = await measureNavigationGlyph(
              tester,
              'reading',
            );
            final searchRegular = await measureNavigationGlyph(
              tester,
              'search',
            );
            await tapNavigationRole(tester, 'search');
            expect(
              tester.widget<NavRailItem>(navigationRole('reading')).isSelected,
              isFalse,
            );
            final readingRegular = await measureNavigationGlyph(
              tester,
              'reading',
            );
            final searchSelected = await measureNavigationGlyph(
              tester,
              'search',
            );
            await tapNavigationRole(tester, 'reading');
            final state = tester.state<_NavigationConsumerState>(
              find.byType(_NavigationConsumer),
            );
            expect(state.taps, ['search', 'reading']);
            expectNavigationShape(
              readingSelected,
              role: 'reading',
              selected: true,
            );
            expectNavigationShape(
              searchRegular,
              role: 'search',
              selected: false,
            );
            expectNavigationShape(
              readingRegular,
              role: 'reading',
              selected: false,
            );
            expectNavigationShape(
              searchSelected,
              role: 'search',
              selected: true,
            );
          } finally {
            debugDefaultTargetPlatformOverride = originalPlatform;
          }
        },
      );
    }
  }
}
