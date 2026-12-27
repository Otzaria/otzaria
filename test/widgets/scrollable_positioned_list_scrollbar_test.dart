import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/feedback/scrollable_positioned_list_scrollbar.dart';
import 'package:otzaria/widgets/layout/adaptive_side_pane.dart';
import 'package:otzaria/widgets/layout/resizable_drag_handle.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

class _ListFixture {
  _ListFixture(this.heights);

  final List<double> heights;
  final item = ItemScrollController();
  final pixels = ScrollController(keepScrollOffset: false);

  Widget app({
    TextDirection direction = TextDirection.ltr,
    bool reverse = false,
    bool accurateEstimates = true,
    EdgeInsets? padding,
    String Function(int)? label,
    VoidCallback? onNavigationStart,
    IndexedWidgetBuilder? itemBuilder,
  }) => MaterialApp(
    home: Directionality(
      textDirection: direction,
      child: Scaffold(
        body: ScrollablePositionedListScrollbar(
          scrollController: item,
          itemCount: heights.length,
          labelForIndex: label,
          onNavigationStart: onNavigationStart,
          child: ScrollablePositionedList.builder(
            key: ValueKey(this),
            itemScrollController: item,
            scrollController: pixels,
            itemCount: heights.length,
            reverse: reverse,
            padding: padding,
            estimateExtent: accurateEstimates
                ? (index, width) => heights[index]
                : null,
            itemBuilder:
                itemBuilder ??
                (_, index) => SizedBox(
                  height: heights[index],
                  child: Text('שורה $index'),
                ),
          ),
        ),
      ),
    ),
  );
}

final _track = find.byKey(ScrollablePositionedListScrollbar.trackKey);
final _thumb = find.byKey(ScrollablePositionedListScrollbar.thumbKey);

Future<_ListFixture> _pumpList(
  WidgetTester tester, {
  List<double>? heights,
  TextDirection direction = TextDirection.ltr,
  bool reverse = false,
  bool accurateEstimates = true,
  EdgeInsets? padding,
  String Function(int)? label,
  VoidCallback? onNavigationStart,
  IndexedWidgetBuilder? itemBuilder,
}) async {
  tester.view.physicalSize = const Size(800, 600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final fixture = _ListFixture(heights ?? List.filled(100, 100));
  addTearDown(fixture.pixels.dispose);
  await tester.pumpWidget(
    fixture.app(
      direction: direction,
      reverse: reverse,
      accurateEstimates: accurateEstimates,
      padding: padding,
      label: label,
      onNavigationStart: onNavigationStart,
      itemBuilder: itemBuilder,
    ),
  );
  await tester.pumpAndSettle();
  return fixture;
}

void _expectPhysicalThumb(WidgetTester tester, _ListFixture fixture) {
  final position = fixture.pixels.position;
  final range = position.maxScrollExtent - position.minScrollExtent;
  if (range <= 0 || fixture.heights.isEmpty) {
    expect(_thumb, findsNothing);
    return;
  }
  _expectPhysicalPosition(tester, position);
}

void _expectPhysicalPosition(WidgetTester tester, ScrollPosition position) {
  final range = position.maxScrollExtent - position.minScrollExtent;
  final track = tester.getRect(_track);
  final thumb = tester.getRect(_thumb);
  final height =
      (position.viewportDimension / (range + position.viewportDimension)).clamp(
        0.05,
        1.0,
      );
  var fraction = ((position.pixels - position.minScrollExtent) / range).clamp(
    0.0,
    1.0,
  );
  if (position.axisDirection == AxisDirection.up) fraction = 1 - fraction;
  expect(thumb.height, closeTo(track.height * height, 0.01));
  expect(
    thumb.top - track.top,
    closeTo(track.height * (1 - height) * fraction, 0.01),
  );
}

double _targetAtTrack(
  WidgetTester tester,
  ScrollPosition position,
  double trackFraction,
) {
  final track = tester.getRect(_track);
  final height = tester.getRect(_thumb).height / track.height;
  final fraction = ((trackFraction - height / 2) / (1 - height)).clamp(
    0.0,
    1.0,
  );
  return position.minScrollExtent +
      fraction * (position.maxScrollExtent - position.minScrollExtent);
}

double _targetAt(WidgetTester tester, _ListFixture fixture, double dy) {
  final track = tester.getRect(_track);
  final height = tester.getRect(_thumb).height / track.height;
  var fraction = ((dy / track.height - height / 2) / (1 - height)).clamp(
    0.0,
    1.0,
  );
  final position = fixture.pixels.position;
  if (position.axisDirection == AxisDirection.up) fraction = 1 - fraction;
  return position.minScrollExtent +
      fraction * (position.maxScrollExtent - position.minScrollExtent);
}

Future<TestGesture> _hover(WidgetTester tester, Offset position) async {
  final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await gesture.addPointer(location: const Offset(400, 300));
  await gesture.moveTo(position);
  await tester.pump();
  addTearDown(gesture.removePointer);
  return gesture;
}

void main() {
  testWidgets('האגודל משקף אורך תוכן גם כשפריט אחרון ארוך מאוד', (
    tester,
  ) async {
    final fixture = await _pumpList(
      tester,
      heights: [...List.filled(9, 50.0), 1500],
    );
    fixture.pixels.jumpTo(250);
    await tester.pumpAndSettle();
    expect(fixture.pixels.position.maxScrollExtent, 1350);
    _expectPhysicalThumb(tester, fixture);
    final track = tester.getRect(_track);
    final thumb = tester.getRect(_thumb);
    expect(
      (thumb.top - track.top) / (track.height - thumb.height),
      closeTo(250 / 1350, 0.001),
    );
  });

  testWidgets('גרירת מסילה מגיעה לסוף בתוך פסקה הגבוהה ממסך', (tester) async {
    final fixture = await _pumpList(tester, heights: [3000]);
    await tester.tapAt(
      tester.getRect(_track).bottomCenter - const Offset(0, 1),
    );
    await tester.pumpAndSettle();
    expect(fixture.pixels.offset, closeTo(2400, 0.01));
    _expectPhysicalThumb(tester, fixture);
    expect(
      tester.getRect(_thumb).bottom,
      closeTo(tester.getRect(_track).bottom, 0.01),
    );
  });

  for (final itemCount in [1, 3]) {
    testWidgets(
      'גרירת אגודל עוברת בתוך פריטים גבוהים עד סוף האחרון: count=$itemCount',
      (tester) async {
        final fixture = await _pumpList(
          tester,
          heights: List.filled(itemCount, 4000),
        );
        final gesture = await tester.startGesture(
          tester.getRect(_thumb).center,
        );
        await gesture.moveBy(const Offset(0, 700));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(
          fixture.pixels.offset,
          closeTo(fixture.pixels.position.maxScrollExtent, 0.01),
        );
        final last = fixture.item.listController!
            .computeItemPositions()!
            .singleWhere((position) => position.index == itemCount - 1);
        expect(last.itemTrailingEdge, closeTo(1, 0.01));
        _expectPhysicalThumb(tester, fixture);
      },
    );
  }

  testWidgets('לחיצה באמצע המסילה ממפה לפיקסלים גם בגבהים משתנים', (
    tester,
  ) async {
    final fixture = await _pumpList(
      tester,
      heights: [...List.filled(9, 50.0), 1500],
    );
    final target = _targetAt(tester, fixture, 300);
    await tester.tapAt(tester.getRect(_track).topCenter + const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(fixture.pixels.offset, closeTo(target, 0.01));
    _expectPhysicalThumb(tester, fixture);
  });

  testWidgets('אגודל מינימלי שומר את מיפוי הטווח ואת ההגעה לתחתית', (
    tester,
  ) async {
    final fixture = await _pumpList(tester, heights: List.filled(10000, 100));
    expect(tester.getRect(_thumb).height, closeTo(30, 0.01));
    await tester.tapAt(
      tester.getRect(_track).bottomCenter - const Offset(0, 1),
    );
    await tester.pumpAndSettle();
    expect(fixture.pixels.offset, fixture.pixels.position.maxScrollExtent);
    _expectPhysicalThumb(tester, fixture);
  });

  for (final reverse in [false, true]) {
    testWidgets('מיקום וגרירה תואמים לכיוון הרשימה reverse=$reverse', (
      tester,
    ) async {
      final fixture = await _pumpList(tester, reverse: reverse);
      _expectPhysicalThumb(tester, fixture);
      final target = _targetAt(tester, fixture, 180);
      await tester.tapAt(
        tester.getRect(_track).topCenter + const Offset(0, 180),
      );
      await tester.pumpAndSettle();
      expect(fixture.pixels.offset, closeTo(target, 0.01));
      _expectPhysicalThumb(tester, fixture);
    });
  }

  testWidgets('לחיצה על האגודל אינה מקפיצה ואינה רושמת ניווט', (tester) async {
    var navigations = 0;
    final fixture = await _pumpList(
      tester,
      onNavigationStart: () => navigations++,
    );
    await tester.tapAt(tester.getRect(_thumb).center);
    await tester.pumpAndSettle();
    expect(fixture.pixels.offset, 0);
    expect(navigations, 0);
  });

  testWidgets('גרירה נותנת משוב ראשון מיידי ורושמת ניווט פעם אחת', (
    tester,
  ) async {
    final starts = <double>[];
    late _ListFixture fixture;
    fixture = await _pumpList(
      tester,
      onNavigationStart: () => starts.add(fixture.pixels.offset),
    );
    final gesture = await tester.startGesture(tester.getRect(_thumb).center);
    await gesture.moveBy(const Offset(0, 40));
    expect(fixture.pixels.offset, greaterThan(0));
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(0, 3));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(starts, [0]);
    _expectPhysicalThumb(tester, fixture);
  });

  for (final reverse in [false, true]) {
    testWidgets(
      'גרירה איטית בספר ארוך אינה מדלגת על טקסט והאגודל צמוד לתוכן '
      '(issue #5594): reverse=$reverse',
      (tester) async {
        final fixture = await _pumpList(
          tester,
          heights: List.filled(10000, 100),
          reverse: reverse,
        );
        final position = fixture.pixels.position;
        fixture.pixels.jumpTo(position.maxScrollExtent / 2);
        await tester.pumpAndSettle();
        final gesture = await tester.startGesture(
          tester.getRect(_thumb).center,
          kind: PointerDeviceKind.mouse,
        );
        await gesture.moveBy(const Offset(0, 20));
        await tester.pump(const Duration(milliseconds: 16));
        _expectPhysicalThumb(tester, fixture);
        var previous = position.pixels;
        for (var i = 0; i < 20; i++) {
          await gesture.moveBy(const Offset(0, 1));
          await tester.pump(const Duration(milliseconds: 16));
          final moved = (position.pixels - previous) * (reverse ? -1 : 1);
          expect(moved, greaterThan(0));
          expect(
            moved,
            lessThanOrEqualTo(position.viewportDimension / 4 + 0.01),
            reason: 'פיקסל אחד של גרירה דילג על יותר מרבע מסך של טקסט',
          );
          _expectPhysicalThumb(tester, fixture);
          previous = position.pixels;
        }
        await gesture.up();
        await tester.pumpAndSettle();
        expect(position.pixels, closeTo(previous, 0.01));
        _expectPhysicalThumb(tester, fixture);
      },
    );
  }

  testWidgets('אותה תנועת גרירה נותנת אותו מיקום באירוע אחד ובהרבה אירועים', (
    tester,
  ) async {
    Future<double> drag(List<double> steps) async {
      final fixture = await _pumpList(tester, heights: List.filled(10000, 100));
      fixture.pixels.jumpTo(fixture.pixels.position.maxScrollExtent / 2);
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(
        tester.getRect(_thumb).center,
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump(const Duration(milliseconds: 16));
      for (final step in steps) {
        await gesture.moveBy(Offset(0, step));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();
      _expectPhysicalThumb(tester, fixture);
      return fixture.pixels.offset;
    }

    final single = await drag([30]);
    final split = await drag(List.filled(60, 0.5));
    expect(split, closeTo(single, 0.01));
  });

  testWidgets('עדכונים באותו פריים מתאחדים והשחרור נוחת ביעד האחרון', (
    tester,
  ) async {
    final fixture = await _pumpList(tester);
    var updates = 0;
    fixture.pixels.addListener(() => updates++);
    final gesture = await tester.startGesture(tester.getRect(_thumb).center);
    await gesture.moveBy(const Offset(0, 40));
    final first = fixture.pixels.offset;
    final firstUpdates = updates;
    for (var i = 0; i < 20; i++) {
      await gesture.moveBy(const Offset(0, 2));
    }
    expect(updates, firstUpdates);
    expect(fixture.pixels.offset, first);
    await gesture.up();
    expect(
      fixture.pixels.offset,
      closeTo(
        first + 40 * _dragRatio(tester, fixture.pixels.position),
        0.01,
      ),
    );
    expect(updates, firstUpdates + 1);
    await tester.pumpAndSettle();
    _expectPhysicalThumb(tester, fixture);
  });

  testWidgets('חזרה ליעד הקיים מבטלת יעד ממתין באותו פריים', (tester) async {
    final fixture = await _pumpList(tester);
    final gesture = await tester.startGesture(tester.getRect(_thumb).center);
    await gesture.moveBy(const Offset(0, 80));
    final first = fixture.pixels.offset;
    await gesture.moveBy(const Offset(0, 40));
    await gesture.moveBy(const Offset(0, -40));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(fixture.pixels.offset, closeTo(first, 0.01));
  });

  testWidgets('ביטול גרירה אינו מבצע יעד ממתין', (tester) async {
    final fixture = await _pumpList(tester, label: (index) => 'יעד $index');
    final gesture = await tester.startGesture(tester.getRect(_thumb).center);
    await gesture.moveBy(const Offset(0, 40));
    final first = fixture.pixels.offset;
    await gesture.moveBy(const Offset(0, 100));
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(fixture.pixels.offset, closeTo(first, 0.01));
    expect(find.textContaining('יעד '), findsNothing);
  });

  testWidgets('לחיצה שהתפתחה לגרירת מסילה רושמת נקודת מוצא אחת', (
    tester,
  ) async {
    final starts = <double>[];
    late _ListFixture fixture;
    fixture = await _pumpList(
      tester,
      onNavigationStart: () => starts.add(fixture.pixels.offset),
    );
    final gesture = await tester.startGesture(
      tester.getRect(_track).topCenter + const Offset(0, 250),
    );
    await tester.pump(const Duration(milliseconds: 150));
    await gesture.moveBy(const Offset(0, 50));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(starts, [0]);
    await tester.tapAt(
      tester.getRect(_track).bottomCenter - const Offset(0, 1),
    );
    await tester.pumpAndSettle();
    expect(starts.length, 2);
  });

  for (final onThumb in [false, true]) {
    testWidgets(
      'גלילה בשתי אצבעות בלוח מגע ${onThumb ? 'על האגודל' : 'על המסילה'} '
      'אינה מזיזה את הספר כגרירת פס (issue #2680)',
      (tester) async {
        var navigations = 0;
        final fixture = await _pumpList(
          tester,
          heights: List.filled(2000, 100),
          onNavigationStart: () => navigations++,
        );
        fixture.pixels.jumpTo(5000);
        await tester.pump();
        final at = onThumb
            ? tester.getRect(_thumb).center
            : tester.getRect(_track).center;
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.trackpad,
        );
        await gesture.panZoomStart(at);
        for (var i = 1; i <= 3; i++) {
          await gesture.panZoomUpdate(at, pan: Offset(0, 10.0 * i));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await gesture.panZoomEnd();
        await tester.pumpAndSettle();
        expect(
          (fixture.pixels.offset - 5000).abs(),
          lessThanOrEqualTo(30),
          reason: 'תנועה של 30px בלוח המגע הזיזה את הספר כמו גרירת האגודל',
        );
        expect(navigations, 0);
      },
    );
  }

  testWidgets('גרירת פס מבטלת יעד של אנימציה קודמת', (tester) async {
    final fixture = await _pumpList(tester);
    final animation = fixture.item.scrollTo(
      index: 90,
      duration: const Duration(seconds: 2),
    );
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    final gesture = await tester.startGesture(tester.getRect(_thumb).center);
    await gesture.moveBy(const Offset(0, -60));
    await gesture.up();
    await tester.pumpAndSettle();
    await animation;
    final landed = fixture.pixels.offset;
    await tester.pump(const Duration(seconds: 3));
    expect(fixture.pixels.offset, landed);
    _expectPhysicalThumb(tester, fixture);
  });

  testWidgets('התווית מתייחסת לפריט ביעד הפיזי ומחשבת רק בעת שינוי אינדקס', (
    tester,
  ) async {
    final calls = <int>[];
    final fixture = await _pumpList(
      tester,
      heights: [...List.filled(9, 50.0), 1500],
      label: (index) {
        calls.add(index);
        return 'יעד $index';
      },
    );
    final track = tester.getRect(_track);
    final expected = fixture.item.indexForScrollOffset(
      _targetAt(tester, fixture, 300),
    );
    final gesture = await _hover(
      tester,
      track.topCenter + const Offset(0, 300),
    );
    expect(find.text('יעד $expected'), findsOneWidget);
    expect(calls, [expected]);
    await gesture.moveBy(const Offset(0, 0.1));
    await tester.pump();
    expect(calls, [expected]);
    await gesture.moveTo(const Offset(400, 300));
    await tester.pump();
    expect(find.textContaining('יעד '), findsNothing);
  });

  testWidgets('ריפוד לפני פריט אפס מציג את כתובתו בתווית', (tester) async {
    await _pumpList(
      tester,
      padding: const EdgeInsets.only(top: 30),
      label: (index) => 'יעד $index',
    );
    await _hover(tester, tester.getRect(_track).topCenter + const Offset(0, 1));
    expect(find.text('יעד 0'), findsOneWidget);
  });

  testWidgets('לחיצה בודדת במגע אינה משאירה תווית יתומה', (tester) async {
    await _pumpList(tester, label: (index) => 'יעד $index');
    await tester.tapAt(tester.getRect(_track).center);
    await tester.pumpAndSettle();
    expect(find.textContaining('יעד '), findsNothing);
  });

  testWidgets('ללא תוויות ריחוף וגרירה אינם זורקים', (tester) async {
    await _pumpList(tester);
    await _hover(tester, tester.getRect(_track).center);
    await tester.dragFrom(tester.getRect(_thumb).center, const Offset(0, 100));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('תוכן שגדל בפריט קיים מחזיר את המסילה', (tester) async {
    final height = ValueNotifier(40.0);
    addTearDown(height.dispose);
    final fixture = await _pumpList(
      tester,
      heights: [40],
      itemBuilder: (_, index) => ValueListenableBuilder<double>(
        valueListenable: height,
        builder: (_, value, child) => SizedBox(height: value),
      ),
    );
    expect(_track, findsNothing);
    height.value = 900;
    await tester.pumpAndSettle();
    expect(_track, findsOneWidget);
    _expectPhysicalThumb(tester, fixture);
  });

  testWidgets('תוכן שהתכווץ מסתיר גם את התווית תחת הסמן', (tester) async {
    final height = ValueNotifier(900.0);
    addTearDown(height.dispose);
    await _pumpList(
      tester,
      heights: [900],
      label: (index) => 'יעד $index',
      itemBuilder: (_, index) => ValueListenableBuilder<double>(
        valueListenable: height,
        builder: (_, value, child) => SizedBox(height: value),
      ),
    );
    await _hover(tester, tester.getRect(_track).center);
    expect(find.text('יעד 0'), findsOneWidget);
    height.value = 40;
    await tester.pumpAndSettle();
    expect(_track, findsNothing);
    expect(find.text('יעד 0'), findsNothing);
  });

  for (final heights in [
    <double>[],
    [40.0],
    [100.0, 200.0],
  ]) {
    testWidgets('אין רצועה כשכל התוכן נכנס במסך: $heights', (tester) async {
      final fixture = await _pumpList(tester, heights: heights);
      expect(_track, findsNothing);
      expect(tester.getRect(find.byType(ScrollablePositionedList)).left, 0);
      if (heights.isNotEmpty) {
        expect(tester.getTopLeft(find.text('שורה 0')).dy, 0);
      }
      _expectPhysicalThumb(tester, fixture);
    });
  }

  for (final direction in TextDirection.values) {
    testWidgets('רצועת 12px ואגודל בדופן ההתחלה: $direction', (tester) async {
      await _pumpList(tester, direction: direction);
      final track = tester.getRect(_track);
      final thumb = tester.getRect(_thumb);
      final content = tester.getRect(find.byType(ScrollablePositionedList));
      expect(track.width, 12);
      if (direction == TextDirection.rtl) {
        expect(track.right, 800);
        expect(track.right - thumb.right, 2);
        expect(content.right, 788);
      } else {
        expect(track.left, 0);
        expect(thumb.left - track.left, 2);
        expect(content.left, 12);
      }
    });
  }

  for (final paneOnRight in [false, true]) {
    testWidgets('ידית חלונית צד אינה מכסה את האגודל: right=$paneOnRight', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(500, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fixture = _ListFixture(List.filled(100, 80));
      addTearDown(fixture.pixels.dispose);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('he', 'IL'),
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [Locale('he', 'IL')],
          home: Scaffold(
            body: AdaptiveSidePane(
              isOpen: true,
              alignment: paneOnRight
                  ? AlignmentDirectional.centerEnd
                  : AlignmentDirectional.centerStart,
              isResizable: true,
              onPaneWidthChanged: (_) {},
              onClose: () {},
              mainContent: const SizedBox.expand(),
              paneContent: ScrollablePositionedListScrollbar(
                scrollController: fixture.item,
                itemCount: 100,
                child: ScrollablePositionedList.builder(
                  itemScrollController: fixture.item,
                  scrollController: fixture.pixels,
                  itemCount: 100,
                  estimateExtent: (_, width) => 80,
                  itemBuilder: (_, index) =>
                      SizedBox(height: 80, child: Text('שורה $index')),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final pane = tester.getRect(
        find.byType(ScrollablePositionedListScrollbar),
      );
      final thumb = tester.getRect(_thumb);
      final handle = tester.getRect(find.byType(ResizableDragHandle));
      expect(handle.contains(thumb.center), isFalse);
      expect(thumb.center.dx, greaterThan(pane.center.dx));
      final grip = tester.getRect(
        find.descendant(
          of: find.byType(ResizableDragHandle),
          matching: find.byType(AnimatedContainer),
        ),
      );
      expect(
        grip.center.dx,
        closeTo(paneOnRight ? pane.left : pane.right, 0.5),
      );
    });
  }

  testWidgets('מיקום בסוף רשימה נשאר פיזי והמסילה נשארת גלויה', (tester) async {
    final fixture = await _pumpList(
      tester,
      heights: List.generate(40, (index) => index.isEven ? 80 : 350),
    );
    fixture.pixels.jumpTo(fixture.pixels.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(_track, findsOneWidget);
    _expectPhysicalThumb(tester, fixture);
    expect(tester.getRect(_thumb).bottom, closeTo(600, 0.01));
  });

  testWidgets('אומדנים טובים מונעים נסיגה ונשימה בגבהים משתנים', (
    tester,
  ) async {
    final fixture = await _pumpList(
      tester,
      heights: List.generate(
        200,
        (index) => const [40.0, 90.0, 240.0, 60.0, 150.0, 320.0][index % 6],
      ),
    );
    final height = tester.getRect(_thumb).height;
    var top = tester.getRect(_thumb).top;
    for (var i = 0; i < 100; i++) {
      fixture.pixels.jumpTo(
        math.min(
          fixture.pixels.offset + 30,
          fixture.pixels.position.maxScrollExtent,
        ),
      );
      await tester.pumpAndSettle();
      _expectPhysicalThumb(tester, fixture);
      expect(tester.getRect(_thumb).top, greaterThanOrEqualTo(top - 0.01));
      expect(tester.getRect(_thumb).height, closeTo(height, 0.01));
      top = tester.getRect(_thumb).top;
    }
  });

  testWidgets('גם אומדנים שמשתנים מקבלים יחס ממטריקות הפיקסלים הנוכחיות', (
    tester,
  ) async {
    final fixture = await _pumpList(
      tester,
      accurateEstimates: false,
      heights: List.generate(200, (index) => index.isEven ? 40 : 700),
    );
    for (var i = 0; i < 30; i++) {
      fixture.pixels.jumpTo(
        math.min(
          fixture.pixels.offset + 100,
          fixture.pixels.position.maxScrollExtent,
        ),
      );
      await tester.pumpAndSettle();
      _expectPhysicalThumb(tester, fixture);
    }
  });

  for (final reverse in [false, true]) {
    for (final estimatedHeight in [50.0, 200.0]) {
      for (final flushOnRelease in [false, true]) {
        testWidgets(
          'גרירה נשארת יחסית אחרי שינוי אומדנים: '
          'height=$estimatedHeight reverse=$reverse release=$flushOnRelease',
          (tester) async {
            final fixture = await _pumpList(
              tester,
              heights: List.filled(1000, 100.0),
              reverse: reverse,
            );
            final position = fixture.pixels.position;
            fixture.pixels.jumpTo(position.maxScrollExtent / 2);
            await tester.pumpAndSettle();
            final gesture = await tester.startGesture(
              tester.getRect(_thumb).center,
              kind: PointerDeviceKind.mouse,
            );
            await gesture.moveBy(const Offset(0, 40));
            await tester.pump(const Duration(milliseconds: 16));

            final listController = fixture.item.listController!;
            final beforeUpdate = position.pixels;
            final anchor = listController.anchor!;
            final oldRange =
                position.maxScrollExtent - position.minScrollExtent;
            final update = listController.updateEstimatedExtents({
              for (var index = 600; index < 1000; index++)
                index: estimatedHeight,
            });
            await tester.pump(const Duration(milliseconds: 16));
            await update;
            expect(position.pixels, closeTo(beforeUpdate, 0.01));
            expect(listController.anchor!.index, anchor.index);
            expect(
              listController.anchor!.offsetInItem,
              closeTo(anchor.offsetInItem, 0.01),
            );
            final newRange =
                position.maxScrollExtent - position.minScrollExtent;
            expect(
              newRange,
              closeTo(oldRange + 400 * (estimatedHeight - 100), 0.01),
            );
            await tester.pump();
            _expectPhysicalThumb(tester, fixture);

            final pixelsPerDragPixel =
                (reverse ? -1 : 1) * _dragRatio(tester, position);
            await gesture.moveBy(const Offset(0, 1));
            final firstTarget = beforeUpdate + pixelsPerDragPixel;
            expect(position.pixels, closeTo(firstTarget, 0.01));
            for (var i = 0; i < 10; i++) {
              await gesture.moveBy(const Offset(0, 0.25));
            }
            expect(position.pixels, closeTo(firstTarget, 0.01));
            final lastTarget = beforeUpdate + 3.5 * pixelsPerDragPixel;
            if (flushOnRelease) {
              await gesture.up();
              expect(position.pixels, closeTo(lastTarget, 0.01));
            } else {
              await tester.pump(const Duration(milliseconds: 16));
              expect(position.pixels, closeTo(lastTarget, 0.01));
              await gesture.up();
            }
            await tester.pumpAndSettle();
            expect(position.pixels, closeTo(lastTarget, 0.01));
            _expectPhysicalThumb(tester, fixture);
          },
        );
      }
    }
  }

  for (final reverse in [false, true]) {
    testWidgets(
      'יעד גרירה ממתין שומר מקור אחרי שינוי אומדנים לפניו: reverse=$reverse',
      (tester) async {
        final fixture = await _pumpList(
          tester,
          heights: List.filled(1000, 100.0),
          reverse: reverse,
        );
        final position = fixture.pixels.position;
        fixture.pixels.jumpTo(position.maxScrollExtent / 2);
        await tester.pumpAndSettle();
        final gesture = await tester.startGesture(
          tester.getRect(_thumb).center,
          kind: PointerDeviceKind.mouse,
        );
        await gesture.moveBy(const Offset(0, 40));
        await tester.pump(const Duration(milliseconds: 16));

        final listController = fixture.item.listController!;
        final source = find.text('שורה ${listController.anchor!.index + 3}');
        final sourceTop = tester.getTopLeft(source).dy;
        expect(sourceTop, inExclusiveRange(0, position.viewportDimension));
        final beforeDrag = position.pixels;
        final distance = 0.75 * _dragRatio(tester, position);
        expect(sourceTop - distance, greaterThanOrEqualTo(0));
        await gesture.moveBy(const Offset(0, 0.5));
        final immediateTarget = position.pixels;
        for (var i = 0; i < 10; i++) {
          await gesture.moveBy(const Offset(0, 0.025));
        }
        expect(position.pixels, immediateTarget);
        final update = listController.updateEstimatedExtents({
          for (var index = 0; index < 200; index++) index: 150,
        });
        await tester.pump(const Duration(milliseconds: 16));
        await update;
        expect(
          position.pixels,
          closeTo(beforeDrag + (reverse ? -distance : distance) + 10000, 0.01),
        );
        expect(
          tester.getTopLeft(source).dy,
          closeTo(sourceTop - distance, 0.01),
        );
        await gesture.up();
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(source).dy,
          closeTo(sourceTop - distance, 0.01),
        );
        _expectPhysicalThumb(tester, fixture);
      },
    );
  }

  for (final reverse in [false, true]) {
    for (final flushOnRelease in [false, true]) {
      testWidgets(
        'תיקון pixels מעביר יעד ממתין למערכת החדשה: '
        'reverse=$reverse release=$flushOnRelease',
        (tester) async {
          final fixture = await _pumpList(
            tester,
            heights: List.filled(1000, 100.0),
            reverse: reverse,
            label: (index) => 'יעד $index',
          );
          final position = fixture.pixels.position;
          fixture.pixels.jumpTo(position.maxScrollExtent / 2);
          await tester.pumpAndSettle();
          final gesture = await tester.startGesture(
            tester.getRect(_thumb).center,
            kind: PointerDeviceKind.mouse,
          );
          await gesture.moveBy(const Offset(0, 40));
          await tester.pump(const Duration(milliseconds: 16));
          final beforeDrag = position.pixels;
          final distance =
              (reverse ? -1 : 1) * 3.5 * _dragRatio(tester, position);
          await gesture.moveBy(const Offset(0, 1));
          final immediateTarget = position.pixels;
          for (var i = 0; i < 10; i++) {
            await gesture.moveBy(const Offset(0, 0.25));
          }
          expect(position.pixels, immediateTarget);

          position.correctBy(10000);
          final context = tester.element(find.byType(ScrollablePositionedList));
          ScrollMetricsNotification(
            metrics: position.copyWith(),
            context: context,
          ).dispatch(context);
          expect(position.pixels, immediateTarget + 10000);
          final target = beforeDrag + distance + 10000;
          if (flushOnRelease) {
            await gesture.up();
            expect(position.pixels, closeTo(target, 0.01));
          } else {
            await tester.pump(const Duration(milliseconds: 16));
            expect(position.pixels, closeTo(target, 0.01));
            _expectPhysicalThumb(tester, fixture);
            final index = fixture.item.indexForScrollOffset(position.pixels);
            expect(index, isNotNull);
            expect(find.text('יעד $index'), findsOneWidget);
            await gesture.up();
          }
          await tester.pumpAndSettle();
          expect(position.pixels, closeTo(target, 0.01));
          _expectPhysicalThumb(tester, fixture);
        },
      );
    }
  }

  for (final reverse in [false, true]) {
    for (final bottom in [false, true]) {
      for (final returnBeforeRelease in [false, true]) {
        testWidgets(
          returnBeforeRelease
              ? 'חזרה 1px אחרי גרירה מעבר לקצה זזה מיד מהקצה: '
                    'reverse=$reverse bottom=$bottom'
              : 'גרירה מעבר לקצה אחרי הגדלת טווח מגיעה לקצה התוכן: '
                    'reverse=$reverse bottom=$bottom',
          (tester) async {
            final fixture = await _pumpList(
              tester,
              heights: List.filled(1000, 100.0),
              reverse: reverse,
            );
            final position = fixture.pixels.position;
            fixture.pixels.jumpTo(position.maxScrollExtent / 2);
            await tester.pumpAndSettle();
            final gesture = await tester.startGesture(
              tester.getRect(_thumb).center,
              kind: PointerDeviceKind.mouse,
            );
            await gesture.moveBy(const Offset(0, 40));
            await tester.pump(const Duration(milliseconds: 16));
            final beforeUpdate = position.pixels;
            final update = fixture.item.listController!.updateEstimatedExtents({
              for (var index = 600; index < 1000; index++) index: 200,
            });
            await tester.pump(const Duration(milliseconds: 16));
            await update;
            expect(position.pixels, closeTo(beforeUpdate, 0.01));

            double pixelsPerDragPixel() => _dragRatio(tester, position);
            final toward = bottom ? 1.0 : -1.0;
            final toMax = bottom != reverse;
            double edge() =>
                toMax ? position.maxScrollExtent : position.minScrollExtent;
            // הסמן ממשיך מעבר לקצה המסילה עד שהתוכן מגיע לקצה, ועוד קצת.
            await gesture.moveBy(
              Offset(
                0,
                toward *
                    ((edge() - position.pixels).abs() / pixelsPerDragPixel() +
                        100),
              ),
            );
            await tester.pump(const Duration(milliseconds: 16));
            await gesture.moveBy(Offset(0, toward * 100));
            await tester.pump(const Duration(milliseconds: 16));
            expect(position.pixels, closeTo(edge(), 0.01));
            _expectPhysicalThumb(tester, fixture);
            var target = edge();
            final ratio = pixelsPerDragPixel();
            if (returnBeforeRelease) {
              // העודף שמעבר לקצה אינו נצבר כחוב: חזרה של פיקסל זזה מיד.
              await gesture.moveBy(Offset(0, -toward));
              target += toMax ? -ratio : ratio;
              expect(position.pixels, closeTo(target, 0.01));
            }
            await gesture.up();
            expect(position.pixels, closeTo(target, 0.01));
            await tester.pumpAndSettle();
            // תיקון אומדן ליד הסוף מזיז את pixels ואת הקצה יחד; המרחק נשמר.
            expect(
              (edge() - position.pixels).abs(),
              closeTo(returnBeforeRelease ? ratio : 0, 0.01),
            );
            _expectPhysicalThumb(tester, fixture);
          },
        );
      }
    }
  }

  testWidgets('הודעות מטריקות זהות אינן מתזמנות בנייה נוספת', (tester) async {
    final fixture = await _pumpList(tester);
    final context = tester.element(find.byType(ScrollablePositionedList));
    ScrollMetricsNotification(
      metrics: fixture.pixels.position.copyWith(),
      context: context,
    ).dispatch(context);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('הפס אינו מפעיל חישוב מיקומי פריטים בכל פריים', (tester) async {
    final fixture = await _pumpList(tester);
    fixture.pixels.jumpTo(1250);
    await tester.pumpAndSettle();
    expect(fixture.item.listController!.itemPositions.value, isEmpty);
    _expectPhysicalThumb(tester, fixture);
  });

  testWidgets('קפיצת אינדקס שקטה מעדכנת את הפס בלי positions listener', (
    tester,
  ) async {
    final fixture = await _pumpList(tester);
    final jumped = fixture.item.jumpToAsync(index: 50, offset: -23);
    await tester.pump();
    await jumped;
    await tester.pumpAndSettle();
    expect(fixture.pixels.offset, closeTo(5023, 0.01));
    expect(fixture.item.listController!.itemPositions.value, isEmpty);
    _expectPhysicalThumb(tester, fixture);
  });

  testWidgets('קפיצה שקטה בפריים שאחרי גלילה מעדכנת את האגודל', (
    tester,
  ) async {
    final fixture = await _pumpList(tester);
    fixture.pixels.jumpTo(1000);
    await tester.pump();

    fixture.item.jumpTo(index: 80);
    await tester.pumpAndSettle();

    expect(fixture.pixels.offset, closeTo(8000, 0.01));
    _expectPhysicalThumb(tester, fixture);
  });

  testWidgets('קפיצה שקטה בתוך הריפוד המוביל מעדכנת את האגודל', (
    tester,
  ) async {
    final fixture = await _pumpList(
      tester,
      padding: const EdgeInsets.only(top: 100),
    );
    fixture.item.jumpTo(
      index: 0,
      offset: 50,
      targetRectResolver: (_, _) => null,
    );
    await tester.pumpAndSettle();

    expect(fixture.pixels.offset, closeTo(50, 0.01));
    _expectPhysicalThumb(tester, fixture);
  });

  testWidgets('התארכות השורה האחרונה משחררת את האגודל מהקצה הקודם', (
    tester,
  ) async {
    final lastHeight = ValueNotifier(100.0);
    addTearDown(lastHeight.dispose);
    final fixture = await _pumpList(
      tester,
      itemBuilder: (_, index) => index == 99
          ? ValueListenableBuilder<double>(
              valueListenable: lastHeight,
              builder: (_, height, _) => SizedBox(height: height),
            )
          : const SizedBox(height: 100),
    );
    final oldEnd = fixture.pixels.position.maxScrollExtent;
    fixture.pixels.jumpTo(oldEnd);
    await tester.pumpAndSettle();
    final anchor = fixture.item.anchor;

    lastHeight.value = 600;
    await tester.pumpAndSettle();
    final before = tester.getRect(_thumb).top;
    expect(fixture.item.anchor, anchor);
    expect(fixture.pixels.offset, oldEnd);
    expect(fixture.pixels.position.maxScrollExtent, oldEnd + 500);

    fixture.pixels.jumpTo(oldEnd + 100);
    await tester.pumpAndSettle();
    expect(tester.getRect(_thumb).top, greaterThan(before + 0.01));
    _expectPhysicalThumb(tester, fixture);
  });

  testWidgets('החלפת בקר וסילוק הרכיב באמצע גרירה אינם משאירים callbacks', (
    tester,
  ) async {
    final first = await _pumpList(tester);
    final gesture = await tester.startGesture(tester.getRect(_thumb).center);
    await gesture.moveBy(const Offset(0, 40));
    await gesture.moveBy(const Offset(0, 20));
    final second = await _pumpList(tester, heights: List.filled(40, 300));
    expect(first.pixels.hasClients, isFalse);
    expect(second.pixels.offset, 0);
    _expectPhysicalThumb(tester, second);
    await gesture.up();
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
  });

  testWidgets('הודעות גלילה פנימיות אינן משנות את האגודל החיצוני', (
    tester,
  ) async {
    final nested = ScrollController();
    addTearDown(nested.dispose);
    final fixture = await _pumpList(
      tester,
      heights: [300, 1700],
      itemBuilder: (_, index) => index == 0
          ? SizedBox(
              height: 300,
              child: ListView.builder(
                controller: nested,
                itemCount: 100,
                itemBuilder: (_, index) => const SizedBox(height: 100),
              ),
            )
          : const SizedBox(height: 1700),
    );
    final before = tester.getRect(_thumb);
    nested.jumpTo(1000);
    await tester.pumpAndSettle();
    expect(fixture.pixels.offset, 0);
    expect(tester.getRect(_thumb), before);
    _expectPhysicalThumb(tester, fixture);
  });

  for (final estimate in [null, 40.0]) {
    testWidgets(
      'האגודל נשאר במקומו כשרק הגבהים מתעדכנים והעוגן קבוע (#8037) '
      'estimate=$estimate',
      (tester) async {
        final fixture = await _pumpSettlingBook(tester, estimate: estimate);
        final anchor = fixture.item.listController!.anchor!;
        expect(anchor.index, 2000);
        final first = tester.getRect(_thumb);
        for (var frame = 0; frame < 120; frame++) {
          if (frame % 20 == 10) fixture.stage.value++;
          await tester.pump(const Duration(milliseconds: 16));
          final now = fixture.item.listController!.anchor!;
          expect(now.index, anchor.index);
          expect(now.offsetInItem, closeTo(anchor.offsetInItem, 0.01));
          expect(
            tester.getRect(_thumb).top,
            closeTo(first.top, 0.01),
            reason: 'frame $frame',
          );
        }
      },
    );
  }

  /// פותח את הספר ומחכה שכל הגבהים יתעדכנו, כך שהאגודל כבר אינו פיזי.
  Future<_SettlingBook> settledBook(WidgetTester tester) async {
    final book = await _pumpSettlingBook(tester);
    for (var frame = 0; frame < 120; frame++) {
      if (frame % 20 == 10) book.stage.value++;
      await tester.pump(const Duration(milliseconds: 16));
    }
    final position = book.pixels.position;
    final track = tester.getRect(_track);
    final thumb = tester.getRect(_thumb);
    final range = position.maxScrollExtent - position.minScrollExtent;
    final physical =
        (track.height - thumb.height) *
        (position.pixels - position.minScrollExtent) /
        range;
    expect((thumb.top - track.top - physical).abs(), greaterThan(1));
    return book;
  }

  testWidgets('גלילה ועדכון אומדן באותה פריסה אינם מחזירים את האגודל לאחור', (
    tester,
  ) async {
    final fixture = await _pumpList(tester);
    final position = fixture.pixels.position;
    fixture.pixels.jumpTo(5000);
    await tester.pumpAndSettle();
    final top = tester.getRect(_thumb).top;
    final range = position.maxScrollExtent - position.minScrollExtent;

    // גלילה של 10 פיקסלים למטה, ובאותה פריסה אומדן חדש לשורה שבהמשך.
    fixture.pixels.jumpTo(5010);
    final update = fixture.item.updateEstimatedExtents({90: 1100});
    await tester.pump();
    await update;
    await tester.pump();

    expect(position.pixels, closeTo(5010, 0.01));
    expect(
      position.maxScrollExtent - position.minScrollExtent,
      closeTo(range + 1000, 0.01),
    );
    expect(tester.getRect(_thumb).top, greaterThanOrEqualTo(top));
  });

  testWidgets('קפיצה שקטה אחרי גלילה ולפני הפריים הבא מביאה את האגודל ליעד', (
    tester,
  ) async {
    final fixture = await _pumpList(tester);
    final position = fixture.pixels.position;
    fixture.pixels.jumpTo(5000);
    await tester.pumpAndSettle();
    // אומדן חדש לשורה שבהמשך בלי תנועה: האגודל נשאר במקומו ואינו פיזי עוד.
    final top = tester.getRect(_thumb).top;
    final update = fixture.item.updateEstimatedExtents({90: 2000});
    await tester.pumpAndSettle();
    await update;
    expect(tester.getRect(_thumb).top, closeTo(top, 0.01));

    fixture.pixels.jumpTo(5010);
    fixture.item.jumpTo(index: 30);
    await tester.pumpAndSettle();

    expect(position.pixels, closeTo(3000, 0.01));
    _expectPhysicalThumb(tester, fixture);
  });

  testWidgets('קפיצה למקום הנוכחי ואחריה שינוי אומדן אינם מזיזים את האגודל', (
    tester,
  ) async {
    final fixture = await _pumpList(tester);
    fixture.pixels.jumpTo(5000);
    await tester.pumpAndSettle();
    final top = tester.getRect(_thumb).top;
    var update = fixture.item.updateEstimatedExtents({90: 2000});
    await tester.pumpAndSettle();
    await update;

    // כמו היישור החוזר אחרי הפתיחה: קפיצה שאינה מזיזה את התוכן.
    fixture.item.restoreAnchor(fixture.item.anchor!);
    await tester.pumpAndSettle();
    update = fixture.item.updateEstimatedExtents({95: 3000});
    await tester.pumpAndSettle();
    await update;

    expect(fixture.pixels.offset, closeTo(5000, 0.01));
    expect(tester.getRect(_thumb).top, closeTo(top, 0.01));
  });

  testWidgets('גלילה רגילה אינה קוראת את מידות השורות מחוץ לפריסה', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final item = ItemScrollController();
    final pixels = ScrollController(keepScrollOffset: false);
    addTearDown(pixels.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScrollablePositionedListScrollbar(
            scrollController: item,
            itemCount: 1000,
            child: ScrollablePositionedList.builder(
              itemScrollController: item,
              scrollController: pixels,
              itemCount: 1000,
              // הרשימה מחזיקה ישירות את השורות, כך שכל קריאת מידות נספרת.
              addAutomaticKeepAlives: false,
              addRepaintBoundaries: false,
              addSemanticIndexes: false,
              itemBuilder: (_, _) => const _CountingRow(),
            ),
          ),
        ),
      ),
    );
    pixels.jumpTo(50000);
    await tester.pumpAndSettle();
    for (var step = 0; step < 3; step++) {
      pixels.jumpTo(pixels.offset + 1);
      await tester.pump();
    }

    _RenderCountingRow.reads = 0;
    for (var step = 0; step < 20; step++) {
      pixels.jumpTo(pixels.offset + 1);
      await tester.pump();
    }

    expect(_RenderCountingRow.reads, 0);
  });

  for (final down in [true, false]) {
    testWidgets('גלגלת אחרי הפתיחה מזיזה את האגודל בלי קפיצה: down=$down', (
      tester,
    ) async {
      final book = await settledBook(tester);
      final pixels = book.pixels.offset;
      var top = tester.getRect(_thumb).top;
      for (var tick = 0; tick < 5; tick++) {
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: const Offset(400, 300),
            scrollDelta: Offset(0, down ? 120 : -120),
          ),
        );
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 16));
        final now = tester.getRect(_thumb).top;
        // תת-פיקסל לאחור מותר: מדידת השורות החדשות שנכנסו לתצוגה.
        if (down) {
          expect(now, inInclusiveRange(top - 0.5, top + 1));
        } else {
          expect(now, inInclusiveRange(top - 1, top + 0.5));
        }
        top = now;
      }
      expect(book.pixels.offset, down ? greaterThan(pixels) : lessThan(pixels));
    });
  }

  for (final end in [true, false]) {
    testWidgets('Home/End אחרי הפתיחה מגיעים לקצה המדויק: end=$end', (
      tester,
    ) async {
      final book = await settledBook(tester);
      final position = book.pixels.position;
      book.pixels.jumpTo(
        end ? position.maxScrollExtent : position.minScrollExtent,
      );
      await tester.pumpAndSettle();
      final track = tester.getRect(_track);
      final thumb = tester.getRect(_thumb);
      if (end) {
        expect(thumb.bottom, closeTo(track.bottom, 0.01));
      } else {
        expect(thumb.top, closeTo(track.top, 0.01));
      }
      _expectPhysicalPosition(tester, position);
    });
  }

  testWidgets('לחיצה על המסילה אחרי הפתיחה מציבה את האגודל בנקודת הלחיצה', (
    tester,
  ) async {
    final book = await settledBook(tester);
    final track = tester.getRect(_track);
    final target = _targetAtTrack(tester, book.pixels.position, 0.8);
    await tester.tapAt(Offset(track.center.dx, track.top + track.height * 0.8));
    await tester.pump();
    await tester.pump();
    final top = tester.getRect(_thumb).top;
    expect(
      tester.getRect(_thumb).center.dy,
      closeTo(track.top + track.height * 0.8, 3),
    );
    // השורות ביעד ממשיכות להימדד, והאגודל נשאר במקום שבו לחצו.
    await tester.pumpAndSettle();
    expect(tester.getRect(_thumb).top, closeTo(top, 0.01));
    expect(book.pixels.position.pixels, isNot(closeTo(target, 0.01)));
  });

  testWidgets('גרירה אחרי הפתיחה זזה עם הסמן בלי קפיצה ומגיעה לסוף', (
    tester,
  ) async {
    final book = await settledBook(tester);
    final position = book.pixels.position;
    final gesture = await tester.startGesture(
      tester.getRect(_thumb).center,
      kind: PointerDeviceKind.mouse,
    );
    var top = tester.getRect(_thumb).top;
    var pixels = position.pixels;
    for (var i = 0; i < 5; i++) {
      await gesture.moveBy(const Offset(0, 10));
      await tester.pump(const Duration(milliseconds: 16));
      final now = tester.getRect(_thumb).top;
      expect(position.pixels, greaterThan(pixels));
      final track = tester.getRect(_track);
      final physicalStep =
          (position.pixels - pixels) /
          (position.maxScrollExtent - position.minScrollExtent) *
          (track.height - tester.getRect(_thumb).height);
      expect(now, inInclusiveRange(top, top + physicalStep * 1.1 + 0.5));
      top = now;
      pixels = position.pixels;
    }
    // הגרירה נשארת יחסית (#5594), ולכן עד הסוף יש הרבה תנועות.
    final track = tester.getRect(_track);
    for (
      var i = 0;
      i < 2000 && position.pixels < position.maxScrollExtent;
      i++
    ) {
      await gesture.moveBy(const Offset(0, 4));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(position.pixels, closeTo(position.maxScrollExtent, 0.01));
    expect(tester.getRect(_thumb).bottom, closeTo(track.bottom, 0.01));
    await gesture.up();
    await tester.pumpAndSettle();
    _expectPhysicalPosition(tester, position);
  });

  for (final (from, to) in [(400, 130), (130, 400)]) {
    testWidgets(
      'רשימה שמספר הפריטים בה השתנה בלי גלילה מציגה את היחס הפיזי: '
      '$from→$to',
      (tester) async {
        tester.view.physicalSize = const Size(800, 600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final item = ItemScrollController();
        final pixels = ScrollController(keepScrollOffset: false);
        addTearDown(pixels.dispose);
        final count = ValueNotifier(from);
        addTearDown(count.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ValueListenableBuilder<int>(
                valueListenable: count,
                builder: (_, length, _) => ScrollablePositionedListScrollbar(
                  scrollController: item,
                  itemCount: length,
                  child: ScrollablePositionedList.builder(
                    itemScrollController: item,
                    scrollController: pixels,
                    itemCount: length,
                    estimateExtent: (_, _) => 50,
                    itemBuilder: (_, index) =>
                        SizedBox(height: 50, child: Text('$index')),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        item.jumpTo(index: 100);
        await tester.pumpAndSettle();
        final before = tester.getRect(_thumb).top;
        // סינון או טעינת פריטים, והתצוגה נשארת על אותו פריט.
        count.value = to;
        await tester.pumpAndSettle();
        expect(tester.getRect(_thumb).top, isNot(closeTo(before, 1)));
        _expectPhysicalPosition(tester, pixels.position);
      },
    );
  }

  for (final below in [true, false]) {
    testWidgets(
      'לחיצה ליד אגודל רחוק מהיחס הפיזי מתקדמת לכיוון הלחיצה: below=$below',
      (tester) async {
        tester.view.physicalSize = const Size(800, 600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final item = ItemScrollController();
        final pixels = ScrollController(keepScrollOffset: false);
        addTearDown(pixels.dispose);
        final measured = ValueNotifier(false);
        addTearDown(measured.dispose);
        const start = 2000;
        // השורות שמעל העוגן (או מתחתיו) גבוהות פי 10 מההערכה, כמו בטור,
        // שבו האגודל נשאר 114 פיקסלים מעל היחס הפיזי.
        bool tall(int index) => below
            ? index < start && index > start - 300
            : index > start + 30 && index < start + 300;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ValueListenableBuilder<bool>(
                valueListenable: measured,
                builder: (_, isMeasured, _) =>
                    ScrollablePositionedListScrollbar(
                      scrollController: item,
                      itemCount: 4000,
                      child: ScrollablePositionedList.builder(
                        itemScrollController: item,
                        scrollController: pixels,
                        itemCount: 4000,
                        initialScrollIndex: start,
                        cacheExtentScreens: 20,
                        estimateExtent: (_, _) => 24,
                        itemBuilder: (_, index) => SizedBox(
                          height: isMeasured && tall(index) ? 240 : 24,
                          child: Text('$index'),
                        ),
                      ),
                    ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        measured.value = true;
        await tester.pumpAndSettle();
        final position = pixels.position;
        final track = tester.getRect(_track);
        final thumb = tester.getRect(_thumb);
        final physical =
            (track.height - thumb.height) *
            (position.pixels - position.minScrollExtent) /
            (position.maxScrollExtent - position.minScrollExtent);
        // ההפרש גדול מחצי האגודל ועוד המרחק של הלחיצה ממנו.
        expect(
          (thumb.top - track.top - physical).abs(),
          greaterThan(thumb.height / 2 + 4),
        );
        final before = position.pixels;
        final dy = below ? thumb.bottom + 4 : thumb.top - 4;
        await tester.tapAt(Offset(track.center.dx, dy));
        await tester.pumpAndSettle();
        expect(
          position.pixels,
          below ? greaterThan(before) : lessThan(before),
        );
        expect(
          tester.getRect(_thumb).center.dy,
          closeTo(dy, 1),
        );
      },
    );
  }

  testWidgets('שינוי גודל החלון אחרי הפתיחה מחזיר את האגודל לפיקסלים', (
    tester,
  ) async {
    final book = await settledBook(tester);
    tester.view.physicalSize = const Size(800, 500);
    await tester.pumpAndSettle();
    _expectPhysicalPosition(tester, book.pixels.position);
  });

  testWidgets(
    'האגודל שומר את הקצה העליון כשרק אורכו משתנה בגלל מדידה (#8037)',
    (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final item = ItemScrollController();
      final grown = ValueNotifier(false);
      addTearDown(grown.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ScrollablePositionedListScrollbar(
              scrollController: item,
              itemCount: 60,
              child: ScrollablePositionedList.builder(
                itemScrollController: item,
                itemCount: 60,
                initialScrollIndex: 30,
                estimateExtent: (_, _) => 24,
                itemBuilder: (_, index) => ValueListenableBuilder<bool>(
                  valueListenable: grown,
                  builder: (_, isGrown, _) => SizedBox(
                    height: isGrown && index > 40 ? 72 : 24,
                    child: Text('$index'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final before = tester.getRect(_thumb);
      final anchor = item.anchor!;

      // שורות מתחת לעוגן מתארכות: הטווח גדל והאגודל מתקצר, והטקסט לא זז.
      grown.value = true;
      await tester.pumpAndSettle();

      expect(item.anchor!.index, anchor.index);
      expect(item.anchor!.offsetInItem, closeTo(anchor.offsetInItem, 0.01));
      final after = tester.getRect(_thumb);
      expect(after.height, lessThan(before.height - 1));
      expect(after.top, closeTo(before.top, 0.01));
    },
  );

  testWidgets('החלפת רשימה תחת אותו בקר ואותו עוגן מציגה את היחס הפיזי', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final item = ItemScrollController();
    final list = ValueNotifier(0);
    addTearDown(list.dispose);
    final grown = ValueNotifier(false);
    addTearDown(grown.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<int>(
            valueListenable: list,
            builder: (_, which, _) => ScrollablePositionedListScrollbar(
              scrollController: item,
              itemCount: 400,
              // כמו חלונית מפרשי PDF שמחליפה את המפתח בהחלפת מפרש.
              child: ScrollablePositionedList.builder(
                key: ValueKey(which),
                itemScrollController: item,
                itemCount: 400,
                initialScrollIndex: 200,
                estimateExtent: (index, _) =>
                    which == 1 && index < 100 ? 48 : 24,
                itemBuilder: (_, index) => ValueListenableBuilder<bool>(
                  valueListenable: grown,
                  builder: (_, isGrown, _) => SizedBox(
                    height: which == 0
                        ? (isGrown && (index - 200).abs() < 20 ? 120 : 24)
                        : (index < 100 ? 48 : 24),
                    child: Text('$index'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    grown.value = true;
    await tester.pumpAndSettle();
    expect(item.anchor!.index, 200);

    list.value = 1;
    await tester.pumpAndSettle();

    expect(item.anchor!.index, 200);
    _expectPhysicalPosition(tester, item.scrollController!.position);
  });

  testWidgets(
    'לחיצה על המסילה עם מדידה מעל העוגן באותו פריים: האגודל נשאר בנקודת '
    'הלחיצה',
    (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final item = ItemScrollController();
      final pixels = ScrollController(keepScrollOffset: false);
      addTearDown(pixels.dispose);
      final grown = ValueNotifier(false);
      addTearDown(grown.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ScrollablePositionedListScrollbar(
              scrollController: item,
              itemCount: 4000,
              child: ScrollablePositionedList.builder(
                itemScrollController: item,
                scrollController: pixels,
                itemCount: 4000,
                initialScrollIndex: 1000,
                estimateExtent: (_, _) => 24,
                // כל השורות גבוהות מההערכה, ולכן הפריסה ביעד מודדת את
                // השורות שמעל העוגן ומתקנת את הפיקסלים.
                itemBuilder: (_, index) => ValueListenableBuilder<bool>(
                  valueListenable: grown,
                  builder: (_, isGrown, _) => SizedBox(
                    height: isGrown && (index - 1000).abs() < 10 ? 200 : 64,
                    child: Text('$index'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // השורות סביב העוגן נמדדות מחדש, והאגודל כבר אינו ביחס הפיזי.
      grown.value = true;
      await tester.pumpAndSettle();
      final track = tester.getRect(_track);
      final thumb = tester.getRect(_thumb);
      final position = pixels.position;
      final physical =
          (track.height - thumb.height) *
          (position.pixels - position.minScrollExtent) /
          (position.maxScrollExtent - position.minScrollExtent);
      expect((thumb.top - track.top - physical).abs(), greaterThan(1));
      final dy = track.top + track.height * 0.6;
      final target = _targetAtTrack(tester, pixels.position, 0.6);

      await tester.tapAt(Offset(track.center.dx, dy));
      await tester.pumpAndSettle();

      // היעד תוקן, והשורה שבראש התצוגה נשארה זו שהלחיצה בחרה.
      expect(pixels.position.pixels, greaterThan(target + 100));
      expect(tester.getRect(_thumb).center.dy, closeTo(dy, 1));
    },
  );

  Future<(_ListFixture, ValueNotifier<bool>)> shrinkingAroundAnchor(
    WidgetTester tester,
  ) async {
    final shrunk = ValueNotifier(false);
    addTearDown(shrunk.dispose);
    final fixture = await _pumpList(
      tester,
      itemBuilder: (_, index) => ValueListenableBuilder<bool>(
        valueListenable: shrunk,
        builder: (_, shrunk, _) => SizedBox(
          height: !shrunk || index == 50
              ? 100
              : index < 50
              ? 8
              : 12,
        ),
      ),
    );
    fixture.pixels.jumpTo(5000);
    await tester.pumpAndSettle();
    return (fixture, shrunk);
  }

  testWidgets(
    'אגודל שהתארך עד תחתית המסילה אינו עולה בגלילה כלפי מטה (סקירת #8247)',
    (tester) async {
      final (fixture, shrunk) = await shrinkingAroundAnchor(tester);
      final anchor = fixture.item.anchor;

      shrunk.value = true;
      await tester.pumpAndSettle();
      // השורות שמעל ומתחת לשורה 50 התקצרו והעוגן נשאר: האגודל התארך, וקצהו
      // העליון נשאר במקומו עד שהאגודל הגיע לתחתית המסילה.
      expect(fixture.item.anchor?.index, anchor?.index);
      final track = tester.getRect(_track);
      var thumb = tester.getRect(_thumb);
      expect(thumb.bottom, closeTo(track.bottom, 0.01));
      final position = fixture.pixels.position;
      expect(position.pixels, lessThan(position.maxScrollExtent - 50));

      for (var step = 0; step < 5; step++) {
        final top = thumb.top;
        fixture.pixels.jumpTo(fixture.pixels.offset + 10);
        await tester.pumpAndSettle();
        thumb = tester.getRect(_thumb);
        expect(thumb.top, greaterThanOrEqualTo(top - 0.01), reason: '$step');
      }

      // כלפי מעלה האגודל יורד רק לכיוון ההתחלה, ומגיע אליה עם התוכן.
      var top = thumb.top;
      while (fixture.pixels.offset > 0) {
        fixture.pixels.jumpTo(math.max(0, fixture.pixels.offset - 40));
        await tester.pumpAndSettle();
        final now = tester.getRect(_thumb).top;
        expect(now, lessThanOrEqualTo(top + 0.01));
        top = now;
      }
      _expectPhysicalThumb(tester, fixture);
    },
  );

  testWidgets(
    'גלילה בתוכן מדוד אינה יוצרת אובייקטי רינדור זמניים (סקירת #8247)',
    (tester) async {
      final (fixture, shrunk) = await shrinkingAroundAnchor(tester);
      shrunk.value = true;
      await tester.pumpAndSettle();
      fixture.pixels.jumpTo(fixture.pixels.offset - 60);
      await tester.pumpAndSettle();
      var created = 0;
      void count(ObjectEvent event) {
        if (event is ObjectCreated && event.object is RenderObject) created++;
      }

      FlutterMemoryAllocations.instance.addListener(count);
      addTearDown(
        () => FlutterMemoryAllocations.instance.removeListener(count),
      );
      final top = tester.getRect(_thumb).top;
      for (var step = 0; step < 20; step++) {
        fixture.pixels.jumpTo(fixture.pixels.offset + 1);
        await tester.pump();
      }
      FlutterMemoryAllocations.instance.removeListener(count);

      expect(tester.getRect(_thumb).top, greaterThan(top));
      expect(created, 0);
    },
  );
}

/// כמה פיקסלי תוכן מזיז פיקסל של גרירה: היחס המלא, עד רבע מסך (#5594).
double _dragRatio(WidgetTester tester, ScrollPosition position) => math.min(
  (position.maxScrollExtent - position.minScrollExtent) /
      (tester.getRect(_track).height - tester.getRect(_thumb).height),
  position.viewportDimension / 4,
);

/// ספר של 4112 שורות (כמו יבמות) שנפתח בשורה 2000. בכל שלב גובהן של עוד
/// שורות סביב העוגן משתנה, כמו כשקישורים או תוכן מגיעים אחרי הפתיחה.
class _SettlingBook {
  final item = ItemScrollController();
  final pixels = ScrollController(keepScrollOffset: false);
  final stage = ValueNotifier(0);
  static const int length = 4112;
  static const int start = 2000;

  double heightOf(int index) =>
      stage.value > 0 && (index - start).abs() < 30 * stage.value
      ? 20.0 + ((index * 7919) % 23) * 17.0
      : 24;
}

Future<_SettlingBook> _pumpSettlingBook(
  WidgetTester tester, {
  double? estimate,
}) async {
  tester.view.physicalSize = const Size(800, 600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final book = _SettlingBook();
  addTearDown(book.pixels.dispose);
  addTearDown(book.stage.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ScrollablePositionedListScrollbar(
          scrollController: book.item,
          itemCount: _SettlingBook.length,
          child: ScrollablePositionedList.builder(
            itemScrollController: book.item,
            scrollController: book.pixels,
            itemCount: _SettlingBook.length,
            initialScrollIndex: _SettlingBook.start,
            estimateExtent: estimate == null ? null : (_, _) => estimate,
            itemBuilder: (_, index) => ValueListenableBuilder<int>(
              valueListenable: book.stage,
              builder: (_, _, _) =>
                  SizedBox(height: book.heightOf(index), child: Text('$index')),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return book;
}

/// שורה בגובה 100 שסופרת קריאות של מידותיה מחוץ לבנייה, לפריסה ולציור.
class _CountingRow extends LeafRenderObjectWidget {
  const _CountingRow();

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderCountingRow();
}

class _RenderCountingRow extends RenderBox {
  static int reads = 0;

  @override
  Size get size {
    if (SchedulerBinding.instance.schedulerPhase !=
        SchedulerPhase.persistentCallbacks) {
      reads++;
    }
    return super.size;
  }

  @override
  void performLayout() {
    size = constraints.constrain(Size(constraints.maxWidth, 100));
  }
}
