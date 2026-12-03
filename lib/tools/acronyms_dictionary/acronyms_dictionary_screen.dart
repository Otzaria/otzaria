import 'package:flutter/material.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart'
    show SuperListView;
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/layout/tool_results_header.dart';
import 'package:otzaria/widgets/layout/tool_scaffold.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/core/messages/tools_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/tools/acronyms_dictionary/widgets/acronym_result_card.dart';
import 'package:otzaria/tools/dictionary/repository/dictionary_lookup_repository.dart';
import 'package:otzaria/tools/tool_query.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/shortcuts/current_window_search_activator.dart';

class AcronymsDictionaryScreen extends StatefulWidget {
  const AcronymsDictionaryScreen({
    super.key,
    this.repository,
    this.queryInbox,
  });

  final DictionaryLookupRepository? repository;
  final ToolQueryInbox? queryInbox;

  @override
  State<AcronymsDictionaryScreen> createState() =>
      _AcronymsDictionaryScreenState();
}

class _AcronymsDictionaryScreenState extends State<AcronymsDictionaryScreen>
    with ToolQueryConsumer {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  late final DictionaryLookupRepository _dictionaryRepository =
      widget.repository ?? DictionaryLookupRepository.instance;
  List<AcronymCatalogEntry> _catalog = [];
  List<AcronymCatalogEntry> _filteredResults = [];
  bool _isLoading = true;
  bool _loadFailed = false;

  @override
  ToolQueryInbox? get toolQueryInbox => widget.queryInbox;

  @override
  bool get canApplyToolQuery => !_isLoading;

  @override
  void applyToolQuery(ToolQuery query) {
    fillSearchField(_searchController, query.text);
    _performSearch(query.text);
  }

  @override
  void initState() {
    super.initState();
    _loadDictionary();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _searchFocusNode.requestFocus(),
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadDictionary() async {
    if (!_isLoading) {
      setState(() {
        _isLoading = true;
        _loadFailed = false;
      });
    }
    try {
      await _dictionaryRepository.ensureAcronymsLoaded();

      if (!mounted) return;

      setState(() {
        _catalog = _dictionaryRepository.getAcronymSearchCatalog();
        _isLoading = false;
      });
      // השדה גלוי גם בטעינה, ומה שהוקלד בה מחפש עכשיו במילון הטעון.
      _performSearch(_searchController.text);
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _isLoading = false;
        _loadFailed = true;
      });
      UiSnack.showError(ToolsMessages.dictionaryLoadError(e));
    }
    consumeToolQuery();
  }

  // השאילתה הקודמת וההתאמות שלה, בסדר הקטלוג שבו נמצאו.
  List<AcronymCatalogEntry> _lastCatalog = const [];
  String _lastQuery = '';
  String _lastNormalizedQuery = '';
  List<AcronymCatalogEntry> _lastMatches = const [];

  void _performSearch(String query) {
    query = query.trim();

    if (query.isEmpty) {
      _lastQuery = '';
      setState(() {
        _filteredResults = [];
      });
      return;
    }

    final normalizedQuery = _dictionaryRepository.normalizeAcronymQuery(query);

    // שאילתה שמכילה את הקודמת (גם אחרי נרמול) מתאימה רק למה שהתאים לקודמת.
    final narrows =
        identical(_lastCatalog, _catalog) &&
        _lastQuery.isNotEmpty &&
        query.contains(_lastQuery) &&
        (normalizedQuery.isEmpty ||
            (_lastNormalizedQuery.isNotEmpty &&
                normalizedQuery.contains(_lastNormalizedQuery)));
    final matches = <AcronymCatalogEntry>[];
    // הקטלוג כבר ממוין לפי שוברי השוויון של הדירוג (אורך ואז א"ב), ולכן די
    // לקבץ לפי _matchRank (0–4) בלי למיין.
    final byRank = List.generate(5, (_) => <AcronymCatalogEntry>[]);
    for (final entry in narrows ? _lastMatches : _catalog) {
      if (entry.displayAcronym.contains(query) ||
          (normalizedQuery.isNotEmpty &&
              entry.normalizedKey.contains(normalizedQuery)) ||
          entry.meanings.any((meaning) => meaning.contains(query))) {
        matches.add(entry);
        byRank[_matchRank(entry, query, normalizedQuery)].add(entry);
      }
    }
    _lastCatalog = _catalog;
    _lastQuery = query;
    _lastNormalizedQuery = normalizedQuery;
    _lastMatches = matches;

    setState(() {
      _filteredResults = [for (final group in byRank) ...group];
    });
  }

  /// דירוג התאמת מפתח לשאילתה: נמוך = דומה יותר.
  /// התאמה מדויקת < מתחיל ב- < מכיל < התאמה בפירוש בלבד.
  int _matchRank(
    AcronymCatalogEntry entry,
    String query,
    String normalizedQuery,
  ) {
    final key = entry.displayAcronym;
    if (key == query) return 0;
    if (key.startsWith(query)) return 1;
    if (key.contains(query)) return 2;
    if (normalizedQuery.isNotEmpty &&
        entry.normalizedKey.contains(normalizedQuery)) {
      return 3;
    }
    return 4;
  }

  @override
  Widget build(BuildContext context) {
    return ToolScaffold(
      onSearchShortcut: _searchFocusNode.requestFocus,
      searchShortcut: currentWindowSearchActivator(context),
      loading: _isLoading,
      loadError: _loadFailed ? 'טעינת המילון נכשלה' : null,
      onRetry: _loadDictionary,
      topBar: AppTopBar(
        center: AppTopBarField(
          child: OtzariaSearchField(
            controller: _searchController,
            focusNode: _searchFocusNode,
            icon: OtzariaIcons.search_in_quote_24_regular,
            hintText: 'חפש ראשי תיבות...',
            autofocus: true,
            onChanged: _performSearch,
            onClear: () => setState(() => _filteredResults = []),
          ),
        ),
      ),
      body: _buildResultsList(),
    );
  }

  Widget _buildResultsList() {
    if (_searchController.text.isEmpty) {
      return const OtzariaEmptyState(
        icon: FluentIcons.text_quote_24_regular,
        title: 'הזן ראשי תיבות לחיפוש במילון',
      );
    }

    if (_filteredResults.isEmpty) {
      return const OtzariaEmptyState(
        icon: OtzariaIcons.search_24_regular,
        title: 'לא נמצאו תוצאות',
      );
    }

    return Column(
      children: [
        ToolResultsHeader(
          label: _filteredResults.length == 1
              ? 'תוצאה אחת'
              : '${_filteredResults.length} תוצאות',
        ),
        Expanded(
          child: SuperListView.builder(
            padding: const EdgeInsets.all(AppTokens.spaceMD),
            itemCount: _filteredResults.length,
            itemBuilder: (context, index) {
              final entry = _filteredResults[index];
              return AcronymResultCard(
                acronym: entry.displayAcronym,
                meanings: entry.meanings,
              );
            },
          ),
        ),
      ],
    );
  }
}
