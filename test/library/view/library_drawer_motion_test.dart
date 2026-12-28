import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../../test_helpers/memory_cache_provider.dart';
import 'library_panel_harness.dart';
import 'library_tree_probe.dart';

final _desktop = TargetPlatformVariant.only(TargetPlatform.windows);
const _frame = Duration(milliseconds: 16);

/// הפתיחה והסגירה של תיקיות בעץ הספרייה.
void main() {
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  Future<void> toggle(WidgetTester tester) async {
    await tester.tap(panelRow('חסידות'), kind: PointerDeviceKind.mouse);
    await tester.pump();
  }

  double below(WidgetTester tester) => treeRowTops(tester)['מוסר']!;

  testWidgets('היפוך באמצע תנועה ממשיך מאותו מקום', (tester) async {
    await LibraryPanelHarness.live(tester, library: DeepTree().library);
    final closed = below(tester);
    await toggle(tester);
    for (var i = 0; i < 4; i++) {
      await tester.pump(_frame);
    }
    final opening = below(tester);
    expect(opening, greaterThan(closed + 20));

    await toggle(tester);
    expect(below(tester), closeTo(opening, 1));
    for (var i = 0; i < 3; i++) {
      await tester.pump(_frame);
    }
    final closing = below(tester);
    expect(closing, inExclusiveRange(closed, opening));

    await toggle(tester);
    expect(below(tester), closeTo(closing, 1));
    await tester.pumpAndSettle();
    expect(panelRowTitles(tester), contains('חסידות ספר 5'));
    await toggle(tester);
    await tester.pumpAndSettle();
    expect(below(tester), closed);
  }, variant: _desktop);

  testWidgets('בהפחתת תנועה התיקייה נפתחת ונסגרת בפריים אחד', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await LibraryPanelHarness.live(tester, library: DeepTree().library);
    final closed = below(tester);
    await toggle(tester);
    final open = below(tester);
    await tester.pumpAndSettle();
    expect(below(tester), open);
    expect(open, greaterThan(closed + 200));

    await toggle(tester);
    expect(below(tester), closed);
  }, variant: _desktop);
}
