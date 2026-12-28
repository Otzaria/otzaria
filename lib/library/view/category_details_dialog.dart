import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/book_common/view/book_source_dialog.dart'
    show splitShortAndFullDescription;
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/dialogs/dialogs_exports.dart';
import 'package:otzaria/widgets/misc/app_selection_area.dart';
import 'package:otzaria/widgets/feedback/app_scrollbar.dart';

/// מציג את כל פרטי הקטגוריה הזמינים.
Future<void> showCategoryDetailsDialog(
  BuildContext context,
  Category category,
) async {
  await showSingleActionDialog(
    context: context,
    title: CategoryDetailsContent.dialogTitle,
    icon: CategoryDetailsContent.dialogIcon,
    size: AppDialogSize.medium,
    confirmText: 'סגור',
    customContent: CategoryDetailsContent(category: category),
  );
}

/// גוף "אודות הקטגוריה", גם לתצוגה בתוך דיאלוג שכבר פתוח ("אודות הספר").
class CategoryDetailsContent extends StatefulWidget {
  const CategoryDetailsContent({super.key, required this.category});

  static const String dialogTitle = 'אודות הקטגוריה';
  static const IconData dialogIcon = FluentIcons.folder_24_regular;

  final Category category;

  @override
  State<CategoryDetailsContent> createState() => _CategoryDetailsContentState();
}

class _CategoryDetailsContentState extends State<CategoryDetailsContent> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final category = widget.category;
    final shortDescription = category.shortDescription.trim();
    // התיאור הקצר כבר בכותרת; כשהמורחב מתחיל בו, בכרטיס נשאר רק ההמשך.
    final split = splitShortAndFullDescription(
      shortDescription,
      category.description,
    );
    final fullDescription = split == null
        ? category.description.trim()
        : split.rest;

    // פס גלילה קבוע: תיאור מורחב ארוך נחתך בתחתית הדיאלוג, ובלי פס אין סימן
    // שיש המשך.
    return SizedBox(
      width: 500,
      child: AppScrollbar(
        controller: _scroll,
        thumbVisibility: true,
        child: SingleChildScrollView(
          controller: _scroll,
          child: AppSelectionArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DetailsHeading(
                  title: category.title,
                  subtitle: shortDescription,
                ),
                if (fullDescription.isNotEmpty) ...[
                  const SizedBox(height: AppTokens.spaceMD),
                  DetailsCard(
                    title: 'תיאור',
                    icon: FluentIcons.document_text_24_regular,
                    children: [DetailsText(fullDescription)],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
