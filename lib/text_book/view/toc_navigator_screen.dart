import 'dart:async';

import 'package:otzaria/book_common/utils/toc_open_menu.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:positioned_sliver_list/positioned_list.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/utils/text/ref_helper.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show HolyNameStyle, replaceHolyNames;
import 'package:flutter/scheduler.dart';
import 'package:otzaria/widgets/navigation/nav_panel_search.dart';
import 'package:otzaria/widgets/navigation/nav_tree_collapse_all_button.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/text_book/view/toc_expansion_settings.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/text_book/utils/reading_segment_navigation.dart';
import 'package:otzaria/text_book/view/toc_filter.dart';
import 'package:otzaria/text_book/view/toc_navigator_internals.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/theme/app_motion.dart';
import 'package:otzaria/theme/app_tokens.dart';

class TocViewer extends StatefulWidget {
  const TocViewer({
    super.key,
    required this.lines,
    required this.closeLeftPaneCallback,
    required this.focusNode,
  });

  /// נקרא אחרי מעבר לשורה; ההורה סוגר את החלונית רק כשהיא מכסה את התוכן.
  final void Function() closeLeftPaneCallback;
  final LineScrollController lines;
  final FocusNode focusNode;

  @override
  State<TocViewer> createState() => _TocViewerState();
}

class _TocDisplayData {
  final List<TocEntry> entries;
  final bool isSearching;

  final Set<int> headingMatchIndices;

  const _TocDisplayData(
    this.entries,
    this.isSearching,
    this.headingMatchIndices,
  );
}

class _TocViewerState extends State<TocViewer>
    with AutomaticKeepAliveClientMixin<TocViewer> {
  @override
  bool get wantKeepAlive => true;

  final TextEditingController searchController = TextEditingController();
  bool _isManuallyScrolling = false;
  int? _lastScrolledTocIndex;
  final Map<int, bool> _expanded = {};
  // ענפים שהמשתמש כיווץ: הגלילה אחרי הכותרת הפעילה לא פותחת אותם מחדש כל עוד
  // הכותרת הפעילה נשארת בתוכם.
  final Set<int> _collapsedByUser = {};
  // תוצאות החיפוש נפתחות במלואן (#7269): מצב העץ בקריאה (רמה שמורה, ענף
  // שנסגר) לא מסתיר בהן את הכותרת שנמצאה, וסגירה בהן לא משנה אותו.
  final Map<int, bool> _searchExpanded = {};

  // הסינון והספירה משתנים רק כשהספר או השאילתה משתנים.
  List<TocEntry>? _displaySource;
  String? _displayQuery;
  _TocDisplayData? _displayResult;
  final _pathsByRoots = Expando<TocPathLookup>();

  // השיטוח משתנה רק כשהתצוגה או מצב ההרחבה משתנים.
  _TocDisplayData? _flatDisplay;
  List<TocFlatItem>? _flatResult;
  Map<int, int> _flatEntryIndices = const {};
  // מפת זהות נפרדת לשימור מצב ה-Element כאשר אינדקס שורה משתנה.
  Map<TocEntry, int> _flatRowIndices = Map<TocEntry, int>.identity();
  int _expandedRevision = 0;
  int _flatExpandedRevision = -1;

  List<TocEntry>? _collapsedSource;
  Map<int, bool> _collapsedExpansion = const {};
  int _treeDepth = 0;

  // רמת הפתיחה השמורה חלה על כל ספר פעם אחת, לפני שהמשתמש פתח או סגר בו ענף.
  int? _expandLevel = TocExpansionSettings.loadLevel();
  List<TocEntry>? _levelAppliedSource;

  // הסינון רץ על השאילתה שהוחלה, ולא על כל תו בזמן ההקלדה.
  Timer? _searchDebounce;
  String _appliedQuery = '';

  // סימון הדפדוף בחיצים בין תוצאות החיפוש (index של TocEntry). הפוקוס נשאר
  // בשדה החיפוש, כמו ב"איתור". מתאפס בכל שינוי שאילתה.
  int? _highlightedEntryIndex;

  // השורה המסומנת בעץ. מעבר הכותרת הפעילה בזמן הקריאה מעדכן רק אותה, כדי
  // שלא ייבנו מחדש כל השורות הגלויות אלא רק שתי השורות שסימונן השתנה.
  final ValueNotifier<int?> _selectedEntry = ValueNotifier(null);

  final ItemScrollController _virtualScrollController = ItemScrollController();
  final ItemPositionsListener _virtualPositionsListener =
      ItemPositionsListener.create();

  @override
  void initState() {
    super.initState();
    TocExpansionSettings.autoExpand.addListener(_onAutoExpandChanged);
    // הפאנל בונה את TocViewer רק כשהוא נפתח, כלומר showLeftPane כבר true
    // וה-BlocListener לא יירה על ה-state ההתחלתי. גלילה ראשונית למיקום הפעיל.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final state = context.read<TextBookBloc>().state;
      if (state is TextBookLoaded) _scrollToActiveItem(state);
    });
  }

  @override
  void dispose() {
    TocExpansionSettings.autoExpand.removeListener(_onAutoExpandChanged);
    _searchDebounce?.cancel();
    searchController.dispose();
    _selectedEntry.dispose();
    super.dispose();
  }

  void _onAutoExpandChanged() {
    if (!mounted) return;
    setState(() => _lastScrolledTocIndex = null);
    final state = context.read<TextBookBloc>().state;
    if (state is TextBookLoaded) _scrollToActiveItem(state);
  }

  /// מחיל את השאילתה בהשהיה, כדי שההקלדה עצמה לא תחכה לסינון.
  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    // ניקוי הוא חזרה לעץ המלא - זול, ואין סיבה להשהות אותו.
    if (value.isEmpty) {
      setState(() {
        _appliedQuery = '';
        _highlightedEntryIndex = null;
      });
      return;
    }
    // רענון מיידי של השדה (כפתור הניקוי) - הסינון עצמו ממתין לטיימר,
    // וה-build בינתיים חוזר לתוצאה הממוטמנת של _appliedQuery.
    setState(() {});
    _searchDebounce = Timer(const Duration(milliseconds: 220), () {
      if (!mounted) return;
      setState(() {
        _appliedQuery = value;
        _highlightedEntryIndex = null;
      });
    });
  }

  /// מזיז את סימון הדפדוף בין תוצאות החיפוש בלי להוציא את הפוקוס מהשדה.
  void _moveHighlight(int delta) {
    final state = context.read<TextBookBloc>().state;
    if (state is! TextBookLoaded) return;
    final display = _displayDataFor(state);
    if (!display.isSearching) return;
    final flat = _flatItemsFor(display);
    if (flat.isEmpty) return;

    final current = _highlightedEntryIndex == null
        ? -1
        : (_flatEntryIndices[_highlightedEntryIndex!] ?? -1);
    final start = current >= 0 ? current : (delta >= 0 ? -1 : flat.length);
    final next = (start + delta).clamp(0, flat.length - 1);
    if (next == current) return;

    final targetIndex = flat[next].entry.index;
    _highlightedEntryIndex = targetIndex;
    _selectedEntry.value = targetIndex;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final current = _displayDataFor(state);
      _scrollEntryIntoView(
        targetIndex,
        display: current,
      );
    });
    // כשהתוצאה כבר מסומנת ממיקום הקריאה, ה-notifier לא מבקש פריים.
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  /// כניסה מהשדה אל העץ: כותרת פעילה שנגללה החוצה חוזרת קודם לתצוגה, אחרת
  /// הפוקוס נופל על השורה הראשונה שבנויה במקרה.
  void _focusTreeFromSearch(NavPanelSearchHost host) {
    final flatIndex = _flatEntryIndices[_selectedEntry.value];
    final isVisible = _virtualPositionsListener.itemPositions.value.any(
      (position) => position.index - 1 == flatIndex,
    );
    if (flatIndex == null ||
        isVisible ||
        !_virtualScrollController.isAttached) {
      host.focusPaneContent();
      return;
    }
    _virtualScrollController.jumpTo(index: flatIndex + 1, alignment: 0.4);
    SchedulerBinding.instance
      ..addPostFrameCallback((_) {
        if (mounted && widget.focusNode.hasFocus) host.focusPaneContent();
      })
      ..ensureVisualUpdate();
  }

  /// גולל את הספר אל השורה של ערך ה-TOC (לחיצה על שורה או אנטר בחיפוש).
  void _navigateToLine(int lineIndex) {
    setState(() {
      _isManuallyScrolling = false;
      _lastScrolledTocIndex = null;
    });
    final state = context.read<TextBookBloc>().state;
    if (state is! TextBookLoaded) {
      return;
    }
    final navigation = widget.lines.scrollToLine(
      lineIndex,
      duration: const Duration(milliseconds: 250),
      curve: Curves.ease,
    );
    unawaited(
      closePaneAfterNavigation(
        navigation: navigation,
        closePane: () {
          if (mounted) widget.closeLeftPaneCallback();
        },
      ),
    );
  }

  /// אנטר בשדה החיפוש: פתיחת התוצאה המסומנת, ובהיעדר סימון — הראשונה.
  void _openHighlightedEntry() {
    final state = context.read<TextBookBloc>().state;
    if (state is! TextBookLoaded) return;
    final display = _displayDataFor(state);
    if (!display.isSearching) return;
    final flat = _flatItemsFor(display);
    if (flat.isEmpty) return;

    final firstMatch = display.headingMatchIndices.isEmpty
        ? flat.first
        : flat.firstWhere(
            (item) => display.headingMatchIndices.contains(item.entry.index),
            orElse: () => flat.first,
          );
    final target = _highlightedEntryIndex ?? firstMatch.entry.index;
    _navigateToLine(target);
  }

  void _ensureParentsOpen(List<TocEntry> entries, int targetIndex) {
    if (!TocExpansionSettings.autoExpand.value) return;
    final path = _pathFromEntry(entries, targetIndex).toList(growable: false);
    if (path.isEmpty) return;

    _collapsedByUser.retainWhere((index) => path.any((e) => e.index == index));
    var changed = false;
    for (final entry in path.reversed) {
      if (entry.children.isNotEmpty &&
          _expanded[entry.index] != true &&
          !_collapsedByUser.contains(entry.index)) {
        _expanded[entry.index] = true;
        changed = true;
      }
    }
    // שורות הענפים שנפתחו צריכות להיבנות לפני שהגלילה מחפשת אותן.
    if (changed) setState(() => _expandedRevision++);
  }

  Iterable<TocEntry> _pathFromEntry(List<TocEntry> roots, int targetIndex) {
    // לתצוגה ללא כותרת הספר יכול להיות נתיב אחר לאותו אינדקס.
    final lookup = _pathsByRoots[roots] ??= TocPathLookup(roots);
    return lookup.fromEntry(targetIndex);
  }

  /// הכותרת של השורה הנבחרת, ובהיעדרה של השורה הגלויה הראשונה.
  int? _activeTocIndex(TextBookLoaded state) {
    final line = state.selectedIndex ?? state.visibleIndices.firstOrNull;
    return line == null
        ? null
        : closestTocEntryIndex(state.tableOfContents, line);
  }

  /// הכותרת שמסמנים עבור [activeIndex]: היא עצמה, וכשהפתיחה האוטומטית כבויה
  /// והיא בתוך ענף סגור — האב הגלוי הקרוב.
  int? _visibleActiveIndex(int? activeIndex, _TocDisplayData display) {
    if (activeIndex == null ||
        display.isSearching ||
        TocExpansionSettings.autoExpand.value) {
      return activeIndex;
    }
    _flatItemsFor(display);
    for (final entry in _pathFromEntry(display.entries, activeIndex)) {
      if (_flatEntryIndices.containsKey(entry.index)) return entry.index;
    }
    return activeIndex;
  }

  // ה-state שנשלח ל-BlocBuilder לא מתעדכן כשמשתנה רק מיקום הקריאה.
  void _syncSelectedEntry() {
    final state = context.read<TextBookBloc>().state;
    if (state is! TextBookLoaded) return;
    _selectedEntry.value =
        _highlightedEntryIndex ??
        _visibleActiveIndex(_activeTocIndex(state), _displayDataFor(state));
  }

  void _scrollToActiveItem(TextBookLoaded state) {
    if (_isManuallyScrolling) return;
    // כשהפאנל סגור הגלילה נכשלת (רוחב 0) אך משבשת את _lastScrolledTocIndex
    // ואז חוסמת את הגלילה האמיתית בפתיחה הבאה.
    if (!state.showLeftPane) return;

    final int? activeIndex = _activeTocIndex(state);

    if (activeIndex == null || activeIndex == _lastScrolledTocIndex) return;

    _ensureParentsOpen(state.tableOfContents, activeIndex);

    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _isManuallyScrolling) return;
      final display = _displayDataFor(state);
      if (_scrollEntryIntoView(
        _visibleActiveIndex(activeIndex, display)!,
        display: display,
      )) {
        _lastScrolledTocIndex = activeIndex;
      }
    });
    // addPostFrameCallback אינו מבקש frame; בלעדיו הגלילה ממתינה עד שמשהו אחר יצייר.
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  /// גולל את הערך אל תוך אזור התצוגה אם אינו גלוי במלואו.
  /// מחזיר אמת כשהערך גלוי או שהגלילה בוצעה, ושקר כשהערך לא נמצא.
  bool _scrollEntryIntoView(
    int targetIndex, {
    required _TocDisplayData display,
  }) {
    if (!_virtualScrollController.isAttached) return false;
    _flatItemsFor(display);
    final flatEntryIndex = _flatEntryIndices[targetIndex];
    if (flatEntryIndex == null) return false;
    // +1: פריט 0 ברשימה הוא הכותרת הראשית.
    final flatIndex = flatEntryIndex + 1;

    final positions = _virtualPositionsListener.itemPositions.value;
    ItemPosition? current;
    for (final p in positions) {
      if (p.index == flatIndex) {
        current = p;
        break;
      }
    }
    // כבר גלוי במלואו - לא גוללים.
    if (current != null &&
        current.itemLeadingEdge >= 0 &&
        current.itemTrailingEdge <= 1) {
      return true;
    }

    // לא גלוי - מביאים לקצה הקרוב (עליון/תחתון), לא למרכז.
    final bool below = current != null
        ? current.itemLeadingEdge >= 1
        : (positions.isNotEmpty &&
              flatIndex >
                  positions
                      .map((p) => p.index)
                      .reduce((a, b) => a > b ? a : b));
    final alignment = below ? 0.85 : 0.0;
    AppMotion.scroll(
      context,
      AppTokens.animPanelSlide,
      animate: (duration) => _virtualScrollController.scrollTo(
        index: flatIndex,
        alignment: alignment,
        duration: duration,
        curve: Curves.easeInOut,
      ),
      jump: () => _virtualScrollController.jumpTo(
        index: flatIndex,
        alignment: alignment,
      ),
    );
    return true;
  }

  _TocDisplayData _displayDataFor(TextBookLoaded state) {
    final tableOfContents = state.tableOfContents;
    final query = _appliedQuery;
    if (!identical(_displaySource, tableOfContents) || _displayQuery != query) {
      final isSearching = query.isNotEmpty;
      final roots = tocRootsBelowTitle(tableOfContents, state.book.title);
      final level = _expandLevel;
      if (!identical(_levelAppliedSource, tableOfContents)) {
        _levelAppliedSource = tableOfContents;
        if (level != null && _expanded.isEmpty) {
          _expanded.addAll(_expansionForLevel(roots, level));
          _expandedRevision++;
        }
      }
      final headingMatchIndices = <int>{};
      final entries = isSearching
          ? filterTocEntriesForSearch(
              roots,
              query,
              headingMatchIndices: headingMatchIndices,
            )
          : roots;
      _displaySource = tableOfContents;
      _displayQuery = query;
      _searchExpanded.clear();
      _displayResult = _TocDisplayData(
        entries,
        isSearching,
        headingMatchIndices,
      );
      _flatDisplay = null;
      _flatResult = null;
      _flatEntryIndices = const {};
      _flatRowIndices = Map<TocEntry, int>.identity();
      _flatExpandedRevision = -1;
    }
    return _displayResult!;
  }

  List<TocFlatItem> _flatItemsFor(_TocDisplayData display) {
    if (!identical(_flatDisplay, display) ||
        _flatExpandedRevision != _expandedRevision) {
      _flatDisplay = display;
      _flatExpandedRevision = _expandedRevision;
      _flatResult = flattenVisibleToc(
        display.entries,
        display.isSearching ? _searchExpanded : _expanded,
        expandByDefault: display.isSearching,
      );
      final flat = _flatResult!;
      final entryIndices = <int, int>{};
      final rowIndices = Map<TocEntry, int>.identity();
      for (var index = 0; index < flat.length; index++) {
        // המיקום ברשימה כולל את כותרת העץ ב-0.
        rowIndices[flat[index].entry] = index + 1;
        // indexWhere החזיר תמיד את המופע הראשון; putIfAbsent משמר זאת גם
        // אם קלט פגום מכיל שני ערכים עם אותו index.
        entryIndices.putIfAbsent(flat[index].entry.index, () => index);
      }
      _flatEntryIndices = entryIndices;
      _flatRowIndices = rowIndices;
    }
    return _flatResult!;
  }

  Widget _buildTocRow(
    TocEntry entry, {
    bool showFullText = false,
    required bool isExpanded,
    bool isGroupStart = false,
    bool isGroupEnd = false,
    HolyNameStyle? holyNameStyle,
  }) {
    void navigateToEntry() {
      // לחיצה בתוצאות החיפוש מעבירה לשם גם את סימון הדפדוף בחיצים.
      if (showFullText) _highlightedEntryIndex = entry.index;
      _navigateToLine(entry.index);
    }

    final text = showFullText ? entry.fullText : entry.text;
    final title = holyNameStyle == null
        ? text
        : replaceHolyNames(text, style: holyNameStyle);
    // רמות ה-TOC מתחילות ב-1, ורמת ההזחה של עץ הניווט מתחילה ב-0.
    final level = (entry.level - 1).clamp(0, 100);

    final hasChildren = entry.children.isNotEmpty;
    void setExpanded(bool expand) => setState(() {
      _expandedRevision++;
      if (showFullText) {
        _searchExpanded[entry.index] = expand;
        return;
      }
      _expanded[entry.index] = expand;
      if (expand) {
        _collapsedByUser.remove(entry.index);
      } else {
        _collapsedByUser.add(entry.index);
      }
    });

    // אותו מופע נשמר כל עוד סימון השורה לא השתנה, ו-Flutter מדלג עליו.
    Widget? tile;
    bool? tileSelected;
    return NavTreeGroupCard(
      isGroupStart: isGroupStart,
      isGroupEnd: isGroupEnd,
      child: ValueListenableBuilder<int?>(
        valueListenable: _selectedEntry,
        builder: (context, selectedIndex, _) {
          final selected = selectedIndex == entry.index;
          if (tile != null && tileSelected == selected) return tile!;
          tileSelected = selected;
          // הלחיצה תמיד מנווטת, ובשורה עם ילדים גם פותחת או סוגרת.
          final toggleOnTap = hasChildren && !showFullText;
          return tile = AppContextMenuRegion(
            menuBuilder: (context, _) {
              final state = context.read<TextBookBloc>().state;
              if (state is! TextBookLoaded) return const [];
              return buildTocOpenMenuEntries(
                context,
                book: state.book,
                index: entry.index,
              );
            },
            child: NavTreeTile.heading(
              title: title,
              titleTooltipTriggerMode: TooltipTriggerMode.manual,
              // בחיפוש הפוקוס נשאר בשדה, והחיצים מדפדפים משם.
              focusOnTap: !showFullText,
              level: level,
              isSelected: selected,
              isExpanded: isExpanded,
              hasChildren: hasChildren,
              onTap: () {
                if (toggleOnTap) setExpanded(!isExpanded);
                navigateToEntry();
              },
              onToggleExpand: hasChildren
                  ? () => setExpanded(!isExpanded)
                  : null,
            ),
          );
        },
      ),
    );
  }

  Map<int, bool> _expansionForLevel(List<TocEntry> roots, int level) =>
      level == TocExpansionSettings.expandAll
      ? expandedTocExpansion(roots)
      : tocExpansionToDepth(roots, level);

  static const int _autoExpandMenuValue = -1;

  /// תפריט ההרחבה והכיווץ (#3236), או null כשאין בעץ ענף שאפשר לכווץ.
  /// מוצג בכותרת העץ, וצף כשהכותרת נגללה מחוץ לתחום (#4607).
  Widget? _buildExpandMenu(_TocDisplayData display) {
    if (display.isSearching) return null;
    if (!identical(_collapsedSource, display.entries)) {
      _collapsedSource = display.entries;
      _collapsedExpansion = collapsedTocExpansion(display.entries);
      _treeDepth = tocTreeDepth(display.entries);
    }
    if (!_collapsedExpansion.containsValue(false)) return null;

    final isCollapsed = isTocCollapsed(
      _flatItemsFor(display),
      _collapsedExpansion,
    );
    final autoExpand = TocExpansionSettings.autoExpand.value;
    return AppPopupMenuButton<int>(
      tooltip: context.settingsText('הרחבה וכיווץ של הכותרות'),
      icon: Icon(
        isCollapsed
            ? NavTreeCollapseAllButton.expandIcon
            : NavTreeCollapseAllButton.collapseIcon,
        size: AppTokens.iconSM,
      ),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 28, height: 28),
      initialValue: _expandLevel,
      entries: [
        AppMenuEntry(value: 1, label: context.settingsText('כווץ הכל')),
        for (var level = 2; level < _treeDepth && level <= 5; level++)
          AppMenuEntry(
            value: level,
            label: context.settingsText(switch (level) {
              2 => 'הצג שתי רמות של כותרות',
              3 => 'הצג שלוש רמות של כותרות',
              4 => 'הצג ארבע רמות של כותרות',
              _ => 'הצג חמש רמות של כותרות',
            }),
          ),
        AppMenuEntry(
          value: TocExpansionSettings.expandAll,
          label: context.settingsText('הרחב הכל'),
        ),
        AppMenuEntry(
          value: _autoExpandMenuValue,
          label: context.settingsText('פתיחה אוטומטית לפי מיקום הקריאה'),
          trailing: autoExpand
              ? const Icon(
                  FluentIcons.checkmark_24_regular,
                  size: AppTokens.iconSM,
                )
              : null,
        ),
      ],
      onSelected: (value) {
        if (value == _autoExpandMenuValue) {
          unawaited(TocExpansionSettings.saveAutoExpand(!autoExpand));
          return;
        }
        setState(() {
          if (_virtualScrollController.isAttached) {
            _virtualScrollController.jumpTo(index: 0);
          }
          _collapsedByUser.clear();
          _expanded
            ..clear()
            ..addAll(_expansionForLevel(display.entries, value));
          _expandedRevision++;
          _expandLevel = value;
        });
        unawaited(TocExpansionSettings.saveLevel(value));
      },
    );
  }

  /// כותרת העץ עם תפריט ההרחבה ([_buildExpandMenu]) ואייקון החיפוש.
  Widget _buildTreeHeader(String title, _TocDisplayData display) {
    return NavTreeHeader(
      title: title,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [?_buildExpandMenu(display), const NavPanelSearchToggle()],
      ),
    );
  }

  /// בונה רשימה וירטואלית מהעץ השטוח והממוטמן.
  Widget _buildVirtualizedTocList(
    List<TocFlatItem> flat, {
    required bool isSearching,
    required String title,
    required _TocDisplayData display,
    HolyNameStyle? holyNameStyle,
  }) {
    return ScrollablePositionedList.builder(
      itemScrollController: _virtualScrollController,
      itemPositionsListener: _virtualPositionsListener,
      // +1 עבור הכותרת הראשית, שנגללת עם הרשימה (פריט 0).
      itemCount: flat.length + 1,
      findChildIndexCallback: (key) => key == const ValueKey('toc-tree-header')
          ? 0
          : key is ObjectKey
          ? _flatRowIndices[key.value]
          : null,
      itemBuilder: (context, index) {
        if (index == 0) {
          return KeyedSubtree(
            key: const ValueKey('toc-tree-header'),
            child: _buildTreeHeader(
              holyNameStyle == null
                  ? title
                  : replaceHolyNames(title, style: holyNameStyle),
              display,
            ),
          );
        }
        final item = flat[index - 1];
        return KeyedSubtree(
          key: ObjectKey(item.entry),
          child: _buildTocRow(
            item.entry,
            showFullText: isSearching,
            isExpanded: item.isExpanded,
            isGroupStart: index == 1,
            isGroupEnd: index == flat.length,
            holyNameStyle: holyNameStyle,
          ),
        );
      },
      padding: kNavTreeListPadding,
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return BlocListener<TextBookBloc, TextBookState>(
      listenWhen: (previous, current) {
        if (current is! TextBookLoaded) return false;
        if (previous is! TextBookLoaded) return true;

        // הפעל רק אם האינדקס הנבחר או האינדקס הנראה השתנו
        final prevVisibleIndex = previous.visibleIndices.isNotEmpty
            ? previous.visibleIndices.first
            : -1;
        final currVisibleIndex = current.visibleIndices.isNotEmpty
            ? current.visibleIndices.first
            : -1;

        return previous.selectedIndex != current.selectedIndex ||
            prevVisibleIndex != currVisibleIndex ||
            previous.showLeftPane != current.showLeftPane;
      },
      listener: (context, state) {
        if (state is TextBookLoaded) {
          _scrollToActiveItem(state);
          _syncSelectedEntry();
        }
      },
      child: BlocBuilder<TextBookBloc, TextBookState>(
        // build רק כשהעץ משתנה: בניית העץ בכל שורה של גלילה יוצרת frames
        // ארוכים בספרים עם אלפי כותרות. הכותרת הפעילה מתעדכנת ב-listener.
        buildWhen: (previous, current) {
          if (current is! TextBookLoaded) return true;
          if (previous is! TextBookLoaded) return true;
          return !identical(
                previous.tableOfContents,
                current.tableOfContents,
              ) ||
              previous.bodyDisplayProfile.holyName !=
                  current.bodyDisplayProfile.holyName;
        },
        builder: (context, state) {
          if (state is! TextBookLoaded) return const Center();
          final display = _displayDataFor(state);
          _syncSelectedEntry();
          final expandMenu = _buildExpandMenu(display);

          final searchHost = NavPanelSearchScope.hostOf(context);
          final focusTree = searchHost == null
              ? null
              : () => _focusTreeFromSearch(searchHost);
          final delegate = NavPanelSearchDelegate(
            controller: searchController,
            hintText: NavPanelSearchDelegate.headingsHint,
            icon: OtzariaIcons.search_in_titles_24_regular,
            focusNode: widget.focusNode,
            onChanged: _onSearchChanged,
            onSubmitted: (_) {
              _openHighlightedEntry();
              widget.focusNode.requestFocus();
            },
            onClear: () => _onSearchChanged(''),
            onArrowDown: display.isSearching
                ? () => _moveHighlight(1)
                : focusTree,
            onArrowUp: display.isSearching
                ? () => _moveHighlight(-1)
                : focusTree,
          );
          return NavPanelCollapsibleSearch(
            delegate: delegate,
            presentation: NavPanelSearchPresentation.persistent,
            floatingActions: [?expandMenu],
            child: display.isSearching && display.entries.isEmpty
                ? const OtzariaEmptyState(
                    isCompact: true,
                    icon: OtzariaIcons.search_in_titles_24_regular,
                    title: 'לא נמצאו תוצאות',
                  )
                : NotificationListener<ScrollNotification>(
                    onNotification: (notification) {
                      if (notification is ScrollStartNotification &&
                          notification.dragDetails != null) {
                        _isManuallyScrolling = true;
                      } else if (notification is ScrollEndNotification) {
                        _isManuallyScrolling = false;
                      }
                      return false;
                    },
                    child: NavTreeFocusGroup(
                      child: _buildVirtualizedTocList(
                        _flatItemsFor(display),
                        isSearching: display.isSearching,
                        title: state.book.title,
                        display: display,
                        holyNameStyle: state.bodyDisplayProfile.holyName.style,
                      ),
                    ),
                  ),
          );
        },
      ),
    );
  }
}
