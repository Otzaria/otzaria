import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/theme_exports.dart';

/// החזקה על הידית לפני שהגרירה מתחילה, בעכבר ובמגע.
const reorderHandleHold = Duration(milliseconds: 50);

/// שורה שהידית שלה עומדת ברווח [gutter] שלפני השורה, בצד ההתחלה, מחוץ
/// לרקע של השורה, כך שהאייקון, השם והרקע נשארים במקומם. אזור הלחיצה של
/// הידית ([handleWidth]) מתחיל בקצה הרשימה ונכנס מעט לתוך השורה. לחיצה,
/// ריחוף ותפריט על הידית מגיעים גם לשורה, והגרירה זוכה רק כשזזים.
class ReorderHandleRow extends Stack {
  ReorderHandleRow({
    super.key,
    required Widget row,
    required Widget handle,
    required this.gutter,
    required double handleWidth,
  }) : super(
         children: [
           Padding(
             padding: EdgeInsetsDirectional.only(start: gutter),
             child: row,
           ),
           PositionedDirectional(
             start: 0,
             top: 0,
             bottom: 0,
             width: handleWidth,
             child: handle,
           ),
         ],
       );

  final double gutter;

  @override
  RenderStack createRenderObject(BuildContext context) => _RenderHandleRow(
    textDirection: Directionality.of(context),
    gutter: gutter,
  );

  @override
  void updateRenderObject(BuildContext context, RenderStack renderObject) {
    super.updateRenderObject(context, renderObject);
    (renderObject as _RenderHandleRow).gutter = gutter;
  }
}

class _RenderHandleRow extends RenderStack {
  _RenderHandleRow({super.textDirection, required this.gutter});

  double gutter;

  /// כל השכבות מקבלות את הלחיצה, ולא רק העליונה. לחיצה ברווח שלפני השורה
  /// נמסרת לשורה בקצה שלה, כדי שגם שם היא תהיה בריחוף ותקבל לחיצות.
  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    var hit = false;
    var child = lastChild;
    while (child != null) {
      final current = child;
      final parentData = current.parentData! as StackParentData;
      final at = parentData.previousSibling == null
          ? _intoRow(position)
          : position;
      hit =
          result.addWithPaintOffset(
            offset: parentData.offset,
            position: at,
            hitTest: (result, transformed) =>
                current.hitTest(result, position: transformed),
          ) ||
          hit;
      child = parentData.previousSibling;
    }
    return hit;
  }

  Offset _intoRow(Offset position) => switch (textDirection!) {
    TextDirection.rtl when position.dx >= size.width - gutter => Offset(
      size.width - gutter - 1,
      position.dy,
    ),
    TextDirection.ltr when position.dx < gutter => Offset(
      gutter,
      position.dy,
    ),
    _ => position,
  };
}

/// שש נקודות לגרירת שורה למקום אחר, בתיבה של [AppTokens.iconSM] במרחק
/// [dotsStart] מצד ההתחלה. הדיו (‎6.7 פיקסלים) באמצע התיבה, כך שבתוכה נשאר
/// רווח של כ-4.7 מכל צד. אזור הלחיצה מתחיל בקצה, גם לפני התיבה.
/// הנקודות על הרקע של הלוח ולא על הרקע של השורה, ולכן הצבע לא תלוי בשורה
/// הנבחרת: outline, בניגודיות של 3:1 לפחות, ובריחוף onSurfaceVariant.
class ReorderHandle<T extends Object> extends StatefulWidget {
  const ReorderHandle({
    super.key,
    required this.data,
    required this.feedback,
    this.dotsStart = 0,
    this.autoScroll,
  });

  final T data;
  final Widget feedback;
  final double dotsStart;

  /// גלילת הרשימה כשהגרירה מגיעה לקצה שלה. משותף לכל הידיות של הרשימה.
  final ReorderAutoScroll? autoScroll;

  @override
  State<ReorderHandle<T>> createState() => _ReorderHandleState<T>();
}

class _ReorderHandleState<T extends Object> extends State<ReorderHandle<T>> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return _HeldDraggable<T>(
      data: widget.data,
      feedback: widget.feedback,
      autoScroll: widget.autoScroll,
      onDragStarted: () => widget.autoScroll?._start(context),
      child: Tooltip(
        message: context.settingsText('גרור ושחרר לשינוי סדר'),
        child: MouseRegion(
          cursor: SystemMouseCursors.grab,
          hitTestBehavior: HitTestBehavior.opaque,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: EdgeInsetsDirectional.only(start: widget.dotsStart),
              child: Icon(
                FluentIcons.re_order_dots_vertical_24_regular,
                size: AppTokens.iconSM,
                color: _hovered ? cs.onSurfaceVariant : cs.outline,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// גרירה שמתחילה אחרי [reorderHandleHold]. תזוזה שקדמה לזמן הזה לא הולכת
/// לאיבוד: הגרירה מתחילה כשהזמן עובר, עם כל המרחק שכבר עבר. לחיצה בלי
/// תזוזה אינה גוררת, ונשארת לשורה.
class _HeldDraggable<T extends Object> extends Draggable<T> {
  const _HeldDraggable({
    required super.data,
    required super.feedback,
    required super.child,
    required this.autoScroll,
    super.onDragStarted,
  }) : super(
         dragAnchorStrategy: pointerDragAnchorStrategy,
         maxSimultaneousDrags: 1,
         hitTestBehavior: HitTestBehavior.opaque,
       );

  final ReorderAutoScroll? autoScroll;

  @override
  MultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) => _HeldDragRecognizer()
    ..onStart = autoScroll == null
        ? onStart
        : (position) => autoScroll!._wrap(onStart(position));
}

/// גלילה של הרשימה כשהסמן נגרר אל הקצה העליון או התחתון שלה, בתוך שורה
/// אחת מהקצה: מהירה יותר ככל שהסמן קרוב יותר לקצה, עד 1000 פיקסלים בשנייה.
/// נעצרת מיד כשהסמן יוצא מהאזור, בסוף הגרירה ובקצות הרשימה. חי ברשימה ולא
/// בשורה: השורה שממנה התחילה הגרירה יכולה לצאת מהמסך בגלילה ולהיהרס.
///
/// לא EdgeDraggingAutoScroller: הוא גולל ב-animateTo, ובזמן כזה ה-Scrollable
/// מתעלם מלחיצות בתוכן, כך שאי אפשר למצוא את השורה שמתחת לסמן והקו נעלם.
/// כאן כל פריים הוא jumpTo.
class ReorderAutoScroll {
  static const double _maxSpeed = 1000;

  ScrollableState? _scrollable;
  _RetargetingDrag? _drag;
  double _zone = 0;
  Offset? _pointer;
  bool _ticking = false;
  bool _retargetPending = false;
  Duration? _lastTick;

  void _start(BuildContext context) {
    stop();
    final scrollable = Scrollable.maybeOf(context);
    if (scrollable == null) return;
    _zone = context.size?.height ?? 0;
    _scrollable = scrollable..position.addListener(_retarget);
  }

  Drag? _wrap(Drag? drag) => drag == null || _scrollable == null
      ? drag
      : _drag = _RetargetingDrag(drag, this);

  void _update(Offset pointer) {
    _pointer = pointer;
    if (_ticking || _speed() == 0) return;
    _ticking = true;
    _lastTick = null;
    SchedulerBinding.instance.scheduleFrameCallback(_tick);
  }

  /// פיקסלים לשנייה: שלילי למעלה, חיובי למטה, 0 מחוץ לאזור או בקצה הרשימה.
  double _speed() {
    final scrollable = _scrollable;
    final pointer = _pointer;
    final box = scrollable?.context.findRenderObject();
    if (scrollable == null ||
        pointer == null ||
        box is! RenderBox ||
        !box.hasSize ||
        _zone <= 0) {
      return 0;
    }
    final local = box.globalToLocal(pointer);
    if (!(Offset.zero & box.size).contains(local)) return 0;
    final position = scrollable.position;
    final up = (_zone - local.dy).clamp(0.0, _zone);
    final down = (local.dy - (box.size.height - _zone)).clamp(0.0, _zone);
    if (up > 0 && position.pixels > position.minScrollExtent) {
      return -_maxSpeed * up / _zone;
    }
    if (down > 0 && position.pixels < position.maxScrollExtent) {
      return _maxSpeed * down / _zone;
    }
    return 0;
  }

  void _tick(Duration now) {
    _ticking = false;
    final speed = _speed();
    if (speed == 0) return;
    final last = _lastTick;
    _lastTick = now;
    if (last != null) {
      final position = _scrollable!.position;
      final seconds =
          (now - last).inMicroseconds / Duration.microsecondsPerSecond;
      position.jumpTo(
        (position.pixels + speed * seconds).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
    }
    _ticking = true;
    SchedulerBinding.instance.scheduleFrameCallback(_tick);
  }

  /// גלילה (אוטומטית או בגלגלת) מזיזה שורה אחרת אל מתחת לסמן שעומד במקום,
  /// ויעד הגרירה נבדק מחדש רק בתזוזה. לכן התזוזה האחרונה נשלחת שוב, אחרי
  /// שהשורות קיבלו את מקומן החדש בפריים.
  void _retarget() {
    if (_retargetPending) return;
    _retargetPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _retargetPending = false;
      final pointer = _pointer;
      if (pointer != null) {
        _drag?._inner.update(DragUpdateDetails(globalPosition: pointer));
      }
    });
  }

  void stop() {
    _scrollable?.position.removeListener(_retarget);
    _scrollable = null;
    _drag = null;
    _pointer = null;
  }
}

class _RetargetingDrag implements Drag {
  _RetargetingDrag(this._inner, this._owner);

  final Drag _inner;
  final ReorderAutoScroll _owner;

  @override
  void update(DragUpdateDetails details) {
    _inner.update(details);
    if (identical(_owner._drag, this)) _owner._update(details.globalPosition);
  }

  @override
  void end(DragEndDetails details) {
    _stop();
    _inner.end(details);
  }

  @override
  void cancel() {
    _stop();
    _inner.cancel();
  }

  void _stop() {
    if (identical(_owner._drag, this)) _owner.stop();
  }
}

class _HeldDragRecognizer extends MultiDragGestureRecognizer {
  _HeldDragRecognizer() : super(debugOwner: null);

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) =>
      _HeldPointerState(event.position, event.kind, gestureSettings);

  @override
  String get debugDescription => 'held multidrag';
}

class _HeldPointerState extends MultiDragPointerState {
  _HeldPointerState(super.initialPosition, super.kind, super.gestureSettings) {
    _timer = Timer(reorderHandleHold, () {
      _timer = null;
      _maybeStart();
    });
  }

  Timer? _timer;
  GestureMultiDragStartCallback? _starter;

  void _maybeStart() {
    final delta = pendingDelta;
    if (_timer != null ||
        delta == null ||
        delta.distance <= computeHitSlop(kind, gestureSettings)) {
      return;
    }
    final starter = _starter;
    if (starter == null) {
      resolve(GestureDisposition.accepted);
    } else {
      _starter = null;
      starter(initialPosition);
    }
  }

  @override
  void accepted(GestureMultiDragStartCallback starter) {
    _starter = starter;
    _maybeStart();
  }

  @override
  void checkForResolutionAfterMove() => _maybeStart();

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}
