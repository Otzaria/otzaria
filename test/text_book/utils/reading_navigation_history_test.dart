import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/book_common/view/reading_history_tooltip.dart';
import 'package:otzaria/widgets/controls/bar_split_button.dart';
import 'package:otzaria/widgets/misc/progressive_scrolling.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

import '../../test_helpers/reading_toc.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const initial = ReadingAnchor(
    line: 5,
    intraLineFraction: 0.6,
    alignment: 0.2,
  );

  test('חזרה מנווטת לנקודה הקודמת בתוך השורה בלי לרשום את עצמה', () async {
    final lines = LineScrollController(initialAnchor: initial);
    addTearDown(lines.dispose);
    await lines.scrollToLine(20, intraLineFraction: 0.7, alignment: 0.3);
    await lines.jumpToLine(40);
    await lines.goBack();
    expect(
      lines.captureAnchor(),
      const ReadingAnchor(
        line: 20,
        intraLineFraction: 0.7,
        alignment: 0.3,
      ),
    );
    await lines.goBack();
    expect(lines.captureAnchor(), initial);
    expect(lines.history.value.back, isNull);
  });

  test(
    'קדימה חוזר למיקום שממנו חזרו, וניווט חדש מבטל אותו (issue #4769)',
    () async {
      final lines = LineScrollController(initialAnchor: initial);
      addTearDown(lines.dispose);
      await lines.jumpToLine(230);
      await lines.goBack();
      expect(lines.captureAnchor(), initial);
      expect(lines.history.value.forward!.line, 230);

      await lines.goForward();
      expect(lines.captureAnchor()!.line, 230);
      expect(lines.history.value, (back: initial, forward: null));

      await lines.goBack();
      await lines.goForward();
      await lines.goBack();
      expect(lines.captureAnchor(), initial);
      expect(lines.history.value.forward!.line, 230);

      await lines.jumpToLine(400);
      expect(lines.history.value.forward, isNull);
      expect(lines.history.value.back, initial);
    },
  );

  test('גלילה שוטפת אינה מייצרת היסטוריה; גרירת מסילה לוכדת פעם אחת', () async {
    final lines = LineScrollController();
    addTearDown(lines.dispose);
    lines.reportExternalLine(10);
    lines.reportExternalLine(20);
    expect(lines.history.value.back, isNull);
    lines.beginUserNavigation();
    lines.reportExternalLine(200);
    await lines.goBack();
    expect(lines.captureAnchor()!.line, 20);
    expect(lines.history.value.back, isNull);
  });

  test('היסטוריה ממושכת נשארת מוגבלת', () async {
    final lines = LineScrollController(initialAnchor: initial);
    addTearDown(lines.dispose);
    for (var line = 6; line <= 1000; line++) {
      await lines.jumpToLine(line);
    }
    var count = 0;
    while (lines.history.value.back != null) {
      await lines.goBack();
      count++;
    }
    expect(count, 50);
    expect(lines.captureAnchor()!.line, 950);
  });

  testWidgets('ניתוק הקורא שומר את גובה העוגן שנמדד לפניו', (tester) async {
    final lines = LineScrollController();
    final segments = buildReadingSegments(
      List.generate(100, (i) => 'שורה $i'),
      continuous: false,
    );
    final binding = ReadingViewportBinding(
      segments: () => segments,
      viewportExtent: () => 600,
    );
    lines.attach(binding);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.rtl,
        child: ScrollablePositionedList.builder(
          itemScrollController: lines.itemController,
          itemPositionsListener: lines.positionsListener,
          initialScrollIndex: 20,
          initialAlignment: 0.2,
          itemCount: 100,
          itemBuilder: (_, index) =>
              SizedBox(height: 80, child: Text('$index')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final measured = lines.captureAnchor();
    expect(measured, isNotNull);
    lines.detach(binding);
    expect(lines.captureAnchor(), measured);
    await tester.pumpWidget(const SizedBox());
    lines.dispose();
  });

  for (final startsOutsideReader in [false, true]) {
    testWidgets('החזקת PageDown אחרי קישור היא נקודת חזרה אחת '
        '${startsOutsideReader ? '(התחילה מחוץ לקורא)' : ''} (issue #3909)', (
      tester,
    ) async {
      final lines = LineScrollController();
      final segments = buildReadingSegments(
        List.generate(400, (i) => 'שורה $i'),
        continuous: false,
      );
      lines.attach(
        ReadingViewportBinding(
          segments: () => segments,
          viewportExtent: () => 600,
        ),
      );
      final focus = FocusNode();
      addTearDown(focus.dispose);
      // החיבור של התצוגה הרגילה (CombinedView).
      await tester.pumpWidget(
        MaterialApp(
          home: ProgressiveScroll(
            scrollController: lines.itemController,
            focusNode: focus,
            onNavigationStart: lines.beginUserNavigation,
            child: ScrollablePositionedList.builder(
              itemScrollController: lines.itemController,
              itemPositionsListener: lines.positionsListener,
              itemCount: 400,
              itemBuilder: (_, index) =>
                  SizedBox(height: 80, child: Text('$index')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final beforeLink = lines.captureAnchor()!.line;
      // כך מנווט קישור בתוך הספר.
      final link = lines.scrollToLine(200);
      await tester.pumpAndSettle();
      await link;
      if (startsOutsideReader) {
        unawaited(
          showDialog<void>(
            context: tester.element(find.byType(ProgressiveScroll).first),
            builder: (_) =>
                const AlertDialog(content: TextField(autofocus: true)),
          ),
        );
        await tester.pumpAndSettle();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.pageDown);
        Navigator.of(tester.element(find.byType(TextField))).pop();
        await tester.pumpAndSettle();
      }
      focus.requestFocus();
      await tester.pump();

      // חזרת מקלדת של Windows: כ-30 בשנייה, שני פריימים בין חזרה לחזרה.
      if (!startsOutsideReader) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.pageDown);
      }
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 17));
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.pageDown);
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.pageDown);
      await tester.pumpAndSettle();
      expect(lines.captureAnchor()!.line, greaterThan(200));

      Future<int> back() async {
        final navigation = lines.goBack();
        await tester.pumpAndSettle();
        await navigation;
        return lines.captureAnchor()!.line;
      }

      expect(await back(), 200);
      expect(await back(), beforeLink);
      expect(lines.history.value.back, isNull);
      await tester.pumpWidget(const SizedBox());
      lines.dispose();
    });
  }

  // issue #7279: אחרי "חזרה" הקשה על PageDown או חץ, או גרירת פס הגלילה,
  // מחקו את מסלול הקדימה, בעוד שגלגלת אינה מוחקת אותו. גלילה כזו שומרת
  // נקודת חזרה ולא מבטלת את הקדימה; קפיצה חדשה עדיין מבטלת אותה.
  testWidgets('PageDown אחרי חזרה אינו מוחק את מסלול הקדימה (issue #7279)', (
    tester,
  ) async {
    final lines = LineScrollController();
    final segments = buildReadingSegments(
      List.generate(400, (i) => 'שורה $i'),
      continuous: false,
    );
    lines.attach(
      ReadingViewportBinding(
        segments: () => segments,
        viewportExtent: () => 600,
      ),
    );
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ProgressiveScroll(
          scrollController: lines.itemController,
          focusNode: focus,
          onNavigationStart: lines.beginUserNavigation,
          child: ScrollablePositionedList.builder(
            itemScrollController: lines.itemController,
            itemPositionsListener: lines.positionsListener,
            itemCount: 400,
            itemBuilder: (_, index) =>
                SizedBox(height: 80, child: Text('$index')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> settle(Future<void> navigation) async {
      await tester.pumpAndSettle();
      await navigation;
    }

    await settle(lines.scrollToLine(200));
    await settle(lines.goBack());
    final backAt = lines.captureAnchor()!.line;
    expect(lines.history.value.forward!.line, 200);

    focus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(lines.captureAnchor()!.line, greaterThan(backAt));
    expect(lines.history.value.forward?.line, 200, reason: 'הקדימה נשאר');
    expect(lines.history.value.back!.line, backAt, reason: 'נקודת חזרה');

    // גרירת פס הגלילה עוברת באותו מסלול.
    lines.beginUserNavigation();
    expect(lines.history.value.forward?.line, 200);

    await settle(lines.goForward());
    expect(lines.captureAnchor()!.line, 200);

    // קפיצה חדשה עדיין מבטלת את הקדימה.
    await settle(lines.goBack());
    expect(lines.history.value.forward, isNotNull);
    await settle(lines.scrollToLine(350));
    expect(lines.history.value.forward, isNull);
    await tester.pumpWidget(const SizedBox());
    lines.dispose();
  });

  testWidgets('תיאור כפתור החזרה מתעדכן לפי יעד ההיסטוריה', (tester) async {
    final lines = LineScrollController(initialAnchor: initial);
    addTearDown(lines.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: ReaderBackButton.lines(
            lines,
            describe: (anchor) => anchor.line == 5 ? 'ביצה ב.' : 'ביצה כג.',
          ),
        ),
      ),
    );
    final back = find.byKey(const ValueKey('reader-back-location'));
    String tooltip() => tester.widget<BarSplitButton<int>>(back).tooltip;

    expect(tooltip(), 'חזרה למיקום הקודם');
    await lines.jumpToLine(230);
    await tester.pump();
    expect(tooltip(), 'חזרה אל ביצה ב.');
    await lines.jumpToLine(240);
    await tester.pump();
    expect(tooltip(), 'חזרה אל ביצה כג.');
    await tester.tap(
      find.descendant(
        of: back,
        matching: find.byIcon(FluentIcons.bookmark_24_regular),
      ),
    );
    await tester.pump();
    expect(tooltip(), 'חזרה אל ביצה ב.');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('כפתור חזרה מופעל אחרי ניווט ומשחזר את העוגן', (tester) async {
    final lines = LineScrollController(initialAnchor: initial);
    addTearDown(lines.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: ReaderBackButton.lines(lines),
        ),
      ),
    );
    expect(
      tester
          .widget<BarSplitButton<int>>(
            find.byKey(const ValueKey('reader-back-location')),
          )
          .onPressed,
      isNull,
    );
    await lines.jumpToLine(500);
    await tester.pump();
    expect(
      tester
          .widget<BarSplitButton<int>>(
            find.byKey(const ValueKey('reader-back-location')),
          )
          .onPressed,
      isNotNull,
    );
    // החלק הראשי של הכפתור המפוצל (במרכז שלו, במגע, עובר הקו שבין החלקים).
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('reader-back-location')),
        matching: find.byIcon(FluentIcons.bookmark_24_regular),
      ),
    );
    await tester.pump();
    expect(lines.captureAnchor(), initial);
    expect(
      tester
          .widget<BarSplitButton<int>>(
            find.byKey(const ValueKey('reader-back-location')),
          )
          .onPressed,
      isNull,
    );
    await tester.pumpWidget(const SizedBox());
  });
}
