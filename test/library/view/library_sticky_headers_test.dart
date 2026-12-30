import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/view/library_rows.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/theme/theme_exports.dart';

import '../../test_helpers/memory_cache_provider.dart';
import 'library_panel_harness.dart';
import 'library_tree_probe.dart';

final _desktop = TargetPlatformVariant.only(TargetPlatform.windows);

/// הכותרות שנשארות דבוקות בראש עץ הספרייה בזמן גלילה.
void main() {
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  Future<(LibraryPanelHarness, DeepTree)> open(
    WidgetTester tester, {
    Iterable<String>? folders,
    double height = 900,
    int books = 10,
  }) async {
    final tree = DeepTree(books: books);
    final harness = await LibraryPanelHarness.live(
      tester,
      library: tree.library,
      options: PanelOptions(size: Size(1200, height)),
    );
    await tree.open(tester, harness, folders);
    return (harness, tree);
  }

  testWidgets('שלוש כותרות נערמות, ומעבר לתיקייה אחות מחליף רק את הפנימית', (
    tester,
  ) async {
    const outer = ['הלכה', 'משנה תורה'];
    await open(tester, folders: [...outer, 'ספר זמנים', 'ספר אהבה']);
    final stacks = <String>{};
    for (var pixels = 200.0; pixels < 1000; pixels += 20) {
      await scrollTree(tester, pixels);
      final stack = [
        for (final dy in [20.0, 62.0, 103.0]) treeRowAt(tester, dy),
      ];
      if (stack.last == 'ספר זמנים' || stack.last == 'ספר אהבה') {
        expect(stack.take(2), outer, reason: '$pixels');
        stacks.add(stack.last!);
      }
    }
    expect(stacks, ['ספר זמנים', 'ספר אהבה']);
  }, variant: _desktop);

  // כל כותרת זזה בכל צעד לכל היותר כמו הגלילה עצמה, גם בהדבקה ובדחיפה.
  for (final height in [900.0, 420.0]) {
    testWidgets('הכותרות רציפות בכל הגלילה, בגובה $height', (tester) async {
      const step = 4.0;
      final (_, tree) = await open(tester, height: height, books: 4);
      final position = treePosition(tester);
      final folders = tree.folders.toSet();
      final viewport = treeRect(tester).height;
      final problems = <String>[];
      for (final direction in [1, -1]) {
        await scrollTree(
          tester,
          direction > 0 ? 0 : position.maxScrollExtent,
        );
        var before = treeRowTops(tester);
        while (direction > 0
            ? position.pixels < position.maxScrollExtent
            : position.pixels > 0) {
          position.jumpTo(
            (position.pixels + direction * step).clamp(
              0,
              position.maxScrollExtent,
            ),
          );
          await tester.pump();
          final after = treeRowTops(tester);
          for (final folder in folders) {
            final (from, to) = (before[folder], after[folder]);
            final isShown = [from, to].nonNulls.any(
              (top) => top > -36 && top < viewport - 2 * step,
            );
            if (!isShown) continue;
            if (from == null || to == null || (from - to).abs() > step + 0.6) {
              problems.add('$folder $from -> $to ב-${position.pixels}');
            }
          }
          before = after;
        }
      }
      expect(problems, isEmpty);
    }, variant: _desktop);
  }

  testWidgets('בקפיצה הכותרות במקומן כבר בפריים הראשון', (tester) async {
    await open(tester);
    List<String?> shown() => [
      for (var dy = 3.0; dy < 240; dy += 8) treeRowAt(tester, dy),
    ];
    for (final pixels in [1500.0, 300.0, 1000.0, 650.0, 60.0]) {
      treePosition(tester).jumpTo(pixels);
      await tester.pump();
      final first = shown();
      await tester.pump();
      await tester.pump();
      expect(first, shown(), reason: '$pixels');
    }
  }, variant: _desktop);

  testWidgets('PageUp מסמן רק שורה שנראית במלואה', (tester) async {
    final (harness, _) = await open(tester);
    for (var i = 0; i < 3; i++) {
      await harness.press(tester, LogicalKeyboardKey.pageDown);
    }
    for (var i = 0; i < 6; i++) {
      await harness.press(tester, LogicalKeyboardKey.pageUp);
      final marked = panelMarkedRow(tester)!;
      final top = treeRowTops(tester)[marked]!;
      expect(top, greaterThanOrEqualTo(-0.5), reason: marked);
      expect(treeRowAt(tester, top + 4), marked);
    }
  }, variant: _desktop);

  testWidgets('חץ למעלה משאיר את הספר המסומן מתחת לצל', (tester) async {
    final (harness, tree) = await open(tester);
    for (var i = 0; i < 3; i++) {
      await harness.press(tester, LogicalKeyboardKey.pageDown);
    }
    for (var i = 0; i < 30; i++) {
      await harness.press(tester, LogicalKeyboardKey.arrowUp);
      final marked = panelMarkedRow(tester)!;
      if (tree.folders.contains(marked)) continue;
      expect(
        treeRowTops(tester)[marked]! -
            stickyHeaders(
              tester,
            ).values.fold(0, (bottom, rect) => math.max(bottom, rect.bottom)),
        greaterThanOrEqualTo(AppShadows.scrollEdgeExtent - 1),
        reason: marked,
      );
    }
  }, variant: _desktop);

  testWidgets('לחיצה בין שתי כותרות אינה עוברת לספר שמתחתן, והגלגלת גוללת', (
    tester,
  ) async {
    final (harness, _) = await open(
      tester,
      folders: ['הלכה', 'משנה תורה', 'ספר זמנים'],
    );
    await scrollTree(tester, 260);
    final tops = treeRowTops(tester);
    expect(tops['הלכה'], 0);
    final gap = tops['משנה תורה']! - 1.5;
    expect(treeRowAt(tester, gap - 4), 'הלכה');
    expect(treeRowAt(tester, gap), isNull);

    await clickTree(tester, gap);
    await tester.pumpAndSettle();
    expect(harness.opened, isEmpty);
    expect(treePosition(tester).pixels, 260);

    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: treeRect(tester).topCenter + Offset(0, gap),
        scrollDelta: const Offset(0, 60),
      ),
    );
    await tester.pumpAndSettle();
    expect(treePosition(tester).pixels, closeTo(320, 1));
  }, variant: _desktop);

  testWidgets('Shift+Tab: השורה הממוקדת אינה מכוסה בכותרות', (tester) async {
    await open(tester, height: 600);
    Future<void> tab() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }

    for (var i = 0; i < 40; i++) {
      await tab();
    }
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    for (var i = 0; i < 24; i++) {
      await tab();
      final focused = FocusManager.instance.primaryFocus!.context!;
      final row = focused.findAncestorWidgetOfExactType<LibraryRow>()!;
      final center = tester.getCenter(panelRow(row.title)).dy;
      expect(
        treeRowAt(tester, center - treeRect(tester).top),
        row.title,
      );
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  }, variant: _desktop);

  group('סגירה של כותרת דבוקה', () {
    const folder = 'הלכות שבת';

    /// גולל למקום שבו [folder] דבוקה וכבר נדחפת, ומחזיר את הגובה שלה.
    Future<double> scrollToPushed(WidgetTester tester) async {
      await scrollTree(tester, 500);
      final top = stickyHeaders(tester)[folder]!.top;
      expect(top, lessThan(70));
      expect(treeRowAt(tester, top + 30), folder);
      return top;
    }

    testWidgets('כותרת באמצע דחיפה אינה קופצת', (tester) async {
      await open(tester);
      var top = await scrollToPushed(tester);
      await clickTree(tester, top + 30);
      await tester.pump();
      expect(treeRowTops(tester)[folder], closeTo(top, 1));
      for (var i = 0; i < 14; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final next = treeRowTops(tester)[folder]!;
        expect(next - top, inInclusiveRange(-0.5, 24));
        top = next;
      }
      expect(panelRowWidget(tester, folder).isExpanded, isFalse);
    }, variant: _desktop);

    testWidgets('ספרייה קטנה שמחליפה את העץ באמצע מתחילה מראשו', (
      tester,
    ) async {
      final (harness, _) = await open(tester);
      final top = await scrollToPushed(tester);
      await clickTree(tester, top + 30);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // ignore: invalid_use_of_visible_for_testing_member
      harness.library.emit(
        LibraryState(
          library: panelLibrary([
            panelCategory('אחר', books: (_) => [TextBook(title: 'ספר')]),
          ]),
        ),
      );
      await tester.pumpAndSettle();
      expect(panelRowTitles(tester), ['אחר']);
      expect(treeRowTops(tester)['אחר'], closeTo(AppTokens.spaceXS, 1));
    }, variant: _desktop);
  });
}
