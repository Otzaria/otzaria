import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/utils/ui/editable_focus.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/widgets/lists/compact_list_row.dart';
import 'package:otzaria/widgets/lists/compact_row_edit.dart';
import 'package:otzaria/widgets/lists/marked_list_row.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/feedback/scrollable_positioned_list_scrollbar.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria/widgets/lists/list_search_match.dart';
import 'package:otzaria/widgets/lists/reorder_handle.dart';
import 'package:otzaria/widgets/navigation/nav_panel_search.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

/// שורה ברשימה המוצגת: כותרת קבוצה או פריט. הרשימה משוטחת כדי לאפשר
/// וירטואליזציה — נבנות רק השורות הנראות.
class _ListRow {
  final String? headerTitle;
  final MapEntry<int, dynamic>? entry;

  const _ListRow.header(String this.headerTitle) : entry = null;

  const _ListRow.item(MapEntry<int, dynamic> this.entry) : headerTitle = null;
}

typedef ItemCallback = void Function(
  BuildContext context,
  dynamic item,
  int originalIndex,
);

/// רשימה צפופה עם חיפוש, קיבוץ וניווט במקלדת: היסטוריה, סימניות ושולחנות.
class ItemsListView extends StatefulWidget {
  final List<dynamic> items;
  final ItemCallback onItemTap;

  /// לחיצת גלגל או Ctrl. null — הלחיצה פותחת כרגיל.
  final ItemCallback? onItemOpenInBackground;

  /// הפעולות של שורה: כפתורים בקצה שלה, ותפריט ההקשר.
  final List<CompactRowAction> Function(BuildContext context, dynamic item)?
  actionsBuilder;

  /// טקסט קצר בקצה השורה, למשל שעה.
  final String? Function(dynamic item)? trailingTextBuilder;
  final bool Function(dynamic item)? isSelectedBuilder;

  /// עריכה בתוך השורה של הפריט ש-[editKeyBuilder] שלו שווה ל-[CompactRowEdit.key].
  final CompactRowEdit? edit;
  final Object Function(dynamic item)? editKeyBuilder;
  final String Function(dynamic item)? editLabelBuilder;
  final void Function(dynamic item, String text)? onEditSubmitted;

  final String hintText;
  final String emptyText;
  final String notFoundText;

  /// לשוניות סינון מתחת לשדה החיפוש.
  final Widget? belowSearch;

  /// פעולה קבועה בתחתית הרשימה.
  final Widget? footer;

  /// הגובה לפי התוכן במקום מילוי כל השטח.
  final bool shrinkWrap;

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

  /// סידור ידני: גרירת שורה למקומה של אחרת, ו"הזז למעלה/למטה" בתפריט השורה.
  /// [newIndex] — המקום של [item] ב-[items] אחרי ההזזה. רק כשהרשימה מוצגת
  /// כמו שהיא: בלי חיפוש, מיון, קיבוץ או סינון.
  final void Function(dynamic item, int newIndex)? onReorder;

  /// זהות הפריט, כשהוא יכול להתחלף במופע חדש באמצע גרירה (שולחן עבודה
  /// שהכרטיסיות שלו נשמרו). בלי — הפריט עצמו.
  final Object? Function(dynamic item)? itemKeyBuilder;

  /// החלונית מציירת קו של 1 מעל הפיקסל החיצוני של הרשימה בצד ההתחלה, שם
  /// עומדות הנקודות של רשימה שאפשר לסדר. הריווח שלהן מתחיל אחרי הקו.
  final bool reorderEdgeLine;

  /// הריווח בצד ההתחלה של השורות ברשימה שאפשר לסדר, משתי שורות ומעלה.
  /// [CompactListFooter.startInset] של רשימה כזו: `reorderGutter - spaceSM`.
  /// מהקצה: הקו של החלונית ([edgeLine]), ריווח, תיבת הנקודות, אותו ריווח,
  /// והרקע של השורה.
  static double reorderGutter({required bool edgeLine}) =>
      (edgeLine ? _edgeLine : 0) + _dotsGap + AppTokens.iconSM + _dotsGap;

  static const double _edgeLine = 1;

  /// מתווסף לריווח שבתוך תיבת הנקודות (כ-4.7) משני הצדדים, כך שהריווח הנקי
  /// מהקצה (או מהקו) לנקודות שווה לריווח הנקי מהנקודות לרקע של השורה.
  static const double _dotsGap = 1;

  const ItemsListView({
    super.key,
    required this.items,
    required this.onItemTap,
    this.onItemOpenInBackground,
    this.actionsBuilder,
    this.trailingTextBuilder,
    this.isSelectedBuilder,
    this.edit,
    this.editKeyBuilder,
    this.editLabelBuilder,
    this.onEditSubmitted,
    required this.hintText,
    required this.emptyText,
    required this.notFoundText,
    this.belowSearch,
    this.footer,
    this.shrinkWrap = false,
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
    this.onReorder,
    this.itemKeyBuilder,
    this.reorderEdgeLine = false,
    this.titleBuilder,
    this.titleSpanBuilder,
  });

  @override
  State<ItemsListView> createState() => _ItemsListViewState();
}

class _ItemsListViewState extends State<ItemsListView> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _internalSearchFocusNode = FocusNode();

  /// במגע הרשימה עצמה בפוקוס, כדי שמקלדת חיצונית תפעל בלי לפתוח וירטואלית.
  final FocusNode _listFocusNode = FocusNode(skipTraversal: true);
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

  bool get _canReorder =>
      widget.onReorder != null &&
      _searchQuery.isEmpty &&
      widget.itemSortComparator == null &&
      widget.groupKeyBuilder == null &&
      widget.additionalFilter == null;

  void _openItem(BuildContext context, MapEntry<int, dynamic> entry) {
    final inBackground = widget.onItemOpenInBackground;
    final keyboard = HardwareKeyboard.instance;
    if (inBackground != null &&
        (keyboard.isControlPressed || keyboard.isMetaPressed)) {
      inBackground(context, entry.value, entry.key);
    } else {
      widget.onItemTap(context, entry.value, entry.key);
    }
  }

  Widget _buildItemRow(BuildContext context, MapEntry<int, dynamic> entry) {
    final item = entry.value;
    final edit = widget.edit;
    if (edit != null && edit.key == widget.editKeyBuilder!(item)) {
      return _inGutter(
        CompactRowEditor(
          edit: edit,
          label: widget.editLabelBuilder!(item),
          onSubmit: (text) {
            widget.onEditSubmitted!(item, text);
            _finishEdit(entry.key);
          },
          onCancel: () => _finishEdit(entry.key),
        ),
      );
    }
    final titleSpan = widget.titleSpanBuilder?.call(item);
    final title = titleSpan != null
        ? Text.rich(titleSpan)
        : Text(widget.titleBuilder?.call(item) ?? item.book.title as String);
    final icon = widget.leadingIconBuilder?.call(item);
    final subtitle = widget.subtitleBuilder?.call(item);
    final subtitleTooltip = widget.subtitleTooltipBuilder?.call(item);
    final trailingText = widget.trailingTextBuilder?.call(item);
    final actions = widget.actionsBuilder?.call(context, item) ?? const [];
    final isSelected = widget.isSelectedBuilder?.call(item) ?? false;
    final onOpenInBackground = widget.onItemOpenInBackground;
    final onReorder = _canReorder ? widget.onReorder : null;
    final row = ValueListenableBuilder<int>(
      valueListenable: _focusedOriginalIndex,
      builder: (context, marked, _) => CompactListRow(
        title: title,
        icon: icon,
        subtitle: subtitle,
        subtitleTooltip: subtitleTooltip,
        trailingText: trailingText,
        actions: actions,
        isSelected: isSelected,
        isMarked: marked == entry.key,
        onFocusChange: (focused) {
          if (focused) _markRow(entry.key);
        },
        onTap: () => _openItem(context, entry),
        onOpenInBackground: onOpenInBackground == null
            ? null
            : () => onOpenInBackground(context, item, entry.key),
      ),
    );
    if (actions.isEmpty && onReorder == null) return _inGutter(row);
    final index = entry.key;
    final withMenu = AppContextMenuRegion(
      menuBuilder: (_, _) => [
        for (final action in actions)
          if (action.onPressed case final onPressed?)
            AppContextMenuEntry(
              label: action.tooltip,
              icon: action.icon,
              isDestructive: action.isDestructive,
              onTap: onPressed,
            ),
        if (onReorder != null) ...[
          AppContextMenuEntry(
            label: context.settingsText('הזז למעלה'),
            icon: FluentIcons.arrow_up_24_regular,
            enabled: index > 0,
            onTap: () => onReorder(item, index - 1),
          ),
          AppContextMenuEntry(
            label: context.settingsText('הזז למטה'),
            icon: FluentIcons.arrow_down_24_regular,
            enabled: index < widget.items.length - 1,
            onTap: () => onReorder(item, index + 1),
          ),
        ],
      ],
      child: row,
    );
    if (onReorder == null) return _inGutter(withMenu);
    final target = DragTarget<_ReorderDrag>(
      // רק שורה מהרשימה הזו; כרטיסייה או ספר שנגררים מעל השורה אינם שלנו.
      onWillAcceptWithDetails: (details) =>
          identical(details.data.list, this) &&
          _keyOf(details.data.item) != _keyOf(item),
      onAcceptWithDetails: (details) => onReorder(details.data.item, index),
      builder: (context, candidates, _) {
        final dragged = candidates.isEmpty
            ? null
            : _keyOf(candidates.first!.item);
        final from = dragged == null
            ? -1
            : widget.items.indexWhere((i) => _keyOf(i) == dragged);
        final cs = Theme.of(context).colorScheme;
        final edge = BorderSide(color: cs.primary, width: 2);
        return DecoratedBox(
          // הקו מסמן איפה השורה הנגררת תעמוד: מעל היעד, או מתחתיו בגרירה למטה.
          decoration: from == -1
              ? const BoxDecoration()
              : BoxDecoration(
                  color: AppSurfaces.dragTargetHighlight(cs),
                  border: from < index
                      ? Border(bottom: edge)
                      : Border(top: edge),
                ),
          child: withMenu,
        );
      },
    );
    if (widget.items.length < 2) return _inGutter(target);
    // הנקודות בתחילת הרווח שלפני השורה, והלחיצה עליהן נכנסת לשורה עד האייקון.
    return ReorderHandleRow(
      gutter: _reorderGutter,
      handleWidth: _reorderGutter + AppTokens.spaceSMD,
      row: target,
      handle: ReorderHandle<_ReorderDrag>(
        data: _ReorderDrag(this, item),
        feedback: _ReorderFeedback(title: title),
        dotsStart:
            (widget.reorderEdgeLine ? ItemsListView._edgeLine : 0) +
            ItemsListView._dotsGap,
        autoScroll: _autoScroll,
      ),
    );
  }

  final _autoScroll = ReorderAutoScroll();

  Object? _keyOf(dynamic item) => widget.itemKeyBuilder?.call(item) ?? item;

  /// ברשימה שאפשר לסדר, הריווח שבצד ההתחלה של הרשימה עובר לתוך השורות.
  /// משתי שורות ומעלה הוא 18 (19 מתחת לקו), והידית עומדת בו כולה, מחוץ לרקע
  /// של השורה.
  /// הריווח נשאר גם כשהידיות נעלמות בחיפוש, כדי שהשורות לא יקפצו. בשורה
  /// אחת אין מה לסדר, והריווח 8 כמו ברשימה רגילה.
  double get _reorderGutter =>
      ItemsListView.reorderGutter(edgeLine: widget.reorderEdgeLine);

  Widget _inGutter(Widget child) => widget.onReorder == null
      ? child
      : Padding(
          padding: EdgeInsetsDirectional.only(
            start: widget.items.length < 2 ? AppTokens.spaceSM : _reorderGutter,
          ),
          child: child,
        );

  /// הסימון עובר לשורה שהפוקוס הגיע אליה ב-Tab, והחיצים ממשיכים ממנה.
  void _markRow(int originalIndex) {
    _focusedRowIndex = _displayRows.indexWhere(
      (row) => row.entry?.key == originalIndex,
    );
    _focusedOriginalIndex.value = originalIndex;
  }

  /// סוף עריכה: השורה מסומנת והפוקוס חוזר לחיפוש, כך ש-Enter נוסף פותח אותה.
  void _finishEdit(int originalIndex) {
    widget.edit!.stop();
    _focusedRowIndex = -1;
    _focusedOriginalIndex.value = originalIndex;
    setState(() {});
    _focusList();
  }

  void _focusList() =>
      (isTouchListPlatform ? _listFocusNode : _searchFocusNode).requestFocus();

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

    return [
      for (final group in groups) ...[
        if (grouped)
          if (widget.groupTitleBuilder?.call(group.first.value)
              case final title? when title.isNotEmpty)
            _ListRow.header(title),
        for (final entry in group) _ListRow.item(entry),
      ],
    ];
  }

  Widget _buildRowsList(BuildContext context, List<_ListRow> rows) {
    return ScrollablePositionedListScrollbar(
      scrollController: _itemScrollController,
      itemCount: rows.length,
      child: MarkedListFocusGroup(
        child: ScrollablePositionedList.builder(
          itemScrollController: _itemScrollController,
          itemPositionsListener: _itemPositionsListener,
          shrinkWrap: widget.shrinkWrap,
          padding: widget.onReorder == null
              ? const EdgeInsets.all(AppTokens.spaceSM)
              : const EdgeInsetsDirectional.fromSTEB(
                  0,
                  AppTokens.spaceSM,
                  AppTokens.spaceSM,
                  AppTokens.spaceSM,
                ).resolve(Directionality.of(context)),
          itemCount: rows.length,
          itemBuilder: (context, index) {
            final row = rows[index];
            final entry = row.entry;
            return entry == null
                ? _inGutter(CompactListHeader(title: row.headerTitle!))
                : ValueListenableBuilder<int>(
                    valueListenable: _focusedOriginalIndex,
                    builder: (context, marked, child) => MarkedListRow(
                      isMarked: marked == entry.key,
                      child: child!,
                    ),
                    child: _buildItemRow(context, entry),
                  );
          },
        ),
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
      if (mounted && !widget.useNavigationSearch) _focusList();
    });
    widget.edit?.addListener(_onEditChanged);
  }

  @override
  void didUpdateWidget(ItemsListView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.edit == widget.edit) return;
    oldWidget.edit?.removeListener(_onEditChanged);
    widget.edit?.addListener(_onEditChanged);
  }

  void _onEditChanged() {
    setState(() {});
    final key = widget.edit!.key;
    if (key == null) return;
    int rowOfEdited() => _displayRows.indexWhere(
      (row) =>
          row.entry != null && widget.editKeyBuilder!(row.entry!.value) == key,
    );
    // פריט חדש שהחיפוש מסתיר: הרשימה המלאה חוזרת כדי שהעריכה תוצג.
    if (_searchQuery.isNotEmpty && rowOfEdited() == -1) {
      _searchController.clear();
    }
    _ensureVisible(rowOfEdited);
  }

  /// לחיצה ברשימה מוציאה את הפוקוס מהחיפוש; הוא נשאר ברשימה כדי שהחיצים יפעלו.
  void _keepFocusInside() {
    if (widget.useNavigationSearch) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _listFocusNode.hasFocus) return;
      // תפריט או דיאלוג שנפתח מהלחיצה מחזיק בפוקוס בעצמו.
      if (ModalRoute.isCurrentOf(context) ?? true) {
        _listFocusNode.requestFocus();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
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
      _ensureVisible(() => _focusedRowIndex);
      return;
    }
    if (step < 0) {
      _clearFocus();
    } else if (_focusedRowIndex >= 0) {
      _ensureVisible(() => _focusedRowIndex);
    }
  }

  /// PageUp/PageDown: כמספר השורות הגלויות, ונעצר בקצה הרשימה.
  void _moveFocusByPage({required bool forward}) {
    final page = _itemPositionsListener.itemPositions.value.length.clamp(1, 20);
    final last = _displayRows.length - 1;
    if (last < 0 || !forward && _focusedRowIndex < 0) return;
    final target = (_focusedRowIndex + (forward ? page : -page)).clamp(0, last);
    // כותרת ביעד: השורה שאחריה, ובסוף הרשימה זו שלפניה.
    var index = _displayRows.indexWhere((row) => row.entry != null, target);
    if (index < 0) {
      index = _displayRows.lastIndexWhere((row) => row.entry != null, target);
    }
    if (index < 0) return;
    _focusedRowIndex = index;
    _focusedOriginalIndex.value = _displayRows[index].entry!.key;
    _ensureVisible(() => _focusedRowIndex);
  }

  /// פותח את השורה המסומנת, ובלי סימון — את התוצאה הראשונה של החיפוש.
  bool _activateMarked(BuildContext context) {
    final entry = _focusedRowIndex >= 0
        ? _displayRows[_focusedRowIndex].entry
        : _searchQuery.trim().isEmpty
        ? null
        : _displayRows.map((row) => row.entry).nonNulls.firstOrNull;
    if (entry == null) return false;
    _openItem(context, entry);
    return true;
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final searching = _searchFocusNode.hasFocus;
    // שדה עריכה בשורה או בתחתית מטפל במקשים בעצמו.
    if (!searching && isEditableTextFocusTarget()) {
      return KeyEventResult.ignored;
    }
    final VoidCallback? move = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowDown => () => _moveFocus(1),
      LogicalKeyboardKey.arrowUp => () => _moveFocus(-1),
      LogicalKeyboardKey.pageDown => () => _moveFocusByPage(forward: true),
      LogicalKeyboardKey.pageUp => () => _moveFocusByPage(forward: false),
      _ => null,
    };
    if (move != null) {
      if (!ShortcutHelper.hasNoModifiers) return KeyEventResult.ignored;
      if (!searching) _focusList();
      move();
      return KeyEventResult.handled;
    }
    // על שורה או כפתור בפוקוס Enter ומקש התפריט שייכים להם.
    if (!searching && !_listFocusNode.hasPrimaryFocus) {
      return KeyEventResult.ignored;
    }
    final isEnter =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (isEnter && (event is KeyRepeatEvent || _activateMarked(context))) {
      return KeyEventResult.handled;
    }
    if (MarkedListRow.openMenu(context, event)) return KeyEventResult.handled;
    return KeyEventResult.ignored;
  }

  void _ensureVisible(int Function() findRow) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_itemScrollController.isAttached) return;
      final rowIndex = findRow();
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
    widget.edit?.removeListener(_onEditChanged);
    _searchController.dispose();
    _internalSearchFocusNode.dispose();
    _listFocusNode.dispose();
    _focusedOriginalIndex.dispose();
    _autoScroll.stop();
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
    final additionalFilter = widget.additionalFilter;
    final hasAnyMatching = additionalFilter == null
        ? widget.items.isNotEmpty
        : widget.items.any(additionalFilter);
    // בחלונית הניווט אין חיפוש ברשימה ריקה; בחלונית צפה הוא נשאר במקומו.
    if (!hasAnyMatching && widget.useNavigationSearch) {
      _updateDisplayRows(const []);
      return OtzariaEmptyState(
        icon: widget.searchIcon,
        title: widget.emptyText,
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
      focusNode: _listFocusNode,
      onKeyEvent: _onKeyEvent,
      child: Listener(
        onPointerDown: (_) => _keepFocusInside(),
        child: _withNavigationSearch(
          Column(
            mainAxisSize: widget.shrinkWrap
                ? MainAxisSize.min
                : MainAxisSize.max,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!widget.useNavigationSearch)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppTokens.spaceSMD,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: OtzariaSearchField(
                          controller: _searchController,
                          icon: widget.searchIcon,
                          focusNode: _searchFocusNode,
                          hintText: widget.hintText,
                          slim: true,
                          onSubmitted: (_) {
                            if (!_activateMarked(context)) _focusList();
                          },
                        ),
                      ),
                      ?widget.searchFieldTrailing,
                    ],
                  ),
                ),
              ?widget.belowSearch,
              Flexible(
                fit: widget.shrinkWrap ? FlexFit.loose : FlexFit.tight,
                child: displayRows.isEmpty
                    ? _buildEmpty(
                        hasAnyMatching ? widget.notFoundText : widget.emptyText,
                      )
                    : _buildRowsList(context, displayRows),
              ),
              ?widget.footer,
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmpty(String title) {
    final state = OtzariaEmptyState(
      isCompact: true,
      icon: widget.searchIcon,
      title: title,
      padding: const EdgeInsets.all(AppTokens.spaceLG),
      scrollable: !widget.shrinkWrap,
    );
    return widget.shrinkWrap ? SingleChildScrollView(child: state) : state;
  }
}

class _ReorderDrag {
  final _ItemsListViewState list;
  final Object item;

  const _ReorderDrag(this.list, this.item);
}

class _ReorderFeedback extends StatelessWidget {
  final Widget title;

  const _ReorderFeedback({required this.title});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppTokens.spaceMD,
          vertical: AppTokens.spaceSM,
        ),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: AppTokens.borderRadiusAll,
          boxShadow: AppShadows.floating(cs),
        ),
        child: DefaultTextStyle.merge(
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          child: title,
        ),
      ),
    );
  }
}
