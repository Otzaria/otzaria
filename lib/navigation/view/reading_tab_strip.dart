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

part 'reading_tab_strip_drag.dart';
part 'reading_tab_strip_draggable_tab.dart';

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
