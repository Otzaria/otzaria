import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/theme/app_motion.dart';
import 'package:otzaria/theme/app_shadows.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';

/// סידור לשוניות החלונית, אחד לכל השורה ([PanelTabMetrics]).
enum PanelTabLayout {
  /// אייקון ומתחתיו תווית, בגובה 44.
  stacked,

  /// אייקון לצד התווית, בגובה הלשונית המצומצם: זה מעל זה הם היו ממלאים את
  /// כולו, והאייקון היה נצמד למסגרת.
  inline,

  /// אייקון בלבד, והתווית ב-tooltip.
  iconOnly,
}

/// הסידור והגובה של שורת לשוניות, ל-[PanelTabHeader] ול-`NavPanelTabHeader`.
@immutable
class PanelTabMetrics {
  const PanelTabMetrics._(this.layout, this.height);

  final PanelTabLayout layout;
  final double height;

  /// הריפוד לצד התווית כש-[layout] הוא [PanelTabLayout.inline].
  static const EdgeInsets inlinePadding = EdgeInsets.symmetric(
    horizontal: AppTokens.spaceXS,
  );

  /// הריפוד ש-[TabBar] מוסיף מתחת לכל לשונית (ברירת המחדל של indicatorWeight),
  /// על חשבון הגובה שנשאר לתוכן שלה.
  static const double _tabBarIndicatorWeight = 2;

  static const double _inlineGap = AppTokens.spaceXS;

  /// במצומצם האייקון לצד התווית, כשכל ה-[labels] נכנסות כך ב-[tabWidth]
  /// (רוחב לשונית אחת). אחרת התווית מתחת לאייקון, בגובה הרגיל. תווית שגבוהה
  /// גם ממנו (הגדלת טקסט של המערכת) עוברת ל-tooltip.
  factory PanelTabMetrics.of(
    BuildContext context, {
    required double tabWidth,
    required Iterable<String> labels,
  }) {
    final height = baseHeight(context);
    if (height < AppTokens.panelTabHeight &&
        _inlineFits(context, height, tabWidth, labels)) {
      return PanelTabMetrics._(PanelTabLayout.inline, height);
    }
    return _stackedFits(context)
        ? const PanelTabMetrics._(
            PanelTabLayout.stacked,
            AppTokens.panelTabHeight,
          )
        : PanelTabMetrics._(PanelTabLayout.iconOnly, height);
  }

  /// גובה הלשונית לפי הצפיפות: 44, ובמצומצם 40 ([AppDensity.panelTabHeight]).
  /// במגע נשאר 44, כדי לא להקטין את שטח הלחיצה (§2.5.6).
  static double baseHeight(BuildContext context) =>
      AppDensity.minTapTarget(context) > AppTokens.panelTabHeight
      ? AppTokens.panelTabHeight
      : AppDensity.of(context).panelTabHeight;

  static bool _stackedFits(BuildContext context) =>
      AppTokens.panelTabIconSize +
          AppTokens.panelTabIconMargin.vertical +
          _labelSize(context, 'א').height +
          _tabBarIndicatorWeight <=
      AppTokens.panelTabHeight;

  static bool _inlineFits(
    BuildContext context,
    double height,
    double tabWidth,
    Iterable<String> labels,
  ) {
    final room =
        tabWidth -
        inlinePadding.horizontal -
        AppTokens.panelTabIconSize -
        _inlineGap;
    return labels.every((label) {
      final size = _labelSize(context, label);
      return size.width <= room &&
          size.height + 2 * _tabBarIndicatorWeight <= height;
    });
  }

  /// המידה של [label] כלשונית נבחרת, שהיא הרחבה יותר.
  static Size _labelSize(BuildContext context, String label) {
    final theme = Theme.of(context);
    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: DefaultTextStyle.of(context).style
            .merge(theme.textTheme.titleSmall)
            .merge(theme.tabBarTheme.labelStyle)
            .copyWith(fontSize: AppTokens.panelTabFontSize),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final size = painter.size;
    painter.dispose();
    return size;
  }

  /// לשונית עם אייקון כלשהו, גם האייקון המונפש של `NavPanelTabHeader`. בלי
  /// [label], אייקון בלבד בכל סידור.
  Tab tab(Widget icon, String? label) {
    Widget text() => Text(
      label!,
      style: const TextStyle(fontSize: AppTokens.panelTabFontSize),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
    );
    if (label != null && layout == PanelTabLayout.stacked) {
      return Tab(
        icon: icon,
        iconMargin: AppTokens.panelTabIconMargin,
        height: height,
        child: text(),
      );
    }
    if (layout != PanelTabLayout.inline) return Tab(icon: icon, height: height);
    return Tab(
      height: height,
      child: Padding(
        // מאזן את _tabBarIndicatorWeight שמתחת, כדי שהתוכן יהיה במרכז הגובה.
        padding: const EdgeInsets.only(top: _tabBarIndicatorWeight),
        child: label == null
            ? icon
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  icon,
                  const SizedBox(width: _inlineGap),
                  Flexible(child: text()),
                ],
              ),
      ),
    );
  }
}

/// טאב סטנדרטי לפנלים הימניים (ללא אייקון filled), בתוך [PanelTabHeader].
/// כש-[showLabel] כבוי מוצג אייקון בלבד (מצב compact), ו-[label] עובר ל-tooltip.
class PanelTab extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool showLabel;

  const PanelTab({
    super.key,
    required this.icon,
    required this.label,
    this.showLabel = true,
  });

  @override
  Widget build(BuildContext context) {
    final metrics = _PanelTabMetricsScope.of(context);
    final withLabel = showLabel && metrics.layout != PanelTabLayout.iconOnly;
    final tab = metrics.tab(
      Icon(icon, size: AppTokens.panelTabIconSize),
      withLabel ? label : null,
    );
    return withLabel ? tab : Tooltip(message: label, child: tab);
  }
}

/// ה-[PanelTabMetrics] של [PanelTabHeader], ללשוניות שבתוכו.
class _PanelTabMetricsScope extends InheritedWidget {
  const _PanelTabMetricsScope({required this.metrics, required super.child});

  final PanelTabMetrics metrics;

  static PanelTabMetrics of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_PanelTabMetricsScope>()!
      .metrics;

  @override
  bool updateShouldNotify(_PanelTabMetricsScope oldWidget) =>
      metrics.layout != oldWidget.metrics.layout ||
      metrics.height != oldWidget.metrics.height;
}

/// [PanelOpenHandle] במקומו הקבוע: בשוליים השמאליים של ה-Stack, בעשירית
/// מגובהו — של המכל, לא של החלון, כדי שבחלונית מפוצלת הידית תישאר בתוכה.
/// צריך להיות ילד ישיר של Stack.
class PositionedPanelOpenHandle extends StatelessWidget {
  final VoidCallback onTap;

  const PositionedPanelOpenHandle({super.key, required this.onTap});

  /// המרחק מראש המכל, כחלק מגובהו.
  static const double topFraction = 0.10;

  @override
  // ui-lint: allow UIL-021 — בשמאל הפיזי בכוונה (q10 Q15 A): AdaptiveSidePane פותח את חלונית המפרשים בשמאל בכל כיוון, והידית באותו צד
  Widget build(BuildContext context) => Positioned(
    left: 0,
    top: 0,
    bottom: 0,
    child: LayoutBuilder(
      builder: (context, constraints) => Padding(
        padding: EdgeInsets.only(top: constraints.maxHeight * topFraction),
        child: Align(
          // ui-lint: allow UIL-021 — באותו צד פיזי של הידית (q10 Q15 A, ראו למעלה)
          alignment: Alignment.topLeft,
          child: PanelOpenHandle(onTap: onTap),
        ),
      ),
    ),
  );
}

/// כפתור "הצג מפרשים" — רצועה מונפשת בשולי המסך שמתרחבת עם hover ועם פוקוס.
class PanelOpenHandle extends StatefulWidget {
  final VoidCallback onTap;

  const PanelOpenHandle({super.key, required this.onTap});

  @override
  State<PanelOpenHandle> createState() => _PanelOpenHandleState();
}

class _PanelOpenHandleState extends State<PanelOpenHandle> {
  bool _hovered = false;
  bool _focused = false;

  bool get _isHovering => _hovered || _focused;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final label = context.settingsText('הצג מפרשים');
    // container: צומת משלה. בלעדיו התווית, התפקיד והלחיצה נוחתים על צומת
    // ההורה, ובקורא הטקסט כל אזור הקריאה הוקרא כלחצן "הצג מפרשים".
    return Semantics(
      container: true,
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: widget.onTap,
      child: Tooltip(
        message: label,
        child: FocusableActionDetector(
          onShowHoverHighlight: (v) => setState(() => _hovered = v),
          onShowFocusHighlight: (v) => setState(() => _focused = v),
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                widget.onTap();
                return null;
              },
            ),
          },
          child: GestureDetector(
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: AppMotion.duration(context, AppTokens.animPanelOpacity),
              curve: Curves.easeOut,
              width: _isHovering ? 48 : 20,
              height: 80,
              decoration: ShapeDecoration(
                color: AppSurfaces.panelOpenHandle(cs, isHovering: _isHovering),
                shape: const _PanelOpenHandleBorder(),
                shadows: AppShadows.floating(cs),
              ),
              child: Center(
                child: AnimatedOpacity(
                  duration: AppMotion.duration(context, AppTokens.animFast),
                  opacity: _isHovering ? 1.0 : 0.6,
                  child: Icon(
                    FluentIcons.chevron_right_24_regular,
                    size: _isHovering ? 24 : 18,
                    color: cs.onSurface,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ב-Impeller, מלבן מעוגל שאחד מרדיוסיו גדול מחצי הרוחב מצויר עם "מדרגה" בפינות;
// לכן הצורה בנויה מקווים וקשתות — לא borderRadius ולא Path.addRRect (שמזוהה כמלבן מעוגל).
class _PanelOpenHandleBorder extends ShapeBorder {
  const _PanelOpenHandleBorder({this.radius = 40});

  final double radius;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    // אותו כיווץ רדיוס ש-RRect מבצע כשהידית צרה מהרדיוס.
    final r = math.min(radius, math.min(rect.width, rect.height / 2));
    final corner = Radius.circular(r);
    return Path()
      ..moveTo(rect.left, rect.top)
      ..lineTo(rect.right - r, rect.top)
      ..arcToPoint(Offset(rect.right, rect.top + r), radius: corner)
      ..lineTo(rect.right, rect.bottom - r)
      ..arcToPoint(Offset(rect.right - r, rect.bottom), radius: corner)
      ..lineTo(rect.left, rect.bottom)
      ..close();
  }

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect, textDirection: textDirection);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  ShapeBorder scale(double t) => _PanelOpenHandleBorder(radius: radius * t);

  @override
  bool operator ==(Object other) =>
      other is _PanelOpenHandleBorder && other.radius == radius;

  @override
  int get hashCode => radius.hashCode;
}

/// Header לפנלים הימניים — טאב בר וכפתור סגירה.
class PanelTabHeader extends StatelessWidget {
  final TabController controller;
  final List<PanelTab> tabs;
  final VoidCallback? onClose;
  final ValueChanged<int>? onTap;
  final List<Widget> extraActions;

  const PanelTabHeader({
    super.key,
    required this.controller,
    required this.tabs,
    this.onClose,
    this.onTap,
    this.extraActions = const [],
  });

  @override
  Widget build(BuildContext context) {
    // הכפתורים שלצד הלשוניות לא מגביהים את השורה מעליהן.
    final actionHeight = PanelTabMetrics.baseHeight(context);
    return Row(
      children: [
        // הלשונית הראשונה לא נוגעת במסגרת של החלונית הצפה.
        const SizedBox(width: AppTokens.spaceXS),
        Expanded(child: LayoutBuilder(builder: _buildTabBar)),
        for (final action in [
          ...extraActions,
          AppIconButton(
            tooltip: context.settingsText('סגור חלונית'),
            size: AppIconButtonSize.small,
            icon: const Icon(FluentIcons.dismiss_24_regular),
            onPressed: onClose,
          ),
        ])
          SizedBox(height: actionHeight, child: action),
      ],
    );
  }

  Widget _buildTabBar(BuildContext context, BoxConstraints box) {
    final metrics = PanelTabMetrics.of(
      context,
      tabWidth: box.maxWidth / tabs.length,
      labels: [
        for (final tab in tabs)
          if (tab.showLabel) tab.label,
      ],
    );
    return SizedBox(
      height: metrics.height,
      child: _PanelTabMetricsScope(
        metrics: metrics,
        child: TabBar(
          controller: controller,
          tabs: tabs,
          labelPadding: metrics.layout == PanelTabLayout.inline
              ? PanelTabMetrics.inlinePadding
              : null,
          splashBorderRadius: AppTokens.borderRadiusAll,
          onTap: onTap,
        ),
      ),
    );
  }
}
