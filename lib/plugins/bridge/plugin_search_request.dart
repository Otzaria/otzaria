part of 'plugin_search_api.dart';

/// בקשת חיפוש מתוסף, אחרי אימות והמרה לטיפוסי המנוע.
class PluginSearchRequest {
  final String query;
  final bool regex;
  final String negativeQuery;
  final int limit;
  final int offset;
  final SearchMode searchMode;
  final engine.ResultsOrder order;
  final int distance;
  final int negativeDistance;
  final engine.SearchScope proximityScope;
  final engine.SearchScope negativeProximityScope;
  final engine.ResultGrouping? grouping;
  final engine.WordMatchMode wordMatchMode;
  final int wordMatchCount;

  /// מילות השאילתה (וגם השלילית) בכל סדר בתוך חלון המרווח.
  final bool anyOrder;
  final bool includeBookCounts;

  /// אפשרויות גלובליות — מורחבות לכל מילה בשאילתה בזמן ההרצה.
  final Map<String, bool> globalOptions;
  final Map<String, bool> negativeGlobalOptions;

  /// אפשרויות פר-מילה במפתחות `"{מילה}_{אינדקס}"`. גוברות על הגלובליות.
  final Map<String, Map<String, bool>> wordOptions;
  final Map<String, Map<String, bool>> negativeWordOptions;

  final Map<int, List<String>> alternativeWords;
  final Map<int, List<String>> negativeAlternativeWords;
  final Map<String, String> customSpacing;
  final Map<String, String> negativeCustomSpacing;

  const PluginSearchRequest({
    required this.query,
    this.regex = false,
    required this.negativeQuery,
    required this.limit,
    required this.offset,
    required this.searchMode,
    required this.order,
    required this.distance,
    required this.negativeDistance,
    required this.proximityScope,
    required this.negativeProximityScope,
    required this.grouping,
    required this.wordMatchMode,
    required this.wordMatchCount,
    this.anyOrder = false,
    required this.includeBookCounts,
    required this.globalOptions,
    required this.negativeGlobalOptions,
    required this.wordOptions,
    required this.negativeWordOptions,
    required this.alternativeWords,
    required this.negativeAlternativeWords,
    required this.customSpacing,
    required this.negativeCustomSpacing,
  });

  /// פרמטרים שרק המצב המתקדם מריץ. בלי הדחייה הזו הם היו נבלעים בשקט
  /// (שאילתה שלילית שאינה מסננת, מרווח שאינו נאכף) והתוסף היה מקבל
  /// תוצאות שגויות בלי שום סימן.
  static const List<String> _advancedOnlyKeys = [
    'negativeQuery',
    'negativeDistance',
    'negativeProximityScope',
    'negativeOptions',
    'negativeWordOptions',
    'negativeAlternativeWords',
    'negativeCustomSpacing',
    'alternativeWords',
    'customSpacing',
  ];

  static const Set<String> _allowedKeys = {
    'query',
    'regex',
    'negativeQuery',
    'mode',
    'order',
    'limit',
    'offset',
    'distance',
    'negativeDistance',
    'proximityScope',
    'negativeProximityScope',
    'grouping',
    'wordMatchMode',
    'wordMatchCount',
    'anyOrder',
    'includeBookCounts',
    'options',
    'negativeOptions',
    'wordOptions',
    'negativeWordOptions',
    'alternativeWords',
    'negativeAlternativeWords',
    'customSpacing',
    'negativeCustomSpacing',
    'facets',
    'categories',
    'books',
    'authors',
    'eras',
    'baseBooksOnly',
  };

  static bool _isPresent(Object? value) => switch (value) {
    null => false,
    String value => value.trim().isNotEmpty,
    Map value => value.isNotEmpty,
    List value => value.isNotEmpty,
    _ => true,
  };

  static void _rejectParametersUnsupportedByMode(
    Map<String, dynamic> args,
    SearchMode mode,
  ) {
    if (mode != SearchMode.advanced) {
      for (final key in _advancedOnlyKeys) {
        if (_isPresent(args[key])) {
          PluginSearchApi._invalid('$key requires mode: "advanced"');
        }
      }
      if (args['proximityScope'] != null &&
          args['proximityScope'] != 'wordDistance') {
        PluginSearchApi._invalid('proximityScope requires mode: "advanced"');
      }
      if (args['wordMatchMode'] != null && args['wordMatchMode'] != 'all') {
        PluginSearchApi._invalid('wordMatchMode requires mode: "advanced"');
      }
    }

    final optionKeys = <String>{
      if (args['options'] case final Map options)
        for (final key in options.keys) key.toString(),
      if (args['wordOptions'] case final Map perWord)
        for (final options in perWord.values)
          if (options is Map)
            for (final key in options.keys) key.toString(),
    };
    if (optionKeys.isEmpty) return;

    // מפתח שאינו קיים כלל קודם למגבלת המצב — אחרת שגיאת הכתיב מדווחת
    // כאילו היא אפשרות מתקדמת.
    for (final key in optionKeys) {
      if (!PluginSearchApi.wordOptionKeys.contains(key)) {
        PluginSearchApi._invalid('unknown search option "$key"');
      }
    }

    if (mode == SearchMode.fuzzy) {
      PluginSearchApi._invalid(
        'search options are not supported in mode: "fuzzy"',
      );
    }
    if (mode == SearchMode.exact) {
      for (final key in optionKeys) {
        if (!SearchQueryBuilder.exactWordOptionKeys.contains(key)) {
          PluginSearchApi._invalid(
            'search option "$key" requires mode: "advanced"',
          );
        }
      }
    }
  }

  /// "בכל סדר" חל רק על מרווח בין כל המילים; בשאר המקרים הוא היה נבלע בשקט.
  static void _rejectAnyOrderUnsupported(
    Map<String, dynamic> args,
    SearchMode mode,
    engine.SearchScope scope,
    engine.WordMatchMode wordMatchMode,
  ) {
    if (mode == SearchMode.fuzzy) {
      PluginSearchApi._invalid('anyOrder is not supported in mode: "fuzzy"');
    }
    if (scope != engine.SearchScope.wordDistance) {
      PluginSearchApi._invalid(
        'anyOrder requires proximityScope: "wordDistance"',
      );
    }
    if (wordMatchMode != engine.WordMatchMode.all) {
      PluginSearchApi._invalid('anyOrder requires wordMatchMode: "all"');
    }
    if (_isPresent(args['customSpacing'])) {
      PluginSearchApi._invalid(
        'anyOrder cannot be combined with customSpacing',
      );
    }
  }

  factory PluginSearchRequest.fromArgs(Map<String, dynamic> args) {
    final unknownKeys = args.keys.where((key) => !_allowedKeys.contains(key));
    if (unknownKeys.isNotEmpty) {
      PluginSearchApi._invalid('unknown parameter "${unknownKeys.first}"');
    }
    if (args['query'] is! String) {
      PluginSearchApi._invalid('query must be a string');
    }
    if (args['negativeQuery'] != null && args['negativeQuery'] is! String) {
      PluginSearchApi._invalid('negativeQuery must be a string');
    }
    for (final key in [
      'includeBookCounts',
      'baseBooksOnly',
      'anyOrder',
      'regex',
    ]) {
      if (args[key] != null && args[key] is! bool) {
        PluginSearchApi._invalid('$key must be a boolean');
      }
    }

    final query = (args['query'] as String).trim();
    if (query.isEmpty) {
      throw Exception('error.invalid_params: query required');
    }

    final searchMode = PluginSearchApi._enumArg(
      PluginSearchApi.searchModes,
      args['mode'],
      SearchMode.exact,
    );
    _rejectParametersUnsupportedByMode(args, searchMode);
    final regex = args['regex'] == true;
    if (regex && searchMode != SearchMode.exact) {
      PluginSearchApi._invalid('regex: true requires mode: "exact"');
    }
    final regexPlan = regex ? UserRegexQuery.plan(query) : null;
    if (regex) {
      if (regexPlan == null) {
        PluginSearchApi._invalid(
          'query must be a valid /…/ regex (max 300 characters)',
        );
      }
      const incompatible = [
        'negativeQuery',
        'negativeDistance',
        'negativeProximityScope',
        'negativeOptions',
        'negativeWordOptions',
        'negativeAlternativeWords',
        'negativeCustomSpacing',
        'options',
        'wordOptions',
        'alternativeWords',
        'customSpacing',
        'distance',
        'proximityScope',
        'wordMatchMode',
        'wordMatchCount',
        'anyOrder',
      ];
      for (final key in incompatible) {
        if (_isPresent(args[key])) {
          PluginSearchApi._invalid('$key is not supported with regex: true');
        }
      }
    }

    final rawLimit = PluginSearchApi._intArg(
      args['limit'],
      'limit',
      fallback: PluginSearchApi.defaultLimit,
      min: 1,
    );
    final limit = rawLimit > PluginSearchApi.maxLimit
        ? PluginSearchApi.maxLimit
        : rawLimit;
    final offset = PluginSearchApi._intArg(
      args['offset'],
      'offset',
      fallback: 0,
    );
    if (offset > PluginSearchApi.maxResultWindow - limit) {
      PluginSearchApi._invalid(
        'offset + limit must not exceed ${PluginSearchApi.maxResultWindow}',
      );
    }

    final distance = PluginSearchApi._intArg(
      args['distance'],
      'distance',
      fallback: 0,
      max: searchMode == SearchMode.fuzzy
          ? PluginSearchApi.fuzzyMaxDistance
          : PluginSearchApi._uint32Max,
    );
    final proximityScope = PluginSearchApi._enumArg(
      PluginSearchApi.proximityScopes,
      args['proximityScope'],
      engine.SearchScope.wordDistance,
    );
    final wordMatchMode = PluginSearchApi._enumArg(
      PluginSearchApi.wordMatchModes,
      args['wordMatchMode'],
      engine.WordMatchMode.all,
    );
    if (args['wordMatchCount'] != null &&
        (searchMode != SearchMode.advanced ||
            wordMatchMode != engine.WordMatchMode.atLeast)) {
      PluginSearchApi._invalid(
        'wordMatchCount requires mode: "advanced" and wordMatchMode: "atLeast"',
      );
    }
    final wordMatchCount = PluginSearchApi._intArg(
      args['wordMatchCount'],
      'wordMatchCount',
      fallback: 2,
      min: 1,
    );
    final anyOrder = args['anyOrder'] == true;
    if (anyOrder) {
      _rejectAnyOrderUnsupported(
        args,
        searchMode,
        proximityScope,
        wordMatchMode,
      );
    }

    final order = PluginSearchApi._enumArg(
      PluginSearchApi.resultOrders,
      args['order'],
      regex ? engine.ResultsOrder.catalogue : engine.ResultsOrder.relevance,
    );
    final grouping = PluginSearchApi._enumArg(
      PluginSearchApi.groupingModes,
      args['grouping'],
      ResultGroupingMode.none,
    ).engineGrouping;
    if (regex && grouping != null) {
      PluginSearchApi._invalid('grouping is not supported with regex: true');
    }
    if (regexPlan?.kind == engine.UserRegexKind.crossSpace &&
        order != engine.ResultsOrder.catalogue) {
      PluginSearchApi._invalid('cross-space regex requires order: "catalogue"');
    }

    return PluginSearchRequest(
      query: query,
      regex: regex,
      negativeQuery: args['negativeQuery'] as String? ?? '',
      limit: limit,
      offset: offset,
      searchMode: searchMode,
      order: order,
      distance: distance,
      negativeDistance: PluginSearchApi._intArg(
        args['negativeDistance'],
        'negativeDistance',
        fallback: distance,
      ),
      proximityScope: proximityScope,
      negativeProximityScope: PluginSearchApi._enumArg(
        PluginSearchApi.proximityScopes,
        args['negativeProximityScope'],
        proximityScope,
      ),
      grouping: grouping,
      wordMatchMode: wordMatchMode,
      wordMatchCount: wordMatchCount,
      anyOrder: anyOrder,
      includeBookCounts: args['includeBookCounts'] == true,
      globalOptions: PluginSearchApi._boolMap(args['options'], 'options'),
      negativeGlobalOptions: PluginSearchApi._boolMap(
        args['negativeOptions'],
        'negativeOptions',
      ),
      wordOptions: PluginSearchApi._perWordOptions(
        args['wordOptions'],
        'wordOptions',
      ),
      negativeWordOptions: PluginSearchApi._perWordOptions(
        args['negativeWordOptions'],
        'negativeWordOptions',
      ),
      alternativeWords: PluginSearchApi._alternativeWords(
        args['alternativeWords'],
        'alternativeWords',
      ),
      negativeAlternativeWords: PluginSearchApi._alternativeWords(
        args['negativeAlternativeWords'],
        'negativeAlternativeWords',
      ),
      customSpacing: PluginSearchApi._customSpacing(
        args['customSpacing'],
        'customSpacing',
      ),
      negativeCustomSpacing: PluginSearchApi._customSpacing(
        args['negativeCustomSpacing'],
        'negativeCustomSpacing',
      ),
    );
  }

  /// הפרמטרים אחרי צמצום למה שהמצב הנבחר תומך בו — אותו נרמול שמסך
  /// החיפוש מריץ, כך שתוסף לא יקבל התנהגות אחרת מהאפליקציה.
  SearchModeScopedParameters get _parameters =>
      SearchQueryBuilder.normalizeParametersForMode(
        searchMode,
        customSpacing: customSpacing,
        alternativeWords: alternativeWords,
        searchOptions: _mergedOptions(globalOptions, wordOptions, query),
      );

  SearchModeScopedParameters get _negativeParameters =>
      SearchQueryBuilder.normalizeParametersForMode(
        searchMode,
        customSpacing: negativeCustomSpacing,
        alternativeWords: negativeAlternativeWords,
        searchOptions: _mergedOptions(
          negativeGlobalOptions,
          negativeWordOptions,
          negativeQuery,
        ),
      );

  static Map<String, Map<String, bool>> _mergedOptions(
    Map<String, bool> global,
    Map<String, Map<String, bool>> perWord,
    String query,
  ) {
    if (query.isEmpty) return const {};
    final merged = global.isEmpty
        ? <String, Map<String, bool>>{}
        : SearchQueryBuilder.expandGlobalOptionsToWords(query, global);
    for (final entry in perWord.entries) {
      merged[entry.key] = entry.value;
    }
    return merged;
  }

  /// מוודא שהמפות הפר-מיליות מתאימות לפיצול המילים של השאילתה: מפתח
  /// `"מילה_אינדקס"` שאינו תואם, או אינדקס מחוץ לטווח, נבלע במנוע בשקט
  /// והתוסף היה מקבל תוצאות בלי האפשרויות שביקש.
  void validateAgainstQuery() {
    _validateSide(query, wordOptions, alternativeWords, customSpacing, '');
    _validateSide(
      negativeQuery,
      negativeWordOptions,
      negativeAlternativeWords,
      negativeCustomSpacing,
      'negative',
    );
  }

  static void _validateSide(
    String query,
    Map<String, Map<String, bool>> wordOptions,
    Map<int, List<String>> alternativeWords,
    Map<String, String> customSpacing,
    String prefix,
  ) {
    if (wordOptions.isEmpty &&
        alternativeWords.isEmpty &&
        customSpacing.isEmpty) {
      return;
    }
    final matches = SearchQueryBuilder.restoredPerWordStateMatches(
      query,
      searchOptions: wordOptions,
      alternativeWords: alternativeWords,
      spacingValues: customSpacing,
    );
    if (!matches) {
      PluginSearchApi._invalid(
        '${prefix.isEmpty ? '' : '$prefix '}per-word parameters do not match '
        'the query words: keys must be "{word}_{index}" and indices must be '
        'within the query (${SearchQueryBuilder.splitQueryWords(query).join(', ')})',
      );
    }
  }

  String get sanitizedQuery => regex
      ? SearchQueryBuilder.engineQuery(query)
      : SearchQueryBuilder.sanitizeQuery(query);

  String get sanitizedNegativeQuery =>
      SearchQueryBuilder.sanitizeQuery(negativeQuery);

  Map<String, String> get effectiveCustomSpacing => _parameters.customSpacing;
  Map<int, List<String>> get effectiveAlternativeWords =>
      _parameters.alternativeWords;
  Map<String, Map<String, bool>> get effectiveSearchOptions =>
      _parameters.searchOptions;

  Map<String, String> get effectiveNegativeCustomSpacing =>
      _negativeParameters.customSpacing;
  Map<int, List<String>> get effectiveNegativeAlternativeWords =>
      _negativeParameters.alternativeWords;
  Map<String, Map<String, bool>> get effectiveNegativeSearchOptions =>
      _negativeParameters.searchOptions;
}

/// הגדרות פתיחת טאב חיפוש מתוסף (`reader.openSearchTab` → `settings`).
///
/// תת-קבוצה של פרמטרי `search.query` — כל מה שטאב החיפוש מחזיק: מצב, מרווח,
/// מדיניות התאמה, אפשרויות מילה, השאילתה השלילית, מילים חלופיות, מרווחים
/// מותאמים והיקף החיפוש. ה-parser משתמש באותו מסלול אימות של
/// `PluginSearchRequest` כדי שהתוסף לא יקבל התנהגות שונה ממסך החיפוש: מפתח
/// לא מוכר, אפשרות שאין למצב הנבחר, או מפתח פר-מילה שאינו תואם לשאילתה —
/// נדחים ב-`error.invalid_params` ולא נבלעים בשקט.
class PluginOpenSearchTabSettings {
  final SearchMode searchMode;
  final int distance;
  final engine.SearchScope proximityScope;
  final engine.WordMatchMode wordMatchMode;
  final int wordMatchCount;
  final bool anyOrder;

  /// אפשרויות פר-מילה אפקטיביות (גלובליות מורחבות לכל מילה + פר-מילה),
  /// מנורמלות למצב — בדיוק מה שמסך החיפוש שולח למנוע.
  final Map<String, Map<String, bool>> searchOptions;

  final String negativeQuery;
  final Map<String, Map<String, bool>> negativeSearchOptions;
  final Map<int, List<String>> alternativeWords;
  final Map<int, List<String>> negativeAlternativeWords;
  final Map<String, String> customSpacing;
  final Map<String, String> negativeCustomSpacing;

  /// היקף החיפוש כ-facets של המנוע; `["/"]` הוא כל הספרייה.
  final List<String> facets;

  const PluginOpenSearchTabSettings({
    required this.searchMode,
    required this.distance,
    required this.proximityScope,
    required this.wordMatchMode,
    required this.wordMatchCount,
    this.anyOrder = false,
    required this.searchOptions,
    this.negativeQuery = '',
    this.negativeSearchOptions = const {},
    this.alternativeWords = const {},
    this.negativeAlternativeWords = const {},
    this.customSpacing = const {},
    this.negativeCustomSpacing = const {},
    this.facets = const ['/'],
  });

  /// מפתחות ה-`settings` הנתמכים על ידי `reader.openSearchTab`. השאר של
  /// `search.query` אין לו מקום בטאב: דפדוף וספירת ספרים, סדר וקיבוץ (נקבעים
  /// לפי העדפות המשתמש), ומרווח/היקף קרבה נפרדים לשאילתה השלילית.
  static const Set<String> _allowedKeys = {
    'mode',
    'distance',
    'proximityScope',
    'wordMatchMode',
    'wordMatchCount',
    'anyOrder',
    'options',
    'wordOptions',
    'negativeQuery',
    'negativeOptions',
    'negativeWordOptions',
    'alternativeWords',
    'negativeAlternativeWords',
    'customSpacing',
    'negativeCustomSpacing',
    'facets',
    'categories',
    'books',
    'authors',
    'eras',
    'baseBooksOnly',
  };

  /// ברירות המחדל של הטאב — זהות ל-`SearchConfiguration()`.
  static const PluginOpenSearchTabSettings _defaults =
      PluginOpenSearchTabSettings(
        searchMode: SearchMode.advanced,
        distance: 0,
        proximityScope: engine.SearchScope.wordDistance,
        wordMatchMode: engine.WordMatchMode.all,
        wordMatchCount: 2,
        searchOptions: {},
      );

  /// [findBook] מאתר את הספרים של `books`, כמו ב-`search.query`. בלעדיו
  /// אין קטלוג לחפש בו, וכל ספר נדחה ב-`error.not_found`.
  static PluginOpenSearchTabSettings parse(
    Object? raw, {
    required String query,
    Book? Function(Map<String, dynamic> identity)? findBook,
  }) {
    if (raw == null) return _defaults;
    if (raw is! Map) {
      PluginSearchApi._invalid('settings must be an object');
    }
    final args = Map<String, dynamic>.from(raw);
    final unknownKeys = args.keys
        .where((key) => !_allowedKeys.contains(key))
        .toList();
    if (unknownKeys.isNotEmpty) {
      PluginSearchApi._invalid(
        'unknown settings parameter "${unknownKeys.first}"',
      );
    }

    // המפתחות המותרים הם תת-קבוצה של search.query, ולכן כל האימות של
    // PluginSearchRequest (מגבלות מצב, מפתחות אפשרויות, מבני ערכים) חל כאן גם.
    final miniArgs = <String, dynamic>{
      for (final entry in args.entries)
        if (entry.value != null) entry.key: entry.value,
      'query': query,
      'mode': args['mode'] ?? 'advanced',
    };
    final request = PluginSearchRequest.fromArgs(miniArgs)
      ..validateAgainstQuery();
    return PluginOpenSearchTabSettings(
      searchMode: request.searchMode,
      distance: request.distance,
      proximityScope: request.proximityScope,
      wordMatchMode: request.wordMatchMode,
      wordMatchCount: request.wordMatchCount,
      anyOrder: request.anyOrder,
      searchOptions: request.effectiveSearchOptions,
      negativeQuery: request.negativeQuery.trim(),
      negativeSearchOptions: request.effectiveNegativeSearchOptions,
      alternativeWords: request.effectiveAlternativeWords,
      negativeAlternativeWords: request.effectiveNegativeAlternativeWords,
      customSpacing: request.effectiveCustomSpacing,
      negativeCustomSpacing: request.effectiveNegativeCustomSpacing,
      facets: PluginSearchApi.resolveFacets(
        miniArgs,
        findBook: findBook ?? (_) => null,
      ),
    );
  }
}
