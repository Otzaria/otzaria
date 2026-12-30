import 'dart:async';

import 'package:otzaria/search/models/search_engine_types.dart';

import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria/search/utils/user_regex_query.dart';
import 'package:otzaria_search/otzaria_search.dart'
    show SearchCancelledException;
import 'package:otzaria/utils/text/text_manipulation.dart' as text_utils;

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

  /// חיפוש בתוך ספר פתוח: קורא אותו גם כשהוא מוסתר מהחיפוש בספרייה.
  final bool insideBook;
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
    bool insideBook = false,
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
  }) : insideBook = insideBook || lineRanges != null;

  SearchEngineRequest copyWith({
    String? query,
    List<String>? facets,
    Object? lineRanges = _unset,
    bool? insideBook,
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
      insideBook: insideBook ?? this.insideBook,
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

/// מזהי בקשה לביטול חיפוש במנוע, ייחודיים בתהליך: המנוע זוכר מזהים שבוטלו,
/// ומזהה שחוזר היה מבטל מראש חיפוש חדש.
abstract final class LexicalSearchRequestIds {
  static int _last = 0;

  static int next() => _last = _last >= 0xFFFFFFFF ? 1 : _last + 1;
}

/// האם [error] הוא כשל של חיפוש שבוטל — לא תקלה להציג למשתמש.
bool isSearchCancelledError(Object error) {
  if (error is SearchCancelledException) return true;
  final message = error.toString();
  return message.contains('lexical search cancelled') ||
      message.contains('user regex search cancelled');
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

/// מאתר בתוצאות המוחזקות של בקשה את השורה הראשונה של קטגוריה, כדי להציג
/// חלון תוצאות ממנה בלי לטעון את כל העמודים שלפניה (#7625).
abstract interface class SearchRowLocatorOperations {
  /// השורה (offset) של התוצאה הראשונה תחת [facet] ברשימה של [request] כולה;
  /// null כשאי אפשר לדעת אותה במדויק (רלוונטיות, איחוד, או סדר שאינו תואם).
  Future<int?> firstRowOf(SearchEngineRequest request, String facet);
}

/// ממשק קטן וניתן לבדיקה מעל מנוע החיפוש.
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

  /// כמו [primeHighlightPattern] לתבנית החיפוש החכם (טאב משוחזר במדיניות
  /// חכמה). ברירת המחדל: התבנית הרגילה.
  void primeSmartHighlightPattern(SearchEngineRequest request) =>
      primeHighlightPattern(request);

  /// מכין את תבנית ההדגשה של קורא גלוי, כל עוד [isVisible]; הבקשה ניתנת
  /// לביטול ב-[cancelLexicalSearch]. `false` — ההבאה נכשלה, ואפשר לנסות שוב.
  Future<bool> primeReaderHighlightPattern(
    SearchEngineRequest request,
    SearchQuerySemantics semantics, {
    bool Function()? isVisible,
  }) async {
    if (semantics == SearchQuerySemantics.smart) {
      primeSmartHighlightPattern(request);
    } else {
      primeHighlightPattern(request);
    }
    return true;
  }

  /// תבנית ההדגשה של עמוד PDF לפי המילים שהמנוע התאים; `null` — הקובץ
  /// [indexedFilePath] אינו באינדקס, או שאין תבנית כזו לחיפוש.
  Future<HighlightPattern?> preparePdfWordHighlightPattern(
    SearchEngineRequest request, {
    required String indexedFilePath,
  }) async => null;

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

/// The book view's index highlight request of a search (an exact search with
/// parameters runs as an advanced one, as the engine searched it).
abstract final class IndexHighlightRequests {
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
        ? IndexHighlightRequests.exactAsAdvanced(request)
        : request;
    return advanced.copyWith(
      alternativeWords: alternatives,
      negativeAlternativeWords: negativeAlternatives,
    );
  }

  Future<List<SearchResult>> searchLiteralPhrase(
    SearchEngineOperations engine,
    SearchEngineRequest request, {
    required bool includeAdjacentLine,
  }) => _track(
    () => includeAdjacentLine
        ? engine.searchExact(request)
        : engine.searchInlineExact(request),
  );

  /// [SearchRowLocatorOperations.firstRowOf] על אותה בקשה ש-[search] שולח,
  /// כדי שהמנוע יענה מהחיפוש שהוא מחזיק. רגקס של משתמש עובר מסלול אחר.
  Future<int?> firstRowOf(
    SearchEngineOperations engine,
    SearchEngineRequest request,
    String facet,
  ) => _track(
    () async =>
        engine is SearchRowLocatorOperations &&
            !UserRegexQuery.isValid(request.query)
        ? (engine as SearchRowLocatorOperations).firstRowOf(
            _withHolyNames(request),
            facet,
          )
        : null,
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

/// The lexical grouping that merges identical lines (for callers that do not
/// name the lexical engine's types).
const ResultGrouping identicalTextLexicalGrouping =
    ResultGrouping.identicalText;
