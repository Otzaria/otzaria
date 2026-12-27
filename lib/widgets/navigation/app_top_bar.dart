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

part 'app_top_bar_adaptive.dart';
part 'app_top_bar_layout.dart';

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
      duration: AppTokens.animNormal,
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
            ? Flexible(fit: FlexFit.loose, child: item.widget)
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
