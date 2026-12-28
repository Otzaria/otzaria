import 'package:flutter/material.dart';
import 'package:otzaria/find_ref/repository/db_reference_result.dart';
import 'package:otzaria/library/view/library_items.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';

/// שורת המשנה של תוצאת איתור: נתיב הספר, ובתוצאה חלקית גם הודעה שהמיקום
/// המבוקש לא נמצא — אחרת "סעיף א" נראה כאילו הוא מה שהתבקש.
class FindRefResultSubtitle extends StatelessWidget {
  const FindRefResultSubtitle({super.key, required this.result});

  final DbReferenceResult result;

  static bool hasContent(DbReferenceResult result) =>
      result.bookPath.isNotEmpty || result.isPartialTocMatch;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.bodySmall;
    final path = result.bookPath.isEmpty
        ? null
        : LibraryOverflowTooltipText(
            text: result.bookPath,
            maxLines: 1,
            style: style?.copyWith(color: colorScheme.onSurfaceVariant),
          );
    if (!result.isPartialTocMatch) return path ?? const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        ?path,
        Text(
          context.settingsText('המיקום המדויק לא נמצא – מוצג הקרוב ביותר'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style?.copyWith(color: colorScheme.tertiary),
        ),
      ],
    );
  }
}
