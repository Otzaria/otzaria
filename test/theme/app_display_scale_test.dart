import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/app_display_scale.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';

import '../test_helpers/second_test_view.dart';

Rect paintedRect(WidgetTester tester, Finder finder) {
  final box = tester.renderObject<RenderBox>(finder);
  return MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  );
}

void main() {
  void window(WidgetTester tester, Size size, double dpr) {
    tester.view
      ..devicePixelRatio = dpr
      ..physicalSize = size * dpr;
    addTearDown(tester.view.reset);
  }

  for (final factor in [1.0, 1.25, 1.5]) {
    for (final dpr in [1.0, 1.5, 2.0]) {
      testWidgets('פריסה, ציור ולחיצה: UI $factor עם DPI $dpr', (tester) async {
        window(tester, const Size(1200, 900), dpr);
        late MediaQueryData observed;
        var taps = 0;
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(1.3)),
              child: AppDisplayScale(factor: factor, child: child!),
            ),
            home: Builder(
              builder: (context) {
                observed = MediaQuery.of(context);
                return Scaffold(
                  body: Align(
                    alignment: Alignment.bottomRight,
                    child: SizedBox(
                      key: const ValueKey('target'),
                      width: 120,
                      height: 80,
                      child: TextButton(
                        onPressed: () => taps++,
                        child: const Icon(
                          FluentIcons.search_24_regular,
                          size: 24,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        );
        expect(observed.size.width, closeTo(1200 / factor, .001));
        expect(observed.size.height, closeTo(900 / factor, .001));
        expect(observed.devicePixelRatio, closeTo(dpr * factor, .001));
        expect(
          observed.textScaler.scale(20),
          26,
          reason: 'נגישות הטקסט אינה מוכפלת פעמיים',
        );
        expect(
          tester.view.devicePixelRatio,
          dpr,
          reason: 'DPI מערכת ההפעלה נשמר',
        );
        final target = paintedRect(
          tester,
          find.byKey(const ValueKey('target')),
        );
        expect(target.width, closeTo(120 * factor, .001));
        expect(target.bottomRight, const Offset(1200, 900));
        expect(
          paintedRect(tester, find.byType(Icon)).width,
          closeTo(24 * factor, .001),
        );
        await tester.tapAt(target.center);
        await tester.pump();
        expect(taps, 1);
      });
    }
  }

  testWidgets('מרווחי מערכת ותכונת תצוגה נשארים באותו מקום פיזי', (
    tester,
  ) async {
    window(tester, const Size(900, 600), 2);
    late MediaQueryData observed;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.rtl,
        child: MediaQuery(
          data: const MediaQueryData(
            size: Size(900, 600),
            devicePixelRatio: 2,
            padding: EdgeInsets.fromLTRB(15, 30, 0, 0),
            viewPadding: EdgeInsets.fromLTRB(15, 30, 0, 45),
            viewInsets: EdgeInsets.only(bottom: 150),
            systemGestureInsets: EdgeInsets.all(15),
            displayFeatures: [
              DisplayFeature(
                bounds: Rect.fromLTWH(450, 0, 15, 600),
                type: DisplayFeatureType.hinge,
                state: DisplayFeatureState.postureFlat,
              ),
            ],
          ),
          child: AppDisplayScale(
            factor: 1.5,
            child: Builder(
              builder: (context) {
                observed = MediaQuery.of(context);
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      ),
    );
    expect(observed.padding, const EdgeInsets.fromLTRB(10, 20, 0, 0));
    expect(observed.viewPadding.bottom, 30);
    expect(observed.viewInsets.bottom, 100);
    expect(observed.systemGestureInsets, const EdgeInsets.all(10));
    expect(
      observed.displayFeatures.single.bounds,
      const Rect.fromLTWH(300, 0, 10, 400),
    );
  });

  testWidgets('שינוי וחזרה ל־100 שומרים שדה, פוקוס ונתיב פתוח', (tester) async {
    window(tester, const Size(1000, 800), 1);
    final scale = ValueNotifier(1.0);
    final controller = TextEditingController();
    final focus = FocusNode();
    final navigator = GlobalKey<NavigatorState>();
    addTearDown(scale.dispose);
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      ValueListenableBuilder<double>(
        valueListenable: scale,
        builder: (context, value, _) => MaterialApp(
          navigatorKey: navigator,
          builder: (context, child) =>
              AppDisplayScale(factor: value, child: child!),
          home: Scaffold(
            body: TextField(controller: controller, focusNode: focus),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'טיוטה נשמרת');
    final initial = tester.state(find.byType(EditableText));
    scale.value = 1.5;
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(EditableText)), same(initial));
    expect(focus.hasFocus, isTrue);
    expect(controller.text, 'טיוטה נשמרת');
    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('נתיב שני')),
      ),
    );
    await tester.pumpAndSettle();
    scale.value = 1;
    await tester.pumpAndSettle();
    expect(find.text('נתיב שני'), findsOneWidget);
    expect(navigator.currentState!.canPop(), isTrue);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(EditableText)), same(initial));
    expect(controller.text, 'טיוטה נשמרת');
  });

  for (final direction in TextDirection.values) {
    testWidgets('תפריט מעוגן נפתח ונלחץ בחלון360 מוגדל: $direction', (
      tester,
    ) async {
      window(tester, const Size(360, 700), 1.5);
      var selected = 0;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(1.3)),
            child: AppDisplayScale(
              factor: 1.5,
              child: Directionality(textDirection: direction, child: child!),
            ),
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomRight,
              child: AppPopupMenuButton<int>(
                tooltip: 'פעולות',
                iconData: FluentIcons.more_horizontal_24_regular,
                entries: const [
                  AppMenuEntry(value: 1, label: 'בחירה'),
                  AppMenuEntry(value: 2, label: 'פעולה נוספת'),
                ],
                onSelected: (value) => selected = value,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(AppPopupMenuButton<int>));
      await tester.pumpAndSettle();
      expect(find.text('פעולה נוספת'), findsOneWidget);
      final rect = paintedRect(tester, find.text('פעולה נוספת'));
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(360));
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(700));
      await tester.tapAt(rect.center);
      await tester.pumpAndSettle();
      expect(selected, 2);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }

  testWidgets('שני חלונות, DPI שונה וצפיפות לפי הרוחב לאחר הגדלה', (
    tester,
  ) async {
    window(tester, const Size(1200, 900), 2);
    DeviceChrome.debugMobileOverride = false;
    addTearDown(() => DeviceChrome.debugMobileOverride = null);
    final second = SecondTestView(tester.view)
      ..physicalSize = const Size(1200, 900)
      ..devicePixelRatio = 1.5;
    final sizes = <int, Size>{};
    final densities = <int, bool>{};
    final ratios = <int, double>{};
    final scale = ValueNotifier(1.5);
    addTearDown(scale.dispose);
    Widget content(int id) => ValueListenableBuilder<double>(
      valueListenable: scale,
      builder: (context, factor, _) => SmallWindowBuilder(
        layoutScale: factor,
        builder: (small) {
          densities[id] = small;
          return AppDisplayScale(
            factor: factor,
            child: Builder(
              builder: (context) {
                sizes[id] = MediaQuery.sizeOf(context);
                ratios[id] = MediaQuery.devicePixelRatioOf(context);
                return const SizedBox.expand();
              },
            ),
          );
        },
      ),
    );
    await tester.pumpWidget(
      wrapWithView: false,
      ViewCollection(
        views: [
          View(view: tester.view, child: content(0)),
          View(view: second, child: content(1)),
        ],
      ),
    );
    expect(sizes[0], const Size(800, 600));
    expect(sizes[1]!.width, closeTo(800 / 1.5, .001));
    expect(ratios, {0: 3, 1: 2.25});
    expect(densities, {0: false, 1: true});
    scale.value = 1;
    await tester.pump();
    expect(sizes[0], const Size(1200, 900));
    expect(sizes[1], const Size(800, 600));
    expect(densities, {0: false, 1: false});
  });
}
