import 'package:flutter/material.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart'
    show SuperSliverList;
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/shelf_order.dart';
import 'package:otzaria/library/view/grid_items.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/utils/ui/book_format_icon.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria/widgets/widgets_exports.dart';

/// תצוגה מקדימה של תיקייה בספרייה: שם, נתיב, תיאור (אם קיים), מונים ורשימת
/// התוכן. לחיצה על תת-תיקייה נכנסת אליה.
class CategoryPreviewPanel extends StatelessWidget {
  final Category category;

  /// נתיב התיקיות שמעל, מוצג מתחת לשם. ריק = לא מוצג.
  final String parentPath;

  /// תתי-התיקיות והספרים, מסוננים וממוינים כפי שיוצגו בכניסה לתיקייה.
  final ShelfOrder content;

  /// null = התיקייה כבר פתוחה בספרייה, ואין לאן להיכנס.
  final VoidCallback? onOpen;
  final ValueChanged<Category> onOpenSubCategory;

  const CategoryPreviewPanel({
    super.key,
    required this.category,
    required this.parentPath,
    required this.content,
    this.onOpen,
    required this.onOpenSubCategory,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final description = categoryInfoText(category);
    final counts = categoryContentCountsText(
      subCategories: content.subCategories.length,
      books: content.leadingBooks.length + content.trailingBooks.length,
    );

    final itemCount = content.length;
    const headerInset = EdgeInsets.symmetric(
      horizontal: kNavTreeSideInset,
    );

    return GestureDetector(
      onDoubleTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          24 - kNavTreeSideInset,
          20,
          24 - kNavTreeSideInset,
          12,
        ),
        // הכותרת והרשימה גוללות יחד: בהגדלת טקסט ובשם ארוך הכותרת לבדה גבוהה
        // מהחלון, וברשימה נפרדת התוכן שמתחתיה לא היה נגיש.
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: headerInset,
                    child: _header(theme, cs),
                  ),
                  if (description != null) ...[
                    const SizedBox(height: 16),
                    Padding(
                      padding: headerInset,
                      child: Text(
                        description,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  ],
                  if (counts != null) ...[
                    const SizedBox(height: 16),
                    Padding(
                      padding: headerInset,
                      child: Text(
                        counts,
                        style: AppTextStyles.settingTitle.copyWith(
                          fontSize: AppTokens.fontMD,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                ],
              ),
            ),
            SuperSliverList.builder(
              itemCount: itemCount,
              itemBuilder: (context, index) => NavTreeGroupCard(
                isGroupStart: index == 0,
                isGroupEnd: index == itemCount - 1,
                child: _contentRow(content.entryAt(index)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _contentRow(Object entry) {
    if (entry is Category) {
      void open() => onOpenSubCategory(entry);
      // בלי לחיצה כפולה כאן, הלחיצה השנייה פותחת את התיקייה שבכותרת
      // או נוחתת על השורה שמופיעה במקום זו אחרי הכניסה.
      return GestureDetector(
        onDoubleTap: open,
        child: NavTreeTile(
          title: entry.title,
          level: 0,
          fontWeight: FontWeight.w600,
          onTap: open,
        ),
      );
    }
    final book = entry as Book;
    return NavTreeTile(
      title: book.title,
      subtitle: book.author?.trim(),
      level: 0,
      icon: bookFormatIcon(book),
      useFolderIcon: false,
      fontWeight: FontWeight.w500,
    );
  }

  Widget _header(ThemeData theme, ColorScheme cs) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final stackAction =
            constraints.maxWidth < MediaQuery.textScalerOf(context).scale(300);
        final action = onOpen == null
            ? null
            : ActionButton.recommended(
                text: 'פתח תיקייה',
                icon: FluentIcons.folder_open_24_regular,
                onPressed: onOpen,
              );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: cs.secondaryContainer,
                    borderRadius: AppTokens.borderRadiusAll,
                  ),
                  child: Icon(
                    FluentIcons.folder_24_regular,
                    size: AppTokens.iconLG,
                    color: cs.onSecondaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        category.title,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (parentPath.isNotEmpty)
                        Text(
                          parentPath,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: cs.secondary,
                          ),
                        ),
                    ],
                  ),
                ),
                if (action != null && !stackAction) ...[
                  const SizedBox(width: 12),
                  action,
                ],
              ],
            ),
            if (action != null && stackAction) ...[
              const SizedBox(height: 12),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: action,
              ),
            ],
          ],
        );
      },
    );
  }
}

/// שורת המונים של התיקייה, או null כשהיא ריקה.
@visibleForTesting
String? categoryContentCountsText({
  required int subCategories,
  required int books,
}) {
  final parts = [
    if (subCategories == 1) 'תיקייה אחת',
    if (subCategories > 1) '$subCategories תיקיות',
    if (books == 1) 'ספר אחד',
    if (books > 1) '$books ספרים',
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}
