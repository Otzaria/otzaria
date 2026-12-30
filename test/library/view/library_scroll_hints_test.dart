import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/view/library_items.dart';
import 'package:otzaria/library/view/library_rows.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../../test_helpers/memory_cache_provider.dart';
import 'library_panel_harness.dart';

final _desktop = TargetPlatformVariant.only(TargetPlatform.windows);
const _frame = Duration(milliseconds: 16);
const _authorHint = 'כל ספרי המחבר';
const _infoHint = 'תיאור הספר';

/// הרמזים של השורות נסגרים כשהרשימה נגללת תחת סמן שאינו זז.
void main() {
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  Future<void> pump(WidgetTester tester, {required bool inTree}) async {
    final folder = panelCategory(
      'הלכה',
      books: (self) => [
        for (var i = 0; i < 60; i++)
          TextBook(
            title: 'ספר $i',
            author: 'רבי אליהו',
            heShortDesc: _infoHint,
            order: i,
            category: self,
          ),
      ],
    );
    final harness = await LibraryPanelHarness.live(
      tester,
      library: panelLibrary([folder]),
      search: (_) => panelResults(folder.books),
    );
    if (inTree) {
      await tester.tap(panelRow('הלכה'));
      await tester.pumpAndSettle();
    } else {
      await harness.search(tester, 'ספר');
    }
  }

  Future<void> waitForHint(WidgetTester tester, String hint) async {
    // בלי pumpAndSettle: בתצוגה המקדימה של הספר מסתובב מחוון טעינה.
    for (var i = 0; i < 8 && find.text(hint).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 90));
    }
    expect(find.text(hint), findsOneWidget);
  }

  /// מעביר את הסמן אל [target] ומחכה לרמז [hint].
  Future<Offset> hover(WidgetTester tester, Finder target, String hint) async {
    final position = tester.getCenter(target);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: position);
    addTearDown(mouse.removePointer);
    await waitForHint(tester, hint);
    return position;
  }

  Finder inRow(String title, Finder matching) =>
      find.descendant(of: panelRow(title), matching: matching);

  ScrollPosition positionOf(WidgetTester tester, {required bool inTree}) =>
      tester
          .stateList<ScrollableState>(
            find.descendant(
              of: inTree ? panelTree : panelResultsList,
              matching: find.byType(Scrollable),
            ),
          )
          .first
          .position;

  double rowStep(WidgetTester tester) =>
      tester.getTopLeft(panelRow('ספר 7')).dy -
      tester.getTopLeft(panelRow('ספר 6')).dy;

  /// כל עוד [isScrolling], אף רמז אינו מוצג באף פריים.
  Future<void> expectNoHints(
    WidgetTester tester,
    bool Function() isScrolling,
  ) async {
    var frames = 0;
    do {
      await tester.pump(_frame);
      expect(find.text(_authorHint), findsNothing, reason: 'פריים $frames');
      expect(find.text(_infoHint), findsNothing, reason: 'פריים $frames');
      frames++;
    } while (isScrolling());
    expect(frames, greaterThan(2));
  }

  for (final inTree in [true, false]) {
    final place = inTree ? 'בעץ' : 'בתוצאות';
    for (final (name, target, hint) in [
      ('קישור המחבר', find.text('רבי אליהו'), _authorHint),
      ('לחצן המידע', find.byType(LibraryInfoButton), _infoHint),
    ]) {
      testWidgets('$place, $name: הגלגלת סוגרת מיד, והרמז חוזר בעצירה', (
        tester,
      ) async {
        await pump(tester, inTree: inTree);
        final position = await hover(tester, inRow('ספר 6', target), hint);
        final scroll = positionOf(tester, inTree: inTree);
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: position,
            scrollDelta: Offset(0, 6 * rowStep(tester)),
          ),
        );
        await expectNoHints(tester, () => scroll.isScrollingNotifier.value);
        await waitForHint(tester, hint);
      }, variant: _desktop);
    }
  }

  testWidgets('משטח מגע סוגר את הרמז מיד', (tester) async {
    await pump(tester, inTree: false);
    final author = inRow('ספר 6', find.text('רבי אליהו'));
    final position = await hover(tester, author, _authorHint);
    final trackpad = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    await trackpad.panZoomStart(position);
    for (var i = 1; i <= 6; i++) {
      await trackpad.panZoomUpdate(position, pan: Offset(0, -30.0 * i));
      await tester.pump(_frame);
      expect(find.text(_authorHint), findsNothing, reason: 'עדכון $i');
    }
    await trackpad.panZoomEnd();
  }, variant: _desktop);

  testWidgets('קפיצה, כמו במקלדת ובגרירת הפס, סוגרת את הרמז מיד', (
    tester,
  ) async {
    await pump(tester, inTree: false);
    final author = inRow('ספר 6', find.text('רבי אליהו'));
    await hover(tester, author, _authorHint);
    positionOf(tester, inTree: false).jumpTo(120);
    await tester.pump(_frame);
    expect(author, findsOneWidget);
    expect(find.text(_authorHint), findsNothing);
  }, variant: _desktop);

  testWidgets('הגלילה בונה מחדש רק את השורות שהסמן עובר בהן', (tester) async {
    await pump(tester, inTree: false);
    final far = tester.element(panelRow('ספר 1'));
    final position = await hover(
      tester,
      inRow('ספר 6', find.text('רבי אליהו')),
      _authorHint,
    );
    final rebuilt = <String>[];
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget case LibraryRow(:final title)) rebuilt.add(title);
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    await tester.sendEventToBinding(
      PointerScrollEvent(position: position, scrollDelta: const Offset(0, 3)),
    );
    await waitForHint(tester, _authorHint);
    debugOnRebuildDirtyWidget = null;
    expect(far.mounted, isTrue);
    expect(rebuilt.toSet().difference({'ספר 6', 'ספר 7'}), isEmpty);
  }, variant: _desktop);
}
