import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/utils/tab_content_vertical_drag_recognizer.dart';
import 'package:otzaria/tabs/utils/tab_swipe_direction.dart';
import 'package:otzaria/tabs/utils/tab_swipe_log.dart';
import 'package:otzaria/tabs/utils/tab_swipe_settle.dart';
import 'package:otzaria/tabs/utils/touch_tab_swipe_recognizer.dart';
import 'package:otzaria/tabs/utils/trackpad_tab_swipe_recognizer.dart';
import 'package:otzaria/theme/theme_exports.dart';

/// מזהה החלקה בין טאבים בדסקטופ, בלוח מגע ובמסך מגע.
///
/// הגרירה מזיזה את ה-PageView של [controller] באופן הדרגתי, ובשחרור
/// מתיישבים על הטאב הקרוב (או הסמוך, בהנפה מהירה).
class TabSwipeDetector extends StatefulWidget {
  const TabSwipeDetector({
    super.key,
    required this.controller,
    required this.onActiveChanged,
    required this.child,
    this.tabContentIsWebView = _never,
  });

  final PageController? controller;

  /// האם הטאב כולו הוא WebView, שבו גלילה במגע לא מתחרה בזירה.
  final bool Function() tabContentIsWebView;

  static bool _never() => false;

  /// `true` מתחילת הגרירה ו-`false` בסוף ההתיישבות, כדי שסנכרון ה-PageView
  /// מה-bloc לא יקפיץ את התצוגה באמצע.
  final ValueChanged<bool> onActiveChanged;

  final Widget child;

  /// התוכן שמתחת מודיע שהמחווה של [pointer] שלו — WebView של תוסף בדסקטופ,
  /// שאינו משתתף בזירת המחוות, גולל תפריט לרוחב (issue #3640). התשובה מגיעה
  /// באיחור: החלקה שכבר התחילה חוזרת לכרטיסייה, ותשובה על מצביע שכבר הורם
  /// אינה משפיעה על המחווה הבאה.
  static void yieldToContent(BuildContext context, int pointer) => context
      .findAncestorStateOfType<_TabSwipeDetectorState>()
      ?._yieldToContent(pointer);

  @override
  State<TabSwipeDetector> createState() => _TabSwipeDetectorState();
}

class _TabSwipeDetectorState extends State<TabSwipeDetector> {
  bool _dragging = false;
  double _startPage = 0;
  int _anchorIndex = 0;
  double _draggedDx = 0;
  double _draggedPages = 0;
  PointerDeviceKind? _kind;
  int? _expectedIndex;
  List<OpenedTab> _gestureTabs = const [];

  /// מעקב קל (ללא הקצאות ב-update) אחר מחוות PointerPanZoom האחרונה לאבחון.
  int? _panZoomPointer;
  Type? _panZoomStartTabType;
  Duration _panZoomStartTime = Duration.zero;
  double _panZoomTotalDx = 0;
  double _panZoomTotalDy = 0;
  double _panZoomMaxStepDx = 0;
  double _panZoomMaxStepDy = 0;
  double _panZoomMinScale = 1;
  double _panZoomMaxScale = 1;
  int _panZoomEvents = 0;
  bool _panZoomSwiped = false;

  /// מחווה חדשה מחליפה את ההתיישבות הקודמת; רק האחרונה משחררת את הדיכוי.
  int _generation = 0;

  /// המצביעים שעדיין על המסך, ו-[yieldToContent] למחווה שלהם.
  final Set<int> _downPointers = {};
  bool _contentOwnsGesture = false;

  void _pointerDown(int pointer) => _downPointers.add(pointer);

  void _pointerGone(int pointer) {
    _downPointers.remove(pointer);
    if (_downPointers.isEmpty) _contentOwnsGesture = false;
  }

  void _yieldToContent(int pointer) {
    if (!_downPointers.contains(pointer)) return;
    _contentOwnsGesture = true;
    if (_dragging) _settle(0, targetIndex: _anchorIndex);
  }

  void _onPointerPanZoomStart(PointerPanZoomStartEvent event) {
    _pointerDown(event.pointer);
    _panZoomPointer = event.pointer;
    _panZoomStartTime = event.timeStamp;
    _panZoomStartTabType = context
        .read<TabsBloc>()
        .state
        .currentTab
        ?.runtimeType;
    _panZoomTotalDx = 0;
    _panZoomTotalDy = 0;
    _panZoomMaxStepDx = 0;
    _panZoomMaxStepDy = 0;
    _panZoomMinScale = 1;
    _panZoomMaxScale = 1;
    _panZoomEvents = 0;
    _panZoomSwiped = false;
  }

  void _onPointerPanZoomUpdate(PointerPanZoomUpdateEvent event) {
    if (event.pointer != _panZoomPointer) return;
    _panZoomEvents++;
    final delta = event.panDelta;
    _panZoomTotalDx += delta.dx;
    _panZoomTotalDy += delta.dy;
    final absDx = delta.dx.abs();
    final absDy = delta.dy.abs();
    if (absDx > _panZoomMaxStepDx) _panZoomMaxStepDx = absDx;
    if (absDy > _panZoomMaxStepDy) _panZoomMaxStepDy = absDy;
    if (event.scale < _panZoomMinScale) _panZoomMinScale = event.scale;
    if (event.scale > _panZoomMaxScale) _panZoomMaxScale = event.scale;
  }

  void _onPointerPanZoomEnd(PointerPanZoomEndEvent event) {
    _pointerGone(event.pointer);
    if (!mounted || event.pointer != _panZoomPointer) return;
    _panZoomPointer = null;
    if (_panZoomEvents == 0) return;
    final bloc = context.read<TabsBloc>();
    final elapsedMs = (event.timeStamp - _panZoomStartTime).inMilliseconds;
    TabSwipeLog.addPanZoom(bloc, {
      'tab': _panZoomStartTabType?.toString(),
      'dx': _panZoomTotalDx.round(),
      'dy': _panZoomTotalDy.round(),
      'maxStepDx': _panZoomMaxStepDx.round(),
      'maxStepDy': _panZoomMaxStepDy.round(),
      'minScale': _roundedScale(_panZoomMinScale),
      'maxScale': _roundedScale(_panZoomMaxScale),
      'events': _panZoomEvents,
      'ms': elapsedMs,
      'swiped': _panZoomSwiped,
    });
  }

  static double _roundedScale(double value) =>
      double.parse(value.toStringAsFixed(3));

  @override
  void dispose() {
    _panZoomPointer = null;
    _releaseDrag();
    // dispose של המזהים לא קורא ל-onEnd/onCancel; בלי זה הסנכרון נשאר חסום.
    if (_expectedIndex != null) {
      _dragging = false;
      _generation++;
      widget.onActiveChanged(false);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<TabsBloc, TabsState>(
      listener: (_, state) => _onTabsChanged(state),
      child: Listener(
        onPointerDown: (event) => _pointerDown(event.pointer),
        onPointerUp: (event) => _pointerGone(event.pointer),
        onPointerCancel: (event) => _pointerGone(event.pointer),
        onPointerPanZoomStart: _onPointerPanZoomStart,
        onPointerPanZoomUpdate: _onPointerPanZoomUpdate,
        onPointerPanZoomEnd: _onPointerPanZoomEnd,
        child: RawGestureDetector(
          gestures: <Type, GestureRecognizerFactory>{
            // מעל WebView אין מזהה גלילה פנימי שימנע מעבר טאב בגלילה אנכית.
            TabContentVerticalDragRecognizer:
                GestureRecognizerFactoryWithHandlers<
                  TabContentVerticalDragRecognizer
                >(
                  () => TabContentVerticalDragRecognizer(
                    contentIsWebView: () => widget.tabContentIsWebView(),
                  ),
                  (recognizer) => recognizer.onStart = (_) {},
                ),
            TrackpadTabSwipeRecognizer:
                GestureRecognizerFactoryWithHandlers<
                  TrackpadTabSwipeRecognizer
                >(
                  TrackpadTabSwipeRecognizer.new,
                  (recognizer) {
                    _configure(recognizer);
                    recognizer.onPinchAfterAcceptance = () => _settle(
                      0,
                      crossAxisDistance: recognizer.pan.dy.abs(),
                      targetIndex: _anchorIndex,
                    );
                  },
                ),
            TouchTabSwipeRecognizer:
                GestureRecognizerFactoryWithHandlers<TouchTabSwipeRecognizer>(
                  () => TouchTabSwipeRecognizer(
                    singleFingerPansContent: () {
                      final tab = context.read<TabsBloc>().state.currentTab;
                      return tab is PdfBookTab && tab.canPanHorizontally;
                    },
                  ),
                  _configure,
                ),
          },
          child: widget.child,
        ),
      ),
    );
  }

  void _onTabsChanged(TabsState state) {
    if (_expectedIndex == null ||
        (_expectedIndex == state.currentTabIndex &&
            listEquals(_gestureTabs, state.tabs))) {
      return;
    }
    // בחירה או שינוי מבנה מבחוץ מחליפים את המחווה, כולל אנימציה שעדיין רצה.
    _dragging = false;
    _releaseDrag();
    _generation++;
    _expectedIndex = null;
    _gestureTabs = const [];
    final controller = widget.controller;
    if (state.hasOpenTabs && controller != null && controller.hasClients) {
      controller.jumpToPage(
        state.currentTabIndex.clamp(0, state.tabs.length - 1),
      );
    }
    widget.onActiveChanged(false);
  }

  void _configure(HorizontalDragGestureRecognizer recognizer) {
    recognizer
      // הזכייה בזירה מגיעה רק אחרי סף — down מוסר את הדלתא
      // שנצברה עד אז במקום לבלוע אותה (רציפות הגרירה).
      ..dragStartBehavior = DragStartBehavior.down
      ..onStart = _onStart
      ..onUpdate = _onUpdate
      ..onEnd = (details) {
        _settle(
          details.velocity.pixelsPerSecond.dx,
          crossAxisDistance: switch (recognizer) {
            TrackpadTabSwipeRecognizer() => recognizer.pan.dy.abs(),
            TouchTabSwipeRecognizer() => recognizer.pan.dy.abs(),
            _ => 0,
          },
        );
      }
      ..onCancel = () {
        _settle(0);
      };
  }

  void _onStart(DragStartDetails details) {
    final controller = widget.controller;
    if (_contentOwnsGesture || controller == null || !controller.hasClients) {
      return;
    }
    _dragging = true;
    _generation++;
    widget.onActiveChanged(true);
    _startPage = controller.page ?? 0;
    final state = context.read<TabsBloc>().state;
    _anchorIndex = state.currentTabIndex;
    _expectedIndex = _anchorIndex;
    _gestureTabs = List.of(state.tabs);
    _draggedDx = 0;
    _draggedPages = 0;
    _kind = details.kind;
    if (_kind == PointerDeviceKind.trackpad && _panZoomPointer != null) {
      _panZoomSwiped = true;
    }
  }

  void _onUpdate(DragUpdateDetails details) {
    final controller = widget.controller;
    if (!_dragging || controller == null || !controller.hasClients) return;
    _draggedDx += details.delta.dx;
    final position = controller.position;
    final offsetDelta =
        details.delta.dx.abs() *
        tabSwipeDirection(
          accumulatedDx: details.delta.dx,
          textDirection: Directionality.of(context),
        );
    final before = position.pixels;
    final target = (position.pixels + offsetDelta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (target != before) {
      // לא jumpTo: הוא מסיים ב-goBallistic, וב-PageView זה קפיץ לעמוד הקרוב
      // שמושך את הדף חזרה בכל פריים שעובר עד הדגימה הבאה — ואחרי האחרונה עד
      // סוף המחווה (issue #7385). גרירת ScrollPosition אינה מפעילה קפיץ.
      final drag = _drag ??= position.drag(
        DragStartDetails(
          globalPosition: details.globalPosition,
          localPosition: details.localPosition,
          kind: details.kind,
        ),
        () => _drag = null,
      );
      // applyUserOffset מחסר את הדלתא (והופך אותה בציר הפוך).
      final pixelDelta = target - before;
      final userDelta = axisDirectionIsReversed(position.axisDirection)
          ? pixelDelta
          : -pixelDelta;
      // בלי sourceTimeStamp: עם זמן, BouncingScrollPhysics (ב-macOS) בולע את
      // תחילת התנועה (dragStartDistanceMotionThreshold) והעמוד מפגר באצבעות.
      drag.update(
        DragUpdateDetails(
          globalPosition: details.globalPosition,
          localPosition: details.localPosition,
          delta: Offset(userDelta, 0),
          primaryDelta: userDelta,
        ),
      );
    }
    _draggedPages += (position.pixels - before) / position.viewportDimension;
  }

  /// גרירת ה-PageView בין עדכוני ההחלקה; ההתיישבות (או כל קפיצה אחרת) מחליפה
  /// את הפעילות ומשחררת אותה.
  Drag? _drag;

  void _releaseDrag() {
    final drag = _drag;
    _drag = null;
    drag?.cancel();
  }

  Future<void> _settle(
    double velocityDx, {
    double crossAxisDistance = 0,
    int? targetIndex,
  }) async {
    if (!_dragging) return;
    _onTabsChanged(context.read<TabsBloc>().state);
    if (!_dragging) return;
    _dragging = false;
    final generation = _generation;
    try {
      await _settleOnTarget(velocityDx, crossAxisDistance, targetIndex);
    } finally {
      if (generation == _generation) {
        _releaseDrag();
        _expectedIndex = null;
        _gestureTabs = const [];
        widget.onActiveChanged(false);
      }
    }
  }

  Future<void> _settleOnTarget(
    double velocityDx,
    double crossAxisDistance,
    int? targetIndex,
  ) async {
    final controller = widget.controller;
    if (controller == null || !controller.hasClients) return;
    final bloc = context.read<TabsBloc>();
    final state = bloc.state;
    if (!state.hasOpenTabs) return;
    final page = controller.page ?? _startPage;
    final pageVelocity =
        velocityDx.abs() *
        tabSwipeDirection(
          accumulatedDx: velocityDx,
          textDirection: Directionality.of(context),
        );
    final target =
        targetIndex ??
        tabSwipeSettleIndex(
          page: page,
          anchorIndex: _anchorIndex,
          draggedPages: _draggedPages,
          pageVelocity: pageVelocity,
          tabCount: state.tabs.length,
          viewportExtent: controller.position.viewportDimension,
          crossAxisDistance: crossAxisDistance,
        );
    TabSwipeLog.add(bloc, {
      'kind': _kind?.name,
      'tab': state.currentTab?.runtimeType.toString(),
      'from': _anchorIndex,
      'to': target,
      'tabs': state.tabs.length,
      'dx': _draggedDx.round(),
      'dy': crossAxisDistance.round(),
      'velocity': velocityDx.round(),
      'startPage': _rounded(_startPage),
      'page': _rounded(page),
    });
    // עדכון ה-bloc קודם כדי שההדגשה בשורת הטאבים תגיב מיד.
    _expectedIndex = target;
    if (target != state.currentTabIndex) bloc.add(SetCurrentTab(target));
    final duration = AppMotion.duration(
      context,
      const Duration(milliseconds: 220),
    );
    if (duration == Duration.zero) {
      controller.jumpToPage(target);
    } else {
      await controller.animateToPage(
        target,
        duration: duration,
        curve: Curves.easeOutCubic,
      );
    }
  }

  static double _rounded(double value) =>
      double.parse(value.toStringAsFixed(2));
}
