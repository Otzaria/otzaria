import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:otzaria/search/in_book_search_preferences.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_defaults.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/utils/in_book_search_routing.dart';
import 'package:otzaria/search/utils/user_regex_query.dart';
import 'package:otzaria/search/view/search_dialog.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;

/// The settings of an in-book search besides the query, shared by the text
/// and PDF search panes: the mode, the distance, the match policy and the
/// per-word options.
@immutable
class InBookSearchSettings {
  const InBookSearchSettings({
    this.searchOptions = const {},
    this.alternativeWords = const {},
    this.spacingValues = const {},
    this.searchMode = SearchMode.exact,
    this.distance = 0,
    SearchMatchPolicy matchPolicy = SearchMatchPolicy.standard,
    this.optionsForEveryWord,
    this.query,
  }) : requestedMatchPolicy = matchPolicy;

  /// The settings a new in-book search starts with: the defaults saved with
  /// "קבע כברירת מחדל", whose word options apply to every word typed.
  factory InBookSearchSettings.savedDefaults() {
    if (!Settings.isInitialized) return const InBookSearchSettings();
    final mode = SearchDefaults.loadModeDefault(
      scope: SearchDefaultsScope.inBook,
    );
    final policy = SearchDefaults.loadMatchPolicyDefault(
      scope: SearchDefaultsScope.inBook,
    );
    return InBookSearchSettings(
      searchMode: mode,
      distance: mode == SearchMode.fuzzy
          ? kMaxFuzzyDistance
          : SearchDefaults.loadDistanceDefault(
              mode,
              scope: SearchDefaultsScope.inBook,
            ),
      matchPolicy: SearchConfiguration(
        searchMode: mode,
        proximityScope: policy.proximityScope,
        wordMatchMode: policy.wordMatchMode,
        wordMatchCount: policy.wordMatchCount,
        anyOrder: SearchDefaults.loadAnyOrderDefault(
          scope: SearchDefaultsScope.inBook,
        ),
      ).matchPolicy,
      optionsForEveryWord: SearchQueryBuilder.normalizeGlobalOptionsForMode(
        mode,
        mode == SearchMode.exact
            ? SearchDefaults.loadExactDefaults(
                scope: SearchDefaultsScope.inBook,
              )
            : SearchDefaults.loadDefaults(scope: SearchDefaultsScope.inBook),
      ),
    );
  }

  /// The settings submitted in the advanced search dialog, with the per-word
  /// options normalized for the chosen mode.
  factory InBookSearchSettings.fromDialogResult(SearchDialogResult result) {
    final normalized = SearchQueryBuilder.normalizeParametersForMode(
      result.searchMode,
      customSpacing: result.spacingValues,
      alternativeWords: result.alternativeWords,
      searchOptions: result.searchOptions,
    );
    return InBookSearchSettings(
      searchOptions: normalized.searchOptions,
      alternativeWords: normalized.alternativeWords,
      spacingValues: normalized.customSpacing,
      searchMode: result.searchMode,
      distance: result.distance,
      matchPolicy: result.searchTemplate?.requestedPolicy ?? result.matchPolicy,
      optionsForEveryWord: result.searchTemplate?.wordDefaults,
    ).forQuery(searchableInBookQuery(result.query) ?? '');
  }

  final Map<String, Map<String, bool>> searchOptions;
  final Map<int, List<String>> alternativeWords;
  final Map<String, String> spacingValues;
  final SearchMode searchMode;
  final int distance;

  /// המדיניות שהמשתמש בחר; [matchPolicy] היא מה שחל בפועל על [query].
  final SearchMatchPolicy requestedMatchPolicy;

  /// השאילתה שאליה הותאמו ההגדרות ב-[forQuery], או null לפני כן.
  final String? query;

  SearchMatchPolicy get matchPolicy {
    final query = this.query;
    return query == null
        ? requestedMatchPolicy
        : requestedMatchPolicy.forQuery(query);
  }

  /// Word options that apply to every word of whatever query is typed, or
  /// null when [searchOptions] were chosen for a specific query.
  final Map<String, bool>? optionsForEveryWord;

  InBookSearchTemplate? get template {
    final defaults = optionsForEveryWord;
    if (defaults == null && requestedMatchPolicy.isStandard) return null;
    return InBookSearchTemplate(
      wordDefaults: defaults,
      requestedPolicy: requestedMatchPolicy,
    );
  }

  /// These settings with [optionsForEveryWord] spread over the words of
  /// [query].
  InBookSearchSettings forQuery(String query) {
    final options = optionsForEveryWord;
    if (options == null) {
      return InBookSearchSettings(
        searchOptions: searchOptions,
        alternativeWords: alternativeWords,
        spacingValues: spacingValues,
        searchMode: searchMode,
        distance: distance,
        matchPolicy: requestedMatchPolicy,
        query: query,
      );
    }
    return InBookSearchSettings(
      searchOptions: SearchQueryBuilder.expandGlobalOptionsToWords(
        query,
        options,
      ),
      alternativeWords: alternativeWords,
      spacingValues: spacingValues,
      searchMode: searchMode,
      distance: distance,
      matchPolicy: requestedMatchPolicy,
      optionsForEveryWord: options,
      query: query,
    );
  }

  /// Whether the search runs as the local literal scan.
  bool get isSimpleSearch => InBookSearchRouting.canRunAsSimpleSearch(
    searchMode: searchMode,
    distance: _appliesDistance ? distance : 0,
    searchOptions: searchOptions,
    alternativeWords: alternativeWords,
    spacingValues: spacingValues,
    matchPolicy: matchPolicy,
  );

  /// מרווח שמור אינו חוסם חלק ממילה; regex ושאילתה לא ידועה שומרים
  /// על הניתוב המקורי כדי שלא לאבד את פענוח ההדגשה.
  bool get _appliesDistance {
    final query = this.query;
    return distance > 0 &&
        (query == null ||
            UserRegexQuery.isValid(query) ||
            SearchQueryBuilder.hasMultipleWords(query));
  }

  /// The per-word options that apply to [searchMode].
  SearchModeScopedParameters get activeParameters =>
      SearchQueryBuilder.normalizeParametersForMode(
        searchMode,
        customSpacing: spacingValues,
        alternativeWords: alternativeWords,
        searchOptions: searchOptions,
      );
}

/// מקור השאילתה והעדפת "מילים שלמות בלבד", המשותפים לחלוניות הטקסט וה-PDF.
class InBookSearchQueryState {
  // הגדרות מתוצאה גלובלית חלות רק על השאילתה שהגיעה איתן.
  String? _carriedQuery;
  bool _wholeWord = InBookSearchPreferences.loadWholeWord();
  bool get wholeWord => _wholeWord;
  InBookSearchOrigin get origin => _carriedQuery == null
      ? InBookSearchOrigin.inBook
      : InBookSearchOrigin.globalResult;

  /// [query] הגיעה מ-[origin]. ההעדפה גלובלית ונקראת מחדש: החלפת המתג בטאב
  /// אחר משאירה כאן ערך ישן, וההדגשה בספר הייתה סותרת את התוצאות.
  void open(String query, InBookSearchOrigin origin) {
    _wholeWord = InBookSearchPreferences.loadWholeWord();
    _carriedQuery = origin == InBookSearchOrigin.globalResult
        ? searchableInBookQuery(query)
        : null;
  }

  void dropCarried() => _carriedQuery = null;

  /// מבטל את ההורשה כשהשאילתה נערכה, ומחזיר אם בוטלה.
  bool dropCarriedIfEdited(String? query) {
    if (_carriedQuery == null || query == _carriedQuery) return false;
    _carriedQuery = null;
    return true;
  }

  void toggleWholeWord() {
    _carriedQuery = null;
    unawaited(InBookSearchPreferences.saveWholeWord(_wholeWord = !_wholeWord));
  }
}

/// The query an in-book search runs for [raw]: trimmed and without nikud (a
/// valid `/…/` as typed), or null when there is nothing to search for.
String? searchableInBookQuery(String raw) {
  var query = raw.trim();
  if (UserRegexQuery.isValid(query)) return query;
  if (utils.hasNikud(query)) {
    query = utils.removeVolwels(query);
  }
  return query.isEmpty ? null : query;
}

/// [searchableInBookQuery] with the whitespace at the edges of [raw] kept: in
/// partial-word search it anchors the match to a word start or end.
String? searchableInBookQueryWithEdges(String raw) {
  final query = searchableInBookQuery(raw);
  if (query == null || UserRegexQuery.isValid(query)) return query;
  final leading = raw.substring(0, raw.length - raw.trimLeft().length);
  final trailing = raw.substring(raw.trimRight().length);
  return '$leading$query$trailing';
}

/// Searches [bookRange] (or the legacy facet [bookPath]) for [query] through the
/// search engine, with [settings], in the book's order.
Future<List<SearchResult>> searchBookWithEngine(
  SearchRepository repository, {
  required String query,
  String? bookPath,
  required int limit,
  required InBookSearchSettings settings,
  BookLineRange? bookRange,
  int? cancelRequestId,
}) async {
  if (_searchesSmartLexical(settings, query)) {
    if (limit <= 0) return const [];
    return repository.searchSmartLexical(
      SearchEngineRequest(
        query: query,
        facets: _inBookFacets(bookPath, bookRange),
        lineRanges: bookRange == null ? null : [bookRange],
        limit: limit,
        searchMode: SearchMode.fuzzy,
        distance: settings.distance,
        order: ResultsOrder.catalogue,
        cancelRequestId: cancelRequestId,
      ),
    );
  }
  return repository.searchTexts(
    inBookSearchRequest(
      query: query,
      bookPath: bookPath,
      limit: limit,
      settings: settings,
      bookRange: bookRange,
      cancelRequestId: cancelRequestId,
    ),
  );
}

bool _searchesSmartLexical(InBookSearchSettings settings, String query) =>
    settings.searchMode == SearchMode.fuzzy &&
    settings.matchPolicy.querySemantics == SearchQuerySemantics.smart &&
    !UserRegexQuery.isValid(query);

/// The [kInBookResultsShown] hits of [bookRange] around [anchorLine], half of
/// them before it when the book has enough (issue #8405); null when [first],
/// the [kInBookEngineFetchLimit] first hits in the book's order, already holds
/// them. The engine keeps the search, so the count of the whole range and the
/// page after it read no index again. The smart search has no count: it keeps
/// the first hits.
Future<List<SearchResult>?> searchBookAroundLine(
  SearchRepository repository, {
  required List<SearchResult> first,
  required int anchorLine,
  required String query,
  required InBookSearchSettings settings,
  required BookLineRange bookRange,
  int? cancelRequestId,
}) async {
  const half = kInBookResultsShown ~/ 2;
  if (first.length <= kInBookResultsShown ||
      first[half].segment.toInt() >= anchorLine ||
      _searchesSmartLexical(settings, query)) {
    return null;
  }
  final whole = inBookSearchRequest(
    query: query,
    limit: 1,
    settings: settings,
    bookRange: bookRange,
    cancelRequestId: cancelRequestId,
  );
  final before = await repository.searchTextsAndCount(
    whole.copyWith(
      lineRanges: [
        BookLineRange(
          filePath: bookRange.filePath,
          start: bookRange.start,
          end: anchorLine,
        ),
      ],
    ),
  );
  final total = (await repository.searchTextsAndCount(whole)).totalCount;
  final last = total > kInBookResultsShown ? total - kInBookResultsShown : 0;
  return repository.searchTexts(
    whole.copyWith(
      offset: (before.totalCount - half).clamp(0, last),
      limit: kInBookResultsShown,
    ),
  );
}

List<String> _inBookFacets(String? path, BookLineRange? range) {
  // Some PDFs share a filesystem path across catalogue entries. Preserve
  // their identifying facet as well as the exact native range.
  if (path != null && path.isNotEmpty) return [path];
  if (range == null) throw ArgumentError('Missing book identity');
  return const [];
}

SearchEngineRequest inBookSearchRequest({
  required String query,
  String? bookPath,
  int limit = 0,
  required InBookSearchSettings settings,
  BookLineRange? bookRange,
  int? cancelRequestId,
}) {
  final parameters = settings.activeParameters;
  final policy = settings.requestedMatchPolicy.forQuery(query);
  return SearchEngineRequest(
    query: query,
    facets: _inBookFacets(bookPath, bookRange),
    lineRanges: bookRange == null ? null : [bookRange],
    limit: limit,
    searchOptions: parameters.searchOptions,
    alternativeWords: parameters.alternativeWords,
    customSpacing: parameters.customSpacing,
    distance: settings.distance,
    negativeDistance: settings.distance,
    searchMode: settings.searchMode,
    scope: policy.proximityScope,
    negativeScope: policy.proximityScope,
    wordMatchMode: policy.wordMatchMode,
    wordMatchCount: policy.wordMatchCount,
    anyOrder: policy.anyOrder,
    order: ResultsOrder.catalogue,
    cancelRequestId: cancelRequestId,
  );
}

/// מזהה הביטול של חיפוש המנוע האחרון בחלונית חיפוש בתוך ספר.
/// חיפוש חדש או סגירת החלונית עוצרים במנוע את הקודם, שאחרת ממשיך לרוץ ברקע.
class InBookEngineSearchCancellation {
  InBookEngineSearchCancellation(this._repository);

  final SearchRepository _repository;
  int? _id;

  /// מבטל את החיפוש הקודם ומחזיר מזהה לחיפוש החדש.
  int next() {
    cancel();
    return _id = LexicalSearchRequestIds.next();
  }

  void cancel() {
    final id = _id;
    if (id == null) return;
    _id = null;
    unawaited(
      _repository.cancelLexicalSearch(id).catchError((Object error) {
        debugPrint('In-book search cancel failed: $error');
      }),
    );
  }
}

/// How many results an in-book search pane shows.
const int kInBookResultsShown = 1000;

/// One extra matching row distinguishes a full page from a truncated result.
const int kInBookEngineFetchLimit = kInBookResultsShown + 1;

/// The first [kInBookResultsShown] of [results], and whether any were left
/// out.
({List<T> shown, bool truncated}) limitInBookResults<T>(List<T> results) => (
  shown: results.take(kInBookResultsShown).toList(growable: false),
  truncated: results.length > kInBookResultsShown,
);
