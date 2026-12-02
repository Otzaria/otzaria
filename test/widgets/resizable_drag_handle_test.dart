// בדיקת רגרסיה לבאג מפורום https://otzaria.org/forum/topic/1488:
// פס גלילה בהגדרות/TOC לא הגיב ללחיצה כי ידית הגרירה (ResizableDragHandle)
// חפפה אותו. הצמצום ב-c8950aa81 (48/36 -> 24/18) רק חצה את החדירה פנימה,
// ובחלונית המפרשים היא עדיין כיסתה את המסילה במלואה. כעת החדירה מנותקת
// משטח המגע וקבועה ב-kPaneHandleInnerReach.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/layout/resizable_drag_handle.dart';

import '../test_helpers/stub_settings_bloc.dart';

Widget _wrap(Widget child, {bool? compactMenuMode}) {
  final content = SizedBox(height: 300, child: child);
  if (compactMenuMode == null) {
    return MaterialApp(home: Scaffold(body: content));
  }
  return MaterialApp(
    home: BlocProvider<SettingsBloc>.value(
      value: StubSettingsBloc(
        SettingsState.initial().copyWith(compactMenuMode: compactMenuMode),
      ),
      child: Scaffold(body: content),
    ),
  );
}

void main() {
  testWidgets('Tab reaches the handle and arrows resize without a pointer', (
    tester,
  ) async {
    final before = FocusNode();
    final after = FocusNode();
    final deltas = <double>[];
    var starts = 0;
    var ends = 0;
    await tester.pumpWidget(
      _wrap(
        Row(
          children: [
            Focus(
              focusNode: before,
              child: const SizedBox(width: 20, height: 20),
            ),
            ResizableDragHandle(
              isVertical: true,
              onDragStart: () => starts++,
              onDragDelta: deltas.add,
              onDragEnd: () => ends++,
            ),
            Focus(
              focusNode: after,
              child: const SizedBox(width: 20, height: 20),
            ),
          ],
        ),
      ),
    );
    before.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(deltas, [kResizeHandleKeyboardStep, -kResizeHandleKeyboardStep]);
    expect(starts, 2);
    expect(ends, 2);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(after.hasPrimaryFocus, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    before.dispose();
    after.dispose();
  });

  test('טוקני שטח הלחיצה של ידית הגרירה קטנים מהערכים הישנים שגרמו לחפיפה', () {
    // הערכים הישנים (48/36) יצרו overhang של 24/18 פנימה לתוך הפאנל, שכיסה
    // את פס הגלילה. אם הערכים יגדלו בחזרה, הבאג יחזור.
    expect(AppTokens.dragHandleRegularHitSize, 24);
    expect(AppTokens.dragHandleCompactHitSize, 18);
    expect(AppTokens.dragHandleRegularHitSize, lessThan(48));
    expect(AppTokens.dragHandleCompactHitSize, lessThan(36));
  });

  test('החדירה לתוך הפאנל משאירה את אגודל פס הגלילה תפיס', () {
    // המסילה 12px והאגודל מרוּוח 2px מכל צד, כלומר תופס [2, 10] מהקצה.
    // חדירה של 6px ומעלה בולעת את מרכזו — שם המשתמש מכוון.
    expect(kPaneHandleInnerReach, lessThan(6));
  });

  testWidgets('הכניסה פנימה והגלישה החוצה מרכיבות יחד את שטח המגע המלא', (
    tester,
  ) async {
    late double outreach;
    late double hitSize;
    await tester.pumpWidget(
      _wrap(
        Builder(
          builder: (context) {
            outreach = handleHitOutreach(context);
            hitSize = handleHitSize(context);
            return const SizedBox();
          },
        ),
      ),
    );

    // החדירה קבועה ואינה נגזרת מ-hitSize; הגדלת שטח המגע מוסיפה רק החוצה.
    expect(hitSize, AppTokens.dragHandleRegularHitSize);
    expect(kPaneHandleInnerReach + outreach, hitSize);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('הקו הנראה מוזז אל דופן הפאנל ולא נשאר במרכז שטח המגע', (
    tester,
  ) async {
    late double offsetLeftPane;
    late double offsetRightPane;
    await tester.pumpWidget(
      _wrap(
        Builder(
          builder: (context) {
            offsetLeftPane = paneHandleGripOffset(context, paneOnRight: false);
            offsetRightPane = paneHandleGripOffset(context, paneOnRight: true);
            return const SizedBox();
          },
        ),
      ),
    );

    final expected =
        AppTokens.dragHandleRegularHitSize / 2 - kPaneHandleInnerReach;
    expect(offsetLeftPane, -expected);
    expect(offsetRightPane, expected);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets(
    'שטח הלחיצה בפועל של ResizableDragHandle תואם לטוקן dragHandleRegularHitSize',
    (tester) async {
      await tester.pumpWidget(
        _wrap(
          ResizableDragHandle(
            isVertical: true,
            onDragDelta: (_) {},
          ),
        ),
      );

      final size = tester.getSize(find.byType(ResizableDragHandle));
      expect(size.width, AppTokens.dragHandleRegularHitSize);
    },
    // ידית של עכבר (שטח 24, שקופה במנוחה); במסך מגע היא 32 וגלויה (סעיף 12).
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('showIdleGrip: הידית הקטנה גלויה במנוחה, בלי הקו לכל האורך', (
    tester,
  ) async {
    /// צבעי הפסים הגלויים בידית (DecoratedBox עם צבע שאינו שקוף), והגובה
    /// של כל אחד.
    Map<double, Color> visible() => {
      for (final e in tester.widgetList<DecoratedBox>(
        find.descendant(
          of: find.byType(ResizableDragHandle),
          matching: find.byType(DecoratedBox),
        ),
      ))
        if ((e.decoration as BoxDecoration).color case final c? when c.a > 0)
          tester.getSize(find.byWidget(e)).height: c,
    };

    Future<void> pump({required bool showDivider, bool? showIdleGrip}) =>
        tester.pumpWidget(
          _wrap(
            ResizableDragHandle(
              key: UniqueKey(),
              isVertical: true,
              showDivider: showDivider,
              showIdleGrip: showIdleGrip,
              onDragDelta: (_) {},
            ),
          ),
        );

    // ברירת המחדל: showIdleGrip כמו showDivider.
    await pump(showDivider: true);
    expect(visible().keys, unorderedEquals([300.0, 24.0]));
    await pump(showDivider: false);
    expect(visible(), isEmpty);
    // עמודת הכרטיסיות: הידית (24) גלויה, והקו לכל הגובה (300) לא.
    await pump(showDivider: false, showIdleGrip: true);
    expect(visible().keys, [24.0]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
