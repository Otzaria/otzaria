import 'package:otzaria/theme/app_tokens.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/theme/app_density.dart';

/// שורת פירורי-לחם המציגה את הנתיב המלא של המיקום הנוכחי בקטלוג.
///
/// [chain] — שרשרת הקטגוריות מהעליונה ועד הנוכחית, ללא קטגוריית השורש.
/// לחיצה על קטע מנווטת אליו; הקטע האחרון (המיקום הנוכחי) אינו לחיץ.
class LibraryBreadcrumbBar extends StatelessWidget {
  final List<Category> chain;
  final void Function(Category category) onNavigate;
  final VoidCallback onNavigateHome;

  const LibraryBreadcrumbBar({
    super.key,
    required this.chain,
    required this.onNavigate,
    required this.onNavigateHome,
  });

  /// שרשרת עד אורך זה מוצגת תמיד במלואה.
  static const int maxVisibleSegments = 4;

  /// שרשרת ארוכה יותר מוצגת במלואה כל עוד היא תופסת עד חלק זה מרוחב השורה;
  /// מעבר לכך הקטעים האמצעיים מוחלפים ב"…".
  static const double maxWidthFraction = 0.33;

  static const double _chevronWidth = 13;
  static const double _segmentPadding = 12;

  /// השוליים בצדי השורה: 12, ובמצומצם 8.
  static double _barSidePadding(BuildContext context) =>
      AppDensity.of(context).spacing(AppTokens.spaceSMD);

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) =>
          _buildBar(context, constraints.maxWidth),
    );
  }

  Widget _buildBar(BuildContext context, double width) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final linkStyle = textTheme.bodySmall?.copyWith(
      color: cs.onSurfaceVariant,
    );
    final currentStyle = textTheme.bodySmall?.copyWith(
      color: cs.primary,
      fontWeight: FontWeight.w600,
    );

    final children = <Widget>[
      _segment(
        tooltip: 'חזרה לתיקיה הראשית',
        onTap: onNavigateHome,
        child: Icon(
          FluentIcons.home_16_regular,
          size: AppTokens.iconSM,
          color: cs.onSurfaceVariant,
        ),
      ),
    ];

    final visible = _visibleSegments(context, linkStyle, currentStyle, width);

    for (final category in visible) {
      children.add(
        Icon(
          FluentIcons.chevron_right_16_regular,
          size: _chevronWidth,
          color: cs.outline,
        ),
      );
      if (category == null) {
        children.add(_segment(child: Text('…', style: linkStyle)));
      } else if (identical(category, chain.last)) {
        children.add(
          _segment(child: Text(category.title, style: currentStyle)),
        );
      } else {
        children.add(
          _segment(
            onTap: () => onNavigate(category),
            child: Text(category.title, style: linkStyle),
          ),
        );
      }
    }

    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Padding(
          padding: AppDensity.of(context).isCompact
              ? EdgeInsetsDirectional.fromSTEB(
                  _barSidePadding(context),
                  AppTokens.space2XS,
                  _barSidePadding(context),
                  0,
                )
              : const EdgeInsetsDirectional.fromSTEB(12, 4, 12, 0),
          child: Row(mainAxisSize: MainAxisSize.min, children: children),
        ),
      ),
    );
  }

  Widget _segment({
    required Widget child,
    VoidCallback? onTap,
    String? tooltip,
  }) {
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: child,
    );
    if (onTap == null) return content;
    final button = InkWell(
      borderRadius: AppTokens.borderRadiusAll,
      onTap: onTap,
      child: content,
    );
    if (tooltip == null) return button;
    return Tooltip(message: tooltip, child: button);
  }

  /// הקטעים להצגה: כל השרשרת אם נכנסת בתקציב הרוחב, אחרת הראשון, "…" והזנב
  /// הארוך ביותר שנכנס (לפחות שני קטעים אחרונים).
  List<Category?> _visibleSegments(
    BuildContext context,
    TextStyle? linkStyle,
    TextStyle? currentStyle,
    double width,
  ) {
    if (chain.length <= maxVisibleSegments) return chain;
    if (!width.isFinite) return _collapsed(2);

    final textDirection = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    double widthOf(Category c) {
      final painter = TextPainter(
        text: TextSpan(
          text: c.title,
          style: identical(c, chain.last) ? currentStyle : linkStyle,
        ),
        textDirection: textDirection,
        textScaler: textScaler,
        maxLines: 1,
      )..layout();
      final result = painter.width;
      painter.dispose();
      return result + _segmentPadding + _chevronWidth;
    }

    final budget = width * maxWidthFraction;
    final fixed =
        2 * _barSidePadding(context) + AppTokens.iconSM + _segmentPadding;
    final widths = [for (final c in chain) widthOf(c)];
    final ellipsisWidth = _segmentPadding + _chevronWidth + 8;
    final full = fixed + widths.fold<double>(0, (a, b) => a + b);
    if (full <= budget) return chain;

    var used = fixed + widths.first + ellipsisWidth;
    var tail = 0;
    for (var i = chain.length - 1; i > 0; i--) {
      used += widths[i];
      if (used > budget) break;
      tail++;
    }
    return _collapsed(tail.clamp(2, chain.length - 2));
  }

  List<Category?> _collapsed(int tail) => [
    chain.first,
    null,
    ...chain.sublist(chain.length - tail),
  ];
}
