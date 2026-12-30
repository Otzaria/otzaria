import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/layout/app_card.dart';

import '../models/book_model.dart';
import '../providers/shamor_zachor_progress_provider.dart';
import 'book_card_widget.dart';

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
    Map<BookDetails, ({int learned, int total})> counts,
  ) {
    var learned = 0;
    var total = 0;
    var started = 0;
    var count = 0;
    for (final details in books) {
      count++;
      final id = details.id;
      if (id == null) continue;
      final (learned: done, total: items) = counts.putIfAbsent(details, () {
        final items = progress
            .bookDetailsForTracking(details)
            .totalLearnableItems;
        final done =
            (progress.getLearnProgressPercentageById(id, details) * items)
                .round();
        return (learned: done, total: items);
      });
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
  /// התקדמות שהייתה מתעגלת ל-0.0% (סימון ראשון בבבלי) מוצגת כ-<0.1%.
  String get percentLabel {
    final percent = fraction * 100;
    final rounded = percent.toStringAsFixed(percent < 10 ? 1 : 0);
    return learned > 0 && rounded == '0.0' ? '<0.1%' : '$rounded%';
  }
}

/// התקדמות קטגוריה: אותה טבעת של כרטיס הספר, ולצדה הפירוט.
class CategoryProgressRow extends StatelessWidget {
  const CategoryProgressRow({super.key, required this.progress});

  final CategoryProgress progress;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        ProgressRing(
          progress: progress.fraction,
          percentLabel: progress.percentLabel,
        ),
        const SizedBox(width: AppTokens.spaceSMD),
        Flexible(
          child: Text(
            '${progress.learned} מתוך ${progress.total} · '
            '${progress.startedBooks} מתוך ${progress.bookCount} ספרים בלימוד',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: cs.onSurfaceVariant),
          ),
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
          CategoryProgressRow(progress: progress),
        ],
      ),
    );
  }
}

/// תת-קטגוריה (למשל סדר): כותרת והתקדמות. הספרים מוצגים רק כשהיא פתוחה.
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

  /// רוחב השברון וסמל התיקייה שלפני הכותרת, עם הרווחים שאחריהם.
  static const double _leadingWidth =
      AppTokens.iconMD +
      AppTokens.spaceXS +
      AppTokens.iconMD +
      AppTokens.spaceSM;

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
                  // הכותרת מקבלת את כל הרוחב שאחרי הסמלים ונשברת לשורות
                  // כשאינה נכנסת; הקו ממלא רק את מה שנשאר.
                  LayoutBuilder(
                    builder: (context, constraints) => Row(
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
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: math.max(
                              0,
                              constraints.maxWidth - _leadingWidth,
                            ),
                          ),
                          child: Text(
                            title,
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                        ),
                        const Expanded(
                          child: Divider(indent: AppTokens.spaceMD),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppTokens.spaceSM),
                  CategoryProgressRow(progress: progress),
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
