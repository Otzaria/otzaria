import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/misc/middle_click_autoscroll.dart';

/// פלטפורמת מגע: אין ריחוף, ומיקוד של שדה טקסט פותח מקלדת.
bool get isTouchListPlatform => switch (defaultTargetPlatform) {
  TargetPlatform.android || TargetPlatform.iOS => true,
  _ => false,
};

/// פעולה על שורה צפופה: כפתור בקצה השורה ופריט בתפריט ההקשר שלה.
class CompactRowAction {
  const CompactRowAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.isSelected = false,
    this.isDestructive = false,
  });

  final IconData icon;
  final String tooltip;

  /// null = מושבת.
  final VoidCallback? onPressed;
  final bool isSelected;
  final bool isDestructive;
}

/// שורה צפופה של חלונית (היסטוריה, סימניות, שולחנות עבודה): אייקון, כותרת
/// ושורת משנה, ובסוף [trailingText] שמתחלף ב-[actions] בריחוף או בפוקוס.
/// במגע הפעולות גלויות תמיד.
class CompactListRow extends StatefulWidget {
  const CompactListRow({
    super.key,
    required this.title,
    required this.onTap,
    this.onOpenInBackground,
    this.icon,
    this.subtitle,
    this.subtitleTooltip,
    this.trailingText,
    this.body,
    this.actions = const [],
    this.isSelected = false,
    this.isMarked = false,
  });

  /// בדרך כלל [Text]; הסגנון ושורה אחת נקבעים כאן.
  final Widget title;
  final VoidCallback onTap;

  /// לחיצת גלגל. null = לגלגל אין פעולה בשורה.
  final VoidCallback? onOpenInBackground;
  final Widget? icon;
  final String? subtitle;
  final String? subtitleTooltip;
  final String? trailingText;

  /// תוכן נוסף מתחת לשורה, למשל תצוגה מקדימה של הערה. רוחבו קבוע, גם כשהפעולות
  /// מופיעות בריחוף.
  final Widget? body;
  final List<CompactRowAction> actions;

  /// הפריט הפעיל, למשל שולחן העבודה הנוכחי.
  final bool isSelected;

  /// סמן המקלדת של הרשימה, כשהפוקוס עצמו בשדה החיפוש.
  final bool isMarked;

  static const double minHeight = 44;

  @override
  State<CompactListRow> createState() => _CompactListRowState();
}

class _CompactListRowState extends State<CompactListRow> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final selected = widget.isSelected;
    final foreground = selected ? AppSurfaces.onSelectedRow(cs) : cs.onSurface;
    final secondaryStyle = textTheme.bodySmall?.copyWith(
      color: selected ? foreground : cs.onSurfaceVariant,
    );
    final touch = isTouchListPlatform;
    final showActions =
        widget.actions.isNotEmpty &&
        (touch || _hovered || _focused || widget.isMarked);
    final onOpenInBackground = widget.onOpenInBackground;

    Widget row = Material(
      color: selected
          ? AppSurfaces.selectedRow(cs)
          : widget.isMarked
          ? AppSurfaces.focusedRow(cs)
          : Colors.transparent,
      borderRadius: AppTokens.borderRadiusAll,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: widget.isMarked
            ? AppSurfaces.focusRingDecoration(cs)
            : const BoxDecoration(),
        child: InkWell(
          borderRadius: AppTokens.borderRadiusAll,
          hoverColor: AppSurfaces.hoverRow(cs),
          onTap: widget.onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: CompactListRow.minHeight,
            ),
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(
                AppTokens.spaceSMD,
                AppTokens.spaceXS,
                AppTokens.spaceXS,
                AppTokens.spaceXS,
              ),
              child: _withBody(
                Row(
                  children: [
                    if (widget.icon case final icon?) ...[
                      IconTheme.merge(
                        data: IconThemeData(
                          size: AppTokens.iconMD,
                          color: selected ? foreground : cs.primary,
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
                          ?_buildSubtitle(secondaryStyle),
                        ],
                      ),
                    ),
                    if (widget.trailingText case final trailing?
                        when touch || !showActions)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppTokens.spaceXS,
                        ),
                        child: Text(trailing, style: secondaryStyle),
                      ),
                    if (showActions)
                      for (final action in widget.actions)
                        AppIconButton(
                          size: AppIconButtonSize.small,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          icon: Icon(action.icon),
                          tooltip: action.tooltip,
                          isSelected: action.isSelected ? true : null,
                          foregroundColor: selected ? foreground : null,
                          onPressed: action.onPressed,
                        ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (onOpenInBackground != null) {
      row = AutoScrollBarrier(
        child: GestureDetector(
          onTertiaryTapUp: (_) => onOpenInBackground(),
          child: row,
        ),
      );
    }
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (focused) => setState(() => _focused = focused),
        child: row,
      ),
    );
  }

  /// [CompactListRow.body] מתחת לכל השורה, מיושר לכותרת, כדי שהפעולות
  /// שמופיעות בריחוף לא ישנו את רוחבו.
  Widget _withBody(Widget row) {
    final body = widget.body;
    if (body == null) return row;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // גובה השורה בלי הריפוד, כדי שהתוכן לא יזוז כשהפעולות מופיעות.
        ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: CompactListRow.minHeight - 2 * AppTokens.spaceXS,
          ),
          child: row,
        ),
        Padding(
          padding: EdgeInsetsDirectional.only(
            start: widget.icon == null
                ? 0
                : AppTokens.iconMD + AppTokens.spaceSMD,
            end: AppTokens.spaceXS,
          ),
          child: body,
        ),
      ],
    );
  }

  Widget? _buildSubtitle(TextStyle? style) {
    final text = widget.subtitle;
    if (text == null || text.isEmpty) return null;
    final subtitle = Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    final tooltip = widget.subtitleTooltip?.trim();
    if (tooltip == null || tooltip.isEmpty) return subtitle;
    return Tooltip(message: tooltip, child: subtitle);
  }
}

/// כותרת קבוצה ברשימה צפופה.
class CompactListHeader extends StatelessWidget {
  const CompactListHeader({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppTokens.spaceSMD,
        AppTokens.spaceSMD,
        AppTokens.spaceSMD,
        AppTokens.spaceXS,
      ),
      child: Semantics(
        header: true,
        child: Text(
          title,
          style: theme.textTheme.bodySmall?.copyWith(
            fontWeight: FontWeight.w600,
            color: theme.colorScheme.primary,
          ),
        ),
      ),
    );
  }
}

/// פעולה קבועה בתחתית חלונית רשימה ("שולחן עבודה חדש").
class CompactListFooter extends StatelessWidget {
  const CompactListFooter({
    super.key,
    required this.icon,
    required this.text,
    required this.onPressed,
    this.startInset = 0,
  });

  final IconData icon;
  final String text;
  final VoidCallback onPressed;

  /// ריווח נוסף בצד ההתחלה, כדי שהאייקון יתיישר עם השורות שמעליו כשהן
  /// מוזזות פנימה (רווח הידית ברשימה שאפשר לסדר). הקו העליון נשאר לכל הרוחב.
  final double startInset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: cs.outlineVariant)),
      ),
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(
          AppTokens.spaceSM + startInset,
          AppTokens.spaceSM,
          AppTokens.spaceSM,
          AppTokens.spaceSM,
        ),
        child: Semantics(
          button: true,
          child: InkWell(
            borderRadius: AppTokens.borderRadiusAll,
            hoverColor: AppSurfaces.hoverRow(cs),
            onTap: onPressed,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 40),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppTokens.spaceSMD,
                ),
                child: Row(
                  children: [
                    Icon(icon, size: AppTokens.iconMD, color: cs.primary),
                    const SizedBox(width: AppTokens.spaceSMD),
                    Expanded(
                      child: Text(
                        text,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w500,
                          color: cs.primary,
                        ),
                      ),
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
