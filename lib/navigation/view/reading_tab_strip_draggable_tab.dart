part of 'reading_tab_strip.dart';

/// כרטיסיה בודדת ברצועה, ניתנת לגרירה.
class _DraggableTab extends StatefulWidget {
  final OpenedTab tab;
  final Axis axis;
  final double extent;
  final double? crossExtent;
  final bool requireLongPress;

  /// כרטיסיה יחידה נגררת רק לפי [ReadingTabStrip.singleTabDraggable].
  final bool draggable;
  final _TabDragSession touchDrag;
  final ValueChanged<int> onShortMouseGesture;
  final Axis? touchDragAffinity;

  /// רקע הרצועה — ראו [ReadingTabStrip.stripColor].
  final Color stripColor;

  /// גרירה בתוך הרצועה — ראו `_ReadingTabStripState._inStrip`.
  final ValueListenable<_InStripDrag?> inStrip;

  /// גבולות הרצועה — ראו [_TearOutGate].
  final Rect? Function() tearOutBounds;
  final void Function(bool outside, Object session)? onTearOutChanged;

  final void Function(OpenedTab tab, PointerDownEvent event)? onPointerDown;

  /// נקרא כשמתחילה גרירה מהכרטיסיה הזו, עם דרך לבטל אותה.
  final void Function(VoidCallback cancelDrag, Object session)? onDragStarted;

  /// נקרא כשמוק החלון מוכן — **אחרי** [onDragStarted].
  ///
  /// ⚠️ שני קולבקים ולא אחד: הצילום אסינכרוני, ותצוגת הגרירה חייבת להתחיל
  /// מיד. הבעלות על התמונה עוברת למי שמקבל אותה.
  final void Function(TabWindowPreview preview, Object session)? onTabSnapshot;
  final ValueChanged<Object> onDragFinished;

  /// נקרא כשהכרטיסיה שוחררה מחוץ לכל יעד הפלה — ייתכן מחוץ לחלון כולו.
  final ValueChanged<Object>? onDroppedOutside;
  final Widget child;

  const _DraggableTab({
    super.key,
    required this.tab,
    required this.axis,
    required this.extent,
    required this.crossExtent,
    required this.requireLongPress,
    required this.draggable,
    required this.touchDrag,
    required this.onShortMouseGesture,
    required this.touchDragAffinity,
    required this.stripColor,
    required this.inStrip,
    required this.tearOutBounds,
    required this.onTearOutChanged,
    required this.onPointerDown,
    required this.onDragStarted,
    required this.onTabSnapshot,
    required this.onDragFinished,
    required this.onDroppedOutside,
    required this.child,
  });

  @override
  State<_DraggableTab> createState() => _DraggableTabState();
}

class _DraggableTabState extends State<_DraggableTab> {
  /// ⚠️ `RepaintBoundary` פר-כרטיסיה, וזה המחיר של נאמנות.
  ///
  /// שרטוט מחדש של הכרטיסיה בנייטיב אינו יכול להיות זהה — גופן, אייקון
  /// סוג, כפתור X, סימון בחירה — ולכן התצוגה שמחוץ לחלון מקבלת **צילום**
  /// של הכרטיסיה האמיתית. צילום מחייב גבול ציור.
  ///
  /// המחיר מוגבל: הכרטיסיה הנגררת מקבלת שכבה נפרדת ממילא בזמן הגרירה
  /// (`Draggable.feedback`), והרצועה מחזיקה עשרות כרטיסיות לכל היותר.
  final GlobalKey _boundaryKey = GlobalKey();

  /// ⚠️ `toImage` (אסינכרוני) ולא `toImageSync`.
  ///
  /// `toImageSync` היה הבחירה הראשונה, כי `onDragStarted` סינכרוני — והוא
  /// החזיר תמונה **ריקה**: המשתמש ראה כרטיסיה שקופה במקום כרטיסיה. עם
  /// Impeller, ברירת המחדל ב-Flutter 3.47, המסלול הסינכרוני אינו אמין
  /// לקריאה מיידית של הפיקסלים.
  ///
  /// ההמתנה אינה עולה כלום כאן: התצוגה הנייטיבית מופיעה מיד עם שרטוט GDI,
  /// והתמונה מחליפה אותו כשהיא מוכנה.
  Future<ui.Image?> _captureTab(double pixelRatio) async {
    return captureBoundary(_boundaryKey, pixelRatio);
  }

  /// צילום אזור התוכן, לתצוגה המוקטנת שבתוך החלון.
  ///
  /// ⚠️ שדה ולא משתנה מקומי: ה-`feedback` נבנה שוב ושוב בזמן הגרירה,
  /// והוא צריך לקרוא את התמונה כשהיא מגיעה. `ValueNotifier` ולא `setState`
  /// כי ה-feedback חי ב-`Overlay` ואינו תת-עץ של הכרטיסיה.
  final ValueNotifier<ui.Image?> _contentImage = ValueNotifier(null);

  /// מחליף את הצילום ומשחרר את קודמו.
  ///
  /// ⚠️ `ui.Image` מחזיקה זיכרון GPU שאינו נאסף לבד. השמה ישירה
  /// ל-`_contentImage.value` הייתה מדליפה צילום של חלון מלא (~5MB) בכל
  /// גרירה שנייה של אותה כרטיסיה, ועוד אחד בכל גרירה שהסתיימה.
  void _setContentImage(ui.Image? image) {
    final previous = _contentImage.value;
    if (identical(previous, image)) return;
    _contentImage.value = image;
    previous?.dispose();
  }

  @override
  void dispose() {
    if (_dragging) TabDragPointer.kinds[widget.tab] = null;
    EscapeLayers.remove(_cancelOnEscape);
    _setContentImage(null);
    _contentImage.dispose();
    super.dispose();
  }

  /// המצביע בוטל (אובדן לכידה, Esc או מסירה ל-Windows) — הגרירה חוזרת
  /// למקומה ואינה שחרור מחוץ לרצועה.
  bool _pointerCanceled = false;

  /// Esc בזמן גרירה מבטל אותה, כמו בכרום. רק בזמן גרירה: בלעדיה המקש לא
  /// נבלע.
  KeyEventResult _cancelOnEscape(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    _cancelDrag();
    return KeyEventResult.handled;
  }

  /// מבטל את הגרירה של Flutter מבלי שהמשתמש שחרר את הכפתור.
  ///
  /// ⚠️ נדרש כשהגרירה נמסרת ל-Windows (Snap Layouts): מאותו רגע לולאת
  /// ההזזה של המערכת לוכדת את העכבר, ו-Flutter **לא יראה את השחרור** —
  /// כלומר ה-[Draggable] היה נשאר תקוע לנצח, עם הכרטיסיה מעומעמת במקומה.
  ///
  /// ה-cancel מגיע לזירת המחוות ולכן מסתיים דרך `onDraggableCanceled`,
  /// כמו כל גרירה שהתפספסה — אותו מסלול סיום בדיוק.
  void _cancelDrag() {
    final pointer = widget.touchDrag.pointer;
    if (pointer == null) return;
    GestureBinding.instance.cancelPointer(pointer);
  }

  /// האם גרירה פעילה, והאם [_buildPreview] עוד רץ.
  ///
  /// ⚠️ שני דגלים, ולא אחד. הצילום נדרש רק כל עוד ה-`feedback` מוצג, אבל
  /// **שחרורו בסיום הגרירה בזמן שההרכבה עוד קוראת אותו הוא
  /// use-after-dispose**. וזה לא תרחיש תיאורטי: הגרירה מבוטלת מיד כשהיא
  /// נמסרת ל-Windows, וההרכבה אסינכרונית — כלומר הסיום מגיע דווקא באמצע.
  ///
  /// מי שמסיים אחרון משחרר: אם ההרכבה עוד רצה, הסיום מדלג והיא תשחרר.
  bool _dragging = false;
  bool _previewPending = false;
  Object _dragGeneration = Object();

  void _handleDragFinished() {
    if (!_dragging) return;
    _dragging = false;
    TabDragPointer.kinds[widget.tab] = null;
    EscapeLayers.remove(_cancelOnEscape);
    if (mounted && !_previewPending) _setContentImage(null);
    widget.onDragFinished(_dragGeneration);
  }

  void _handleDragStarted() {
    _dragging = true;
    _pointerCanceled = false;
    EscapeLayers.add(_cancelOnEscape);
    _setContentImage(null);
    // ⚠️ מודיעים **מיד**, ובלי להמתין לצילום: התצוגה הנייטיבית מתחילה עם
    // שרטוט GDI כדי שלא יהיה רגע ריק, והתמונה מגיעה בקריאה שנייה.
    final generation = _dragGeneration = Object();
    widget.onDragStarted?.call(() {
      if (_dragging && generation == _dragGeneration) _cancelDrag();
    }, generation);
    _previewPending = true;
    unawaited(_finishPreview(generation));
  }

  Drag? _startGatedDrag(GestureMultiDragStartCallback start, Offset position) {
    TabDragPointer.kinds[widget.tab] = widget.touchDrag.kind;
    final drag = start(position);
    if (drag == null) {
      TabDragPointer.kinds[widget.tab] = null;
      return null;
    }
    final session = _dragGeneration;
    final onTearOutChanged = widget.onTearOutChanged;
    return _TearOutGate(
      drag,
      position,
      widget.tearOutBounds,
      onTearOutChanged == null
          ? null
          : (outside) => onTearOutChanged(outside, session),
    );
  }

  /// עוטף את [_buildPreview] ומשחרר את הצילום אם הגרירה הסתיימה בינתיים.
  Future<void> _finishPreview(Object generation) async {
    try {
      await _buildPreview(generation);
    } finally {
      if (generation == _dragGeneration) {
        _previewPending = false;
        if (mounted && !_dragging) _setContentImage(null);
      }
    }
  }

  /// מצלם את הכרטיסיה הנגררת, או מצייר מוק אם אין לה גבול ציור זמין.
  /// אזור התוכן אינו מקור צילום: הוא מציג תמיד את הכרטיסיה הפעילה.
  Future<ui.Image?> _captureContent(double ratio) async {
    final key = AppWindowKeys.of(context).tabContentBoundaries
        .maybeKeyFor(widget.tab);
    final captured = key == null ? null : await captureBoundary(key, ratio);
    if (captured != null) return captured;
    if (!mounted) return null;

    // המוק נמדד לפי אזור התוכן, ולא לפי החלון הרחב ממנו.
    final contentBox =
        AppWindowKeys.of(context).windowContentBoundary.currentContext
                ?.findRenderObject()
            as RenderBox?;
    final size = contentBox != null && contentBox.hasSize
        ? contentBox.size
        : null;
    if (size == null || size.isEmpty) return null;

    return composeTabContentPlaceholder(
      title: widget.tab.title,
      icon: tabTypeIconData(widget.tab),
      background: widget.stripColor,
      foreground: Theme.of(context).colorScheme.onSurface,
      logicalSize: size,
      captureRatio: ratio,
      rtl: Directionality.of(context) == TextDirection.rtl,
    );
  }

  /// מצלם את הכרטיסיה ואת התוכן שלה, ומרכיב מהם מוק של החלון.
  ///
  /// ## למה שני צילומים ולא צילום של החלון
  ///
  /// צילום החלון היה מראה את **כל** הכרטיסיות הפתוחות, בעוד שהחלון שייפתח
  /// יכיל אחת. ההרכבה מציגה את מה שיהיה שם.
  ///
  /// שתי תוצאות משני הצילומים:
  /// * המוק המלא — לתצוגה הנייטיבית שמחוץ לחלון, בגודל החלון שייפתח.
  /// * צילום התוכן לבדו — לתצוגה המוקטנת שבתוך החלון, שם ראש הכרטיסיה
  ///   מוצג כווידג'ט אמיתי ולא כתמונה.
  Future<void> _buildPreview(Object generation) async {
    final view = View.of(context);
    final dpr = view.devicePixelRatio;
    final logical = view.physicalSize / dpr;
    final ratio = previewCaptureRatio(logical, dpr);

    final content = await _captureContent(ratio);
    if (!mounted || generation != _dragGeneration) {
      content?.dispose();
      return;
    }
    if (content != null) _setContentImage(content);

    final onSnapshot = widget.onTabSnapshot;
    if (onSnapshot == null) return;
    // ⚠️ הגרירה כבר הסתיימה — אין למי להציג את המוק. ההרכבה היא צילום
    // שני, מיזוג ותמונה של ~4.8MB, וגרירה קצרה שילמה את כולם על לא כלום.
    if (!_dragging || generation != _dragGeneration) return;

    final tabHead = await _captureTab(ratio);
    if (tabHead == null) return;
    if (!mounted || content == null || generation != _dragGeneration) {
      tabHead.dispose();
      return;
    }

    final preview = await composeTabWindowPreview(
      tabHead: tabHead,
      content: content,
      stripColor: widget.stripColor,
      devicePixelRatio: dpr,
      captureRatio: ratio,
      rtl: Directionality.of(context) == TextDirection.rtl,
    );
    tabHead.dispose();
    if (preview == null) return;
    // מונע ממוק מאוחר להישלח לגרירה שכבר הסתיימה או הוחלפה.
    if (!mounted || !_dragging || generation != _dragGeneration) {
      preview.image.dispose();
      return;
    }
    onSnapshot(preview, generation);
  }

  @override
  Widget build(BuildContext context) {
    // ⚠️ הגבול עוטף את הכרטיסיה שברצועה, ולא את ה-feedback: ה-feedback
    // קיים רק בזמן הגרירה, והצילום נדרש **ברגע** שהיא מתחילה.
    final child = RepaintBoundary(
      key: _boundaryKey,
      child: widget.requireLongPress && widget.draggable
          ? ContextMenuLongPressOwner(child: widget.child)
          : widget.child,
    );

    if (!widget.draggable) return child;

    // הכרטיסיה נשארת במקומה מעומעמת ולא נעלמת: היעלמותה הייתה משנה את חלוקת
    // המידות באמצע הגרירה ומזיזה את שאר הכרטיסיות תחת הסמן.
    // בתוך הרצועה הכרטיסיה עצמה היא שנגררת, ולכן היא מוצגת במלואה.
    final placeholder = ValueListenableBuilder<_InStripDrag?>(
      valueListenable: widget.inStrip,
      builder: (context, drag, child) => Opacity(
        opacity: identical(drag?.tab, widget.tab) ? 1 : _kDraggingTabOpacity,
        child: child,
      ),
      child: child,
    );
    final isVertical = widget.axis == Axis.vertical;
    final feedback = ValueListenableBuilder<_InStripDrag?>(
      valueListenable: widget.inStrip,
      builder: (context, drag, mock) =>
          identical(drag?.tab, widget.tab) ? const SizedBox.shrink() : mock!,
      child: _TabDragFeedback(
        width: isVertical ? widget.crossExtent : widget.extent,
        height: isVertical ? widget.extent : null,
        stripColor: widget.stripColor,
        contentImage: _contentImage,
        child: widget.child,
      ),
    );

    final Draggable<OpenedTab> draggable;
    if (widget.requireLongPress) {
      draggable = _TouchTabDraggable(
        session: widget.touchDrag,
        startGatedDrag: _startGatedDrag,
        data: widget.tab,
        dragAnchorStrategy: pointerDragAnchorStrategy,
        feedback: feedback,
        childWhenDragging: placeholder,
        onDragStarted: _handleDragStarted,
        onDragEnd: (_) => _handleDragFinished(),
        onDraggableCanceled: (_, _) {
          if (mounted && !_pointerCanceled) {
            widget.onDroppedOutside?.call(_dragGeneration);
          }
        },
        onMenu: (position) {
          if (mounted) openContextMenuWithin(context, position);
        },
        child: child,
      );
    } else {
      draggable = _ScrollAwareDraggable(
        affinity: widget.touchDragAffinity,
        session: widget.touchDrag,
        onShortMouseGesture: widget.onShortMouseGesture,
        startGatedDrag: _startGatedDrag,
        data: widget.tab,
        dragAnchorStrategy: pointerDragAnchorStrategy,
        feedback: feedback,
        childWhenDragging: placeholder,
        onDragStarted: _handleDragStarted,
        onDragEnd: (_) => _handleDragFinished(),
        onDraggableCanceled: (_, _) {
          _handleDragFinished();
          if (mounted && !_pointerCanceled) {
            widget.onDroppedOutside?.call(_dragGeneration);
          }
        },
        child: child,
      );
    }

    return Listener(
      onPointerDown: (event) => widget.onPointerDown?.call(widget.tab, event),
      // ה-Listener מקבל את הביטול לפני זירת המחוות, ולכן לפני סיום הגרירה.
      onPointerCancel: (event) {
        if (event.pointer == widget.touchDrag.pointer) {
          _pointerCanceled = true;
        }
      },
      child: draggable,
    );
  }
}
