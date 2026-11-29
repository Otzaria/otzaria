import 'package:flutter/material.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/theme/app_tokens.dart';

/// תוכן חזותי בלבד: הכרטיס, הפוקוס והפעולות נשארים בבעלות BookGridItem.
class BookSpineContent extends StatelessWidget {
  const BookSpineContent({
    super.key,
    required this.book,
    required this.showTopics,
    required this.media,
    required this.actions,
  });

  final Book book;
  final bool showTopics;
  final Widget media;
  final Widget actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final author = book.author?.trim() ?? '';
    final path = (book.categoryPath ?? '').trim().isNotEmpty
        ? book.categoryPath!.trim()
        : book.topics.trim();
    final labels = [
      book.title,
      if (author.isNotEmpty) author,
      if (showTopics && path.isNotEmpty) path,
    ];
    return Padding(
      padding: const EdgeInsets.all(AppTokens.spaceSM),
      child: Column(
        children: [
          media,
          const SizedBox(height: AppTokens.spaceSM),
          Expanded(
            child: Tooltip(
              message: labels.join('\n'),
              excludeFromSemantics: true,
              child: RotatedBox(
                quarterTurns: 3,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      book.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                    if (author.isNotEmpty) ...[
                      const SizedBox(height: AppTokens.spaceXS),
                      Text(
                        author,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (showTopics && path.isNotEmpty) ...[
                      const SizedBox(height: AppTokens.spaceXS),
                      Text(
                        path,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.secondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          const Divider(height: AppTokens.spaceMD),
          actions,
        ],
      ),
    );
  }
}
