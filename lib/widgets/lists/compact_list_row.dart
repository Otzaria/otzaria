import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';

/// כפתור של שורה צפופה.
class CompactRowAction {
  const CompactRowAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.selected = false,
  });

  final IconData icon;
  final String tooltip;

  /// null = מושבת.
  final VoidCallback? onPressed;
  final bool selected;
}

/// שורה צפופה של חלוניות ההיסטוריה, הסימניות ושולחנות העבודה: אייקון,
/// כותרת בשורה אחת ושורת משנה, ובסוף — [trailingText] שמתחלף בכפתורי
/// הפעולה בריחוף או בפוקוס (במגע הכפתורים תמיד גלויים).
class CompactListRow extends StatefulWidget {
  const CompactListRow({
    super.key,
    required this.title,
    required this.onTap,
    this.icon,
    this.subtitle,
    this.subtitleTooltip,
    this.trailingText,
    this.actions = const [],
    this.selected = false,
    this.focusNode,
  });

  /// בדרך כלל [Text]; הסגנון ושורה אחת נקבעים כאן.
  final Widget title;
  final VoidCallback onTap;
  final Widget? icon;
  final String? subtitle;
  final String? subtitleTooltip;
  final String? trailingText;
  final List<CompactRowAction> actions;
  final bool selected;
  final FocusNode? focusNode;

  static const double minHeight = 44;

  @override
  State<CompactListRow> createState() => _CompactListRowState();
}

class _CompactListRowState extends State<CompactListRow> {
  bool _hovered = false;
  bool _focused = false;

  bool get _isTouch => switch (defaultTargetPlatform) {
    TargetPlatform.android || TargetPlatform.iOS => true,
    _ => false,
  };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final foreground = widget.selected
        ? AppSurfaces.onSelectedRow(cs)
        : cs.onSurface;
    final secondary = widget.selected ? foreground : cs.onSurfaceVariant;
    final textTheme = Theme.of(context).textTheme;
    final secondaryStyle = textTheme.bodySmall?.copyWith(color: secondary);
    final showActions =
        widget.actions.isNotEmpty &&
        (_isTouch || _hovered || _focused || widget.selected);

    Widget? subtitle;
    final text = widget.subtitle;
    if (text != null && text.isNotEmpty) {
      subtitle = Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: secondaryStyle,
      );
      final tooltip = widget.subtitleTooltip?.trim();
      if (tooltip != null && tooltip.isNotEmpty) {
        subtitle = Tooltip(message: tooltip, child: subtitle);
      }
    }

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (focused) => setState(() => _focused = focused),
        child: Material(
          color: widget.selected
              ? AppSurfaces.selectedRow(cs)
              : Colors.transparent,
          borderRadius: AppTokens.borderRadiusAll,
          child: InkWell(
            focusNode: widget.focusNode,
            borderRadius: AppTokens.borderRadiusAll,
            hoverColor: AppSurfaces.hoverRow(cs),
            onTap: widget.onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: CompactListRow.minHeight,
              ),
              child: Padding(
                padding: const EdgeInsetsDirectional.only(
                  start: AppTokens.spaceSMD,
                  end: AppTokens.spaceXS,
                  top: AppTokens.spaceXS,
                  bottom: AppTokens.spaceXS,
                ),
                child: Row(
                  children: [
                    if (widget.icon case final icon?) ...[
                      IconTheme.merge(
                        data: IconThemeData(
                          size: AppTokens.iconSM,
                          color: widget.selected ? foreground : cs.primary,
                        ),
                        child: icon,
                      ),
                      const SizedBox(width: AppTokens.spaceSMD),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          DefaultTextStyle.merge(
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w500,
                              color: foreground,
                            ),
                            child: widget.title,
                          ),
                          ?subtitle,
                        ],
                      ),
                    ),
                    if (showActions)
                      for (final action in widget.actions)
                        AppIconButton(
                          size: AppIconButtonSize.small,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          icon: Icon(action.icon),
                          tooltip: action.tooltip,
                          isSelected: action.selected,
                          onPressed: action.onPressed,
                        )
                    else if (widget.trailingText case final trailing?)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppTokens.spaceXS,
                        ),
                        child: Text(trailing, style: secondaryStyle),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// כותרת קבוצה ברשימה צפופה. כותרת ריקה — רווח בלבד.
class CompactListHeader extends StatelessWidget {
  const CompactListHeader({super.key, required this.title});

  final String? title;

  @override
  Widget build(BuildContext context) {
    final text = title;
    if (text == null || text.isEmpty) {
      return const SizedBox(height: AppTokens.spaceSM);
    }
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(
        AppTokens.spaceSMD,
        AppTokens.spaceSMD,
        AppTokens.spaceSMD,
        AppTokens.spaceXS,
      ),
      child: Text(
        text,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          fontWeight: FontWeight.w600,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }
}
