// lib/widgets/navigation/app_top_bar.dart
//
// AppTopBar — סרגל עליון בסגנון Chrome / M3.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind, PointerDownEvent;
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/navigation/app_top_bar_overflow.dart';
import 'package:otzaria/widgets/widgets_exports.dart';

export 'package:otzaria/widgets/navigation/app_top_bar_overflow.dart'
    show AppTopBarFoldedActions, AppTopBarMenuAction, AppTopBarPriority;

// ─────────────────────────────────────────────────────────────────────────────
//  AppTopBarItem
// ─────────────────────────────────────────────────────────────────────────────

class AppTopBarItem {
  final Widget widget;
  final bool dividerBefore;
  final bool flexible;

  /// עד כמה הפריט חיוני. כשפריטי ההתחלה (או הסיום) לא נכנסים ברוחב הסרגל,
  /// הפריטים ב-[AppTopBarPriority.low] ואז ב-[AppTopBarPriority.normal] עוברים
  /// לתפריט "עוד ⋮". ברירת המחדל [AppTopBarPriority.critical]: הפריט נשאר
  /// בסרגל תמיד.
  final AppTopBarPriority priority;

  /// איך הפריט נראה בתפריט "עוד ⋮". חובה לפריט שאינו critical.
  final AppTopBarMenuAction? menuAction;

  const AppTopBarItem({
    required this.widget,
    this.dividerBefore = false,
    this.flexible = false,
    this.priority = AppTopBarPriority.critical,
    this.menuAction,
  }) : assert(
         priority == AppTopBarPriority.critical || menuAction != null,
         'פריט שיכול לעבור ל"עוד" חייב menuAction',
       ),
       assert(
         priority == AppTopBarPriority.critical || !flexible,
         'פריט גמיש אינו יכול לעבור ל"עוד"',
       );

  bool get foldable => priority != AppTopBarPriority.critical;
}

// ─────────────────────────────────────────────────────────────────────────────
//  AppTopBarTitle
// ─────────────────────────────────────────────────────────────────────────────

/// כותרת בסרגל העליון. גובה הסרגל קבוע, ולכן הטקסט של הכותרת גדל עם הגדלת
/// הטקסט של המערכת רק עד [AppTopBar.maxTextScale]. שדות חיפוש עטופים ב-[AppTopBarField]
/// (תקרה 1.6), וכפתורים גדלים כרגיל.
class AppTopBarTitle extends StatelessWidget {
  final Widget child;

  const AppTopBarTitle({super.key, required this.child});

  @override
  Widget build(BuildContext context) => MediaQuery.withClampedTextScaling(
    maxScaleFactor: AppTopBar.maxTextScale,
    child: child,
  );
}

/// שדה בסרגל העליון (חיפוש, מיקום דף ב-PDF). הטקסט בו גדל עם הטקסט של המערכת
/// עד [AppTopBar.maxFieldTextScale] — תקרה גבוהה מזו של הכותרת, כי זה טקסט
/// שהמשתמש מקליד וקורא, והשדה גמיש בגובהו.
class AppTopBarField extends StatelessWidget {
  final Widget child;

  const AppTopBarField({super.key, required this.child});

  @override
  Widget build(BuildContext context) => MediaQuery.withClampedTextScaling(
    maxScaleFactor: AppTopBar.maxFieldTextScale,
    child: child,
  );
}

// ─────────────────────────────────────────────────────────────────────────────
//  AppTopBarScope
// ─────────────────────────────────────────────────────────────────────────────

/// בונה פריטים ל-[AppTopBar]. נקרא מתוך build של הסרגל עם ה-context שלו,
/// כך שתלות שנרשמת בו (InheritedWidget, `context.select`) בונה אותו מחדש.
typedef AppTopBarItemsBuilder = List<AppTopBarItem> Function(
  BuildContext context,
  bool compact,
);

/// פריטים שהסביבה מוסיפה לכל [AppTopBar] שמתחתיה, בלי שהסרגל יכיר את
/// מקורם — למשל ידית גרירה בחלונית מפוצלת, או יציאה ממסך מלא.
///
/// scope פנימי מצטרף לחיצוני: פריטי ההתחלה של החיצוני קודמים, ופריטי הסיום
/// שלו אחרונים. כדאי להעביר פונקציות קבועות (top-level/static), כדי שבנייה
/// מחדש של ה-scope לא תבנה מחדש את הסרגלים.
class AppTopBarScope extends StatelessWidget {
  final AppTopBarItemsBuilder? leading;
  final AppTopBarItemsBuilder? trailing;

  /// כשמוגדר, הסרגלים שמתחת לא תופסים גובה ומוצגים מעל התוכן רק בריחוף
  /// בראשם או במיקוד מקלדת. null יורש מה-scope החיצוני.
  final bool? autoHide;

  /// נקרא כשחלונית פעילה עוברת להסתרה, עם ה-context שלה.
  final ValueSetter<BuildContext>? onAutoHideEntered;
  final Widget child;

  const AppTopBarScope({
    super.key,
    this.leading,
    this.trailing,
    this.autoHide,
    this.onAutoHideEntered,
    required this.child,
  });

  static ValueSetter<BuildContext>? _onAutoHideEnteredOf(BuildContext context) {
    for (
      _AppTopBarScopeData? s = context
          .getInheritedWidgetOfExactType<_AppTopBarScopeData>();
      s != null;
      s = s.parent
    ) {
      if (s.onAutoHideEntered != null) return s.onAutoHideEntered;
    }
    return null;
  }

  static bool _autoHideOf(BuildContext context) {
    for (
      _AppTopBarScopeData? s = context
          .dependOnInheritedWidgetOfExactType<_AppTopBarScopeData>();
      s != null;
      s = s.parent
    ) {
      if (s.autoHide != null) return s.autoHide!;
    }
    return false;
  }

  static List<AppTopBarItem> _collect(
    BuildContext context,
    bool compact, {
    required bool leading,
  }) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<_AppTopBarScopeData>();
    if (scope == null) return const [];
    final items = <AppTopBarItem>[];
    for (_AppTopBarScopeData? s = scope; s != null; s = s.parent) {
      final builder = leading ? s.leading : s.trailing;
      if (builder == null) continue;
      final built = builder(context, compact);
      if (leading) {
        items.insertAll(0, built);
      } else {
        items.addAll(built);
      }
    }
    return items;
  }

  @override
  Widget build(BuildContext context) {
    return _AppTopBarScopeData(
      parent: context.dependOnInheritedWidgetOfExactType<_AppTopBarScopeData>(),
      leading: leading,
      trailing: trailing,
      autoHide: autoHide,
      onAutoHideEntered: onAutoHideEntered,
      child: child,
    );
  }
}

class _AppTopBarScopeData extends InheritedWidget {
  final _AppTopBarScopeData? parent;
  final AppTopBarItemsBuilder? leading;
  final AppTopBarItemsBuilder? trailing;
  final bool? autoHide;
  final ValueSetter<BuildContext>? onAutoHideEntered;

  const _AppTopBarScopeData({
    required this.parent,
    required this.leading,
    required this.trailing,
    required this.autoHide,
    required this.onAutoHideEntered,
    required super.child,
  });

  @override
  bool updateShouldNotify(_AppTopBarScopeData oldWidget) =>
      parent != oldWidget.parent ||
      leading != oldWidget.leading ||
      trailing != oldWidget.trailing ||
      autoHide != oldWidget.autoHide;
}

// ─────────────────────────────────────────────────────────────────────────────
//  AppTopBar
// ─────────────────────────────────────────────────────────────────────────────

/// סרגל עליון אחיד לכל מסכי האפליקציה.
///
/// תכונות:
/// - שורה ראשית: [leadingItems] | [center] | [trailingItems]
/// - שורה שניה אופציונלית עם אנימציית גלילה (SizeTransition + FadeTransition)
/// - הצפיפות נקראת מ-[AppDensity] שב-Theme
/// - [secondaryRowVisible] – ValueNotifier חיצוני לשליטה בשורה שניה
/// - [scrollDebounceMs] – debounce למניעת flicker בגלילה (ברירת מחדל: 80ms)
class AppTopBar extends StatefulWidget {
  final List<AppTopBarItem> leadingItems;
  final Widget? center;
  final List<AppTopBarItem> trailingItems;
  final Widget? secondaryRow;
  final ValueNotifier<bool>? secondaryRowVisible;
  final ValueNotifier<double>? totalHeightNotifier;

  /// דיבאונס לעדכון השורה השניה (ms) — מונע rebuild חוזר בגלילה מהירה.
  final int scrollDebounceMs;

  /// override נקודתי לצבע הסרגל — נועד למסך הקריאה בלבד, כדי להתאים את
  /// הטופ-בר לרקע הקריאה שנבחר.
  /// כשלא מועבר, נשאר `null` וחוזרים לברירת המחדל [AppSurfaces.topBarBackground].
  final Color? backgroundColor;

  /// כשמוגדר, AppTopBar משתמש בפריסה אדפטיבית שמגבילה את שני הצדדים
  /// ומשאירה לפחות את הרוחב הזה לאזור המרכז ככל שניתן.
  final double? minCenterWidth;

  /// הרוחב שנשמר לפריטי הסיום בפריסה האדפטיבית, כשפריטי ההתחלה גמישים
  /// ועלולים לגלוש מתחתיהם. ברירת המחדל: לחצן אחד.
  final double? minTrailingWidth;

  /// true: פריטי ההתחלה שעוברים ל"עוד ⋮" לא מקבלים כפתור ⋮ משלהם אלא נוספים
  /// בראש תפריט ה-⋮ של פריטי הסיום, כך שבסרגל יש כפתור אחד. מותנה בכך שבין
  /// [trailingItems] יש `ResponsiveActionBar(absorbTopBarFolds: true)`;
  /// בלעדיו הפריטים המקופלים לא יופיעו בשום מקום.
  final bool mergeFoldedIntoTrailingMenu;

  /// כשמוגדר: פריט התחלה שיכול לעבור ל"עוד ⋮" נשאר בסרגל רק אם רוחב המרכז
  /// שנשאר לידו מתאים לו. הרוחב נמדד בפריסה עצמה, אחרי שגם פריטי הסיום תפסו
  /// את מקומם. הפקדים הקבועים לא מושפעים.
  final bool Function(double centerWidth)? centerFitsBesideFoldable;

  const AppTopBar({
    super.key,
    this.leadingItems = const [],
    this.center,
    this.trailingItems = const [],
    this.secondaryRow,
    this.secondaryRowVisible,
    this.totalHeightNotifier,
    this.scrollDebounceMs = 80,
    this.backgroundColor,
    this.minCenterWidth,
    this.minTrailingWidth,
    this.mergeFoldedIntoTrailingMenu = false,
    this.centerFitsBesideFoldable,
  });

  /// גובה הסרגל לפי מצב compact
  static double barHeight(bool isCompact) =>
      AppDensity(isCompact: isCompact).topBarHeight;

  /// הריווח האופקי בקצות הסרגל. ווידג'ט שצריך להתיישר לתוכן שמתחתיו
  /// (כמו סרגל חלונית הניווט) מפחית אותו מהרוחב/מהשוליים שלו.
  static double horizontalPadding(bool isCompact) => isCompact ? 6.0 : 8.0;

  /// הרווח בין פריטים סמוכים בסרגל.
  static double itemSpacing(bool isCompact) => isCompact ? 4.0 : 8.0;

  /// הגדלת הטקסט המרבית של כותרת הסרגל ([AppTopBarTitle]). גובה הסרגל קבוע,
  /// ולכן הכותרת גדלה עם הגדלת הטקסט של המערכת רק עד פי 1.3 — כמו תוויות
  /// הסרגל התחתון. שדות בסרגל מוגבלים בנפרד ([maxFieldTextScale]); כפתורים לא מוגבלים.
  static const double maxTextScale = 1.3;

  /// הגדלת הטקסט המרבית של שדה בסרגל ([AppTopBarField]): שדות חיפוש ושדה מיקום
  /// הדף ב-PDF. גבוהה מ-[maxTextScale] של הכותרת.
  static const double maxFieldTextScale = 1.6;

  /// סגנון טקסט אחיד לכותרת הסרגל העליון (titleLarge) — בכל מסכי הקריאה.
  static TextStyle titleStyle(BuildContext context) {
    final theme = Theme.of(context);
    return (theme.textTheme.titleLarge ?? const TextStyle()).copyWith(
      color: theme.colorScheme.onSurface,
    );
  }

  /// סגנון טקסט אחיד לכותרת משנה/מחבר בסרגל העליון (bodySmall).
  static TextStyle subtitleStyle(BuildContext context) {
    final theme = Theme.of(context);
    return (theme.textTheme.bodySmall ?? const TextStyle()).copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
  }

  @override
  State<AppTopBar> createState() => _AppTopBarState();
}

/// מרחב לצל התחתון, גדול מטווח הצל של הסרגל.
const double _kShadowReach = 12.0;

/// חותך את הצל שמעל הסרגל ומשאיר את הצל שמתחתיו ולצדדיו.
class _ShadowBelowOnlyClipper extends CustomClipper<Rect> {
  const _ShadowBelowOnlyClipper();

  @override
  Rect getClip(Size size) => Rect.fromLTRB(
    -_kShadowReach,
    0,
    size.width + _kShadowReach,
    size.height + _kShadowReach,
  );

  @override
  bool shouldReclip(covariant CustomClipper<Rect> oldClipper) => false;
}

class _AppTopBarState extends State<AppTopBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;
  late final Animation<double> _progress;
  final GlobalKey _secondaryRowKey = GlobalKey();
  Timer? _debounceTimer;
  bool _pendingVisible = true;
  bool? _isCompact;

  /// האינדקסים (ב-leadingItems המאוחדים) שהשורה המתקפלת קיפלה, במצב ממוזג.
  Set<int> _mergedFolded = const {};

  /// ראו [AppTopBar.centerFitsBesideFoldable].
  final _foldGate = AppTopBarFoldGate();

  @override
  void initState() {
    super.initState();
    final initial = widget.secondaryRowVisible?.value != false ? 1.0 : 0.0;
    _anim = AnimationController(
      vsync: this,
      duration: AppMotion.controller(AppTokens.animNormal),
      value: initial,
    );
    _progress = CurvedAnimation(parent: _anim, curve: Curves.easeInOut);
    _anim.addListener(_notifyHeight);
    _pendingVisible = widget.secondaryRowVisible?.value ?? true;
    widget.secondaryRowVisible?.addListener(_onVisibilityChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _notifyHeight());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _anim.duration = AppMotion.duration(context, AppTokens.animNormal);
    final isCompact = AppDensity.of(context).isCompact;
    // גובה הסרגל השתנה — מעדכנים את totalHeightNotifier אחרי ה-frame.
    if (_isCompact != null && _isCompact != isCompact) {
      _scheduleHeightSync(_notifyHeight);
    }
    _isCompact = isCompact;
  }

  @override
  void didUpdateWidget(AppTopBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.secondaryRowVisible != widget.secondaryRowVisible) {
      oldWidget.secondaryRowVisible?.removeListener(_onVisibilityChanged);
      widget.secondaryRowVisible?.addListener(_onVisibilityChanged);
      _pendingVisible = widget.secondaryRowVisible?.value ?? true;
      _scheduleHeightSync(() => _syncToNotifier(immediate: true));
    }
    if (oldWidget.secondaryRow != widget.secondaryRow ||
        oldWidget.totalHeightNotifier != widget.totalHeightNotifier) {
      _scheduleHeightSync(_notifyHeight);
    }
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    widget.secondaryRowVisible?.removeListener(_onVisibilityChanged);
    _anim.removeListener(_notifyHeight);
    _anim.dispose();
    super.dispose();
  }

  void _notifyHeight() {
    final notifier = widget.totalHeightNotifier;
    if (notifier == null) return;

    final mainBarHeight = AppDensity.of(context).topBarHeight;
    double secondaryRowHeight = 0;
    if (widget.secondaryRow != null) {
      final renderObject = _secondaryRowKey.currentContext?.findRenderObject();
      if (renderObject is RenderBox) {
        secondaryRowHeight = renderObject.size.height;
      }
    }

    final totalHeight = mainBarHeight + (secondaryRowHeight * _anim.value);
    if (notifier.value != totalHeight) {
      notifier.value = totalHeight;
    }
  }

  void _scheduleHeightSync(VoidCallback callback) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      callback();
    });
  }

  void _onVisibilityChanged() {
    final next = widget.secondaryRowVisible?.value ?? true;
    if (next == _pendingVisible) return;
    _pendingVisible = next;

    _debounceTimer?.cancel();
    _debounceTimer = Timer(
      Duration(milliseconds: widget.scrollDebounceMs),
      () => _syncToNotifier(),
    );
  }

  void _syncToNotifier({bool immediate = false}) {
    if (!mounted) return;
    final visible = widget.secondaryRowVisible?.value ?? true;
    if (immediate) {
      _anim.value = visible ? 1.0 : 0.0;
    } else {
      visible ? _anim.animateTo(1.0) : _anim.animateTo(0.0);
    }
  }

  // ── עזרי בנייה ──────────────────────────────────────────────────────────

  List<Widget> _itemsToWidgets(
    BuildContext context,
    List<AppTopBarItem> items,
  ) {
    final isCompact = AppDensity.of(context).isCompact;
    final List<Widget> result = [];
    final double buttonSpacing = AppTopBar.itemSpacing(isCompact);
    for (int i = 0; i < items.length; i++) {
      final item = items[i];
      if (item.dividerBefore && result.isNotEmpty) {
        result.add(_buildDivider(context, isCompact));
      }
      if (result.isNotEmpty) {
        result.add(SizedBox(width: buttonSpacing));
      }
      result.add(
        item.flexible
            ? Flexible(
                fit: FlexFit.loose,
                child: item.widget,
              )
            : item.widget,
      );
    }
    return result;
  }

  /// במצב ממוזג שומרים על אותה שורה גם כשפעולה מתקפלת מופיעה או נעלמת,
  /// כדי שהכפתורים הקבועים ישמרו על מיקוד המקלדת.
  Widget? _buildItemsRow(
    BuildContext context,
    List<AppTopBarItem> items, {
    bool merged = false,
    AppTopBarFoldGate? foldGate,
  }) {
    if (items.isEmpty) return null;
    if (!merged && !items.any((i) => i.foldable)) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: _itemsToWidgets(context, items),
      );
    }
    final isCompact = AppDensity.of(context).isCompact;
    return AppTopBarFoldingRow(
      spacing: AppTopBar.itemSpacing(isCompact),
      showOverflowButton: !merged,
      onFoldedChanged: merged ? _onMergedFolded : null,
      foldGate: foldGate,
      entries: [
        for (final item in items)
          AppTopBarFoldEntry(
            widget: item.widget,
            divider: item.dividerBefore
                ? _buildDivider(context, isCompact)
                : null,
            flexible: item.flexible,
            priority: item.priority,
            menuAction: item.menuAction,
          ),
      ],
    );
  }

  void _onMergedFolded(Set<int> folded) {
    if (!mounted || setEquals(folded, _mergedFolded)) return;
    setState(() => _mergedFolded = folded);
  }

  Widget _buildDivider(BuildContext context, bool isCompact) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4.0),
      child: SizedBox(
        height: isCompact ? 20.0 : 24.0,
        child: VerticalDivider(
          width: 1.0,
          thickness: 1.0,
          color: AppSurfaces.subtleDivider(cs),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final density = AppDensity.of(context);
    final isCompact = density.isCompact;
    final cs = Theme.of(context).colorScheme;
    final barColor =
        widget.backgroundColor ?? AppSurfaces.topBarBackground(context);
    final shadowColor = AppShadows.color(cs);
    // "לבן" (#2850): קו כהה דק בתחתית הסרגל, בין הסרגל לתוכן.
    final regionBorder = AppSurfaces.regionBorder(context);
    final barShape = regionBorder == null
        ? null
        : Border(
            bottom: BorderSide(
              color: regionBorder,
              width: AppTokens.borderThin,
            ),
          );
    final barH = density.topBarHeight;
    final hPad = AppTopBar.horizontalPadding(isCompact);
    // במגע הכפתורים תופסים 48 (שאלה פתוחה 1): הריווח האנכי מצטמצם כדי
    // שייכנסו. בסרגל המצומצם (44) הם בגובה הסרגל.
    final vPad = BarButton.isTouch(context)
        ? math.max(0.0, (barH - kMinInteractiveDimension) / 2)
        : isCompact
        ? 4.0
        : 8.0;

    final leadingItems = [
      ...AppTopBarScope._collect(context, isCompact, leading: true),
      ...widget.leadingItems,
    ];
    final trailingItems = [
      ...widget.trailingItems,
      ...AppTopBarScope._collect(context, isCompact, leading: false),
    ];

    final merged = widget.mergeFoldedIntoTrailingMenu;
    final hasFoldableLeading = leadingItems.any((item) => item.foldable);
    final centerFits = hasFoldableLeading
        ? widget.centerFitsBesideFoldable
        : null;
    final leadingWidget = _buildItemsRow(
      context,
      leadingItems,
      merged: merged,
      foldGate: centerFits == null ? null : _foldGate,
    );
    final trailingWidget = _buildItemsRow(context, trailingItems);
    final needsAdaptiveLayout =
        merged || hasFoldableLeading || trailingItems.any((i) => i.foldable);

    final Widget toolbar =
        widget.minCenterWidth == null &&
            widget.minTrailingWidth == null &&
            !needsAdaptiveLayout
        ? NavigationToolbar(
            middleSpacing: 8.0,
            leading: leadingWidget,
            middle: widget.center,
            trailing: trailingWidget,
          )
        : _AdaptiveTopBarToolbar(
            leading: leadingWidget,
            middle: widget.center,
            trailing: trailingWidget,
            middleSpacing: 8.0,
            minMiddleWidth: widget.minCenterWidth ?? 0.0,
            centerFits: centerFits,
            foldGate: _foldGate,
            minTrailingWidth: trailingWidget == null
                ? 0.0
                : widget.minTrailingWidth ??
                      BarButton.toolbarWidth(
                        isCompact,
                        touch: BarButton.isTouch(context),
                      ),
          );

    // במצב ממוזג הפריטים שקופלו נחשפים לתפריט ה-⋮ של פריטי הסיום.
    final Widget toolbarBody = merged
        ? AppTopBarFoldedActions(
            actions: [
              for (final i in _mergedFolded.toList()..sort())
                if (i < leadingItems.length &&
                    leadingItems[i].menuAction != null)
                  leadingItems[i].menuAction!,
            ],
            child: toolbar,
          )
        : toolbar;

    final mainBar = ClipRect(
      clipper: const _ShadowBelowOnlyClipper(),
      child: Material(
        color: barColor,
        elevation: AppTokens.elevation1,
        shadowColor: shadowColor,
        surfaceTintColor: Colors.transparent,
        shape: barShape,
        child: SizedBox(
          height: barH,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: hPad, vertical: vPad),
            child: toolbarBody,
          ),
        ),
      ),
    );

    // תמיד מחזירים Column כדי לשמור על מיקום יציב של mainBar (position 0).
    // שינוי מ-Material ישיר ל-Column גורם ל-Flutter למחוק ולאחזר את mainBar
    // (ולאבד פוקוס מקלדת). עם Column קבוע, mainBar תמיד ב-position 0
    // ו-Flutter שומר על ה-element (ועל הפוקוס) גם כשהשורה השניה מופיעה/נעלמת.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        mainBar,
        if (widget.secondaryRow != null)
          SizeTransition(
            sizeFactor: _progress,
            alignment: AlignmentDirectional.topStart,
            child: FadeTransition(
              opacity: _progress,
              child: SizedBox(
                width: double.infinity,
                child: Material(
                  key: _secondaryRowKey,
                  color: barColor,
                  elevation: AppTokens.elevation1,
                  shadowColor: shadowColor,
                  surfaceTintColor: Colors.transparent,
                  shape: barShape,
                  child: widget.secondaryRow!,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
//  AppTopBarLayout
// ─────────────────────────────────────────────────────────────────────────────

/// פס הרגישות בראש החלונית שמציג את הסרגל המוסתר.
const double _kAutoHideRevealStrip = 8.0;
const Duration _kAutoHideDelay = Duration(milliseconds: 600);
const Duration _kAutoHideInitialDelay = Duration(milliseconds: 1500);
const Duration _kAutoHideTouchDelay = Duration(seconds: 3);

/// חלונית קריאה כמו Column: הילד הראשון הוא הסרגל העליון, והשאר מתחתיו.
///
/// כש-[AppTopBarScope.autoHide] פעיל (מסך מלא), הסרגל לא תופס גובה: הוא
/// מצויר מעל ראש התוכן ומוצג בריחוף בראש החלונית או כשהמיקוד בתוכו.
class AppTopBarLayout extends StatefulWidget {
  final List<Widget> children;

  const AppTopBarLayout({super.key, required this.children})
    : assert(children.length > 1);

  @override
  State<AppTopBarLayout> createState() => _AppTopBarLayoutState();
}

enum _TopBarLayoutSlot { body, bar }

class _AppTopBarLayoutState extends State<AppTopBarLayout>
    with SingleTickerProviderStateMixin {
  late final AnimationController _reveal = AnimationController(
    vsync: this,
    duration: AppMotion.controller(AppTokens.animFast),
    value: 1.0,
  );
  final FocusNode _barFocus = FocusNode(
    canRequestFocus: false,
    skipTraversal: true,
  );
  Timer? _hideTimer;
  bool _hovering = false;
  bool? _autoHide;
  bool _entryPending = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reveal.duration = AppMotion.duration(context, AppTokens.animFast);
    final autoHide = AppTopBarScope._autoHideOf(context);
    final visible = TickerMode.valuesOf(context).enabled;
    if (autoHide != _autoHide) {
      _autoHide = autoHide;
      _entryPending = autoHide;
      _hideTimer?.cancel();
      _reveal.value = autoHide ? 0.0 : 1.0;
    }
    // קורא שנטען ברקע נכנס להסתרה כשהוא מוצג, ולא כשהמסך המלא התחיל.
    if (_entryPending && visible) {
      _entryPending = false;
      // מוצג לרגע בכניסה, כדי שיהיה ברור לאן הסרגל נעלם.
      _reveal.value = 1.0;
      _scheduleHide(_kAutoHideInitialDelay);
      AppTopBarScope._onAutoHideEnteredOf(context)?.call(context);
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _reveal.dispose();
    _barFocus.dispose();
    super.dispose();
  }

  void _show() {
    _hideTimer?.cancel();
    _reveal.forward();
  }

  void _scheduleHide(Duration delay) {
    _hideTimer?.cancel();
    _hideTimer = Timer(delay, _hideIfIdle);
  }

  void _hideIfIdle() {
    if (!mounted || _autoHide != true || _hovering || _barFocus.hasFocus) {
      return;
    }
    // תפריט או דיאלוג שנפתחו מהסרגל: מחכים שייסגרו.
    if (!(ModalRoute.isCurrentOf(context) ?? true)) {
      _scheduleHide(_kAutoHideDelay);
      return;
    }
    _reveal.reverse();
  }

  void _onHover(bool hovering) {
    _hovering = hovering;
    if (_autoHide != true) return;
    hovering ? _show() : _scheduleHide(_kAutoHideDelay);
  }

  void _onFocusChange(bool hasFocus) {
    if (_autoHide != true) return;
    hasFocus ? _show() : _scheduleHide(_kAutoHideDelay);
  }

  void _onRevealStripPointerDown(PointerDownEvent event) {
    if (_autoHide != true || event.kind != PointerDeviceKind.touch) return;
    _show();
    _scheduleHide(_kAutoHideTouchDelay);
  }

  @override
  Widget build(BuildContext context) {
    final autoHide = _autoHide!;
    // סדר הילדים קבוע: מעבר למסך מלא משנה רק את המיקומים ואת סדר הציור,
    // בלי להעביר צמתים בעץ.
    return _TopBarMultiChildLayout(
      delegate: _TopBarLayoutDelegate(overlayBar: autoHide),
      children: [
        LayoutId(
          id: _TopBarLayoutSlot.body,
          // קורא המסך מקריא את הסרגל קודם גם כשהוא מצויר מעל התוכן.
          child: Semantics(
            container: true,
            sortKey: const OrdinalSortKey(1),
            child: Column(children: widget.children.sublist(1)),
          ),
        ),
        LayoutId(
          id: _TopBarLayoutSlot.bar,
          child: Semantics(
            container: true,
            sortKey: const OrdinalSortKey(0),
            child: MouseRegion(
              hitTestBehavior: HitTestBehavior.translucent,
              onEnter: (_) => _onHover(true),
              onExit: (_) => _onHover(false),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AnimatedBuilder(
                    animation: _reveal,
                    builder: (context, child) {
                      final t = autoHide
                          ? Curves.easeOut.transform(_reveal.value)
                          : 1.0;
                      // מעל התוכן הצל שמתחת לסרגל מפריד ביניהם; הוא נעלם עם הסרגל.
                      return ClipRect(
                        clipper: _RevealClipper(_kShadowReach * t),
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          heightFactor: t,
                          child: child,
                        ),
                      );
                    },
                    child: Focus(
                      focusNode: _barFocus,
                      includeSemantics: false,
                      onFocusChange: _onFocusChange,
                      child: widget.children.first,
                    ),
                  ),
                  Listener(
                    behavior: HitTestBehavior.translucent,
                    onPointerDown: _onRevealStripPointerDown,
                    child: SizedBox(
                      height: autoHide ? _kAutoHideRevealStrip : 0,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// חותך מעל הסרגל ומשאיר מתחתיו [below] לצל.
class _RevealClipper extends CustomClipper<Rect> {
  final double below;

  const _RevealClipper(this.below);

  @override
  Rect getClip(Size size) => Rect.fromLTRB(
    -_kShadowReach,
    0,
    size.width + _kShadowReach,
    size.height + below,
  );

  @override
  bool shouldReclip(_RevealClipper oldClipper) => below != oldClipper.below;
}

/// בחלון רגיל התוכן מצויר אחרי הסרגל ומכסה את צלו, כמו ב-Column.
class _TopBarMultiChildLayout extends CustomMultiChildLayout {
  const _TopBarMultiChildLayout({
    required _TopBarLayoutDelegate super.delegate,
    super.children,
  });

  @override
  RenderCustomMultiChildLayoutBox createRenderObject(BuildContext context) =>
      _RenderTopBarLayout(delegate: delegate);
}

class _RenderTopBarLayout extends RenderCustomMultiChildLayoutBox {
  _RenderTopBarLayout({required super.delegate});

  @override
  void paint(PaintingContext context, Offset offset) {
    if ((delegate as _TopBarLayoutDelegate).overlayBar) {
      defaultPaint(context, offset);
      return;
    }
    for (var child = lastChild; child != null; child = childBefore(child)) {
      final data = child.parentData! as MultiChildLayoutParentData;
      context.paintChild(child, data.offset + offset);
    }
  }
}

class _TopBarLayoutDelegate extends MultiChildLayoutDelegate {
  final bool overlayBar;

  _TopBarLayoutDelegate({required this.overlayBar});

  @override
  void performLayout(Size size) {
    final barSize = layoutChild(
      _TopBarLayoutSlot.bar,
      BoxConstraints(
        minWidth: size.width,
        maxWidth: size.width,
        maxHeight: size.height,
      ),
    );
    positionChild(_TopBarLayoutSlot.bar, Offset.zero);
    final top = overlayBar ? 0.0 : barSize.height;
    layoutChild(
      _TopBarLayoutSlot.body,
      BoxConstraints.tight(Size(size.width, math.max(0, size.height - top))),
    );
    positionChild(_TopBarLayoutSlot.body, Offset(0, top));
  }

  @override
  bool shouldRelayout(_TopBarLayoutDelegate oldDelegate) =>
      overlayBar != oldDelegate.overlayBar;
}

enum _AdaptiveTopBarSlot {
  leading,
  middle,
  trailing,
}

class _AdaptiveTopBarToolbar extends StatelessWidget {
  final Widget? leading;
  final Widget? middle;
  final Widget? trailing;
  final double middleSpacing;
  final double minMiddleWidth;
  final double minTrailingWidth;
  final bool Function(double centerWidth)? centerFits;
  final AppTopBarFoldGate foldGate;

  const _AdaptiveTopBarToolbar({
    required this.leading,
    required this.middle,
    required this.trailing,
    required this.middleSpacing,
    required this.minMiddleWidth,
    required this.minTrailingWidth,
    required this.centerFits,
    required this.foldGate,
  });

  @override
  Widget build(BuildContext context) {
    return _AdaptiveTopBarMultiChildLayout(
      delegate: _AdaptiveTopBarLayout(
        textDirection: Directionality.of(context),
        middleSpacing: middleSpacing,
        minMiddleWidth: minMiddleWidth,
        minTrailingWidth: minTrailingWidth,
        centerFits: centerFits,
        foldGate: foldGate,
      ),
      children: [
        if (leading != null)
          LayoutId(
            id: _AdaptiveTopBarSlot.leading,
            child: leading!,
          ),
        if (middle != null)
          LayoutId(
            id: _AdaptiveTopBarSlot.middle,
            child: middle!,
          ),
        if (trailing != null)
          LayoutId(
            id: _AdaptiveTopBarSlot.trailing,
            child: trailing!,
          ),
      ],
    );
  }
}

class _AdaptiveTopBarMultiChildLayout extends CustomMultiChildLayout {
  const _AdaptiveTopBarMultiChildLayout({
    required _AdaptiveTopBarLayout super.delegate,
    super.children,
  });

  @override
  RenderCustomMultiChildLayoutBox createRenderObject(BuildContext context) =>
      _RenderAdaptiveTopBar(delegate: delegate);
}

/// מקפל פריטי התחלה לפי המרכז שנשאר בפועל: פורס כשהם בסרגל, ואם המרכז לא
/// מתאים ל-[_AdaptiveTopBarLayout.centerFits] מקפל עוד אחד ופורס שוב. פריטי
/// הסיום גמישים ותופסים את מה שהתפנה, ולכן אי אפשר לדעת את המרכז מראש.
class _RenderAdaptiveTopBar extends RenderCustomMultiChildLayoutBox {
  _RenderAdaptiveTopBar({required super.delegate});

  @override
  void performLayout() {
    final layout = delegate as _AdaptiveTopBarLayout;
    final fits = layout.centerFits;
    final gate = layout.foldGate;
    if (fits == null) {
      gate.extraFolds = 0;
      super.performLayout();
      return;
    }

    RenderBox? leading;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      final data = child.parentData! as MultiChildLayoutParentData;
      if (data.id == _AdaptiveTopBarSlot.leading) leading = child;
    }
    // השורה קוראת את השער בפריסה שלה, ולכן כל שינוי בו מחייב לפרוס אותה שוב.
    void setExtraFolds(int extraFolds) => invokeLayoutCallback((_) {
      gate.extraFolds = extraFolds;
      leading?.markNeedsLayout();
    });
    if (gate.extraFolds != 0) setExtraFolds(0);
    super.performLayout();
    if (leading == null) return;
    var leadingWidth = leading.size.width;
    while (gate.hasVisibleFoldable && !fits(layout.centerWidth)) {
      setExtraFolds(gate.extraFolds + 1);
      super.performLayout();
      // אין עוד מה לקפל.
      if (leading.size.width >= leadingWidth) return;
      leadingWidth = leading.size.width;
    }
  }
}

class _AdaptiveTopBarLayout extends MultiChildLayoutDelegate {
  final TextDirection textDirection;
  final double middleSpacing;
  final double minMiddleWidth;
  final double minTrailingWidth;
  final bool Function(double centerWidth)? centerFits;
  final AppTopBarFoldGate foldGate;

  /// הרוחב שהמרכז קיבל בפריסה האחרונה.
  double centerWidth = double.infinity;

  _AdaptiveTopBarLayout({
    required this.textDirection,
    required this.middleSpacing,
    required this.minMiddleWidth,
    required this.minTrailingWidth,
    required this.centerFits,
    required this.foldGate,
  });

  @override
  void performLayout(Size size) {
    var leadingSize = Size.zero;
    var trailingSize = Size.zero;
    var middleSize = Size.zero;
    centerWidth = double.infinity;

    final hasMiddle = hasChild(_AdaptiveTopBarSlot.middle);
    final hasTrailing = hasChild(_AdaptiveTopBarSlot.trailing);

    final middleReserve = hasMiddle ? minMiddleWidth : 0.0;
    final spacingReserve = hasMiddle ? middleSpacing * 2 : 0.0;
    final trailingReserve = hasTrailing ? minTrailingWidth : 0.0;

    if (hasChild(_AdaptiveTopBarSlot.leading)) {
      // הפקדים הקבועים קודמים לרוחב המרכז המזערי; הכותרת מצטמצמת כשצריך.
      final maxLeadingWidth = math.max(
        0.0,
        size.width - spacingReserve - trailingReserve,
      );

      leadingSize = layoutChild(
        _AdaptiveTopBarSlot.leading,
        BoxConstraints(
          maxWidth: maxLeadingWidth,
          maxHeight: size.height,
        ),
      );
    }

    if (hasTrailing) {
      final maxTrailingWidth = math.max(
        trailingReserve,
        size.width - leadingSize.width - middleReserve - spacingReserve,
      );

      trailingSize = layoutChild(
        _AdaptiveTopBarSlot.trailing,
        BoxConstraints(
          maxWidth: maxTrailingWidth,
          maxHeight: size.height,
        ),
      );
    }

    if (hasMiddle) {
      final maxMiddleWidth = math.max(
        0.0,
        size.width - leadingSize.width - trailingSize.width - spacingReserve,
      );

      centerWidth = maxMiddleWidth;
      middleSize = layoutChild(
        _AdaptiveTopBarSlot.middle,
        BoxConstraints(
          maxWidth: maxMiddleWidth,
          maxHeight: size.height,
        ),
      );
    }

    final leadingX = textDirection == TextDirection.rtl
        ? size.width - leadingSize.width
        : 0.0;

    final trailingX = textDirection == TextDirection.rtl
        ? 0.0
        : size.width - trailingSize.width;

    if (hasChild(_AdaptiveTopBarSlot.leading)) {
      positionChild(
        _AdaptiveTopBarSlot.leading,
        Offset(
          leadingX,
          (size.height - leadingSize.height) / 2,
        ),
      );
    }

    if (hasTrailing) {
      positionChild(
        _AdaptiveTopBarSlot.trailing,
        Offset(
          trailingX,
          (size.height - trailingSize.height) / 2,
        ),
      );
    }

    if (hasMiddle) {
      final leftBoundary = textDirection == TextDirection.rtl
          ? trailingSize.width + middleSpacing
          : leadingSize.width + middleSpacing;

      final rightBoundary = textDirection == TextDirection.rtl
          ? size.width - leadingSize.width - middleSpacing
          : size.width - trailingSize.width - middleSpacing;

      final idealX = (size.width - middleSize.width) / 2;

      final maxX = math.max(
        leftBoundary,
        rightBoundary - middleSize.width,
      );

      final middleX = idealX.clamp(leftBoundary, maxX).toDouble();

      positionChild(
        _AdaptiveTopBarSlot.middle,
        Offset(
          middleX,
          (size.height - middleSize.height) / 2,
        ),
      );
    }
  }

  @override
  bool shouldRelayout(
    covariant _AdaptiveTopBarLayout oldDelegate,
  ) {
    return oldDelegate.textDirection != textDirection ||
        oldDelegate.middleSpacing != middleSpacing ||
        oldDelegate.minMiddleWidth != minMiddleWidth ||
        oldDelegate.minTrailingWidth != minTrailingWidth ||
        oldDelegate.centerFits != centerFits;
  }
}
