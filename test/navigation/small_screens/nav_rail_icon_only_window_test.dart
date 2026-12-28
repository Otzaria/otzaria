// עמודת הניווט בחלון הראשי האמיתי: אייקונים בלבד ב"מצומצם" שהמשתמש בחר, ושמות
// ב"רגיל" ובכל "אוטומטי".
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/navigation/nav_rail_item.dart';

import 'nav_rail_window_host.dart';

const _desktop = TargetPlatformVariant({TargetPlatform.windows});

/// שישה פריטים קבועים ושלושה מוצמדים.
const _count = 9;

void main() {
  setUpAll(loadNavRailFonts);

  bool iconOnly(WidgetTester tester) => tester
      .widgetList<NavRailItem>(find.byType(NavRailItem))
      .map((item) => item.iconOnly)
      .toSet()
      .single;

  double railWidth(WidgetTester tester) =>
      tester.getSize(find.byType(NavRailItem).first).width;

  testWidgets('"מצומצם" שנבחר: אייקונים בלבד ב-40 בכל רוחב חלון', (
    tester,
  ) async {
    for (final size in const [
      Size(1920, 1080),
      Size(1366, 500),
      Size(1024, 600),
      Size(800, 600),
    ]) {
      await pumpNavRailWindow(tester, size: size, compact: true);
      expect(tester.takeException(), isNull, reason: '$size');
      expect(find.byType(NavRailItem), findsNWidgets(_count));
      expect(iconOnly(tester), isTrue, reason: '$size');
      expect(railWidth(tester), 40, reason: '$size');
      expect(fullyVisibleNavRailItems(tester), _count, reason: '$size');
    }
  }, variant: _desktop);

  testWidgets('"רגיל" ו"אוטומטי": השמות נשארים, גם כש"אוטומטי" הצטמצם', (
    tester,
  ) async {
    for (final (compact, height, width) in [
      (false, 500.0, NavRailItem.width),
      (null, 500.0, NavRailItem.width),
      (null, 440.0, NavRailItem.compactWidth),
    ]) {
      await pumpNavRailWindow(
        tester,
        size: Size(1366, height),
        compact: compact,
      );
      expect(tester.takeException(), isNull);
      expect(iconOnly(tester), isFalse, reason: '$compact $height');
      expect(
        tester
            .widget<SizedBox>(
              find
                  .descendant(
                    of: find.byType(NavRailItem).first,
                    matching: find.byType(SizedBox),
                  )
                  .first,
            )
            .width,
        width,
      );
    }
  }, variant: _desktop);

  testWidgets('מגע לרוחב: 48 לכפתור בבחירה, ושמות ב"אוטומטי"', (tester) async {
    await pumpNavRailWindow(
      tester,
      size: const Size(900, 420),
      compact: true,
      touch: true,
    );
    expect(tester.takeException(), isNull);
    expect(iconOnly(tester), isTrue);
    expect(railWidth(tester), 48);
    expect(tester.getSize(navRailButton('חיפוש')), const Size.square(48));
    await tester.ensureVisible(navRailButton('הגדרות'));
    await settleNavRailWindow(tester);
    expect(navRailButton('הגדרות').hitTestable(), findsOneWidget);

    await pumpNavRailWindow(
      tester,
      size: const Size(900, 420),
      compact: null,
      touch: true,
    );
    expect(iconOnly(tester), isFalse);
  });

  testWidgets('הגדלת טקסט: אותו סרגל, בלי גלישה', (tester) async {
    for (final textScale in [1.3, 2.0]) {
      await pumpNavRailWindow(
        tester,
        size: const Size(1366, 500),
        compact: true,
        textScale: textScale,
      );
      expect(tester.takeException(), isNull);
      expect(tester.getSize(navRailItem('חיפוש')), const Size(40, 44));
      expect(fullyVisibleNavRailItems(tester), _count);
    }
  }, variant: _desktop);

  testWidgets('שינוי הצפיפות תוך כדי שימוש שומר על הפוקוס', (tester) async {
    await pumpNavRailWindow(
      tester,
      size: const Size(1366, 768),
      compact: null,
      pinned: false,
    );
    expect(iconOnly(tester), isFalse);
    final icon = find.descendant(
      of: navRailButton('חיפוש'),
      matching: find.byType(AnimatedSwitcher),
    );
    Focus.of(tester.element(icon)).requestFocus();
    await tester.pump();
    final node = FocusManager.instance.primaryFocus!;
    final element = tester.element(navRailButton('חיפוש'));

    for (final (bool? choice, expected) in [
      (true, true),
      (false, false),
      (true, true),
      (null, false),
    ]) {
      updateNavRailSettings(
        tester,
        (s) => s.copyWith(
          compactMenuMode: choice ?? false,
          compactMenuModeIsSet: choice != null,
        ),
      );
      await settleNavRailWindow(tester);
      expect(iconOnly(tester), expected, reason: '$choice');
      expect(tester.element(navRailButton('חיפוש')), same(element));
      expect(node.hasPrimaryFocus, isTrue, reason: '$choice');
      expect(tester.takeException(), isNull, reason: '$choice');
    }
  }, variant: _desktop);

  testWidgets('ממשק באנגלית: הסרגל משמאל, אייקונים בלבד ובלי גלישה', (
    tester,
  ) async {
    await pumpNavRailWindow(
      tester,
      size: const Size(1366, 500),
      compact: true,
      language: 'en',
    );
    expect(tester.takeException(), isNull);
    expect(iconOnly(tester), isTrue);
    expect(tester.getTopLeft(find.byType(NavRailItem).first).dx, 0);
    expect(fullyVisibleNavRailItems(tester), _count);
  }, variant: _desktop);

  testWidgets('הסרגל והתוכן צמודים: 40 ועוד קו האזורים', (tester) async {
    await pumpNavRailWindow(tester, size: const Size(1366, 768), compact: true);
    final page = tester.getRect(find.byType(PageView).first);
    expect(page.right, 1366 - 40 - 1);
    expect(
      AppDensity.of(tester.element(find.byType(NavRailItem).first)).isCompact,
      isTrue,
    );
  }, variant: _desktop);
}
