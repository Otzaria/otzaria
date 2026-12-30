import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/library_tree_rows.dart';
import 'package:otzaria/library/view/category_details_dialog.dart';
import 'package:otzaria/library/view/library_items.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/controls/bar_button.dart';
import 'package:otzaria/widgets/misc/expanding_chevron.dart';

/// הגובה המזערי של שורה בתוך תיקייה פתוחה: מעט צפוף מהתיקייה העליונה.
const double kLibraryInnerRowHeight = 38;

/// הגובה של שורת תיקייה עליונה בגודל הטקסט הרגיל.
const double kLibraryTopFolderHeight = _kIconBox + 2 * AppTokens.spaceSM;

const double _kIconBox = 26;
const double _kInnerIconBox = 24;

/// סביב רשימת שורות: בזמן גלילה הרמזים של השורה שתחת הסמן כבויים, כדי שלא
/// ינועו איתה ולא ייפתחו בכל שורה שעוברת תחתיו.
class LibraryScrollActivity extends StatefulWidget {
  const LibraryScrollActivity({super.key, required this.child});

  final Widget child;

  /// האם הרשימה שמסביב נגללת כרגע.
  static bool of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_ScrollActivityScope>()
          ?.notifier
          ?.value ??
      false;

  @override
  State<LibraryScrollActivity> createState() => _LibraryScrollActivityState();
}

class _LibraryScrollActivityState extends State<LibraryScrollActivity> {
  final _isScrolling = ValueNotifier(false);
  Timer? _end;

  @override
  void dispose() {
    _end?.cancel();
    _isScrolling.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification) {
      _end?.cancel();
      _isScrolling.value = true;
    } else if (notification is ScrollEndNotification) {
      // קפיצה מתחילה ומסתיימת מיד, ובין נקישות של הגלגלת יש הפסקות קצרות.
      _end?.cancel();
      _end = Timer(AppTokens.animFast, () => _isScrolling.value = false);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: _ScrollActivityScope(
          notifier: _isScrolling,
          child: widget.child,
        ),
      );
}

class _ScrollActivityScope extends InheritedNotifier<ValueNotifier<bool>> {
  const _ScrollActivityScope({required super.notifier, required super.child});
}

/// שורה בחלונית הספרייה: סמל, שם, שורות פירוט ופקדים בקצה.
///
/// ההזחה והרקע של [level] מגיעים מ-`LibraryBranchSurface`.
class LibraryRow extends StatefulWidget {
  const LibraryRow({
    super.key,
    required this.icon,
    required this.title,
    required this.onTap,
    this.isCategory = false,
    this.level = 0,
    this.details = const [],
    this.actions,
    this.info,
    this.isMarked = false,
    this.isExpanded,
    this.keepsEdgeSlot = false,
  });

  final Widget icon;
  final String title;
  final VoidCallback onTap;

  /// תיקייה: רקע הסמל בצבע הערכה, ובשאר השורות באפור.
  final bool isCategory;
  final int level;
  final List<Widget> details;

  /// פקדים שמוצגים תמיד בקצה השורה.
  final Widget? actions;

  /// לחצן המידע. במחשב הוא מוצג בריחוף, במיקוד מקלדת ובשורה מסומנת, ומקומו
  /// שמור תמיד.
  final Widget? info;

  /// השורה שהמקלדת עומדת עליה; Enter בשדה החיפוש מפעיל אותה.
  final bool isMarked;

  /// null בשורה שאינה תיקייה.
  final bool? isExpanded;

  /// שומר את מקום הפקדים גם כשאין כאלה, מתחת לחצים של התיקיות בעץ.
  final bool keepsEdgeSlot;

  static const double iconSize = 14;

  static TextStyle? detailStyle(BuildContext context) =>
      Theme.of(context).textTheme.bodySmall?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      );

  @override
  State<LibraryRow> createState() => _LibraryRowState();
}

class _LibraryRowState extends State<LibraryRow> {
  bool _isHovered = false;
  bool _isFocused = false;

  /// העמודה שבקצה השורה, לחץ או לשלוש הנקודות, כדי שיעמדו זה מתחת לזה.
  static const double _edgeSlot = 28;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isMarked = widget.isMarked;
    final isExpanded = widget.isExpanded;
    final isInner = widget.level > 0;
    final isTouch = BarButton.isTouch(context);
    final isTopCategory = isExpanded != null && !isInner;
    final markedBorder = isMarked ? AppSurfaces.selectedBorder(context) : null;
    final iconBox = isInner ? _kInnerIconBox : _kIconBox;
    final row = Semantics(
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
          onTap: widget.onTap,
          onHover: (value) => setState(() => _isHovered = value),
          onFocusChange: (value) => setState(() => _isFocused = value),
          child: OnSelectedRow(
            selected: isMarked,
            child: Builder(
              builder: (context) {
                final theme = Theme.of(context);
                final cs = theme.colorScheme;
                return ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: isTouch && (isInner || isExpanded != null)
                        ? kMinInteractiveDimension
                        : isInner
                        ? kLibraryInnerRowHeight
                        : 0,
                  ),
                  child: Padding(
                    padding: isInner
                        ? const EdgeInsetsDirectional.fromSTEB(
                            AppTokens.spaceSM,
                            AppTokens.spaceXS,
                            AppTokens.space2XS,
                            AppTokens.spaceXS,
                          )
                        : const EdgeInsetsDirectional.fromSTEB(
                            AppTokens.spaceMD,
                            AppTokens.spaceSM,
                            AppTokens.spaceSM,
                            AppTokens.spaceSM,
                          ),
                    child: Row(
                      children: [
                        Container(
                          width: iconBox,
                          height: iconBox,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: isMarked
                                ? AppSurfaces.card(context)
                                : widget.isCategory
                                ? cs.secondaryContainer
                                : cs.surfaceContainerHighest,
                            borderRadius: AppTokens.borderRadiusAll,
                          ),
                          child: widget.icon,
                        ),
                        const SizedBox(width: AppTokens.spaceSM),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              LibraryOverflowTooltipText(
                                text: widget.title,
                                maxLines: 1,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: isTopCategory
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                  color: cs.onSurface,
                                ),
                              ),
                              ...widget.details,
                            ],
                          ),
                        ),
                        const SizedBox(width: AppTokens.spaceXS),
                        // מוחרג ממסלול הפוקוס: Tab עוצר רק על השורה.
                        ExcludeFocusTraversal(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (widget.info case final info?)
                                _RevealedInfo(
                                  isVisible:
                                      isTouch ||
                                      isMarked ||
                                      _isHovered ||
                                      _isFocused,
                                  child: info,
                                ),
                              // בקצה, אחרי המידע שמוסתר: אחרת נשאר לידן חור ריק.
                              if (widget.keepsEdgeSlot)
                                SizedBox(
                                  width: _edgeSlot,
                                  child: Center(child: widget.actions),
                                )
                              else
                                ?widget.actions,
                            ],
                          ),
                        ),
                        if (isExpanded != null)
                          SizedBox(
                            width: isInner ? _edgeSlot : null,
                            child: ExpandingChevron(
                              isExpanded: isExpanded,
                              style: ExpandingChevronStyle.tree,
                              color: cs.onSurfaceVariant,
                              size: AppTokens.iconSM,
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    return TooltipVisibility(
      visible: !(_isHovered && LibraryScrollActivity.of(context)),
      child: row,
    );
  }
}

/// כשהלחצן מוסתר, נגיעה באצבע במקומו מפעילה את השורה. לקורא מסך הוא פעיל תמיד.
class _RevealedInfo extends StatelessWidget {
  const _RevealedInfo({required this.isVisible, required this.child});

  final bool isVisible;
  final Widget child;

  @override
  Widget build(BuildContext context) => _PointerGate(
    isOpen: isVisible,
    child: AnimatedOpacity(
      opacity: isVisible ? 1 : 0,
      alwaysIncludeSemantics: true,
      duration: AppMotion.duration(context, AppTokens.animFast),
      child: child,
    ),
  );
}

/// [IgnorePointer] שאינו חוסם גם את הפעולות של קורא המסך.
class _PointerGate extends SingleChildRenderObjectWidget {
  const _PointerGate({required this.isOpen, required super.child});

  final bool isOpen;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPointerGate(isOpen);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderPointerGate).isOpen = isOpen;
}

class _RenderPointerGate extends RenderProxyBox {
  _RenderPointerGate(this.isOpen);

  bool isOpen;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      isOpen && super.hitTest(result, position: position);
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
      actions: CategoryActionsMenuButton(category: category),
      info: switch (categoryInfoText(category)) {
        final info? => LibraryInfoButton(
          label: context.settingsText('אודות הקטגוריה'),
          description: info,
          onPressed: () => showCategoryDetails(context, category),
        ),
        null => null,
      },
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
    final theme = Theme.of(context);
    // האייקון יושב על רקע הבחירה כשהשורה מסומנת.
    final cs =
        (isMarked ? AppSurfaces.onSelectedTheme(theme) : theme).colorScheme;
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
      keepsEdgeSlot: !showPath,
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
      actions: isExternal
          ? Icon(
              FluentIcons.open_24_regular,
              size: AppTokens.iconXS,
              color: cs.onSurfaceVariant,
            )
          : BookActionsMenuButton(book: book, onBookDeleted: onDeleted),
      info: LibraryInfoButton(
        label: context.settingsText('אודות הספר'),
        description: bookInfoText(book),
        onPressed: () => onShowDetails(context),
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
      color: isMarked
          ? AppSurfaces.onSelectedTheme(
              Theme.of(context),
            ).colorScheme.onSurfaceVariant
          : Theme.of(context).colorScheme.onSurfaceVariant,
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
