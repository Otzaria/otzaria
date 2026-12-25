import 'package:otzaria/widgets/dialogs/dialog_panel_scope.dart';
import 'package:otzaria/widgets/lists/compact_list_row.dart';
import 'package:otzaria/widgets/lists/list_icon_badge.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/feedback/scrollable_positioned_list_scrollbar.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria/widgets/lists/list_search_match.dart';
import 'package:otzaria/widgets/navigation/nav_panel_search.dart';
import 'package:positioned_sliver_list/positioned_list.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';

/// שורה ברשימה המוצגת: כותרת קבוצה או פריט. הרשימה משוטחת כדי לאפשר
/// וירטואליזציה — נבנות רק השורות הנראות.
class _ListRow {
  final String? headerTitle;
  final MapEntry<int, dynamic>? entry;
  final bool isFirstInGroup;
  final bool isLastInGroup;

  const _ListRow.header(this.headerTitle)
    : entry = null,
      isFirstInGroup = false,
      isLastInGroup = false;

  const _ListRow.item(
    MapEntry<int, dynamic> this.entry, {
    required this.isFirstInGroup,
    required this.isLastInGroup,
  }) : headerTitle = null;

  bool get isHeader => entry == null;
}

class ItemsListView extends StatefulWidget {
  final List<dynamic> items;
  final Function(BuildContext, dynamic, int originalIndex) onItemTap;

  /// null — בלי כפתור מחיקה בשורה.
  final Function(BuildContext, int originalIndex)? onDelete;
  final Function(BuildContext) onClearAll;

  /// בתצוגה הצפופה: טקסט קצר בסוף השורה (שעה), שמתחלף בכפתורים בריחוף.
  final String? Function(dynamic item)? trailingTextBuilder;

  /// מוצג מתחת לשדה החיפוש (לשוניות סינון).
  final Widget? belowSearch;

  /// בתצוגה הצפופה: שורת פעולה מתחת לרשימה.
  final Widget? footer;

  /// כשמסופק, מתווסף לתפריט ההקשר פריט "ערוך תיאור".
  final Function(BuildContext, dynamic item, int originalIndex)? onEdit;
  final String hintText;
  final String emptyText;
  final String notFoundText;
  final String clearAllText;

  /// אייקון שדה החיפוש ומצבי הריק — ממוקד לפי מה שמסתנן ברשימה.
  final IconData searchIcon;

  final Widget? Function(dynamic item)? leadingIconBuilder;
  final String? Function(dynamic item)? subtitleBuilder;
  final String? Function(dynamic item)? subtitleTooltipBuilder;
  final String Function(dynamic item)? searchKeyBuilder;

  /// כותרת הספר בלבד — כתיב חלופי אינו חל על מיקום פנימי או חיפוש שמור.
  final String? Function(dynamic item)? searchTitleBuilder;
  final bool Function(dynamic item)? additionalFilter;

  /// כינויים נוספים שהחיפוש מתאים להם (מנורמלים כמו באיתור מקורות).
  /// null — עוד לא זמינים, וינוסו שוב בהקלדה הבאה.
  final List<String>? Function(dynamic item)? searchAliasesBuilder;

  /// false — בזמן חיפוש התוצאות מוצגות לפי דרגת ההתאמה בלי כותרות קבוצה.
  final bool groupWhileSearching;

  /// כשמסופק, מוצג בצד שדה החיפוש באותה שורה (למשל כפתור מיון).
  final Widget? searchFieldTrailing;

  /// FocusNode חיצוני לשדה החיפוש — מאפשר למשתמש החיצוני לקרוא
  /// [requestFocus] לאחר פעולה (סינון, מיון) ולהחזיר את הפוקוס לחיפוש.
  final FocusNode? searchFocusNode;

  /// משתמש בחיפוש הקבוע של חלונית הניווט, כולל רישום ומדיניות המיקוד שלה.
  final bool useNavigationSearch;

  /// כשמסופק, מחזיר את הכותרת הראשית של הפריט. ברירת מחדל — `item.book.title`.
  /// תן callback כדי לתמוך בפריטים שאינם בנויים סביב `book`.
  final String Function(dynamic item)? titleBuilder;

  /// כשמסופק ומחזיר span שאינו null — הכותרת מרונדרת כ-[Text.rich] לעיצוב
  /// מובחן של חלקיה; אחרת נופל ל-[titleBuilder].
  final InlineSpan? Function(dynamic item)? titleSpanBuilder;

  /// כשמסופק, הפריטים יקובצו לפי המפתח המוחזר.
  /// מפתח null מטופל כמחרוזת ריקה.
  final String? Function(dynamic item)? groupKeyBuilder;

  /// מחזיר את כותרת הקבוצה לפי הפריט הראשון בה.
  /// null = ללא כותרת עבור אותה קבוצה.
  final String? Function(dynamic firstItemInGroup)? groupTitleBuilder;

  /// כשמסופק, הפריטים ימוינו לפי הפונקציה הזו לפני קיבוץ והצגה.
  /// האינדקס המקורי (originalIndex) נשמר גם אחרי מיון.
  final Comparator<dynamic>? itemSortComparator;

  const ItemsListView({
    super.key,
    required this.items,
    required this.onItemTap,
    required this.onDelete,
    required this.onClearAll,
    this.onEdit,
    this.trailingTextBuilder,
    this.belowSearch,
    this.footer,
    required this.hintText,
    required this.emptyText,
    required this.notFoundText,
    required this.clearAllText,
    this.searchIcon = OtzariaIcons.search_24_regular,
    this.leadingIconBuilder,
    this.subtitleBuilder,
    this.subtitleTooltipBuilder,
    this.searchKeyBuilder,
    this.searchTitleBuilder,
    this.additionalFilter,
    this.searchAliasesBuilder,
    this.groupWhileSearching = true,
    this.searchFieldTrailing,
    this.searchFocusNode,
    this.useNavigationSearch = false,
    this.groupKeyBuilder,
    this.groupTitleBuilder,
    this.itemSortComparator,
    this.titleBuilder,
    this.titleSpanBuilder,
  });

  @override
  State<ItemsListView> createState() => _ItemsListViewState();
}

class _ItemsListViewState extends State<ItemsListView> {
  static const double _emptyHeight = 140;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _internalSearchFocusNode = FocusNode();
  FocusNode get _searchFocusNode =>
      widget.searchFocusNode ?? _internalSearchFocusNode;
  String _searchQuery = '';

  final ValueNotifier<int> _focusedOriginalIndex = ValueNotifier(-1);
  List<_ListRow> _displayRows = const [];
  int _focusedRowIndex = -1;
  final ItemScrollController _itemScrollController = ItemScrollController();
  final ItemPositionsListener _itemPositionsListener =
      ItemPositionsListener.create();

  /// קאש לרשימה הממוינת — חישוב המיון (O(n log n)) רץ רק כשהקלט משתנה,
  /// לא בכל הקלדה בשדה החיפוש (שעושה רק filter על הקאש).
  List<dynamic>? _cachedItemsForSort;
  Comparator<dynamic>? _cachedComparator;
  List<MapEntry<int, dynamic>>? _cachedSortedEntries;

  /// מפתחות מוכנים לפי האינדקס המקורי; נרמול חוזר רק כשהטקסט או הכינויים משתנים.
  List<dynamic>? _searchKeysItems;
  List<ListSearchKey?> _searchKeys = const [];

  List<MapEntry<int, dynamic>> _getSortedEntries() {
    final comparator = widget.itemSortComparator;
    if (identical(_cachedItemsForSort, widget.items) &&
        identical(_cachedComparator, comparator)) {
      return _cachedSortedEntries!;
    }
    final entries = widget.items.asMap().entries.toList();
    if (comparator != null) {
      entries.sort((a, b) => comparator(a.value, b.value));
    }
    _cachedItemsForSort = widget.items;
    _cachedComparator = comparator;
    _cachedSortedEntries = entries;
    return entries;
  }

  Widget _buildInlineSubtitle(
    BuildContext context,
    String text,
    String? tooltip,
  ) {
    final cs = Theme.of(context).colorScheme;

    final subtitleWidget = Text(
      text,
      style: TextStyle(fontSize: AppTokens.fontMD, color: cs.onSurfaceVariant),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );

    final tooltipMessage = tooltip?.trim();
    if (tooltipMessage == null || tooltipMessage.isEmpty) {
      return subtitleWidget;
    }

    return Tooltip(
      message: tooltipMessage,
      waitDuration: const Duration(milliseconds: 250),
      showDuration: const Duration(seconds: 4),
      preferBelow: false,
      verticalOffset: 18,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      margin: const EdgeInsets.symmetric(horizontal: 24),
      constraints: const BoxConstraints(maxWidth: 360),
      textStyle: Theme.of(
        context,
      ).textTheme.bodySmall?.copyWith(height: 1.4, color: cs.onSurface),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: AppTokens.borderRadiusAll,
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.55)),
        boxShadow: AppShadows.floating(cs),
      ),
      child: subtitleWidget,
    );
  }

  Widget _buildCompactRow(
    BuildContext context,
    dynamic item,
    int originalIndex,
  ) {
    final onDelete = widget.onDelete;
    final onEdit = widget.onEdit;
    final titleSpan = widget.titleSpanBuilder?.call(item);
    final row = CompactListRow(
      icon: widget.leadingIconBuilder?.call(item),
      title: titleSpan != null
          ? Text.rich(titleSpan)
          : Text(
              widget.titleBuilder?.call(item) ?? item.book.title as String,
            ),
      subtitle: widget.subtitleBuilder?.call(item),
      subtitleTooltip: widget.subtitleTooltipBuilder?.call(item),
      trailingText: widget.trailingTextBuilder?.call(item),
      onTap: () => widget.onItemTap(context, item, originalIndex),
      actions: [
        if (onEdit != null)
          CompactRowAction(
            icon: FluentIcons.edit_24_regular,
            tooltip: context.settingsText('ערוך תיאור'),
            onPressed: () => onEdit(context, item, originalIndex),
          ),
        if (onDelete != null)
          CompactRowAction(
            icon: FluentIcons.delete_24_regular,
            tooltip: context.settingsText('מחק'),
            onPressed: () => onDelete(context, originalIndex),
          ),
      ],
    );
    return ValueListenableBuilder<int>(
      valueListenable: _focusedOriginalIndex,
      child: row,
      builder: (context, focusedOriginalIndex, child) {
        final cs = Theme.of(context).colorScheme;
        return DecoratedBox(
          decoration: BoxDecoration(
            color: originalIndex == focusedOriginalIndex
                ? AppSurfaces.focusedRow(cs)
                : null,
            borderRadius: AppTokens.borderRadiusAll,
          ),
          child: child,
        );
      },
    );
  }

  Widget _buildItemRow(BuildContext context, dynamic item, int originalIndex) {
    final onDelete = widget.onDelete;
    final subtitle = widget.subtitleBuilder?.call(item);
    final subtitleTooltip = widget.subtitleTooltipBuilder?.call(item);
    final titleSpan = widget.titleSpanBuilder?.call(item);
    final cs = Theme.of(context).colorScheme;
    final titleStyle = TextStyle(
      fontSize: AppTokens.fontLG,
      fontWeight: FontWeight.bold,
      color: cs.primary,
    );

    Widget content = InkWell(
      onTap: () => widget.onItemTap(context, item, originalIndex),
      hoverColor: AppSurfaces.hoverRow(cs),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppTokens.spaceMD,
          vertical: AppTokens.spaceSMD,
        ),
        child: Row(
          children: [
            if (widget.leadingIconBuilder?.call(item) case final leadingIcon?)
              Padding(
                padding: const EdgeInsetsDirectional.only(
                  end: AppTokens.spaceMD,
                ),
                child: ListIconBadge(icon: leadingIcon),
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (titleSpan != null)
                    Text.rich(titleSpan, style: titleStyle)
                  else
                    Text(
                      widget.titleBuilder?.call(item) ??
                          item.book.title as String,
                      style: titleStyle,
                    ),
                  if (subtitle != null)
                    _buildInlineSubtitle(context, subtitle, subtitleTooltip),
                ],
              ),
            ),
            if (onDelete != null)
              AppIconButton(
                icon: const Icon(FluentIcons.delete_24_regular),
                tooltip: context.settingsText('מחק'),
                onPressed: () => onDelete(context, originalIndex),
              ),
          ],
        ),
      ),
    );

    final onEdit = widget.onEdit;
    if (onEdit == null) {
      return content;
    }

    return AppContextMenuRegion(
      menuBuilder: (menuContext, _) => [
        AppContextMenuEntry(
          label: context.settingsText('ערוך תיאור'),
          icon: FluentIcons.edit_24_regular,
          onTap: () => onEdit(menuContext, item, originalIndex),
        ),
        if (onDelete != null)
          AppContextMenuEntry(
            label: context.settingsText('מחק'),
            icon: FluentIcons.delete_24_regular,
            isDestructive: true,
            onTap: () => onDelete(menuContext, originalIndex),
          ),
      ],
      child: content,
    );
  }

  /// משטח את הפריטים (עם כותרות קבוצה אם יש) לרשימת שורות לצורך
  /// וירטואליזציה. הקיבוץ שומר על סדר ההופעה הראשון.
  List<_ListRow> _buildDisplayRows(
    List<MapEntry<int, dynamic>> entries, {
    required bool grouped,
  }) {
    List<List<MapEntry<int, dynamic>>> groups;
    if (!grouped) {
      groups = [entries];
    } else {
      final grouped = <String, List<MapEntry<int, dynamic>>>{};
      for (final entry in entries) {
        final key = widget.groupKeyBuilder!(entry.value) ?? '';
        (grouped[key] ??= []).add(entry);
      }
      groups = grouped.values.toList();
    }

    final rows = <_ListRow>[];
    for (final group in groups) {
      if (grouped) {
        rows.add(
          _ListRow.header(widget.groupTitleBuilder?.call(group.first.value)),
        );
      }
      for (var i = 0; i < group.length; i++) {
        rows.add(
          _ListRow.item(
            group[i],
            isFirstInGroup: i == 0,
            isLastInGroup: i == group.length - 1,
          ),
        );
      }
    }
    return rows;
  }

  Widget _buildHeaderRow(BuildContext context, String? title) {
    if (title == null || title.isEmpty) {
      return const SizedBox(height: 12);
    }
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(
        top: AppTokens.spaceMD,
        bottom: AppTokens.spaceSM,
      ),
      child: Text(
        title,
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.bold,
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }

  /// מחיל את סגנון [AppCard.section] על כל שורה בנפרד כדי לשמור על וירטואליזציה.
  Widget _buildCardRow(BuildContext context, _ListRow row) {
    final entry = row.entry!;
    final rowContent = _buildItemRow(context, entry.value, entry.key);
    Widget content = ValueListenableBuilder<int>(
      valueListenable: _focusedOriginalIndex,
      child: rowContent,
      builder: (context, focusedOriginalIndex, child) {
        final isFocused = entry.key == focusedOriginalIndex;
        final cs = Theme.of(context).colorScheme;
        // אותו מבנה בכל מצב, כדי שמעבר פוקוס לא יבנה מחדש את תוכן השורה.
        return Material(
          color: AppSurfaces.card(context),
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: isFocused
                ? AppSurfaces.focusRingDecoration(cs)
                : const BoxDecoration(),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: isFocused ? AppSurfaces.focusedRow(cs) : null,
              ),
              child: child,
            ),
          ),
        );
      },
    );

    const radius = Radius.circular(AppTokens.radius);
    content = ClipRRect(
      borderRadius: BorderRadius.vertical(
        top: row.isFirstInGroup ? radius : Radius.zero,
        bottom: row.isLastInGroup ? radius : Radius.zero,
      ),
      child: content,
    );

    if (!row.isLastInGroup) {
      content = Padding(
        padding: const EdgeInsets.only(bottom: AppCard.sectionSpacing),
        child: content,
      );
    }
    return content;
  }

  Widget _buildRowsList(BuildContext context, List<_ListRow> rows) {
    final compact = DialogPanelScope.isCompactList(context);
    return ScrollablePositionedListScrollbar(
      scrollController: _itemScrollController,
      itemCount: rows.length,
      child: ScrollablePositionedList.builder(
        shrinkWrap: DialogPanelScope.isShrinkToContent(context),
        itemScrollController: _itemScrollController,
        itemPositionsListener: _itemPositionsListener,
        padding: compact
            ? const EdgeInsets.fromLTRB(
                AppTokens.spaceXS,
                0,
                AppTokens.spaceXS,
                AppTokens.spaceSM,
              )
            : const EdgeInsets.only(bottom: 8),
        itemCount: rows.length,
        itemBuilder: (context, index) {
          final row = rows[index];
          if (!compact) {
            return row.isHeader
                ? _buildHeaderRow(context, row.headerTitle)
                : _buildCardRow(context, row);
          }
          return row.isHeader
              ? CompactListHeader(title: row.headerTitle)
              : _buildCompactRow(context, row.entry!.value, row.entry!.key);
        },
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      _clearFocus();
      setState(() {
        _searchQuery = _searchController.text;
      });
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !widget.useNavigationSearch) {
        _searchFocusNode.requestFocus();
      }
    });
  }

  void _clearFocus() {
    _focusedRowIndex = -1;
    _focusedOriginalIndex.value = -1;
  }

  void _updateDisplayRows(List<_ListRow> rows) {
    _displayRows = rows;
    final focusedOriginalIndex = _focusedOriginalIndex.value;
    if (focusedOriginalIndex == -1) return;
    if (_focusedRowIndex >= 0 &&
        _focusedRowIndex < rows.length &&
        rows[_focusedRowIndex].entry?.key == focusedOriginalIndex) {
      return;
    }
    _focusedRowIndex = rows.indexWhere(
      (row) => row.entry?.key == focusedOriginalIndex,
    );
    if (_focusedRowIndex != -1) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _focusedRowIndex == -1 &&
          _focusedOriginalIndex.value == focusedOriginalIndex) {
        _clearFocus();
      }
    });
  }

  void _moveFocus(int step) {
    for (
      var index = _focusedRowIndex + step;
      index >= 0 && index < _displayRows.length;
      index += step
    ) {
      final entry = _displayRows[index].entry;
      if (entry == null) continue;
      _focusedRowIndex = index;
      _focusedOriginalIndex.value = entry.key;
      _ensureFocusedVisible();
      return;
    }
    if (step < 0) {
      _clearFocus();
    } else if (_focusedRowIndex >= 0) {
      _ensureFocusedVisible();
    }
  }

  void _activateFocusedItem(BuildContext context) {
    final entry = _displayRows[_focusedRowIndex].entry!;
    widget.onItemTap(context, entry.value, entry.key);
  }

  void _ensureFocusedVisible() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_itemScrollController.isAttached) return;
      final rowIndex = _focusedRowIndex;
      if (rowIndex == -1) return;
      // אם השורה כבר נראית במלואה — אין מה לגלול.
      for (final position in _itemPositionsListener.itemPositions.value) {
        if (position.index == rowIndex &&
            position.itemLeadingEdge >= 0.0 &&
            position.itemTrailingEdge <= 1.0) {
          return;
        }
      }
      AppMotion.scroll(
        context,
        AppTokens.animFast,
        animate: (duration) => _itemScrollController.scrollTo(
          index: rowIndex,
          alignment: 0.4,
          duration: duration,
        ),
        jump: () =>
            _itemScrollController.jumpTo(index: rowIndex, alignment: 0.4),
      );
    });
    // גם באחרונה הבחירה עלולה להיות מחוץ לתצוגה, בלי שינוי שיתזמן פריים.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _internalSearchFocusNode.dispose();
    _focusedOriginalIndex.dispose();
    super.dispose();
  }

  /// הפריטים התואמים לחיפוש, לפי דרגת ההתאמה ובתוך דרגה — לפי הסדר הממוין.
  List<MapEntry<int, dynamic>> _rankedEntries(
    List<MapEntry<int, dynamic>> sortedEntries,
    bool Function(dynamic item)? additionalFilter,
  ) {
    if (!identical(_searchKeysItems, widget.items)) {
      _searchKeysItems = widget.items;
      _searchKeys = List<ListSearchKey?>.filled(widget.items.length, null);
    }
    final query = ListSearchQuery(_searchQuery);
    final aliasesBuilder = widget.searchAliasesBuilder;
    final buckets = List.generate(
      listSearchRankCount,
      (_) => <MapEntry<int, dynamic>>[],
    );
    for (var i = 0; i < sortedEntries.length; i++) {
      final entry = sortedEntries[i];
      final item = entry.value;
      if (additionalFilter != null && !additionalFilter(item)) continue;
      final raw =
          widget.searchKeyBuilder?.call(item) ?? item.ref?.toString() ?? '';
      final title = widget.searchTitleBuilder?.call(item);
      var key = _searchKeys[entry.key];
      if (key == null || key.raw != raw || key.bookTitle != title) {
        key = _searchKeys[entry.key] = ListSearchKey(raw, bookTitle: title);
      }
      key.setAliases(aliasesBuilder?.call(item));
      final rank = listSearchRank(query, key);
      if (rank != null) buckets[rank].add(entry);
    }
    return [for (final bucket in buckets) ...bucket];
  }

  Widget _withNavigationSearch(Widget child) {
    if (!widget.useNavigationSearch) return child;
    return NavPanelCollapsibleSearch(
      presentation: NavPanelSearchPresentation.persistent,
      delegate: NavPanelSearchDelegate(
        controller: _searchController,
        focusNode: _searchFocusNode,
        hintText: widget.hintText,
        onClear: _searchController.clear,
        onArrowDown: () => _moveFocus(1),
        onArrowUp: () => _moveFocus(-1),
        trailingActions: [?widget.searchFieldTrailing],
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final compact = DialogPanelScope.isCompactList(context);
    final shrink = DialogPanelScope.isShrinkToContent(context);
    final fit = shrink ? FlexFit.loose : FlexFit.tight;
    final footer = compact && widget.footer != null
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(AppTokens.spaceXS),
                child: widget.footer,
              ),
            ],
          )
        : null;
    final additionalFilter = widget.additionalFilter;
    final hasAnyMatching = additionalFilter == null
        ? widget.items.isNotEmpty
        : widget.items.any(additionalFilter);
    if (!hasAnyMatching) {
      _updateDisplayRows(const []);
      final state = OtzariaEmptyState(
        isCompact: compact,
        icon: widget.searchIcon,
        title: widget.emptyText,
      );
      // בחלונית שגובהה לפי התוכן המצב הריק מקבל גובה קבוע.
      final empty = shrink
          ? SizedBox(height: _emptyHeight, child: state)
          : state;
      final belowSearch = widget.belowSearch;
      if (belowSearch == null && footer == null) return empty;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ?belowSearch,
          Flexible(fit: fit, child: empty),
          ?footer,
        ],
      );
    }

    // המיון מבוצע פעם אחת על widget.items (מקושש), והסינון רץ מעליו
    // בכל הקלדה — O(n) במקום O(n log n) על כל תו.
    final sortedEntries = _getSortedEntries();
    final displayEntries = _searchQuery.isEmpty
        ? [
            for (final entry in sortedEntries)
              if (additionalFilter == null || additionalFilter(entry.value))
                entry,
          ]
        : _rankedEntries(sortedEntries, additionalFilter);

    final displayRows = _buildDisplayRows(
      displayEntries,
      grouped:
          widget.groupKeyBuilder != null &&
          (widget.groupWhileSearching || _searchQuery.isEmpty),
    );
    _updateDisplayRows(displayRows);

    return Focus(
      canRequestFocus: false,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
          _moveFocus(1);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
          _moveFocus(-1);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.enter &&
            _focusedRowIndex >= 0) {
          _activateFocusedItem(context);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: _withNavigationSearch(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!widget.useNavigationSearch)
              Padding(
                padding: compact
                    ? const EdgeInsets.fromLTRB(
                        AppTokens.spaceSMD,
                        AppTokens.spaceXS,
                        AppTokens.spaceSMD,
                        0,
                      )
                    : const EdgeInsets.all(8.0),
                child: Builder(
                  builder: (context) {
                    final searchField = OtzariaSearchField(
                      slim: compact ? true : null,
                      controller: _searchController,
                      icon: widget.searchIcon,
                      focusNode: _searchFocusNode,
                      hintText: widget.hintText,
                      onClear: () {
                        setState(() {
                          _searchQuery = '';
                        });
                      },
                    );
                    if (widget.searchFieldTrailing == null) return searchField;
                    return Row(
                      children: [
                        Expanded(child: searchField),
                        widget.searchFieldTrailing!,
                      ],
                    );
                  },
                ),
              ),
            ?widget.belowSearch,
            Flexible(
              fit: fit,
              child: displayEntries.isEmpty
                  ? SizedBox(
                      height: shrink ? _emptyHeight : null,
                      child: OtzariaEmptyState(
                        isCompact: true,
                        icon: widget.searchIcon,
                        title: widget.notFoundText,
                      ),
                    )
                  : _buildRowsList(context, displayRows),
            ),
            ?footer,
            // בחלונית המחיקה הגורפת נמצאת בכותרת.
            if (!compact)
              Padding(
                padding: const EdgeInsets.all(8.0),
                child: ActionButton.neutral(
                  text: widget.clearAllText,
                  onPressed: () => widget.onClearAll(context),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
