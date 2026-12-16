import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// דגל "priming" פעיל: בזמן שהוא true, שינויי הבחירה הם זמניים (פקודות-הכנה
/// לנעילת קצה ה-focus) ואין לעבד אותם ב-`onSelectionChanged` של האפליקציה
/// (שמירת טקסט/סנכרון/prefetch). מטפלי הבחירה בודקים אותו ויוצאים מוקדם.
bool rtlSelectionPriming = false;

/// האם ניווט ברמת מילה משתמש ב-Alt בפלטפורמה הנתונה.
///
/// macOS ו-iOS משתמשות ב-Alt; שאר הפלטפורמות משתמשות ב-Ctrl.
bool usesAltForWordNavigation([TargetPlatform? platform]) {
  final resolvedPlatform = platform ?? defaultTargetPlatform;
  return resolvedPlatform == TargetPlatform.macOS ||
      resolvedPlatform == TargetPlatform.iOS;
}

/// האם באזור הבחירה הממוקד יש קצוות בחירה.
bool hasFocusedSelectableRegionSelection() {
  final region = FocusManager.instance.primaryFocus?.context
      ?.findAncestorStateOfType<SelectableRegionState>();
  return region != null && (_selectionEndpoints(region)?.length ?? 0) >= 2;
}

List<TextSelectionPoint>? _selectionEndpoints(SelectableRegionState state) {
  try {
    return state.selectionEndpoints;
  } on TypeError {
    // ב-Flutter ה-getter מפעיל null assertion כשאין קצוות בחירה.
    return null;
  }
}

/// האם לשני קצוות הבחירה יש נקודת בחירה. קצה שנגלל מחוץ לתצוגה מאבד אותה:
/// [SelectableRegionState.selectionEndpoints] משכפל אז את הקצה השני, והרחבת
/// הבחירה של Flutter עצמה זורקת Null check (`startSelectionPoint!`).
bool _hasBothSelectionPoints(SelectableRegionState state) {
  try {
    state
      ..startGlyphHeight
      ..endGlyphHeight;
    return true;
  } on TypeError {
    return false;
  }
}

({RenderParagraph paragraph, Offset local})? _hitSelectionEdge(
  SelectableRegionState state,
  RenderBox root,
  List<TextSelectionPoint> points,
  int index,
) {
  final point = points[index].point;
  final other = points[1 - index].point;
  final height = index == 0 ? state.startGlyphHeight : state.endGlyphHeight;
  final inside = point + Offset((other.dx - point.dx).sign, -height / 2);
  final hit = BoxHitTestResult();
  root.hitTest(hit, position: inside);
  for (final entry in hit.path) {
    final paragraph = entry.target;
    if (paragraph is RenderParagraph) {
      return (
        paragraph: paragraph,
        local: paragraph.globalToLocal(root.localToGlobal(inside)),
      );
    }
  }
  return null;
}

// --- מעקב כיוון גרירת הבחירה (לזיהוי קצה ה-focus) ---
// `selectionEndpoints` הציבורי ממיין לפי Y, ולכן בבחירה רב-שורתית אי אפשר
// לדעת מתוכו מי ה-base ומי ה-extent (כיוון הגרירה). לכן עוקבים אחר היסטוריית
// הטקסט הנבחר: הצד שבו הבחירה גדלה/התכווצה הוא קצה ה-focus.
String? _rtlLastSel;
bool? _rtlReversed; // האם ה-focus גדל בקצה ה*סוף* של המחרוזת (offset גבוה).

/// הסקת כיוון הגרירה האחרון: true = ה-focus בקצה הסוף (offset גבוה),
/// false = ה-focus בקצה ההתחלה (offset נמוך), null = לא ידוע.
bool? get rtlInferredReversed => _rtlReversed;

/// מעדכן את ה-tracker לפי שינוי בחירה אמיתי (לא priming).
void trackRtlSelection(String? text) {
  if (rtlSelectionPriming) return;
  final t = text ?? '';
  final last = _rtlLastSel ?? '';
  if (t.isEmpty) {
    _rtlLastSel = '';
    _rtlReversed = null;
    return;
  }
  if (last.isEmpty || t == last) {
    _rtlLastSel = t;
    return;
  }
  if (t.length > last.length) {
    if (t.startsWith(last)) {
      _rtlReversed = true; // גדל בסוף
    } else if (t.endsWith(last)) {
      _rtlReversed = false; // גדל בהתחלה
    } else {
      _rtlReversed = null;
    }
  } else if (last.length > t.length) {
    if (last.startsWith(t)) {
      _rtlReversed = true; // התכווץ מהסוף → focus בסוף
    } else if (last.endsWith(t)) {
      _rtlReversed = false; // התכווץ מההתחלה → focus בהתחלה
    } else {
      _rtlReversed = null;
    }
  } else {
    _rtlReversed = null;
  }
  _rtlLastSel = t;
}

// זהות אזור הבחירה (SelectableRegionState) האחרון שעליו פעל ה-Action. ה-tracker
// הוא גלובלי, ולכן כיוון גרירה שנשאר מאזור אחד עלול לזהם בחירה רב-שורתית באזור
// אחר. שומרים הפניה חלשה (לא מעכבים GC) ומאפסים את ה-tracker כשהאזור משתנה.
WeakReference<Object>? _rtlLastRegion;

/// מאפס את ה-tracker אם אזור הבחירה הממוקד שונה מהאזור הקודם — מונע זליגת
/// כיוון גרירה בין SelectionArea-ים שונים.
void _resetRtlTrackerIfRegionChanged(Object region) {
  if (!identical(_rtlLastRegion?.target, region)) {
    _rtlReversed = null;
    _rtlLastSel = null;
    _rtlLastRegion = WeakReference<Object>(region);
  }
}

/// Intent ביניים: בקשת הרחבת בחירה לפי הכיוון ה*פיזי* של מקש החץ
/// (שמאל/ימין), לפני הכרעת הכיוון הלוגי (`forward`).
@immutable
class _PhysicalExtendSelectionIntent extends Intent {
  const _PhysicalExtendSelectionIntent({
    required this.physicalLeft,
    required this.word,
    this.collapse = false,
  });

  /// האם נלחץ חץ שמאל (אחרת — חץ ימין).
  final bool physicalLeft;

  /// האם זו פעולה ברמת מילה (Ctrl/Alt+חץ) ולא ברמת תו.
  final bool word;

  /// true = הזזת סמן בלי Shift (הבחירה מתכווצת), false = הרחבת בחירה.
  final bool collapse;
}

/// מתקן את כיוון מקשי Shift+חץ בבחירת טקסט RTL.
///
/// רקע: ב-`SelectableRegion` של Flutter מקשי החצים אינם מתחשבים בכיווניות
/// (flutter/flutter#78660 ואחרים). מיירטים Shift+חץ (הרחבת בחירה) וגם
/// Ctrl/Alt+חץ בלי Shift (הזזת סמן מילה). ב-LTR ה-widget שקוף.
class RtlSelectionShortcuts extends StatelessWidget {
  const RtlSelectionShortcuts({super.key, required this.child});

  final Widget child;

  static const Map<ShortcutActivator, Intent> _charShortcuts =
      <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.arrowLeft, shift: true):
            _PhysicalExtendSelectionIntent(physicalLeft: true, word: false),
        SingleActivator(LogicalKeyboardKey.arrowRight, shift: true):
            _PhysicalExtendSelectionIntent(physicalLeft: false, word: false),
        SingleActivator(LogicalKeyboardKey.arrowUp, shift: true):
            _LockSelectionEdgeIntent(forward: false),
        SingleActivator(LogicalKeyboardKey.arrowDown, shift: true):
            _LockSelectionEdgeIntent(forward: true),
      };

  // רמת מילה: Ctrl ב-Windows/Linux, Alt ב-macOS/iOS — תואם למיפוי הפלטפורמה
  // של Flutter (ב-Windows/Linux Alt+חץ שמור לקפיצת שורה ואסור לדרוס אותו).
  static const Map<ShortcutActivator, Intent>
  _ctrlWordShortcuts = <ShortcutActivator, Intent>{
    SingleActivator(LogicalKeyboardKey.arrowLeft, shift: true, control: true):
        _PhysicalExtendSelectionIntent(physicalLeft: true, word: true),
    SingleActivator(LogicalKeyboardKey.arrowRight, shift: true, control: true):
        _PhysicalExtendSelectionIntent(physicalLeft: false, word: true),
    SingleActivator(
      LogicalKeyboardKey.arrowLeft,
      control: true,
    ): _PhysicalExtendSelectionIntent(
      physicalLeft: true,
      word: true,
      collapse: true,
    ),
    SingleActivator(
      LogicalKeyboardKey.arrowRight,
      control: true,
    ): _PhysicalExtendSelectionIntent(
      physicalLeft: false,
      word: true,
      collapse: true,
    ),
  };

  static const Map<ShortcutActivator, Intent> _altWordShortcuts =
      <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.arrowLeft, shift: true, alt: true):
            _PhysicalExtendSelectionIntent(physicalLeft: true, word: true),
        SingleActivator(LogicalKeyboardKey.arrowRight, shift: true, alt: true):
            _PhysicalExtendSelectionIntent(physicalLeft: false, word: true),
        SingleActivator(
          LogicalKeyboardKey.arrowLeft,
          alt: true,
        ): _PhysicalExtendSelectionIntent(
          physicalLeft: true,
          word: true,
          collapse: true,
        ),
        SingleActivator(
          LogicalKeyboardKey.arrowRight,
          alt: true,
        ): _PhysicalExtendSelectionIntent(
          physicalLeft: false,
          word: true,
          collapse: true,
        ),
      };

  static final Map<ShortcutActivator, Intent> _ctrlPlatformShortcuts = {
    ..._charShortcuts,
    ..._ctrlWordShortcuts,
    for (final control in [false, true]) ...{
      SingleActivator(LogicalKeyboardKey.home, shift: true, control: control):
          const _LockSelectionEdgeIntent(forward: false),
      SingleActivator(LogicalKeyboardKey.end, shift: true, control: control):
          const _LockSelectionEdgeIntent(forward: true),
    },
  };

  static final Map<ShortcutActivator, Intent> _altPlatformShortcuts = {
    ..._charShortcuts,
    ..._altWordShortcuts,
  };

  /// מקש הבחירה שמתאים ל-[event] במיפוי הזה, לתצוגה שמנהלת בחירה בעצמה.
  /// [control]: Ctrl+Home/End (קצה המסמך); [collapse]: חץ בלי Shift.
  static ({LogicalKeyboardKey key, bool word, bool collapse, bool control})?
  match(KeyEvent event) {
    final shortcuts = usesAltForWordNavigation()
        ? _altPlatformShortcuts
        : _ctrlPlatformShortcuts;
    for (final MapEntry(:key, :value) in shortcuts.entries) {
      if (key is! SingleActivator ||
          !key.accepts(event, HardwareKeyboard.instance)) {
        continue;
      }
      final horizontal = value is _PhysicalExtendSelectionIntent ? value : null;
      return (
        key: key.trigger,
        word: horizontal?.word ?? false,
        collapse: horizontal?.collapse ?? false,
        control: key.control,
      );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    // קיצור-דרך: בתת-עץ LTR לחלוטין אין צורך להתקין Shortcuts. ההכרעה
    // הסופית לכל לחיצה נעשית לפי כיווניות ה*יעד הממוקד* (ראו ה-Action), כך
    // שאזור LTR מקונן בתוך wrapper RTL לא יקבל לוגיקת RTL.
    if (Directionality.maybeOf(context) != TextDirection.rtl) {
      return child;
    }
    return Shortcuts(
      shortcuts: usesAltForWordNavigation()
          ? _altPlatformShortcuts
          : _ctrlPlatformShortcuts,
      child: Actions(
        actions: <Type, Action<Intent>>{
          _PhysicalExtendSelectionIntent: _PhysicalExtendSelectionAction(),
          _LockSelectionEdgeIntent: _LockSelectionEdgeAction(),
        },
        child: child,
      ),
    );
  }
}

class _PhysicalExtendSelectionAction
    extends Action<_PhysicalExtendSelectionIntent> {
  /// סימון "טיפלנו": מוחזר כאשר ניגשנו ליעד בחירה אמיתי (שדה קלט או
  /// SelectableRegion), גם אם הפעולה הפנימית החזירה null. מאפשר ל-
  /// [toKeyEventResult] להבדיל בין "טיפלנו" (בלע את המקש) לבין "אין יעד"
  /// (משחרר את המקש להמשך טיפול במעלה העץ).
  static const Object _handled = Object();

  @override
  Object? invoke(_PhysicalExtendSelectionIntent intent) {
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext == null) {
      return null;
    }

    // ההכרעה לפי כיווניות ה*יעד הממוקד*, לא לפי מיקום ה-wrapper. אזור LTR
    // מקונן בתוך wrapper RTL לא יקבל לוגיקת RTL — נשחרר את המקש לברירת המחדל.
    if (Directionality.maybeOf(focusContext) != TextDirection.rtl) {
      return null;
    }

    // --- שדה קלט (EditableText/Quill) ---
    // ברמת תו Flutter כבר מהפך נכון לפי כיווניות → כיוון לוגי מקורי. ברמת
    // מילה Flutter אינו מהפך (באג) → מהפכים.
    if (isTextInputContext(focusContext)) {
      final forward = intent.word ? intent.physicalLeft : !intent.physicalLeft;
      _dispatch(
        focusContext,
        word: intent.word,
        forward: forward,
        collapse: intent.collapse,
      );
      return _handled;
    }

    final state = focusContext.findAncestorStateOfType<SelectableRegionState>();
    if (state == null) {
      // אין EditableText ואין SelectableRegion — אין מה להרחיב; אל תבלע את
      // המקש (כדי לא לחסום גלילה/קיצורים אחרים במעלה העץ).
      return null;
    }

    // ב-SelectableRegion אין סמן — הפריימוורק מתעלם מ-collapseSelection
    // והפעולה תמיד מרחיבה, ולכן ממשיכים למסלול ה-priming הרגיל.

    // איפוס ה-tracker הגלובלי בעת מעבר בין אזורי בחירה — כיוון גרירה שנשאר
    // מאזור קודם לא יזהם בחירה רב-שורתית באזור הנוכחי.
    _resetRtlTrackerIfRegionChanged(state);

    final points = _selectionEndpoints(state);
    // קצה מחוץ לתצוגה: אין לאן להרחיב, וברירת המחדל של Flutter זורקת.
    if (points != null && !_hasBothSelectionPoints(state)) return _handled;
    if (points != null && points.length >= 2) {
      final root = state.context.findRenderObject();
      if (root is RenderBox) {
        final start = _hitSelectionEdge(state, root, points, 0)?.paragraph;
        if (start?.textDirection == TextDirection.ltr &&
            identical(
              start,
              _hitSelectionEdge(state, root, points, 1)?.paragraph,
            )) {
          return null;
        }
      }
    }
    final geo = _selectionGeometry(points);
    if (geo == null) {
      // בלי בחירה Ctrl/Alt+חץ לא עושה דבר ב-SelectableRegion.
      if (intent.collapse) return null;
      // יש SelectableRegion אך אין בחירה פעילה — היפוך פשוט.
      _dispatch(focusContext, word: intent.word, forward: intent.physicalLeft);
      return _handled;
    }

    // בחציית שורות, selectionEndpoints ממיין לפי Y ומאבד את כיוון הגרירה.
    // המעקב אחר שינויי הטקסט שומר איזה קצה זז במהלך הגרירה.
    final bool myReversed;
    if (geo.multiLine) {
      myReversed = rtlInferredReversed ?? true;
    } else {
      myReversed = geo.reversed;
    }
    // Flutter מסיק היפוך לפי X בשורה אחת ולפי Y בחציית שורות.
    final frameworkReversed = geo.multiLine ? !myReversed : myReversed;
    final lockForward = !frameworkReversed;

    rtlSelectionPriming = true;
    try {
      // שתי הפעולות נועלות את קצה הבחירה הפעיל ומשחזרות את הטווח.
      _dispatch(focusContext, word: false, forward: lockForward);
      _dispatch(focusContext, word: false, forward: !lockForward);
    } finally {
      rtlSelectionPriming = false;
    }
    _dispatch(focusContext, word: intent.word, forward: intent.physicalLeft);
    return _handled;
  }

  @override
  KeyEventResult toKeyEventResult(
    _PhysicalExtendSelectionIntent intent,
    Object? invokeResult,
  ) {
    // בלע את המקש רק אם באמת טיפלנו ביעד בחירה; אחרת השאר ignored כדי
    // ש-Shortcuts/ברירת המחדל במעלה העץ יוכלו לטפל בו.
    return identical(invokeResult, _handled)
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  Object? _dispatch(
    BuildContext context, {
    required bool word,
    required bool forward,
    bool collapse = false,
  }) {
    final Intent intent = word
        ? ExtendSelectionToNextWordBoundaryIntent(
            forward: forward,
            collapseSelection: collapse,
          )
        : ExtendSelectionByCharacterIntent(
            forward: forward,
            collapseSelection: collapse,
          );
    return Actions.maybeInvoke(context, intent);
  }

  /// גאומטריית הבחירה הנוכחית ב-[SelectableRegion] הממוקד, מתוך
  /// [SelectableRegionState.selectionEndpoints] (getter ציבורי המחזיר
  /// `[base, extent]` — ממוין רק לפי Y).
  ///
  /// - [multiLine]: הקצוות בגבהים שונים (הפרש Y משמעותי).
  /// - [reversed]: בשורה-אחת, האם ה-base נמצא ימינה מה-extent (גרירה "קדימה",
  ///   מהסוף להתחלה). נגזר מהשוואת X של שני הקצוות (שב-single-line נשמרים
  ///   בסדר base→extent). חסר משמעות ב-multiLine (ה-getter ממיין לפי Y).
  ///
  /// מחזיר null כשאין בחירה פעילה או שאי אפשר לקבוע.
  ({bool multiLine, bool reversed})? _selectionGeometry(
    List<TextSelectionPoint>? points,
  ) {
    if (points == null || points.length < 2) return null;
    final base = points.first.point;
    final extent = points.last.point;
    if ((base.dy - extent.dy).abs() > 1.0) {
      return (multiLine: true, reversed: false);
    }
    return (multiLine: false, reversed: base.dx > extent.dx);
  }
}

/// הרחבת בחירה ש-Flutter מבצע בעצמו לפי שורות (Shift+למטה/למעלה,
/// Shift+Home/End, Ctrl+Shift+Home/End). [forward] = לכיוון סוף הטקסט.
@immutable
class _LockSelectionEdgeIntent extends Intent {
  const _LockSelectionEdgeIntent({required this.forward});

  final bool forward;
}

/// נועל קצה בחירה RTL באותה פסקה: Flutter מכריע בין קצוות באותה שורה לפי X כ-LTR.
/// בשאר המקרים משאיר את הטיפול ל-Flutter.
class _LockSelectionEdgeAction extends Action<_LockSelectionEdgeIntent> {
  static const Object _swallowKey = Object();

  @override
  Object? invoke(_LockSelectionEdgeIntent intent) {
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext == null ||
        Directionality.maybeOf(focusContext) != TextDirection.rtl ||
        isTextInputContext(focusContext)) {
      return null;
    }
    final state = focusContext.findAncestorStateOfType<SelectableRegionState>();
    final points = state == null ? null : _selectionEndpoints(state);
    // קצה מחוץ לתצוגה: אין לאן להרחיב, וברירת המחדל של Flutter זורקת.
    if (points != null && !_hasBothSelectionPoints(state!)) return _swallowKey;
    if (points == null ||
        points.length < 2 ||
        (points.first.point.dy - points.last.point.dy).abs() > 1.0 ||
        !_hasRtlSelectionEdges(state!, points)) {
      return null;
    }
    rtlSelectionPriming = true;
    try {
      for (final forward in [!intent.forward, intent.forward]) {
        Actions.maybeInvoke(
          focusContext,
          ExtendSelectionByCharacterIntent(
            forward: forward,
            collapseSelection: false,
          ),
        );
      }
    } finally {
      rtlSelectionPriming = false;
    }
    return null;
  }

  bool _hasRtlSelectionEdges(
    SelectableRegionState state,
    List<TextSelectionPoint> points,
  ) {
    final root = state.context.findRenderObject();
    if (root is! RenderBox) return false;
    RenderParagraph? selectedParagraph;
    for (var i = 0; i < 2; i++) {
      final hit = _hitSelectionEdge(state, root, points, i);
      if (hit == null) return false;
      final (paragraph: paragraph, local: local) = hit;
      if (selectedParagraph != null &&
          !identical(selectedParagraph, paragraph)) {
        return false;
      }
      selectedParagraph = paragraph;
      final word = paragraph.getWordBoundary(
        paragraph.getPositionForOffset(local),
      );
      final boxes = paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: word.start, extentOffset: word.end),
          )
          .where((box) => box.toRect().contains(local));
      if (boxes.isEmpty ||
          boxes.any((box) => box.direction != TextDirection.rtl)) {
        return false;
      }
    }
    return true;
  }

  @override
  KeyEventResult toKeyEventResult(
    _LockSelectionEdgeIntent intent,
    Object? invokeResult,
  ) => identical(invokeResult, _swallowKey)
      ? KeyEventResult.handled
      : KeyEventResult.ignored;
}

/// האם ה-context הנתון נמצא בתוך שדה קלט טקסטואלי (כולל עורכי Quill,
/// שאינם `EditableText` רגיל).
bool isTextInputContext(BuildContext context) {
  if (context.widget is EditableText) return true;
  var found = false;
  context.visitAncestorElements((element) {
    if (element.widget is EditableText) {
      found = true;
      return false;
    }
    final name = element.widget.runtimeType.toString();
    if (name.contains('RawEditor') || name.contains('QuillEditor')) {
      found = true;
      return false;
    }
    return true;
  });
  return found;
}
