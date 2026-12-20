import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/library_grid_size.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/services/custom_folders/bloc/custom_folders_bloc.dart';
import 'package:otzaria/settings/services/custom_folders/custom_folder.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/external_catalog_mapper.dart';
import 'package:otzaria/plugins/services/plugin_library_books_registry.dart';
import 'package:otzaria/plugins/utils/plugin_icon_resolver.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';

import 'dart:math';

import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/data/book_locator.dart';
import 'package:otzaria/library/view/category_details_dialog.dart';
import 'package:otzaria/library/view/book_versions_dialog.dart';
import 'package:otzaria/text_book/utils/book_versions_action.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/book_common/view/book_source_dialog.dart';
import 'package:otzaria/services/book_details_service.dart';
import 'package:otzaria/widgets/dialogs/dialogs_exports.dart';
import 'package:otzaria/widgets/layout/app_card.dart';
import 'package:otzaria/utils/ui/book_format_icon.dart';
import 'package:otzaria/widgets/text/overflow_tooltip_text.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';

/// מספר התווים המרבי בתיאור קצר המוצג בכרטיס ספר, כולל שלוש הנקודות.
const kBookCardDescriptionMaxCharacters = 120;

/// מקצר תיאור לכרטיס ספר ושומר מקום לשלוש נקודות כשנדרש.
String truncateBookCardDescription(String description) {
  final trimmed = description.trim();
  if (trimmed.length <= kBookCardDescriptionMaxCharacters) return trimmed;
  final contentLength = kBookCardDescriptionMaxCharacters - 3;
  return '${trimmed.substring(0, contentLength).trimRight()}...';
}

String? _bookInfoTooltipText(Book book) {
  final fullDescription = book.heDesc?.trim();
  if (fullDescription != null && fullDescription.isNotEmpty) {
    return fullDescription;
  }
  final shortDescription = book.heShortDesc?.trim();
  return shortDescription == null || shortDescription.isEmpty
      ? null
      : shortDescription;
}

/// הטקסט שיוצג ב־Tooltip של לחצן המידע לקטגוריה.
String? categoryInfoText(Category category) {
  final fullDescription = category.description.trim();
  if (fullDescription.isNotEmpty) return fullDescription;

  final shortDescription = category.shortDescription.trim();
  return shortDescription.isEmpty ? null : shortDescription;
}

/// מחזיר את נתיב הלוגו של הקטלוג החיצוני שממנו מגיע הספר, או null אם זהו
/// ספר מקומי רגיל ללא מקור חיצוני.
///
/// ספר היברובוקס שהורד מקומית מומר ל-[PdfBook] (ראה
/// `FileSystemData.mapHebrewBooksToLocal`) אך שומר את [Book.externalLibraryId]
/// (למשל `hb:123`). לכן הזיהוי מסתמך על המזהה החיצוני האמין — ולא על נתיב
/// הקובץ, שעלול להכיל את המחרוזת `otzaria` ולגרום לזיהוי שגוי של כל ספר מקומי.
String? externalCatalogLogoAsset(Book book) {
  final id = book.externalLibraryId;
  final link = book is ExternalLibraryBook ? book.link.toString() : null;
  if ((id == null || id.isEmpty) && (link == null || link.isEmpty)) {
    return null;
  }
  switch (ExternalCatalogMapper.catalogFromLinkOrId(
    externalLibraryId: id,
    link: link,
  )) {
    case ExternalCatalogType.otzar:
      return 'assets/logos/otzar.ico';
    case ExternalCatalogType.hebrew:
      return 'assets/logos/hebrew_books.png';
    case null:
      return null;
  }
}

/// אייקון הספק לספר שתוסף הוסיף; `null` לכל ספר אחר.
Widget? pluginBookIcon(
  Book book, {
  required Color color,
  required double size,
}) {
  final provider = PluginLibraryBooksRegistry.instance.providerOf(book);
  if (provider == null) return null;
  return Icon(
    pluginIconFromName(provider.iconName) ?? FluentIcons.book_24_regular,
    color: color,
    size: size,
  );
}

/// בונה את תוכן אייקון הספר: לוגו הקטלוג החיצוני אם קיים, אחרת אייקון לפי סוג הקובץ.
Widget _buildBookIconChild(Book book, ColorScheme cs, double iconSize) {
  final pluginIcon = pluginBookIcon(
    book,
    color: cs.onSecondaryContainer,
    size: iconSize,
  );
  if (pluginIcon != null) return pluginIcon;
  final logoAsset = externalCatalogLogoAsset(book);
  if (logoAsset != null) {
    return Image.asset(
      logoAsset,
      width: iconSize,
      height: iconSize,
      fit: BoxFit.contain,
    );
  }
  return BookFormatIcon(
    book: book,
    color: cs.onSecondaryContainer,
    size: iconSize,
  );
}

final _libraryOverflowCache = newTextOverflowCache();
const double _kLibraryInfoButtonExtent = 28;

/// כפתור "פרטים" של פריט ברשת, עם [tooltip] מלא כשיש.
Widget _libraryInfoButton(
  BuildContext context, {
  required String? tooltip,
  required VoidCallback onPressed,
}) {
  final cs = Theme.of(context).colorScheme;
  final button = Container(
    width: _kLibraryInfoButtonExtent,
    height: _kLibraryInfoButtonExtent,
    decoration: BoxDecoration(
      color: cs.surfaceContainerHighest,
      borderRadius: AppTokens.borderRadiusAll,
    ),
    child: IconButton(
      onPressed: onPressed,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(
        width: _kLibraryInfoButtonExtent,
        height: _kLibraryInfoButtonExtent,
      ),
      icon: Icon(
        FluentIcons.info_24_regular,
        size: 15,
        color: cs.onSurfaceVariant,
      ),
    ),
  );
  if (tooltip == null) return button;
  return Tooltip(
    message: tooltip,
    waitDuration: const Duration(milliseconds: 400),
    textAlign: TextAlign.start,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    margin: const EdgeInsets.all(12),
    constraints: const BoxConstraints(maxWidth: 320),
    child: button,
  );
}

class LibraryOverflowTooltipText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final int maxLines;
  final TextAlign textAlign;

  const LibraryOverflowTooltipText({
    super.key,
    required this.text,
    this.style,
    this.maxLines = 2,
    this.textAlign = TextAlign.start,
  });

  @override
  Widget build(BuildContext context) => OverflowTooltipText(
    text: text,
    style: style,
    maxLines: maxLines,
    textAlign: textAlign,
    cache: _libraryOverflowCache,
    tooltipTheme: TooltipTheme.of(context).copyWith(
      preferBelow: false,
      verticalOffset: 18,
      textAlign: TextAlign.start,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      margin: const EdgeInsets.all(12),
      constraints: const BoxConstraints(maxWidth: 260),
    ),
  );
}

class LibraryItemTitle extends StatelessWidget {
  final String text;
  final bool isFolder;
  final int maxLines;

  const LibraryItemTitle({
    super.key,
    required this.text,
    required this.isFolder,
    this.maxLines = 2,
  });

  /// סגנון הכותרת, גם למדידת גובה הכרטיס ([narrowCategoryCardHeight]).
  static TextStyle? styleOf(BuildContext context, bool isFolder) {
    final theme = Theme.of(context);
    return theme.textTheme.titleMedium?.copyWith(
      fontWeight: isFolder ? FontWeight.w700 : FontWeight.w600,
      color: theme.textTheme.titleMedium?.color ?? theme.colorScheme.onSurface,
    );
  }

  @override
  Widget build(BuildContext context) {
    return LibraryOverflowTooltipText(
      text: text,
      maxLines: maxLines,
      textAlign: TextAlign.start,
      style: styleOf(context, isFolder),
    );
  }
}

/// רקע תג האייקון בכרטיס. בכרטיס נבחר הרקע הוא [AppSurfaces.selectedRow],
/// אותו גוון כמו התג, ולכן התג בצבע הכרטיס.
Color _iconBadgeColor(BuildContext context, bool cardSelected) => cardSelected
    ? AppSurfaces.card(context)
    : Theme.of(context).colorScheme.secondaryContainer;

/// אותה בחירת גודל לפריסת הרשת, לספרים ולתיקיות שבתוכה.
class LibraryGridSizeScope extends InheritedWidget {
  const LibraryGridSizeScope({
    super.key,
    required this.size,
    required super.child,
  });

  final LibraryGridSize size;

  static LibraryGridSize of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LibraryGridSizeScope>()?.size ??
      LibraryGridSize.large;

  @override
  bool updateShouldNotify(LibraryGridSizeScope oldWidget) =>
      size != oldWidget.size;
}

extension _GridDimensions on LibraryGridSize {
  bool get singleLine => this == LibraryGridSize.small;
  bool get dense => singleLine || this == LibraryGridSize.medium;

  double get badgeExtent => switch (this) {
    LibraryGridSize.small => AppTokens.iconMD,
    LibraryGridSize.medium => AppTokens.iconLG,
    LibraryGridSize.large => AppTokens.spaceXL,
    LibraryGridSize.extraLarge => AppTokens.iconXL,
  };

  double get iconExtent => switch (this) {
    LibraryGridSize.small || LibraryGridSize.medium => AppTokens.iconXS,
    LibraryGridSize.large => AppTokens.iconSM,
    LibraryGridSize.extraLarge => AppTokens.iconLG,
  };

  int columns(double width) => switch (this) {
    LibraryGridSize.small => max(1, min(width ~/ 200, 8)),
    LibraryGridSize.medium => max(1, min(width ~/ 210, 7)),
    LibraryGridSize.large => max(1, min(width ~/ 250, 5)),
    LibraryGridSize.extraLarge => max(1, min(width ~/ 340, 4)),
  };
}

class _SingleLineTitle extends StatelessWidget {
  const _SingleLineTitle(this.title, {required this.details});

  final String title;
  final List<String?> details;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: [
      title,
      for (final detail in details)
        if (detail != null && detail.trim().isNotEmpty) detail,
    ].join('\n'),
    child: Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.titleSmall,
    ),
  );
}

class CategoryGridItem extends StatelessWidget {
  final Category category;
  final VoidCallback onCategoryClickCallback;
  final FocusNode? focusNode;
  final bool isSelected;
  final VoidCallback? onFocused;

  /// נתיב האב שמוצג מתחת לכותרת — בתוצאות חיפוש, כדי להבחין בין תיקיות באותו שם.
  final String? parentPath;

  /// משבצת מדף רשמי בתוצאות האיתור: הכותרת ומתחתיה הנתיב, כמו בשורת ספר.
  final bool compact;

  const CategoryGridItem({
    super.key,
    required this.category,
    required this.onCategoryClickCallback,
    this.focusNode,
    this.isSelected = false,
    this.parentPath,
    this.onFocused,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final infoText = categoryInfoText(category);
    final size = LibraryGridSizeScope.of(context);
    if (compact && !size.singleLine) return _buildCompact(context, infoText);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final personalSource = category.personalSource;
    final folderIcon = Container(
      width: size.badgeExtent,
      height: size.badgeExtent,
      decoration: BoxDecoration(
        color: _iconBadgeColor(context, isSelected),
        borderRadius: AppTokens.borderRadiusAll,
      ),
      child: Icon(
        FluentIcons.folder_24_regular,
        color: cs.onSecondaryContainer,
        size: size.iconExtent,
      ),
    );
    return AppCard(
      onTap: onCategoryClickCallback,
      focusNode: focusNode,
      requestFocusOnTap: true,
      onFocusChange: (focused) {
        if (focused) onFocused?.call();
      },
      selected: isSelected,
      child: Padding(
        // הריפוד האנכי נכנס לחישוב ב-narrowCategoryCardHeight.
        padding: size.dense
            ? const EdgeInsets.symmetric(
                horizontal: AppTokens.spaceSM,
                vertical: AppTokens.spaceXS,
              )
            : const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          // שומר על סדר אייקונים משמאל וטקסט מימין בתוך ממשק RTL.
          children: [
            Expanded(
              child: size.singleLine
                  ? _SingleLineTitle(category.title, details: [parentPath])
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        LibraryItemTitle(
                          text: category.title,
                          isFolder: true,
                        ),
                        if (parentPath != null && parentPath!.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          LibraryOverflowTooltipText(
                            text: parentPath!,
                            maxLines: 1,
                            textAlign: TextAlign.start,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: cs.secondary,
                            ),
                          ),
                        ],
                      ],
                    ),
            ),
            if (size.dense)
              const SizedBox(width: AppTokens.spaceSM)
            else
              const SizedBox(width: 18),
            if (infoText != null)
              ExcludeFocusTraversal(
                child: _libraryInfoButton(
                  context,
                  tooltip: infoText,
                  onPressed: () => showCategoryDetailsDialog(context, category),
                ),
              ),
            const SizedBox(width: 4),
            personalSource == null
                ? folderIcon
                : _PersonalSourceBadge(
                    source: personalSource,
                    tooltip: personalSource.isAttached
                        ? 'ממסד ספרים אישי'
                        : 'תיקייה אישית',
                    size: size.badgeExtent,
                    child: folderIcon,
                  ),
            ExcludeFocusTraversal(
              child: CategoryActionsMenuButton(category: category),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCompact(BuildContext context, String? infoText) {
    final path = parentPath;
    return AppCard(
      onTap: onCategoryClickCallback,
      focusNode: focusNode,
      requestFocusOnTap: true,
      onFocusChange: (focused) {
        if (focused) onFocused?.call();
      },
      selected: isSelected,
      tone: AppCardTone.inset,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppTokens.spaceSMD,
          vertical: _kCompactCategoryCardPaddingV,
        ),
        child: Row(
          children: [
            // השם ברוחב מלא והנתיב בשורה שנייה, כמו שורת המחבר בכרטיס ספר
            // (#6893): נתיב באותה שורה חתך את השם.
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  LibraryOverflowTooltipText(
                    text: category.title,
                    maxLines: _kCompactCategoryTitleMaxLines,
                    textAlign: TextAlign.start,
                    style: _compactTitleStyle(context),
                  ),
                  if (path != null && path.isNotEmpty)
                    LibraryOverflowTooltipText(
                      text: path,
                      maxLines: 1,
                      textAlign: TextAlign.start,
                      style: _compactPathStyle(context),
                    ),
                ],
              ),
            ),
            if (infoText != null)
              ExcludeFocusTraversal(
                child: _libraryInfoButton(
                  context,
                  tooltip: infoText,
                  onPressed: () => showCategoryDetailsDialog(context, category),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

TextStyle? _compactTitleStyle(BuildContext context) => LibraryItemTitle.styleOf(
  context,
  true,
)?.copyWith(fontWeight: FontWeight.w800);

TextStyle? _compactPathStyle(BuildContext context) {
  final theme = Theme.of(context);
  return theme.textTheme.bodySmall?.copyWith(
    color: theme.colorScheme.secondary,
  );
}

// ─────────────────────────────────────────────────────────────────────────────
//  BookGridItem
//  במצב RTL: טקסט מימין, אייקונים משמאל כדי לשמור ויזואלית תקינה.
// ─────────────────────────────────────────────────────────────────────────────

class BookGridItem extends StatelessWidget {
  /// האם הפוקוס כרגע על קישור מחבר או קטגוריה בתוך כרטיס רשת.
  static bool get hasFocusedLink {
    final primary = FocusManager.instance.primaryFocus;
    return primary != null &&
        primary.ancestors.any(
          (node) => node.context?.widget is _BookGridLinksFocus,
        );
  }

  final bool showTopics;
  final bool isSelected;

  /// הספר נבחר לפתיחה מרובה: וי במקום סמל הפורמט.
  final bool isChecked;
  final Book book;
  final VoidCallback onBookClickCallback;
  final VoidCallback? onBookDoubleTap;
  final VoidCallback? onBookDeleted;
  final FocusNode? focusNode;
  final VoidCallback? onFocused;

  /// קישורי המחבר ותיקיות הנתיב (issue #4231); ריק — טקסט בלבד.
  final List<(String, VoidCallback)> authorLinks;
  final List<(String, VoidCallback)> pathLinks;

  const BookGridItem({
    super.key,
    required this.book,
    required this.onBookClickCallback,
    this.onBookDoubleTap,
    this.showTopics = false,
    this.authorLinks = const [],
    this.pathLinks = const [],
    this.isSelected = false,
    this.isChecked = false,
    this.onBookDeleted,
    this.focusNode,
    this.onFocused,
  });

  @override
  Widget build(BuildContext context) {
    int? linkPointer;
    final size = LibraryGridSizeScope.of(context);
    final media = _BookGridMediaColumn(
      book: book,
      isChecked: isChecked,
      isSelected: isSelected,
    );
    final actions = _BookGridActionColumn(
      book: book,
      onBookDeleted: onBookDeleted,
    );
    final card = AppCard(
      onTap: onBookClickCallback,
      focusNode: focusNode,
      requestFocusOnTap: true,
      onFocusChange: (focused) {
        if (focused) onFocused?.call();
      },
      selected: isSelected,
      child: SizedBox.expand(
        child: Padding(
          padding: size.dense
              ? const EdgeInsets.symmetric(
                  horizontal: AppTokens.spaceSM,
                  vertical: AppTokens.spaceXS,
                )
              : const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: size.singleLine
                    ? _SingleLineTitle(
                        book.title,
                        details: [
                          book.author,
                          if (showTopics)
                            pathLinks.isNotEmpty
                                ? pathLinks.map((link) => link.$1).join(' › ')
                                : book.categoryPath ?? book.topics,
                        ],
                      )
                    : _BookGridTextColumn(
                        book: book,
                        showTopics: showTopics,
                        authorLinks: authorLinks,
                        pathLinks: pathLinks,
                        onLinkPointerDown: onBookDoubleTap == null
                            ? null
                            : (event) => linkPointer = event.pointer,
                      ),
              ),
              if (size.dense)
                const SizedBox(width: AppTokens.spaceSM)
              else
                const SizedBox(width: 18),
              if (size.singleLine) ...[
                media,
                const SizedBox(width: AppTokens.spaceXS),
                actions,
              ] else
                SizedBox(
                  width: max(size.badgeExtent, _kLibraryInfoButtonExtent),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [media, actions],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (onBookDoubleTap == null) return card;
    return RawGestureDetector(
      gestures: {
        _BookCardDoubleTapRecognizer:
            GestureRecognizerFactoryWithHandlers<_BookCardDoubleTapRecognizer>(
              _BookCardDoubleTapRecognizer.new,
              (recognizer) => recognizer
                ..onDoubleTap = onBookDoubleTap
                ..isLinkPointer = (pointer) {
                  final fromLink = pointer == linkPointer;
                  linkPointer = null;
                  return fromLink;
                },
            ),
      },
      child: card,
    );
  }
}

class _BookCardDoubleTapRecognizer extends DoubleTapGestureRecognizer {
  late bool Function(int pointer) isLinkPointer;

  // מזהה ההורה לא נכנס לזירה של הקישור, כדי לא לעכב או לבלוע את הלחיצה.
  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      !isLinkPointer(event.pointer) && super.isPointerAllowed(event);
}

class _BookGridMediaColumn extends StatelessWidget {
  final Book book;
  final bool isChecked;
  final bool isSelected;

  const _BookGridMediaColumn({
    required this.book,
    required this.isChecked,
    required this.isSelected,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final size = LibraryGridSizeScope.of(context);
    final iconBoxSize = size.badgeExtent;
    final iconSize = size.iconExtent;

    final iconContainer = Container(
      width: iconBoxSize,
      height: iconBoxSize,
      decoration: BoxDecoration(
        color: isChecked ? cs.primary : _iconBadgeColor(context, isSelected),
        borderRadius: AppTokens.borderRadiusAll,
      ),
      child: Center(
        child: isChecked
            ? Icon(
                FluentIcons.checkmark_24_regular,
                color: cs.onPrimary,
                size: iconSize,
              )
            : _buildBookIconChild(book, cs, iconSize),
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        !book.source.isOfficial
            ? _PersonalSourceBadge(
                source: book.source,
                tooltip: book.source.isAttached
                    ? 'ממסד ספרים אישי'
                    : 'ספר אישי',
                size: iconBoxSize,
                child: iconContainer,
              )
            : iconContainer,
      ],
    );
  }
}

/// תג "אישי" (או "ממסד") בפינת אייקון — משותף לכרטיס ספר ולכרטיס תיקייה.
class _PersonalSourceBadge extends StatelessWidget {
  final BookSource source;
  final String tooltip;
  final double size;
  final Widget child;

  const _PersonalSourceBadge({
    required this.source,
    required this.tooltip,
    required this.size,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // צומת משלו: בכרטיס יש עוד Tooltip, ושני עוגנים בצומת אחד שוברים את הנגישות.
    return Semantics(
      container: true,
      child: Tooltip(
        message: tooltip,
        waitDuration: const Duration(milliseconds: 400),
        child: SizedBox(
          width: size,
          height: size,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              child,
              Positioned(
                right: -2,
                bottom: -2,
                child: Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    color: cs.primary,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: AppSurfaces.card(context),
                      width: 1.5,
                    ),
                  ),
                  child: Icon(
                    source.isAttached
                        ? FluentIcons.database_24_regular
                        : FluentIcons.person_24_regular,
                    size: 8,
                    color: cs.onPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BookGridTextColumn extends StatelessWidget {
  final Book book;
  final bool showTopics;
  final List<(String, VoidCallback)> authorLinks;
  final List<(String, VoidCallback)> pathLinks;
  final PointerDownEventListener? onLinkPointerDown;

  const _BookGridTextColumn({
    required this.book,
    required this.showTopics,
    required this.authorLinks,
    required this.pathLinks,
    required this.onLinkPointerDown,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // כותרת ב-onSurface ולא ב-primary, שבולט מדי.
    final titleStyle = theme.textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.w700,
      color: theme.colorScheme.onSurface,
    );
    final authorStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSecondaryContainer,
    );
    final topicsStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.secondary,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final titleOverflow =
            titleStyle != null &&
            constraints.maxWidth.isFinite &&
            constraints.maxWidth > 0 &&
            textOverflows(
              context: context,
              text: book.title,
              style: titleStyle,
              maxLines: 2,
              maxWidth: constraints.maxWidth,
              textAlign: TextAlign.start,
              cache: _libraryOverflowCache,
            );

        final dense = LibraryGridSizeScope.of(context).dense;
        final authorMaxLines = titleOverflow || (dense && showTopics) ? 1 : 2;
        final hasAuthor = (book.author ?? '').isNotEmpty;
        // בתוצאות חיפוש מוצג נתיב הקטגוריות — הוא שמסביר למשתמש למה הספר
        // הותאם, ובספרים אישיים שם הספר יושב עליו ולא על הקובץ.
        final pathText = (book.categoryPath ?? '').trim().isNotEmpty
            ? book.categoryPath!.trim()
            : book.topics.trim();
        final hasTopics =
            showTopics && (pathLinks.isNotEmpty || pathText.isNotEmpty);
        final topicsMaxLines = !hasTopics
            ? 0
            : dense || constraints.maxHeight < 110
            ? 1
            : constraints.maxHeight < 140 || hasAuthor || titleOverflow
            ? 2
            : 3;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.max,
          children: [
            LibraryOverflowTooltipText(
              text: book.title,
              maxLines: 2,
              textAlign: TextAlign.start,
              style: titleStyle,
            ),
            if (hasAuthor) ...[
              const SizedBox(height: 3),
              if (authorLinks.isNotEmpty)
                _BookGridLinksFocus(
                  child: LibraryRowLinks(
                    links: authorLinks,
                    tooltip: context.settingsText('כל ספרי המחבר'),
                    style: authorStyle,
                    maxLines: authorMaxLines,
                    onPointerDown: onLinkPointerDown,
                    tooltipTriggerMode: TooltipTriggerMode.manual,
                    showFullTextOnOverflow: true,
                  ),
                )
              else
                LibraryOverflowTooltipText(
                  text: book.author!,
                  maxLines: authorMaxLines,
                  textAlign: TextAlign.start,
                  style: authorStyle,
                ),
            ],
            if (hasTopics) ...[
              const Spacer(),
              if (pathLinks.isNotEmpty)
                _BookGridLinksFocus(
                  child: LibraryRowLinks(
                    links: pathLinks,
                    tooltip: context.settingsText('עבור לקטגוריה'),
                    style: topicsStyle,
                    maxLines: topicsMaxLines,
                    onPointerDown: onLinkPointerDown,
                    tooltipTriggerMode: TooltipTriggerMode.manual,
                    showFullTextOnOverflow: true,
                    fullText: pathLinks.map((link) => link.$1).join(' › '),
                  ),
                )
              else
                LibraryOverflowTooltipText(
                  text: pathText,
                  maxLines: topicsMaxLines,
                  textAlign: TextAlign.start,
                  style: topicsStyle,
                ),
            ],
          ],
        );
      },
    );
  }
}

class _BookGridLinksFocus extends Focus {
  // הקישורים מוחרגים מהניווט ברשת, ו-F2 ממקד אותם במפורש.
  const _BookGridLinksFocus({required super.child})
    : super(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        descendantsAreTraversable: false,
        onKeyEvent: _handleKey,
      );

  static Iterable<FocusNode> linksOf(FocusNode card) => card.children
      .where((child) => child.context?.widget is _BookGridLinksFocus)
      .expand((region) => region.descendants)
      .where((node) => node.canRequestFocus);

  static KeyEventResult _handleKey(FocusNode region, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final card = region.parent;
    if (card == null) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      card.requestFocus();
      return KeyEventResult.handled;
    }

    final rtl = Directionality.of(region.context!) == TextDirection.rtl;
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.tab => keyboard.isShiftPressed ? -1 : 1,
      LogicalKeyboardKey.arrowLeft => rtl ? 1 : -1,
      LogicalKeyboardKey.arrowRight => rtl ? -1 : 1,
      LogicalKeyboardKey.arrowDown => 1,
      LogicalKeyboardKey.arrowUp => -1,
      _ => null,
    };
    if (step == null) return KeyEventResult.ignored;

    final links = linksOf(card).toList();
    final current = links.indexWhere((link) => link.hasPrimaryFocus);
    if (current < 0) return KeyEventResult.ignored;
    links[(current + step) % links.length].requestFocus();
    return KeyEventResult.handled;
  }
}

class _BookGridActionColumn extends StatelessWidget {
  final Book book;
  final VoidCallback? onBookDeleted;

  const _BookGridActionColumn({
    required this.book,
    required this.onBookDeleted,
  });

  @override
  Widget build(BuildContext context) {
    // ספר של תוסף מציג את מה שהתוסף שלח בלבד. "אודות הספר" ו"אפשרויות
    // נוספות" מחפשים ספר בספרייה לפי הכותרת, ושם נמצא ספר אחר באותו שם.
    final provider = PluginLibraryBooksRegistry.instance.providerOf(book);
    // כפתורי הפעולה המשניים מוחרגים ממסלול ה-Tab בכרטיס.
    return ExcludeFocusTraversal(
      child: Flex(
        direction: LibraryGridSizeScope.of(context).singleLine
            ? Axis.horizontal
            : Axis.vertical,
        mainAxisSize: MainAxisSize.min,
        children: [
          _libraryInfoButton(
            context,
            tooltip: _bookInfoTooltipText(book),
            onPressed: () => showBookDetailsDialog(
              context,
              book,
              information: provider == null
                  ? null
                  : BookInformation.pluginProvided(
                      book as ExternalLibraryBook,
                      providerName: provider.title,
                    ),
            ),
          ),
          if (provider == null)
            BookActionsMenuButton(book: book, onBookDeleted: onBookDeleted),
        ],
      ),
    );
  }
}

/// תפריט "אפשרויות נוספות" של ספר (גרסאות / מחיקה מהספרייה) — משותף לכרטיס
/// הרשת ולשורת העץ. מוצג רק כשיש בפועל פעולה זמינה, אחרת נעלם.
class BookActionsMenuButton extends StatefulWidget {
  final Book book;
  final VoidCallback? onBookDeleted;

  const BookActionsMenuButton({
    super.key,
    required this.book,
    required this.onBookDeleted,
  });

  @override
  State<BookActionsMenuButton> createState() => _BookActionsMenuButtonState();
}

class _BookActionsMenuButtonState extends State<BookActionsMenuButton> {
  List<bool>? _loadedActions;
  late Future<List<bool>> _actions = _loadActions();

  Future<List<bool>> _loadActions([List<bool>? previous]) {
    _loadedActions = null;
    late final Future<List<bool>> future;
    future =
        Future.wait([
          previous?[0] == true
              ? Future.value(true)
              : _canDeleteBookFromLibrary(widget.book),
          previous?[1] == true
              ? Future.value(true)
              : hasBookVersionsToOpen(widget.book),
        ]).then((actions) {
          if (identical(_actions, future)) _loadedActions = actions;
          return actions;
        });
    return future;
  }

  @override
  void didUpdateWidget(BookActionsMenuButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.book, widget.book)) {
      _actions = _loadActions();
    } else if (_loadedActions?.contains(false) == true) {
      // false עשוי לנבוע מכשל מסד זמני; הצלחות נשמרות גם בניסיון חוזר.
      _actions = _loadActions(_loadedActions);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final book = widget.book;
    final onBookDeleted = widget.onBookDeleted;
    return FutureBuilder<List<bool>>(
      key: ObjectKey(book),
      future: _actions,
      builder: (context, snapshot) {
        final canDelete = snapshot.data?[0] ?? false;
        final showVersions = snapshot.data?[1] ?? false;
        if (!canDelete && !showVersions) {
          return const SizedBox.shrink();
        }

        return SizedBox(
          width: 28,
          height: 28,
          child: AppPopupMenuButton<String>(
            icon: Icon(
              FluentIcons.more_vertical_24_regular,
              size: 15,
              color: theme.colorScheme.secondary,
            ),
            tooltip: 'אפשרויות נוספות',
            position: PopupMenuPosition.under,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            onSelected: (value) {
              if (value == 'delete') {
                _showDeleteBookDialog(context, book, onBookDeleted);
              } else if (value == 'versions') {
                showBookVersionsDialog(context, book);
              }
            },
            entries: [
              if (showVersions)
                const AppMenuEntry<String>(
                  value: 'versions',
                  label: 'גרסאות',
                  icon: OtzariaIcons.books_stacked_high_24_regular,
                ),
              if (canDelete)
                const AppMenuEntry<String>(
                  value: 'delete',
                  label: 'מחק מהספרייה',
                  icon: FluentIcons.delete_24_regular,
                  isDestructive: true,
                ),
            ],
          ),
        );
      },
    );
  }
}

/// תפריט "אפשרויות נוספות" של תיקייה אישית — מחיקה מהספרייה, כמו לספר אישי.
/// מוצג רק לתיקייה שהמשתמש הוסיף (ילד ישיר של "ספרים אישיים"), אחרת נעלם.
class CategoryActionsMenuButton extends StatelessWidget {
  final Category category;

  const CategoryActionsMenuButton({super.key, required this.category});

  @override
  Widget build(BuildContext context) {
    final parent = category.parent;
    if (parent == null ||
        parent.title != _kPersonalRootTitle ||
        parent.parent is! Library ||
        category.personalSource?.isUser != true) {
      return const SizedBox.shrink();
    }
    return BlocSelector<
      CustomFoldersBloc,
      CustomFoldersState,
      ({CustomFolder? folder, bool isSyncing})
    >(
      selector: (state) => (
        folder: _customFolderOf(category, state.folders),
        isSyncing: state.isSyncing,
      ),
      builder: (context, selection) {
        final folder = selection.folder;
        if (folder == null) return const SizedBox.shrink();
        final theme = Theme.of(context);
        return SizedBox(
          width: 28,
          height: 28,
          child: ValueListenableBuilder<int>(
            valueListenable: DatabaseLibraryProvider.operationQueue.busyCount,
            builder: (context, busyCount, _) => AppPopupMenuButton<String>(
              enabled: !selection.isSyncing && busyCount == 0,
              icon: Icon(
                FluentIcons.more_vertical_24_regular,
                size: 15,
                color: theme.colorScheme.secondary,
              ),
              tooltip: 'אפשרויות נוספות',
              position: PopupMenuPosition.under,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              onSelected: (value) {
                if (value == 'delete') {
                  _showDeleteFolderDialog(context, category.title, folder);
                }
              },
              entries: const [
                AppMenuEntry<String>(
                  value: 'delete',
                  label: 'מחק מהספרייה',
                  icon: FluentIcons.delete_24_regular,
                  isDestructive: true,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

const _kPersonalRootTitle = 'ספרים אישיים';

/// התיקייה שהוגדרה בהגדרות עבור [category], לפי שמה. כמה תיקיות באותו שם
/// מוצגות כקטגוריה אחת, ואז אין תיקייה אחת שאפשר למחוק.
CustomFolder? _customFolderOf(Category category, List<CustomFolder> folders) {
  final matches = folders.where((f) => f.name == category.title);
  return matches.length == 1 ? matches.single : null;
}

Future<void> _showDeleteFolderDialog(
  BuildContext context,
  String title,
  CustomFolder folder,
) async {
  final bloc = context.read<CustomFoldersBloc>();
  if (bloc.state.isSyncing || DatabaseLibraryProvider.operationQueue.isBusy) {
    UiSnack.show(LibraryMessages.folderRemovalBusy);
    return;
  }
  final confirmed = await showWarningDialog(
    context: context,
    title: 'למחוק את התיקייה?',
    content:
        'התיקייה "$title" וספריה יוסרו מהספרייה.\n'
        'הקבצים המקוריים בדיסק לא יימחקו.',
    cancelText: 'ביטול',
    confirmText: 'מחק',
  );
  if (confirmed != true || !context.mounted || bloc.isClosed) return;
  if (bloc.state.isSyncing || DatabaseLibraryProvider.operationQueue.isBusy) {
    UiSnack.show(LibraryMessages.folderRemovalBusy);
    return;
  }

  final done = Completer<String?>();
  bloc.add(RemoveCustomFolder(folder, deleteFromDb: true, completer: done));
  final error = await done.future;
  if (error != null) {
    UiSnack.showError(error);
  } else {
    UiSnack.show(LibraryMessages.folderDeletedFromLibrary(title));
  }
}

/// ריווח אחיד בין כרטיסי הרשת — משותף לתצוגת הספרייה ולתוצאות החיפוש.
const double kLibraryGridSpacing = 14;

/// גובה מינימלי לכרטיס ספר בתצוגה צרה — מספיק לכותרת (עד 2 שורות), למחבר
/// ולטור האייקונים בלי גלישה.
const double kNarrowGridCardMinHeight = 112;

/// רצפת הגובה של כרטיס תיקייה בתצוגה צרה. כרטיס התיקייה הוא שורת ניווט,
/// ובגובה של כרטיס ספר (112) נראו בטלפון רק שלוש תיקיות (q12 Q8, ss4).
const double kNarrowCategoryCardHeight = 64;

/// הריפוד האנכי של [CategoryGridItem] (שם הוא ליטרל ב-EdgeInsets).
const double _kCategoryCardPaddingV = 10;

/// גובה כרטיס תיקייה בתצוגה צרה: שם התיקייה בשתי שורות ([LibraryItemTitle])
/// והריפוד, ולא פחות מ־[kNarrowCategoryCardHeight] כפול מידת הטקסט. גובה
/// השורה נמדד בגופן בפועל, כי גופן הממשק הוא גופן המערכת (DD-01).
double narrowCategoryCardHeight(BuildContext context) {
  final textScaler = MediaQuery.textScalerOf(context);
  final painter = TextPainter(
    text: TextSpan(text: 'א', style: LibraryItemTitle.styleOf(context, true)),
    textDirection: TextDirection.rtl,
    textScaler: textScaler,
    maxLines: 1,
  )..layout();
  final twoLines = 2 * painter.height;
  painter.dispose();
  return max(
    textScaler.scale(kNarrowCategoryCardHeight),
    (twoLines + 2 * _kCategoryCardPaddingV).ceilToDouble(),
  );
}

/// הריפוד האנכי של משבצת מדף מצומצמת ([CategoryGridItem.compact]).
const double _kCompactCategoryCardPaddingV = AppTokens.spaceXS;

const double _kCompactCategoryCardHeightRatio = 1 / 3;

/// שם מדף שאינו נכנס בשורה אחת גולש לשורה שנייה ולא נחתך (#6893).
const int _kCompactCategoryTitleMaxLines = 2;

double _lineHeight(BuildContext context, TextStyle? style) {
  final painter = TextPainter(
    text: TextSpan(text: 'א', style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final height = painter.height;
  painter.dispose();
  return height;
}

double _resizedCardHeight(
  BuildContext context,
  LibraryGridSize size,
  double cellWidth,
) {
  final theme = Theme.of(context).textTheme;
  if (size.singleLine) {
    final line = _lineHeight(context, theme.titleSmall);
    return max(_kLibraryInfoButtonExtent, line) + 2 * AppTokens.spaceSM;
  }

  // מקום לכותרת, למחבר ולנתיב גם בהגדלת טקסט, ולשני כפתורים מתחת לסמל.
  final title = _lineHeight(context, LibraryItemTitle.styleOf(context, true));
  final body = _lineHeight(context, theme.bodySmall);
  final text = 2 * title + (size.dense ? 2 : 4) * body + AppTokens.spaceXS;
  final controls = size.badgeExtent + 2 * _kLibraryInfoButtonExtent;
  final padding = size.dense ? AppTokens.spaceXS : _kCategoryCardPaddingV;
  final minimum = max(text, controls) + 2 * padding;
  final target = size.dense
      ? kNarrowGridCardMinHeight - AppTokens.spaceMD
      : max(kNarrowGridCardMinHeight + AppTokens.spaceXL, cellWidth / 1.9);
  return max(minimum, target).ceilToDouble();
}

/// רצפת הגובה של משבצות המדף המצומצמות ([titles]) ברוחב תא [cellWidth]:
/// שורות השם (שתיים אם שם כלשהו אינו נכנס בשורה אחת), שורת הנתיב וריפוד.
double _compactCategoryCardHeight(
  BuildContext context,
  List<String> titles,
  double cellWidth,
) {
  final textScaler = MediaQuery.textScalerOf(context);
  final titleStyle = _compactTitleStyle(context);
  // רוחב הטקסט בתא, בלי הריפוד וכפתור המידע (גם כשאין כפתור, ליתר ביטחון).
  final textWidth = max(
    0.0,
    cellWidth - 2 * AppTokens.spaceSMD - _kLibraryInfoButtonExtent - 4,
  );
  var titleLines = 1;
  for (final title in titles) {
    final painter = TextPainter(
      text: TextSpan(text: title, style: titleStyle),
      textDirection: TextDirection.rtl,
      textScaler: textScaler,
      maxLines: 1,
    )..layout(maxWidth: textWidth);
    final exceeds = painter.didExceedMaxLines;
    painter.dispose();
    if (exceeds) {
      titleLines = _kCompactCategoryTitleMaxLines;
      break;
    }
  }

  final lines =
      titleLines * _lineHeight(context, titleStyle) +
      _lineHeight(context, _compactPathStyle(context));
  return (max(lines, _kLibraryInfoButtonExtent) +
          2 * _kCompactCategoryCardPaddingV)
      .ceilToDouble();
}

/// השוליים של רשת הספרייה — משמשים גם בחישוב רוחב התא בפועל.
const double _kGridPadding = 30;

/// ספי הרוחב של יחס הגובה-רוחב של כרטיסי הרשת.
const double _kGridWideMinWidth = 1400;
const double _kGridMediumMinWidth = 1100;
const double _kGridNarrowBelow = 800;

/// השוליים העליונים מעט קטנים יותר, כדי שהשורה הראשונה לא תיראה נמוכה מדי
/// מתחת לסרגל.
const double _kGridTopPadding = 24;

class _FocusedGridItemKeepAlive extends StatefulWidget {
  final Widget child;

  const _FocusedGridItemKeepAlive({required this.child});

  @override
  State<_FocusedGridItemKeepAlive> createState() =>
      _FocusedGridItemKeepAliveState();
}

class _FocusedGridItemKeepAliveState extends State<_FocusedGridItemKeepAlive>
    with AutomaticKeepAliveClientMixin {
  bool _hasFocus = false;

  @override
  bool get wantKeepAlive => _hasFocus;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (hasFocus) {
        if (_hasFocus == hasFocus) return;
        _hasFocus = hasFocus;
        updateKeepAlive();
      },
      child: widget.child,
    );
  }
}

/// ניווט חיצים בין כרטיסי הרשת בלבד — הפוקוס עובר ברצף בין הכרטיסים
/// ולא בורח לכפתורי הסרגל/הצד (המסלול הכיווני של Flutter אינו תחום לרשת).
///
/// חיצי צד נעים ברצף על פני כל הפריטים (גם בין שורות); מעלה/מטה נעים לשורה
/// החזותית הסמוכה, לכרטיס שמרכזו הקרוב ביותר (ברשת אחידה: באותו טור).
/// [onExitTop] נקרא בחץ-מעלה מהשורה הראשונה (חזרה לשדה החיפוש).
class LibraryGridKeyNavigator extends StatelessWidget {
  final int crossAxisCount;
  final VoidCallback? onExitTop;
  final bool Function(FocusNode)? revealFocusedItem;
  final Widget child;

  const LibraryGridKeyNavigator({
    super.key,
    required this.crossAxisCount,
    this.onExitTop,
    this.revealFocusedItem,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (node, event) => _handleKey(context, node, event),
      child: child,
    );
  }

  KeyEventResult _handleKey(
    BuildContext context,
    FocusNode node,
    KeyEvent event, {
    bool afterReveal = false,
  }) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final int? delta = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => isRtl ? 1 : -1,
      LogicalKeyboardKey.arrowRight => isRtl ? -1 : 1,
      LogicalKeyboardKey.arrowDown => crossAxisCount,
      LogicalKeyboardKey.arrowUp => -crossAxisCount,
      _ => null,
    };
    final primary = FocusManager.instance.primaryFocus;
    final enterLinks = const SingleActivator(
      LogicalKeyboardKey.f2,
      includeRepeats: false,
    ).accepts(event, HardwareKeyboard.instance);
    final firstLink = enterLinks && primary != null
        ? _BookGridLinksFocus.linksOf(primary).firstOrNull
        : null;
    if (primary != null &&
        !primary.rect.isFinite &&
        !afterReveal &&
        revealFocusedItem != null) {
      final isTab = event.logicalKey == LogicalKeyboardKey.tab;
      final isShiftPressed = HardwareKeyboard.instance.isShiftPressed;
      if (delta != null || isTab || firstLink != null) {
        if (revealFocusedItem!(primary)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!context.mounted || node.context == null) return;
            final current = FocusManager.instance.primaryFocus;
            if (current == null ||
                !node.traversalDescendants.contains(current)) {
              return;
            }
            if (isTab) {
              if (isShiftPressed) {
                current.previousFocus();
              } else {
                current.nextFocus();
              }
            } else {
              _handleKey(context, node, event, afterReveal: true);
            }
            FocusManager.instance.applyFocusChangesIfNeeded();
          });
          return KeyEventResult.handled;
        }
      }
    }
    if (firstLink != null) {
      focusCard(firstLink);
      return KeyEventResult.handled;
    }
    if (delta == null) return KeyEventResult.ignored;

    // ברשת עצלה כרטיס שנבנה בגלילה מעלה נרשם בסוף עץ הפוקוס; הסדר נקבע לפי המיקום.
    // rect עולה בעץ הרינדור עד השורש, ולכן נמדד פעם אחת לכרטיס ולא בכל השוואה.
    final cards = [
      for (final card in node.traversalDescendants)
        (node: card, rect: card.rect),
    ];
    cards.sort((a, b) {
      final byRow = a.rect.top.compareTo(b.rect.top);
      if (byRow != 0) return byRow;
      final byX = a.rect.left.compareTo(b.rect.left);
      return isRtl ? -byX : byX;
    });
    final index = primary == null
        ? -1
        : cards.indexWhere((card) => card.node == primary);
    if (index < 0) return KeyEventResult.ignored;

    final int target;
    if (delta.abs() == 1) {
      target = (index + delta).clamp(0, cards.length - 1);
    } else {
      final found = _verticalTarget(cards, index, down: delta > 0);
      if (found == null) {
        if (delta < 0) onExitTop?.call();
        return KeyEventResult.handled;
      }
      target = found;
    }
    if (target == index) return KeyEventResult.handled;
    focusCard(cards[target].node);
    return KeyEventResult.handled;
  }

  /// הכרטיס שבשורה החזותית הבאה (או הקודמת) שמרכזו האופקי הקרוב ביותר
  /// למרכז הכרטיס הנוכחי, לפי המיקום בפועל. ברשת אחידה זה הכרטיס שבאותו
  /// טור; ברשת הפסים ([LibraryBandedGridDelegate]) שורת התיקיות האחרונה
  /// יכולה להיות חלקית והספרים מתחילים בשורה חדשה, ולכן "אותו אינדקס ועוד
  /// מספר העמודות" היה מדלג על שורה או נוחת בטור אחר.
  ///
  /// בשורה האחרונה ברשת, אם אין בה כרטיס מתחת לכרטיס הנוכחי, הפוקוס נשאר
  /// במקומו, כמו קודם בשורה האחרונה החלקית של רשת אחידה.
  /// מחזיר null כשאין שורה בכיוון הזה. [cards] ממוינים לפי שורה ואז לפי
  /// סדר הקריאה.
  static int? _verticalTarget(
    List<({FocusNode node, Rect rect})> cards,
    int index, {
    required bool down,
  }) {
    const rowTolerance = 1.0;
    final current = cards[index].rect;
    // השורה הבאה: הכרטיסים שה-top שלהם הקרוב ביותר מעבר לשורה הנוכחית.
    double? rowTop;
    for (final card in cards) {
      final top = card.rect.top;
      final beyond = down
          ? top > current.top + rowTolerance
          : top < current.top - rowTolerance;
      if (!beyond) continue;
      if (rowTop == null || (down ? top < rowTop : top > rowTop)) {
        rowTop = top;
      }
    }
    if (rowTop == null) return null;

    final centerX = current.center.dx;
    int? best;
    var bestDistance = double.infinity;
    var hasCardBelow = false;
    var isLastRow = true;
    for (var i = 0; i < cards.length; i++) {
      final rect = cards[i].rect;
      if ((rect.top - rowTop).abs() > rowTolerance) {
        if (down && rect.top > rowTop + rowTolerance) isLastRow = false;
        continue;
      }
      if (rect.left <= centerX && centerX <= rect.right) hasCardBelow = true;
      final distance = (rect.center.dx - centerX).abs();
      // שוויון: הראשון בסדר הקריאה (cards כבר ממוינים כך).
      if (distance < bestDistance) {
        bestDistance = distance;
        best = i;
      }
    }
    if (down && isLastRow && !hasCardBelow) return index;
    return best;
  }

  /// ממקד כרטיס וגולל אותו לתצוגה (requestFocus לבדו אינו גולל).
  static void focusCard(FocusNode target) {
    target.requestFocus();
    final targetContext = target.context;
    if (targetContext == null) return;
    Scrollable.ensureVisible(
      targetContext,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
    Scrollable.ensureVisible(
      targetContext,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    );
  }
}

class MyGridView extends StatelessWidget {
  final List<Widget> _items;
  final int? _itemCount;
  final IndexedWidgetBuilder? _itemBuilder;
  final VoidCallback? onExitTop;
  final double minItemHeight;

  /// כמה מהפריטים הראשונים הם כרטיסי תיקייה. בתצוגה צרה הם
  /// בשורות נמוכות משלהם ([kNarrowCategoryCardHeight]), והספרים שאחריהם
  /// מתחילים בשורה חדשה בגובה הרגיל.
  final int leadingCategoryCount;

  /// שמות [leadingCategoryCount] הפריטים הראשונים כשהם משבצות מדף מצומצמות
  /// בכל רוחב; גובה הפס נקבע לפיהם. ריק — אין משבצות מצומצמות.
  final List<String> compactLeadingTitles;

  /// גולל בעצמו ובונה רק את הכרטיסים שבתצוגה; אחרת נבנים כולם בתוך גלילה חיצונית.
  final bool scrollable;
  final ScrollController? controller;

  const MyGridView({
    super.key,
    required this._items,
    this.onExitTop,
    this.minItemHeight = 0,
    this.leadingCategoryCount = 0,
    this.compactLeadingTitles = const [],
    this.scrollable = false,
    this.controller,
  }) : _itemCount = null,
       _itemBuilder = null;

  const MyGridView.builder({
    super.key,
    required int itemCount,
    required this._itemBuilder,
    this.onExitTop,
    this.minItemHeight = 0,
    this.leadingCategoryCount = 0,
    this.compactLeadingTitles = const [],
    this.scrollable = false,
    this.controller,
  }) : assert(itemCount >= 0),
       assert(_itemBuilder != null),
       _items = const [],
       _itemCount = itemCount;

  @override
  Widget build(BuildContext context) {
    final itemCount = _itemCount ?? _items.length;
    final hasCompactLeading =
        compactLeadingTitles.isNotEmpty &&
        leadingCategoryCount > 0 &&
        itemCount > 0;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final textScale = MediaQuery.textScalerOf(context).scale(1.0);
        final width = constraints.maxWidth;
        final baseRatio = width >= _kGridWideMinWidth
            ? 2.1
            : width >= _kGridMediumMinWidth
            ? 1.95
            : width >= _kGridNarrowBelow
            ? 1.8
            : 1.65;
        final textAdjustment = textScale <= 1.0
            ? 1.0
            : (1.0 / (1.0 + ((textScale - 1.0) * 0.65)));
        final size = LibraryGridSizeScope.of(context);
        final crossAxisCount = size.columns(width);
        final spacing = size.dense ? AppTokens.spaceSM : kLibraryGridSpacing;
        final padding = size.dense ? AppTokens.spaceMD : _kGridPadding;

        // בתצוגה צרה (<800) הכרטיסים גבוהים במיוחד: מקטינים את גובהם בחצי,
        // עם רצפת גובה שמותירה מקום לשם הספר, למחבר ולטור האייקונים.
        final gridWidth = width - 2 * padding;
        final cellWidth =
            (gridWidth - spacing * (crossAxisCount - 1)) /
            crossAxisCount;
        final double childAspectRatio;
        if (width < _kGridNarrowBelow) {
          final halfHeight = cellWidth / (2 * baseRatio * textAdjustment);
          final minHeight = kNarrowGridCardMinHeight * textScale;
          childAspectRatio = cellWidth / max(minHeight, halfHeight);
        } else {
          childAspectRatio = (baseRatio * textAdjustment).clamp(1.45, 2.15);
        }

        final resized = size != LibraryGridSize.large;
        final childHeight = resized
            ? _resizedCardHeight(context, size, cellWidth)
            : max(minItemHeight, cellWidth / childAspectRatio);
        final compactLeadingHeight = hasCompactLeading && !size.singleLine
            ? _compactCategoryCardHeight(
                context,
                compactLeadingTitles,
                cellWidth,
              )
            : null;

        // בתצוגה צרה כרטיסי התיקייה נמוכים מכרטיסי הספר (ss4).
        final categoryCount =
            (hasCompactLeading ||
                width < _kGridNarrowBelow && minItemHeight <= 0)
            ? min(leadingCategoryCount, itemCount)
            : 0;
        final SliverGridDelegate gridDelegate = categoryCount > 0
            ? LibraryBandedGridDelegate(
                crossAxisCount: crossAxisCount,
                bandCount: categoryCount,
                bandExtent: compactLeadingHeight != null
                    ? max(
                        compactLeadingHeight,
                        childHeight * _kCompactCategoryCardHeightRatio,
                      )
                    : size.singleLine
                    ? childHeight
                    : narrowCategoryCardHeight(context),
                restExtent: childHeight,
                spacing: spacing,
              )
            : SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: crossAxisCount,
                childAspectRatio: childAspectRatio,
                mainAxisExtent: resized || minItemHeight > 0 ? childHeight : null,
                crossAxisSpacing: spacing,
                mainAxisSpacing: spacing,
              );
        double rowOffsetOf(int index) =>
            gridDelegate is LibraryBandedGridDelegate
            ? gridDelegate.scrollOffsetOf(index)
            : (index ~/ crossAxisCount) * (childHeight + spacing);

        return LibraryGridKeyNavigator(
          crossAxisCount: crossAxisCount,
          onExitTop: onExitTop,
          revealFocusedItem: scrollable
              ? (focusNode) {
                  final focusContext = focusNode.context;
                  final index = focusContext
                      ?.findAncestorWidgetOfExactType<IndexedSemantics>()
                      ?.index;
                  final scrollableState = focusContext == null
                      ? null
                      : Scrollable.maybeOf(focusContext);
                  if (index == null || scrollableState == null) return false;
                  final rowOffset = _kGridTopPadding + rowOffsetOf(index);
                  // כרטיס ממוקד שנשמר מחוץ ל-sliver חסר bounds עד לפריסת השורה.
                  scrollableState.position.jumpTo(
                    rowOffset.clamp(
                      0.0,
                      scrollableState.position.maxScrollExtent,
                    ),
                  );
                  return true;
                }
              : null,
          child: FocusTraversalGroup(
            policy: ReadingOrderTraversalPolicy(),
            child: GridView.builder(
              controller: controller,
              padding: EdgeInsets.fromLTRB(
                padding,
                _kGridTopPadding,
                padding,
                padding,
              ),
              gridDelegate: gridDelegate,
              itemCount: itemCount,
              itemBuilder: (context, index) {
                final item =
                    _itemBuilder?.call(context, index) ?? _items[index];
                return scrollable
                    ? _FocusedGridItemKeepAlive(child: item)
                    : item;
              },
              shrinkWrap: !scrollable,
              physics: scrollable ? null : const NeverScrollableScrollPhysics(),
            ),
          ),
        );
      },
    );
  }
}

/// רשת בשני פסים: [bandCount] הפריטים הראשונים (כרטיסי התיקייה) בשורות בגובה
/// [bandExtent], ושאר הפריטים (הספרים) בשורות בגובה [restExtent], מהשורה
/// שאחרי התיקייה האחרונה. אותו מספר עמודות ואותו ריווח בשני הפסים.
/// כשמספר התיקיות אינו כפולה של [crossAxisCount] השורה האחרונה שלהן חלקית,
/// ולכן מעלה/מטה ב-[LibraryGridKeyNavigator] נעים לפי מיקום הכרטיסים בפועל
/// ולא לפי אינדקס ועוד מספר העמודות.
@visibleForTesting
class LibraryBandedGridDelegate extends SliverGridDelegate {
  const LibraryBandedGridDelegate({
    required this.crossAxisCount,
    required this.bandCount,
    required this.bandExtent,
    required this.restExtent,
    required this.spacing,
  }) : assert(crossAxisCount > 0 && bandCount >= 0);

  final int crossAxisCount;
  final int bandCount;
  final double bandExtent;
  final double restExtent;
  final double spacing;

  int get _bandRows =>
      bandCount == 0 ? 0 : (bandCount - 1) ~/ crossAxisCount + 1;

  /// היכן מתחילה שורת הספרים הראשונה.
  double get restStart => _bandRows * (bandExtent + spacing);

  /// מיקום הפריט [index] בציר הגלילה.
  double scrollOffsetOf(int index) => index < bandCount
      ? (index ~/ crossAxisCount) * (bandExtent + spacing)
      : restStart +
            ((index - bandCount) ~/ crossAxisCount) * (restExtent + spacing);

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    final usable = constraints.crossAxisExtent - spacing * (crossAxisCount - 1);
    final childCrossExtent = max(0.0, usable / crossAxisCount);
    return _LibraryBandedGridLayout(
      delegate: this,
      childCrossExtent: childCrossExtent,
      crossStride: childCrossExtent + spacing,
      reverseCrossAxis: axisDirectionIsReversed(constraints.crossAxisDirection),
    );
  }

  @override
  bool shouldRelayout(LibraryBandedGridDelegate oldDelegate) =>
      oldDelegate.crossAxisCount != crossAxisCount ||
      oldDelegate.bandCount != bandCount ||
      oldDelegate.bandExtent != bandExtent ||
      oldDelegate.restExtent != restExtent ||
      oldDelegate.spacing != spacing;
}

class _LibraryBandedGridLayout extends SliverGridLayout {
  const _LibraryBandedGridLayout({
    required this.delegate,
    required this.childCrossExtent,
    required this.crossStride,
    required this.reverseCrossAxis,
  });

  final LibraryBandedGridDelegate delegate;
  final double childCrossExtent;
  final double crossStride;
  final bool reverseCrossAxis;

  int get _cols => delegate.crossAxisCount;
  double get _bandStride => delegate.bandExtent + delegate.spacing;
  double get _restStride => delegate.restExtent + delegate.spacing;

  @override
  int getMinChildIndexForScrollOffset(double scrollOffset) {
    final restStart = delegate.restStart;
    if (scrollOffset < restStart) {
      return _bandStride > 0 ? _cols * (scrollOffset ~/ _bandStride) : 0;
    }
    return delegate.bandCount +
        (_restStride > 0
            ? _cols * ((scrollOffset - restStart) ~/ _restStride)
            : 0);
  }

  @override
  int getMaxChildIndexForScrollOffset(double scrollOffset) {
    final restStart = delegate.restStart;
    if (scrollOffset <= restStart) {
      final rows = _bandStride > 0 ? (scrollOffset / _bandStride).ceil() : 0;
      return max(0, min(_cols * rows, delegate.bandCount) - 1);
    }
    final rows = _restStride > 0
        ? ((scrollOffset - restStart) / _restStride).ceil()
        : 0;
    return max(0, delegate.bandCount + _cols * rows - 1);
  }

  @override
  SliverGridGeometry getGeometryForChildIndex(int index) {
    final inBand = index < delegate.bandCount;
    final column = (inBand ? index : index - delegate.bandCount) % _cols;
    final crossStart = column * crossStride;
    return SliverGridGeometry(
      scrollOffset: delegate.scrollOffsetOf(index),
      crossAxisOffset: reverseCrossAxis
          ? _cols * crossStride - crossStart - crossStride
          : crossStart,
      mainAxisExtent: inBand ? delegate.bandExtent : delegate.restExtent,
      crossAxisExtent: childCrossExtent,
    );
  }

  @override
  double computeMaxScrollOffset(int childCount) {
    if (childCount <= 0) return 0;
    final last = childCount - 1;
    final extent = last < delegate.bandCount
        ? delegate.bandExtent
        : delegate.restExtent;
    return delegate.scrollOffsetOf(last) + extent;
  }
}

/// בודק האם ניתן למחוק את [book] דרך הספרייה.
///
/// מותר רק לספרי משתמש מסוג "עותק עצמאי" (התוכן שמור בתוכנה). ספר
/// "קריאה מהקבצים" (file-backed) נמחק רק ע"י מחיקת הקובץ מהדיסק, והספרייה
/// הרשמית אינה ניתנת למחיקה ע"י המשתמש.
Future<bool> _canDeleteBookFromLibrary(Book book) {
  return FileSystemData.instance.canDeleteUserBookFromLibrary(
    title: book.title,
    categoryId: book.categoryId,
    fileType: book.fileType ?? 'txt',
    source: book.source,
  );
}

Future<void> _showDeleteBookDialog(
  BuildContext context,
  Book book,
  VoidCallback? onBookDeleted,
) async {
  final confirmed = await showWarningDialog(
    context: context,
    title: 'למחוק את הספר?',
    content: 'הספר "${book.title}" יימחק מהספרייה.',
    subtitle: 'לא ניתן לשחזר ספר שנמחק.',
    cancelText: 'ביטול',
    confirmText: 'מחק',
  );

  if (confirmed != true) {
    return;
  }

  await _deleteBook(book);
  onBookDeleted?.call();
}

Future<void> _deleteBook(Book book) async {
  try {
    final success = await BookLocator.deleteBook(
      book.title,
      category: book.category,
      categoryId: book.categoryId,
      bookId: book.id,
      source: book.source,
    );

    if (!success) {
      throw Exception('המחיקה נכשלה');
    }

    UiSnack.show(LibraryMessages.bookDeletedFromLibrary(book.title));
  } catch (e) {
    UiSnack.showError(LibraryMessages.bookDeleteError(e));
  }
}

/// קישורי מחבר וקטגוריה בשורת ספר או בכרטיס רשת.
class LibraryRowLinks extends StatelessWidget {
  const LibraryRowLinks({
    super.key,
    required this.links,
    required this.tooltip,
    required this.style,
    this.maxLines = 1,
    this.onPointerDown,
    this.tooltipTriggerMode,
    this.showFullTextOnOverflow = false,
    this.fullText,
  });

  final List<(String, VoidCallback)> links;
  final String tooltip;
  final TextStyle? style;

  /// מספר השורות הזמין לכל הקישורים יחד.
  final int maxLines;
  final PointerDownEventListener? onPointerDown;
  final TooltipTriggerMode? tooltipTriggerMode;
  final bool showFullTextOnOverflow;

  /// הטקסט המלא של השורה (למשל כל נתיב הקטגוריות), שמוצג בריחוף על קישור
  /// שנחתך במקום הקישור בלבד.
  final String? fullText;

  @override
  Widget build(BuildContext context) {
    if (links.isEmpty) return const SizedBox.shrink();
    final effectiveStyle = DefaultTextStyle.of(context).style.merge(style);
    final painter = links.length > 1
        ? TextPainter(
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: 1,
          )
        : null;

    double measure(String text) {
      if (painter == null) return 0;
      painter
        ..text = TextSpan(text: text, style: effectiveStyle)
        ..layout();
      return painter.width;
    }

    final widths = [for (final (text, _) in links) measure(text)];
    // הרוחב שהטקסט שנקטע צריך לפחות: האות הראשונה ושלוש הנקודות.
    final minWidths = links.length > 1
        ? [
            for (var i = 0; i < links.length; i++)
              min(widths[i], measure('${links[i].$1.characters.take(1)}…')),
          ]
        : const <double>[];
    final mayWrap = maxLines > 1 && links.length > 1;
    final separatorWidth = measure(', ');
    painter?.dispose();

    // קישורים שנכנסים בשורה נשארים שלמים. מהקישור שבו נגמר המקום והלאה
    // מוצג טקסט אחד שנקטע בסופו, כך שהנתיב נראה כמו טקסט רגיל שנקטע, ולא
    // כל מקטע נקטע לחלקו. הלחיצה עליו פותחת את המקטע הראשון שבו.
    Widget buildRow(int start, int end, int lines, double maxWidth) {
      var cut = end - 1;
      var used = 0.0;
      for (var i = start; i < end - 1; i++) {
        used += widths[i] + separatorWidth;
        if (used + minWidths[i + 1] > maxWidth) {
          cut = i;
          break;
        }
      }
      final rest = (
        [for (var i = cut; i < end; i++) links[i].$1].join(', '),
        links[cut].$2,
      );
      return Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: mayWrap
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          for (var i = start; i < cut; i++) ...[
            _buildLink(links[i], lines, effectiveStyle),
            Text(', ', style: style),
          ],
          Flexible(child: _buildLink(rest, lines, effectiveStyle)),
          if (end < links.length) Text(', ', style: style),
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        if (!mayWrap) {
          return buildRow(0, links.length, maxLines, constraints.maxWidth);
        }
        final rows = <Widget>[];
        final availableWidth = constraints.maxWidth;
        var remainingLines = maxLines;
        for (var start = 0; start < links.length;) {
          var end = links.length;
          if (remainingLines > 1 && start + 1 < end) {
            var rowWidth = widths[start] + separatorWidth;
            end = start + 1;
            while (end < links.length) {
              final nextWidth =
                  widths[end] + (end + 1 < links.length ? separatorWidth : 0);
              if (rowWidth + nextWidth > availableWidth) break;
              rowWidth += nextWidth;
              end++;
            }
          }

          // בשורה האחרונה מחלקים את הרוחב בין כל הקישורים שנותרו.
          final lines = end == links.length
              ? remainingLines
              : end == start + 1 &&
                    widths[start] + separatorWidth > availableWidth
              ? remainingLines - 1
              : 1;
          rows.add(buildRow(start, end, lines, availableWidth));
          remainingLines -= lines;
          start = end;
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: rows,
        );
      },
    );
  }

  Widget _buildLink(
    (String, VoidCallback) entry,
    int lines,
    TextStyle effectiveStyle,
  ) {
    final (text, onTap) = entry;
    final button = InkWell(
      onTap: onTap,
      mouseCursor: SystemMouseCursors.click,
      borderRadius: AppTokens.borderRadiusAll,
      child: Text(
        text,
        maxLines: lines,
        overflow: TextOverflow.ellipsis,
        style: style,
      ),
    );
    Widget withTooltip(bool truncated) => Tooltip(
      message: truncated ? fullText ?? text : tooltip,
      excludeFromSemantics: truncated,
      triggerMode: tooltipTriggerMode,
      child: button,
    );
    final link = CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter): onTap,
        const SingleActivator(LogicalKeyboardKey.numpadEnter): onTap,
        const SingleActivator(LogicalKeyboardKey.space): onTap,
      },
      child: Semantics(
        link: true,
        child: showFullTextOnOverflow || fullText != null
            ? LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  return withTooltip(
                    width > 0 &&
                        (width.isFinite || text.contains('\n')) &&
                        textOverflows(
                          context: context,
                          text: text,
                          style: effectiveStyle,
                          maxLines: lines,
                          maxWidth: width,
                          cache: _libraryOverflowCache,
                        ),
                  );
                },
              )
            : withTooltip(false),
      ),
    );
    return onPointerDown == null
        ? link
        : Listener(onPointerDown: onPointerDown, child: link);
  }
}
