import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/library_tree_rows.dart';
import 'package:otzaria/library/view/category_details_dialog.dart';
import 'package:otzaria/library/view/library_items.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/misc/expanding_chevron.dart';

/// ההזחה של כל רמה בעץ.
const double _kLevelIndent = 18;

/// שורה בחלונית הספרייה: סמל, שם, שורות פירוט ופקדים בקצה.
class LibraryRow extends StatelessWidget {
  const LibraryRow({
    super.key,
    required this.icon,
    required this.title,
    required this.onTap,
    this.isCategory = false,
    this.level = 0,
    this.details = const [],
    this.trailing,
    this.isMarked = false,
    this.isExpanded,
  });

  final Widget icon;
  final String title;
  final VoidCallback onTap;

  /// תיקייה: רקע הסמל בצבע הערכה, ובשאר השורות באפור.
  final bool isCategory;
  final int level;
  final List<Widget> details;
  final Widget? trailing;

  /// השורה שהמקלדת עומדת עליה; Enter בשדה החיפוש מפעיל אותה.
  final bool isMarked;

  /// null בשורה שאינה תיקייה.
  final bool? isExpanded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isTopCategory = isExpanded != null && level == 0;
    final markedBorder = isMarked ? AppSurfaces.selectedBorder(context) : null;
    return Semantics(
      selected: isMarked,
      expanded: isExpanded,
      child: Material(
        color: isMarked ? AppSurfaces.selectedRow(cs) : Colors.transparent,
        shape: markedBorder == null
            ? null
            : Border.symmetric(
                horizontal: BorderSide(
                  color: markedBorder,
                  width: AppTokens.borderThin,
                ),
              ),
        child: InkWell(
          mouseCursor: SystemMouseCursors.click,
          onTap: onTap,
          child: Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              AppTokens.spaceMD + level * _kLevelIndent,
              AppTokens.spaceSM,
              AppTokens.spaceSM,
              AppTokens.spaceSM,
            ),
            child: Row(
              children: [
                Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: isMarked
                        ? AppSurfaces.card(context)
                        : isCategory
                        ? cs.secondaryContainer
                        : cs.surfaceContainerHighest,
                    borderRadius: AppTokens.borderRadiusAll,
                  ),
                  child: icon,
                ),
                const SizedBox(width: AppTokens.spaceSM),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      LibraryOverflowTooltipText(
                        text: title,
                        maxLines: 1,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: isTopCategory
                              ? FontWeight.w700
                              : FontWeight.w600,
                          color: cs.onSurface,
                        ),
                      ),
                      ...details,
                    ],
                  ),
                ),
                if (trailing case final trailing?) ...[
                  const SizedBox(width: AppTokens.spaceXS),
                  trailing,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  static const double iconSize = 14;

  static TextStyle? detailStyle(BuildContext context) =>
      Theme.of(context).textTheme.bodySmall?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      );
}

/// תיקייה: בעץ נפתחת ונסגרת במקומה, ובתוצאות ([isExpanded] ריק) מוצג נתיבה.
class LibraryCategoryRow extends StatelessWidget {
  const LibraryCategoryRow({
    super.key,
    required this.category,
    required this.onTap,
    this.level = 0,
    this.isExpanded,
    this.isMarked = false,
  });

  final Category category;
  final VoidCallback onTap;
  final int level;
  final bool? isExpanded;
  final bool isMarked;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final expanded = isExpanded;
    final parentPath = expanded == null ? categoryParentPath(category) : '';
    return LibraryRow(
      icon: Icon(
        expanded ?? false
            ? FluentIcons.folder_open_24_regular
            : FluentIcons.folder_24_regular,
        size: LibraryRow.iconSize,
        color: cs.onSecondaryContainer,
      ),
      title: category.title,
      isCategory: true,
      level: level,
      isExpanded: expanded,
      isMarked: isMarked,
      onTap: onTap,
      details: [
        if (parentPath.isNotEmpty)
          LibraryOverflowTooltipText(
            text: parentPath,
            maxLines: 1,
            style: LibraryRow.detailStyle(context),
          ),
      ],
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeFocusTraversal(
            child: CategoryActionsMenuButton(category: category),
          ),
          if (categoryInfoText(category) case final info?)
            ExcludeFocusTraversal(
              child: LibraryInfoButton(
                label: context.settingsText('אודות הקטגוריה'),
                description: info,
                onPressed: () => showCategoryDetails(context, category),
              ),
            ),
          if (expanded != null)
            ExpandingChevron(
              isExpanded: expanded,
              style: ExpandingChevronStyle.tree,
              color: cs.onSurfaceVariant,
              size: AppTokens.iconSM,
            ),
        ],
      ),
    );
  }
}

/// ספר בעץ או בתוצאות. בתוצאות ([showPath]) מוצג גם נתיב התיקיות.
class LibraryBookRow extends StatelessWidget {
  const LibraryBookRow({
    super.key,
    required this.book,
    required this.onTap,
    required this.onShowAuthor,
    required this.onShowCategory,
    required this.onShowDetails,
    this.onDeleted,
    this.level = 0,
    this.showPath = false,
    this.isMarked = false,
  });

  final Book book;
  final VoidCallback onTap;
  final ValueChanged<String> onShowAuthor;
  final ValueChanged<Category> onShowCategory;

  /// מקבל את ה-context של השורה, שהחלון נפתח בצמוד אליה.
  final ValueChanged<BuildContext> onShowDetails;
  final VoidCallback? onDeleted;
  final int level;
  final bool showPath;
  final bool isMarked;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final book = this.book;
    final isExternal = book is ExternalLibraryBook;
    final detailStyle = LibraryRow.detailStyle(context);
    final author = book.author?.trim() ?? '';
    // ספר של קטלוג חיצוני שנמצא במחשב אינו בעץ: הקישור לא היה מוביל אליו.
    final isInLibrary =
        !isExternal && (book.isOfficialLibraryBook || book.isPersonalBook);
    final authors = isInLibrary ? book.authors : const <String>[];
    final path = showPath && !isExternal
        ? libraryCategoryChain(book.category)
        : const <Category>[];
    final pathText = !showPath || isExternal || path.isNotEmpty
        ? ''
        : (book.categoryPath ?? '').trim().isNotEmpty
        ? book.categoryPath!.trim()
        : book.topics.trim();

    return LibraryRow(
      icon: libraryBookIcon(book, cs, LibraryRow.iconSize),
      title: book.title,
      level: level,
      isMarked: isMarked,
      onTap: onTap,
      details: [
        if (author.isNotEmpty)
          if (authors.isNotEmpty)
            LibraryRowLinks(
              links: [
                for (final name in authors)
                  (
                    authors.length == 1 ? author : name,
                    () => onShowAuthor(name),
                  ),
              ],
              tooltip: context.settingsText('כל ספרי המחבר'),
              tooltipTriggerMode: TooltipTriggerMode.manual,
              style: detailStyle,
            )
          else
            LibraryOverflowTooltipText(
              text: author,
              maxLines: 1,
              style: detailStyle,
            ),
        if (path.isNotEmpty)
          LibraryRowLinks(
            links: [
              for (final category in path)
                (category.title, () => onShowCategory(category)),
            ],
            tooltip: context.settingsText('הצג את התיקייה בעץ'),
            tooltipTriggerMode: TooltipTriggerMode.manual,
            style: detailStyle?.copyWith(color: cs.secondary),
            fullText: path.map((category) => category.title).join(' › '),
          )
        else if (pathText.isNotEmpty)
          LibraryOverflowTooltipText(
            text: pathText,
            maxLines: 1,
            style: detailStyle?.copyWith(color: cs.secondary),
          ),
      ],
      // מוחרג ממסלול הפוקוס: Tab עוצר רק על השורה.
      trailing: ExcludeFocusTraversal(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isExternal)
              Icon(
                FluentIcons.open_24_regular,
                size: AppTokens.iconXS,
                color: cs.onSurfaceVariant,
              )
            else
              BookActionsMenuButton(book: book, onBookDeleted: onDeleted),
            LibraryInfoButton(
              label: context.settingsText('אודות הספר'),
              description: bookInfoText(book),
              onPressed: () => onShowDetails(context),
            ),
          ],
        ),
      ),
    );
  }
}

/// "הצג עוד" בסוף תיקייה ארוכה; מרחיב אותה במקומה.
class LibraryShowMoreRow extends StatelessWidget {
  const LibraryShowMoreRow({
    super.key,
    required this.hiddenBooks,
    required this.onTap,
    this.level = 0,
    this.isMarked = false,
  });

  final int hiddenBooks;
  final VoidCallback onTap;
  final int level;
  final bool isMarked;

  @override
  Widget build(BuildContext context) => LibraryRow(
    icon: Icon(
      FluentIcons.more_horizontal_24_regular,
      size: LibraryRow.iconSize,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
    title: context.settingsText(
      'הצג עוד {count} ספרים',
      args: {'count': hiddenBooks},
    ),
    level: level,
    isMarked: isMarked,
    onTap: onTap,
  );
}
