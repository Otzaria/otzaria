import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/view/tool_tile_metrics.dart';
import 'package:otzaria/widgets/layout/app_card.dart';

/// מצב משני של פריט בבורר הקבוצה, לפי סדר העדיפות של סמל המצב בפינה.
enum PluginGroupMemberStatus { none, inOtherGroup, hidden, disabled }

/// קובייה לבחירה מרובה בעורך הקבוצה, במראה קוביית לוח הכלים, עם תיבת סימון בפינה.
class PluginGroupMemberTile extends StatelessWidget {
  const PluginGroupMemberTile({
    super.key,
    required this.title,
    required this.selected,
    required this.onToggle,
    this.icon,
    this.imageIcon,
    this.details = const [],
    this.status = PluginGroupMemberStatus.none,
  });

  final String title;
  final IconData? icon;

  /// נתיב נכס לאייקון תמונה (כלי מובנה); גובר על [icon].
  final String? imageIcon;
  final bool selected;

  /// null בזמן שמירה: הקובייה לא מגיבה.
  final VoidCallback? onToggle;

  /// מידע משני: מוצג ברמז הריחוף ומוקרא כרמז נגישות.
  final List<String> details;
  final PluginGroupMemberStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // הצבעים של מה שעל רקע הבחירה ([AppSurfaces.onSelectedTheme]).
    final cs =
        (selected ? AppSurfaces.onSelectedTheme(theme) : theme).colorScheme;
    final enabled = onToggle != null;
    final dimmed =
        !enabled ||
        status == PluginGroupMemberStatus.hidden ||
        status == PluginGroupMemberStatus.disabled;
    final iconColor = dimmed ? cs.onSurfaceVariant : cs.primary;
    final hint = details.join('\n');
    final statusIcon = switch (status) {
      PluginGroupMemberStatus.none => null,
      PluginGroupMemberStatus.inOtherGroup => FluentIcons.folder_24_regular,
      PluginGroupMemberStatus.hidden => FluentIcons.eye_off_24_regular,
      PluginGroupMemberStatus.disabled => FluentIcons.prohibited_24_regular,
    };
    return Semantics(
      container: true,
      button: true,
      checked: selected,
      enabled: enabled,
      label: title,
      hint: hint.isEmpty ? null : hint,
      child: Tooltip(
        message: hint.isEmpty ? title : '$title\n$hint',
        waitDuration: AppTokens.hoverPreviewDelay,
        excludeFromSemantics: true,
        child: _TileSurface(
          selected: selected,
          onTap: onToggle,
          // הכותרת והסמלים כבר בתווית; פעולת הלחיצה של הכרטיס נשארת.
          child: ExcludeSemantics(
            child: Stack(
              children: [
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(AppTokens.spaceXS),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final size = ToolTileMetrics.iconSizeFor(
                          constraints.maxHeight,
                          labelHeight: ToolTileMetrics.labelBlockHeightFor(
                            MediaQuery.textScalerOf(context),
                          ),
                        );
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (imageIcon != null)
                              ImageIcon(
                                AssetImage(imageIcon!),
                                size: size,
                                color: iconColor,
                              )
                            else
                              Icon(icon, size: size, color: iconColor),
                            const SizedBox(height: AppTokens.spaceXS),
                            Flexible(
                              child: Text(
                                title,
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  height: ToolTileMetrics.labelLineHeight,
                                  color: cs.onSurface,
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
                PositionedDirectional(
                  top: AppTokens.spaceXS,
                  start: AppTokens.spaceXS,
                  child: selected
                      ? Icon(
                          FluentIcons.checkbox_checked_24_filled,
                          size: AppTokens.iconSM,
                          color: cs.primary,
                        )
                      : Icon(
                          FluentIcons.checkbox_unchecked_24_regular,
                          size: AppTokens.iconSM,
                          color: cs.outline,
                        ),
                ),
                if (statusIcon != null)
                  PositionedDirectional(
                    top: AppTokens.spaceXS,
                    end: AppTokens.spaceXS,
                    child: Icon(
                      statusIcon,
                      size: AppTokens.iconXS,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// אותו משטח כמו קוביית לוח הכלים: שקוף, ורקע ומסגרת רק בבחירה.
class _TileSurface extends StatelessWidget {
  const _TileSurface({
    required this.selected,
    required this.onTap,
    required this.child,
  });

  final bool selected;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: selected ? AppSurfaces.selectedRow(cs) : Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shape: selected
          ? AppCard.shape(
              cs,
              selectedBorder: AppSurfaces.selectedBorder(context),
            )
          : AppTokens.roundedShape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onFocusChange: (hasFocus) {
          if (!hasFocus ||
              FocusManager.instance.highlightMode !=
                  FocusHighlightMode.traditional) {
            return;
          }
          final node = FocusManager.instance.primaryFocus;
          if (node == null) return;

          void dismissOnBlur() {
            if (node.hasPrimaryFocus) return;
            node.removeListener(dismissOnBlur);
            Tooltip.dismissAllToolTips();
          }

          // פותחים רק אחרי שמאזיני הפוקוס סגרו את הרמז הקודם.
          scheduleMicrotask(() {
            if (!context.mounted || !node.hasPrimaryFocus) return;
            final tooltip = context.findAncestorStateOfType<TooltipState>();
            if (tooltip?.ensureTooltipVisible() ?? false) {
              node.addListener(dismissOnBlur);
            }
          });
        },
        mouseCursor: onTap == null ? null : SystemMouseCursors.click,
        hoverDuration: Durations.medium1,
        child: OnSelectedRow(selected: selected, child: child),
      ),
    );
  }
}
