import 'package:otzaria/utils/navigation/book_opening_policy.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/messages/text_book_messages.dart';

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/repository/text_book_repository.dart'
    show BookContentRange;
import 'package:otzaria/migration/models/alt_toc_entry.dart';
import 'package:otzaria/migration/models/alt_toc_structure.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/search/utils/find_match_utils.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/dibburim_structure.dart';
import 'package:otzaria/text_book/utils/inline_section_markers.dart';
import 'package:otzaria/text_book/utils/inline_section_marks_loader.dart';
import 'package:otzaria/text_book/utils/reading_segment_navigation.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show HolyNameStyle, replaceHolyNames;
import 'package:otzaria/text_book/utils/section_search_utils.dart'
    show bracketMarkerFractionInLine;
import 'package:otzaria/widgets/navigation/nav_panel_search.dart';
import 'package:otzaria/widgets/navigation/nav_tree_collapse_all_button.dart';
import 'package:positioned_sliver_list/positioned_list.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/theme/app_motion.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/user_content_import/services/user_import_parser.dart';

/// "הלכות וסימנים" (`SimanNames`) ראשון — המבנה הראשון המתאים למיקום הוא
/// שנפתח מעצמו; שאר המבנים בסדר המסד.
List<AltTocStructure> sidebarStructureOrder(List<AltTocStructure> structures) =>
    [
      ...structures.where((s) => s.key == 'SimanNames'),
      ...structures.where((s) => s.key != 'SimanNames'),
    ];

final Expando<String> _matchTextCache = Expando<String>();

/// הטקסט המנורמל של [entry] לאיתור. אינו תלוי בשאילתה, ולכן נשמר בין הקשות.
@visibleForTesting
String altTocEntryMatchText(AltTocEntry entry) =>
    _matchTextCache[entry] ??= normalizeFindText(entry.text ?? '');

class AltTocSidebarView extends StatefulWidget {
  final TextBook book;

  /// נקרא אחרי מעבר לשורה; ההורה סוגר את החלונית רק כשהיא מכסה את התוכן.
  final void Function() closeLeftPaneCallback;
  final LineScrollController lines;

  /// פוקוס-נוד לשדה החיפוש של הכותרות, מנוהל ע"י המסך האב כדי לאפשר
  /// פוקוס אוטומטי בפתיחת הפאנל ובמעבר ללשונית 'כותרות'.
  final FocusNode? focusNode;

  /// דיבורי-המתחיל של הספר (`lineIndex` → טקסט). כשאינם ריקים נוסף מבנה
  /// מסונתז "דיבורי המתחיל" שבו הם עלים תחת כותרות [tableOfContents].
  final Map<int, String> dibburim;
  final List<TocEntry> tableOfContents;

  const AltTocSidebarView({
    super.key,
    required this.book,
    required this.closeLeftPaneCallback,
    required this.lines,
    this.focusNode,
    this.dibburim = const {},
    this.tableOfContents = const [],
  });

  @override
  State<AltTocSidebarView> createState() => _AltTocSidebarViewState();
}

class _AltTocTree {
  final roots = <AltTocEntry>[];
  final _childrenByParent = <int, List<AltTocEntry>>{};
  final _parentByChild = <int, int>{};

  _AltTocTree(List<AltTocEntry> entries) {
    for (final entry in entries) {
      final parentId = entry.parentId;
      if (parentId == null) {
        roots.add(entry);
      } else {
        _childrenByParent.putIfAbsent(parentId, () => []).add(entry);
        _parentByChild[entry.id] = parentId;
      }
    }
  }

  List<AltTocEntry> childrenOf(int id) => _childrenByParent[id] ?? const [];

  int? parentOf(int id) => _parentByChild[id];

  late final entriesInOrder = _flatten();

  late final branchIds = [
    for (final entry in entriesInOrder)
      if (_childrenByParent.containsKey(entry.id)) entry.id,
  ];

  late final _entriesById = _indexEntries();

  AltTocEntry? entryById(int id) => _entriesById[id];

  List<AltTocEntry> _flatten() {
    final entries = <AltTocEntry>[];
    void visit(AltTocEntry entry) {
      entries.add(entry);
      childrenOf(entry.id).forEach(visit);
    }

    roots.forEach(visit);
    return entries;
  }

  Map<int, AltTocEntry> _indexEntries() {
    final byId = <int, AltTocEntry>{};
    for (final entry in entriesInOrder) {
      byId.putIfAbsent(entry.id, () => entry);
    }
    return byId;
  }
}

class _AltTocSidebarViewState extends State<AltTocSidebarView>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  final ScrollController _sidebarScrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();
  final Map<int, GlobalKey> _itemKeys = {};
  // כותרת ראשית -> מיקומה ברשימה, מהבנייה האחרונה ([_buildRows]).
  final Map<int, int> _rootRows = {};
  bool _isManuallyScrolling = false;

  // דפדוף בחיצים בין תוצאות החיפוש בלי לעזוב את שדה הטקסט (כמו ב"איתור").
  // הערך הוא מיקום ברשימת התוצאות; מתאפס בכל שינוי שאילתה.
  int? _highlightedMatchPos;
  final ItemScrollController _searchScrollController = ItemScrollController();
  // הרשימה עצמה מגיעה לכותרת ראשית לפי מיקומה ([_rootRows]), גם כשהיא רחוקה.
  final ItemScrollController _treeScrollController = ItemScrollController();
  _TreeFocusRequest? _treeFocusRequest;
  final ItemPositionsListener _searchPositionsListener =
      ItemPositionsListener.create();

  // Available structures (e.g., Parasha, Daf)
  List<AltTocStructure> _structures = [];

  final Map<int, _AltTocTree> _trees = {};

  // Expanded state
  // StructureID -> bool
  final Map<int, bool> _structureExpanded = {};

  // כשיש כמה מבנים מוצג אחד בכל פעם, לפי שבב (#4204). עד שהמשתמש בוחר שבב,
  // נבחר המבנה של מיקום הקריאה.
  int? _selectedStructureId;
  bool _structurePickedByUser = false;
  bool get _usesStructureChips => _structures.length > 1;
  // EntryID -> bool
  final Map<int, bool> _entryExpanded = {};

  // Active entry and scroll state are scoped to a structure: a line may belong
  // to several alternative structures at once.
  final Map<int, int> _activeEntryIds = {};
  // נקרא בכל שינוי של [_activeEntryIds], גם כשהרשימה אינה נבנית מחדש.
  final ValueNotifier<int> _activeChanged = ValueNotifier(0);
  final Map<int, ({int entryId, int lineIndex})> _selectedEntries = {};
  int _navigationRequest = 0;
  final Map<int, int> _lastScrolledEntryIds = {};

  // מעבר כותרת בגלילה מחליף רק את הסימון; מאזין לכל ערך בונה מחדש שתי שורות ולא את כל העץ.
  final Map<int, ValueNotifier<int>> _selectionTicks = {};

  // מעקב פתיחת הפאנל: גלילה מחדש למיקום הפעיל רק במעבר סגור→פתוח.
  bool _wasLeftPaneShown = false;

  // Debounce timer to prevent rapid updates during scrolling
  Timer? _debounceTimer;

  // Caches the in-flight Future per structureId so every awaiter shares the same load
  final Map<int, Future<void>> _loadingFutures = {};

  bool _isLoading = true;
  late bool _hasDibburimEntries;

  @override
  void initState() {
    super.initState();
    _hasDibburimEntries = hasDibburimEntries(
      widget.tableOfContents,
      widget.dibburim,
    );
    _loadStructures();
  }

  @override
  void didUpdateWidget(covariant AltTocSidebarView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.dibburim, widget.dibburim) &&
        identical(oldWidget.tableOfContents, widget.tableOfContents)) {
      return;
    }
    if (_trees.containsKey(kDibburimStructureId)) {
      _trees[kDibburimStructureId] = _AltTocTree(
        buildDibburimEntries(widget.tableOfContents, widget.dibburim),
      );
    }
    _activeEntryIds.remove(kDibburimStructureId);
    _lastScrolledEntryIds.remove(kDibburimStructureId);
    _structures.removeWhere((s) => s.id == kDibburimStructureId);
    _hasDibburimEntries = hasDibburimEntries(
      widget.tableOfContents,
      widget.dibburim,
    );
    if (_hasDibburimEntries) {
      _structures.add(dibburimStructure);
    }
    if (_usesStructureChips &&
        !_structures.any((s) => s.id == _selectedStructureId)) {
      final shown = _structures.firstWhere(
        (s) => _structureExpanded[s.id] == true,
        orElse: () => _structures.first,
      );
      _selectedStructureId = shown.id;
      _structureExpanded[shown.id] = true;
      _loadEntriesForStructure(shown.id);
    }
    _updateActiveItemFromBloc();
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    for (final ticks in _selectionTicks.values) {
      ticks.dispose();
    }
    _sidebarScrollController.dispose();
    _activeChanged.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _onSearchChanged(String query) async {
    // Update UI immediately so the clear button and search mode appear without delay
    setState(() => _highlightedMatchPos = null);

    if (query.isNotEmpty) {
      // Load all structures so search works across all of them
      for (final structure in _structures) {
        await _loadEntriesForStructure(structure.id);
      }
    }

    // Refresh results after loads complete, guarded against disposal
    if (mounted) setState(() {});
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() => _highlightedMatchPos = null);
  }

  /// מזיז את סימון הדפדוף בין תוצאות החיפוש; הפוקוס נשאר בשדה.
  void _moveHighlightedMatch(int delta) {
    final matches = _getMatchingEntries(_searchController.text);
    if (matches.isEmpty) return;
    final current = _highlightedMatchPos ?? (delta >= 0 ? -1 : matches.length);
    final next = (current + delta).clamp(0, matches.length - 1);
    if (next == current) return;
    setState(() => _highlightedMatchPos = next);
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _scrollSearchResultIntoView(next);
    });
  }

  /// גולל את רשימת התוצאות אל התוצאה המסומנת, רק אם אינה גלויה במלואה.
  void _scrollSearchResultIntoView(int matchPos) {
    if (!_searchScrollController.isAttached) return;
    // +1: פריט 0 ברשימה הוא הכותרת הראשית.
    final index = matchPos + 1;
    final positions = _searchPositionsListener.itemPositions.value;
    for (final p in positions) {
      if (p.index == index &&
          p.itemLeadingEdge >= 0 &&
          p.itemTrailingEdge <= 1) {
        return;
      }
    }
    AppMotion.scroll(
      context,
      AppTokens.animPanelOpacity,
      animate: (duration) => _searchScrollController.scrollTo(
        index: index,
        alignment: 0.3,
        duration: duration,
        curve: Curves.easeInOut,
      ),
      jump: () => _searchScrollController.jumpTo(index: index, alignment: 0.3),
    );
  }

  /// אנטר בשדה החיפוש: פתיחת התוצאה המסומנת, ובהיעדר סימון — הראשונה.
  void _openHighlightedMatch() {
    final matches = _getMatchingEntries(_searchController.text);
    if (matches.isEmpty) return;
    final pos = (_highlightedMatchPos ?? 0).clamp(0, matches.length - 1);
    final (:structureId, :entry) = matches[pos];
    _handleEntryTap(structureId, entry);
  }

  /// התוצאות האחרונות נשמרות עד לשינוי השאילתה או החלפת מבנה טעון.
  ({
    String query,
    List<List<AltTocEntry>> sources,
    List<({int structureId, AltTocEntry entry})> matches,
  })?
  _lastMatches;

  List<({int structureId, AltTocEntry entry})> _getMatchingEntries(
    String rawQuery,
  ) {
    final sources = [
      for (final structure in _structures)
        _trees[structure.id]?.entriesInOrder ?? const <AltTocEntry>[],
    ];
    final last = _lastMatches;
    if (last != null &&
        last.query == rawQuery &&
        listEquals(last.sources, sources)) {
      return last.matches;
    }

    final normalizedQuery = normalizeFindQuery(rawQuery);
    if (normalizedQuery.isEmpty) return [];

    final results = <({int structureId, AltTocEntry entry})>[];
    for (var i = 0; i < _structures.length; i++) {
      for (final entry in sources[i]) {
        if (altTocEntryMatchText(entry).contains(normalizedQuery)) {
          results.add((structureId: _structures[i].id, entry: entry));
        }
      }
    }
    _lastMatches = (query: rawQuery, sources: sources, matches: results);
    return results;
  }

  Future<void> _loadStructures() async {
    setState(() {
      _isLoading = true;
    });
    try {
      final structures = await DatabaseLibraryProvider.instance
          .getAlternativeStructuresForBook(widget.book);
      if (mounted) {
        setState(() {
          _structures = [
            ...sidebarStructureOrder(structures),
            if (_hasDibburimEntries) dibburimStructure,
          ];
          _isLoading = false;
        });

        if (_usesStructureChips) {
          _selectStructure(_structures.first.id);
        } else if (_structures.length == 1) {
          final structure = _structures.single;
          if (structure.id == kDibburimStructureId) {
            await _loadEntriesForStructure(structure.id);
            if (!mounted) return;
          }
          // השמטת שם הספר יכולה להשאיר דיבורים ישירות בשורש.
          if (structure.id != kDibburimStructureId ||
              _trees[structure.id]?.roots.every((entry) => entry.hasChildren) ==
                  true) {
            _toggleStructure(structure);
          }
        }

        // הפאנל בונה את התצוגה רק כשהוא נפתח, וה-BlocListener לא יירה על
        // ה-state ההתחלתי. גלילה ראשונית למיקום הפעיל אחרי טעינת המבנים.
        final state = context.read<TextBookBloc>().state;
        if (state is TextBookLoaded && state.showLeftPane) {
          _wasLeftPaneShown = true;
        }
        _updateActiveItemFromBloc();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
        debugPrint('Error loading structures: $e');
      }
    }
  }

  Future<void> _loadEntriesForStructure(int structureId) {
    // Already loaded — return immediately
    if (_trees.containsKey(structureId)) return Future.value();

    // Load in-flight — return the same Future so every awaiter waits for it
    if (_loadingFutures.containsKey(structureId)) {
      return _loadingFutures[structureId]!;
    }

    final future = _doLoadEntries(structureId);
    _loadingFutures[structureId] = future;
    return future;
  }

  Future<void> _doLoadEntries(int structureId) async {
    try {
      final entries = structureId == kDibburimStructureId
          ? buildDibburimEntries(widget.tableOfContents, widget.dibburim)
          : await DatabaseLibraryProvider.instance.getAllAlternativeEntries(
              structureId,
              source: widget.book.source,
            );

      if (mounted) {
        setState(() {
          _trees[structureId] = _AltTocTree(entries);
        });

        // Check active item for this newly loaded structure
        _updateActiveItemFromBloc();
      }
    } catch (e) {
      debugPrint('Error loading entries for structure $structureId: $e');
    } finally {
      _loadingFutures.remove(structureId);
    }
  }

  /// מציג את המבנה [structureId] בלבד; שאר המבנים נחשבים סגורים.
  void _selectStructure(int structureId) {
    setState(() {
      _selectedStructureId = structureId;
      for (final structure in _structures) {
        _structureExpanded[structure.id] = structure.id == structureId;
      }
    });
    _loadEntriesForStructure(structureId);
  }

  Future<void> _onStructureChipSelected(AltTocStructure structure) async {
    _structurePickedByUser = true;
    final id = structure.id;
    if (_selectedStructureId == id) return;
    _selectStructure(id);
    _lastScrolledEntryIds.remove(id);
    await _loadEntriesForStructure(id);
    if (!mounted || _selectedStructureId != id) return;
    // המיקום הפעיל של המבנה ידוע כבר, ולכן העדכון מהמיקום לא ישנה דבר: חושפים ישירות.
    final active = _activeEntryIds[id];
    if (active != null && id != kDibburimStructureId) {
      setState(() => _expandParents(id, active));
      _scrollToActiveItem(id, active);
    }
    _updateActiveItemFromBloc();
  }

  void _toggleStructure(AltTocStructure structure) {
    setState(() {
      final isExpanded = _structureExpanded[structure.id] ?? false;
      _structureExpanded[structure.id] = !isExpanded;

      if (!isExpanded) {
        // Opening
        _loadEntriesForStructure(structure.id);
      }
    });
    _updateActiveItemFromBloc();
  }

  void _updateActiveItemFromBloc() {
    if (_isManuallyScrolling) return;

    final state = context.read<TextBookBloc>().state;
    // כשהפאנל סגור הגלילה נכשלת אך משבשת את _lastScrolledEntryIds
    // וחוסמת את הגלילה האמיתית בפתיחה הבאה.
    if (state is TextBookLoaded && !state.showLeftPane) return;
    if (state is TextBookLoaded && !_isLoading) {
      final index =
          state.selectedIndex ??
          (state.visibleIndices.isNotEmpty ? state.visibleIndices.first : null);
      if (index != null) {
        _findAndHighlightEntry(index);
      }
    }
  }

  /// מבנים שכותרותיהם מוזרקות לגוף הטקסט ([buildSectionHeadings]).
  bool _hasInjectedHeadings(int structureId) =>
      canLoadInlineSectionMarks(widget.book) &&
      _structures.any(
        (s) =>
            s.id == structureId &&
            injectsSectionHeadings(s.key, bookTitle: widget.book.title),
      );

  Future<int?> _entryIdForLine(int lineIndex, int structureId) async {
    if (structureId != kDibburimStructureId) {
      // כותרת סימן מעל פתיחת נושא משויכת במסד לנושא הקודם, אך מוצגת תחת
      // הנושא החדש — הרשומה נקבעת לפי שורת התוכן שהיא פותחת.
      final state = context.read<TextBookBloc>().state;
      if (_hasInjectedHeadings(structureId) && state is TextBookLoaded) {
        final content = state.content;
        while (lineIndex + 1 < content.length &&
            sectionHeadingLinesAbove([content[lineIndex]]) == 1) {
          lineIndex++;
        }
      }
      return DatabaseLibraryProvider.instance.getAltTocEntryForLine(
        widget.book.title,
        lineIndex,
        structureId,
        source: widget.book.source,
      );
    }
    if (_structureExpanded[structureId] != true) return null;
    await _loadEntriesForStructure(structureId);
    return activeDibburimEntryId(
      _trees[structureId]?.entriesInOrder ?? const [],
      lineIndex,
    );
  }

  /// האב הגלוי הגבוה ביותר של [entryId]: הערך עצמו כשכל אבותיו פתוחים.
  int _visibleAncestor(int structureId, int entryId) {
    final tree = _trees[structureId];
    if (tree == null) return entryId;
    var visible = entryId;
    for (
      var parent = tree.parentOf(entryId);
      parent != null;
      parent = tree.parentOf(parent)
    ) {
      if (_entryExpanded[parent] != true) visible = parent;
    }
    return visible;
  }

  Future<void> _findAndHighlightEntry(int lineIndex) async {
    final matches = <({int structureId, int entryId})>[];
    for (final structure in _structures) {
      var resolvedId = await _entryIdForLine(lineIndex, structure.id);

      // הדיבורים אינם נפתחים מעצמם: מבנה מכווץ מדולג, ובמבנה פתוח מסומן
      // האב הגלוי בלבד עד שהמשתמש פותח את החץ.
      if (resolvedId != null && structure.id == kDibburimStructureId) {
        resolvedId = _visibleAncestor(structure.id, resolvedId);
      }

      if (resolvedId != null) {
        matches.add((structureId: structure.id, entryId: resolvedId));
      }
    }
    if (!mounted || matches.isEmpty) return;

    final changed = matches
        .where((match) => _activeEntryIds[match.structureId] != match.entryId)
        .where(
          (match) =>
              !_keepsClickedEntry(match.structureId, match.entryId, lineIndex),
        )
        .toList();
    if (changed.isEmpty) return;

    // שומרים את התנהגות המבנים הקיימים: רק המבנה הראשון המתאים נפתח
    // אוטומטית. דיבורי-המתחיל נשארים מכווצים עד בחירת המשתמש.
    // עם שבבים קודם המבנה המוצג, כדי שהוא ייפתח לפי הקריאה גם אחרי בחירת המשתמש.
    final databaseMatch = matches.firstWhere(
      (match) =>
          _usesStructureChips &&
          match.structureId == _selectedStructureId &&
          match.structureId != kDibburimStructureId,
      orElse: () => matches.firstWhere(
        (match) => match.structureId != kDibburimStructureId,
        orElse: () => (structureId: kDibburimStructureId, entryId: 0),
      ),
    );
    // עם שבבים, מבנה שאינו המוצג נפתח רק כל עוד המשתמש לא בחר שבב.
    final opensDatabaseMatch =
        databaseMatch.structureId != kDibburimStructureId &&
        (!_usesStructureChips ||
            !_structurePickedByUser ||
            databaseMatch.structureId == _selectedStructureId);
    final needsRebuild =
        _searchController.text.isNotEmpty ||
        (opensDatabaseMatch &&
            !_isRevealed(databaseMatch.structureId, databaseMatch.entryId));
    for (final match in changed) {
      _selectionTicks[_activeEntryIds[match.structureId]]?.value++;
      _selectionTicks[match.entryId]?.value++;
    }
    final update = needsRebuild ? setState : (VoidCallback fn) => fn();
    update(() {
      for (final match in changed) {
        _activeEntryIds[match.structureId] = match.entryId;
      }
      _activeChanged.value++;

      if (opensDatabaseMatch) {
        if (_usesStructureChips) {
          _selectedStructureId = databaseMatch.structureId;
          for (final structure in _structures) {
            _structureExpanded[structure.id] =
                structure.id == databaseMatch.structureId;
          }
        }
        if (!_trees.containsKey(databaseMatch.structureId)) {
          _structureExpanded[databaseMatch.structureId] = true;
          _loadEntriesForStructure(databaseMatch.structureId).then((_) {
            if (mounted) {
              _expandParents(databaseMatch.structureId, databaseMatch.entryId);
            }
          });
        } else {
          _structureExpanded[databaseMatch.structureId] = true;
          _expandParents(databaseMatch.structureId, databaseMatch.entryId);
        }
      }
    });

    for (final match in changed) {
      if (_lastScrolledEntryIds[match.structureId] != match.entryId) {
        _scrollToActiveItem(match.structureId, match.entryId);
      }
    }
  }

  bool _isGemaraDapim(int structureId) =>
      _structures.any((s) => s.id == structureId && s.key == 'GemaraDapim');

  /// בדפי הגמרא שומרים את העוגן שנלחץ באותה פסקה. במבנים אחרים
  /// רק כותרות אחיות באותה שורה חולקות עוגן.
  bool _keepsClickedEntry(int structureId, int entryId, int lineIndex) {
    final selected = _selectedEntries[structureId];
    if (selected?.lineIndex != lineIndex) return false;
    final activeId = _activeEntryIds[structureId];
    if (activeId == null || structureId == kDibburimStructureId) return false;
    if (_isGemaraDapim(structureId)) return selected!.entryId == activeId;

    final tree = _trees[structureId];
    final active = tree?.entryById(activeId);
    final resolved = tree?.entryById(entryId);
    return active != null &&
        resolved != null &&
        active.lineId != null &&
        active.lineId == resolved.lineId &&
        active.parentId == resolved.parentId;
  }

  void _selectEntry(int structureId, int entryId, int lineIndex) {
    _selectedEntries[structureId] = (entryId: entryId, lineIndex: lineIndex);
    final previous = _activeEntryIds[structureId];
    if (previous == entryId) return;
    _selectionTicks[previous]?.value++;
    _selectionTicks[entryId]?.value++;
    _activeEntryIds[structureId] = entryId;
    _activeChanged.value++;
  }

  void _scrollToActiveItem(int structureId, int entryId, {int attempt = 0}) {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _isManuallyScrolling) return;

      // Safety check: ensure scroll controller is attached
      if (!_sidebarScrollController.hasClients) return;

      try {
        final key = _itemKeys[entryId];
        final itemContext = key?.currentContext;
        final itemBox = itemContext?.findRenderObject();
        // ענף שנשמר בנוי מחוץ לחלון אינו פרוס, ואין לו מיקום אמין.
        final laidOut =
            itemBox is RenderBox &&
            itemBox.hasSize &&
            itemBox.localToGlobal(Offset.zero).dy.isFinite;
        if (!laidOut) {
          // הרשימה עצלה: שורה רחוקה עוד לא נבנתה. קופצים לכותרת הראשית שלה
          // לפי מיקומה ברשימה (היא נבנית עם כל כותרות המשנה שלה), ובפריים
          // הבא ממרכזים את השורה עצמה.
          final row = _rootRows[_rootOf(structureId, entryId)];
          if (attempt < 2 && row != null && _treeScrollController.isAttached) {
            _treeScrollController.jumpTo(index: row);
            _scrollToActiveItem(structureId, entryId, attempt: attempt + 1);
          }
          return;
        }

        final itemRenderObject = itemBox;

        final scrollableBox =
            _sidebarScrollController.position.context.storageContext
                    .findRenderObject()
                as RenderBox;

        final itemOffset = itemRenderObject
            .localToGlobal(Offset.zero, ancestor: scrollableBox)
            .dy;
        final viewportHeight = scrollableBox.size.height;
        final itemHeight = itemRenderObject.size.height;

        final target =
            _sidebarScrollController.offset +
            itemOffset -
            (viewportHeight / 2) +
            (itemHeight / 2);

        final clamped = target.clamp(
          0.0,
          _sidebarScrollController.position.maxScrollExtent,
        );
        // אחרי קפיצה רחוקה גובה השורות שבדרך עוד משוער, ואנימציה למיקום
        // מוחלט נוחתת בענף אחר כשההערכה מתעדכנת באמצע.
        if (attempt > 0) {
          _sidebarScrollController.jumpTo(clamped);
        } else {
          AppMotion.scrollPosition(
            _sidebarScrollController.position,
            clamped,
            AppTokens.animPanelSlide,
          );
        }

        _lastScrolledEntryIds[structureId] = entryId;
      } catch (e) {
        debugPrint('Error scrolling to active item: $e');
      }
    });
    // השורה הרחוקה לא בנויה, ולכן אין לה מאזין שיבקש פריים כשהיא מסומנת.
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  /// חושף את הענף, ואז את השורה עצמה. מעבר מקלדת שמחכה לפריסה
  /// רשאי להמשיך רק כל עוד השורה המקורית עדיין ממוקדת באותה רשימה.
  Future<bool> _revealFocusedRow(
    int? row,
    FocusNode source, {
    bool onlyRow = false,
  }) async {
    final list = _treeScrollController.listController;
    if (row == null || list == null || !list.isAttached) return false;
    final isSameTree = _treeIdentityCheck();

    bool isCurrent() =>
        isSameTree() &&
        list.isAttached &&
        source.hasPrimaryFocus &&
        source.context?.mounted == true;

    await _treeScrollController.jumpToAsync(index: row);
    FocusManager.instance.applyFocusChangesIfNeeded();
    if (!isCurrent()) return false;
    if (onlyRow) {
      final visible = list.visibleRange;
      return visible != null && row >= visible.first && row <= visible.last;
    }
    if (!_isInView(source.context!.findRenderObject())) return false;
    await Scrollable.ensureVisible(source.context!, alignment: 0.5);
    await SchedulerBinding.instance.endOfFrame;
    FocusManager.instance.applyFocusChangesIfNeeded();
    return isCurrent();
  }

  int? get _displayedStructureId =>
      _usesStructureChips ? _selectedStructureId : _structures.singleOrNull?.id;

  /// אותו מזהה מבנה יכול להופיע בעץ שנבנה מחדש או בספר אחר.
  bool Function() _treeIdentityCheck() {
    final book = widget.book;
    final structureId = _displayedStructureId;
    final tree = _trees[structureId];
    final list = _treeScrollController.listController;
    return () =>
        mounted &&
        identical(widget.book, book) &&
        identical(_treeScrollController.listController, list) &&
        _displayedStructureId == structureId &&
        identical(_trees[structureId], tree);
  }

  /// חזרה מהחיפוש יכולה לבנות את העץ בלי הענף הפעיל. חושפים אותו רק
  /// כשהחץ מבקש להעביר מיקוד משדה החיפוש אל התוכן.
  void _focusTreeFromSearch(
    NavPanelSearchHost host,
    TraversalDirection direction,
  ) {
    final focus = FocusManager.instance;
    final source = focus.primaryFocus;
    final pending = _treeFocusRequest;
    if (pending != null && pending.source == source && pending.isCurrent) {
      pending.moves.add((
        apply: (node) => node.focusInDirection(direction),
        forwardTab: false,
      ));
      return;
    }
    final structureId = _displayedStructureId;
    final active = _activeEntryIds[structureId];
    final row = structureId == null || active == null
        ? null
        : _rootRows[_rootOf(structureId, active)];
    if (source == null ||
        structureId == null ||
        active == null ||
        row == null ||
        host.paneFocusScope.focusedChild != source ||
        !_isRevealed(structureId, active) ||
        _itemKeys[active]?.currentContext != null) {
      host.focusPaneContent();
      return;
    }

    final request = _TreeFocusRequest(source, _treeIdentityCheck());
    _treeFocusRequest = request;
    unawaited(
      _replayTreeMoves(
        request,
        enter: () async {
          if (!await _revealFocusedRow(row, source, onlyRow: true) ||
              _treeFocusRequest != request ||
              _activeEntryIds[structureId] != active ||
              _itemKeys[active]?.currentContext == null) {
            return false;
          }
          host.focusPaneContent();
          focus.applyFocusChangesIfNeeded();
          final target = focus.primaryFocus;
          final context = target?.context;
          if (target == null ||
              context == null ||
              !context.mounted ||
              context
                      .findAncestorWidgetOfExactType<NavTreeTile>()
                      ?.isSelected !=
                  true) {
            return false;
          }
          request.source = target;
          await Scrollable.ensureVisible(context, alignment: 0.5);
          await SchedulerBinding.instance.endOfFrame;
          focus.applyFocusChangesIfNeeded();
          return true;
        },
      ),
    );
  }

  KeyEventResult _handleTreeFocusKey(FocusNode _, KeyEvent event) {
    final apply = event is KeyUpEvent ? null : _focusMove(event);
    final source = FocusManager.instance.primaryFocus;
    final context = source?.context;
    if (apply == null || source == null || context == null) {
      return KeyEventResult.ignored;
    }
    final move = (
      apply: apply,
      forwardTab:
          event.logicalKey == LogicalKeyboardKey.tab &&
          !HardwareKeyboard.instance.isShiftPressed,
    );
    final pending = _treeFocusRequest;
    if (pending != null && pending.source == source && pending.isCurrent) {
      pending.moves.add(move);
      return KeyEventResult.handled;
    }
    if (_revealBeforeMove(context, move) == null) return KeyEventResult.ignored;
    final request = _TreeFocusRequest(source, _treeIdentityCheck())
      ..moves.add(move);
    _treeFocusRequest = request;
    unawaited(_replayTreeMoves(request));
    return KeyEventResult.handled;
  }

  ({_KeptRoot root, bool toTop})? _revealBeforeMove(
    BuildContext context,
    _TreeFocusMove move,
  ) {
    final root = context.findAncestorWidgetOfExactType<_KeptRoot>();
    if (root == null) return null;
    // סדר -1 קודם לשאר הרשימה. השורות הראשונות עלולות לא להיות בנויות.
    final order = FocusTraversalOrder.maybeOf(context);
    final toTop =
        move.forwardTab && order is NumericFocusOrder && order.order < 0;
    return toTop || !_rowInViewport(context)
        ? (root: root, toTop: toTop)
        : null;
  }

  Future<void> _replayTreeMoves(
    _TreeFocusRequest request, {
    Future<bool> Function()? enter,
  }) async {
    final focus = FocusManager.instance;
    bool isCurrent() =>
        identical(_treeFocusRequest, request) && request.isCurrent;

    try {
      if (enter != null && !await enter()) return;
      while (isCurrent() && request.moves.isNotEmpty) {
        final source = request.source;
        final context = source.context;
        if (context == null || !context.mounted) return;
        final move = request.moves.removeAt(0);
        final reveal = _revealBeforeMove(context, move);
        if (reveal != null &&
            !await reveal.root.reveal(source, toTop: reveal.toTop)) {
          return;
        }
        if (!isCurrent()) return;
        move.apply(source);
        focus.applyFocusChangesIfNeeded();
        final next = focus.primaryFocus;
        if (next == null) return;
        request.source = next;
        if (request.moves.isNotEmpty) {
          await SchedulerBinding.instance.endOfFrame;
          focus.applyFocusChangesIfNeeded();
        }
      }
    } finally {
      if (identical(_treeFocusRequest, request)) _treeFocusRequest = null;
    }
  }

  /// הכותרת הראשית שבענף שלה נמצא [entryId].
  int _rootOf(int structureId, int entryId) {
    final tree = _trees[structureId];
    var rootId = entryId;
    for (int? parent = tree?.parentOf(rootId); parent != null;) {
      rootId = parent;
      parent = tree!.parentOf(rootId);
    }
    return rootId;
  }

  /// הערך כבר גלוי בעץ, ולכן ההרחבה שב-[_findAndHighlightEntry] לא תשנה דבר.
  bool _isRevealed(int structureId, int entryId) {
    final tree = _trees[structureId];
    if (_structureExpanded[structureId] != true || tree == null) {
      return false;
    }
    for (var id = tree.parentOf(entryId); id != null; id = tree.parentOf(id)) {
      if (_entryExpanded[id] != true) return false;
    }
    return true;
  }

  void _expandParents(int structureId, int entryId) {
    final tree = _trees[structureId];
    if (tree == null) return;
    for (var id = tree.parentOf(entryId); id != null; id = tree.parentOf(id)) {
      _entryExpanded[id] = true;
    }
  }

  void _toggleEntryExpanded(int entryId, {bool updateActive = true}) {
    setState(() {
      _entryExpanded[entryId] = !(_entryExpanded[entryId] ?? false);
    });
    // בדיבורים הסימון עוקב אחרי הרמה הגלויה, ולכן מחושב מחדש אחרי פתיחה/כיווץ.
    if (updateActive) _updateActiveItemFromBloc();
  }

  /// גלילת הספר הפתוח לשורה [lineIndex], ולסמן `[markerTitle…]` כשהוא בתוכה.
  Future<void> _scrollToLine(
    int lineIndex, {
    String? markerTitle,
    bool gemaraDapim = false,
    bool alignSectionHeading = false,
  }) async {
    final request = ++_navigationRequest;
    final bloc = context.read<TextBookBloc>();
    final state = bloc.state;
    if (state is! TextBookLoaded) {
      return;
    }
    final first = alignSectionHeading
        ? (lineIndex >= 2 ? lineIndex - 2 : 0)
        : lineIndex;
    final last = alignSectionHeading ? lineIndex - 1 : lineIndex;
    BookContentRange? range;
    if ((alignSectionHeading || markerTitle != null) &&
        first <= last &&
        (!state.isContentLineLoaded(first) ||
            !state.isContentLineLoaded(last))) {
      final lines = widget.lines;
      final epoch = lines.navigationEpoch.value;
      range = await bloc.repository.getBookContentRange(
        state.book,
        startLine: first,
        endLine: last,
      );
      if (!mounted ||
          request != _navigationRequest ||
          !identical(lines, widget.lines) ||
          epoch != lines.navigationEpoch.value) {
        return;
      }
    }
    String? at(int index) {
      final loaded = range;
      if (loaded != null &&
          index >= loaded.startLine &&
          index <= loaded.endLine) {
        return loaded.lines.elementAtOrNull(index - loaded.startLine);
      }
      return index >= 0 && index < state.content.length
          ? state.content[index]
          : null;
    }

    final line = at(lineIndex);
    if (alignSectionHeading) {
      lineIndex -= sectionHeadingLinesAbove([
        at(lineIndex - 1),
        at(lineIndex - 2),
      ]);
    }
    final navigation = widget.lines.scrollToLine(
      lineIndex,
      intraLineFraction: line == null || markerTitle == null
          ? 0
          : bracketMarkerFractionInLine(
              line,
              markerTitle,
              gemaraDapim: gemaraDapim,
            ),
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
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

  Future<void> _openLink(
    Link link, {
    String? markerTitle,
    bool gemaraDapim = false,
  }) async {
    if (link.path2 == widget.book.title) {
      // Ensure index is at least 0 to prevent RangeError
      await _scrollToLine(
        (link.index2 - 1).clamp(0, double.maxFinite).toInt(),
        markerTitle: markerTitle,
        gemaraDapim: gemaraDapim,
      );
    } else {
      context.read<TabsBloc>().add(
        bookOpeningEvent(
          OpenOrFocusTab(
            TextBookTab(
              book: TextBook(
                title: link.path2,
                categoryId: link.targetCategoryId,
                fileType: link.targetFileType,
                filePath: link.path2,
              ),
              index: link.index2,
            ),
            insertAdjacent: true,
          ),
        ),
      );
      context.read<NavigationBloc>().add(
        const NavigateToScreen(Screen.reading),
      );
    }
  }

  void _handleEntryTap(
    int structureId,
    AltTocEntry entry, {
    bool toggle = false,
  }) {
    _isManuallyScrolling = false;
    _lastScrolledEntryIds.remove(structureId);
    _handleLeafClick(structureId, entry, toggle: toggle);
  }

  void _handleLeafClick(
    int structureId,
    AltTocEntry entry, {
    bool toggle = false,
  }) async {
    if (structureId == kDibburimStructureId) {
      if (toggle) _toggleEntryExpanded(entry.id);
      await _scrollToLine(dibburimLineIndex(entry.id));
      return;
    }
    try {
      // 1. Try to get links for this entry
      var links = await DatabaseLibraryProvider.instance.getLinksForAltTocEntry(
        structureId,
        entry.id,
        source: widget.book.source,
      );

      // צומת עם ילדים: הלחיצה פותחת/סוגרת ומנווטת. צומת בלי קישור משלו
      // מנווט לבן הראשון, ולכן רק בפתיחה.
      if (toggle &&
          (_trees[structureId]?.childrenOf(entry.id).isNotEmpty ?? false)) {
        if (!mounted) return;
        final wasExpanded = _entryExpanded[entry.id] ?? false;
        final navigates = !wasExpanded || links.isNotEmpty;
        // כשהלחיצה גם מנווטת, הניווט הוא שקובע את השורה המסומנת.
        _toggleEntryExpanded(entry.id, updateActive: !navigates);
        if (!navigates) return;
      }

      // 2. If no links, but has children, try to get link from first child (recursively)
      var linkEntry = entry;
      if (links.isEmpty) {
        AltTocEntry? current = entry;
        while (current != null && links.isEmpty) {
          final firstChild = _trees[structureId]
              ?.childrenOf(current.id)
              .firstOrNull;
          if (firstChild != null) {
            current = firstChild;
            linkEntry = current;
            links = await DatabaseLibraryProvider.instance
                .getLinksForAltTocEntry(
                  structureId,
                  current.id,
                  source: widget.book.source,
                );
          } else {
            current = null;
          }
        }
      }

      if (!mounted) return;

      if (links.isNotEmpty) {
        final link = links.first;
        final state = context.read<TextBookBloc>().state;
        if (_hasInjectedHeadings(structureId) &&
            link.path2 == widget.book.title &&
            state is TextBookLoaded) {
          // כותרת הנושא מוצגת מעל כותרות הסימן שלפני שורת היעד — אליה מנווטים.
          await _scrollToLine(link.index2 - 1, alignSectionHeading: true);
        } else {
          if (link.path2 == widget.book.title) {
            _selectEntry(structureId, linkEntry.id, link.index2 - 1);
          }
          await _openLink(
            link,
            markerTitle: linkEntry.text,
            gemaraDapim: _isGemaraDapim(structureId),
          );
        }
      } else {
        UiSnack.showWarning(TextBookMessages.headingLinkNotFound);
      }
    } catch (e) {
      debugPrint('Error handling leaf click: $e');
    }
  }

  Future<void> _handleStructureTap(AltTocStructure structure) async {
    // למבנה אין קישור משלו: לחיצה עליו פותחת/סוגרת, ורק בפתיחה מנווטת.
    final wasExpanded = _structureExpanded[structure.id] ?? false;
    _toggleStructure(structure);
    if (wasExpanded) return;

    // Ensure entries are loaded
    if (!_trees.containsKey(structure.id)) {
      await _loadEntriesForStructure(structure.id);
      if (!mounted) return;
    }

    final roots = _trees[structure.id]?.roots;
    if (roots != null && roots.isNotEmpty) {
      // Navigate to the first root entry
      _handleLeafClick(structure.id, roots.first);
    } else {
      UiSnack.showWarning(TextBookMessages.structureHeadingsNotFound);
    }
  }

  HolyNameStyle? _holyNameStyle;

  String _displayTitle(String text) {
    final style = _holyNameStyle;
    return style == null ? text : replaceHolyNames(text, style: style);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    _holyNameStyle = context.select((TextBookBloc bloc) {
      final state = bloc.state;
      return state is TextBookLoaded
          ? state.bodyDisplayProfile.holyName.style
          : null;
    });

    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_structures.isEmpty) {
      return const OtzariaEmptyState(
        isCompact: true,
        icon: OtzariaIcons.text_bullet_list_tree_24_regular,
        title: 'אין כותרות חלופיות זמינות',
      );
    }

    final isSearching = _searchController.text.isNotEmpty;
    final searchHost = NavPanelSearchScope.hostOf(context);
    VoidCallback? focusTree(TraversalDirection direction) => searchHost == null
        ? null
        : () => _focusTreeFromSearch(searchHost, direction);

    final delegate = NavPanelSearchDelegate(
      controller: _searchController,
      hintText: NavPanelSearchDelegate.headingsHint,
      icon: OtzariaIcons.search_in_titles_24_regular,
      focusNode: widget.focusNode,
      onChanged: _onSearchChanged,
      onSubmitted: (_) => _openHighlightedMatch(),
      onClear: _clearSearch,
      onArrowDown: isSearching
          ? () => _moveHighlightedMatch(1)
          : focusTree(TraversalDirection.down),
      onArrowUp: isSearching
          ? () => _moveHighlightedMatch(-1)
          : focusTree(TraversalDirection.up),
    );

    final collapseToggle = isSearching ? null : _buildCollapseToggle();
    final rows = isSearching ? const <Widget Function()>[] : _buildRows();

    return NavPanelCollapsibleSearch(
      delegate: delegate,
      presentation: NavPanelSearchPresentation.persistent,
      floatingActions: [?collapseToggle],
      child: isSearching
          ? _buildSearchResults()
          : BlocListener<TextBookBloc, TextBookState>(
              listenWhen: (previous, current) {
                // Only trigger on visibleIndices changes, NOT selectedIndex
                // This prevents interference with text selection
                if (current is! TextBookLoaded) return false;
                if (previous is! TextBookLoaded) return true;

                final prevVisibleIndex = previous.visibleIndices.isNotEmpty
                    ? previous.visibleIndices.first
                    : -1;
                final currVisibleIndex = current.visibleIndices.isNotEmpty
                    ? current.visibleIndices.first
                    : -1;

                return prevVisibleIndex != currVisibleIndex ||
                    previous.showLeftPane != current.showLeftPane;
              },
              listener: (context, state) {
                if (state is! TextBookLoaded ||
                    context.read<TextBookBloc>().isClosed) {
                  return;
                }
                if (!state.showLeftPane) {
                  _wasLeftPaneShown = false;
                  return;
                }
                final justOpened = !_wasLeftPaneShown;
                _wasLeftPaneShown = true;
                if (_isManuallyScrolling) return;

                // Use only visibleIndices, not selectedIndex
                final index = state.visibleIndices.isNotEmpty
                    ? state.visibleIndices.first
                    : null;
                if (index == null) return;

                if (justOpened) {
                  // פתיחת הפאנל: גלילה מיידית למיקום הפעיל (ה-guard
                  // עלול לחסום אחרת אם נשבש ברקע בזמן שהפאנל היה סגור).
                  _lastScrolledEntryIds.clear();
                  _findAndHighlightEntry(index);
                } else {
                  // Debounce to prevent rapid updates during fast scrolling
                  _debounceTimer?.cancel();
                  _debounceTimer = Timer(const Duration(milliseconds: 300), () {
                    if (mounted) {
                      _findAndHighlightEntry(index);
                    }
                  });
                }
              },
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
                child: NavTreeFocusGroup(
                  child: Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    includeSemantics: false,
                    onKeyEvent: _handleTreeFocusKey,
                    child: ScrollablePositionedList.builder(
                      scrollController: _sidebarScrollController,
                      itemScrollController: _treeScrollController,
                      padding: navTreeListPadding(context),
                      // +1 עבור הכותרת הראשית, שנגללת עם הרשימה.
                      itemCount: rows.length + 1,
                      itemBuilder: (context, index) {
                        if (index == 0) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              NavTreeHeader(
                                title: _displayTitle(widget.book.title),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    ?collapseToggle,
                                    const NavPanelSearchToggle(),
                                  ],
                                ),
                              ),
                              if (_usesStructureChips) _buildStructureChips(),
                            ],
                          );
                        }
                        return rows[index - 1]();
                      },
                    ),
                  ),
                ),
              ),
            ),
    );
  }

  Widget _buildSearchResults() {
    final matches = _getMatchingEntries(_searchController.text);

    if (matches.isEmpty) {
      return const OtzariaEmptyState(
        isCompact: true,
        icon: OtzariaIcons.search_in_titles_24_regular,
        title: 'לא נמצאו תוצאות',
      );
    }

    return NavTreeFocusGroup(
      // רשימה וירטואלית לפי אינדקס, כדי שדפדוף בחיצים יוכל לגלול גם אל
      // תוצאה שטרם הורכבה בעץ.
      child: ScrollablePositionedList.builder(
        itemScrollController: _searchScrollController,
        itemPositionsListener: _searchPositionsListener,
        padding: navTreeListPadding(context),
        itemCount: matches.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return NavTreeHeader(
              title: _displayTitle(widget.book.title),
              trailing: const NavPanelSearchToggle(),
            );
          }
          final (:structureId, :entry) = matches[index - 1];
          // בזמן דפדוף בחיצים הסימון הוא של תוצאת הדפדוף, לא של המיקום הפעיל.
          final isSelected = _highlightedMatchPos != null
              ? _highlightedMatchPos == index - 1
              : entry.id == _activeEntryIds[structureId];
          return NavTreeGroupCard(
            isGroupStart: index == 1,
            isGroupEnd: index == matches.length,
            child: NavTreeTile.heading(
              title: _displayTitle(entry.text ?? ''),
              level: 0,
              isSelected: isSelected,
              onTap: () {
                setState(() => _highlightedMatchPos = index - 1);
                _handleEntryTap(structureId, entry);
              },
            ),
          );
        },
      ),
    );
  }

  String _structureTitle(AltTocStructure structure) =>
      _displayTitle(structure.heTitle ?? structure.title ?? structure.key);

  Widget _buildStructureChips() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        kNavTreeSideInset,
        0,
        kNavTreeSideInset,
        AppTokens.spaceSM,
      ),
      child: Wrap(
        spacing: AppTokens.spaceSM,
        runSpacing: AppTokens.spaceXS,
        children: [
          for (final structure in _structures)
            ChoiceChip(
              label: Text(_structureTitle(structure)),
              selected: structure.id == _selectedStructureId,
              onSelected: (_) => _onStructureChipSelected(structure),
            ),
        ],
      ),
    );
  }

  /// מבנה של ספר אישי שבקובץ הכותרות שלו אין עמודת "מבנה" נקרא 'כותרות', כשם
  /// הלשונית. כמבנה יחיד צומת בשם הזה רק דוחף את רמה 1 של המשתמש פנימה
  /// (#8278), ולכן כותרותיו מוצגות ישירות.
  bool _isUnnamedUserStructure(AltTocStructure structure) =>
      structure.isUserBook &&
      structure.key == UserImportParser.defaultHeadingStructure;

  /// שורות הרשימה אחרי הכותרת. כל כותרת ראשית היא פריט נפרד, כדי שגלילה
  /// תבנה ותעדכן בעץ הנגישות רק את מה שבחלון (#5994).
  List<Widget Function()> _buildRows() {
    _rootRows.clear();
    final rows = <Widget Function()>[];
    void addEntries(int structureId) {
      final roots = _trees[structureId]?.roots ?? const <AltTocEntry>[];
      if (roots.isEmpty && _trees.containsKey(structureId)) {
        rows.add(
          () => const OtzariaEmptyState(
            isCompact: true,
            scrollable: false,
            icon: OtzariaIcons.text_bullet_list_tree_24_regular,
            title: 'אין כותרות במבנה זה',
          ),
        );
        return;
      }
      for (final root in roots) {
        _rootRows[root.id] = rows.length + 1;
        rows.add(
          () => _KeptRoot(
            key: ValueKey((structureId, root.id)),
            activeChanged: _activeChanged,
            reveal: (source, {toTop = false}) => _revealFocusedRow(
              toTop ? 0 : _rootRows[root.id],
              source,
              onlyRow: toTop,
            ),
            holdsActive: () {
              final active = _activeEntryIds[structureId];
              return active != null && _rootOf(structureId, active) == root.id;
            },
            child: _buildEntryItem(structureId, root, isGroupStart: true),
          ),
        );
      }
    }

    if (_usesStructureChips) {
      final structureId = _selectedStructureId;
      if (structureId != null) addEntries(structureId);
      return rows;
    }
    for (final structure in _structures) {
      if (_isUnnamedUserStructure(structure)) {
        addEntries(structure.id);
        continue;
      }
      final row = rows.length + 1;
      rows.add(
        () => _KeptRoot(
          key: ValueKey((structure.id, null)),
          activeChanged: _activeChanged,
          reveal: (source, {toTop = false}) =>
              _revealFocusedRow(toTop ? 0 : row, source, onlyRow: toTop),
          child: _buildStructureItem(structure),
        ),
      );
      if (_structureExpanded[structure.id] ?? false) addEntries(structure.id);
    }
    return rows;
  }

  /// "הרחב הכל / כווץ הכל" של המבנה המוצג (#4607), או null כשאין בו ענפים.
  Widget? _buildCollapseToggle() {
    final structureId = _usesStructureChips
        ? _selectedStructureId
        : _structures.singleOrNull?.id;
    // הדיבורים נשארים מכווצים, ו"הרחב הכל" היה בונה אלפי שורות בבת אחת.
    if (structureId == null ||
        structureId == kDibburimStructureId ||
        _structureExpanded[structureId] != true) {
      return null;
    }
    final branches = _trees[structureId]?.branchIds ?? const <int>[];
    if (branches.isEmpty) return null;
    void setAll(bool expanded) {
      setState(() {
        for (final id in branches) {
          _entryExpanded[id] = expanded;
        }
      });
      _updateActiveItemFromBloc();
    }

    return NavTreeCollapseAllButton(
      isCollapsed: !branches.any(
        (id) => _entryExpanded[id] == true && _isRevealed(structureId, id),
      ),
      onCollapseAll: () => setAll(false),
      onExpandAll: () => setAll(true),
    );
  }

  /// כותרת המבנה — שורש העץ הזה, כרטיס עומד בפני עצמו. הכותרות שלו הן
  /// שורות נפרדות ברשימה ([_buildRows]).
  Widget _buildStructureItem(AltTocStructure structure) {
    final isExpanded = _structureExpanded[structure.id] ?? false;
    final roots = _trees[structure.id]?.roots ?? const <AltTocEntry>[];
    // הכותרות נטענות רק בפתיחה, ולכן מבנה שעוד לא נטען מציג חץ.
    final hasChildren =
        !_trees.containsKey(structure.id) ||
        roots.isNotEmpty ||
        (structure.id == kDibburimStructureId && _hasDibburimEntries);

    return NavTreeGroupCard(
      isGroupStart: true,
      isGroupEnd: true,
      child: NavTreeTile.category(
        title: _structureTitle(structure),
        level: 0,
        isExpanded: isExpanded,
        hasChildren: hasChildren,
        onTap: () => _handleStructureTap(structure),
        onToggleExpand: () => _toggleStructure(structure),
      ),
    );
  }

  Widget _buildEntryItem(
    int structureId,
    AltTocEntry entry, {
    bool isGroupStart = false,
    bool isGroupEnd = true,
  }) {
    final itemKey = _itemKeys.putIfAbsent(entry.id, () => GlobalKey());

    final children =
        _trees[structureId]?.childrenOf(entry.id) ?? const <AltTocEntry>[];
    final hasChildren = children.isNotEmpty;
    final isExpanded = _entryExpanded[entry.id] ?? false;
    // רמת המבנה היא 0, ולכן ערכי ה-TOC מוזחים רמה אחת פנימה.
    final level = entry.level + 1;

    final tile = ValueListenableBuilder<int>(
      valueListenable: _selectionTicks.putIfAbsent(
        entry.id,
        () => ValueNotifier(0),
      ),
      builder: (context, _, _) => NavTreeTile.heading(
        title: _displayTitle(entry.text ?? ''),
        level: level,
        isSelected: entry.id == _activeEntryIds[structureId],
        isExpanded: isExpanded,
        hasChildren: hasChildren,
        onTap: () => _handleEntryTap(structureId, entry, toggle: hasChildren),
        focusOnTap: true,
        onToggleExpand: hasChildren
            ? () => _toggleEntryExpanded(entry.id)
            : null,
      ),
    );

    return Column(
      key: itemKey,
      children: [
        NavTreeGroupCard(
          isGroupStart: isGroupStart,
          isGroupEnd: isGroupEnd && !(hasChildren && isExpanded),
          child: tile,
        ),
        if (hasChildren && isExpanded)
          ...children.asMap().entries.map(
            (e) => _buildEntryItem(
              structureId,
              e.value,
              isGroupEnd: isGroupEnd && e.key == children.length - 1,
            ),
          ),
      ],
    );
  }
}

typedef _TreeFocusMove = ({void Function(FocusNode) apply, bool forwardTab});

class _TreeFocusRequest {
  _TreeFocusRequest(this.source, this.isSameTree);

  FocusNode source;
  final bool Function() isSameTree;
  final moves = <_TreeFocusMove>[];

  bool get isCurrent => isSameTree() && source.hasPrimaryFocus;
}

/// כותרת ראשית ברשימה העצלה. הענף של הכותרת המסומנת ושל השורה שבפוקוס נשאר
/// בנוי גם כשגוללים ממנו, כמו כשכל העץ היה פריט אחד: כניסה לרשימה בחיצים
/// מגיעה לכותרת המסומנת, והפוקוס אינו אובד בגלילה (#3247). ענף שמחוץ לחלון
/// אינו נכנס לעץ הנגישות.
class _KeptRoot extends StatefulWidget {
  const _KeptRoot({
    super.key,
    required this.activeChanged,
    this.holdsActive,
    required this.reveal,
    required this.child,
  });

  final Listenable activeChanged;
  final bool Function()? holdsActive;

  /// מביא את השורה שבפוקוס לחלון, או את ראש הרשימה כש-[toTop] נדרש.
  final Future<bool> Function(FocusNode source, {bool toTop}) reveal;
  final Widget child;

  @override
  State<_KeptRoot> createState() => _KeptRootState();
}

class _KeptRootState extends State<_KeptRoot>
    with AutomaticKeepAliveClientMixin {
  bool _holdsFocus = false;

  @override
  bool get wantKeepAlive => _holdsFocus || widget.holdsActive?.call() == true;

  @override
  void initState() {
    super.initState();
    widget.activeChanged.addListener(updateKeepAlive);
  }

  @override
  void didUpdateWidget(_KeptRoot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.activeChanged, widget.activeChanged)) {
      oldWidget.activeChanged.removeListener(updateKeepAlive);
      widget.activeChanged.addListener(updateKeepAlive);
    }
    updateKeepAlive();
  }

  @override
  void dispose() {
    widget.activeChanged.removeListener(updateKeepAlive);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onFocusChange: (focused) {
        _holdsFocus = focused;
        updateKeepAlive();
        final source = FocusManager.instance.primaryFocus;
        if (focused &&
            source != null &&
            !_isInView(context.findRenderObject())) {
          unawaited(widget.reveal(source));
        }
      },
      child: widget.child,
    );
  }
}

/// שורה ברשימה העצלה שנשמרה בנויה מחוץ לחלון אינה פרוסה: מיקומה ישן או NaN.
bool _isInView(RenderObject? box) {
  if (box is! RenderBox || !box.hasSize) return false;
  for (RenderObject? node = box; node != null; node = node.parent) {
    final data = node.parentData;
    if (data is SliverMultiBoxAdaptorParentData) return !data.keptAlive;
  }
  return true;
}

/// השורה עצמה בחלון. ענף גבוה יכול להיות בחלון כשהשורה רחוקה ממנו, ואז
/// השכנות שבענף הסמוך אינן בנויות.
bool _rowInViewport(BuildContext? row) {
  final box = row?.findRenderObject();
  if (box is! RenderBox || !_isInView(box)) return false;
  final view = Scrollable.maybeOf(row!)?.context.findRenderObject();
  if (view is! RenderBox || !view.hasSize) return true;
  return (box.localToGlobal(Offset.zero) & box.size).overlaps(
    view.localToGlobal(Offset.zero) & view.size,
  );
}

/// המעבר שמקש מבצע ב-dev (DirectionalFocusIntent / NextFocusIntent).
void Function(FocusNode)? _focusMove(KeyEvent event) {
  final keyboard = HardwareKeyboard.instance;
  if (keyboard.isControlPressed ||
      keyboard.isAltPressed ||
      keyboard.isMetaPressed) {
    return null;
  }
  final direction = switch (event.logicalKey) {
    LogicalKeyboardKey.arrowDown => TraversalDirection.down,
    LogicalKeyboardKey.arrowUp => TraversalDirection.up,
    LogicalKeyboardKey.arrowLeft => TraversalDirection.left,
    LogicalKeyboardKey.arrowRight => TraversalDirection.right,
    _ => null,
  };
  if (direction != null) {
    return keyboard.isShiftPressed
        ? null
        : (node) => node.focusInDirection(direction);
  }
  if (event.logicalKey != LogicalKeyboardKey.tab) return null;
  return keyboard.isShiftPressed
      ? (node) => node.previousFocus()
      : (node) => node.nextFocus();
}
