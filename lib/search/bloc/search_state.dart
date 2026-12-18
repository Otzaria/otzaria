import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_query_snapshot.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

/// סנטינל לזיהוי "פרמטר לא הועבר" ב-copyWith כשהשדה nullable וצריך לאפשר
/// גם איפוס מפורש ל-null. בלי זה, `null` במשמעות "לא הועבר" ו"אפס אותי
/// במפורש" לא ניתנים להבחנה בחתימת copyWith רגילה.
const Object _unset = Object();

class SearchState {
  /// The search engine accepts requests whose offset plus limit fits this window.
  static const engineResultWindow = 1000000;

  final String? filterQuery;
  final List<SearchResult> results;
  final bool isLoading;

  /// הספירה הכוללת עדיין אינה סופית; אפס אינו מעיד שאין התאמות.
  final bool isCounting;
  final String searchQuery;
  final String negativeQuery;
  final SearchQuerySnapshot? executedQuery;
  final int totalResults;

  /// מספר הקבוצות כשהחיפוש רץ עם איחוד תוצאות (group_count מהמנוע);
  /// null בחיפוש שטוח. במצב מאוחד הרשימה והדפדוף נספרים בקבוצות, בעוד
  /// [totalResults] נשאר ספירת התוצאות הגולמית.
  final int? totalGroups;

  // מידע על ספירות לכל facet - מתעדכן עם כל חיפוש
  final Map<String, int> facetCounts;

  /// הספירה הכוללת עשויה להיות סופית כשהמיפוי לעץ הספרייה עדיין ממתין.
  final bool facetCountsPending;

  // הגדרות החיפוש מרוכזות במחלקה נפרדת
  final SearchConfiguration configuration;

  /// הודעת שגיאה אחרונה בחיפוש (קומפילציית רגקס, FFI וכד׳). null אם החיפוש
  /// האחרון הצליח או לא בוצע. ה-UI מציג את ההודעה במקום "אין תוצאות" כאשר
  /// `results` ריק ו-errorMessage לא null, כדי שתקלה לא תיראה כמו חיפוש ריק
  /// לגיטימי. השדה מתאפס בתחילת חיפוש חדש (clear-then-set), ונשמר אחרת.
  final String? errorMessage;

  /// `true` כאשר החיפוש הגיע למגבלת עיבוד במנוע, כך שהתוצאות או הספירה
  /// עלולות להיות חלקיות. מתאפס בתחילת כל חיפוש חדש.
  final bool resultsTruncated;

  /// `true` כשהחיפוש רץ זמן רב בלי שהתקבלה אף תוצאה; ה-UI מציע אז לעצור אותו.
  final bool isSlowSearch;

  /// `true` כשהמשתמש עצר את החיפוש הנוכחי, כדי שלא יוצג כ"אין תוצאות".
  final bool searchStopped;

  const SearchState({
    this.results = const [],
    this.isLoading = false,
    this.isCounting = false,
    this.searchQuery = '',
    this.negativeQuery = '',
    this.executedQuery,
    this.totalResults = 0,
    this.totalGroups,
    this.filterQuery,
    this.facetCounts = const {},
    this.facetCountsPending = false,
    this.configuration = const SearchConfiguration(),
    this.errorMessage,
    this.resultsTruncated = false,
    this.isSlowSearch = false,
    this.searchStopped = false,
  });

  SearchState copyWith({
    List<SearchResult>? results,
    bool? isLoading,
    bool? isCounting,
    String? searchQuery,
    String? negativeQuery,
    Object? executedQuery = _unset,
    int? totalResults,
    Object? totalGroups = _unset,
    String? filterQuery,
    Map<String, int>? facetCounts,
    bool? facetCountsPending,
    SearchConfiguration? configuration,
    Object? errorMessage = _unset,
    bool? resultsTruncated,
    bool? isSlowSearch,
    bool? searchStopped,
  }) {
    return SearchState(
      results: results ?? this.results,
      isLoading: isLoading ?? this.isLoading,
      isCounting: isCounting ?? this.isCounting,
      searchQuery: searchQuery ?? this.searchQuery,
      negativeQuery: negativeQuery ?? this.negativeQuery,
      executedQuery: identical(executedQuery, _unset)
          ? this.executedQuery
          : executedQuery as SearchQuerySnapshot?,
      totalResults: totalResults ?? this.totalResults,
      totalGroups: identical(totalGroups, _unset)
          ? this.totalGroups
          : totalGroups as int?,
      filterQuery: filterQuery,
      facetCounts: facetCounts ?? this.facetCounts,
      facetCountsPending: facetCountsPending ?? this.facetCountsPending,
      configuration: configuration ?? this.configuration,
      errorMessage: identical(errorMessage, _unset)
          ? this.errorMessage
          : errorMessage as String?,
      resultsTruncated: resultsTruncated ?? this.resultsTruncated,
      isSlowSearch: isSlowSearch ?? this.isSlowSearch,
      searchStopped: searchStopped ?? this.searchStopped,
    );
  }

  // Getters לנוחות גישה להגדרות (backward compatibility)
  int get distance => configuration.distance;
  SearchScope get proximityScope => configuration.proximityScope;
  WordMatchMode get wordMatchMode => configuration.wordMatchMode;
  int get wordMatchCount => configuration.wordMatchCount;
  bool get anyOrder => configuration.anyOrder;
  bool get fuzzy => configuration.fuzzy;
  bool get isAdvancedSearchEnabled => configuration.isAdvancedSearchEnabled;
  List<String> get currentFacets => configuration.currentFacets;
  List<String> get searchScopeFacets => configuration.searchScopeFacets;
  bool get hasNoSelectedFacets => searchScopeFacets.isEmpty;
  bool get hasScopedFacetFilter =>
      searchScopeFacets.isNotEmpty && !searchScopeFacets.contains('/');
  ResultsOrder get sortBy => configuration.sortBy;
  int get numResults => configuration.numResults;
  ResultGroupingMode get resultGrouping => configuration.resultGrouping;

  /// המונה שהרשימה והדפדוף נמדדים בו: קבוצות כשהאיחוד פעיל, אחרת תוצאות.
  int get displayTotal => totalGroups ?? totalResults;

  int get pageableTotal => displayTotal.clamp(0, engineResultWindow);
  bool get hasMoreEngineResults => results.length < pageableTotal;
}
