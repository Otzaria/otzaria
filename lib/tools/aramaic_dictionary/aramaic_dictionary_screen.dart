import 'dart:math' as math;

import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter/material.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart'
    show SuperListView;
import 'package:otzaria/core/messages/tools_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/aramaic_dictionary/widgets/aramaic_result_card.dart';
import 'package:otzaria/tools/dictionary/repository/dictionary_lookup_repository.dart';
import 'package:otzaria/tools/tool_query.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/controls/segmented_control.dart';
import 'package:otzaria/widgets/layout/tool_results_header.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/shortcuts/current_window_search_activator.dart';
import 'package:otzaria/widgets/layout/tool_scaffold.dart';

/// מסנן ערכים ש-[field] שלהם מכיל את [query] וממיין: מדויק < מתחיל ב- < מילה שלמה < מכיל.
/// בכל רמת התאמה "פשיטא" קודם, ובשוויון נשמר סדר הקלט (המיון של Dart אינו יציב).
@visibleForTesting
List<Map<String, String>> rankAramaicMatches(
  List<Map<String, String>> entries,
  String field,
  String query, {
  void Function()? debugOnRank,
}) {
  final wholeWord = RegExp('(^|\\s)${RegExp.escape(query)}(\$|\\s)');
  int rankOf(String text, int pos) {
    assert(() {
      debugOnRank?.call();
      return true;
    }());
    return text == query
        ? 0
        : pos == 0
        ? 1
        : wholeWord.hasMatch(text)
        ? 2
        : 3;
  }

  // בלי ה-Map ב-record (הערך נשלף לפי order): ב-AOT בדיקות הטיפוס של record
  // עם שדה גנרי מאטות את המיון פי 20.
  final ranked = <({int rank, bool other, int pos, int length, int order})>[];
  for (final (order, entry) in entries.indexed) {
    final text = entry[field]!;
    final pos = text.indexOf(query);
    if (pos < 0) continue;
    final rank = rankOf(text, pos);
    final other =
        (entry['dictionary'] ?? AramaicDictionaryEntry.peshitaDictionary) !=
        AramaicDictionaryEntry.peshitaDictionary;
    ranked.add((
      rank: rank,
      other: other,
      pos: pos,
      length: text.length,
      order: order,
    ));
  }
  ranked.sort((a, b) {
    final rankCompare = a.rank.compareTo(b.rank);
    if (rankCompare != 0) return rankCompare;
    if (a.other != b.other) return a.other ? 1 : -1;
    final posCompare = a.pos.compareTo(b.pos);
    if (posCompare != 0) return posCompare;
    final lengthCompare = a.length.compareTo(b.length);
    if (lengthCompare != 0) return lengthCompare;
    return a.order.compareTo(b.order);
  });
  return [for (final r in ranked) entries[r.order]];
}

/// שורות החיפוש של המסך. שדה העברית נבנה בנפרד ([fillHebrewPlain]) כי הוא יקר.
@visibleForTesting
List<Map<String, String>> buildAramaicRows(
  List<AramaicDictionaryEntry> entries,
  List<String> normalizedKeys,
) => [
  for (final (index, entry) in entries.indexed)
    <String, String>{
      'aramaic': entry.aramaic,
      'hebrew': entry.hebrew,
      'dictionary': entry.dictionary,
      // שדות החיפוש בלי ניקוד, כדי שהקלדה רגילה תמצא ערכים מנוקדים.
      // המפתח הארמי הוא אותו מפתח מנורמל שבו משתמשים תפריט ההקשר וה-API.
      'aramaicPlain': normalizedKeys[index],
    },
];

/// ממלא 'hebrewPlain' לחיפוש עברי→ארמי, רק כשצריך אותו.
@visibleForTesting
void fillHebrewPlain(List<Map<String, String>> rows) {
  for (final row in rows) {
    assert(() {
      DictionaryLookupRepository.debugOnHebrewMeaningParse?.call();
      return true;
    }());
    row['hebrewPlain'] = removeVolwels(
      AramaicDictionaryEntryPresentation.parse(
        row['hebrew']!,
      ).meanings.map((meaning) => meaning.hebrewText).join(' '),
    );
  }
}

/// ממזג תוצאות בעלות אותו מפתח, גם ממילונים שונים, לכרטיס אחד עם כל הפירושים.
/// פירושי "פשיטא" קודמים; פירוש זהה שחוזר אינו מוצג פעמיים.
@visibleForTesting
List<Map<String, String>> mergeAramaicMatches(
  List<Map<String, String>> ranked,
) {
  final groups = <String, List<Map<String, String>>>{};
  for (final entry in ranked) {
    (groups[entry['aramaicPlain']!] ??= []).add(entry);
  }

  return [
    for (final group in groups.values)
      if (group.length == 1)
        group.single
      else
        _mergeGroup([
          ...group.where((e) => !_isOtherDictionary(e)),
          ...group.where(_isOtherDictionary),
        ]),
  ];
}

bool _isOtherDictionary(Map<String, String> entry) =>
    (entry['dictionary'] ?? AramaicDictionaryEntry.peshitaDictionary) !=
    AramaicDictionaryEntry.peshitaDictionary;

Map<String, String> _mergeGroup(List<Map<String, String>> group) => {
  ...group.first,
  'hebrew': DictionaryLookupRepository.mergeAramaicMeanings(
    group.map((e) => e['hebrew']!),
  ),
  'hebrewPlain': group.map((e) => e['hebrewPlain'] ?? '').join(' '),
};

/// כמה ערכים מוצגים בעיון בלי חיפוש, וכמה נוספים בכל "הצג עוד" (#7872).
const int kAramaicBrowseStep = 20;

class AramaicDictionaryScreen extends StatefulWidget {
  const AramaicDictionaryScreen({super.key, this.repository, this.queryInbox});

  final DictionaryLookupRepository? repository;
  final ToolQueryInbox? queryInbox;

  @override
  State<AramaicDictionaryScreen> createState() =>
      _AramaicDictionaryScreenState();
}

class _AramaicDictionaryScreenState extends State<AramaicDictionaryScreen>
    with ToolQueryConsumer {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  late final DictionaryLookupRepository _dictionaryRepository =
      widget.repository ?? DictionaryLookupRepository.instance;
  List<Map<String, String>> _dictionaryData = [];
  List<Map<String, String>> _filteredResults = [];
  // כל הערכים, ערך אחד לכל מפתח, לפי האלף-בית; נבנה רק בעיון הראשון.
  List<Map<String, String>>? _browseEntries;
  int _browseCount = kAramaicBrowseStep;
  bool _isLoading = true;
  bool _loadFailed = false;
  bool _isHebrewToAramaic = false;
  bool _hebrewPlainReady = false;
  String _query = '';

  @override
  ToolQueryInbox? get toolQueryInbox => widget.queryInbox;

  @override
  bool get canApplyToolQuery => !_isLoading;

  @override
  void applyToolQuery(ToolQuery query) {
    _isHebrewToAramaic = query.hebrewToAramaic;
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
      await _dictionaryRepository.ensureAramaicLoaded();
      final entries = _dictionaryRepository.getAllAramaicEntries();
      final normalizedKeys = _dictionaryRepository.getAramaicNormalizedKeys();

      if (!mounted) return;

      setState(() {
        _dictionaryData = buildAramaicRows(entries, normalizedKeys);
        _browseEntries = null;
        _hebrewPlainReady = false;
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

  void _performSearch(String query) {
    query = _isHebrewToAramaic
        ? _dictionaryRepository.normalizeHebrewMeaningQuery(query)
        : _dictionaryRepository.normalizeAramaicQuery(query);

    if (query.isEmpty) {
      setState(() {
        _query = '';
        _filteredResults = [];
      });
      return;
    }

    if (_isHebrewToAramaic && !_hebrewPlainReady) {
      fillHebrewPlain(_dictionaryData);
      _hebrewPlainReady = true;
    }
    final field = _isHebrewToAramaic ? 'hebrewPlain' : 'aramaicPlain';
    setState(() {
      _query = query;
      _filteredResults = mergeAramaicMatches(
        rankAramaicMatches(_dictionaryData, field, query),
      );
    });
  }

  void _setDirection(bool hebrewToAramaic) {
    setState(() => _isHebrewToAramaic = hebrewToAramaic);
    _performSearch(_searchController.text);
    _searchFocusNode.requestFocus();
  }

  void _searchFor(String text, {required bool hebrewToAramaic}) {
    _isHebrewToAramaic = hebrewToAramaic;
    fillSearchField(_searchController, text);
    _performSearch(text);
    _searchFocusNode.requestFocus();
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
            icon: OtzariaIcons.search_in_text_24_regular,
            hintText: _isHebrewToAramaic
                ? 'חפש מילה בעברית...'
                : 'חפש מילה בארמית...',
            autofocus: true,
            onChanged: _performSearch,
            onClear: () => setState(() {
              _query = '';
              _filteredResults = [];
            }),
          ),
        ),
      ),
      body: Column(
        children: [
          _buildDirectionToggle(),
          if (_query.isNotEmpty && _filteredResults.isNotEmpty)
            ToolResultsHeader(
              label: _filteredResults.length == 1
                  ? 'ערך אחד'
                  : '${_filteredResults.length} ערכים',
            ),
          Expanded(child: _buildResultsList()),
        ],
      ),
    );
  }

  Widget _buildDirectionToggle() {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppTokens.spaceMD,
        vertical: AppTokens.spaceSM,
      ),
      child: Center(
        child: AppSegmentedControl<bool>(
          options: const [
            SegmentOption(value: false, label: 'ארמית לעברית'),
            SegmentOption(value: true, label: 'עברית לארמית'),
          ],
          currentValue: _isHebrewToAramaic,
          onChanged: _setDirection,
        ),
      ),
    );
  }

  /// בלי מילת חיפוש: כל הערכים כמו במילון רגיל, [kAramaicBrowseStep] בכל פעם.
  Widget _buildBrowseList() {
    final entries = _browseEntries ??= mergeAramaicMatches(_dictionaryData)
      ..sort((a, b) => a['aramaicPlain']!.compareTo(b['aramaicPlain']!));
    if (entries.isEmpty) {
      return const OtzariaEmptyState(
        icon: OtzariaIcons.alef_near_alef_stam_24_filled,
        title: 'הזן מילה לחיפוש במילון',
      );
    }
    final shown = math.min(_browseCount, entries.length);
    final remaining = entries.length - shown;
    return SuperListView.builder(
      padding: const EdgeInsets.all(AppTokens.spaceMD),
      itemCount: shown + (remaining > 0 ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == shown) {
          return Center(
            child: ActionButton.ghost(
              text: 'הצג עוד ($remaining)',
              onPressed: () =>
                  setState(() => _browseCount += kAramaicBrowseStep),
            ),
          );
        }
        final entry = entries[index];
        return AramaicResultCard(
          aramaic: entry['aramaic']!,
          hebrew: entry['hebrew']!,
          onSearch: _searchFor,
        );
      },
    );
  }

  Widget _buildResultsList() {
    if (_searchController.text.trim().isEmpty) return _buildBrowseList();

    if (_filteredResults.isEmpty) {
      // הצעה בלבד, בכיוון ארמי-עברי: המילה עם קידומת נפוצה. אינה מוצגת כפירוש.
      final suggestion = _isHebrewToAramaic
          ? null
          : _dictionaryRepository.suggestAramaicBaseWord(_query);
      return OtzariaEmptyState(
        icon: OtzariaIcons.search_24_regular,
        title: 'לא נמצאו תוצאות',
        message: suggestion == null
            ? null
            : 'ייתכן שזו המילה "${suggestion.word}" עם הקידומת "${suggestion.prefix}". זו הצעה בלבד.',
        action: suggestion == null
            ? null
            : ActionButton.neutral(
                text: 'חפש "${suggestion.word}"',
                onPressed: () =>
                    _searchFor(suggestion.word, hebrewToAramaic: false),
              ),
      );
    }

    return SuperListView.builder(
      padding: const EdgeInsets.all(AppTokens.spaceMD),
      itemCount: _filteredResults.length,
      itemBuilder: (context, index) {
        final entry = _filteredResults[index];
        return AramaicResultCard(
          aramaic: entry['aramaic']!,
          hebrew: entry['hebrew']!,
          query: _query,
          queryIsAramaic: !_isHebrewToAramaic,
          onSearch: _searchFor,
        );
      },
    );
  }
}
