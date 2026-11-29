import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/app_input_tokens.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/misc/commentators_filter_button.dart';
import 'package:otzaria/widgets/text/otzaria_search_field_button.dart';

/// סרגל הכפתורים בראש חלונית המפרשים, בקורא הטקסט וב-PDF: בחירת מפרשים,
/// הרחבה או כיווץ של כולם, פתיחה בכרטיסייה, מעבר למפרש הבא וחיפוש.
class CommentaryPanelToolbar extends StatelessWidget {
  const CommentaryPanelToolbar({
    super.key,
    required this.onOpenFilter,
    required this.allExpanded,
    required this.onOpenSearch,
    this.onToggleAllExpanded,
    this.onOpenInNewTab,
    this.onNextCommentator,
  });

  /// ה-tooltip של פתיחת המפרשים בכרטיסייה, גם בכותרת החלונית המפוצלת.
  static const String openInNewTabTooltip = 'פתח כרטיסיית מפרשים';

  final VoidCallback onOpenFilter;
  final bool allExpanded;
  final VoidCallback onOpenSearch;

  /// null: אין מפרש נוסף ברשימה המוצגת, והכפתור מושבת.
  final VoidCallback? onNextCommentator;

  /// null: אין מפרשים נבחרים, והכפתור מוסתר.
  final VoidCallback? onToggleAllExpanded;

  /// null: הכפתור מוסתר.
  final VoidCallback? onOpenInNewTab;

  @override
  Widget build(BuildContext context) {
    final gap = SizedBox(
      width: AppDensity.of(context).spacing(AppTokens.spaceMD),
    );
    final theme = Theme.of(context);
    final desktopCompact =
        theme.extension<AppMenuMetrics>()?.compactMenus == true;
    const action = OtzariaSearchActionSize.slim;
    final style = theme.iconButtonTheme.style ?? const ButtonStyle();
    return IconButtonTheme(
      data: IconButtonThemeData(
        // מצומצם בדסקטופ: כפתור ואייקון בגודל כפתורי שורת החיפוש. במגע בלי שינוי.
        style: desktopCompact
            ? style.copyWith(
                padding: const WidgetStatePropertyAll(EdgeInsets.zero),
                minimumSize: WidgetStatePropertyAll(Size.square(action.button)),
                fixedSize: WidgetStatePropertyAll(Size.square(action.button)),
                iconSize: WidgetStatePropertyAll(action.icon),
                visualDensity: VisualDensity.compact,
              )
            : style,
      ),
      // גובה השורה כשדה החיפוש המצומצם, כדי שפתיחת החיפוש לא תזיז את הרשימה.
      child: SizedBox(
        height: desktopCompact ? AppInputTokens.compactHeight : null,
        child: Center(
          heightFactor: 1,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CommentatorsFilterButton(onPressed: onOpenFilter),
              if (onToggleAllExpanded != null) ...[
                Flexible(child: gap),
                IconButton(
                  icon: Icon(
                    allExpanded
                        ? FluentIcons.arrow_collapse_all_24_regular
                        : FluentIcons.arrow_expand_all_24_regular,
                  ),
                  tooltip: allExpanded
                      ? 'כווץ את כל המפרשים'
                      : 'הרחב את כל המפרשים',
                  onPressed: onToggleAllExpanded,
                ),
              ],
              if (onOpenInNewTab != null) ...[
                Flexible(child: gap),
                IconButton(
                  icon: const Icon(FluentIcons.open_24_regular),
                  tooltip: openInNewTabTooltip,
                  onPressed: onOpenInNewTab,
                ),
              ],
              Flexible(child: gap),
              IconButton(
                icon: const Icon(FluentIcons.arrow_down_24_regular),
                tooltip: context.settingsText('המפרש הבא'),
                onPressed: onNextCommentator,
              ),
              Flexible(child: gap),
              IconButton(
                icon: const Icon(FluentIcons.search_24_regular),
                tooltip: 'חיפוש',
                onPressed: onOpenSearch,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
