import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/controls/bar_split_button.dart';
import 'package:otzaria/widgets/navigation/responsive_action_bar.dart';

/// PR #8307 נסגר: במגע (Android, RTL) כל חלק של "חזרה" המפוצל קיבל לחיצות
/// רק ב-38×40 ו-24×40 (בצפוף 34×36 ו-22×36), וכפתור "חזרה" של dev — 48×48.
/// כל חלק צריך שטח מגע של 48×48 סביב האייקון שלו, בכל צפיפות ובכל כיוון.
void main() {
  Future<({int Function() primary, int Function() arrow})> pump(
    WidgetTester tester, {
    required TargetPlatform platform,
    required bool compact,
    required TextDirection direction,
  }) async {
    var primary = 0;
    var arrow = 0;
    await tester.pumpWidget(
      MaterialApp(
        // שטח המגע לפי ברירת המחדל של ערכת הנושא לכל פלטפורמה.
        theme: ThemeData(platform: platform),
        home: Directionality(
          textDirection: direction,
          child: Scaffold(
            body: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  BarSplitButton<int>(
                    key: const ValueKey('split'),
                    icon: FluentIcons.bookmark_24_regular,
                    tooltip: 'חזרה',
                    compact: compact,
                    onPressed: () => primary++,
                    entries: const [],
                    onSelected: null,
                    onArrowPressed: (_) async => arrow++,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return (primary: () => primary, arrow: () => arrow);
  }

  /// נקודות בשולי ריבוע 48×48 סביב [center]: פינות ואמצעי צלעות, 2 פנימה.
  List<Offset> edgesAround(Offset center) {
    const d = kMinInteractiveDimension / 2 - 2;
    return [
      for (final dx in const [-d, 0.0, d])
        for (final dy in const [-d, 0.0, d])
          if (dx != 0 || dy != 0) center + Offset(dx, dy),
    ];
  }

  for (final compact in const [false, true]) {
    for (final direction in TextDirection.values) {
      for (final platform in const [
        TargetPlatform.android,
        TargetPlatform.iOS,
      ]) {
        final label =
            '${platform.name}, ${compact ? 'צפוף' : 'רגיל'}, ${direction.name}';

        testWidgets('מגע ($label): כל חלק מקבל לחיצות ב-48×48', (tester) async {
          final counts = await pump(
            tester,
            platform: platform,
            compact: compact,
            direction: direction,
          );
          final action = tester.getCenter(
            find.byIcon(FluentIcons.bookmark_24_regular),
          );
          final chevron = tester.getCenter(
            find.byIcon(FluentIcons.chevron_down_16_regular),
          );

          var expected = 0;
          for (final point in edgesAround(action)) {
            await tester.tapAt(point);
            await tester.pump(const Duration(milliseconds: 400));
            expected++;
            expect(counts.primary(), expected, reason: 'פעולה ב-$point');
          }
          expect(counts.arrow(), 0);

          expected = 0;
          for (final point in edgesAround(chevron)) {
            await tester.tapAt(point);
            await tester.pump(const Duration(milliseconds: 400));
            expected++;
            expect(counts.arrow(), expected, reason: 'חץ ב-$point');
          }
          expect(counts.primary(), edgesAround(action).length);
          await tester.pumpAndSettle();

          // רוחב הסרגל שמחשבים מראש ל"עוד" — הרוחב האמיתי.
          expect(
            tester.getSize(find.byKey(const ValueKey('split'))).width,
            BarSplitButton.toolbarWidth(compact, touch: true),
          );
        });
      }

      for (final platform in const [
        TargetPlatform.windows,
        TargetPlatform.linux,
        TargetPlatform.macOS,
      ]) {
        final label =
            '${platform.name}, ${compact ? 'צפוף' : 'רגיל'}, ${direction.name}';

        testWidgets('מחשב ($label): הגודל לא משתנה', (tester) async {
          await pump(
            tester,
            platform: platform,
            compact: compact,
            direction: direction,
          );
          expect(
            tester.getSize(find.byKey(const ValueKey('split'))),
            Size(
              BarSplitButton.toolbarWidth(compact),
              compact
                  ? BarSplitButton.compactHeight
                  : BarSplitButton.regularHeight,
            ),
          );
        });
      }
    }
  }

  test('במגע "עוד" מחשב כפתור מפוצל ברוחב המגע שלו', () {
    for (final compact in const [false, true]) {
      final split = ActionButtonData.split(
        icon: FluentIcons.bookmark_24_regular,
        tooltip: 'חזרה',
        onPressed: () {},
        menuItems: const [],
        compact: compact,
        actionId: ToolbarActionId.zoomIn,
      );
      final touchWidth = BarSplitButton.toolbarWidth(compact, touch: true);
      expect(split.touchToolbarWidth, touchWidth);
      ({List<ActionButtonData> visible, List<ActionButtonData> hidden}) fit(
        double maxWidth,
      ) => partitionToolbarActionsForWidth(
        actions: [split],
        maxWidth: maxWidth,
        standardButtonWidth: 52,
        overflowButtonWidth: 52,
        overflowAlreadyRequired: false,
        minButtonWidth: 52,
        touch: true,
      );
      expect(fit(touchWidth).visible, [split]);
      expect(fit(touchWidth - 1).visible, isEmpty);
    }
  });
}
