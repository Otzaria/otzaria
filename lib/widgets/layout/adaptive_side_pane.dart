import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/controls/bar_button.dart';
import 'package:otzaria/widgets/feedback/edge_scrollbar_behavior.dart';
import 'package:otzaria/widgets/layout/floating_panel.dart';
import 'package:otzaria/widgets/layout/resizable_drag_handle.dart';

/// חלונית צד אדפטיבית:
/// במסך רחב דוחקת תוכן (או מרחפת מעליו — [floatOverContent]), ובמסך צר נפתחת כ-overlay.
///
/// כללי ברירת מחדל:
/// - תוכן החלונית מקבל שכבת רקע נוספת של חלון (panelBackground).
/// - מעבר מרוחב רחב למסך צר סוגר אוטומטית את החלונית.
/// - חלונית ניווט אמורה להיות בצד ימין (`centerEnd`) וחלונית מידע בצד שמאל (`centerStart`).
///   הצד פיזי ולא תלוי בכיוון: ראו [alignment].
///
/// ## התנהגות גרירה
/// בזמן גרירת הוו, רוחב הפאנל מנוהל פנימית ב-[ValueNotifier] ולא גורם ל-rebuild
/// של ה-parent בכל frame. המעבר בין מצב רחב (wide) לצר (narrow) מתרחש רק
/// ב-[onDragEnd] — לא במהלך הגרירה. כך הגרירה חלקה גם כשחוצים את הסף.
class AdaptiveSidePane extends StatefulWidget {
  final bool isOpen;

  /// בונה תוכן גם לפני הפתיחה הראשונה, כשיש לו עבודה ברקע.
  final bool maintainState;
  final Widget mainContent;
  final Widget paneContent;
  final double paneWidth;
  final double minMainContentWidth;
  final VoidCallback onClose;
  final VoidCallback? onOpen;
  final Color? paneColor;

  /// הצד של החלונית. **פיזי, למרות הטיפוס:** `centerEnd` הוא תמיד ימין
  /// ו־`centerStart` תמיד שמאל, בכל כיוון (ראו [_AdaptiveSidePaneState._isPaneOnRight]).
  /// המרה לצד לוגי תעביר את כל החלוניות לצד השני ב־8 מסכים, ולכן היא שינוי
  /// API נפרד, למשל צד מפורש שמאל/ימין (q10 Q17 A).
  final AlignmentDirectional alignment;
  final bool wrapPaneInFloatingPanel;

  /// במצב רחב (דחיקת תוכן): החלונית ללא מסגרת, צל ורקע משלה, כמו סרגל הצד של
  /// ההגדרות. בשכבה (מסך צר) היא נשארת חלונית צפה כדי שתיראה מעל התוכן.
  final bool framelessInWideLayout;
  final bool isResizable;
  final double minPaneWidth;
  final double? maxPaneWidth;
  final ValueChanged<double>? onPaneWidthChanged;
  final VoidCallback? onPaneResizeEnd;

  /// נקרא כשמצב הפריסה משתנה: true = דחיקת תוכן (wide), false = overlay (narrow).
  /// משמש הורים שצריכים לדעת אם פתיחה/סגירה משנה את רוחב התוכן.
  final ValueChanged<bool>? onLayoutModeChanged;
  final Widget Function(
    BuildContext context,
    Widget paneContent,
    double paneWidth,
  )?
  widePaneBuilder;
  final Widget Function(BuildContext context, Widget paneContent)?
  narrowPaneBuilder;
  final bool autoHandleResponsiveVisibility;

  /// רווח עליון ל-scrollbar thumb — null = ברירת מחדל (_kWideTopGap).
  /// העבר 0 כשיש כותרת קבועה בראש הפאנל שכבר יוצרת הפרדה ויזואלית.
  final double? scrollbarTopMargin;

  /// במצב רחב: מצמיד את החלונית לראש ולדופן החיצונית (ללא מרווח ופינה חיצונית
  /// עליונה מרובעת), כך שהיא נראית כהמשך של הסרגל העליון. שאר הפינות מעוגלות.
  final bool attachToTopEdge;

  /// במצב רחב: החלונית מרחפת מעל התוכן עם הצללה (לחיצה עליה סוגרת) במקום
  /// לדחוק אותו — כך פתיחה וסגירה אינן משנות את שבירת השורות.
  final bool floatOverContent;

  /// הצללה מעל התוכן כשהחלונית מכסה אותו; לחיצה עליה סוגרת.
  final bool showScrim;

  /// נכנס/יצא העכבר מהחלונית כשהיא מכסה את התוכן (לא בזמן גרירת רוחב).
  final ValueChanged<bool>? onPaneHoverChanged;

  /// האם ב-[availableWidth] נשאר לתוכן לפחות [minMainContentWidth] אחרי
  /// ש[occupiedByPane] נתפס לחלונית. זה התנאי היחיד שמכריע בין דחיקת התוכן
  /// ל-overlay.
  static bool fitsSideBySide({
    required double availableWidth,
    required double occupiedByPane,
    required double minMainContentWidth,
  }) => availableWidth >= occupiedByPane + minMainContentWidth;

  const AdaptiveSidePane({
    super.key,
    required this.isOpen,
    this.maintainState = false,
    required this.mainContent,
    required this.paneContent,
    this.paneWidth = LayoutConstraints.sidePaneWidth,
    this.minMainContentWidth = LayoutConstraints.mainContentMinWidth,
    required this.onClose,
    this.onOpen,
    this.paneColor,
    this.alignment = AlignmentDirectional.centerEnd,
    this.wrapPaneInFloatingPanel = true,
    this.framelessInWideLayout = false,
    this.isResizable = false,
    this.minPaneWidth = 220,
    this.maxPaneWidth,
    this.onPaneWidthChanged,
    this.onPaneResizeEnd,
    this.onLayoutModeChanged,
    this.widePaneBuilder,
    this.narrowPaneBuilder,
    this.autoHandleResponsiveVisibility = true,
    this.scrollbarTopMargin,
    this.attachToTopEdge = false,
    this.floatOverContent = false,
    this.showScrim = true,
    this.onPaneHoverChanged,
  });

  @override
  State<AdaptiveSidePane> createState() => _AdaptiveSidePaneState();
}

class _AdaptiveSidePaneState extends State<AdaptiveSidePane> {
  bool? _lastHadRoomForSideBySide;
  bool? _lastReportedLayoutMode;
  bool _overlaysContent = false;

  // ── Drag state ──────────────────────────────────────────────────────────────
  // רוחב פנימי בזמן גרירה — מנוהל דרך ValueNotifier כדי לא לגרום ל-parent rebuild
  late final ValueNotifier<double> _livePaneWidth;
  bool _isDragging = false;
  // snapshot של מצב תחילת גרירה
  bool? _dragStartedInWideMode;
  // הרוחב הפנוי לחלונית ולתוכן, מהבנייה האחרונה (גם אם החלון משתנה בזמן גרירה).
  double _availableWidth = double.infinity;

  // דוחים תוכן כבד עד הפתיחה, אלא אם הוא נחוץ לעבודה ברקע.
  // תוכן שכבר נבנה נשמר גם בסגירה כדי לשמור state.
  bool _paneEverOpened = false;

  // האם החלונית נסגרה בידי המשתמש: כל סגירה שאינה הסגירה האוטומטית בצמצום
  // (שכבה, כפתור, קיצור). נפתחת מחדש בהרחבה רק כשזה false, כלומר כשנסגרה
  // אוטומטית או שהמסך עצמו פתח אותה סגורה. פתיחה מאפסת.
  bool _closedByUser = false;

  // הסגירה האוטומטית בצמצום בדרך: הסגירה שתגיע מההורה בעקבותיה אינה של המשתמש.
  bool _autoClosePending = false;

  // שלוש הפריסות בונות עצים שונים; המפתח מעביר את התוכן ביניהן בלי לבנות אותו
  // מחדש — אחרת מעבר בין פתיחה בריחוף לפתיחה קבועה מאפס את מיקום הקריאה.
  final GlobalKey _mainContentKey = GlobalKey();
  final GlobalKey _paneContentKey = GlobalKey();
  final FocusNode _paneFocusNode = FocusNode(
    canRequestFocus: false,
    skipTraversal: true,
  );

  /// תוכן החלונית עם מפתח קבוע — מעבר בין הפריסות לא בונה אותו מחדש
  /// (גלילה, ענפים פתוחים ושדה חיפוש פתוח נשמרים).
  Widget get _paneContent => KeyedSubtree(
    key: _paneContentKey,
    // חלונית סגורה נשארת בעץ; בלי זה כל עדכון נגישות עובר על כל צאצאיה (#5498).
    child: ExcludeSemantics(
      excluding: !widget.isOpen,
      child: Focus(
        focusNode: _paneFocusNode,
        includeSemantics: false,
        child: FocusTraversalGroup(child: widget.paneContent),
      ),
    ),
  );

  static const double _kWideTopGap = 14;
  static const double _kWideBottomGap = 10;
  static const double _kWideOuterSideGap = 10;
  static const double _kWideInnerSideGap = 12;

  // במצב הצמדה החלונית נצמדת לכל הקצוות (ראש, תחתית ודופן חיצונית) ללא
  // מרווחים — היא ממשיכה את הסרגל העליון ומגיעה עד קצוות החלון.
  double get _wideTopGap => widget.attachToTopEdge ? 0 : _kWideTopGap;
  double get _wideBottomGap => widget.attachToTopEdge ? 0 : _kWideBottomGap;
  double get _wideOuterSideGap =>
      widget.attachToTopEdge ? 0 : _kWideOuterSideGap;
  double get _wideInnerSideGap =>
      widget.attachToTopEdge ? 0 : _kWideInnerSideGap;
  static const double _kNarrowTopGap = 14;
  static const double _kNarrowBottomGap = 10;
  static const double _kNarrowSideGap = 10;

  @override
  void initState() {
    super.initState();
    _livePaneWidth = ValueNotifier<double>(widget.paneWidth);
    _paneEverOpened = widget.isOpen || widget.maintainState;
  }

  @override
  void didUpdateWidget(AdaptiveSidePane oldWidget) {
    super.didUpdateWidget(oldWidget);
    // סגירה באמצע גרירה מפרקת את הידית בלי onPanEnd, ו-_onDragEnd הוא המקום
    // היחיד שמאפס את מצב הגרירה: בלי איפוס הפריסה נשארת קפואה על מצב תחילת
    // הגרירה והסגירה והפתיחה האוטומטיות כבויות. הגרירה שנקטעה נשמרת כמו
    // גרירה שהסתיימה, אחרי הפריים (ה-parent נמצא עכשיו באמצע בנייה).
    if (oldWidget.isOpen && !widget.isOpen && _isDragging) {
      _isDragging = false;
      _dragStartedInWideMode = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onPaneResizeEnd?.call();
      });
    }
    // עדכון הרוחב הפנימי כשה-parent שולח רוחב חדש — אבל לא בזמן גרירה
    if (!_isDragging && oldWidget.paneWidth != widget.paneWidth) {
      _livePaneWidth.value = widget.paneWidth;
    }
    if ((widget.isOpen || widget.maintainState) && !_paneEverOpened) {
      _paneEverOpened = true;
    }
    if (oldWidget.isOpen != widget.isOpen) {
      _closedByUser = !widget.isOpen && !_autoClosePending;
      _autoClosePending = false;
    }
    // החלונית הסגורה נשארת בעץ: שורה ממוקדת בה הייתה בולעת את החיצים של הספר.
    // unfocus של הצומת העוטף ולא של הממוקד: אחרת הפוקוס נשאר ב-scope שבתוך החלונית.
    if (oldWidget.isOpen && !widget.isOpen && _paneFocusNode.hasFocus) {
      _paneFocusNode.unfocus();
    }
  }

  @override
  void dispose() {
    _livePaneWidth.dispose();
    _paneFocusNode.dispose();
    super.dispose();
  }

  Color _effectivePaneColor(BuildContext context) {
    return widget.paneColor ?? AppSurfaces.panelBackground(context);
  }

  bool _isPaneOnRight(BuildContext context) {
    if (widget.alignment == AlignmentDirectional.centerEnd) return true;
    if (widget.alignment == AlignmentDirectional.centerStart) return false;
    final resolved = widget.alignment.resolve(Directionality.of(context));
    return resolved.x >= 0;
  }

  bool _resolveHasRoomForSideBySide(bool calculatedHasRoomForSideBySide) {
    if (_isDragging) {
      return _dragStartedInWideMode ??
          (_lastHadRoomForSideBySide ?? calculatedHasRoomForSideBySide);
    }
    return calculatedHasRoomForSideBySide;
  }

  void _handleResponsiveAutoClose(bool hasRoomForSideBySide) {
    final previous = _lastHadRoomForSideBySide;
    _lastHadRoomForSideBySide = hasRoomForSideBySide;

    if (previous == true && !hasRoomForSideBySide && widget.isOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !widget.isOpen) return;
        _autoClosePending = true;
        widget.onClose();
        // ההורה אינו חייב לסגור (נעיצה): אז אין שינוי ב-isOpen שיאפס את הדגל,
        // וסגירה מאוחרת של המשתמש הייתה נספרת כאוטומטית.
        WidgetsBinding.instance
          ..addPostFrameCallback((_) => _autoClosePending = false)
          ..ensureVisualUpdate();
      });
    }

    if (previous == false &&
        hasRoomForSideBySide &&
        !widget.isOpen &&
        !_closedByUser &&
        widget.onOpen != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !widget.isOpen) widget.onOpen!.call();
      });
    }
  }

  Widget _buildPaneShell(
    BuildContext context,
    Widget child, {
    required bool paneOnRight,
    bool attached = false,
    bool frameless = false,
    bool translucent = false,
  }) {
    final paneColor = _effectivePaneColor(context);
    final shadowColor = AppShadows.color(Theme.of(context).colorScheme);

    // ממקם את פסי הגלילה בקצה החיצוני של הפאנל (הצמוד לדופן החלון) ולא בקצה
    // הפנימי, שם יושבת ידית הגרירה (ResizableDragHandle) וחוסמת את הלחיצה על
    // הפס. בצד ימין של המסך הקצה החיצוני הוא ימין, ולהיפך: פס בשמאל בחלונית
    // שמשמאל לתוכן הוא חריג מתועד מהימין הקבוע (q10 Q17).
    final scrollbarWrapped = ScrollbarTheme(
      data: ScrollbarTheme.of(
        context,
      ).copyWith(mainAxisMargin: widget.scrollbarTopMargin ?? _kWideTopGap),
      child: ScrollConfiguration(
        behavior: EdgeScrollbarBehavior(
          paneOnRight ? ScrollbarOrientation.right : ScrollbarOrientation.left,
        ),
        child: child,
      ),
    );

    if (frameless) {
      return scrollbarWrapped;
    }

    if (translucent) {
      return _buildTranslucentShell(context, scrollbarWrapped, paneOnRight);
    }

    if (attached) {
      // מעטפת ריבועית צמודה לכל הקצוות; העיגול הקעור בפינה הפנימית-עליונה
      // מצויר בנפרד כטלאי (_buildTopCornerFillet) באזור התוכן.
      // "לבן" (#2850): קו כהה דק בקצה הפנימי, בין החלונית לתוכן.
      final regionBorder = AppSurfaces.regionBorder(context);
      final innerEdge = regionBorder == null
          ? null
          : BorderSide(
              color: regionBorder,
              width: AppTokens.borderThin,
            );
      return Material(
        color: paneColor,
        elevation: AppTokens.elevation1,
        shadowColor: shadowColor,
        surfaceTintColor: Colors.transparent,
        // הקצה הפנימי: הצד הפיזי של החלונית כבר נקבע ב-paneOnRight, וכאן הוא
        // מתורגם לצד לפי כיוון (הקצה הפנימי של חלונית בימין הוא השמאלי).
        shape: innerEdge == null
            ? null
            : (paneOnRight != (Directionality.of(context) == TextDirection.rtl))
            ? BorderDirectional(start: innerEdge)
            : BorderDirectional(end: innerEdge),
        child: scrollbarWrapped,
      );
    }

    if (widget.wrapPaneInFloatingPanel) {
      return FloatingPanel(color: paneColor, child: scrollbarWrapped);
    }

    // חלונית צפה (לא צמודה, למשל התצוגה המקדימה בספרייה). "לבן": מסגרת
    // בקו האזורים, כמו תפריט ודיאלוג (#2850).
    return Material(
      color: paneColor,
      elevation: AppTokens.elevation2,
      shadowColor: shadowColor,
      surfaceTintColor: Colors.transparent,
      shape: AppSurfaces.raisedShape(context),
      clipBehavior: Clip.hardEdge,
      child: scrollbarWrapped,
    );
  }

  /// חלונית שמרחפת מעל הטקסט: הטקסט נראה מטושטש מאחוריה, וקו דק במקום צל.
  Widget _buildTranslucentShell(
    BuildContext context,
    Widget child,
    bool paneOnRight,
  ) {
    final theme = Theme.of(context);
    const corner = Radius.circular(AppTokens.radius);
    // הקצה הפנימי, כמו במעטפת הצמודה: של חלונית בימין הוא השמאלי.
    final innerIsStart =
        paneOnRight != (Directionality.of(context) == TextDirection.rtl);
    final radius = innerIsStart
        ? const BorderRadiusDirectional.horizontal(start: corner)
        : const BorderRadiusDirectional.horizontal(end: corner);
    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: AppTokens.floatingPaneBlur,
          sigmaY: AppTokens.floatingPaneBlur,
        ),
        child: Theme(
          data: AppThemeData.translucentPane(
            theme,
            divider: AppSurfaces.subtleDivider(theme.colorScheme),
          ),
          child: Material(
            color: AppSurfaces.translucentPane(context),
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: radius,
              side: BorderSide(
                color:
                    AppSurfaces.regionBorder(context) ??
                    theme.colorScheme.outlineVariant,
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }

  /// הרוחב המרבי שאפשר לגרור אליו. במצב דחיקה זה מה ששומר [minMainContentWidth]
  /// לתוכן (ועם הרווחים של הפריסה הרחבה): בלי זה הגרירה נראית תקינה, ובשחרור
  /// המצב מוערך מחדש והחלונית הופכת לשכבה או נסגרת. בפריסה הצרה (שכבה) התקרה
  /// היא מה שנראה על המסך, כדי שלא יהיה אזור מת שבו הגרירה פנימה לא משנה דבר.
  double _dragCeiling() {
    final room = _dragStartedInWideMode == false
        ? _availableWidth - _kNarrowSideGap * 2
        : _availableWidth -
              widget.minMainContentWidth -
              _wideOuterSideGap -
              _wideInnerSideGap;
    final ceiling = room < (widget.maxPaneWidth ?? double.infinity)
        ? room
        : widget.maxPaneWidth ?? double.infinity;
    return ceiling < widget.minPaneWidth ? widget.minPaneWidth : ceiling;
  }

  void _onDragStart(bool currentlyWide) {
    if (_isDragging) return;
    setState(() {
      _dragStartedInWideMode = currentlyWide;
      _isDragging = true;
    });
    // רוחב שמור גדול מהחלון: בשכבה מוצג חתוך, והערך הפנימי חייב להתאים למה
    // שנראה, אחרת הגרירה הראשונה לא עושה כלום.
    final ceiling = _dragCeiling();
    if (_livePaneWidth.value > ceiling) _livePaneWidth.value = ceiling;
  }

  void _onDragDelta(double delta, bool paneOnRight) {
    final effectiveDelta = paneOnRight ? -delta : delta;
    final nextWidth = (_livePaneWidth.value + effectiveDelta).clamp(
      widget.minPaneWidth,
      _dragCeiling(),
    );
    _livePaneWidth.value = nextWidth;
    // מעדכן את ה-parent בזמן אמת (עבור מסכים שצריכים זאת), ללא setState
    widget.onPaneWidthChanged?.call(nextWidth);
  }

  void _onDragEnd() {
    widget.onPaneResizeEnd?.call();
    if (!mounted) return;
    setState(() {
      _isDragging = false;
      _dragStartedInWideMode = null;
    });
    _resolvePendingPaneExit();
  }

  Widget _buildResizeHandle(
    bool paneOnRight,
    bool currentlyWide, {
    double? hitSize,
  }) {
    return ResizableDragHandle(
      isVertical: true,
      showDivider: false,
      hitSize: hitSize,
      invertSemanticDirection: paneOnRight,
      gripOffset: paneHandleGripOffset(
        context,
        paneOnRight: paneOnRight,
        hitSize: hitSize,
      ),
      onDragStart: () => _onDragStart(currentlyWide),
      onDragDelta: (delta) => _onDragDelta(delta, paneOnRight),
      onDragEnd: _onDragEnd,
    );
  }

  /// ברירת מחדל ל-narrowPaneBuilder: SafeArea בלבד.
  /// הצבע והפינות המעוגלות מגיעים מ-_buildPaneShell שעוטף תמיד את התוצאה.
  /// מסכים שרוצים התנהגות שונה יכולים לעקוף דרך [narrowPaneBuilder].
  Widget _defaultNarrowPaneBuilder(BuildContext context, Widget paneContent) {
    return SafeArea(child: paneContent);
  }

  // Esc מגיע לכאן רק אם אף צאצא ממוקד (שדה, בחירה) לא טיפל בו קודם.
  // החלונית הסגורה נשארת בעץ, ופוקוס שנשאר בה היה בולע הקלדה בשדה נסתר.
  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        !widget.isOpen ||
        !_overlaysContent) {
      return KeyEventResult.ignored;
    }
    if (_paneFocusNode.hasFocus) FocusManager.instance.primaryFocus?.unfocus();
    widget.onClose();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    // שני ה-Focus בקובץ בלי סמנטיקה: צומת עוטף שנוצר ומתמזג לפי התוכן מקריס
    // את גשר הנגישות של Windows ב-reparent מקונן (issue #3336).
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onKeyEvent: _handleKey,
      child: _buildLayout(context),
    );
  }

  Widget _buildLayout(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _availableWidth = constraints.maxWidth;
        final paneOnRight = _isPaneOnRight(context);

        // _livePaneWidth הוא ה-source of truth לרוחב: מתעדכן בזמן גרירה,
        // ומסונכרן מ-widget.paneWidth ב-didUpdateWidget כשאין גרירה.
        final wideOccupiedWidth =
            _livePaneWidth.value + _wideOuterSideGap + _wideInnerSideGap;
        final calculatedHasRoomForSideBySide = AdaptiveSidePane.fitsSideBySide(
          availableWidth: constraints.maxWidth,
          occupiedByPane: wideOccupiedWidth,
          minMainContentWidth: widget.minMainContentWidth,
        );
        final hasRoomForSideBySide = _resolveHasRoomForSideBySide(
          calculatedHasRoomForSideBySide,
        );

        if (widget.autoHandleResponsiveVisibility && !_isDragging) {
          _handleResponsiveAutoClose(hasRoomForSideBySide);
        }
        // עדכון ה-snapshot גם כשלא גוררים
        if (!_isDragging) {
          _lastHadRoomForSideBySide = hasRoomForSideBySide;
        }

        final usesPushLayout = hasRoomForSideBySide && !widget.floatOverContent;
        _overlaysContent = !usesPushLayout;
        if (widget.onLayoutModeChanged != null &&
            _lastReportedLayoutMode != usesPushLayout) {
          _lastReportedLayoutMode = usesPushLayout;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) widget.onLayoutModeChanged!(usesPushLayout);
          });
        }

        if (hasRoomForSideBySide && widget.floatOverContent) {
          return _buildFloatingWideLayout(
            context,
            paneOnRight: paneOnRight,
            areaWidth: constraints.maxWidth,
          );
        }

        if (hasRoomForSideBySide) {
          return _buildWideLayout(context, paneOnRight: paneOnRight);
        }

        return _buildNarrowLayout(
          context,
          paneOnRight: paneOnRight,
          maxWidth: constraints.maxWidth,
        );
      },
    );
  }

  Widget get _mainContent => KeyedSubtree(
    key: _mainContentKey,
    // הידית הגבוהה אינה משתתפת בסידור שורות וקישורים בתוך התוכן.
    child: FocusTraversalGroup(child: widget.mainContent),
  );

  Widget _buildWideLayout(BuildContext context, {required bool paneOnRight}) {
    // הידית יושבת מעל השורה כולה ולא בתוך משבצת החלונית: מה שגולש מחוץ
    // למשבצת לא מקבל נגיעות (הוא מחוץ לגבולות ההורה), והיה גם מצויר מתחת
    // לתוכן הראשי. כך כל שטח הלחיצה של הידית לחיץ, גם החלק שיוצא החוצה.
    final canResize = widget.isResizable && widget.onPaneWidthChanged != null;

    // ה-slot של הפאנל עוטף ב-ValueListenableBuilder כדי לעדכן רק אותו בזמן גרירה
    final paneSlot = ValueListenableBuilder<double>(
      valueListenable: _livePaneWidth,
      builder: (context, liveWidth, child) {
        final currentWidth = liveWidth;
        final currentOccupied =
            currentWidth + _wideOuterSideGap + _wideInnerSideGap;
        final Widget paneSlotContent;
        if (!_paneEverOpened) {
          paneSlotContent = const SizedBox.shrink();
        } else {
          final widePaneContent = widget.widePaneBuilder != null
              ? widget.widePaneBuilder!(
                  context,
                  _paneContent,
                  currentWidth,
                )
              : _paneContent;
          paneSlotContent = Padding(
            padding: EdgeInsetsDirectional.only(
              top: _wideTopGap,
              bottom: _wideBottomGap,
              start: paneOnRight ? _wideInnerSideGap : _wideOuterSideGap,
              end: paneOnRight ? _wideOuterSideGap : _wideInnerSideGap,
            ),
            child: SizedBox(
              width: currentWidth,
              child: SizedBox(
                width: currentWidth,
                child: _buildPaneShell(
                  context,
                  widePaneContent,
                  paneOnRight: paneOnRight,
                  attached: widget.attachToTopEdge,
                  frameless: widget.framelessInWideLayout,
                ),
              ),
            ),
          );
        }

        return AnimatedContainer(
          duration: _isDragging
              ? Duration.zero
              : AppMotion.duration(context, AppTokens.animPanelSlide),
          curve: Curves.easeInOut,
          width: widget.isOpen ? currentOccupied : 0,
          child: ClipRect(
            child: Align(
              alignment: paneOnRight
                  // ui-lint: allow UIL-021 — צד פיזי בכוונה: alignment של החלונית מתורגם לשמאל או לימין קבוע (_isPaneOnRight), לא לפי הכיוון (q10 Q17 A)
                  ? Alignment.centerRight
                  // ui-lint: allow UIL-021 — צד פיזי בכוונה: alignment של החלונית מתורגם לשמאל או לימין קבוע (_isPaneOnRight), לא לפי הכיוון (q10 Q17 A)
                  : Alignment.centerLeft,
              child: OverflowBox(
                maxWidth: currentOccupied,
                minWidth: 0,
                alignment: paneOnRight
                    // ui-lint: allow UIL-021 — צד פיזי בכוונה: alignment של החלונית מתורגם לשמאל או לימין קבוע (_isPaneOnRight), לא לפי הכיוון (q10 Q17 A)
                    ? Alignment.centerRight
                    // ui-lint: allow UIL-021 — צד פיזי בכוונה: alignment של החלונית מתורגם לשמאל או לימין קבוע (_isPaneOnRight), לא לפי הכיוון (q10 Q17 A)
                    : Alignment.centerLeft,
                child: paneSlotContent,
              ),
            ),
          ),
        );
      },
    );

    final mainContent = _mainContent;
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: paneOnRight
          ? [paneSlot, Expanded(child: mainContent)]
          : [Expanded(child: mainContent), paneSlot],
    );

    if (!widget.attachToTopEdge && !canResize) return row;

    // במצב הצמדה מציירים עיגול קעור בפינה שבין החלונית לתוכן — טלאי בצבע
    // החלונית באזור התוכן, שמתעגל כלפי החלון הגדול.
    return Stack(
      children: [
        row,
        if (widget.attachToTopEdge) _buildTopCornerFillet(paneOnRight),
        if (canResize)
          Positioned.fill(child: _buildWideHandleLayer(context, paneOnRight)),
      ],
    );
  }

  /// שכבת הידית בפריסה הרחבה. המיקום נגזר מהרוחב התפוס בפועל (כמו משבצת
  /// החלונית, כולל אנימציית הפתיחה והגרירה), כך שהידית נעה יחד עם החלונית.
  Widget _buildWideHandleLayer(BuildContext context, bool paneOnRight) {
    final isTouch = BarButton.isTouch(context);
    final maxOutreach = handleHitOutreach(context);
    final outreach = isTouch && !paneOnRight
        ? maxOutreach
        : math.min(maxOutreach, _wideOuterSideGap);
    return ValueListenableBuilder<double>(
      valueListenable: _livePaneWidth,
      builder: (context, liveWidth, _) {
        final occupied = liveWidth + _wideOuterSideGap + _wideInnerSideGap;
        return TweenAnimationBuilder<double>(
          tween: Tween<double>(end: widget.isOpen ? occupied : 0),
          duration: _isDragging
              ? Duration.zero
              : AppMotion.duration(context, AppTokens.animPanelSlide),
          curve: Curves.easeInOut,
          builder: (context, animatedOccupied, _) {
            if (!widget.isOpen) return const SizedBox.shrink();
            // הקצה הפנימי של הידית נכנס [kPaneHandleInnerReach] אל תוך
            // החלונית; שאר שטח הלחיצה יוצא החוצה רק עד קצה התוכן, כמו לפני
            // 57347abe7: בקצה התוכן יושב פס הגלילה ([EdgeScrollbarBehavior]),
            // והידית מעליו בולעת את הגרירה (#6751). רק במגע ומול חלונית
            // משמאל, שם קצה התוכן פנוי, היתרה נכנסת לתוכן (הכרעה 12).
            final inset =
                animatedOccupied - _wideOuterSideGap - kPaneHandleInnerReach;
            return Stack(
              children: [
                // ui-lint: allow UIL-021 — צד פיזי בכוונה: alignment של החלונית מתורגם לשמאל או לימין קבוע (_isPaneOnRight), לא לפי הכיוון (q10 Q17 A)
                Positioned(
                  top: _wideTopGap,
                  bottom: _wideBottomGap,
                  right: paneOnRight ? inset : null,
                  left: paneOnRight ? null : inset,
                  child: _buildResizeHandle(
                    paneOnRight,
                    true,
                    hitSize: kPaneHandleInnerReach + outreach,
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// טלאי בצבע החלונית שנצמד לפינה הפנימית-עליונה (במפגש עם הסרגל) ומצייר שם
  /// עיגול קעור לעבר התוכן. מוצג רק כשהחלונית פתוחה.
  Widget _buildTopCornerFillet(bool paneOnRight) {
    return ValueListenableBuilder<double>(
      valueListenable: _livePaneWidth,
      builder: (context, liveWidth, _) {
        // "לבן": הפינה ישרה, והקווים של הסרגל ושל החלונית נפגשים בה (#2850).
        if (!widget.isOpen || AppSurfaces.regionBorder(context) != null) {
          return const SizedBox.shrink();
        }
        final occupied = liveWidth + _wideOuterSideGap + _wideInnerSideGap;
        // ui-lint: allow UIL-021 — צד פיזי בכוונה: alignment של החלונית מתורגם לשמאל או לימין קבוע (_isPaneOnRight), לא לפי הכיוון (q10 Q17 A)
        return Positioned(
          top: 0,
          right: paneOnRight ? occupied : null,
          left: paneOnRight ? null : occupied,
          width: AppTokens.radius,
          height: AppTokens.radius,
          child: CustomPaint(
            painter: _ConcaveCornerPainter(
              color: _effectivePaneColor(context),
              paneOnRight: paneOnRight,
            ),
          ),
        );
      },
    );
  }

  /// הצללה שמכסה את התוכן כשהחלונית פתוחה מעליו; לחיצה עליה סוגרת.
  Widget _buildScrim(BuildContext context) {
    return Positioned.fill(
      child: GestureDetector(
        onTap: widget.onClose,
        child: AnimatedOpacity(
          duration: AppMotion.duration(context, AppTokens.animPanelOpacity),
          opacity: widget.isOpen ? 1.0 : 0.0,
          child: ColoredBox(
            color: AppSurfaces.scrim(Theme.of(context).colorScheme),
          ),
        ),
      ),
    );
  }

  // גרירה, או תפריט/דיאלוג שנפתח מתוך החלונית, מוציאים ממנה את העכבר בלי
  // שעזב אותה. היציאה נדחית עד סוף הגרירה או עד ריחוף על התוכן.
  bool _paneExitPending = false;

  bool get _routeIsCurrent => ModalRoute.of(context)?.isCurrent ?? true;

  void _resolvePendingPaneExit() {
    if (!_paneExitPending || _isDragging || !_routeIsCurrent) return;
    _paneExitPending = false;
    widget.onPaneHoverChanged?.call(false);
  }

  // בלי opaque: false — MouseRegion כזה מחזיר false מ-hitTest, ולחיצה בחלונית
  // הצפה עוברת גם לתוכן שמתחתיה (שלוקח את הפוקוס משדה החיפוש).
  Widget _mainHoverRegion() => MouseRegion(
    hitTestBehavior: HitTestBehavior.deferToChild,
    onHover: (_) => _resolvePendingPaneExit(),
    child: _mainContent,
  );

  Widget _paneHoverRegion(Widget child) {
    final onHover = widget.onPaneHoverChanged;
    if (onHover == null) return child;
    return MouseRegion(
      hitTestBehavior: HitTestBehavior.deferToChild,
      onEnter: (_) {
        _paneExitPending = false;
        onHover(true);
      },
      onExit: (_) {
        if (_isDragging || !_routeIsCurrent) {
          _paneExitPending = true;
        } else {
          onHover(false);
        }
      },
      child: child,
    );
  }

  Widget _buildFloatingWideLayout(
    BuildContext context, {
    required bool paneOnRight,
    required double areaWidth,
  }) {
    final showHandle = widget.isResizable && widget.onPaneWidthChanged != null;
    final outreach = showHandle ? handleHitOutreach(context) : 0.0;
    final closedOffset = paneOnRight ? const Offset(1, 0) : const Offset(-1, 0);
    final pane = _paneEverOpened
        ? _buildPaneShell(
            context,
            _paneContent,
            paneOnRight: paneOnRight,
            translucent: true,
          )
        : const SizedBox.shrink();

    // ClipRect: החלונית מחליקה מחוץ לאזור, ובתצוגה מפוצלת אסור לה לצוף מעל השכנה.
    return ClipRect(
      child: Stack(
        children: [
          Positioned.fill(child: _mainHoverRegion()),
          IgnorePointer(
            ignoring: !widget.isOpen,
            child: Stack(
              children: [
                if (widget.showScrim) _buildScrim(context),
                _paneHoverRegion(
                  ValueListenableBuilder<double>(
                    valueListenable: _livePaneWidth,
                    builder: (context, liveWidth, _) {
                      final width = liveWidth.clamp(0.0, areaWidth);
                      final slide = AnimatedSlide(
                        duration: AppMotion.duration(
                          context,
                          AppTokens.animPanelSlide,
                        ),
                        curve: Curves.easeInOut,
                        offset: widget.isOpen ? Offset.zero : closedOffset,
                        child: pane,
                      );
                      return Stack(
                        children: [
                          // ui-lint: allow UIL-021 — צד פיזי בכוונה: alignment של החלונית מתורגם לשמאל או לימין קבוע (_isPaneOnRight), לא לפי הכיוון (q10 Q17 A)
                          Positioned(
                            top: 0,
                            bottom: 0,
                            right: paneOnRight ? 0 : null,
                            left: paneOnRight ? null : 0,
                            width: width,
                            child: slide,
                          ),
                          if (showHandle && widget.isOpen)
                            // ui-lint: allow UIL-021 — צד פיזי בכוונה: alignment של החלונית מתורגם לשמאל או לימין קבוע (_isPaneOnRight), לא לפי הכיוון (q10 Q17 A)
                            Positioned(
                              top: 0,
                              bottom: 0,
                              left: paneOnRight
                                  ? areaWidth - width - outreach
                                  : null,
                              right: paneOnRight
                                  ? null
                                  : areaWidth - width - outreach,
                              child: _buildResizeHandle(paneOnRight, true),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNarrowLayout(
    BuildContext context, {
    required bool paneOnRight,
    required double maxWidth,
  }) {
    // בחלון צר מצמצמים את רוחב הפאנל כדי להשאיר שוליים משני הצדדים
    final maxPaneWidth = (maxWidth - _kNarrowSideGap * 2).clamp(
      0.0,
      double.infinity,
    );
    // אופטימיזציית ביצועים: לא לבנות את תוכן הפאנל לפני שנפתח לראשונה.
    // אחרי הפתיחה הראשונה התוכן נשמר במגדל גם בסגירה כדי לשמור state.
    final Widget narrowPane = _paneEverOpened
        ? _buildPaneShell(
            context,
            (widget.narrowPaneBuilder ?? _defaultNarrowPaneBuilder).call(
              context,
              _paneContent,
            ),
            paneOnRight: paneOnRight,
          )
        : const SizedBox.shrink();

    final showHandle = widget.isResizable && widget.onPaneWidthChanged != null;
    final closedOffset = paneOnRight ? const Offset(1, 0) : const Offset(-1, 0);

    return Stack(
      children: [
        Positioned.fill(child: _mainHoverRegion()),
        IgnorePointer(
          ignoring: !widget.isOpen,
          child: Stack(
            children: [
              if (widget.showScrim) _buildScrim(context),
              _paneHoverRegion(
                ValueListenableBuilder<double>(
                  valueListenable: _livePaneWidth,
                  builder: (context, liveWidth, _) {
                    final currentWidth = liveWidth > maxPaneWidth
                        ? maxPaneWidth
                        : liveWidth;
                    final overhang = showHandle ? kPaneHandleInnerReach : 0.0;
                    // חלונית רחבה כמעט כמו החלון: בלי הגבלה שטח הלחיצה של הידית
                    // (שיוצא החוצה מהחלונית) היה יוצא מהחלון, ובמגע (32) לא היה
                    // בו כמעט כלום. מגבילים כך שהידית כולה בתוך החלון.
                    final handleInset = math.min(
                      _kNarrowSideGap + currentWidth - overhang,
                      math.max(0.0, maxWidth - handleHitSize(context)),
                    );

                    return Stack(
                      children: [
                        // ui-lint: allow UIL-021 — צד פיזי בכוונה: alignment של החלונית מתורגם לשמאל או לימין קבוע (_isPaneOnRight), לא לפי הכיוון (q10 Q17 A)
                        Positioned(
                          top: _kNarrowTopGap,
                          bottom: _kNarrowBottomGap,
                          right: paneOnRight ? _kNarrowSideGap : null,
                          left: paneOnRight ? null : _kNarrowSideGap,
                          width: currentWidth,
                          child: AnimatedOpacity(
                            duration: AppMotion.duration(
                              context,
                              AppTokens.animPanelOpacity,
                            ),
                            opacity: widget.isOpen ? 1.0 : 0.0,
                            child: AnimatedSlide(
                              duration: AppMotion.duration(
                                context,
                                AppTokens.animPanelSlide,
                              ),
                              curve: Curves.easeInOut,
                              offset: widget.isOpen
                                  ? Offset.zero
                                  : closedOffset,
                              child: narrowPane,
                            ),
                          ),
                        ),
                        if (showHandle)
                          // ui-lint: allow UIL-021 — צד פיזי בכוונה: alignment של החלונית מתורגם לשמאל או לימין קבוע (_isPaneOnRight), לא לפי הכיוון (q10 Q17 A)
                          Positioned(
                            top: _kNarrowTopGap,
                            bottom: _kNarrowBottomGap,
                            right: paneOnRight ? handleInset : null,
                            left: paneOnRight ? null : handleInset,
                            child: AnimatedOpacity(
                              duration: AppMotion.duration(
                                context,
                                AppTokens.animPanelOpacity,
                              ),
                              opacity: widget.isOpen ? 1.0 : 0.0,
                              child: AnimatedSlide(
                                duration: AppMotion.duration(
                                  context,
                                  AppTokens.animPanelSlide,
                                ),
                                curve: Curves.easeInOut,
                                offset: widget.isOpen
                                    ? Offset.zero
                                    : closedOffset,
                                // חלונית סגורה: הידית שקופה, ולכן לא תחנת Tab, לא
                                // מקלדת ולא מוצגת לקורא מסך.
                                child: ExcludeFocus(
                                  excluding: !widget.isOpen,
                                  child: ExcludeSemantics(
                                    excluding: !widget.isOpen,
                                    child: _buildResizeHandle(
                                      paneOnRight,
                                      false,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// מצייר עיגול קעור (fillet) בפינה הפנימית-עליונה של החלונית: ריבוע בצבע
/// החלונית שממנו נגרעת רבע-עיגול בצד התוכן, כך שהמפגש מתעגל כלפי החלון הגדול.
class _ConcaveCornerPainter extends CustomPainter {
  final Color color;
  final bool paneOnRight;

  const _ConcaveCornerPainter({required this.color, required this.paneOnRight});

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.width;
    // הפינה הפנימית של החלון (שממנה נגרע רבע-העיגול) הפוכה לצד החלונית.
    final carveCenter = paneOnRight ? Offset(0, r) : Offset(r, r);
    canvas.clipRect(Offset.zero & size);
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Rect.fromLTWH(0, 0, r, r))
      ..addOval(Rect.fromCircle(center: carveCenter, radius: r));
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_ConcaveCornerPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.paneOnRight != paneOnRight;
}
