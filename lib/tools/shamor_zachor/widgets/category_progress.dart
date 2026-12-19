import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/layout/app_card.dart';

import '../models/book_model.dart';
import '../providers/shamor_zachor_progress_provider.dart';

/// התקדמות מצטברת של קבוצת ספרים: מה שנלמד בעמודה הראשונה, כמו בכרטיס הספר.
@immutable
class CategoryProgress {
  const CategoryProgress({
    required this.learned,
    required this.total,
    required this.startedBooks,
    required this.bookCount,
  });

  factory CategoryProgress.of(
    Iterable<BookDetails> books,
    ShamorZachorProgressProvider progress,
  ) {
    var learned = 0;
    var total = 0;
    var started = 0;
    var count = 0;
    for (final details in books) {
      count++;
      final id = details.id;
      if (id == null) continue;
      final items = progress
          .bookDetailsForTracking(details)
          .totalLearnableItems;
      final done =
          (progress.getLearnProgressPercentageById(id, details) * items)
              .round();
      total += items;
      learned += done;
      if (done > 0) started++;
    }
    return CategoryProgress(
      learned: learned,
      total: total,
      startedBooks: started,
      bookCount: count,
    );
  }

  final int learned;
  final int total;
  final int startedBooks;
  final int bookCount;

  double get fraction => total == 0 ? 0 : learned / total;

  /// מתחת ל-10% עם ספרה אחרי הנקודה, כדי שהתקדמות קטנה בש"ס לא תוצג כ-0%.
  String get percentLabel {
    final percent = fraction * 100;
    return '${percent.toStringAsFixed(percent < 10 ? 1 : 0)}%';
  }
}

/// פס ההתקדמות של קטגוריה, באותו סגנון של כרטיס הספר.
class CategoryProgressBar extends StatelessWidget {
  const CategoryProgressBar({super.key, required this.progress});

  final CategoryProgress progress;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final small = Theme.of(context).textTheme.bodySmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: AppTokens.borderRadiusAll,
                child: LinearProgressIndicator(
                  minHeight: 8,
                  value: progress.fraction,
                  backgroundColor: cs.surfaceContainerHighest,
                ),
              ),
            ),
            const SizedBox(width: AppTokens.spaceSMD),
            Text(
              progress.percentLabel,
              style: small?.copyWith(fontWeight: FontWeight.w600),
            ),
          ],
        ),
        const SizedBox(height: AppTokens.spaceXS),
        Text(
          '${progress.learned} מתוך ${progress.total} · '
          '${progress.startedBooks} מתוך ${progress.bookCount} ספרים בלימוד',
          style: small?.copyWith(color: cs.onSurfaceVariant),
        ),
      ],
    );
  }
}

/// כרטיס הסיכום בראש הקטגוריה.
class CategoryProgressCard extends StatelessWidget {
  const CategoryProgressCard({
    super.key,
    required this.title,
    required this.progress,
  });

  final String title;
  final CategoryProgress progress;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.all(AppTokens.spaceMD),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
          const SizedBox(height: AppTokens.spaceSMD),
          CategoryProgressBar(progress: progress),
        ],
      ),
    );
  }
}

/// תת-קטגוריה (למשל סדר): כותרת ופס התקדמות. הספרים מוצגים רק כשהיא פתוחה.
class CategoryProgressSection extends StatelessWidget {
  const CategoryProgressSection({
    super.key,
    required this.title,
    required this.progress,
    required this.expanded,
    required this.onToggle,
    required this.child,
  });

  final String title;
  final CategoryProgress progress;
  final bool expanded;
  final VoidCallback onToggle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          button: true,
          expanded: expanded,
          child: InkWell(
            onTap: onToggle,
            borderRadius: AppTokens.borderRadiusAll,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceXS),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        expanded
                            ? FluentIcons.chevron_down_24_regular
                            : FluentIcons.chevron_left_24_regular,
                        size: AppTokens.iconMD,
                      ),
                      const SizedBox(width: AppTokens.spaceXS),
                      Icon(
                        FluentIcons.folder_24_regular,
                        color: cs.primary,
                        size: AppTokens.iconMD,
                      ),
                      const SizedBox(width: AppTokens.spaceSM),
                      Text(
                        title,
                        style: Theme.of(context).textTheme.titleLarge
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      const Expanded(child: Divider(indent: AppTokens.spaceMD)),
                    ],
                  ),
                  const SizedBox(height: AppTokens.spaceSM),
                  CategoryProgressBar(progress: progress),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: AppTokens.spaceSMD),
        if (expanded) child,
      ],
    );
  }
}
