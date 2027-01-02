import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/misc/escape_layers.dart';
import 'package:otzaria/widgets/misc/progressive_scrolling.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

import '../helpers/key_chords.dart';

/// מקליט קריאות גלילה במקום להזיז רשימה אמיתית.
class _RecordingItemScrollController extends ItemScrollController {
  final _native = _RecordingScrollController();

  List<double> get offsets => _native.recordingPosition.offsets;
  List<double> get directOffsets => _native.recordingPosition.directOffsets;

  // מדמה רשימה מחוברת כדי ש-ProgressiveScroll יסכים לגלול.
  @override
  bool get isAttached => true;

  @override
  ScrollController get scrollController => _native;
}

class _RecordingScrollController extends ScrollController {
  final recordingPosition = _RecordingPosition();

  @override
  ScrollPosition get position => recordingPosition;

  @override
  Iterable<ScrollPosition> get positions => [recordingPosition];
}

class _RecordingPosition extends ChangeNotifier implements ScrollPosition {
  final List<double> offsets = [];
  final List<double> directOffsets = [];

  @override
  double pixels = 100000;

  @override
  double get minScrollExtent => 0;

  @override
  double get maxScrollExtent => 1000000;

  @override
  double get viewportDimension => 600;

  @override
  bool get hasContentDimensions => true;

  @override
  bool get hasPixels => true;

  // AppMotion.scrollPosition קורא את העדפת "הפחתת אנימציות" מההקשר של הגלילה.
  @override
  ScrollContext get context => _NoMediaScrollContext();

  @override
  void jumpTo(double value) {
    if (pixels == value) return;
    final offset = value - pixels;
    offsets.add(offset);
    directOffsets.add(offset);
    pixels = value;
  }

  @override
  Future<void> animateTo(
    double value, {
    required Duration duration,
    required Curve curve,
  }) async {
    offsets.add(value - pixels);
    pixels = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// הקשר גלילה בלי MediaQuery מעליו: אין בקשה להפחית אנימציות.
class _NoMediaScrollContext implements ScrollContext {
  @override
  BuildContext get storageContext => _NoAncestorsContext();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoAncestorsContext implements BuildContext {
  @override
  InheritedElement?
  getElementForInheritedWidgetOfExactType<T extends InheritedWidget>() => null;

  @override
  T? dependOnInheritedWidgetOfExactType<T extends InheritedWidget>({
    Object? aspect,
  }) => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _RecordingItemScrollController offsetController;
  late FocusNode focusNode;

  Future<void> pumpProgressiveScroll(
    WidgetTester tester, {
    FocusOnKeyEventCallback? onKeyEvent,
    FocusOnKeyEventCallback? onOuterKeyEvent,
    VoidCallback? onNavigationStart,
    Widget child = const SizedBox.expand(),
  }) async {
    offsetController = _RecordingItemScrollController();
    focusNode = FocusNode();
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Focus(
          onKeyEvent: onOuterKeyEvent,
          child: ProgressiveScroll(
            onKeyEvent: onKeyEvent,
            scrollController: offsetController,
            focusNode: focusNode,
            onNavigationStart: onNavigationStart,
            child: child,
          ),
        ),
      ),
    );
    focusNode.requestFocus();
    await tester.pump();
  }

  for (final frameMs in [8, 16, 32]) {
    for (final curve in [0.0, 2.0, 10.0]) {
      testWidgets('מרחק גלילה לפי זמן: frame=$frameMs, curve=$curve', (
        tester,
      ) async {
        final item = ItemScrollController();
        final focus = FocusNode();
        addTearDown(focus.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: ProgressiveScroll(
              focusNode: focus,
              scrollController: item,
              maxSpeed: 1000,
              accelerationFactor: 500,
              curve: curve,
              child: ScrollablePositionedList.builder(
                itemScrollController: item,
                itemCount: 10000,
                estimateExtent: (_, width) => 100,
                itemBuilder: (_, index) => SizedBox(
                  height: 100,
                  child: Text('שורה $index'),
                ),
              ),
            ),
          ),
        );
        focus.requestFocus();
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
        // הפריים הראשון מתחיל את הצעד, והגלילה הרציפה מתחילה כשהוא מסתיים.
        await tester.pump(Duration(milliseconds: frameMs));
        var elapsed = 0;
        while (elapsed < 150 + 160) {
          await tester.pump(Duration(milliseconds: frameMs));
          elapsed += frameMs;
        }
        final held = (elapsed - 150) / 1000;
        final cappedAt = curve == 0 ? double.infinity : math.log(2) / curve;
        final double expected;
        if (curve == 0) {
          expected = 500 * held;
        } else if (cappedAt >= held) {
          expected = 500 * (math.exp(curve * held) - 1) / curve;
        } else {
          expected = 500 / curve + 1000 * (held - cappedAt);
        }
        expect(item.scrollController!.offset, closeTo(expected + 100, 0.01));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(item.scrollController!.offset, closeTo(expected + 100, 0.01));
      });
    }
  }

  testWidgets('שתי הקשות קצרות בתוך הצעד הראשון מצטברות לשני צעדים', (
    tester,
  ) async {
    final item = ItemScrollController();
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ProgressiveScroll(
          focusNode: focus,
          scrollController: item,
          child: ScrollablePositionedList.builder(
            itemScrollController: item,
            itemCount: 10000,
            estimateExtent: (_, width) => 100,
            itemBuilder: (_, index) =>
                SizedBox(height: 100, child: Text('שורה $index')),
          ),
        ),
      ),
    );
    focus.requestFocus();
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    final midway = item.scrollController!.offset;
    expect(midway, greaterThan(0));
    expect(midway, lessThan(100));

    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(item.scrollController!.offset, closeTo(200, 0.01));
  });

  testWidgets('רק הצעד של הלחיצה מונפש; פריימי ההחזקה נעים ישירות', (
    tester,
  ) async {
    await pumpProgressiveScroll(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    expect(offsetController.offsets, [100]);
    expect(offsetController.directOffsets, isEmpty);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(offsetController.directOffsets, isNotEmpty);
    expect(offsetController.offsets.skip(1), offsetController.directOffsets);
    final count = offsetController.offsets.length;
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    expect(offsetController.offsets.length, count);
  });

  testWidgets('AltGr (Alt ימני בפריסה עברית ב-Linux) עם חץ אינו גולל', (
    tester,
  ) async {
    await pumpProgressiveScroll(tester);
    holdAltGraph(true);
    for (final key in [
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.pageDown,
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }
    holdAltGraph(false);
    expect(offsetController.offsets, isEmpty);
    expect(offsetController.directOffsets, isEmpty);
  });

  testWidgets('PageDown מתחיל רצף חדש אחרי עריכה בתוך אותו קורא', (
    tester,
  ) async {
    final fieldFocus = FocusNode();
    addTearDown(fieldFocus.dispose);
    var navigations = 0;
    await pumpProgressiveScroll(
      tester,
      onNavigationStart: () => navigations++,
      child: Material(child: TextField(focusNode: fieldFocus)),
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.pageDown);
    expect(navigations, 1);
    fieldFocus.requestFocus();
    await tester.pump();
    expect(focusNode.hasFocus, isTrue);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.pageDown);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.pageDown);
    expect(navigations, 1);
    focusNode.requestFocus();
    await tester.pump();
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.pageDown);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.pageDown);
    expect(navigations, 2);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.pageDown);
  });

  testWidgets('PageDown מתחיל רצף חדש אחרי השהיית האפליקציה', (tester) async {
    var navigations = 0;
    await pumpProgressiveScroll(tester, onNavigationStart: () => navigations++);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.pageDown);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.pageDown);
    expect(navigations, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.pageDown);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.pageDown);
    expect(navigations, 2);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.pageDown);
  });

  testWidgets('PageUp ו־PageDown זוכרים פעם למקש עד שחרורו', (tester) async {
    var navigations = 0;
    await pumpProgressiveScroll(tester, onNavigationStart: () => navigations++);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.pageDown);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.pageDown);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.pageUp);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.pageUp);
    expect(navigations, 2);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.pageUp);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.pageDown);
    expect(navigations, 2);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.pageDown);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.pageDown);
    expect(navigations, 3);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.pageDown);
  });

  testWidgets('שחרור PageDown בספרון שומר על רצף המקש הייעודי', (tester) async {
    var navigations = 0;
    await pumpProgressiveScroll(tester, onNavigationStart: () => navigations++);
    const pageDown = LogicalKeyboardKey.pageDown;
    const numpad = PhysicalKeyboardKey.numpad3;
    await tester.sendKeyDownEvent(pageDown, platform: 'windows');
    await tester.sendKeyDownEvent(
      pageDown,
      platform: 'windows',
      physicalKey: numpad,
    );
    expect(navigations, 2);
    await tester.sendKeyUpEvent(
      pageDown,
      platform: 'windows',
      physicalKey: numpad,
    );
    await tester.sendKeyRepeatEvent(pageDown, platform: 'windows');
    expect(navigations, 2);
    await tester.sendKeyUpEvent(pageDown, platform: 'windows');
  });

  testWidgets('החלפת בקר מתחילה רצף PageDown חדש גם ללא KeyDown', (
    tester,
  ) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    var navigations = 0;
    Widget app(ItemScrollController controller) => MaterialApp(
      home: ProgressiveScroll(
        focusNode: focus,
        scrollController: controller,
        onNavigationStart: () => navigations++,
        child: const SizedBox.expand(),
      ),
    );
    await tester.pumpWidget(app(_RecordingItemScrollController()));
    focus.requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.pageDown);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.pageDown);
    expect(navigations, 1);
    await tester.pumpWidget(app(_RecordingItemScrollController()));
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.pageDown);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.pageDown);
    expect(navigations, 2);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.pageDown);
  });

  testWidgets('ניווט נרשם פעם להחזקה גם בהאצה והחלפת כיוון', (tester) async {
    var navigations = 0;
    await pumpProgressiveScroll(tester, onNavigationStart: () => navigations++);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
    }
    expect(navigations, 1);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump(const Duration(milliseconds: 16));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump(const Duration(milliseconds: 16));
    expect(navigations, 1);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    expect(navigations, 2);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
  });

  for (final noMaximum in [false, true]) {
    testWidgets('מהירות אפס אינה מריצה טיקר או גלישה בשחרור: max=$noMaximum', (
      tester,
    ) async {
      final offset = _RecordingItemScrollController();
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ProgressiveScroll(
            scrollController: offset,
            focusNode: focus,
            maxSpeed: noMaximum ? 0 : 1000,
            accelerationFactor: noMaximum ? 1000 : 0,
            child: const SizedBox.expand(),
          ),
        ),
      );
      focus.requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      expect(offset.offsets, isEmpty);
    });
  }

  testWidgets('הוספת Shift בזמן לחיצה עוצרת גם כש-KeyUp מסונן כקיצור', (
    tester,
  ) async {
    await pumpProgressiveScroll(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 16));
    expect(offsetController.offsets, isNotEmpty);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    final count = offsetController.offsets.length;
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(seconds: 1));
    expect(offsetController.offsets.length, count);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  });

  testWidgets('שחרור החץ האחר אינו עוצר את החץ שעדיין לחוץ', (
    tester,
  ) async {
    await pumpProgressiveScroll(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump(const Duration(milliseconds: 16));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 16));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
    final count = offsetController.offsets.length;
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(offsetController.offsets.length, greaterThan(count));
    expect(offsetController.offsets.last, greaterThan(0));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
  });

  testWidgets('שחרור החץ השני חוזר לחץ שעדיין לחוץ כאן (issue #8401)', (
    tester,
  ) async {
    await pumpProgressiveScroll(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 16));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(offsetController.offsets.last, lessThan(0));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(offsetController.offsets.last, greaterThan(0));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    final count = offsetController.offsets.length;
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(offsetController.offsets.length, count);
  });

  for (final handleRelease in [false, true]) {
    testWidgets('שחרור חץ בספרון משאיר גלילה (callback: $handleRelease)', (
      tester,
    ) async {
      await pumpProgressiveScroll(
        tester,
        onKeyEvent: (_, event) => handleRelease && event is KeyUpEvent
            ? KeyEventResult.handled
            : KeyEventResult.ignored,
      );
      const arrowDown = LogicalKeyboardKey.arrowDown;
      const numpad = PhysicalKeyboardKey.numpad2;
      await tester.sendKeyDownEvent(arrowDown, platform: 'windows');
      await tester.sendKeyDownEvent(
        arrowDown,
        platform: 'windows',
        physicalKey: numpad,
      );
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(offsetController.directOffsets, isNotEmpty);
      await tester.sendKeyUpEvent(
        arrowDown,
        platform: 'windows',
        physicalKey: numpad,
      );
      final duringHold = offsetController.directOffsets.length;
      await tester.pump(const Duration(milliseconds: 16));
      expect(offsetController.directOffsets.length, greaterThan(duringHold));

      await tester.sendKeyUpEvent(arrowDown, platform: 'windows');
      final afterRelease = offsetController.directOffsets.length;
      await tester.pump(const Duration(milliseconds: 16));
      expect(offsetController.directOffsets.length, afterRelease);
    });
  }

  testWidgets('איבוד חלון עוצר לחיצה בלי לחכות ל-KeyUp', (tester) async {
    await pumpProgressiveScroll(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 16));
    expect(offsetController.offsets, isNotEmpty);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    final count = offsetController.offsets.length;
    await tester.pump(const Duration(seconds: 1));
    expect(offsetController.offsets.length, count);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    expect(offsetController.offsets.length, count);
  });

  testWidgets('חלונית שהוסתרה אינה ממשיכה לחיצה ישנה כשהיא חוזרת', (
    tester,
  ) async {
    offsetController = _RecordingItemScrollController();
    focusNode = FocusNode();
    addTearDown(focusNode.dispose);
    final enabled = ValueNotifier(true);
    addTearDown(enabled.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder<bool>(
          valueListenable: enabled,
          builder: (_, active, child) =>
              TickerMode(enabled: active, child: child!),
          child: ProgressiveScroll(
            scrollController: offsetController,
            focusNode: focusNode,
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    focusNode.requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 16));
    enabled.value = false;
    await tester.pump();
    final count = offsetController.offsets.length;
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(seconds: 1));
    enabled.value = true;
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(offsetController.offsets.length, count);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    expect(offsetController.offsets.length, count);
  });

  testWidgets('החלפת FocusNode מאמצת את החדש בלי לשחרר בקר חיצוני', (
    tester,
  ) async {
    final first = FocusNode();
    final second = FocusNode();
    final offset = _RecordingItemScrollController();
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    Widget app(FocusNode focus) => MaterialApp(
      home: ProgressiveScroll(
        scrollController: offset,
        focusNode: focus,
        child: const SizedBox.expand(),
      ),
    );
    await tester.pumpWidget(app(first));
    first.requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 16));
    final count = offset.offsets.length;
    await tester.pumpWidget(app(second));
    second.requestFocus();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(second.hasPrimaryFocus, isTrue);
    expect(first.hasFocus, isFalse);
    expect(offset.offsets.length, count);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 16));
    expect(offset.offsets.length, greaterThan(count));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    first.addListener(() {});
    second.addListener(() {});
  });

  testWidgets('החלפת בקר גלילה עוצרת לחיצה בלי להעביר אותה לרשימה אחרת', (
    tester,
  ) async {
    final first = _RecordingItemScrollController();
    final second = _RecordingItemScrollController();
    final focus = FocusNode();
    addTearDown(focus.dispose);
    Widget app(ItemScrollController controller) => MaterialApp(
      home: ProgressiveScroll(
        scrollController: controller,
        focusNode: focus,
        child: const SizedBox.expand(),
      ),
    );
    await tester.pumpWidget(app(first));
    focus.requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 16));
    final count = first.offsets.length;
    await tester.pumpWidget(app(second));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    expect(first.offsets.length, count);
    expect(second.offsets, isEmpty);
  });

  for (final isMac in [false, true]) {
    for (final arrow in [
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowDown,
    ]) {
      testWidgets('קיצור מותאם ${arrow.keyLabel} קודם לגלילה (macOS: $isMac)', (
        tester,
      ) async {
        ShortcutHelper.isMacForTesting = isMac;
        final modifier = isMac
            ? LogicalKeyboardKey.metaLeft
            : LogicalKeyboardKey.controlLeft;
        addTearDown(() => ShortcutHelper.isMacForTesting = null);
        var activations = 0;
        final bubbled = <KeyEvent>[];
        await pumpProgressiveScroll(
          tester,
          onKeyEvent: (_, event) {
            if (!ShortcutHelper.matchesShortcut(
              event,
              'ctrl+shift+${arrow.keyLabel.toLowerCase().replaceAll(' ', '')}',
            )) {
              return KeyEventResult.ignored;
            }
            activations++;
            return KeyEventResult.handled;
          },
          onOuterKeyEvent: (_, event) {
            bubbled.add(event);
            return KeyEventResult.ignored;
          },
        );
        await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyDownEvent(arrow);
        await tester.sendKeyRepeatEvent(arrow);
        await tester.sendKeyUpEvent(arrow);
        await tester.pump(const Duration(milliseconds: 200));
        expect(activations, 1);
        expect(
          bubbled.where((e) => e.logicalKey == arrow).map((e) => e.runtimeType),
          [KeyRepeatEvent, KeyUpEvent],
        );
        expect(offsetController.offsets, isEmpty);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(arrow);
        expect(activations, 1, reason: 'צירוף חסר Shift מתבעבע');
        expect(offsetController.offsets, isEmpty);
        await tester.sendKeyUpEvent(modifier);
        await tester.sendKeyDownEvent(arrow);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.sendKeyRepeatEvent(arrow);
        await tester.sendKeyUpEvent(arrow);
        expect(offsetController.offsets, isNotEmpty);
        expect(
          offsetController.offsets.every(
            (offset) =>
                arrow == LogicalKeyboardKey.arrowDown ? offset > 0 : offset < 0,
          ),
          isTrue,
        );
        final count = offsetController.offsets.length;
        await tester.pump(const Duration(seconds: 1));
        expect(offsetController.offsets.length, count);
      });
    }
  }
  testWidgets('תוצאת skipRemainingHandlers של התוכן נשמרת גם בחץ', (
    tester,
  ) async {
    final bubbled = <KeyEvent>[];
    await pumpProgressiveScroll(
      tester,
      onKeyEvent: (_, _) => KeyEventResult.skipRemainingHandlers,
      onOuterKeyEvent: (_, event) {
        bubbled.add(event);
        return KeyEventResult.ignored;
      },
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 200));
    expect(bubbled, isEmpty);
    expect(offsetController.offsets, isEmpty);
  });

  testWidgets('ללא לחיצת מקש — אין שום קריאת גלילה', (tester) async {
    // רגרסיה: בעבר טיימר תמידי רץ כל 16ms גם בלי שום לחיצה.
    await pumpProgressiveScroll(tester);

    await tester.pump(const Duration(seconds: 1));

    expect(offsetController.offsets, isEmpty);
  });

  testWidgets('לחיצת חץ גוללת ושחרור עוצר את הגלילה', (tester) async {
    await pumpProgressiveScroll(tester);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 200));
    expect(offsetController.offsets, isNotEmpty);
    expect(offsetController.offsets.every((offset) => offset > 0), isTrue);
    final countBeforeRelease = offsetController.offsets.length;

    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    // הצעד ניתן כבר בלחיצה, ולכן השחרור אינו מוסיף קפיצה (issue #5638).
    expect(offsetController.offsets.length, countBeforeRelease);

    final countAfterRelease = offsetController.offsets.length;
    await tester.pump(const Duration(seconds: 1));
    expect(
      offsetController.offsets.length,
      countAfterRelease,
      reason: 'אחרי שחרור המקש אסור שתימשך גלילה',
    );
  });

  testWidgets('איבוד פוקוס באמצע לחיצה עוצר את הגלילה', (tester) async {
    // הבאג שתוקן: מעבר פוקוס בולע את ה-KeyUp, והגלילה המשיכה לבד לנצח
    // ו"נלחמה" בגלילת המשתמש.
    await pumpProgressiveScroll(tester);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 200));
    expect(offsetController.offsets, isNotEmpty);

    focusNode.unfocus();
    await tester.pump();
    final countAfterUnfocus = offsetController.offsets.length;

    await tester.pump(const Duration(seconds: 2));
    expect(
      offsetController.offsets.length,
      countAfterUnfocus,
      reason: 'איבוד פוקוס חייב לעצור את הגלילה גם בלי KeyUp',
    );

    // ניקוי מצב המקלדת של סביבת הטסט (ה-widget כבר לא בפוקוס)
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
  });

  testWidgets('חץ בשדה טקסט שבתוך הרשימה מזיז את הסמן ואינו גולל', (
    tester,
  ) async {
    offsetController = _RecordingItemScrollController();
    final controller = TextEditingController(text: 'שורה ראשונה\nשורה שנייה');
    final fieldFocus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(fieldFocus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProgressiveScroll(
            scrollController: offsetController,
            onKeyEvent: (_, _) => KeyEventResult.ignored,
            child: TextField(
              controller: controller,
              focusNode: fieldFocus,
              maxLines: null,
            ),
          ),
        ),
      ),
    );
    fieldFocus.requestFocus();
    await tester.pump();
    controller.selection = const TextSelection.collapsed(offset: 0);
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 200));

    expect(offsetController.offsets, isEmpty);
    expect(controller.selection.baseOffset, greaterThan(0));
  });

  group('PageDown/PageUp גוללים מסך (issue #3272)', () {
    final bubbled = <LogicalKeyboardKey>[];

    Widget list(ItemScrollController items, {int count = 100}) =>
        ScrollablePositionedList.builder(
          itemScrollController: items,
          itemCount: count,
          estimateExtent: (_, width) => 100,
          itemBuilder: (_, index) =>
              SizedBox(height: 100, child: Text('פריט $index')),
        );

    Future<ScrollPosition> pumpList(WidgetTester tester) async {
      final items = ItemScrollController();
      final focus = FocusNode();
      addTearDown(focus.dispose);
      bubbled.clear();
      await tester.pumpWidget(
        MaterialApp(
          home: Focus(
            onKeyEvent: (_, event) {
              if (event is KeyDownEvent) bubbled.add(event.logicalKey);
              return KeyEventResult.ignored;
            },
            child: ProgressiveScroll(
              scrollController: items,
              focusNode: focus,
              child: list(items),
            ),
          ),
        ),
      );
      focus.requestFocus();
      await tester.pumpAndSettle();
      return items.scrollController!.position;
    }

    Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    testWidgets('PageDown קדימה 80% מהחלון, PageUp חוזר, ובקצוות נעצרים', (
      tester,
    ) async {
      final position = await pumpList(tester);
      final page = position.viewportDimension * 0.8;

      await press(tester, LogicalKeyboardKey.pageDown);
      expect(position.pixels, closeTo(page, 0.1));
      await press(tester, LogicalKeyboardKey.pageUp);
      expect(position.pixels, closeTo(0, 0.1));
      await press(tester, LogicalKeyboardKey.pageUp);
      expect(position.pixels, 0);

      position.jumpTo(position.maxScrollExtent);
      await press(tester, LogicalKeyboardKey.pageDown);
      expect(position.pixels, position.maxScrollExtent);
      expect(bubbled, isEmpty, reason: 'המקש נבלע ואינו גולל גם רשימה שמעל');
    });

    for (final modifier in [
      LogicalKeyboardKey.shiftLeft,
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.altLeft,
      LogicalKeyboardKey.metaLeft,
    ]) {
      testWidgets('${modifier.keyLabel}+PageDown עובר לקיצורים ואינו גולל', (
        tester,
      ) async {
        final position = await pumpList(tester);

        await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
        await tester.sendKeyUpEvent(modifier);
        await tester.pumpAndSettle();

        expect(position.pixels, 0);
        expect(bubbled, contains(LogicalKeyboardKey.pageDown));
      });
    }

    testWidgets('PageDown בשדה טקסט שבתוך הרשימה שייך לשדה ואינו גולל', (
      tester,
    ) async {
      offsetController = _RecordingItemScrollController();
      final controller = TextEditingController(text: 'שורה ראשונה\nשורה שנייה');
      final fieldFocus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(fieldFocus.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProgressiveScroll(
              scrollController: offsetController,
              child: TextField(
                controller: controller,
                focusNode: fieldFocus,
                maxLines: null,
              ),
            ),
          ),
        ),
      );
      fieldFocus.requestFocus();
      await tester.pump();
      controller.selection = const TextSelection.collapsed(offset: 0);
      await tester.pump();

      await press(tester, LogicalKeyboardKey.pageDown);

      expect(offsetController.offsets, isEmpty);
      expect(controller.selection.baseOffset, greaterThan(0));
    });

    testWidgets('רשימה מקוננת ממוקדת גוללת לבד, כמו "מפרשים מתחת"', (
      tester,
    ) async {
      final outer = ItemScrollController();
      final inner = ItemScrollController();
      final outerFocus = FocusNode();
      final innerFocus = FocusNode();
      addTearDown(outerFocus.dispose);
      addTearDown(innerFocus.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ProgressiveScroll(
            scrollController: outer,
            focusNode: outerFocus,
            child: ScrollablePositionedList.builder(
              itemScrollController: outer,
              itemCount: 20,
              estimateExtent: (_, width) => 300,
              itemBuilder: (_, index) => SizedBox(
                height: 300,
                child: index == 0
                    ? ProgressiveScroll(
                        scrollController: inner,
                        focusNode: innerFocus,
                        child: list(inner),
                      )
                    : Text('פסקה $index'),
              ),
            ),
          ),
        ),
      );
      innerFocus.requestFocus();
      await tester.pumpAndSettle();
      final outerPosition = outer.scrollController!.position;
      final innerPosition = inner.scrollController!.position;

      await press(tester, LogicalKeyboardKey.pageDown);

      expect(
        innerPosition.pixels,
        closeTo(innerPosition.viewportDimension * 0.8, 0.1),
      );
      expect(outerPosition.pixels, 0);
    });
  });

  group('גלילת חיצים מגיבה מיד ונשלטת (issue #5638)', () {
    Widget reader(
      ItemScrollController items,
      FocusNode focus, {
      bool reduceMotion = false,
    }) => MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
        child: child!,
      ),
      home: ProgressiveScroll(
        scrollController: items,
        focusNode: focus,
        child: ScrollablePositionedList.builder(
          itemScrollController: items,
          itemCount: 100000,
          estimateExtent: (_, width) => 100,
          itemBuilder: (_, index) =>
              SizedBox(height: 100, child: Text('שורה $index')),
        ),
      ),
    );

    Future<ScrollPosition> pumpReader(
      WidgetTester tester, {
      bool reduceMotion = false,
    }) async {
      final items = ItemScrollController();
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await tester.pumpWidget(reader(items, focus, reduceMotion: reduceMotion));
      focus.requestFocus();
      await tester.pumpAndSettle();
      return items.scrollController!.position;
    }

    Future<void> tapKey(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(key);
      await tester.sendKeyUpEvent(key);
    }

    Future<void> pumpHalfStep(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(AppTokens.animFast ~/ 2);
    }

    Future<void> hold(WidgetTester tester, Duration duration) async {
      for (var ms = 0; ms < duration.inMilliseconds; ms += 16) {
        await tester.pump(const Duration(milliseconds: 16));
      }
    }

    testWidgets('לחיצה מזיזה צעד מיד, לפני השחרור', (tester) async {
      final position = await pumpReader(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(position.pixels, greaterThan(0));
      await tester.pump(const Duration(milliseconds: 150));
      expect(position.pixels, closeTo(100, 0.01));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    });

    testWidgets('הקשה קצרה היא צעד אחד בדיוק, גם למעלה', (tester) async {
      final position = await pumpReader(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(position.pixels, closeTo(100, 0.01));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(position.pixels, closeTo(0, 0.01));
    });

    testWidgets('היפוך כיוון לפני הפריים הראשון מבטל את הצעד הראשון', (
      tester,
    ) async {
      final position = await pumpReader(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(position.pixels, 0);
    });

    testWidgets('שתי הקשות לקצה שומרות את היעד להקשה בכיוון ההפוך', (
      tester,
    ) async {
      final position = await pumpReader(tester);
      final end = position.maxScrollExtent;
      position.jumpTo(end - 60);
      await tester.pumpAndSettle();

      await tapKey(tester, LogicalKeyboardKey.arrowDown);
      await pumpHalfStep(tester);
      await tapKey(tester, LogicalKeyboardKey.arrowDown);
      await pumpHalfStep(tester);
      expect(position.pixels, lessThan(end));

      await tapKey(tester, LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(position.pixels, closeTo(end - 100, 0.01));
    });

    testWidgets('החלפת בקר באמצע צעד מתחילה מההיסט בפועל', (tester) async {
      final first = ItemScrollController();
      final second = ItemScrollController();
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await tester.pumpWidget(reader(first, focus));
      focus.requestFocus();
      await tester.pumpAndSettle();
      final position = first.scrollController!.position;

      await tapKey(tester, LogicalKeyboardKey.arrowDown);
      await pumpHalfStep(tester);
      await tester.pumpWidget(reader(second, focus));
      expect(second.scrollController!.position, same(position));
      final actual = position.pixels;
      expect(actual, inExclusiveRange(0, 100));

      await tapKey(tester, LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(position.pixels, closeTo(actual + 100, 0.01));
    });

    testWidgets('הפחתת תנועה מבצעת צעדי חצים מיידיים ומצטברים', (
      tester,
    ) async {
      final position = await pumpReader(tester, reduceMotion: true);
      await tapKey(tester, LogicalKeyboardKey.arrowDown);
      expect(position.pixels, 100);
      await tapKey(tester, LogicalKeyboardKey.arrowDown);
      expect(position.pixels, 200);
      await tapKey(tester, LogicalKeyboardKey.arrowUp);
      expect(position.pixels, 100);
    });

    testWidgets('החזקה של שנייה אינה מעיפה רחוק', (tester) async {
      final position = await pumpReader(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      await hold(tester, const Duration(seconds: 1));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(position.pixels, inInclusiveRange(800, 2000));
    });

    testWidgets('בהחזקה ארוכה המהירות מוגבלת', (tester) async {
      final position = await pumpReader(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      await hold(tester, const Duration(milliseconds: 2496));
      final before = position.pixels;
      await hold(tester, const Duration(milliseconds: 496));
      final lastHalfSecond = position.pixels - before;
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(lastHalfSecond, inInclusiveRange(1000, 1300));
      expect(position.pixels, lessThanOrEqualTo(2500 * 3 + 100));
    });
  });
  testWidgets('בדיקת שחרור חץ שנבלע ולחיצה מחדש ברכיב מקונן', (tester) async {
    final nested = FocusNode();
    addTearDown(nested.dispose);
    await pumpProgressiveScroll(
      tester,
      child: Focus(
        focusNode: nested,
        onKeyEvent: (_, event) => KeyEventResult.handled,
        child: const SizedBox.expand(),
      ),
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
    nested.requestFocus();
    await tester.pump();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    focusNode.requestFocus();
    await tester.pump();
    final before = offsetController.offsets.length;
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(offsetController.offsets.length, before);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
  });

  testWidgets('שחרור חץ שנבלע בתפריט צף, לפני עץ הפוקוס, עוצר את הגלילה', (
    tester,
  ) async {
    await pumpProgressiveScroll(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    // תפריט הקשר אינו לוקח פוקוס: הוא קולט מקשים דרך EscapeLayers.
    KeyEventResult menu(KeyEvent _) => KeyEventResult.handled;
    EscapeLayers.add(menu);
    addTearDown(() => EscapeLayers.remove(menu));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(focusNode.hasFocus, isTrue);

    final before = offsetController.offsets.length;
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(offsetController.offsets.length, before);
  });
}
