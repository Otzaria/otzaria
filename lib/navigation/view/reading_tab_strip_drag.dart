part of 'reading_tab_strip.dart';

class _TabDragSession {
  int? pointer;
  PointerDeviceKind? kind;
}

class _TouchTabDraggable extends LongPressDraggable<OpenedTab> {
  const _TouchTabDraggable({
    required this.session,
    required this.startGatedDrag,
    required this.onMenu,
    required super.child,
    required super.feedback,
    required super.data,
    required super.dragAnchorStrategy,
    required super.childWhenDragging,
    required super.onDragStarted,
    required super.onDragEnd,
    required super.onDraggableCanceled,
  });

  final _TabDragSession session;
  final Drag? Function(GestureMultiDragStartCallback start, Offset position)
  startGatedDrag;
  final ValueChanged<Offset> onMenu;

  @override
  DelayedMultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) {
    final recognizer = _TouchTabRecognizer(session);
    Drag? startDrag(Offset position) {
      final drag = startGatedDrag(onStart, position);
      if (drag == null) return null;
      unawaited(HapticFeedback.selectionClick());
      return drag;
    }

    recognizer.onStart = (position) {
      final kind = recognizer.pointerKind;
      return switch (kind) {
        PointerDeviceKind.touch ||
        PointerDeviceKind.stylus ||
        PointerDeviceKind.invertedStylus => _HeldTabPress(
          origin: position,
          slop: computeHitSlop(kind, recognizer.gestureSettings),
          onStart: startDrag,
          onMenu: onMenu,
        ),
        _ => startDrag(position),
      };
    };
    return recognizer;
  }
}

class _TouchTabRecognizer extends DelayedMultiDragGestureRecognizer
    with _SingleTabDragPointer {
  _TouchTabRecognizer(this.session);

  @override
  final _TabDragSession session;
  PointerDeviceKind get pointerKind => getKindForPointer(_pointer!);
}

/// לכל רצועה מצביע אחד, גם כשמשלבים עכבר ומגע.
mixin _SingleTabDragPointer on MultiDragGestureRecognizer {
  _TabDragSession get session;
  int? _pointer;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      session.pointer == null && super.isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _pointer = event.pointer;
    session.pointer = event.pointer;
    session.kind = event.kind;
    GestureBinding.instance.pointerRouter.addRoute(event.pointer, _endPointer);
    super.addAllowedPointer(event);
  }

  void _endPointer(PointerEvent event) {
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      _releasePointer();
    }
  }

  void _releasePointer() {
    final pointer = _pointer;
    if (pointer == null) return;
    GestureBinding.instance.pointerRouter.removeRoute(pointer, _endPointer);
    _pointer = null;
    session.pointer = null;
    session.kind = null;
  }

  @override
  void rejectGesture(int pointer) {
    if (pointer == _pointer) _releasePointer();
    super.rejectGesture(pointer);
  }

  @override
  void dispose() {
    _releasePointer();
    super.dispose();
  }
}

/// לאחר לחיצה ארוכה מתחיל משוב גרירה רק כשיש תזוזה מעבר לסף.
class _HeldTabPress extends Drag {
  _HeldTabPress({
    required this.origin,
    required this.slop,
    required this.onStart,
    required this.onMenu,
  });

  final Offset origin;
  final double slop;
  final GestureMultiDragStartCallback onStart;
  final ValueChanged<Offset> onMenu;
  Offset _pendingDelta = Offset.zero;
  Drag? _drag;
  bool _moved = false;

  @override
  void update(DragUpdateDetails details) {
    if (!_moved) {
      _pendingDelta += details.delta;
      if (_pendingDelta.distance <= slop) return;
      _moved = true;
      _drag = onStart(origin);
      details = DragUpdateDetails(
        sourceTimeStamp: details.sourceTimeStamp,
        globalPosition: origin + _pendingDelta,
        delta: _pendingDelta,
      );
    }
    _drag?.update(details);
  }

  @override
  void end(DragEndDetails details) {
    if (_moved) {
      _drag?.end(details);
    } else {
      onMenu(origin + _pendingDelta);
    }
  }

  @override
  void cancel() => _drag?.cancel();
}

/// במגע ברצועה נגללת מתחילים לרוחב ציר הגלילה; אחרי ההתחלה גוררים בחופשיות.
class _ScrollAwareDraggable extends Draggable<OpenedTab> {
  const _ScrollAwareDraggable({
    super.affinity,
    required this.session,
    required this.onShortMouseGesture,
    required this.startGatedDrag,
    required super.child,
    required super.feedback,
    super.data,
    super.childWhenDragging,
    super.dragAnchorStrategy,
    super.onDragStarted,
    super.onDragEnd,
    super.onDraggableCanceled,
  });

  final Drag? Function(GestureMultiDragStartCallback start, Offset position)
  startGatedDrag;

  final _TabDragSession session;
  final ValueChanged<int> onShortMouseGesture;

  @override
  MultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) {
    Drag? gated(Offset position) => startGatedDrag(onStart, position);

    return _TabDragRecognizer(affinity, session, onShortMouseGesture)
      ..onStart = gated;
  }
}

/// מחזיק גרירה של כרטיסיה ברצועה עד שהיא נמשכת ממנה באמת (#7121).
///
/// כמו בכרום: רק סמן שהתרחק מהרצועה יותר מ-[kTabTearOutDistance] ונשאר
/// רחוק [kTabTearOutDelay] מוציא את הגרירה מהרצועה — לתצוגה הצפה, לפיצול
/// או לחלון חדש. עד אז הגרירה מקבלת מיקום שהוצמד לגבולות הרצועה, ולכן
/// הרצועה נשארת יעד ההפלה והכרטיסיה ממשיכה לעקוב אחרי הסמן לאורכה.
class _TearOutGate extends Drag {
  _TearOutGate(this._drag, Offset origin, this._bounds, this._onTearOutChanged)
    : _pointer = origin,
      _fed = origin;

  final Drag _drag;
  final Rect? Function() _bounds;
  final ValueChanged<bool>? _onTearOutChanged;

  /// מיקום הסמן האמיתי, ומה שהועבר לגרירה עצמה.
  Offset _pointer;
  Offset _fed;
  bool _tornOut = false;
  Timer? _timer;

  void _setTornOut(bool tornOut) {
    if (_tornOut == tornOut) return;
    _tornOut = tornOut;
    _onTearOutChanged?.call(tornOut);
  }

  @override
  void update(DragUpdateDetails details) {
    // כמו בגרירה עצמה: לפי התזוזה, כי בעדכון הראשון אחרי סף התנועה
    // globalPosition הוא עדיין נקודת ההתחלה.
    _pointer += details.delta;
    final bounds = _bounds();
    if (bounds == null) return _feed(_pointer, details.sourceTimeStamp);

    final dx = math.max(bounds.left - _pointer.dx, _pointer.dx - bounds.right);
    final dy = math.max(bounds.top - _pointer.dy, _pointer.dy - bounds.bottom);
    final distance = Offset(math.max(dx, 0), math.max(dy, 0)).distance;
    // חזרה לרצועה עצמה מחייבת משיכה חדשה כדי לצאת שוב.
    if (distance == 0 || (!_tornOut && distance <= kTabTearOutDistance)) {
      _setTornOut(false);
      _timer?.cancel();
      _timer = null;
    } else if (!_tornOut) {
      _timer ??= Timer(kTabTearOutDelay, _tearOut);
    }

    if (_tornOut) return _feed(_pointer, details.sourceTimeStamp);
    // הקצה הימני והתחתון אינם חלק מהמלבן בבדיקת הפגיעה.
    final inner = bounds.deflate(0.5);
    _feed(
      Offset(
        _pointer.dx.clamp(inner.left, inner.right),
        _pointer.dy.clamp(inner.top, inner.bottom),
      ),
      details.sourceTimeStamp,
    );
  }

  /// הסמן נשאר רחוק מספיק זמן — גם בלי תזוזה נוספת.
  void _tearOut() {
    _timer = null;
    _setTornOut(true);
    _feed(_pointer, null);
  }

  void _feed(Offset position, Duration? timeStamp) {
    if (position == _fed) return;
    final delta = position - _fed;
    _fed = position;
    _drag.update(
      DragUpdateDetails(
        sourceTimeStamp: timeStamp,
        globalPosition: position,
        delta: delta,
      ),
    );
  }

  @override
  void end(DragEndDetails details) {
    _timer?.cancel();
    _drag.end(details);
  }

  @override
  void cancel() {
    _timer?.cancel();
    _setTornOut(false);
    _drag.cancel();
  }
}

/// עכבר: סף התחלה של כרום. מגע ברצועה נגללת: לפי ציר הגלילה.
class _TabDragRecognizer extends ImmediateMultiDragGestureRecognizer
    with _SingleTabDragPointer {
  _TabDragRecognizer(this.axis, this.session, this.onShortMouseGesture);

  final Axis? axis;
  @override
  final _TabDragSession session;
  final ValueChanged<int> onShortMouseGesture;

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) {
    if (event.kind == PointerDeviceKind.mouse) {
      return _MousePointerState(event, gestureSettings, onShortMouseGesture);
    }
    final axis = this.axis;
    if (axis == null ||
        (event.kind != PointerDeviceKind.touch &&
            event.kind != PointerDeviceKind.stylus &&
            event.kind != PointerDeviceKind.invertedStylus)) {
      return super.createNewPointerState(event);
    }
    return _TouchAxisPointerState(
      event.position,
      event.kind,
      gestureSettings,
      axis,
    );
  }
}

/// זוכה מוקדם כדי לחסום את גרירת החלון, אך מתחיל לגרור רק אחרי הסף.
class _MousePointerState extends MultiDragPointerState {
  _MousePointerState(
    PointerDownEvent event,
    DeviceGestureSettings? settings,
    this._onShortMouseGesture,
  ) : _pointer = event.pointer,
      super(event.position, event.kind, settings) {
    // נרשם לפני המזהה עצמו, ולכן מקבל את השחרור לפניו.
    GestureBinding.instance.pointerRouter.addRoute(_pointer, _beforeRelease);
  }

  final int _pointer;
  final ValueChanged<int> _onShortMouseGesture;
  GestureMultiDragStartCallback? _starter;

  @override
  void checkForResolutionAfterMove() {
    if (_starter == null) {
      if (pendingDelta!.distance > computeHitSlop(kind, gestureSettings)) {
        resolve(GestureDisposition.accepted);
      }
    } else if (pendingDelta!.distance > _kMouseDragStartDistance) {
      _start();
    }
  }

  @override
  void accepted(GestureMultiDragStartCallback starter) {
    _starter = starter;
    if (pendingDelta!.distance > _kMouseDragStartDistance) _start();
  }

  void _beforeRelease(PointerEvent event) {
    if (event is PointerUpEvent && _starter != null) {
      _onShortMouseGesture(_pointer);
    }
  }

  void _start() {
    final starter = _starter!;
    _starter = null;
    starter(initialPosition);
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeRoute(_pointer, _beforeRelease);
    super.dispose();
  }
}

class _TouchAxisPointerState extends MultiDragPointerState {
  _TouchAxisPointerState(
    super.initialPosition,
    super.kind,
    super.gestureSettings,
    this.axis,
  );

  final Axis axis;

  @override
  void checkForResolutionAfterMove() {
    final delta = pendingDelta!;
    final along = (axis == Axis.horizontal ? delta.dx : delta.dy).abs();
    final across = (axis == Axis.horizontal ? delta.dy : delta.dx).abs();
    if (math.max(along, across) <= computeHitSlop(kind, gestureSettings)) {
      return;
    }
    // החלקה אלכסונית שרובה לאורך הרצועה שייכת לגלילה.
    resolve(
      along > across
          ? GestureDisposition.accepted
          : GestureDisposition.rejected,
    );
  }

  @override
  void accepted(GestureMultiDragStartCallback starter) =>
      starter(initialPosition);
}

/// הכרטיסיה הצפה תחת הסמן בזמן גרירה — **עם התוכן שלה**.
///
/// ## למה לא רק ראש הכרטיסיה
///
/// עד כה נגרר ראש הכרטיסיה לבדו, וזה הפער שהמשתמש תיאר: "נגרר רק ראש
/// הכרטיסייה, ואני מעוניין שיגרר כל תוכן הכרטיסייה". מה שנגרר עכשיו הוא
/// מוק מוקטן של החלון — הכרטיסיה בראש, והתוכן שלה מתחתיה.
///
/// ⚠️ **מוקטן ולא בגודל אמיתי**, ורק כאן. סידור כרטיסיות בתוך הרצועה הוא
/// מחווה מקומית, ותצוגה בגודל חלון הייתה מכסה את התוכנה בזמן שהמשתמש
/// מנסה לראות לאן הכרטיסיה נכנסת. בגרירה **החוצה** התצוגה הנייטיבית כן
/// בגודל אמיתי — שם היא מוק של החלון שעומד להיפתח.
///
/// ⚠️ התוכן מגיע **אחרי** תחילת הגרירה, כי הצילום אסינכרוני. עד שהוא
/// מגיע מוצג ראש הכרטיסיה לבדו — כלומר ההתנהגות הקודמת, ולא רגע ריק.
///
/// מוצגת ב-[Overlay] ולכן אינה יורשת את ערכת הנושא ואת שכבת ה-[Material]
/// של הרצועה — בלי העטיפה המפורשת הצבעים נופלים לברירות מחדל.
class _TabDragFeedback extends StatelessWidget {
  final double? width;
  final double? height;

  /// רקע רצועת הכרטיסיות — הרקע שמאחורי הכרטיסיה במוק.
  final Color stripColor;

  /// צילום אזור התוכן, כשהוא מוכן.
  final ValueListenable<ui.Image?> contentImage;

  final Widget child;

  const _TabDragFeedback({
    required this.width,
    this.height,
    required this.stripColor,
    required this.contentImage,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // ⚠️ ה-`feedback` מצויר ב-Overlay ולכן אינו יורש את ה-`Theme` של הרצועה.
    // הכיווניות **כן** נורשת, ולכן אין צורך לעטוף בה.
    return Theme(
      data: theme,
      // העוגן הוא נקודת המצביע, ולכן התצוגה מוזזת כדי לרחף סביבו.
      child: ValueListenableBuilder<ui.Image?>(
        valueListenable: contentImage,
        builder: (context, content, _) => FractionalTranslation(
          // ⚠️ המוק יורד **מתחת** לסמן, ורק הוא. ראש הכרטיסיה לבדו
          // ממורכז על הסמן כמו קודם, אבל מוק בגובה 170 שממורכז עליו
          // מכסה את הכרטיסיות שמימין ומשמאל — בדיוק אותן כרטיסיות
          // שהמשתמש צריך לראות זזות כדי לדעת לאן הנגררת נכנסת.
          translation: content == null
              ? const Offset(-0.5, -0.5)
              : const Offset(-0.5, 0),
          child: Material(
            color: content == null
                ? theme.colorScheme.surfaceContainerHigh
                : stripColor,
            elevation: AppTokens.elevation2,
            shadowColor: AppShadows.color(theme.colorScheme),
            borderRadius: AppTokens.borderRadiusAll,
            clipBehavior: Clip.antiAlias,
            child: content == null
                ? SizedBox(width: width, height: height, child: child)
                : _MiniWindow(content: content, tabWidth: width, tab: child),
          ),
        ),
      ),
    );
  }
}

/// מוק מוקטן של החלון: הכרטיסיה בראש, וצילום התוכן מתחתיה.
class _MiniWindow extends StatelessWidget {
  const _MiniWindow({
    required this.content,
    required this.tabWidth,
    required this.tab,
  });

  final ui.Image content;
  final double? tabWidth;
  final Widget tab;

  @override
  Widget build(BuildContext context) {
    // ⚠️ הגובה נגזר מיחס אזור התוכן, כדי שהמוק ייראה כמו החלון ולא כמו
    // מלבן שרירותי. תקרה נפרדת מונעת מוק ארוך במסך גבוה-וצר.
    final aspect = content.height / content.width;
    final contentHeight = math.min(
      kMiniPreviewWidth * aspect,
      kMiniPreviewMaxHeight,
    );
    return SizedBox(
      width: kMiniPreviewWidth,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ⚠️ הכרטיסיה כווידג'ט אמיתי ולא כתמונה: כאן היא מוצגת בגודלה
          // הלוגי, וצילום שהוקטן לצורך הערוץ היה נראה מטושטש דווקא
          // במקום שבו המשתמש מסתכל.
          SizedBox(
            width: tabWidth == null
                ? null
                : math.min(tabWidth!, kMiniPreviewWidth),
            child: tab,
          ),
          SizedBox(
            width: kMiniPreviewWidth,
            height: contentHeight,
            child: RawImage(
              image: content,
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
            ),
          ),
        ],
      ),
    );
  }
}

/// כרטיסיה מהרצועה שנגררת מעליה: מקומה המקורי [from], המקום שתנחת בו
/// [to] (אחרי הסרה), ומיקום הסמן [flow] לאורך הרצועה בכיוון הקריאה.
class _InStripDrag {
  const _InStripDrag({
    required this.tab,
    required this.from,
    required this.to,
    required this.flow,
    required this.offset,
    required this.geometry,
  });

  final OpenedTab tab;
  final int from;
  final int to;
  final double flow;
  final Offset offset;
  final _TabStripGeometry geometry;
}
