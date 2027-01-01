import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/external_tab_drag.dart';
import 'package:otzaria/core/windowing/tab_drag_preview.dart';
import 'package:otzaria/navigation/view/tab_thumbnail_tooltip.dart';
import 'package:otzaria/navigation/view/tab_visuals.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/view/pane_drop_target.dart';
import 'package:otzaria/theme/app_shadows.dart';
import 'package:otzaria/theme/app_motion.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/misc/escape_layers.dart';

/// עובי קו החיווי שמסמן היכן הכרטיסיה הנגררת תיכנס.
const double _kInsertLineWidth = 3;

/// שקיפות הכרטיסיה במקומה המקורי בזמן שגוררים אותה.
const double _kDraggingTabOpacity = 0.35;

/// תזוזה מרבית שעדיין נחשבת לחיצה כשגרירת עכבר הסתיימה במקום.
const double _kTabClickJitter = 12;

/// תזוזת עכבר שממנה לחיצה על כרטיסיה הופכת לגרירה — כמו בכרום
/// (kMinimumDragDistance). Flutter מתחיל גרירת עכבר כבר בפיקסל אחד.
const double _kMouseDragStartDistance = 10;

/// תזוזה מרבית מאז ההחלפה האחרונה שעדיין אינה מחליפה שוב — כמו בכרום
/// (kHorizontalMoveThreshold), כדי שרעד סביב אמצע השכנה לא יקפיץ אותה.
const double _kReorderHysteresis = 16;

/// עומק אזור הקצה שגרירה בתוכו גוללת את הרצועה.
const double _kAutoScrollEdge = 40;

/// קצב הגלילה האוטומטית — פיקסלים לכל פעימה (פעימה לכל פריים בקירוב).
const double _kAutoScrollStep = 8;

const Duration _kAutoScrollTick = Duration(milliseconds: 16);

/// כמה רחוק מהרצועה הסמן צריך להתרחק כדי שהגרירה תצא ממנה (#7121).
///
/// כמו בכרום (שם כ-15 פיקסלים מתחת לשורת הכרטיסיות): נדנוד קטן של היד
/// מחוץ לקו נשאר סידור מחדש. מעט יותר מכרום, כי הרצועה כאן צרה יותר.
const double kTabTearOutDistance = 24;

/// כמה זמן הסמן צריך להישאר רחוק מהרצועה עד שהגרירה יוצאת ממנה (#7121).
///
/// מעבר מהיר החוצה וחזרה פנימה אינו מקפיץ את התצוגה הצפה; זמן ארוך יותר
/// היה מורגש כהשהיה במשיכה מכוונת לפיצול או לחלון חדש.
const Duration kTabTearOutDelay = Duration(milliseconds: 200);

/// רצועת כרטיסיות העיון.
///
/// כל כרטיסיה היא [Draggable] של הטאב עצמו, ולכן אותה מחווה משרתת שני
/// יעדים: שחרור בתוך הרצועה מסדר מחדש, ושחרור מעל אזור הקריאה מפצל אותו
/// לשתיים — כי אותו מטען מתקבל גם ב-[PaneDropTarget] שבמסך הקריאה.
///
/// זו הסיבה שהרצועה אינה [ReorderableListView]: הוא בולע את המחווה ואין לו
/// דרך לדעת שהמצביע יצא מגבולותיו.
class ReadingTabStrip extends StatefulWidget {
  /// הכרטיסיות בסדר התצוגה.
  final List<OpenedTab> tabs;

  /// מידת כל כרטיסיה לאורך ציר הרצועה — רוחב באופקית, גובה באנכית.
  final List<double> widths;

  /// ציר הרצועה. באנכית אין היפוך RTL: הכרטיסיה הראשונה תמיד למעלה.
  final Axis axis;

  /// רוחב הכרטיסיה הצפה בגרירה כשהציר אנכי; באופקית הרוחב נלקח מ-[widths].
  final double? crossExtent;

  /// האם הרצועה עצמה נגללת. ברצועה האופקית הרוחבים מחושבים כך שהכל נכנס.
  final bool scrollable;

  /// הכרטיסיה הפעילה. ברצועה נגללת היא מובאת לתצוגה בכל פעם שהיא מתחלפת.
  final int? selectedIndex;

  /// לחיצה ארוכה לגרירה בנייד; בדסקטופ הגרירה מתחילה בתנועה.
  final bool requireLongPressToDrag;

  /// האם גם כרטיסיה יחידה נגררת: בחלון משני היא עוברת לחלון אחר, והחלון
  /// שהתרוקן נסגר (#7715). בראשי אין מה לסדר, ושחרורה היה משאיר חלון ריק.
  final bool singleTabDraggable;

  /// רקע הרצועה — הרקע שמאחורי הכרטיסיה במוק החלון שנגרר.
  ///
  /// ⚠️ מגיע מבחוץ ולא נלקח מ-`Theme`: ה-`feedback` חי ב-`Overlay`, והמוק
  /// הנייטיבי מצויר בכלל ב-GDI. שניהם צריכים את הצבע שהרצועה **באמת**
  /// צבועה בו, ולא ניחוש ממשטח דומה.
  final Color stripColor;

  /// בונה את תוכן הכרטיסיה. התוצאה נעטפת ב-[Draggable] ולכן חייבת לכלול את
  /// סמן ה-hit-test שהרצועה החיצונית מסתמכת עליו.
  final Widget Function(OpenedTab tab, int index, double width) tabBuilder;

  /// נקרא עם היעד בקונבנציית הסרה-ואז-הכנסה, כמצופה ב-`MoveTab`.
  final void Function(OpenedTab tab, int newIndex) onReorder;

  /// האם לחיצת העכבר התחילה בגוף הכרטיסיה וללא מקשי בחירה מרובה.
  final bool Function(PointerDownEvent event)? allowsShortDropSelection;

  /// בוחר את הכרטיסיה כשגרירה קצרה הסתיימה במקומה.
  final ValueChanged<OpenedTab>? onShortDropInPlace;

  /// מחוות עכבר שזכתה בזירה והסתיימה לפני סף הגרירה.
  final VoidCallback? onShortMouseGesture;

  /// עובר לכרטיסיה בלחיצה על החלונית הממוזערת שלה (issue #7246). בלעדיו
  /// החלונית שקופה לעכבר ונסגרת כשהעכבר יוצא מהכרטיסיה.
  final ValueChanged<OpenedTab>? onPreviewActivate;

  /// האם לקבל כרטיסיה נגררת שאינה ברצועה — חלונית של טאב מפוצל שנגררת
  /// חזרה לשורת הכרטיסיות.
  final bool Function(OpenedTab tab)? acceptsExternal;

  /// נקרא בשחרור כרטיסיה חיצונית, עם מיקום הכנסה בטווח `0..tabs.length`.
  final void Function(OpenedTab tab, int insertIndex)? onExternalDrop;

  /// נקרא כשמתחילה גרירת כרטיסיה, עם הכרטיסיה הנגררת.
  ///
  /// `cancelDrag` מבטל את הגרירה של Flutter בלי שהמשתמש שחרר את
  /// הכפתור — נדרש כשהגרירה נמסרת ל-Windows. ראו
  /// `_DraggableTabState._cancelDrag`.
  final void Function(OpenedTab tab, VoidCallback cancelDrag, Object session)?
  onDragStarted;

  /// נקרא כשמוק החלון מוכן — **אחרי** [onDragStarted].
  ///
  /// ⚠️ שני קולבקים ולא אחד: הצילום אסינכרוני, ותצוגת הגרירה חייבת
  /// להתחיל מיד. הבעלות על התמונה עוברת למי שמקבל אותה.
  final void Function(OpenedTab tab, TabWindowPreview preview, Object session)?
  onTabSnapshot;

  /// נקרא בסיום הגרירה בכל מסלול — הצלחה, ביטול, או שחרור בחוץ.
  ///
  /// ⚠️ נפרד מ-[onDroppedOutside]: תצוגת הגרירה הנייטיבית חייבת להיסגר
  /// **תמיד**, אחרת היא נשארת תלויה על המסך אחרי גרירה שהסתיימה בתוך
  /// החלון.
  final ValueChanged<Object>? onDragFinishedAnywhere;

  /// נקרא כשגרירת כרטיסיה עוברת את סף הניתוק מהרצועה או חוזרת אליה.
  final void Function(bool outside, Object session)? onTearOutChanged;

  /// נקרא כשכרטיסיה שוחררה מחוץ לכל יעד הפלה.
  ///
  /// ⚠️ זה כולל שחרור **מחוץ לחלון** — Flutter תופס את הסמן לכל אורך
  /// הגרירה, ולכן האירוע מגיע גם כשהמשתמש שחרר מעל חלון אחר או מעל שולחן
  /// העבודה. מי שמממש אחראי לברר לאן, כי Flutter אינו יודע דבר מחוץ
  /// לחלון שלו.
  final void Function(OpenedTab tab, Object session)? onDroppedOutside;

  const ReadingTabStrip({
    super.key,
    required this.tabs,
    required this.widths,
    required this.tabBuilder,
    required this.onReorder,
    required this.stripColor,
    this.allowsShortDropSelection,
    this.onShortDropInPlace,
    this.onShortMouseGesture,
    this.onPreviewActivate,
    this.acceptsExternal,
    this.onExternalDrop,
    this.onDragStarted,
    this.onTabSnapshot,
    this.onDragFinishedAnywhere,
    this.onTearOutChanged,
    this.onDroppedOutside,
    this.requireLongPressToDrag = false,
    this.singleTabDraggable = false,
    this.axis = Axis.horizontal,
    this.crossExtent,
    this.scrollable = false,
    this.selectedIndex,
  });

  bool get isVertical => axis == Axis.vertical;

  @override
  State<ReadingTabStrip> createState() => _ReadingTabStripState();
}

class _ReadingTabStripState extends State<ReadingTabStrip> {
  late _TabStripGeometry _geometry;
  late final _thumbnails = AppWindowKeys.of(context).tabThumbnails;

  /// מיקום ההכנסה הנוכחי בטווח `0..tabs.length`, או `null` כשאין גרירה מעל.
  final ValueNotifier<int?> _insertIndex = ValueNotifier(null);

  /// כרטיסיה מהרצועה שנגררת מעליה: היא עוקבת אחרי הסמן והשכנות מפנות לה
  /// מקום, בלי תצוגה צפה ובלי לבנות מחדש את הכרטיסיות (#7121).
  final ValueNotifier<_InStripDrag?> _inStrip = ValueNotifier(null);

  final ScrollController _scrollController = ScrollController();
  final _TabDragSession _touchDrag = _TabDragSession();
  ({int pointer, Offset origin, OpenedTab tab})? _tabClick;

  /// גלילת הקצה: הכיוון (1- למעלה/להתחלה, 1 למטה/לסוף), השעון שמניע אותה,
  /// והגרירה האחרונה שנמדדה — כדי לעדכן את מיקום ההכנסה גם כשהסמן עומד.
  double _autoScrollDirection = 0;
  Timer? _autoScrollTimer;
  OpenedTab? _autoScrollTab;
  Offset? _autoScrollOffset;

  /// מיקום הסמן לאורך הרצועה כשמיקום ההכנסה התחלף לאחרונה.
  double? _lastMoveFlow;

  @override
  void initState() {
    super.initState();
    _geometry = _TabStripGeometry.fromWidths(widget.widths);
    _thumbnails.retainOnly(widget.tabs);
    _revealSelected(animate: false);
  }

  /// גולל את הרצועה במידה המינימלית שהכרטיסיה הפעילה תיראה במלואה.
  ///
  /// רק החלפת הכרטיסיה הפעילה מפעילה את זה, ולכן גלילה ידנית אינה נלחמת
  /// בה. בזמן גרירה מעל הרצועה גלילת הקצה היא שמזיזה אותה.
  void _revealSelected({required bool animate}) {
    if (!widget.scrollable || widget.selectedIndex == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final index = widget.selectedIndex;
      if (!mounted || index == null || !_scrollController.hasClients) return;
      if (index >= widget.tabs.length || _insertIndex.value != null) return;

      final position = _scrollController.position;
      final start = _geometry.edgeAt(index);
      final end = _geometry.edgeAt(index + 1);
      var target = position.pixels;
      if (start < target) {
        target = start;
      } else if (end > target + position.viewportDimension) {
        target = end - position.viewportDimension;
      }
      target = target.clamp(position.minScrollExtent, position.maxScrollExtent);
      if (target == position.pixels) return;

      if (animate) {
        AppMotion.scrollPosition(
          position,
          target,
          AppTokens.animFast,
          curve: Curves.easeOut,
        );
      } else {
        position.jumpTo(target);
      }
    });
  }

  /// מצב הגרירה החיצונית של החלון שהרצועה יושבת בו.
  ExternalTabDragState? _externalDrag;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = ExternalTabDragState.of(context);
    if (identical(state, _externalDrag)) return;
    _externalDrag?.drag.removeListener(_onExternalDrag);
    _externalDrag = state..drag.addListener(_onExternalDrag);
  }

  /// כרטיסיה מחלון אחר נגררת מעל החלון הזה.
  ///
  /// ⚠️ רק כאן אפשר לתרגם את המיקום למיקום הכנסה, ולכן התוצאה נכתבת ל-
  /// [ExternalTabDragState.dropIndex], ש-`InProcessTabDrops` מחזיר לשולח.
  void _onExternalDrag() {
    final external = _externalDrag;
    if (external == null) return;
    final drag = external.drag.value;
    if (drag == null) {
      external.dropIndex.value = null;
      _insertIndex.value = null;
      return;
    }
    final box = _contentKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;

    // המיקום כבר בקואורדינטות החלון (הומר ב-runner), ונשאר להמיר לרצועה.
    final local = box.globalToLocal(drag.local);

    // מחוץ לגובה הרצועה — הכרטיסיה תתקבל, אבל לא למקום מדויק.
    final cross = widget.isVertical ? local.dx : local.dy;
    final crossExtent = widget.isVertical ? box.size.width : box.size.height;
    if (cross < -12 || cross > crossExtent + 12) {
      external.dropIndex.value = null;
      _insertIndex.value = null;
      return;
    }

    final next = _insertIndexFor(widget.isVertical ? local.dy : local.dx);
    external.dropIndex.value = next;
    _insertIndex.value = next;
  }

  /// הכרטיסיה נתפסת ולא האינדקס: כרטיסיה שלא השתנתה שומרת את הפונקציה גם
  /// אחרי שכרטיסיות אחרות זזו ([TabThumbnailScope.updateShouldNotify]).
  VoidCallback _previewActivator(OpenedTab tab) =>
      () => widget.onPreviewActivate?.call(tab);

  static OpenedTab? _selectedTab(ReadingTabStrip strip) {
    final index = strip.selectedIndex;
    return index != null && index < strip.tabs.length
        ? strip.tabs[index]
        : null;
  }

  void _refreshThumbnail(Object tab) {
    // צילום חסר אינו פוגע בכותרת או בניווט.
    unawaited(_thumbnails.refresh(tab).catchError((Object _) {}));
  }

  @override
  void didUpdateWidget(covariant ReadingTabStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    final tabsChanged = !listEquals(widget.tabs, oldWidget.tabs);
    if (tabsChanged) {
      _thumbnails.retainOnly(widget.tabs);
    }
    if (tabsChanged || !listEquals(_geometry.widths, widget.widths)) {
      _geometry = _TabStripGeometry.fromWidths(widget.widths);
      final drag = _inStrip.value;
      if (drag != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && identical(drag, _inStrip.value)) {
            _updateDragPosition(drag.tab, drag.offset);
          }
        });
      }
    }
    final previous = _selectedTab(oldWidget);
    final selectionChanged = !identical(previous, _selectedTab(widget));
    if (selectionChanged && previous != null) _refreshThumbnail(previous);
    if (selectionChanged || widget.selectedIndex != oldWidget.selectedIndex) {
      _revealSelected(animate: true);
    }
  }

  @override
  void dispose() {
    _externalDrag?.drag.removeListener(_onExternalDrag);
    _autoScrollTimer?.cancel();
    _scrollController.dispose();
    _insertIndex.dispose();
    _inStrip.dispose();
    super.dispose();
  }

  /// מזניק או עוצר את גלילת הקצה לפי מיקום הסמן ברצועה.
  void _updateAutoScroll(OpenedTab dragged, Offset globalOffset) {
    if (!widget.scrollable) return;

    final box = _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return _stopAutoScroll();

    final local = box.globalToLocal(globalOffset);
    final main = widget.isVertical ? local.dy : local.dx;
    final extent = widget.isVertical ? box.size.height : box.size.width;

    // רחוק מחוץ לרצועה הגרירה כבר מכוונת לאזור הקריאה, ולא לסידור מחדש.
    if (main < -_kAutoScrollEdge || main > extent + _kAutoScrollEdge) {
      return _stopAutoScroll();
    }

    var direction = 0.0;
    if (main < _kAutoScrollEdge) {
      direction = -1;
    } else if (main > extent - _kAutoScrollEdge) {
      direction = 1;
    }
    // ב-RTL אופקי הגלילה מתקדמת שמאלה, ולכן קצה המסך ההפוך מגליל קדימה.
    if (_flipsForRtl) direction = -direction;

    if (direction == 0) return _stopAutoScroll();

    _autoScrollDirection = direction;
    _autoScrollTab = dragged;
    _autoScrollOffset = globalOffset;
    _autoScrollTimer ??= Timer.periodic(_kAutoScrollTick, _onAutoScrollTick);
  }

  void _onAutoScrollTick(Timer timer) {
    if (!_scrollController.hasClients) return _stopAutoScroll();

    final position = _scrollController.position;
    final target = (position.pixels + _autoScrollDirection * _kAutoScrollStep)
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    if (target == position.pixels) return _stopAutoScroll();

    position.jumpTo(target);
    // הרצועה זזה תחת סמן שעומד במקומו, ולכן מיקום ההכנסה נמדד מחדש.
    final tab = _autoScrollTab;
    final offset = _autoScrollOffset;
    if (tab != null && offset != null) _updateDragPosition(tab, offset);
  }

  void _stopAutoScroll() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
    _autoScrollDirection = 0;
    _autoScrollTab = null;
    _autoScrollOffset = null;
  }

  /// שורת הכרטיסיות עצמה. הרצועה נמתחת על כל הרוחב הפנוי, ולכן מדידה מול
  /// גבולותיה הייתה מוסיפה את השטח הריק — וב-RTL, שבו הכרטיסיות צמודות
  /// לימין, כל ההפרש נכנס לחישוב ומיקום ההכנסה יצא תמיד 0.
  final GlobalKey _contentKey = GlobalKey();

  /// מכל הגלילה עצמו — גבולותיו הם אזורי הקצה שגלילה אוטומטית נמדדת מולם,
  /// בשונה מ-[_contentKey] שגדל עם הכרטיסיות וזז עם הגלילה.
  final GlobalKey _viewportKey = GlobalKey();

  /// גבולות הרצועה במסך, שהגרירה נשארת בתוכם עד שהיא נמשכת החוצה.
  Rect? _tearOutBounds() {
    final box = _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// ב-RTL הכרטיסיה הראשונה יושבת בימין, ולכן המרחק נמדד מהקצה הימני. בציר
  /// אנכי אין היפוך: הכרטיסיה הראשונה למעלה בשתי הכיווניות.
  bool get _flipsForRtl =>
      !widget.isVertical && Directionality.of(context) == TextDirection.rtl;

  /// מיקום ההכנסה שאליו מצביע [localMain] (מיקום מקומי לאורך ציר הרצועה).
  ///
  /// ההשוואה היא לאמצע כל כרטיסיה — כך היעד מתחלף בדיוק כשחוצים אותה,
  /// והמידות אינן חייבות להיות אחידות.
  int _insertIndexFor(double localMain) {
    final total = _geometry.totalWidth;
    final flow = _flipsForRtl ? total - localMain : localMain;
    return _geometry.insertIndexAt(flow);
  }

  /// קצה ההתחלה של קו החיווי בתוך רצועת הכרטיסיות, מוגבל לגבולותיה — קו
  /// שחורג מהן מפעיל חיתוך ב-Stack וקוצץ את קצות הכרטיסיה הנבחרת.
  double _insertLineOffset(int index) {
    final edge = _geometry.edgeAt(index);
    final total = _geometry.totalWidth;
    final visualEdge = _flipsForRtl ? total - edge : edge;
    final maxOffset = total - _kInsertLineWidth;
    if (maxOffset <= 0) return 0;
    return (visualEdge - _kInsertLineWidth / 2).clamp(0.0, maxOffset);
  }

  void _updateDragPosition(OpenedTab dragged, Offset globalOffset) {
    _updateAutoScroll(dragged, globalOffset);

    final box = _contentKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;

    final local = box.globalToLocal(globalOffset);
    final localMain = widget.isVertical ? local.dy : local.dx;
    final from = widget.tabs.indexOf(dragged);

    final flow = _flipsForRtl ? _geometry.totalWidth - localMain : localMain;
    final previous = _insertIndex.value;
    var insertIndex = _insertIndexFor(localMain);
    // כמו בכרום, ההחלפה הראשונה בגרירה פטורה מהסף.
    if (previous == null) {
      _lastMoveFlow = null;
    } else if (insertIndex != previous) {
      final last = _lastMoveFlow;
      // לא יותר ממחצית הכרטיסיה הצרה: ברצועה צפופה סף קבוע היה מדלג על
      // המקום שאחרי השכנה הבאה.
      final threshold =
          _geometry.widths.fold<double>(2 * _kReorderHysteresis, math.min) / 2;
      if (last != null && (flow - last).abs() <= threshold) {
        insertIndex = previous;
      } else {
        _lastMoveFlow = flow;
      }
    }
    _insertIndex.value = insertIndex;
    _inStrip.value = from == -1
        ? null
        : _InStripDrag(
            tab: dragged,
            from: from,
            to: insertIndex > from ? insertIndex - 1 : insertIndex,
            flow: flow,
            offset: globalOffset,
            geometry: _geometry,
          );
  }

  /// הזזת הכרטיסיה [index] לאורך הרצועה בזמן גרירה פנימית.
  Offset _inStripShift(int index) {
    final drag = _inStrip.value;
    if (drag == null || !identical(drag.geometry, _geometry)) {
      return Offset.zero;
    }
    final from = drag.from;
    final width = _geometry.widths[from];
    double shift;
    if (index == from) {
      final start = _geometry.edgeAt(from);
      shift = (drag.flow - start - width / 2).clamp(
        -start,
        _geometry.totalWidth - start - width,
      );
    } else if (index > from && index <= drag.to) {
      shift = -width;
    } else if (index < from && index >= drag.to) {
      shift = width;
    } else {
      return Offset.zero;
    }
    if (_flipsForRtl) shift = -shift;
    return widget.isVertical ? Offset(0, shift) : Offset(shift, 0);
  }

  /// כרטיסיה שנמצאת ברצועה — לסידור מחדש.
  bool _acceptsReorder(OpenedTab tab) => widget.tabs.contains(tab);

  bool _accepts(OpenedTab tab) =>
      _acceptsReorder(tab) ||
      (widget.onExternalDrop != null &&
          (widget.acceptsExternal?.call(tab) ?? false));

  void _noteTabPress(OpenedTab tab, PointerDownEvent event) {
    _tabClick = null;
    if (event.kind != PointerDeviceKind.mouse) return;
    if (event.buttons != kPrimaryMouseButton ||
        !(widget.allowsShortDropSelection?.call(event) ?? false)) {
      return;
    }
    _tabClick = (pointer: event.pointer, origin: event.position, tab: tab);
  }

  void _noteTabMove(PointerMoveEvent event) {
    final press = _tabClick;
    if (press != null &&
        press.pointer == event.pointer &&
        (event.position - press.origin).distanceSquared >
            _kTabClickJitter * _kTabClickJitter) {
      _tabClick = null;
    }
  }

  void _clearTabClick(int pointer) {
    if (_tabClick?.pointer == pointer) _tabClick = null;
  }

  void _handleShortMouseGesture(int pointer) {
    widget.onShortMouseGesture?.call();
    final press = _tabClick;
    if (press != null && press.pointer == pointer) {
      widget.onShortDropInPlace?.call(press.tab);
    }
  }

  void _completeReorder(OpenedTab tab) {
    final insertIndex = _insertIndex.value;
    _stopAutoScroll();
    _insertIndex.value = null;
    _inStrip.value = null;
    if (insertIndex == null || !_accepts(tab)) return;

    final oldIndex = widget.tabs.indexOf(tab);
    if (oldIndex == -1) {
      // כרטיסיה חיצונית נכנסת במיקום ההכנסה כמות שהוא — אין מה להסיר.
      widget.onExternalDrop?.call(tab, insertIndex);
      return;
    }

    // תיאום לקונבנציית הסרה-ואז-הכנסה: אחרי הסרת הכרטיסיה כל מיקום שאחריה
    // נסוג באחד. בלי זה גרירה ימינה הייתה נוחתת כרטיסיה אחת רחוק מדי.
    final target = insertIndex > oldIndex ? insertIndex - 1 : insertIndex;
    if (target == oldIndex) {
      if (identical(_tabClick?.tab, tab)) {
        widget.onShortDropInPlace?.call(tab);
      }
      return;
    }

    widget.onReorder(tab, target);
  }

  @override
  Widget build(BuildContext context) {
    // כניסה ויציאה מעדכנות את DragTarget גם כשהרצועה עצמה לא השתנתה.
    final strip = _buildStrip();
    final target = DragTarget<OpenedTab>(
      onWillAcceptWithDetails: (details) {
        if (!_accepts(details.data)) return false;
        _updateDragPosition(details.data, details.offset);
        return true;
      },
      onMove: (details) {
        if (_accepts(details.data)) {
          _updateDragPosition(details.data, details.offset);
        }
      },
      onLeave: (_) {
        _stopAutoScroll();
        _insertIndex.value = null;
        _inStrip.value = null;
      },
      onAcceptWithDetails: (details) => _completeReorder(details.data),
      builder: (_, _, _) => strip,
    );
    if (widget.onShortDropInPlace == null) return target;
    return Listener(
      onPointerDown: (event) {
        // לחיצה בשטח הריק לא עוברת דרך ה-Listener של כרטיסיה.
        if (_tabClick?.pointer != event.pointer) _tabClick = null;
      },
      onPointerMove: _noteTabMove,
      onPointerCancel: (event) => _clearTabClick(event.pointer),
      onPointerUp: (event) {
        if (_tabClick?.pointer != event.pointer) return;
        // יעד הגרירה מקבל את השחרור אחרי ה-Listener.
        scheduleMicrotask(() => _clearTabClick(event.pointer));
      },
      child: target,
    );
  }

  Widget _buildStrip() {
    // הרצועה נמתחת על כל הרוחב הפנוי ולא מתכווצת לרוחב הכרטיסיות: השטח
    // שנותר הוא "האזור הריק" שגרירת חלון ולחיצה כפולה למסך מלא מסתמכות
    // על קיומו.
    final isVertical = widget.isVertical;
    return SizedBox(
      width: isVertical ? null : double.infinity,
      height: isVertical ? double.infinity : null,
      // ברצועה האופקית הגלילה מנוטרלת: הרוחבים מחושבים כך שכל הכרטיסיות
      // ייכנסו, אבל בפריים הראשון — לפני שאזור הכרטיסיות נמדד — הם לפי
      // רוחב המסך. בלי מכל שגולש בשקט אותו פריים היה זורק overflow.
      child: SingleChildScrollView(
        key: _viewportKey,
        controller: _scrollController,
        scrollDirection: widget.axis,
        physics: widget.scrollable
            ? null
            : const NeverScrollableScrollPhysics(),
        // רצועה שאינה נגללת לא חותכת: הכרטיסיה הפעילה מציירת "כנף" מחוץ
        // לגבולותיה, וחיתוך בקצה הרצועה היה מעקם אותה.
        clipBehavior: widget.scrollable ? Clip.hardEdge : Clip.none,
        // קו החיווי יושב באותו Stack עם הרצועה, ולכן באותה מערכת
        // קואורדינטות שבה נמדד מיקום ההכנסה.
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Flex(
              key: _contentKey,
              direction: widget.axis,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < widget.tabs.length; i++)
                  _DraggableTab(
                    key: ObjectKey(widget.tabs[i]),
                    tab: widget.tabs[i],
                    axis: widget.axis,
                    extent: widget.widths[i],
                    crossExtent: widget.crossExtent,
                    requireLongPress: widget.requireLongPressToDrag,
                    draggable:
                        widget.tabs.length > 1 || widget.singleTabDraggable,
                    touchDrag: _touchDrag,
                    touchDragAffinity: widget.scrollable
                        ? (isVertical ? Axis.horizontal : Axis.vertical)
                        : null,
                    stripColor: widget.stripColor,
                    onShortMouseGesture: _handleShortMouseGesture,
                    inStrip: _inStrip,
                    tearOutBounds: _tearOutBounds,
                    onTearOutChanged: widget.onTearOutChanged,
                    onPointerDown: widget.onShortDropInPlace == null
                        ? null
                        : _noteTabPress,
                    onDragStarted: widget.onDragStarted == null
                        ? null
                        : (cancelDrag, session) => widget.onDragStarted!(
                            widget.tabs[i],
                            cancelDrag,
                            session,
                          ),
                    onTabSnapshot: widget.onTabSnapshot == null
                        ? null
                        : (preview, generation) => widget.onTabSnapshot!(
                            widget.tabs[i],
                            preview,
                            generation,
                          ),
                    onDroppedOutside: widget.onDroppedOutside == null
                        ? null
                        : (session) =>
                              widget.onDroppedOutside!(widget.tabs[i], session),
                    // גרירה שהסתיימה מחוץ לרצועה אינה מפעילה onLeave,
                    // ולכן קו החיווי מנוקה גם כאן.
                    onDragFinished: (session) {
                      _stopAutoScroll();
                      if (mounted) {
                        _insertIndex.value = null;
                        _inStrip.value = null;
                      }
                      widget.onDragFinishedAnywhere?.call(session);
                    },
                    child: ValueListenableBuilder<_InStripDrag?>(
                      valueListenable: _inStrip,
                      builder: (context, _, child) => Transform.translate(
                        offset: _inStripShift(i),
                        child: child,
                      ),
                      child: TabThumbnailScope(
                        tab: widget.tabs[i],
                        cache: _thumbnails,
                        selected: i == widget.selectedIndex,
                        onActivate: widget.onPreviewActivate == null
                            ? null
                            : _previewActivator(widget.tabs[i]),
                        child: widget.tabBuilder(
                          widget.tabs[i],
                          i,
                          widget.widths[i],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            ListenableBuilder(
              listenable: Listenable.merge([_insertIndex, _inStrip]),
              builder: (context, child) {
                final index = _insertIndex.value;
                if (index == null || _inStrip.value != null) {
                  return const SizedBox.shrink();
                }
                return _InsertIndicator(
                  axis: widget.axis,
                  offset: _insertLineOffset(index),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// גבולות מצטברים של הכרטיסיות: נבנים רק כשמערך הרוחבים מתעדכן, וכל
/// תזוזת מצביע מחפשת בהם במקום לסרוק את הכרטיסיות שוב.
class _TabStripGeometry {
  final List<double> widths;
  final List<double> _edges;
  final List<double> _midpoints;

  const _TabStripGeometry._(this.widths, this._edges, this._midpoints);

  factory _TabStripGeometry.fromWidths(List<double> widths) {
    final edges = <double>[0];
    final midpoints = <double>[];
    var total = 0.0;
    for (final width in widths) {
      midpoints.add(total + width / 2);
      total += width;
      edges.add(total);
    }
    return _TabStripGeometry._(List.unmodifiable(widths), edges, midpoints);
  }

  double get totalWidth => _edges.last;

  double edgeAt(int index) => _edges[index.clamp(0, _edges.length - 1)];

  int insertIndexAt(double flowX) {
    var lower = 0;
    var upper = _midpoints.length;
    while (lower < upper) {
      final middle = (lower + upper) ~/ 2;
      if (flowX < _midpoints[middle]) {
        upper = middle;
      } else {
        lower = middle + 1;
      }
    }
    return lower;
  }
}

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

/// קו המסמן היכן הכרטיסיה הנגררת תיכנס — אנכי ברצועה אופקית ולהפך.
class _InsertIndicator extends StatelessWidget {
  final Axis axis;

  /// קצה ההתחלה של הקו, כבר ממורכז על נקודת ההכנסה ומוגבל לגבולות הרצועה.
  final double offset;

  const _InsertIndicator({required this.axis, required this.offset});

  @override
  Widget build(BuildContext context) {
    final isVertical = axis == Axis.vertical;
    return Positioned(
      top: isVertical ? offset : 4,
      bottom: isVertical ? null : 4,
      left: isVertical ? 4 : offset,
      right: isVertical ? 4 : null,
      width: isVertical ? null : _kInsertLineWidth,
      height: isVertical ? _kInsertLineWidth : null,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primary,
            borderRadius: BorderRadius.circular(_kInsertLineWidth / 2),
          ),
        ),
      ),
    );
  }
}
