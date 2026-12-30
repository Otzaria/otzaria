import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/services/custom_folders/bloc/custom_folders_bloc.dart';
import 'package:otzaria/settings/services/custom_folders/custom_folder.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/external_catalog_mapper.dart';
import 'package:otzaria/plugins/services/plugin_library_books_registry.dart';
import 'package:otzaria/plugins/utils/plugin_icon_resolver.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/misc/hover_preview_region.dart';

import 'dart:math';

import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/data/book_locator.dart';
import 'package:otzaria/library/view/book_versions_dialog.dart';
import 'package:otzaria/text_book/utils/book_versions_action.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/dialogs/dialogs_exports.dart';
import 'package:otzaria/utils/ui/book_format_icon.dart';
import 'package:otzaria/widgets/text/overflow_tooltip_text.dart';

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

/// אייקון הספר: לוגו הקטלוג החיצוני אם קיים, אחרת אייקון לפי סוג הקובץ.
Widget libraryBookIcon(Book book, ColorScheme cs, double iconSize) {
  final pluginIcon = pluginBookIcon(
    book,
    color: cs.onSurfaceVariant,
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
    color: cs.onSurfaceVariant,
    size: iconSize,
  );
}

final _libraryOverflowCache = newTextOverflowCache();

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
      padding: const EdgeInsets.all(AppTokens.spaceMD),
      margin: const EdgeInsets.all(12),
      constraints: const BoxConstraints(maxWidth: 260),
    ),
  );
}

/// לחצן המידע של שורה: בריחוף התיאור המלא, ובלחיצה כל הפרטים.
class LibraryInfoButton extends StatelessWidget {
  const LibraryInfoButton({
    super.key,
    required this.label,
    required this.description,
    required this.onPressed,
  });

  final String label;

  /// null כשאין תיאור; אז הרמז הוא [label].
  final String? description;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => HoverPreviewExclusion(
    child: TooltipTheme(
      data: TooltipTheme.of(context).copyWith(
        textAlign: TextAlign.start,
        padding: const EdgeInsets.all(AppTokens.spaceMD),
        margin: const EdgeInsets.all(AppTokens.spaceMD),
        constraints: const BoxConstraints(maxWidth: 320),
      ),
      child: AppIconButton(
        icon: Icon(FluentIcons.info_24_regular, semanticLabel: label),
        tooltip: description ?? label,
        size: AppIconButtonSize.small,
        extent: 28,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        foregroundColor: Theme.of(context).colorScheme.secondary,
        onPressed: onPressed,
      ),
    ),
  );
}

String? bookInfoText(Book book) => _firstText([book.heDesc, book.heShortDesc]);

String? categoryInfoText(Category category) =>
    _firstText([category.description, category.shortDescription]);

String? _firstText(List<String?> texts) => texts
    .map((text) => text?.trim())
    .firstWhere((text) => text?.isNotEmpty ?? false, orElse: () => null);

/// תפריט "אפשרויות נוספות" של ספר (גרסאות / מחיקה מהספרייה) בשורת העץ ובתוצאות. מוצג רק כשיש בפועל פעולה זמינה, אחרת נעלם.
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

        return HoverPreviewExclusion(
          child: SizedBox(
            width: 28,
            height: 28,
            child: AppPopupMenuButton<String>(
              icon: Icon(
                FluentIcons.more_vertical_24_regular,
                size: AppTokens.iconSM,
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
                size: AppTokens.iconSM,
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

/// קישורי מחבר וקטגוריה בשורת ספר.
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

  /// `manual` כשלחיצה ארוכה על השורה פותחת תפריט, והרמז היה בולע אותה.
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
