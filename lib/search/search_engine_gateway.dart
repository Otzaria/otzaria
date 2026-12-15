import 'dart:async';
import 'dart:collection';

import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria/search/utils/user_regex_query.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text_utils;
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

/// סנטינל ל-copyWith: מבדיל בין "פרמטר לא הועבר" לבין "אפס במפורש ל-null"
/// עבור שדות nullable (ראה [SearchEngineRequest.copyWith]).
const Object _unset = Object();

/// בקשת חיפוש אחידה שמגיעה משכבת האפליקציה אל מנוע החיפוש.
///
/// המחלקה מכילה את בחירות ה-UI והניווט בלבד. מנוע החיפוש אחראי לכל
/// המשמעות האלגוריתמית של סוגי החיפוש.
class SearchEngineRequest {
  final String query;
  final List<String> facets;
  final List<BookLineRange>? lineRanges;
  final int limit;
  final int offset;
  final ResultsOrder order;
  final SearchMode searchMode;
  final int distance;
  final String negativeQuery;
  final int negativeDistance;

  /// טווח הקרבה בין מילות שאילתה מרובת-מילים במצב המתקדם: מרווח מילים
  /// (סדר + מרחק), אותה פסקה, או אותה כותרת. רלוונטי רק ל-searchMode
  /// advanced — המצבים המדויק והמקורב מתעלמים ממנו.
  final SearchScope scope;
  final SearchScope negativeScope;

  /// כמה ממילות השאילתה חייבות להופיע בתוצאה (מצב מתקדם בלבד):
  /// כולן (ברירת המחדל) / מילה אחת / רוב / לפחות [wordMatchCount].
  /// בכל מצב שאינו all המנוע מוותר על דרישת הסדר והמרחק.
  final WordMatchMode wordMatchMode;

  /// מספר המילים הנדרש כש-[wordMatchMode] הוא atLeast; המנוע חותך
  /// לטווח החוקי.
  final int? wordMatchCount;
  final Map<String, String> customSpacing;
  final Map<String, String> negativeCustomSpacing;
  final Map<int, List<String>> alternativeWords;
  final Map<int, List<String>> negativeAlternativeWords;
  final Map<String, Map<String, bool>> searchOptions;
  final Map<String, Map<String, bool>> negativeSearchOptions;

  /// חיפוש מנוקד: ניקוד שהוקלד נדרש להופיע בטקסט; חל רק על שורות מנוקדות
  /// באינדקס. ברירת מחדל כבוי — חיפוש רגיל מתעלם מניקוד לחלוטין.
  final bool matchNikud;

  /// כמו [matchNikud] עבור טעמי המקרא.
  final bool matchTaamim;

  /// איחוד תוצאות במנוע: `null` = רשימה שטוחה (ההתנהגות הרגילה);
  /// [ResultGrouping.sameSection] = כרטיס אחד לכל סעיף עם מונה "נמצאו X
  /// תוצאות בטווח"; [ResultGrouping.identicalText] = איחוד שורות זהות
  /// חוצה-ספרים. limit/offset נספרים בקבוצות כשהאיחוד פעיל.
  final ResultGrouping? grouping;

  /// מילות השאילתה בכל סדר בתוך חלון המרווח (גם בשאילתה השלילית). המנוע
  /// מתעלם ממנו כשיש מרווחים ידניים; הבונה מעביר את הערך האפקטיבי.
  final bool anyOrder;

  /// מזהה הבקשה שמבטל במנוע את כל קריאות החיפוש הזה
  /// ([SearchEngineOperations.cancelLexicalSearch]); null — אין ביטול.
  final int? cancelRequestId;

  /// תמונת התוצאות שכבר מוצגות, לבדיקת דפדוף מול אותו דור אינדקס.
  final String? expectedSnapshot;

  const SearchEngineRequest({
    required this.query,
    required this.facets,
    this.lineRanges,
    this.limit = 0,
    this.offset = 0,
    this.order = ResultsOrder.relevance,
    this.searchMode = SearchMode.exact,
    this.distance = 0,
    this.negativeQuery = '',
    this.negativeDistance = 0,
    this.scope = SearchScope.wordDistance,
    this.negativeScope = SearchScope.wordDistance,
    this.customSpacing = const {},
    this.negativeCustomSpacing = const {},
    this.alternativeWords = const {},
    this.negativeAlternativeWords = const {},
    this.searchOptions = const {},
    this.negativeSearchOptions = const {},
    this.matchNikud = false,
    this.matchTaamim = false,
    this.grouping,
    this.wordMatchMode = WordMatchMode.all,
    this.wordMatchCount,
    this.anyOrder = false,
    this.cancelRequestId,
    this.expectedSnapshot,
  });

  SearchEngineRequest copyWith({
    String? query,
    List<String>? facets,
    Object? lineRanges = _unset,
    int? limit,
    int? offset,
    ResultsOrder? order,
    SearchMode? searchMode,
    int? distance,
    String? negativeQuery,
    int? negativeDistance,
    SearchScope? scope,
    SearchScope? negativeScope,
    Map<String, String>? customSpacing,
    Map<String, String>? negativeCustomSpacing,
    Map<int, List<String>>? alternativeWords,
    Map<int, List<String>>? negativeAlternativeWords,
    Map<String, Map<String, bool>>? searchOptions,
    Map<String, Map<String, bool>>? negativeSearchOptions,
    bool? matchNikud,
    bool? matchTaamim,
    Object? grouping = _unset,
    WordMatchMode? wordMatchMode,
    Object? wordMatchCount = _unset,
    bool? anyOrder,
    Object? cancelRequestId = _unset,
    Object? expectedSnapshot = _unset,
  }) {
    return SearchEngineRequest(
      cancelRequestId: identical(cancelRequestId, _unset)
          ? this.cancelRequestId
          : cancelRequestId as int?,
      expectedSnapshot: identical(expectedSnapshot, _unset)
          ? this.expectedSnapshot
          : expectedSnapshot as String?,
      query: query ?? this.query,
      facets: facets ?? this.facets,
      lineRanges: identical(lineRanges, _unset)
          ? this.lineRanges
          : lineRanges as List<BookLineRange>?,
      limit: limit ?? this.limit,
      offset: offset ?? this.offset,
      order: order ?? this.order,
      searchMode: searchMode ?? this.searchMode,
      distance: distance ?? this.distance,
      negativeQuery: negativeQuery ?? this.negativeQuery,
      negativeDistance: negativeDistance ?? this.negativeDistance,
      scope: scope ?? this.scope,
      negativeScope: negativeScope ?? this.negativeScope,
      customSpacing: customSpacing ?? this.customSpacing,
      negativeCustomSpacing:
          negativeCustomSpacing ?? this.negativeCustomSpacing,
      alternativeWords: alternativeWords ?? this.alternativeWords,
      negativeAlternativeWords:
          negativeAlternativeWords ?? this.negativeAlternativeWords,
      searchOptions: searchOptions ?? this.searchOptions,
      negativeSearchOptions:
          negativeSearchOptions ?? this.negativeSearchOptions,
      matchNikud: matchNikud ?? this.matchNikud,
      matchTaamim: matchTaamim ?? this.matchTaamim,
      grouping: identical(grouping, _unset)
          ? this.grouping
          : grouping as ResultGrouping?,
      wordMatchMode: wordMatchMode ?? this.wordMatchMode,
      wordMatchCount: identical(wordMatchCount, _unset)
          ? this.wordMatchCount
          : wordMatchCount as int?,
      anyOrder: anyOrder ?? this.anyOrder,
    );
  }
}

/// בקשת חיפוש בציר האחזור הסמנטי.
///
/// [lexicalMode] קובע כיצד Tantivy מפרש את השאילתה הלקסיקלית, ואילו
/// [retrievalMode] קובע אם המועמדים מגיעים מ-Tantivy, מהמודל, או משניהם.
/// ההפרדה מ-[SearchEngineRequest] מכוונת: לחיפוש המתקדם אין כרגע ייצוג
/// בחוזה הסמנטי של המנוע.
class SemanticSearchRequest {
  final String query;
  final List<String> facets;

  /// צמצום לטווחי שורות בספר (למשל כותרת שנבחרה בעץ הסינון).
  final List<BookLineRange>? lineRanges;
  final int limit;
  final int offset;
  final SemanticLexicalMode lexicalMode;
  final int fuzzyMaxDistance;
  final SemanticRetrievalMode retrievalMode;
  final SemanticGroupingMode? grouping;
  final bool matchNikud;
  final bool matchTaamim;
  final List<SemanticVote> votes;
  final ResultsOrder order;

  /// מזהה עימוד מקומי שנשמר בבקשות ההמשך של אותו חיפוש.
  final String? paginationSessionId;

  /// Whether a semantic-only consumer also needs a corpus-wide lexical count.
  final bool lexicalCount;

  const SemanticSearchRequest({
    required this.query,
    required this.facets,
    this.lineRanges,
    this.limit = 0,
    this.offset = 0,
    this.lexicalMode = SemanticLexicalMode.exact,
    this.fuzzyMaxDistance = 0,
    this.retrievalMode = SemanticRetrievalMode.hybrid,
    this.grouping,
    this.matchNikud = false,
    this.matchTaamim = false,
    this.votes = const [],
    this.order = ResultsOrder.relevance,
    this.paginationSessionId,
    this.lexicalCount = true,
  });

  /// מנוע החיפוש תומך במרחק עריכה עד [kMaxFuzzyDistance].
  int get effectiveFuzzyMaxDistance =>
      fuzzyMaxDistance.clamp(0, kMaxFuzzyDistance).toInt();
}

/// חוזה נפרד לפעולות הסמנטיות שמנועי בדיקה לקסיקליים אינם חייבים לממש.
abstract interface class SemanticSearchEngineOperations {
  /// מבצע חיפוש לפי ציר האחזור וציר הפירוש הלקסיקלי שבבקשה.
  Future<SemanticSearchResponse> searchSemantic(SemanticSearchRequest request);

  /// מגדיר את נתיבי המודל והאינדקס עבור ה-session הסמנטי.
  Future<SemanticStatus> configureSemantic(SemanticConfigInput config);

  /// סוגר את ה-session הסמנטי הפעיל.
  Future<void> disableSemantic();

  /// מחזיר תמונת מצב של ה-backend והאינדקס הסמנטיים.
  Future<SemanticStatus> semanticStatus();

  /// משווה בין ספרי האינדקס הסמנטי לבין manifest המקורות שלו.
  Future<SemanticIndexDiff> semanticIndexDiff();

  /// מוסיף או מעדכן ספרים באינדקס הסמנטי.
  Future<SemanticIndexingSummary> semanticIndexBooks(
    List<SemanticBookInput> books,
  );

  /// מסיר מהאינדקס הסמנטי את הספרים המזוהים במפתחות המקור.
  Future<SemanticRemoveResult> removeSemanticBooks(List<String> sourceBookKeys);

  /// מאפס את כל תוכן האינדקס הסמנטי.
  Future<SemanticResetResult> resetSemanticIndex();
}

/// מזהי בקשה לביטול חיפוש במנוע, ייחודיים בתהליך: המנוע זוכר מזהים שבוטלו,
/// ומזהה שחוזר היה מבטל מראש חיפוש חדש.
abstract final class LexicalSearchRequestIds {
  static int _last = 0;

  static int next() => _last = _last >= 0xFFFFFFFF ? 1 : _last + 1;
}

/// האם [error] הוא כשל של חיפוש שבוטל — לא תקלה להציג למשתמש.
bool isSearchCancelledError(Object error) {
  final message = error.toString();
  return message.contains('lexical search cancelled') ||
      message.contains('user regex search cancelled');
}

class _SharedRegexToken {
  final token = UserRegexCancellationToken();
  int users = 0;
}

/// אסימוני הביטול של חיפושי `/…/` לפי מזהה הבקשה, כך שביטול המזהה עוצר גם
/// אותם. כל קריאות אותה בקשה חולקות אסימון אחד.
abstract final class _UserRegexCancellations {
  static const int _rememberedLimit = 1024;
  static final Map<int, _SharedRegexToken> _active = {};
  static final LinkedHashSet<int> _cancelled = LinkedHashSet();

  static UserRegexCancellationToken acquire(int? id) {
    if (id == null) return UserRegexCancellationToken();
    final entry = _active.putIfAbsent(id, _SharedRegexToken.new);
    if (_cancelled.contains(id)) entry.token.cancel();
    entry.users++;
    return entry.token;
  }

  static void release(int? id, UserRegexCancellationToken token) {
    final entry = id == null ? null : _active[id];
    if (entry != null) {
      if (--entry.users > 0) return;
      _active.remove(id);
    }
    token.dispose();
  }

  static void cancel(int id) {
    _active[id]?.token.cancel();
    _cancelled.add(id);
    while (_cancelled.length > _rememberedLimit) {
      _cancelled.remove(_cancelled.first);
    }
  }

  static Future<T> run<T>(
    int? id,
    Future<T> Function(UserRegexCancellationToken token) call,
  ) async {
    final token = acquire(id);
    try {
      return await call(token);
    } finally {
      release(id, token);
    }
  }
}

/// מספר ההתאמות שנמצאו עד כה בסריקה, לפני שהספירה הסופית זמינה.
class SearchCountProgress extends SearchStreamUpdate {
  const SearchCountProgress({required int foundSoFar, required super.truncated})
    : super(totalCount: foundSoFar, results: const []);
}

/// מזהה את תוכן האינדקס, סדרו ומקורותיו. מימושים ללא snapshots ממשיכים
/// לתמוך בחיפוש רגיל, אך אינם יכולים לאמת עמוד של snapshot נתון.
abstract interface class SearchSnapshotEngineOperations {
  Future<String> searchSnapshot();
}

/// ממשק קטן וניתן לבדיקה מעל ה-API של `search_engine`.
abstract class SearchEngineOperations {
  Future<List<SearchResult>> searchExact(SearchEngineRequest request);

  /// ביטוי מדויק בתוך שורה אחת, ללא הרחבות או התאמות בין שורות.
  Future<List<SearchResult>> searchInlineExact(SearchEngineRequest request) =>
      throw UnsupportedError('המנוע אינו תומך בחיפוש ביטוי בתוך שורה');
  Future<List<SearchResult>> searchAdvanced(SearchEngineRequest request);
  Future<List<SearchResult>> searchFuzzy(SearchEngineRequest request);

  /// כללי החיפוש החכם, עם סדר ודפדוף לקסיקליים וללא חלון מועמדים סמנטי.
  Future<List<SearchResult>> searchSmartLexical(SearchEngineRequest request) =>
      throw UnsupportedError('המנוע אינו תומך בחיפוש לקסיקלי חכם');

  Future<SearchPageResult> searchAndCountExact(SearchEngineRequest request);
  Future<SearchPageResult> searchAndCountAdvanced(SearchEngineRequest request);
  Future<SearchPageResult> searchAndCountFuzzy(SearchEngineRequest request);

  Stream<List<SearchResult>> searchExactStream(
    SearchEngineRequest request, {
    required int chunkSize,
  });
  Stream<List<SearchResult>> searchAdvancedStream(
    SearchEngineRequest request, {
    required int chunkSize,
  });
  Stream<List<SearchResult>> searchFuzzyStream(
    SearchEngineRequest request, {
    required int chunkSize,
  });

  Future<int> countExact(SearchEngineRequest request);
  Future<int> countAdvanced(SearchEngineRequest request);
  Future<int> countFuzzy(SearchEngineRequest request);

  Future<Map<String, int>> countByBookExact(SearchEngineRequest request);
  Future<Map<String, int>> countByBookAdvanced(SearchEngineRequest request);
  Future<Map<String, int>> countByBookFuzzy(SearchEngineRequest request);

  Future<List<FacetCount>> getFacetCountsExact(
    SearchEngineRequest request, {
    required String facetPrefix,
  });
  Future<List<FacetCount>> getFacetCountsAdvanced(
    SearchEngineRequest request, {
    required String facetPrefix,
  });
  Future<List<FacetCount>> getFacetCountsFuzzy(
    SearchEngineRequest request, {
    required String facetPrefix,
  });

  /// עוצר במנוע את כל קריאות החיפוש שנשאו את [requestId] (ראו
  /// [SearchEngineRequest.cancelRequestId]), גם כאלה שעוד לא התחילו.
  Future<void> cancelLexicalSearch(int requestId) async {}

  /// חיפוש `/…/` ([SearchEngineRequest.query] היא השאילתה הגולמית).
  Stream<UserRegexStreamUpdate> searchUserRegexStream(
    SearchEngineRequest request, {
    required int chunkSize,
  }) => throw UnsupportedError('המנוע אינו תומך בחיפוש רג\'קס');

  Future<CountResult> countUserRegex(SearchEngineRequest request) =>
      throw UnsupportedError('המנוע אינו תומך בחיפוש רג\'קס');

  Future<BookCountResult> countByBookUserRegex(SearchEngineRequest request) =>
      throw UnsupportedError('המנוע אינו תומך בחיפוש רג\'קס');

  Future<FacetCountsResult> getFacetCountsUserRegex(
    SearchEngineRequest request, {
    required String facetPrefix,
  }) => throw UnsupportedError('המנוע אינו תומך בחיפוש רג\'קס');

  /// מזין מראש את תבנית הדגשת-הספר-הפתוח מבוססת-האינדקס לפרמטרי החיפוש —
  /// כך שכשהמשתמש יפתח תוצאה, `utils.highLight` ימצא תבנית שמדגישה את
  /// הווריאנטים שהחיפוש באמת התאים (שגיאות כתיב, קידומות, חלק ממילה).
  /// Fire-and-forget; ברירת מחדל ריקה למימושי בדיקות.
  void primeHighlightPattern(SearchEngineRequest request) {}

  /// Stream חיפוש משולב: האירוע הראשון נושא את הספירה הכוללת ואת הספירה
  /// לפי ספר, ואחריו מגיעים chunks של תוצאות. במימוש ה-Rust כל אלה מחושבים
  /// במעבר אינדקס אחד — במקום שלוש ריצות נפרדות של אותה שאילתה (stream +
  /// count + countByBook).
  ///
  /// ברירת המחדל כאן מרכיבה את אותה סמנטיקה מהמתודות הקיימות, כך שמימושי
  /// בדיקות קיימים ממשיכים לעבוד בלי לממש את המתודה.
  Stream<SearchStreamUpdate> searchStreamWithCounts(
    SearchEngineRequest request, {
    required int chunkSize,
  }) async* {
    final Map<String, int> byBook = switch (request.searchMode) {
      SearchMode.exact => await countByBookExact(request),
      SearchMode.advanced => await countByBookAdvanced(request),
      SearchMode.fuzzy => await countByBookFuzzy(request),
    };
    yield SearchStreamUpdate(
      totalCount: byBook.values.fold<int>(0, (sum, count) => sum + count),
      bookCounts: byBook,
      results: const [],
      // This compatibility fallback runs the separate count/stream calls and
      // has no visibility into single-word budget truncation; the real Rust
      // stream surfaces it.
      truncated: false,
    );
    final chunks = switch (request.searchMode) {
      SearchMode.exact => searchExactStream(request, chunkSize: chunkSize),
      SearchMode.advanced => searchAdvancedStream(
        request,
        chunkSize: chunkSize,
      ),
      SearchMode.fuzzy => searchFuzzyStream(request, chunkSize: chunkSize),
    };
    await for (final chunk in chunks) {
      yield SearchStreamUpdate(results: chunk, truncated: false);
    }
  }
}

class RustSearchEngineOperations
    implements
        SearchEngineOperations,
        SearchSnapshotEngineOperations,
        SemanticSearchEngineOperations {
  final SearchEngine _engine;

  /// מנוע שנפתח ידנית צריך [prepareCancellation] לפני חיפושים ארוכים.
  const RustSearchEngineOperations(this._engine);

  @override
  Future<String> searchSnapshot() => _engine.searchSnapshot();

  static final _cancellationHandles =
      Expando<Future<LexicalCancellationHandle>>();

  static Future<LexicalCancellationHandle> _cancellationHandle(
    SearchEngine engine,
  ) => _cancellationHandles[engine] ??= engine.lexicalCancellationHandle();

  /// מכין את ידית הביטול לפני חשיפת המנוע לחיפושים ולאינדוקס.
  static Future<void> prepareCancellation(SearchEngine engine) async {
    await _cancellationHandle(engine);
  }

  /// משחרר את ידית הביטול יחד עם המנוע שהיא משרתת.
  static Future<void> disposeCancellation(SearchEngine engine) async {
    final pending = _cancellationHandles[engine];
    try {
      if (pending != null) (await pending).dispose();
    } finally {
      _cancellationHandles[engine] = null;
    }
  }

  /// חיפוש רגיל (מדויק) עם פרמטרים: ל-API המדויק של המנוע אין מרווח בין
  /// מילים ולא אפשרויות מילה, אבל המסלול המתקדם עם אותם פרמטרים בלבד
  /// מתנוון בדיוק לחיפוש הרגיל המורחב — המילים בסדרן, אכיפת מרווח לכל
  /// זוג, ואפשרויות המילה (שגיאות כתיב, קידומות/סיומות, כתיב מלא/חסר,
  /// חלק ממילה) — לכן בקשה מדויקת שנושאת אותם מנותבת אליו. הפרמטרים
  /// שהחיפוש הרגיל אינו תומך בהם (מילים חלופיות, מרווחים ידניים,
  /// שאילתה שלילית, scope) מרוקנים במפורש, כדי ששאריות ממצב מתקדם קודם
  /// לא יזלגו פנימה.
  ///
  /// "בכל סדר" בשאילתה מרובת מילים קיים רק במסלול המתקדם, ולכן גם הוא מנותב.
  /// מחזיר null כשאין מה לנתב (מרווח 0 ובלי אפשרויות — המסלול המדויק
  /// המהיר נשאר).
  static SearchEngineRequest? _exactWithParametersAsAdvanced(
    SearchEngineRequest request,
  ) {
    if (request.searchMode != SearchMode.exact) {
      return null;
    }
    final hasOptions = request.searchOptions.values.any(
      (options) => options.values.any((enabled) => enabled),
    );
    final reordersWords =
        request.anyOrder && SearchQueryBuilder.hasMultipleWords(request.query);
    if (request.distance <= 0 && !hasOptions && !reordersWords) {
      return null;
    }
    return exactAsAdvanced(request);
  }

  static SearchEngineRequest exactAsAdvanced(SearchEngineRequest request) {
    return request.copyWith(
      searchMode: SearchMode.advanced,
      negativeQuery: '',
      negativeDistance: 0,
      scope: SearchScope.wordDistance,
      negativeScope: SearchScope.wordDistance,
      customSpacing: const {},
      negativeCustomSpacing: const {},
      alternativeWords: const {},
      negativeAlternativeWords: const {},
      negativeSearchOptions: const {},
      wordMatchMode: WordMatchMode.all,
      wordMatchCount: null,
    );
  }

  @override
  Future<List<SearchResult>> searchInlineExact(SearchEngineRequest request) {
    final words = queryWordSpans(query: request.query).map((span) => span.word);
    return _engine.search(
      regexTerms: words.map(RegExp.escape).toList(),
      facets: request.facets,
      lineRanges: request.lineRanges,
      limit: request.limit,
      offset: request.offset,
      slop: 0,
      maxExpansions: 64,
      order: ResultsOrder.catalogue,
      cancelRequestId: request.cancelRequestId,
    );
  }

  @override
  Future<List<SearchResult>> searchExact(SearchEngineRequest request) {
    final gapped = _exactWithParametersAsAdvanced(request);
    if (gapped != null) return searchAdvanced(gapped);
    return _engine.searchExact(
      query: request.query,
      facets: request.facets,
      lineRanges: request.lineRanges,
      limit: request.limit,
      offset: request.offset,
      order: request.order,
      matchNikud: request.matchNikud,
      matchTaamim: request.matchTaamim,
      grouping: request.grouping,
      cancelRequestId: request.cancelRequestId,
    );
  }

  @override
  Future<List<SearchResult>> searchAdvanced(SearchEngineRequest request) {
    return _engine.searchAdvanced(
      query: request.query,
      negativeQuery: request.negativeQuery,
      facets: request.facets,
      lineRanges: request.lineRanges,
      limit: request.limit,
      offset: request.offset,
      distance: request.distance,
      negativeDistance: request.negativeDistance,
      customSpacing: request.customSpacing,
      negativeCustomSpacing: request.negativeCustomSpacing,
      alternativeWords: request.alternativeWords,
      negativeAlternativeWords: request.negativeAlternativeWords,
      searchOptions: request.searchOptions,
      negativeSearchOptions: request.negativeSearchOptions,
      order: request.order,
      matchNikud: request.matchNikud,
      matchTaamim: request.matchTaamim,
      scope: request.scope,
      negativeScope: request.negativeScope,
      grouping: request.grouping,
      wordMatchMode: request.wordMatchMode,
      wordMatchCount: request.wordMatchCount,
      anyOrder: request.anyOrder,
      cancelRequestId: request.cancelRequestId,
    );
  }

  @override
  Future<List<SearchResult>> searchFuzzy(SearchEngineRequest request) {
    return _engine.searchFuzzy(
      query: request.query,
      facets: request.facets,
      lineRanges: request.lineRanges,
      limit: request.limit,
      offset: request.offset,
      maxDistance: _fuzzyDistance(request.distance),
      order: request.order,
      matchNikud: request.matchNikud,
      matchTaamim: request.matchTaamim,
      grouping: request.grouping,
      cancelRequestId: request.cancelRequestId,
    );
  }

  @override
  Future<List<SearchResult>> searchSmartLexical(
    SearchEngineRequest request,
  ) async {
    final results = await _engine.searchSmartLexical(
      query: request.query,
      facets: request.facets,
      lineRanges: request.lineRanges,
      limit: request.limit,
      offset: request.offset,
      lexicalMode: request.searchMode == SearchMode.exact
          ? SemanticLexicalMode.exact
          : SemanticLexicalMode.fuzzy,
      fuzzyMaxDistance: _fuzzyDistance(request.distance),
      order: request.order,
      matchNikud: request.matchNikud,
      matchTaamim: request.matchTaamim,
      cancelRequestId: request.cancelRequestId,
    );
    if (request.offset == 0 && results.isNotEmpty) {
      primeSmartHighlightPattern(request);
    }
    return results;
  }

  @override
  Future<SemanticSearchResponse> searchSemantic(SemanticSearchRequest request) {
    final token = SemanticCancellationToken();
    return _engine
        .searchSemanticWithLexicalCount(
          lexicalCount: request.lexicalCount,
          query: request.query,
          facets: request.facets,
          limit: request.limit,
          offset: request.offset,
          lexicalMode: request.lexicalMode,
          fuzzyMaxDistance: request.effectiveFuzzyMaxDistance,
          retrievalMode: request.retrievalMode,
          grouping: request.grouping,
          matchNikud: request.matchNikud,
          matchTaamim: request.matchTaamim,
          votes: request.votes,
          paginationSessionId: request.paginationSessionId,
          order: request.order,
          cancellation: token,
          lineRanges: request.lineRanges,
        )
        .whenComplete(token.dispose);
  }

  @override
  Future<SemanticStatus> configureSemantic(SemanticConfigInput config) {
    return _engine.configureSemantic(config: config);
  }

  @override
  Future<void> disableSemantic() => _engine.disableSemantic();

  @override
  Future<SemanticStatus> semanticStatus() => _engine.semanticStatus();

  @override
  Future<SemanticIndexDiff> semanticIndexDiff() => _engine.semanticIndexDiff();

  @override
  Future<SemanticIndexingSummary> semanticIndexBooks(
    List<SemanticBookInput> books,
  ) {
    return _engine.semanticIndexBooks(books: books);
  }

  @override
  Future<SemanticRemoveResult> removeSemanticBooks(
    List<String> sourceBookKeys,
  ) {
    return _engine.removeSemanticBooks(sourceBookKeys: sourceBookKeys);
  }

  @override
  Future<SemanticResetResult> resetSemanticIndex() {
    return _engine.resetSemanticIndex();
  }

  @override
  Future<SearchPageResult> searchAndCountExact(SearchEngineRequest request) {
    final gapped = _exactWithParametersAsAdvanced(request);
    if (gapped != null) return searchAndCountAdvanced(gapped);
    return _engine.searchAndCountExact(
      query: request.query,
      facets: request.facets,
      lineRanges: request.lineRanges,
      limit: request.limit,
      offset: request.offset,
      order: request.order,
      matchNikud: request.matchNikud,
      matchTaamim: request.matchTaamim,
      grouping: request.grouping,
      cancelRequestId: request.cancelRequestId,
    );
  }

  @override
  Future<SearchPageResult> searchAndCountAdvanced(
    SearchEngineRequest request,
  ) {
    return _engine.searchAndCountAdvanced(
      query: request.query,
      negativeQuery: request.negativeQuery,
      facets: request.facets,
      lineRanges: request.lineRanges,
      limit: request.limit,
      offset: request.offset,
      distance: request.distance,
      negativeDistance: request.negativeDistance,
      customSpacing: request.customSpacing,
      negativeCustomSpacing: request.negativeCustomSpacing,
      alternativeWords: request.alternativeWords,
      negativeAlternativeWords: request.negativeAlternativeWords,
      searchOptions: request.searchOptions,
      negativeSearchOptions: request.negativeSearchOptions,
      order: request.order,
      matchNikud: request.matchNikud,
      matchTaamim: request.matchTaamim,
      scope: request.scope,
      negativeScope: request.negativeScope,
      grouping: request.grouping,
      wordMatchMode: request.wordMatchMode,
      wordMatchCount: request.wordMatchCount,
      anyOrder: request.anyOrder,
      cancelRequestId: request.cancelRequestId,
    );
  }

  @override
  Future<SearchPageResult> searchAndCountFuzzy(SearchEngineRequest request) {
    return _engine.searchAndCountFuzzy(
      query: request.query,
      facets: request.facets,
      lineRanges: request.lineRanges,
      limit: request.limit,
      offset: request.offset,
      maxDistance: _fuzzyDistance(request.distance),
      order: request.order,
      matchNikud: request.matchNikud,
      matchTaamim: request.matchTaamim,
      grouping: request.grouping,
      cancelRequestId: request.cancelRequestId,
    );
  }

  @override
  Stream<List<SearchResult>> searchExactStream(
    SearchEngineRequest request, {
    required int chunkSize,
  }) {
    final gapped = _exactWithParametersAsAdvanced(request);
    if (gapped != null) {
      return searchAdvancedStream(gapped, chunkSize: chunkSize);
    }
    return _engine.searchExactStream(
      query: request.query,
      facets: request.facets,
      lineRanges: request.lineRanges,
      limit: request.limit,
      offset: request.offset,
      order: request.order,
      chunkSize: chunkSize,
      matchNikud: request.matchNikud,
      matchTaamim: request.matchTaamim,
      grouping: request.grouping,
      cancelRequestId: request.cancelRequestId,
    );
  }

  @override
  Stream<List<SearchResult>> searchAdvancedStream(
    SearchEngineRequest request, {
    required int chunkSize,
  }) {
    return _engine.searchAdvancedStream(
      query: request.query,
      negativeQuery: request.negativeQuery,
      facets: request.facets,
      lineRanges: request.lineRanges,
      limit: request.limit,
      offset: request.offset,
      distance: request.distance,
      negativeDistance: request.negativeDistance,
      customSpacing: request.customSpacing,
      negativeCustomSpacing: request.negativeCustomSpacing,
      alternativeWords: request.alternativeWords,
      negativeAlternativeWords: request.negativeAlternativeWords,
      searchOptions: request.searchOptions,
      negativeSearchOptions: request.negativeSearchOptions,
      order: request.order,
      chunkSize: chunkSize,
      matchNikud: request.matchNikud,
      matchTaamim: request.matchTaamim,
      scope: request.scope,
      negativeScope: request.negativeScope,
      grouping: request.grouping,
      wordMatchMode: request.wordMatchMode,
      wordMatchCount: request.wordMatchCount,
      anyOrder: request.anyOrder,
      cancelRequestId: request.cancelRequestId,
    );
  }

  @override
  Stream<List<SearchResult>> searchFuzzyStream(
    SearchEngineRequest request, {
    required int chunkSize,
  }) {
    return _engine.searchFuzzyStream(
      query: request.query,
      facets: request.facets,
      lineRanges: request.lineRanges,
      limit: request.limit,
      offset: request.offset,
      maxDistance: _fuzzyDistance(request.distance),
      order: request.order,
      chunkSize: chunkSize,
      matchNikud: request.matchNikud,
      matchTaamim: request.matchTaamim,
      grouping: request.grouping,
      cancelRequestId: request.cancelRequestId,
    );
  }

  @override
  Future<int> countExact(SearchEngineRequest request) {
    final gapped = _exactWithParametersAsAdvanced(request);
    if (gapped != null) return countAdvanced(gapped);
    return _engine.countExact(
      query: request.query,
      facets: request.facets,
      lineRanges: request.lineRanges,
      matchNikud: request.matchNikud,
      matchTaamim: request.matchTaamim,
      cancelRequestId: request.cancelRequestId,
    );
  }

  @override
  Future<int> countAdvanced(SearchEngineRequest request) {
    return _engine.countAdvanced(
      query: request.query,
      negativeQuery: request.negativeQuery,
      facets: request.facets,
      lineRanges: request.lineRanges,
      distance: request.distance,
      negativeDistance: request.negativeDistance,
      customSpacing: request.customSpacing,
      negativeCustomSpacing: request.negativeCustomSpacing,
      alternativeWords: request.alternativeWords,
      negativeAlternativeWords: request.negativeAlternativeWords,
      searchOptions: request.searchOptions,
      negativeSearchOptions: request.negativeSearchOptions,
      matchNikud: request.matchNikud,
      matchTaamim: request.matchTaamim,
      scope: request.scope,
      negativeScope: request.negativeScope,
      wordMatchMode: request.wordMatchMode,
      wordMatchCount: request.wordMatchCount,
      anyOrder: request.anyOrder,
      cancelRequestId: request.cancelRequestId,
    );
  }

  @override
  Future<int> countFuzzy(SearchEngineRequest request) {
    return _engine.countFuzzy(
      query: request.query,
      facets: request.facets,
      lineRanges: request.lineRanges,
      maxDistance: _fuzzyDistance(request.distance),
      matchNikud: request.matchNikud,
      matchTaamim: request.matchTaamim,
      cancelRequestId: request.cancelRequestId,
    );
  }

  @override
  Future<Map<String, int>> countByBookExact(SearchEngineRequest request) {
    final gapped = _exactWithParametersAsAdvanced(request);
    if (gapped != null) return countByBookAdvanced(gapped);
    return _engine.countByBookExact(
      query: request.query,
      facets: request.facets,
      lineRanges: request.lineRanges,
      matchNikud: request.matchNikud,
      matchTaamim: request.matchTaamim,
      cancelRequestId: request.cancelRequestId,
    );
  }

  @override
  Future<Map<String, int>> countByBookAdvanced(SearchEngineRequest request) {
    return _engine.countByBookAdvanced(
      query: request.query,
      negativeQuery: request.negativeQuery,
      facets: request.facets,
      lineRanges: request.lineRanges,
      distance: request.distance,
      negativeDistance: request.negativeDistance,
      customSpacing: request.customSpacing,
      negativeCustomSpacing: request.negativeCustomSpacing,
      alternativeWords: request.alternativeWords,
      negativeAlternativeWords: request.negativeAlternativeWords,
      searchOptions: request.searchOptions,
      negativeSearchOptions: request.negativeSearchOptions,
      matchNikud: request.matchNikud,
      matchTaamim: request.matchTaamim,
      scope: request.scope,
      negativeScope: request.negativeScope,
      wordMatchMode: request.wordMatchMode,
      wordMatchCount: request.wordMatchCount,
      anyOrder: request.anyOrder,
      cancelRequestId: request.cancelRequestId,
    );
  }

  @override
  Future<Map<String, int>> countByBookFuzzy(SearchEngineRequest request) {
    return _engine.countByBookFuzzy(
      query: request.query,
      facets: request.facets,
      lineRanges: request.lineRanges,
      maxDistance: _fuzzyDistance(request.distance),
      matchNikud: request.matchNikud,
      matchTaamim: request.matchTaamim,
      cancelRequestId: request.cancelRequestId,
    );
  }

  @override
  Future<List<FacetCount>> getFacetCountsExact(
    SearchEngineRequest request, {
    required String facetPrefix,
  }) {
    final gapped = _exactWithParametersAsAdvanced(request);
    if (gapped != null) {
      return getFacetCountsAdvanced(gapped, facetPrefix: facetPrefix);
    }
    return _engine.getFacetCountsExact(
      query: request.query,
      facets: request.facets,
      lineRanges: request.lineRanges,
      facetPrefix: facetPrefix,
      matchNikud: request.matchNikud,
      matchTaamim: request.matchTaamim,
    );
  }

  @override
  Future<List<FacetCount>> getFacetCountsAdvanced(
    SearchEngineRequest request, {
    required String facetPrefix,
  }) {
    return _engine.getFacetCountsAdvanced(
      query: request.query,
      facets: request.facets,
      lineRanges: request.lineRanges,
      facetPrefix: facetPrefix,
      distance: request.distance,
      negativeQuery: request.negativeQuery,
      negativeDistance: request.negativeDistance,
      customSpacing: request.customSpacing,
      negativeCustomSpacing: request.negativeCustomSpacing,
      alternativeWords: request.alternativeWords,
      negativeAlternativeWords: request.negativeAlternativeWords,
      searchOptions: request.searchOptions,
      negativeSearchOptions: request.negativeSearchOptions,
      matchNikud: request.matchNikud,
      matchTaamim: request.matchTaamim,
      scope: request.scope,
      negativeScope: request.negativeScope,
      wordMatchMode: request.wordMatchMode,
      wordMatchCount: request.wordMatchCount,
      anyOrder: request.anyOrder,
    );
  }

  @override
  Future<List<FacetCount>> getFacetCountsFuzzy(
    SearchEngineRequest request, {
    required String facetPrefix,
  }) {
    return _engine.getFacetCountsFuzzy(
      query: request.query,
      facets: request.facets,
      lineRanges: request.lineRanges,
      facetPrefix: facetPrefix,
      maxDistance: _fuzzyDistance(request.distance),
      matchNikud: request.matchNikud,
      matchTaamim: request.matchTaamim,
    );
  }

  /// המימוש האמיתי של ה-stream המשולב: קריאה אחת למנוע, שמריצה את השאילתה
  /// פעם אחת ומחזירה ספירות + תוצאות מאותו מעבר אינדקס.
  @override
  Stream<SearchStreamUpdate> searchStreamWithCounts(
    SearchEngineRequest request, {
    required int chunkSize,
  }) {
    final gapped = _exactWithParametersAsAdvanced(request);
    if (gapped != null) {
      return searchStreamWithCounts(gapped, chunkSize: chunkSize);
    }
    switch (request.searchMode) {
      case SearchMode.exact:
        return _engine.searchExactStreamWithCounts(
          query: request.query,
          facets: request.facets,
          lineRanges: request.lineRanges,
          limit: request.limit,
          offset: request.offset,
          order: request.order,
          chunkSize: chunkSize,
          matchNikud: request.matchNikud,
          matchTaamim: request.matchTaamim,
          grouping: request.grouping,
          cancelRequestId: request.cancelRequestId,
        );
      case SearchMode.advanced:
        return _engine.searchAdvancedStreamWithCounts(
          query: request.query,
          negativeQuery: request.negativeQuery,
          facets: request.facets,
          lineRanges: request.lineRanges,
          limit: request.limit,
          offset: request.offset,
          distance: request.distance,
          negativeDistance: request.negativeDistance,
          customSpacing: request.customSpacing,
          negativeCustomSpacing: request.negativeCustomSpacing,
          alternativeWords: request.alternativeWords,
          negativeAlternativeWords: request.negativeAlternativeWords,
          searchOptions: request.searchOptions,
          negativeSearchOptions: request.negativeSearchOptions,
          order: request.order,
          chunkSize: chunkSize,
          matchNikud: request.matchNikud,
          matchTaamim: request.matchTaamim,
          scope: request.scope,
          negativeScope: request.negativeScope,
          grouping: request.grouping,
          wordMatchMode: request.wordMatchMode,
          wordMatchCount: request.wordMatchCount,
          anyOrder: request.anyOrder,
          cancelRequestId: request.cancelRequestId,
        );
      case SearchMode.fuzzy:
        return _engine.searchFuzzyStreamWithCounts(
          query: request.query,
          facets: request.facets,
          lineRanges: request.lineRanges,
          limit: request.limit,
          offset: request.offset,
          maxDistance: _fuzzyDistance(request.distance),
          order: request.order,
          chunkSize: chunkSize,
          matchNikud: request.matchNikud,
          matchTaamim: request.matchTaamim,
          grouping: request.grouping,
          cancelRequestId: request.cancelRequestId,
        );
    }
  }

  @override
  Future<void> cancelLexicalSearch(int requestId) async {
    _UserRegexCancellations.cancel(requestId);
    if (_engine.isDisposed) return;
    final handle = await _cancellationHandle(_engine);
    if (_engine.isDisposed) return;
    handle.cancel(requestId: requestId);
  }

  @override
  Stream<UserRegexStreamUpdate> searchUserRegexStream(
    SearchEngineRequest request, {
    required int chunkSize,
  }) async* {
    final id = request.cancelRequestId;
    final token = _UserRegexCancellations.acquire(id);
    try {
      yield* _engine.searchUserRegexStream(
        raw: request.query,
        facets: request.facets,
        lineRanges: request.lineRanges,
        limit: request.limit,
        offset: request.offset,
        order: request.order,
        chunkSize: chunkSize,
        cancellation: token,
      );
    } finally {
      _UserRegexCancellations.release(id, token);
    }
  }

  @override
  Future<CountResult> countUserRegex(SearchEngineRequest request) =>
      _UserRegexCancellations.run(
        request.cancelRequestId,
        (token) => _engine.countUserRegex(
          raw: request.query,
          facets: request.facets,
          lineRanges: request.lineRanges,
          cancellation: token,
        ),
      );

  @override
  Future<BookCountResult> countByBookUserRegex(SearchEngineRequest request) =>
      _UserRegexCancellations.run(
        request.cancelRequestId,
        (token) => _engine.countByBookUserRegex(
          raw: request.query,
          facets: request.facets,
          lineRanges: request.lineRanges,
          cancellation: token,
        ),
      );

  @override
  Future<FacetCountsResult> getFacetCountsUserRegex(
    SearchEngineRequest request, {
    required String facetPrefix,
  }) => _UserRegexCancellations.run(
    request.cancelRequestId,
    (token) => _engine.getFacetCountsUserRegex(
      raw: request.query,
      facets: request.facets,
      lineRanges: request.lineRanges,
      facetPrefix: facetPrefix,
      cancellation: token,
    ),
  );

  static int _fuzzyDistance(int distance) {
    return distance.clamp(0, kMaxFuzzyDistance).toInt();
  }

  /// הבקשה האפקטיבית לתבנית הדגשה מבוססת-אינדקס, או null למסלול מקומי.
  /// חיפוש מדויק עם אפשרויות מילה, מרווח או "בכל סדר" משתמש במסלול
  /// המתקדם גם להדגשה. חיפוש מדויק פשוט ו-regex מקומי אינם זקוקים לאינדקס.
  static SearchEngineRequest? indexHighlightRequest(
    SearchEngineRequest request,
  ) {
    if (request.query.trim().isEmpty || UserRegexQuery.isValid(request.query)) {
      return null;
    }
    if (request.searchMode == SearchMode.exact) {
      final expanded = _exactWithParametersAsAdvanced(request);
      if (expanded == null) return null;
      request = expanded;
    }
    return SearchEngineGateway._withHolyNames(request);
  }

  /// מזין מראש תבנית שמפתח המטמון שלה תואם לפרמטרי הרינדור של הספר.
  @override
  void primeHighlightPattern(SearchEngineRequest request) =>
      _primeHighlightPattern(request, SearchQuerySemantics.regular);

  /// גם טאב משוחזר צריך את אותו plan חכם שהפיק את תוצאות הספר.
  void primeSmartHighlightPattern(SearchEngineRequest request) =>
      _primeHighlightPattern(request, SearchQuerySemantics.smart);

  Future<HighlightPattern?> preparePdfWordHighlightPattern(
    SearchEngineRequest request, {
    required String indexedFilePath,
  }) async {
    final indexed = indexHighlightRequest(request);
    if (indexed == null ||
        await _engine.getBookTextFingerprint(filePath: indexedFilePath) ==
            BigInt.zero) {
      return null;
    }
    return _generateIndexHighlightPattern(indexed);
  }

  Future<HighlightPattern?> _generateIndexHighlightPattern(
    SearchEngineRequest request,
  ) => switch (request.searchMode) {
    SearchMode.advanced => _engine.generateIndexHighlightPattern(
      query: request.query,
      distance: request.distance < 0 ? 0 : request.distance,
      customSpacing: request.customSpacing,
      alternativeWords: request.alternativeWords,
      searchOptions: request.searchOptions,
      anyOrder: request.anyOrder,
      cancelRequestId: request.cancelRequestId,
    ),
    SearchMode.fuzzy => _engine.generateIndexFuzzyHighlightPattern(
      query: request.query,
      maxDistance: _fuzzyDistance(request.distance),
      cancelRequestId: request.cancelRequestId,
    ),
    SearchMode.exact => Future.value(null),
  };

  // רק המועמד החדש ביותר ממתין לחימום. קורא גלוי נכנס ישירות במסלול שלו,
  // בבעלות מזהה עצמאי, כדי שביטול החיפוש לא יבטל את ההדגשה המוצגת.
  static Future<void> Function()? _nextWarmup;
  static bool _warming = false;

  static Future<void> _drainWarmups() async {
    _warming = true;
    try {
      while (_nextWarmup != null) {
        final prepare = _nextWarmup!;
        _nextWarmup = null;
        await prepare();
      }
    } finally {
      _warming = false;
    }
  }

  void _primeHighlightPattern(
    SearchEngineRequest request,
    SearchQuerySemantics semantics,
  ) {
    final indexed = indexHighlightRequest(request);
    if (indexed == null) return;
    _nextWarmup = () => primeReaderHighlightPattern(indexed, semantics);
    if (!_warming) unawaited(_drainWarmups());
  }

  /// ראו את הערך המוחזר ב-[text_utils.primeHighlightPattern].
  Future<bool> primeReaderHighlightPattern(
    SearchEngineRequest request,
    SearchQuerySemantics semantics, {
    bool Function()? isVisible,
  }) {
    if (request.searchMode != SearchMode.fuzzy) {
      semantics = SearchQuerySemantics.regular;
    }
    return text_utils.primeHighlightPattern(
      searchQuery: request.query,
      searchOptions: request.searchOptions,
      alternativeWords: request.alternativeWords,
      spacingValues: request.customSpacing,
      searchDistance: request.distance,
      isFuzzy: request.searchMode == SearchMode.fuzzy,
      anyOrder: request.anyOrder,
      querySemantics: semantics,
      retryIfWaiting: isVisible,
      fetch: () => semantics == SearchQuerySemantics.smart
          ? _engine.generateIndexSmartHighlightPattern(
              query: request.query,
              lexicalMode: request.searchMode == SearchMode.exact
                  ? SemanticLexicalMode.exact
                  : SemanticLexicalMode.fuzzy,
              maxDistance: _fuzzyDistance(request.distance),
              cancelRequestId: request.cancelRequestId,
            )
          : _generateIndexHighlightPattern(request),
    );
  }
}

class SearchEngineGateway {
  const SearchEngineGateway();

  static int _activeOperations = 0;

  /// פעילות חיפוש בכל החלונות; משמשת לדחיית פינוי מטמונים יזום.
  static bool get hasActiveOperations => _activeOperations != 0;

  static Future<T> _track<T>(Future<T> Function() operation) async {
    _activeOperations++;
    try {
      return await operation();
    } finally {
      _activeOperations--;
    }
  }

  static Stream<T> _trackStream<T>(Stream<T> Function() operation) async* {
    _activeOperations++;
    try {
      yield* operation();
    } finally {
      _activeOperations--;
    }
  }

  /// "יקוק" מחפש גם את שם הוי"ה ([text_utils.withHolyNameAlternatives]).
  /// מילים חלופיות קיימות רק במסלול המתקדם, ולכן חיפוש רגיל כזה מנותב אליו.
  static SearchEngineRequest _withHolyNames(SearchEngineRequest request) {
    if (request.searchMode == SearchMode.fuzzy) return request;
    final alternatives = text_utils.withHolyNameAlternatives(
      request.query,
      request.alternativeWords,
    );
    final negativeAlternatives = text_utils.withHolyNameAlternatives(
      request.negativeQuery,
      request.negativeAlternativeWords,
    );
    if (identical(alternatives, request.alternativeWords) &&
        identical(negativeAlternatives, request.negativeAlternativeWords)) {
      return request;
    }
    final advanced = request.searchMode == SearchMode.exact
        ? RustSearchEngineOperations.exactAsAdvanced(request)
        : request;
    return advanced.copyWith(
      alternativeWords: alternatives,
      negativeAlternativeWords: negativeAlternatives,
    );
  }

  Future<SemanticSearchResponse> searchSemantic(
    SemanticSearchEngineOperations engine,
    SemanticSearchRequest request,
  ) => _track(() async {
    return engine.searchSemantic(request);
  });

  Future<SemanticStatus> configureSemantic(
    SemanticSearchEngineOperations engine,
    SemanticConfigInput config,
  ) => _track(() async {
    return engine.configureSemantic(config);
  });

  Future<void> disableSemantic(SemanticSearchEngineOperations engine) =>
      _track(() async {
        return engine.disableSemantic();
      });

  Future<SemanticStatus> semanticStatus(
    SemanticSearchEngineOperations engine,
  ) => _track(() async {
    return engine.semanticStatus();
  });

  Future<SemanticIndexDiff> semanticIndexDiff(
    SemanticSearchEngineOperations engine,
  ) => _track(() async {
    return engine.semanticIndexDiff();
  });

  Future<SemanticIndexingSummary> semanticIndexBooks(
    SemanticSearchEngineOperations engine,
    List<SemanticBookInput> books,
  ) => _track(() async {
    return engine.semanticIndexBooks(books);
  });

  Future<SemanticRemoveResult> removeSemanticBooks(
    SemanticSearchEngineOperations engine,
    List<String> sourceBookKeys,
  ) => _track(() async {
    return engine.removeSemanticBooks(sourceBookKeys);
  });

  Future<SemanticResetResult> resetSemanticIndex(
    SemanticSearchEngineOperations engine,
  ) => _track(() async {
    return engine.resetSemanticIndex();
  });

  Future<List<SearchResult>> searchLiteralPhrase(
    SearchEngineOperations engine,
    SearchEngineRequest request, {
    required bool includeAdjacentLine,
  }) => _track(
    () => includeAdjacentLine
        ? engine.searchExact(request)
        : engine.searchInlineExact(request),
  );

  Future<List<SearchResult>> search(
    SearchEngineOperations engine,
    SearchEngineRequest request,
  ) => _track(() async {
    if (UserRegexQuery.isValid(request.query)) {
      return (await _userRegexPage(engine, request)).results;
    }
    request = _withHolyNames(request);
    final results = await switch (request.searchMode) {
      SearchMode.exact => engine.searchExact(request),
      SearchMode.advanced => engine.searchAdvanced(request),
      SearchMode.fuzzy => engine.searchFuzzy(request),
    };
    if (request.offset == 0 && results.isNotEmpty) {
      engine.primeHighlightPattern(request);
    }
    return results;
  });

  Future<SearchPageResult> searchAndCount(
    SearchEngineOperations engine,
    SearchEngineRequest request,
  ) => _track(() async {
    if (UserRegexQuery.isValid(request.query)) {
      return _userRegexPage(engine, request);
    }
    request = _withHolyNames(request);
    final page = await switch (request.searchMode) {
      SearchMode.exact => engine.searchAndCountExact(request),
      SearchMode.advanced => engine.searchAndCountAdvanced(request),
      SearchMode.fuzzy => engine.searchAndCountFuzzy(request),
    };
    if (request.offset == 0 && page.results.isNotEmpty) {
      engine.primeHighlightPattern(request);
    }
    return page;
  });

  /// Stream משולב (תוצאות + ספירה כוללת + ספירה לפי ספר במעבר אחד);
  /// ראה [SearchEngineOperations.searchStreamWithCounts].
  Stream<SearchStreamUpdate> searchStreamWithCounts(
    SearchEngineOperations engine,
    SearchEngineRequest request, {
    required int chunkSize,
  }) => _trackStream(() {
    if (UserRegexQuery.isValid(request.query)) {
      return _userRegexAsSearchUpdates(
        engine.searchUserRegexStream(request, chunkSize: chunkSize),
      );
    }
    request = _withHolyNames(request);
    var warmAfterHit = request.offset == 0;
    // Forward cancellation immediately, including while waiting for the first
    // native update. The underlying subscription owns its cancellation future.
    return engine
        .searchStreamWithCounts(request, chunkSize: chunkSize)
        .transform(
          StreamTransformer<
            SearchStreamUpdate,
            SearchStreamUpdate
          >.fromHandlers(
            handleData: (update, sink) {
              sink.add(update);
              if (warmAfterHit && update.results.isNotEmpty) {
                warmAfterHit = false;
                engine.primeHighlightPattern(request);
              }
            },
          ),
        );
  });

  Future<int> count(
    SearchEngineOperations engine,
    SearchEngineRequest request,
  ) => _track(() async {
    if (UserRegexQuery.isValid(request.query)) {
      return (await engine.countUserRegex(request)).count;
    }
    request = _withHolyNames(request);
    switch (request.searchMode) {
      case SearchMode.exact:
        return engine.countExact(request);
      case SearchMode.advanced:
        return engine.countAdvanced(request);
      case SearchMode.fuzzy:
        return engine.countFuzzy(request);
    }
  });

  Future<Map<String, int>> countByBook(
    SearchEngineOperations engine,
    SearchEngineRequest request,
  ) => _track(() async {
    if (UserRegexQuery.isValid(request.query)) {
      return (await engine.countByBookUserRegex(request)).counts;
    }
    request = _withHolyNames(request);
    switch (request.searchMode) {
      case SearchMode.exact:
        return engine.countByBookExact(request);
      case SearchMode.advanced:
        return engine.countByBookAdvanced(request);
      case SearchMode.fuzzy:
        return engine.countByBookFuzzy(request);
    }
  });

  Future<List<FacetCount>> getFacetCounts(
    SearchEngineOperations engine,
    SearchEngineRequest request, {
    required String facetPrefix,
  }) => _track(() async {
    if (UserRegexQuery.isValid(request.query)) {
      final result = await engine.getFacetCountsUserRegex(
        request,
        facetPrefix: facetPrefix,
      );
      return result.counts;
    }
    request = _withHolyNames(request);
    switch (request.searchMode) {
      case SearchMode.exact:
        return engine.getFacetCountsExact(
          request,
          facetPrefix: facetPrefix,
        );
      case SearchMode.advanced:
        return engine.getFacetCountsAdvanced(
          request,
          facetPrefix: facetPrefix,
        );
      case SearchMode.fuzzy:
        return engine.getFacetCountsFuzzy(
          request,
          facetPrefix: facetPrefix,
        );
    }
  });

  /// עמוד אחד של חיפוש `/…/`, עם הספירה הכוללת שבאירוע האחרון.
  static Future<SearchPageResult> _userRegexPage(
    SearchEngineOperations engine,
    SearchEngineRequest request,
  ) async {
    final results = <SearchResult>[];
    var totalCount = 0;
    var truncated = false;
    await for (final update in engine.searchUserRegexStream(
      request,
      chunkSize: request.limit > 0 ? request.limit : 50,
    )) {
      results.addAll(update.results);
      totalCount = update.totalCount ?? totalCount;
      truncated = truncated || update.truncated;
    }
    return SearchPageResult(
      totalCount: totalCount,
      results: results,
      truncated: truncated,
    );
  }

  /// אירועי `/…/` כ-stream המשולב; בסריקה חוצת-רווחים, עד הספירה הסופית
  /// מדווח מה שנמצא עד כה. חיפוש שבוטל מסתיים בלי אירוע, כמו הלקסיקלי.
  static Stream<SearchStreamUpdate> _userRegexAsSearchUpdates(
    Stream<UserRegexStreamUpdate> updates,
  ) async* {
    await for (final update in updates) {
      if (update.cancelled) return;
      final total = update.totalCount;
      if (total != null) {
        yield SearchStreamUpdate(
          totalCount: total,
          bookCounts: update.bookCounts,
          results: const [],
          truncated: update.truncated,
        );
      } else if (!update.done && update.progressTotal > 0) {
        yield SearchCountProgress(
          foundSoFar: update.foundSoFar,
          truncated: update.truncated,
        );
      }
      if (update.results.isNotEmpty) {
        yield SearchStreamUpdate(results: update.results, truncated: false);
      }
    }
  }
}
