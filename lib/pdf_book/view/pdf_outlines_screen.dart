import 'dart:async';

import 'package:otzaria/book_common/utils/toc_open_menu.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/pdf_book/utils/pdf_outline_page_lookup.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:flutter/scheduler.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart';
import 'package:otzaria/search/utils/find_match_utils.dart';
import 'package:otzaria/widgets/navigation/nav_panel_search.dart';
import 'package:otzaria/widgets/navigation/nav_tree_collapse_all_button.dart';
import 'package:otzaria/theme/app_motion.dart';
import 'package:otzaria/theme/app_tokens.dart';

typedef PdfOutlineSearchEntry = ({
  PdfOutlineNode node,
  int level,
  String normalizedTitle,
});

typedef _OutlineRow = ({PdfOutlineNode node, int level, bool isExpanded});

/// כל צמתי העץ בסדר התצוגה, עם הכותרת מנורמלת כמו באיתור (בלי ניקוד וגרשיים).
@visibleForTesting
List<PdfOutlineSearchEntry> flattenPdfOutlineForSearch(
  List<PdfOutlineNode> outline,
) {
  final entries = <PdfOutlineSearchEntry>[];
  void walk(List<PdfOutlineNode> nodes, int level) {
    for (final node in nodes) {
      final title = normalizeFindText(node.title);
      entries.add((node: node, level: level, normalizedTitle: title));
      walk(node.children, level + 1);
    }
  }

  walk(outline, 0);
  return entries;
}

@visibleForTesting
List<PdfOutlineSearchEntry> filterPdfOutline(
  List<PdfOutlineSearchEntry> entries,
  String rawQuery,
) {
  final normalizedQuery = normalizeFindText(rawQuery);
  if (normalizedQuery.isEmpty) return entries;
  // הנרמול מוחק "." ו-":", ולכן "ב." היה תואם כל כותרת עם האות ב ו"קיא:"
  // היה שווה ל"קיא.". שאילתה שמסתיימת בסימן עמוד מחפשת את הדף כמילה שלמה.
  final amud = _amudMark(rawQuery);
  final dafStart = normalizedQuery.lastIndexOf(' ') + 1;
  final daf = amud == null ? null : normalizedQuery.substring(dafStart);
  final exact = <PdfOutlineSearchEntry>[];
  final exactUnmarked = <PdfOutlineSearchEntry>[];
  final prefix = <PdfOutlineSearchEntry>[];
  final prefixUnmarked = <PdfOutlineSearchEntry>[];
  final contains = <PdfOutlineSearchEntry>[];
  final containsUnmarked = <PdfOutlineSearchEntry>[];
  for (final entry in entries) {
    final title = entry.normalizedTitle;
    final firstMatch = title.indexOf(normalizedQuery);
    final rank = title == normalizedQuery
        ? 0
        : firstMatch == 0
        ? 1
        : firstMatch > 0
        ? 2
        : -1;
    if (rank < 0) continue;
    final dafMatch = daf == null
        ? (matches: true, marked: false)
        : _titleDafMatch(
            entry.node.title,
            title,
            normalizedQuery,
            firstMatch,
            daf,
            dafStart,
            amud!,
          );
    if (!dafMatch.matches) continue;
    final prefersMarked = amud != null && dafMatch.marked;
    switch (rank) {
      case 0:
        (prefersMarked ? exact : exactUnmarked).add(entry);
      case 1:
        (prefersMarked ? prefix : prefixUnmarked).add(entry);
      default:
        (prefersMarked ? contains : containsUnmarked).add(entry);
    }
  }
  // מדויק, תחילית ואז הכלה. סימן עמוד תואם קודם באותה דרגה.
  return [
    ...exact,
    ...exactUnmarked,
    ...prefix,
    ...prefixUnmarked,
    ...contains,
    ...containsUnmarked,
  ];
}

String? _amudMark(String text) {
  final trimmed = text.trimRight();
  if (trimmed.endsWith('.')) return '.';
  if (trimmed.endsWith(':')) return ':';
  return null;
}

/// האם יש בכותרת מילה שהיא הדף [daf], בלי סימן עמוד או עם הסימן [amud].
({bool matches, bool marked}) _titleDafMatch(
  String rawTitle,
  String normalizedTitle,
  String normalizedQuery,
  int firstMatch,
  String daf,
  int dafStart,
  String amud,
) {
  final matches = <int>{};
  for (var start = firstMatch; start >= 0;) {
    matches.add(start + dafStart);
    start = normalizedTitle.indexOf(normalizedQuery, start + 1);
  }
  var normalizedOffset = 0;
  var hasWord = false;
  var unmarked = false;
  for (final word in rawTitle.split(_whitespace)) {
    final normalizedWord = normalizeFindText(word);
    if (normalizedWord.isEmpty) continue;
    if (hasWord) normalizedOffset++;
    hasWord = true;
    final dafOffset = normalizedWord.length - daf.length;
    if (normalizedWord.endsWith(daf) &&
        (dafOffset == 0 || normalizedWord[dafOffset - 1] == ' ') &&
        matches.contains(normalizedOffset + dafOffset)) {
      final mark = _amudMark(word.replaceFirst(_closingPunctuation, ''));
      if (mark == amud) return (matches: true, marked: true);
      if (mark == null) unmarked = true;
    }
    normalizedOffset += normalizedWord.length;
  }
  return (matches: unmarked, marked: false);
}

final RegExp _whitespace = RegExp(r'\s+');
final RegExp _closingPunctuation = RegExp(r'''[)\]}"'׳״”’»›]+$''');

class OutlineView extends StatefulWidget {
  const OutlineView({
    super.key,
    required this.outline,
    required this.controller,
    required this.focusNode,
    this.title,
    this.book,
    this.isPaneOpen = true,
    this.onNavigateToPage,
  });

  final List<PdfOutlineNode>? outline;
  final PdfViewerController controller;
  final FocusNode focusNode;

  /// כותרת ראשית מעל הרשימה (שם הספר).
  final String? title;

  /// הספר שאליו שייכים היעדים, לפתיחה עצמאית בכרטיסייה או בחלון.
  final PdfBook? book;

  /// האם הפאנל הצדדי פתוח. כשהוא סגור אין לגלול (הגלילה נכשלת ומשבשת
  /// את ה-guard), וברגע הפתיחה יש לגלול למיקום הנוכחי.
  final bool isPaneOpen;
  final Future<void> Function(int pageNumber)? onNavigateToPage;

  @override
  State<OutlineView> createState() => _OutlineViewState();
}

class _OutlineViewState extends State<OutlineView>
    with AutomaticKeepAliveClientMixin {
  static const _headerKey = ValueKey('pdf-outline-header');

  // גובה שורה טיפוסי; משמש רק להערכת פס הגלילה לשורות שטרם נמדדו.
  static const double _estimatedRowExtent = 44;

  final TextEditingController searchController = TextEditingController();

  final ScrollController _tocScrollController = ScrollController();
  final ListController _listController = ListController();
  final FocusNode _entryFocusNode = FocusNode(debugLabel: 'PDF outline entry');
  late final _OutlineFocusPolicy _focusPolicy = _OutlineFocusPolicy(
    _entryFocusNode,
    () => widget.isPaneOpen && _rowIndices.containsKey(_activeNode),
  );
  bool _isManuallyScrolling = false;
  int? _lastScrolledPage;
  PdfOutlinePageLookup? _pageLookup;

  /// הסעיף שהעמוד הנוכחי נמצא בו — גם כשהעמוד אינו תחילת סעיף.
  PdfOutlineNode? _activeNode;

  /// הערך שהשרשרת שלו כבר טופלה ב-[_ensureParentsOpen].
  PdfOutlineNode? _chainEntry;

  // מעבר עמוד מחליף רק את הסימון; דגל לכל צומת בונה מחדש שתי שורות ולא את כל העץ.
  final Map<PdfOutlineNode, ValueNotifier<bool>> _selected = {};
  final Map<PdfOutlineNode, bool> _expanded = {};
  int _expandedRevision = 0;

  // הסינון רץ בכל הקשה ובכל מעבר עמוד, ולכן הכותרות מנורמלות פעם אחת לעץ.
  List<PdfOutlineNode>? _searchEntriesSource;
  List<PdfOutlineSearchEntry> _searchEntries = const [];

  // השורות הגלויות משתנות רק עם העץ, השאילתה או מצב ההרחבה.
  List<PdfOutlineNode>? _rowsSource;
  String? _rowsQuery;
  int _rowsRevision = -1;
  List<_OutlineRow> _rows = const [];
  Map<PdfOutlineNode, int> _rowIndices = Map.identity();

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    // ה-listener נורה רק על שינוי ב-controller; אם הוא כבר מוכן בעת
    // פתיחת הפאנל, יש לגלול ראשונית למיקום הנוכחי.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scrollToActiveItem();
    });
  }

  @override
  void didUpdateWidget(covariant OutlineView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
    }
    final outlineChanged = !identical(oldWidget.outline, widget.outline);
    if (outlineChanged) _pageLookup = null;
    if (outlineChanged || (!oldWidget.isPaneOpen && widget.isPaneOpen)) {
      _lastScrolledPage = null;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollToActiveItem();
      });
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    for (final notifier in _selected.values) {
      notifier.dispose();
    }
    _entryFocusNode.dispose();
    _listController.dispose();
    _tocScrollController.dispose();
    searchController.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (mounted) {
      _scrollToActiveItem();
    }
  }

  void _setActiveNode(PdfOutlineNode? node) {
    if (identical(node, _activeNode)) return;
    _selected[_activeNode]?.value = false;
    _activeNode = node;
    _selected[node]?.value = true;
  }

  void _ensureParentsOpen(List<PdfOutlineNode> path) {
    bool needsExpansion(PdfOutlineNode node) =>
        node.children.isNotEmpty && _expanded[node] != true;

    // השרשרת נפתחת רק כשהערך הפעיל התחלף, בכל עומק; דפדוף בתוך אותו ערך
    // שומר על מה שהמשתמש כיווץ. לא לפי [_activeNode]: בגרירת הרשימה ההדגשה
    // זזה בלי לפתוח, והשרשרת צריכה להיפתח בדפדוף הבא.
    final sameEntry = identical(path.firstOrNull, _chainEntry);
    _chainEntry = path.firstOrNull;
    if (path.length < 2 || sameEntry || !path.any(needsExpansion)) {
      return;
    }
    setState(() {
      for (final node in path.where(needsExpansion)) {
        _expanded[node] = true;
      }
      _expandedRevision++;
    });
  }

  void _scrollToActiveItem() {
    if (!widget.isPaneOpen || !widget.controller.isReady) return;

    final currentPage = widget.controller.pageNumber;
    if (currentPage == _lastScrolledPage) return;

    final outline = widget.outline;
    final path = outline != null && currentPage != null
        ? (_pageLookup ??= PdfOutlinePageLookup(outline)).pathAt(currentPage)
        : const <PdfOutlineNode>[];
    final activeNode = path.firstOrNull;

    // בגלילה ידנית רק ההדגשה מתעדכנת; הגלילה האוטומטית תחכה לסיומה.
    if (_isManuallyScrolling) {
      _setActiveNode(activeNode);
      return;
    }

    // עדכוני קונטרולר נוספים באותו עמוד אינם מפעילים גלילה חוזרת.
    _lastScrolledPage = currentPage;
    _ensureParentsOpen(path);
    _setActiveNode(activeNode);
    // בלי setState ייתכן שאין פריים מתוזמן, והגלילה שלמטה הייתה ממתינה לו.
    SchedulerBinding.instance.ensureVisualUpdate();
    if (activeNode == null) return;

    // נחכה פריים אחד כדי שהשורות שנפתחו ייכנסו לרשימה.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _isManuallyScrolling || !_listController.isAttached) {
        return;
      }
      int? targetIndex() {
        if (!mounted ||
            !widget.isPaneOpen ||
            _isManuallyScrolling ||
            !identical(widget.outline, outline) ||
            !identical(_activeNode, activeNode)) {
          return null;
        }
        final rowIndex = _rowIndices[activeNode];
        // +1: פריט 0 ברשימה הוא הכותרת.
        return rowIndex == null ? null : rowIndex + 1;
      }

      final index = targetIndex();
      if (index == null) return;
      AppMotion.scroll(
        context,
        AppTokens.animPanelSlide,
        animate: (duration) => _listController.animateToItem(
          index: targetIndex,
          scrollController: _tocScrollController,
          alignment: 0.5,
          duration: (_) => duration,
          curve: (_) => Curves.easeInOut,
        ),
        jump: () => _listController.jumpToItem(
          index: index,
          scrollController: _tocScrollController,
          alignment: 0.5,
        ),
      );
    });
  }

  /// השורות הגלויות לפי [_expanded]. בהיעדר הכרעה פתוחים צמתי השורש ושרשרת
  /// הילד הראשון; בסינון כל התאמה מוצגת עם צאצאיה הפתוחים.
  List<_OutlineRow> _visibleRows(List<PdfOutlineNode> outline, String query) {
    if (identical(_rowsSource, outline) &&
        _rowsQuery == query &&
        _rowsRevision == _expandedRevision) {
      return _rows;
    }
    final rows = <_OutlineRow>[];
    void add(PdfOutlineNode node, int level, bool isFirstChild) {
      final isExpanded = _expanded[node] ?? (level == 0 || isFirstChild);
      rows.add((node: node, level: level, isExpanded: isExpanded));
      if (!isExpanded) return;
      final children = node.children;
      for (var i = 0; i < children.length; i++) {
        add(children[i], level + 1, isFirstChild && i == 0);
      }
    }

    if (query.isEmpty) {
      for (var i = 0; i < outline.length; i++) {
        add(outline[i], 0, i == 0);
      }
    } else {
      if (!identical(_searchEntriesSource, outline)) {
        _searchEntriesSource = outline;
        _searchEntries = flattenPdfOutlineForSearch(outline);
      }
      for (final entry in filterPdfOutline(_searchEntries, query)) {
        add(entry.node, entry.level, false);
      }
    }

    final indices = Map<PdfOutlineNode, int>.identity();
    for (var i = 0; i < rows.length; i++) {
      indices.putIfAbsent(rows[i].node, () => i);
    }
    _rowsSource = outline;
    _rowsQuery = query;
    _rowsRevision = _expandedRevision;
    _rows = rows;
    _rowIndices = indices;
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final outline = widget.outline;
    if (outline == null || outline.isEmpty) {
      return const OtzariaEmptyState(
        isCompact: true,
        icon: OtzariaIcons.text_bullet_list_tree_24_regular,
        title: 'אין תוכן עניינים',
      );
    }

    final delegate = NavPanelSearchDelegate(
      controller: searchController,
      hintText: 'חיפוש סימניה...',
      icon: OtzariaIcons.search_in_bookmarks_24_regular,
      focusNode: widget.focusNode,
      onChanged: (value) => setState(() {}),
      onSubmitted: (_) {
        _openFirstMatch(outline);
        widget.focusNode.requestFocus();
      },
      onClear: () => setState(() {}),
    );

    return NavPanelCollapsibleSearch(
      delegate: delegate,
      presentation: NavPanelSearchPresentation.persistent,
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification is ScrollStartNotification &&
              notification.dragDetails != null) {
            _isManuallyScrolling = true;
          } else if (notification is ScrollEndNotification) {
            _isManuallyScrolling = false;
          }
          return false;
        },
        child: _buildOutlineList(outline, searchController.text),
      ),
    );
  }

  Widget _buildOutlineList(List<PdfOutlineNode> outline, String query) {
    final rows = _visibleRows(outline, query);
    // בסינון צומת עשוי להופיע פעמיים (כהתאמה וכצאצא של התאמה), ולכן בלי מפתח.
    final keyRows = query.isEmpty;
    return NavTreeFocusGroup(
      child: FocusTraversalGroup(
        policy: _focusPolicy,
        child: Stack(
          children: [
            FocusTraversalOrder(
              order: const NumericFocusOrder(-2),
              child: Focus(
                focusNode: _entryFocusNode,
                includeSemantics: false,
                onFocusChange: _revealFocusedEntry,
                child: const SizedBox.shrink(),
              ),
            ),
            SuperListView.builder(
              controller: _tocScrollController,
              listController: _listController,
              extentEstimation: (_, _) => _estimatedRowExtent,
              padding: kNavTreeListPadding,
              itemCount: rows.length + 1,
              findChildIndexCallback: (key) {
                if (key == _headerKey) return 0;
                if (!keyRows || key is! ObjectKey) return null;
                final index = _rowIndices[key.value];
                return index == null ? null : index + 1;
              },
              itemBuilder: (context, index) {
                if (index == 0) {
                  return KeyedSubtree(
                    key: _headerKey,
                    child: NavTreeHeader(
                      title: widget.title ?? '',
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ?_buildCollapseAllButton(outline, rows, query),
                          const NavPanelSearchToggle(),
                        ],
                      ),
                    ),
                  );
                }
                final row = _buildOutlineRow(
                  rows[index - 1],
                  isGroupStart: index == 1,
                  isGroupEnd: index == rows.length,
                );
                return keyRows
                    ? KeyedSubtree(
                        key: ObjectKey(rows[index - 1].node),
                        child: row,
                      )
                    : row;
              },
            ),
          ],
        ),
      ),
    );
  }

  /// "כווץ הכל" / "הרחב הכל" כמו בעצי הטקסט והחיפוש (#3103): רק כשיש בעץ
  /// ענף, ולא בזמן סינון.
  Widget? _buildCollapseAllButton(
    List<PdfOutlineNode> outline,
    List<_OutlineRow> rows,
    String query,
  ) {
    if (query.isNotEmpty || !outline.any((n) => n.children.isNotEmpty)) {
      return null;
    }
    void setAll(bool expanded) {
      void visit(PdfOutlineNode node) {
        if (node.children.isEmpty) return;
        _expanded[node] = expanded;
        for (final child in node.children) {
          visit(child);
        }
      }

      setState(() {
        for (final node in outline) {
          visit(node);
        }
        _expandedRevision++;
      });
    }

    return NavTreeCollapseAllButton(
      isCollapsed: !rows.any((r) => r.isExpanded && r.node.children.isNotEmpty),
      onCollapseAll: () => setAll(false),
      onExpandAll: () => setAll(true),
    );
  }

  void _revealFocusedEntry(bool hasFocus) {
    if (!hasFocus) return;
    final node = _activeNode;
    final outline = widget.outline;
    final index = _rowIndices[node];
    if (!widget.isPaneOpen || index == null || !_listController.isAttached) {
      _entryFocusNode.nextFocus();
      return;
    }
    _listController.jumpToItem(
      index: index + 1,
      scrollController: _tocScrollController,
      alignment: 0.5,
    );
    SchedulerBinding.instance.ensureVisualUpdate();
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_entryFocusNode.hasFocus) return;
      if (!widget.isPaneOpen || !identical(widget.outline, outline)) {
        _entryFocusNode.unfocus();
        return;
      }
      if (!identical(_activeNode, node) || _rowIndices[node] != index) {
        _revealFocusedEntry(true);
        return;
      }
      final target = _focusPolicy.selectedTarget;
      if (target == null) {
        _entryFocusNode.nextFocus();
      } else {
        target.requestFocus();
      }
    });
  }

  Future<void> _navigateToEntry(PdfOutlineNode node) async {
    _entryFocusNode.unfocus();
    _isManuallyScrolling = false;
    _lastScrolledPage = null;
    final targetPage = node.dest?.pageNumber;
    if (targetPage == null) {
      return;
    }

    final onNavigateToPage = widget.onNavigateToPage;
    if (onNavigateToPage != null) {
      await onNavigateToPage(targetPage);
      return;
    }

    await widget.controller.goToPage(pageNumber: targetPage);
  }

  /// Enter בשדה פותח את ההתאמה הראשונה, כמו בתוכן העניינים של ספר טקסט.
  void _openFirstMatch(List<PdfOutlineNode> outline) {
    final query = searchController.text;
    if (query.isEmpty) return;
    final match = _visibleRows(
      outline,
      query,
    ).where((row) => row.node.dest?.pageNumber != null).firstOrNull;
    if (match != null) unawaited(_navigateToEntry(match.node));
  }

  Widget _buildOutlineRow(
    _OutlineRow row, {
    required bool isGroupStart,
    required bool isGroupEnd,
  }) {
    final node = row.node;
    final selected = _selected.putIfAbsent(
      node,
      () => ValueNotifier(identical(node, _activeNode)),
    );
    final hasChildren = node.children.isNotEmpty;
    final isExpanded = row.isExpanded;
    final book = widget.book;
    final targetPage = node.dest?.pageNumber;

    final tile = NavTreeGroupCard(
      isGroupStart: isGroupStart,
      isGroupEnd: isGroupEnd,
      child: ValueListenableBuilder<bool>(
        valueListenable: selected,
        builder: (context, isSelected, _) => NavTreeTile.heading(
          title: node.title,
          titleTooltipTriggerMode: book != null && targetPage != null
              ? TooltipTriggerMode.manual
              : null,
          level: row.level,
          isSelected: isSelected,
          isExpanded: isExpanded,
          hasChildren: hasChildren,
          onTap: () => _navigateToEntry(node),
          onToggleExpand: hasChildren
              ? () {
                  _entryFocusNode.unfocus();
                  setState(() {
                    _expanded[node] = !isExpanded;
                    _expandedRevision++;
                  });
                }
              : null,
        ),
      ),
    );
    if (book == null || targetPage == null) return tile;
    return AppContextMenuRegion(
      menuBuilder: (context, _) => buildTocOpenMenuEntries(
        context,
        book: book,
        index: targetPage,
      ),
      child: tile,
    );
  }
}

bool _isSelectedOutlineFocus(FocusNode node) =>
    node.context?.findAncestorWidgetOfExactType<NavTreeTile>()?.isSelected ==
    true;

class _OutlineFocusPolicy extends OrderedTraversalPolicy {
  _OutlineFocusPolicy(this.entryNode, this.hasActiveRow);

  final FocusNode entryNode;
  final bool Function() hasActiveRow;

  FocusNode? get selectedTarget {
    final targets = super.sortDescendants(
      entryNode.parent!.traversalDescendants.where(_isSelectedOutlineFocus),
      entryNode,
    );
    return targets.isEmpty ? null : targets.first;
  }

  @override
  Iterable<FocusNode> sortDescendants(
    Iterable<FocusNode> descendants,
    FocusNode currentNode,
  ) {
    final nodes = descendants.toList();
    final needsEntry = hasActiveRow() && !nodes.any(_isSelectedOutlineFocus);
    return super.sortDescendants(
      nodes.where(
        (node) => node != entryNode || needsEntry || node == currentNode,
      ),
      currentNode,
    );
  }

  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction) {
    // נקודת הכניסה היא יעד Tab בלבד; החיצים ממשיכים בין השורות הגלויות.
    entryNode.skipTraversal = true;
    try {
      return super.inDirection(currentNode, direction);
    } finally {
      entryNode.skipTraversal = false;
    }
  }
}
