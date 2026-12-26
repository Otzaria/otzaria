import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/feedback/scrollbar_target_label.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

/// ההתקנים שגוררים פס גלילה. בלי לוח מגע: גלילה בשתי אצבעות מעל הפס אינה
/// גרירה, וכגרירה כל פיקסל שלה היה נמדד ביחס לכל המסמך.
const Set<PointerDeviceKind> kScrollbarDragDevices = {
  PointerDeviceKind.mouse,
  PointerDeviceKind.touch,
  PointerDeviceKind.stylus,
  PointerDeviceKind.invertedStylus,
  PointerDeviceKind.unknown,
};

class ScrollablePositionedListScrollbar extends StatefulWidget {
  static const Key trackKey = Key('positioned-list-scrollbar-track');
  static const Key thumbKey = Key('positioned-list-scrollbar-thumb');

  /// הרצועה שהמסילה תופסת בקצה ההתחלה של אזור הקריאה.
  static const double trackWidth =
      _ScrollablePositionedListScrollbarState._trackWidth;

  final ItemScrollController scrollController;
  final int itemCount;
  final Widget child;

  /// הכתובת של הפריט שיגיע לראש התצוגה בלחיצה בנקודה זו במסילה.
  final String Function(int index)? labelForIndex;

  /// נקרא פעם אחת בתחילת ניווט דרך המסילה, לפני שינוי מיקום התוכן.
  final VoidCallback? onNavigationStart;

  const ScrollablePositionedListScrollbar({
    super.key,
    required this.scrollController,
    required this.itemCount,
    required this.child,
    this.labelForIndex,
    this.onNavigationStart,
  });

  @override
  State<ScrollablePositionedListScrollbar> createState() =>
      _ScrollablePositionedListScrollbarState();
}

class _ScrollablePositionedListScrollbarState
    extends State<ScrollablePositionedListScrollbar> {
  static const double _edgeGap = AppTokens.scrollbarMargin;
  static const double _contentGap = AppTokens.scrollbarContentGap;
  static const double _trackWidth = AppTokens.scrollbarGutter;

  ScrollMetrics? _metrics;

  /// המיקום שהאגודל מציג לפי המודל, והמיקום והפריטים שהיו אז.
  double _shownTop = 0;
  ScrollPosition? _shownPosition;
  int _shownItemCount = 0;

  /// האגודל מציג בדיוק את היחס הפיזי. כך הוא נשאר בגלילה ובגרירה, גם כשהפריסה
  /// שאחרי התנועה מודדת שורות חדשות.
  bool _shownExact = true;
  bool _movedSinceLayout = false;

  /// הפריט שבראש התצוגה בפריסה שנמדדה לאחרונה, כפי שהרשימה פרסה אותו. תיקון
  /// הערכות מעליו אינו מזיז אותו בתצוגה, ולכן תזוזה שלו היא תנועה.
  ItemPosition? _layoutAnchor;

  /// גלילה שכבר דווחה ב-[ScrollUpdateNotification] מאז הפריסה האחרונה.
  double _scrolledSinceLayout = 0;
  bool _scrollReportedSinceLayout = false;
  double _thumbPosition = 0;
  double _thumbHeight = 1;
  bool _isDragging = false;
  bool _navigationStarted = false;
  Duration? _lastDragFrame;
  double? _pendingDragDelta;
  int? _dragFrameCallback;
  Offset? _dragPointer;

  final ScrollbarTargetLabelController _labelController =
      ScrollbarTargetLabelController();
  int? _labelIndex;
  String? _labelText;

  bool get _canScroll =>
      widget.itemCount > 0 &&
      _metrics != null &&
      _metrics!.maxScrollExtent - _metrics!.minScrollExtent >
          precisionErrorTolerance;

  ScrollPosition? get _position {
    final controller = widget.scrollController.scrollController;
    if (controller == null || controller.positions.length != 1) return null;
    final position = controller.position;
    return position.hasContentDimensions ? position : null;
  }

  @override
  void didUpdateWidget(covariant ScrollablePositionedListScrollbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrollController != widget.scrollController) {
      _cancelPendingDrag();
      _metrics = null;
      _thumbPosition = 0;
      _thumbHeight = 1;
      _isDragging = false;
      _hideLabel();
    } else if (oldWidget.labelForIndex != widget.labelForIndex ||
        oldWidget.itemCount != widget.itemCount) {
      _labelIndex = null;
      if (widget.labelForIndex == null || widget.itemCount == 0) _hideLabel();
    }
  }

  @override
  void dispose() {
    _cancelPendingDrag();
    _labelController.dispose();
    super.dispose();
  }

  ScrollbarLabelSide get _labelSide =>
      Directionality.of(context) == TextDirection.rtl
      ? ScrollbarLabelSide.left
      : ScrollbarLabelSide.right;

  void _showLabel(double pixels, Offset pointer) {
    final labelForIndex = widget.labelForIndex;
    if (labelForIndex == null) return;
    var index = widget.scrollController.indexForScrollOffset(pixels);
    if (index == null) {
      final metrics = _metrics;
      if (metrics == null) return;
      if (pixels <= metrics.minScrollExtent) {
        index = 0;
      } else if (pixels >= metrics.maxScrollExtent) {
        index = widget.itemCount - 1;
      } else {
        return;
      }
    }
    if (index != _labelIndex) {
      _labelIndex = index;
      _labelText = labelForIndex(index);
    }
    _labelController.show(
      context,
      anchor: pointer,
      text: _labelText ?? '',
      side: _labelSide,
    );
  }

  void _hideLabel() {
    _dragPointer = null;
    _labelIndex = null;
    _labelText = null;
    _labelController.hide();
  }

  bool _onScrollMetrics(ScrollMetricsNotification notification) {
    if (notification.depth == 0) {
      _updateMetrics(
        notification.metrics,
        _movementSinceLayout(notification.metrics),
      );
      _movedSinceLayout = false;
    }
    return false;
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth == 0 && notification is ScrollUpdateNotification) {
      final moved = notification.scrollDelta ?? 0;
      _scrolledSinceLayout += moved;
      _scrollReportedSinceLayout = true;
      _updateMetrics(notification.metrics, moved);
    }
    return false;
  }

  void _updateScrollPosition() {
    final position = _position;
    if (position != null) _updateMetrics(position, 0);
  }

  /// התנועה שלא דווחה כגלילה, לפי הפריט שבראש התצוגה בפריסה הקודמת ובזו
  /// הנוכחית. המיקומים נקראים מהילדים שכבר נפרסו, בלי חישוב הערכות. null:
  /// אין נקודת ייחוס, או קפיצה שקטה לפריט אחר.
  double? _movementSinceLayout(ScrollMetrics metrics) {
    final list = widget.scrollController.listController;
    if (list == null || !list.isAttached) {
      _layoutAnchor = null;
      return null;
    }
    final positions = list.computeItemPositions();
    // הגלילה עוד לא נפרסה: המדידה תיעשה מול אותה נקודת ייחוס בפריסה הבאה.
    if (positions == null) return 0;
    final anchor = positions.firstOrNull;
    final reference = _layoutAnchor;
    final scrolled = _scrolledSinceLayout;
    final reported = _scrollReportedSinceLayout;
    _layoutAnchor = anchor;
    _scrolledSinceLayout = 0;
    _scrollReportedSinceLayout = false;
    if (anchor == null || reference == null) return null;
    if (anchor.index == reference.index) {
      return (reference.itemLeadingEdge - anchor.itemLeadingEdge) *
              metrics.viewportDimension -
          scrolled;
    }
    // הגלילה שדווחה העבירה את התצוגה לפריט אחר; התיקון שאחריה אינו תנועה.
    return reported ? 0 : null;
  }

  void _updateMetrics(ScrollMetrics metrics, double? moved) {
    if (!mounted || metrics.axis != Axis.vertical) return;
    final range = metrics.maxScrollExtent - metrics.minScrollExtent;
    final viewport = metrics.viewportDimension;
    if (!range.isFinite || !viewport.isFinite || viewport <= 0) return;
    final couldScroll = _canScroll;
    final previous = _metrics;
    _metrics = metrics.copyWith();
    final height = (viewport / (range + viewport)).clamp(0.05, 1.0);
    final top = _shownTopFor(metrics, previous, height, moved);
    if (!_canScroll) {
      _hideLabel();
      _cancelPendingDrag();
      _isDragging = false;
    }
    final pointer = _dragPointer;
    if (pointer != null &&
        (previous?.pixels != metrics.pixels ||
            previous?.minScrollExtent != metrics.minScrollExtent ||
            previous?.maxScrollExtent != metrics.maxScrollExtent)) {
      _showLabel(metrics.pixels, pointer);
    }
    final thumbChanged =
        (_thumbHeight - height).abs() > 1e-5 ||
        (_thumbPosition - top).abs() > 1e-5;
    if (couldScroll == _canScroll && !thumbChanged) return;
    setState(() {
      _thumbHeight = height;
      _thumbPosition = top;
    });
  }

  /// שינוי הערכות בלי תנועה משאיר את הקצה העליון של האגודל במקומו. בתנועה
  /// ההפרש מהיחס הפיזי מצטמצם באופן יחסי למרחק אל הקצה בכיוון התנועה.
  double _shownTopFor(
    ScrollMetrics metrics,
    ScrollMetrics? previous,
    double height,
    double? moved,
  ) {
    final physical = _progress(metrics.pixels, metrics);
    final position = _position;
    final space = 1 - height;
    final before = _progress(metrics.pixels - (moved ?? 0), metrics);
    // רשימה אחרת (החלפה, סינון, טעינת פריטים) אינה הערכה שהשתנתה.
    final reset =
        moved == null ||
        previous == null ||
        previous.viewportDimension != metrics.viewportDimension ||
        _shownItemCount != widget.itemCount ||
        !identical(_shownPosition, position) ||
        // מקצה התוכן האגודל מראה מיד שאפשר לגלול הלאה.
        _isAtEdge(_progress(previous.pixels, previous)) ||
        _isAtEdge(physical);
    if (!reset && moved.abs() > precisionErrorTolerance) {
      _movedSinceLayout = true;
    }
    final current = space > 0 ? (_shownTop / space).clamp(0.0, 1.0) : 0.0;
    final shown = reset
        ? physical
        : _shownExact && (_movedSinceLayout || _isDragging)
        ? _keepDirection(current, before, physical)
        : _carried(current, before, physical, moved);
    _shownTop = shown * space;
    _shownExact = (shown - physical).abs() <= precisionErrorTolerance;
    _shownPosition = position;
    _shownItemCount = widget.itemCount;
    return _shownTop;
  }

  static bool _isAtEdge(double progress) => progress <= 0 || progress >= 1;

  static double _carried(
    double shown,
    double before,
    double physical,
    double moved,
  ) {
    if (moved.abs() <= precisionErrorTolerance) return shown;
    // אגודל שהגיע לקצה המסילה לפני התוכן נשאר בו עד שהתוכן מגיע לקצה, ואינו
    // זז נגד כיוון התנועה.
    if (physical > before) {
      return shown + (1 - shown) * (physical - before) / (1 - before);
    }
    if (physical < before) return shown * physical / before;
    return shown;
  }

  /// מדידת שורות באותה גלילה אינה מזיזה את האגודל נגד כיוון הגלילה.
  static double _keepDirection(double shown, double before, double physical) {
    if (physical > before) return math.max(shown, physical);
    if (physical < before) return math.min(shown, physical);
    return physical;
  }

  double _progress(double pixels, ScrollMetrics metrics) {
    final range = metrics.maxScrollExtent - metrics.minScrollExtent;
    final progress = range > 0
        ? ((pixels - metrics.minScrollExtent) / range).clamp(0.0, 1.0)
        : 0.0;
    return metrics.axisDirection == AxisDirection.up ? 1 - progress : progress;
  }

  double _targetFromThumbPosition(double position) {
    final metrics = _metrics!;
    final space = 1 - _thumbHeight;
    var fraction = space > 0 ? (position / space).clamp(0.0, 1.0) : 0.0;
    fraction = _physicalFromShown(fraction, metrics, space);
    if (metrics.axisDirection == AxisDirection.up) fraction = 1 - fraction;
    return metrics.minScrollExtent +
        fraction * (metrics.maxScrollExtent - metrics.minScrollExtent);
  }

  /// היחס הפיזי שהגלילה אליו מביאה את האגודל ל-[shown], לפי [_shownTopFor].
  /// כך לחיצה מתחת לאגודל מתקדמת בטקסט גם כשההפרש גדול מחצי אגודל.
  double _physicalFromShown(double shown, ScrollMetrics metrics, double space) {
    final now = space > 0 ? (_shownTop / space).clamp(0.0, 1.0) : 0.0;
    final physical = _progress(metrics.pixels, metrics);
    if (shown > now) {
      return physical + (1 - physical) * (shown - now) / (1 - now);
    }
    if (shown < now) return physical * shown / now;
    return physical;
  }

  double _thumbPositionFromTrack(double dy, double height) =>
      (dy / height - _thumbHeight / 2).clamp(0.0, 1 - _thumbHeight);

  bool _isOutsideThumb(double dy, double height) =>
      dy < height * _thumbPosition ||
      dy > height * (_thumbPosition + _thumbHeight);

  void _beginNavigation() {
    if (_navigationStarted) return;
    _navigationStarted = true;
    widget.onNavigationStart?.call();
    widget.scrollController.listController?.cancelPositioning();
  }

  void _jumpToTrackPosition(double dy, double height, [Offset? pointer]) {
    if (height <= 0 || !_canScroll) return;
    _beginNavigation();
    setState(() => _thumbPosition = _thumbPositionFromTrack(dy, height));
    final target = _targetFromThumbPosition(_thumbPosition);
    _jumpToPixels(target);
    if (pointer != null) _showLabel(target, pointer);
  }

  void _jumpToPixels(double target) {
    _lastDragFrame = SchedulerBinding.instance.currentSystemFrameTimeStamp;
    final position = _position;
    if (position == null) return;
    position.jumpTo(
      target.clamp(position.minScrollExtent, position.maxScrollExtent),
    );
  }

  double _targetFromDragDelta(double delta) {
    final metrics = _position ?? _metrics!;
    return (metrics.pixels + delta).clamp(
      metrics.minScrollExtent,
      metrics.maxScrollExtent,
    );
  }

  void _requestDragJump(double delta) {
    // תנועה יחסית נשמרת גם אם תיקון עיגון משנה את הפיקסלים עד הציור.
    final target = _targetFromDragDelta(delta);
    if (target == _position?.pixels) {
      _cancelPendingDrag();
      return;
    }
    if (_lastDragFrame !=
        SchedulerBinding.instance.currentSystemFrameTimeStamp) {
      _cancelPendingDrag();
      _jumpToPixels(target);
      return;
    }
    _pendingDragDelta = target - (_position?.pixels ?? _metrics!.pixels);
    _dragFrameCallback ??= SchedulerBinding.instance.scheduleFrameCallback((_) {
      _dragFrameCallback = null;
      final pending = _pendingDragDelta;
      _pendingDragDelta = null;
      if (mounted && pending != null) {
        _jumpToPixels(_targetFromDragDelta(pending));
      }
    });
  }

  void _cancelPendingDrag() {
    final callback = _dragFrameCallback;
    if (callback != null) {
      SchedulerBinding.instance.cancelFrameCallbackWithId(callback);
    }
    _dragFrameCallback = null;
    _pendingDragDelta = null;
  }

  void _onDragUpdate(double delta, double trackHeight, Offset pointer) {
    if (!_canScroll) return;
    final metrics = _position ?? _metrics!;
    final thumbTravel = (1 - _thumbHeight) * trackHeight;
    if (thumbTravel <= 0) return;
    // היחס המלא מצמיד את האגודל לסמן, אך בספר ארוך פיקסל בו שווה כמה מסכים
    // והטקסט שביניהם מדולג. לכן פיקסל גרירה מזיז לכל היותר רבע מסך;
    // למקום רחוק מגיעים בלחיצה על המסילה.
    final pixelsPerDragPixel = math.min(
      (metrics.maxScrollExtent - metrics.minScrollExtent) / thumbTravel,
      metrics.viewportDimension / 4,
    );
    final pending =
        (_pendingDragDelta ?? 0) +
        delta *
            pixelsPerDragPixel *
            (metrics.axisDirection == AxisDirection.up ? -1 : 1);
    _dragPointer = pointer;
    final pixels = metrics.pixels;
    _requestDragJump(pending);
    // כשהקפיצה ממתינה לפריים הבא, רק מיקום התווית ליד הסמן משתנה.
    if (pixels == metrics.pixels) _showLabel(pixels, pointer);
  }

  void _onDragEnd({bool canceled = false}) {
    final pending = _pendingDragDelta;
    _cancelPendingDrag();
    if (!canceled && pending != null) {
      _jumpToPixels(_targetFromDragDelta(pending));
    }
    if (_isDragging) setState(() => _isDragging = false);
    _hideLabel();
    _updateScrollPosition();
  }

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (_canScroll)
        SizedBox(
          width: _trackWidth,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final height = constraints.maxHeight;
              return MouseRegion(
                onHover: widget.labelForIndex == null
                    ? null
                    : (event) {
                        if (height <= 0) return;
                        _showLabel(
                          _targetFromThumbPosition(
                            _thumbPositionFromTrack(
                              event.localPosition.dy,
                              height,
                            ),
                          ),
                          event.position,
                        );
                      },
                onExit: (_) {
                  if (!_isDragging) _hideLabel();
                },
                child: Listener(
                  onPointerCancel: (_) => _onDragEnd(canceled: true),
                  onPointerDown: (_) {
                    if (!_isDragging) {
                      _navigationStarted = false;
                      _lastDragFrame = null;
                    }
                  },
                  child: GestureDetector(
                    key: ScrollablePositionedListScrollbar.trackKey,
                    behavior: HitTestBehavior.opaque,
                    supportedDevices: kScrollbarDragDevices,
                    dragStartBehavior: DragStartBehavior.down,
                    onVerticalDragStart: (details) {
                      _beginNavigation();
                      setState(() => _isDragging = true);
                      if (_isOutsideThumb(details.localPosition.dy, height)) {
                        _jumpToTrackPosition(
                          details.localPosition.dy,
                          height,
                          details.globalPosition,
                        );
                      }
                    },
                    onVerticalDragUpdate: (details) {
                      if (height > 0) {
                        _onDragUpdate(
                          details.delta.dy,
                          height,
                          details.globalPosition,
                        );
                      }
                    },
                    onVerticalDragEnd: (_) => _onDragEnd(),
                    onVerticalDragCancel: () => _onDragEnd(canceled: true),
                    onTapDown: (details) {
                      if (_isOutsideThumb(details.localPosition.dy, height)) {
                        _jumpToTrackPosition(details.localPosition.dy, height);
                      }
                    },
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        PositionedDirectional(
                          top: height * _thumbPosition,
                          start: _edgeGap,
                          end: _contentGap,
                          height: height * _thumbHeight,
                          child: Container(
                            key: ScrollablePositionedListScrollbar.thumbKey,
                            decoration: BoxDecoration(
                              color: AppSurfaces.scrollbarThumb(
                                Theme.of(context).colorScheme,
                                isDragging: _isDragging,
                              ),
                              borderRadius: AppTokens.borderRadiusAll,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      Expanded(
        child: NotificationListener<ScrollMetricsNotification>(
          onNotification: _onScrollMetrics,
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(
                context,
              ).copyWith(scrollbars: false),
              child: widget.child,
            ),
          ),
        ),
      ),
    ],
  );
}
