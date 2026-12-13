import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/widgets/feedback/otzaria_error_state.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/history/utils/history_location_resolver.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria/search_feedback/semantic_search_strings.dart';
import 'package:otzaria/search/utils/scope_tree.dart';
import 'package:otzaria/search/view/search_history_menu.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/bookmarks/utils/bookmark_from_tab.dart';
import 'package:otzaria/bookmarks/utils/bookmark_location.dart';
import 'package:otzaria/bookmarks/utils/bookmark_search_aliases.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/messages/notes_messages.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/tabs/models/semantic_search_tab.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/widgets/dialogs/app_dialogs.dart';
import 'package:otzaria/widgets/lists/items_list_view.dart';
import 'package:otzaria/utils/ui/book_format_icon.dart';
import 'package:otzaria/utils/ui/reading_left_pane_policy.dart';

/// משחזר אפשרויות חיפוש שההיסטוריה שומרת תמיד פר-מילה. אפשרויות אחידות
/// מוחזרות למצב הגלובלי — אחרת הצ'יפים בדיאלוג העריכה מוצגים כבויים למרות
/// שהחיפוש עצמו רץ איתן.
void _restoreSearchOptions({
  required Map<String, Map<String, bool>>? saved,
  required Map<String, Map<String, bool>> perWord,
  required Map<String, bool> global,
  required ValueNotifier<bool> useGlobal,
}) {
  perWord.clear();
  global.clear();
  final savedOptions = saved ?? const <String, Map<String, bool>>{};
  final uniform = SearchQueryBuilder.globalOptionsFromPerWord(savedOptions);
  if (uniform != null) {
    global.addAll(uniform);
    useGlobal.value = true;
  } else {
    perWord.addAll(savedOptions);
    useGlobal.value = false;
  }
}

/// חיווי הגדרות החיפוש הכלליות (מ-[Bookmark.searchConfiguration]) לתצוגה
/// בכותרת המשנה של פריט היסטוריה. null כשאין הגדרות לא-ברירתיות או בפריט ישן.
String? _searchSettingsLabel(Map<String, dynamic>? config) {
  if (config == null) return null;
  final label = formatGeneralSearchSettings(
    SearchConfiguration.fromMap(config),
  );
  return label.isEmpty ? null : label;
}

class HistoryDialog extends StatelessWidget {
  const HistoryDialog({super.key});

  @override
  Widget build(BuildContext context) {
    return AppDialogFrame(
      size: AppDialogSize.large,
      fitTitle: true,
      // הגוף והריפוד כמו ב־upstream (הערת בעל הפרויקט 4.11, DD-11).
      backgroundColor: AppSurfaces.cardDialogBackground(context),
      padding: const EdgeInsets.all(AppTokens.spaceMD),
      title: 'היסטוריה',
      icon: FluentIcons.history_24_regular,
      child: HistoryView(),
    );
  }
}

class HistoryView extends StatefulWidget {
  const HistoryView({super.key, this.createLocationResolver});

  @visibleForTesting
  final HistoryLocationResolver Function()? createLocationResolver;

  @override
  State<HistoryView> createState() => _HistoryViewState();
}

class _HistoryViewState extends State<HistoryView> {
  static const _searchDisplayCapacity = 24;
  var _searchDisplayKeys = Expando<Object>();
  final _searchDisplays = <Object, ({String? subtitle, String? tooltip})>{};
  Library? _library;
  Library? _scopeTreeRequestedFor;
  String? _selectedWorkspace;
  final FocusNode _searchFocusNode = FocusNode();
  late final HistoryLocationResolver _locations;

  @override
  void initState() {
    super.initState();
    _locations =
        widget.createLocationResolver?.call() ?? HistoryLocationResolver();
    _locations.addListener(_locationsChanged);
  }

  void _locationsChanged() {
    if (mounted) setState(() {});
  }

  /// קאש למפתחות הקיבוץ — נמנע מחישוב run-length encoding בכל קריאה ל-build
  /// כשרשימת ההיסטוריה לא משתנה.
  List<dynamic>? _cachedHistoryForRunKeys;
  Map<dynamic, String>? _cachedRunKeys;

  @override
  void dispose() {
    _locations.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  Map<dynamic, String> _getRunKeys(List<dynamic> history) {
    if (identical(_cachedHistoryForRunKeys, history)) return _cachedRunKeys!;
    final runKeys = _computeRunKeys(history);
    _cachedHistoryForRunKeys = history;
    _cachedRunKeys = runKeys;
    return runKeys;
  }

  List<String> _workspaceNames(List<dynamic> history) {
    return history
        .map((item) => item.workspaceName)
        .whereType<String>()
        .toSet()
        .toList()
      ..sort();
  }

  String? _effectiveSelectedWorkspace(List<String> workspaceNames) {
    final selectedWorkspace = _selectedWorkspace;
    if (selectedWorkspace == null) {
      return null;
    }
    if (workspaceNames.contains(selectedWorkspace)) {
      return selectedWorkspace;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _selectedWorkspace == null) {
        return;
      }
      setState(() {
        _selectedWorkspace = null;
      });
    });
    return null;
  }

  void _openBook(
    BuildContext context,
    Bookmark bookmark, {
    String? targetTitle,
  }) {
    final tab = tabFromBookmark(
      bookmark,
      screenWidth: readingLayoutWidthOf(context),
    );

    context.read<TabsBloc>().add(
      OpenOrFocusTab(
        tab,
        targetTitle: targetTitle,
        matchHistorySlot:
            !bookmark.isSearch &&
            bookmark.targetKind == BookmarkTargetKind.book,
      ),
    );
    context.read<NavigationBloc>().add(const NavigateToScreen(Screen.reading));
    // Close the dialog if this view is displayed inside one
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  /// מחיקת כל ההיסטוריה. פעולה בלתי הפיכה ולכן מאושרת בדיאלוג אזהרה.
  Future<void> _clearAllHistory(BuildContext context) async {
    final bloc = context.read<HistoryBloc>();
    final confirmed = await showWarningDialog(
      context: context,
      title: 'למחוק את כל ההיסטוריה?',
      content: 'כל רשומות ההיסטוריה יימחקו.',
      subtitle: 'לא ניתן לשחזר היסטוריה שנמחקה.',
      confirmText: 'מחק',
    );
    if (confirmed != true) return;
    bloc.add(ClearHistory());
    UiSnack.show(NotesMessages.allHistoryDeleted);
  }

  Widget? _getLeadingIcon(Book book, bool isSearch) {
    if (isSearch) {
      return const Icon(OtzariaIcons.search_24_regular);
    }
    if (book is! PdfBook && book is! TextBook) return null;
    return Icon(bookFormatIcon(book));
  }

  @override
  Widget build(BuildContext context) {
    final library = context.select<LibraryBloc?, Library?>(
      (bloc) => bloc?.state.library,
    );
    if (!identical(library, _library)) {
      _library = library;
      _scopeTreeRequestedFor = null;
      _locations.invalidate();
    }
    return BlocBuilder<HistoryBloc, HistoryState>(
      builder: (context, state) {
        // רשימות ומפות בתוך Bookmark ניתנות לשינוי גם בלי להחליף את הרשומה.
        // כל בנייה מה-state מתחילה snapshot חדש; בניות פנימיות של הרשימה חולקות אותו.
        _searchDisplayKeys = Expando<Object>();
        _searchDisplays.clear();

        if (state is HistoryLoading) {
          return const Center(child: CircularProgressIndicator());
        }

        if (state is HistoryError) {
          return OtzariaErrorState(
            title: CommonMessages.loadFailed,
            details: state.message,
          );
        }

        _locations.prepare(state.history);
        final workspaceNames = _workspaceNames(state.history);
        final effectiveSelectedWorkspace = _effectiveSelectedWorkspace(
          workspaceNames,
        );
        final runKeys = _getRunKeys(state.history);

        return Column(
          children: [
            if (workspaceNames.length > 1)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8.0,
                  vertical: 4.0,
                ),
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Wrap(
                    spacing: AppTokens.spaceSM,
                    children: workspaceNames.map((name) {
                      final selected = effectiveSelectedWorkspace == name;
                      return FilterChip(
                        label: Text(name),
                        selected: selected,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) {
                          setState(() {
                            _selectedWorkspace = selected ? null : name;
                          });
                          _searchFocusNode.requestFocus();
                        },
                      );
                    }).toList(),
                  ),
                ),
              ),
            Expanded(
              child: ItemsListView(
                searchFocusNode: _searchFocusNode,
                items: state.history,
                additionalFilter: effectiveSelectedWorkspace == null
                    ? null
                    : (item) =>
                          item.workspaceName == effectiveSelectedWorkspace,
                groupKeyBuilder: (item) => runKeys[item] ?? '',
                groupTitleBuilder: (item) => item.workspaceName as String?,
                groupWhileSearching: false,
                searchAliasesBuilder: bookmarkSearchAliases,
                searchTitleBuilder: bookmarkSearchTitle,
                searchKeyBuilder: (item) {
                  final bookmark = item as Bookmark;
                  final reference = _locations.referenceFor(bookmark);
                  return [
                    bookmark.ref,
                    if (reference != bookmark.ref) reference,
                    ?bookmark.semanticSearch?.options.query,
                    ?bookmark.workspaceName,
                  ].join(' ');
                },
                onItemTap: (ctx, item, originalIndex) {
                  if (item.isSearch) {
                    final tabsBloc = ctx.read<TabsBloc>();
                    final semantic = (item as Bookmark).semanticSearch;
                    if (semantic != null) {
                      tabsBloc.add(
                        AddTab(
                          SemanticSearchTab(
                            options: semantic.options,
                            lockedBookFacet: semantic.lockedBookFacet,
                            runOnFirstShow: true,
                          ),
                        ),
                      );
                      ctx.read<NavigationBloc>().add(
                        const NavigateToScreen(Screen.search),
                      );
                      if (Navigator.of(ctx).canPop()) Navigator.of(ctx).pop();
                      return;
                    }
                    final scopeFacets =
                        (item.searchScopeFacets != null &&
                            item.searchScopeFacets!.isNotEmpty)
                        ? List<String>.from(item.searchScopeFacets!)
                        : const ['/'];
                    // ה-configuration מוזרקת בבנייה ולא דרך events אחרי AddTab,
                    // אחרת snapshot השמירה מצלם advanced והמצב אובד בהפעלה הבאה.
                    final searchTab = SearchingTab(
                      'חיפוש',
                      null,
                      initialConfiguration: item.restoredSearchConfiguration
                          .copyWith(
                            currentFacets:
                                item.searchFilterFacets ?? scopeFacets,
                            searchScopeFacets: scopeFacets,
                          ),
                    );

                    // Restore search query and options
                    searchTab.queryController.text = item.book.title;
                    searchTab.negativeQueryController.text =
                        item.negativeSearchText ?? '';
                    _restoreSearchOptions(
                      saved: item.searchOptions,
                      perWord: searchTab.searchOptions,
                      global: searchTab.globalSearchOptions,
                      useGlobal: searchTab.useGlobalSearchOptions,
                    );
                    searchTab.alternativeWords.clear();
                    searchTab.alternativeWords.addAll(
                      item.alternativeWords ?? {},
                    );
                    searchTab.spacingValues.clear();
                    searchTab.spacingValues.addAll(item.spacingValues ?? {});
                    _restoreSearchOptions(
                      saved: item.negativeSearchOptions,
                      perWord: searchTab.negativeSearchOptions,
                      global: searchTab.negativeGlobalSearchOptions,
                      useGlobal: searchTab.useGlobalNegativeSearchOptions,
                    );
                    searchTab.negativeAlternativeWords.clear();
                    searchTab.negativeAlternativeWords.addAll(
                      item.negativeAlternativeWords ?? {},
                    );
                    searchTab.negativeSpacingValues.clear();
                    searchTab.negativeSpacingValues.addAll(
                      item.negativeSpacingValues ?? {},
                    );
                    // פריט שנשמר תחת חוקי-פיצול ישנים של המנוע ימופה
                    // למילים הלא-נכונות — עדיף לנקות מאשר לזלוג.
                    searchTab.dropStalePerWordStateIfNeeded();

                    searchTab.updateTitleFromAppliedQuery(
                      searchTab.queryController.text,
                    );
                    // AddTab רק אחרי שכל מצב הטאב מולא — saveTabs מצלם אותו כאן
                    tabsBloc.add(AddTab(searchTab));
                    searchTab.searchBloc.add(
                      UpdateSearchQuery(
                        searchTab.queryController.text,
                        negativeQuery: searchTab.negativeQueryController.text,
                        customSpacing: searchTab.spacingValues,
                        alternativeWords: searchTab.alternativeWords,
                        // האפקטיביות ולא הפר-מיליות: במצב גלובלי משוחזר הן
                        // מורחבות מהמפה הגלובלית לכל מילה.
                        searchOptions: searchTab.effectiveSearchOptions(
                          query: searchTab.queryController.text,
                        ),
                        negativeCustomSpacing: searchTab.negativeSpacingValues,
                        negativeAlternativeWords:
                            searchTab.negativeAlternativeWords,
                        negativeSearchOptions: searchTab
                            .effectiveNegativeSearchOptions(
                              query: searchTab.negativeQueryController.text,
                            ),
                      ),
                    );

                    // Navigate to search screen
                    ctx.read<NavigationBloc>().add(
                      const NavigateToScreen(Screen.search),
                    );
                    if (Navigator.of(ctx).canPop()) {
                      Navigator.of(ctx).pop();
                    }
                    return;
                  }
                  _openBook(
                    ctx,
                    item,
                    targetTitle: item.ref,
                  );
                },
                onDelete: (ctx, originalIndex) {
                  ctx.read<HistoryBloc>().add(RemoveHistory(originalIndex));
                  UiSnack.show(NotesMessages.historyEntryDeleted);
                },
                onClearAll: _clearAllHistory,
                hintText: 'חפש בהיסטוריה...',
                emptyText: 'אין היסטוריה',
                notFoundText: 'לא נמצאו תוצאות',
                clearAllText: 'מחק את כל ההיסטוריה',
                leadingIconBuilder: (item) =>
                    _getLeadingIcon(item.book, item.isSearch),
                // פריט חיפוש מציג ככותרת את השאילתה המפורמטת (אפשרויות
                // ומרווחים); ההגדרות הכלליות והקטגוריות יורדות לכותרת המשנה
                // כדי שלא ייראו כחלק מהשאילתה. פריט קריאה מציג את שם הספר.
                titleBuilder: (item) => (item.isSearch as bool)
                    ? item.ref as String
                    : item.book.title as String,
                titleSpanBuilder: (item) =>
                    searchTitleSpan(context, item as Bookmark),
                subtitleBuilder: (item) {
                  if (item.isSearch as bool) {
                    return _searchDisplay(item as Bookmark).subtitle;
                  }
                  return bookmarkLocationSubtitle(
                    item,
                    reference: _locations.referenceFor(item),
                  );
                },
                subtitleTooltipBuilder: (item) {
                  if (!(item.isSearch as bool)) return null;
                  return _searchDisplay(item as Bookmark).tooltip;
                },
              ),
            ),
          ],
        );
      },
    );
  }

  ({String? subtitle, String? tooltip}) _searchDisplay(Bookmark item) {
    // המפתח חלש כדי שהמטמון ישמור רק מחרוזות, בלי להחזיק ספרים ורשימות facets.
    final key = _searchDisplayKeys[item] ??= Object();
    final cached = _searchDisplays.remove(key);
    if (cached != null) {
      _searchDisplays[key] = cached;
      return cached;
    }

    final segments = <String>[];
    final semantic = item.semanticSearch?.options;
    if (semantic != null) {
      segments.add(
        semantic.includeLexical
            ? kSemanticSourceBothLabel
            : kSemanticSourceSemanticLabel,
      );
      if (semantic.groupIdenticalText) segments.add('איחוד טקסטים זהים');
    }
    final settings = _searchSettingsLabel(item.searchConfiguration);
    if (settings != null) segments.add('הגדרות: $settings');
    final filter = item.searchFilterFacets;
    final facets = semantic?.facets ?? filter ?? item.searchScopeFacets;
    String? tooltip;
    if (filter != null && filter.isEmpty) {
      segments.add('ללא ספרים מסומנים');
    } else if (facets != null && facets.isNotEmpty) {
      final allNames = _facetDisplayNames(facets);
      final displayed = allNames.length > 2
          ? '${allNames.take(2).join(', ')}...'
          : allNames.join(', ');
      if (allNames.length > 2) {
        tooltip = [
          ...segments,
          'בקטגוריות: ${allNames.join(', ')}',
        ].join('  •  ');
      }
      segments.add('בקטגוריות: $displayed');
    }
    final display = (
      subtitle: segments.isEmpty ? null : segments.join('  •  '),
      tooltip: tooltip,
    );
    _searchDisplays[key] = display;
    if (_searchDisplays.length > _searchDisplayCapacity) {
      _searchDisplays.remove(_searchDisplays.keys.first);
    }
    return display;
  }

  /// שמות היקף החיפוש להצגה. מפתח ספר ('id:5') נפתר לכותרת מעץ ההיקף; אם
  /// העץ טרם נבנה, הוא נבנה במנות והרשימה מתרעננת כשהוא מוכן.
  List<String> _facetDisplayNames(List<String> facets) {
    final library = _library;
    final tree = library == null ? null : ScopeTree.cachedFor(library);
    return facets.map((facet) {
      final name = ScopeTree.facetDisplayName(
        facet,
        tree: tree,
        allowLegacyFallback: false,
      );
      if (name != null) return name;
      if (!facet.split('/').any((segment) => segment.isNotEmpty)) return facet;
      if (tree == null && library != null) _requestScopeTree(library);
      return 'ספר';
    }).toList();
  }

  void _requestScopeTree(Library library) {
    if (identical(_scopeTreeRequestedFor, library)) return;
    _scopeTreeRequestedFor = library;
    ScopeTree.fromLibraryAsync(library).then((_) {
      if (mounted && identical(library, _library)) setState(() {});
    });
  }

  /// קיבוץ לפי ריצות רציפות של אותו שולחן עבודה (run-length encoding).
  /// שולחן A שמופיע פעמיים לא-רציפות יקבל שתי קבוצות נפרדות.
  static Map<dynamic, String> _computeRunKeys(List<dynamic> history) {
    final runKeys = Map<dynamic, String>.identity();
    bool isFirst = true;
    String? lastWorkspace;
    int runIndex = 0;
    for (final item in history) {
      final ws = item.workspaceName as String?;
      if (isFirst || ws != lastWorkspace) {
        runIndex++;
        lastWorkspace = ws;
        isFirst = false;
      }
      runKeys[item] = '${ws ?? ''}_$runIndex';
    }
    return runKeys;
  }
}
