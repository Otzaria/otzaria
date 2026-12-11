import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/models/external_search_status.dart';
import 'package:otzaria/search/models/external_search_summary.dart';
import 'package:otzaria/search/models/search_preview_target.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_defaults.dart';
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

class SearchingTab extends OpenedTab {
  late final SearchBloc searchBloc;
  final queryController = TextEditingController();
  final negativeQueryController = TextEditingController();
  final searchFieldFocusNode = FocusNode();
  late final ValueNotifier<String> titleNotifier;

  /// מצב עץ סינון התוצאות. נפתח לפי ההעדפה הגלובלית האחרונה של המשתמש,
  /// כך שהסתרה ידנית נשמרת גם לטאבים אחרים ולהפעלה הבאה.
  final ValueNotifier<bool> isLeftPaneOpen = ValueNotifier(
    SearchDefaults.initialResultsTreeOpenForNewSearch(),
  );

  /// סיכום סיווג התוצאות של ספק החיפוש החיצוני (תוסף), כשפעיל — מזין את
  /// ספירות הקטגוריות בעץ הסינון. נכתב ע"י מדור התוצאות החיצוני.
  final ValueNotifier<ExternalSearchSummary?> externalSearchSummary =
      ValueNotifier(null);

  /// מצב המדור החיצוני להצגה בשורת המונים שבראש הטאב (מקור, התקדמות
  /// וספירות). נכתב ע"י מדור התוצאות החיצוני; null כשאין ספק פעיל.
  final ValueNotifier<ExternalSearchStatus?> externalSearchStatus =
      ValueNotifier(null);

  /// התוצאה שמוצגת כרגע בתצוגה המקדימה (לחיצה אחת על תוצאה); null = סגורה.
  /// מצב זמני של המסך — לא נשמר ב-JSON של הטאב.
  final ValueNotifier<SearchPreviewTarget?> previewTarget = ValueNotifier(null);

  /// [previewTarget] שהסינון בעץ הוציא מהרשימה: החלונית נשארת פתוחה ובמקום
  /// התוכן מבקשת לבחור תוצאה. בחירה אחרת מחליפה את [previewTarget] ומבטלת זאת.
  final ValueNotifier<SearchPreviewTarget?> filteredOutPreview = ValueNotifier(
    null,
  );

  // אפשרויות חיפוש לכל מילה (מילה_אינדקס -> אפשרויות)
  final Map<String, Map<String, bool>> searchOptions = {};
  final Map<String, Map<String, bool>> negativeSearchOptions = {};

  // אפשרויות חיפוש גלובליות החלות על כל המילים יחד
  // (אינן נאבדות בשינוי מילים בשאילתה)
  final Map<String, bool> globalSearchOptions = {};
  final Map<String, bool> negativeGlobalSearchOptions = {};

  // האם להשתמש בהגדרות הגלובליות (true) או בהגדרות פר-מילה (false)
  final ValueNotifier<bool> useGlobalSearchOptions = ValueNotifier(true);
  final ValueNotifier<bool> useGlobalNegativeSearchOptions = ValueNotifier(
    true,
  );

  // מילים חילופיות לכל מילה (אינדקס_מילה -> רשימת מילים חילופיות)
  final Map<int, List<String>> alternativeWords = {};
  final Map<int, List<String>> negativeAlternativeWords = {};

  // הרחבת החיפוש בחלופות השמורות הגלובליות — כבוי בכל חיפוש חדש (לא נשמר)
  bool useSavedAlternatives = false;

  // מרווחים בין מילים (מפתח_מרווח -> ערך_מרווח)
  final Map<String, String> spacingValues = {};
  final Map<String, String> negativeSpacingValues = {};

  // notifier לעדכון התצוגה כשמשתמש משנה אפשרויות
  final ValueNotifier<int> searchOptionsChanged = ValueNotifier(0);
  final ValueNotifier<int> negativeSearchOptionsChanged = ValueNotifier(0);

  // notifier לעדכון התצוגה כשמשתמש משנה מילים חילופיות
  final ValueNotifier<int> alternativeWordsChanged = ValueNotifier(0);
  final ValueNotifier<int> negativeAlternativeWordsChanged = ValueNotifier(0);

  // notifier לעדכון התצוגה כשמשתמש משנה מרווחים
  final ValueNotifier<int> spacingValuesChanged = ValueNotifier(0);
  final ValueNotifier<int> negativeSpacingValuesChanged = ValueNotifier(0);

  // מטמון של בקשות ספירה פעילות כדי למנוע קריאות כפולות

  static String titleForQuery(String query) {
    final trimmedQuery = query.trim();
    if (trimmedQuery.isEmpty) {
      return 'חיפוש';
    }
    return 'חיפוש: ${shortenQueryForTitle(trimmedQuery)}';
  }

  /// הכותרת נמדדת ומצוירת בשורה אחת ברוחב לא מוגבל; שאילתה של ספר שלם
  /// שהודבק תוקעת את ה-UI לשניות.
  static String shortenQueryForTitle(String query) {
    const maxChars = 100;
    final runes = query.runes;
    if (runes.length <= maxChars) return query;
    return '${String.fromCharCodes(runes.take(maxChars))}…';
  }

  static Future<void> waitForFirstResultFrame() async {
    // Bloc listeners schedule the result build after emit returns.
    await Future<void>.delayed(Duration.zero);
    final binding = WidgetsBinding.instance;
    if (binding.framesEnabled && binding.hasScheduledFrame) {
      // A window may be minimized between scheduling and the next vsync.
      await binding.endOfFrame.timeout(
        const Duration(milliseconds: 250),
        onTimeout: () {},
      );
    }
  }

  SearchingTab(
    super.title,
    String? searchText, {
    super.isPinned = false,
    super.dedupeKey,
    SearchConfiguration? initialConfiguration,
    SearchBloc? searchBloc,

    /// האם להריץ אוטומטית שאילתה ממתינה (queryController) כשהטאב מוצג
    /// לראשונה. תוספים יכולים לפתוח טאב עם הטקסט בשדה בלי להריץ חיפוש
    /// (reader.openSearchTab עם autoSearch: false) — אז המשתמש מריץ ידנית.
    this.autoRunInitialSearch = true,
  }) {
    // בלי configuration מפורשת זה טאב חיפוש חדש — הוא נפתח עם המיון ומצב
    // האיחוד שהמשתמש בחר לאחרונה.
    this.searchBloc =
        searchBloc ??
        SearchBloc(
          waitForFirstResultFrame: waitForFirstResultFrame,
          initialConfiguration:
              initialConfiguration ?? SearchDefaults.withResultPreferences(),
        );
    // מקצרים כותרת נגזרת גם בשחזור, בלי להחליף כותרת מפורשת אחרת.
    if (searchText != null && title == 'חיפוש: ${searchText.trim()}') {
      title = titleForQuery(searchText);
    }
    titleNotifier = ValueNotifier(title);
    if (searchText != null) {
      queryController.text = searchText;
      // החיפוש מופעל לעצמאי כשהטאב מוצג לראשונה (ראה TantivyFullTextSearch.initState)
    }
    _followWordState(
      queryController,
      alternativeWords,
      spacingValues,
      alternativeWordsChanged,
      spacingValuesChanged,
    );
    _followWordState(
      negativeQueryController,
      negativeAlternativeWords,
      negativeSpacingValues,
      negativeAlternativeWordsChanged,
      negativeSpacingValuesChanged,
    );
  }

  /// מילים חלופיות ומרווחים שמורים לפי אינדקס המילה ועוברים עם המילה שלהם
  /// כשהטקסט משתנה. ההתאמה היא מול הטקסט שבו הוגדרו, כדי שתיקון זמני של
  /// מילה בזמן ההקלדה לא ימחק אותם.
  void _followWordState(
    TextEditingController controller,
    Map<int, List<String>> alternatives,
    Map<String, String> spacing,
    ValueNotifier<int> alternativesChanged,
    ValueNotifier<int> spacingChanged,
  ) {
    const equality = DeepCollectionEquality();
    Map<int, List<String>> copy(Map<int, List<String>> words) => {
      for (final entry in words.entries) entry.key: List.of(entry.value),
    };
    var lastQuery = controller.text;
    var anchorQuery = lastQuery;
    var anchor = (<int, List<String>>{}, <String, String>{});
    var mapped = anchor;
    bool isMapped() =>
        equality.equals(alternatives, mapped.$1) &&
        equality.equals(spacing, mapped.$2);
    controller.addListener(() {
      final query = controller.text;
      if (query == lastQuery) return;
      // שינוי שלא נעשה כאן (המשתמש, שחזור) הוגדר על הטקסט הקודם.
      if (!isMapped()) {
        anchorQuery = lastQuery;
        anchor = (copy(alternatives), Map.of(spacing));
      }
      lastQuery = query;
      mapped = SearchQueryBuilder.remapPerWordState(
        fromQuery: anchorQuery,
        toQuery: query,
        alternativeWords: anchor.$1,
        spacingValues: anchor.$2,
      );
      // שדה שהתרוקן פותח שאילתה חדשה; ההגדרות הישנות לא חוזרות.
      if (query.trim().isEmpty) (anchorQuery, anchor) = (query, mapped);
      if (isMapped()) return;
      alternatives
        ..clear()
        ..addAll(copy(mapped.$1));
      spacing
        ..clear()
        ..addAll(mapped.$2);
      alternativesChanged.value++;
      spacingChanged.value++;
    });
  }

  /// חיפוש חדש לפי ברירות המחדל של המשתמש — מצב, מרווח, טווח הקרבה, סדר
  /// המילים ואפשרויות המילה;
  /// [mode] מפורש (מקיצור או מקישור) גובר על המצב השמור.
  factory SearchingTab.newSearch(
    String title,
    String query, {
    SearchMode? mode,
    bool withResultPreferences = true,
    SearchDefaultsScope defaultsScope = SearchDefaultsScope.library,
  }) {
    final searchMode =
        mode ?? SearchDefaults.initialModeForNewSearch(scope: defaultsScope);
    final policy = SearchDefaults.initialMatchPolicyForNewSearch(
      scope: defaultsScope,
    );
    final config = SearchConfiguration(
      searchMode: searchMode,
      distance: searchMode == SearchMode.fuzzy
          ? kMaxFuzzyDistance
          : SearchDefaults.initialDistanceForNewSearch(
              searchMode,
              scope: defaultsScope,
            ),
      proximityScope: policy.proximityScope,
      wordMatchMode: policy.wordMatchMode,
      wordMatchCount: policy.wordMatchCount,
      anyOrder: SearchDefaults.initialAnyOrderForNewSearch(
        scope: defaultsScope,
      ),
    );
    return SearchingTab(
        title,
        query,
        initialConfiguration: withResultPreferences
            ? SearchDefaults.withResultPreferences(config)
            : config,
      )
      ..globalSearchOptions.addAll(
        SearchDefaults.initialOptionsForMode(searchMode, scope: defaultsScope),
      );
  }

  /// האם להריץ אוטומטית שאילתה ממתינה בפתיחה הראשונה של הטאב.
  final bool autoRunInitialSearch;

  static int _pluginTabCounter = 0;

  /// מזהה הטאב ב-`search.completed`. נוצר בכל יצירה של טאב (גם שכפול), ואינו
  /// נשמר: הוא תקף כל עוד הטאב חי בתהליך הזה.
  final String pluginTabId =
      'search-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
      '-${(_pluginTabCounter++).toRadixString(36)}';

  int? _publishedSearchRequestId;

  /// החלפת בעלות החלון אינה משדרת שוב השלמה שכבר נמסרה.
  bool claimSearchCompletion(int requestId) {
    if (_publishedSearchRequestId == requestId) return false;
    _publishedSearchRequestId = requestId;
    return true;
  }

  /// מפנה לקונסטרוקטור [SearchingTab.clone], שהוא המקום היחיד שיודע אילו
  /// שדות חיפוש להעתיק. `OpenedTab.from` קורא לקונסטרוקטור ישירות.
  @override
  OpenedTab clone() => SearchingTab.clone(this);

  factory SearchingTab.clone(SearchingTab other) {
    // ה-configuration מועברת ל-Bloc בעת בנייתו, ולא דרך events אחר-כך,
    // כדי למנוע race condition עם UpdateSearchQuery ש-UI שולח ב-initState
    // (ראה הערה מקבילה ב-[SearchingTab.fromJson]).
    final cloned = SearchingTab(
      other.title,
      other.queryController.text,
      isPinned: other.isPinned,
      dedupeKey: other.dedupeKey,
      initialConfiguration: other.searchBloc.state.configuration,
      autoRunInitialSearch: other.autoRunInitialSearch,
    );

    cloned.searchOptions.addAll(
      other.searchOptions.map(
        (key, value) => MapEntry(key, Map<String, bool>.from(value)),
      ),
    );
    cloned.globalSearchOptions.addAll(other.globalSearchOptions);
    cloned.negativeSearchOptions.addAll(
      other.negativeSearchOptions.map(
        (key, value) => MapEntry(key, Map<String, bool>.from(value)),
      ),
    );
    cloned.negativeGlobalSearchOptions.addAll(
      other.negativeGlobalSearchOptions,
    );
    cloned.useGlobalSearchOptions.value = other.useGlobalSearchOptions.value;
    cloned.useGlobalNegativeSearchOptions.value =
        other.useGlobalNegativeSearchOptions.value;
    cloned.alternativeWords.addAll(
      other.alternativeWords.map(
        (key, value) => MapEntry(key, List<String>.from(value)),
      ),
    );
    cloned.spacingValues.addAll(other.spacingValues);
    cloned.negativeQueryController.text = other.negativeQueryController.text;
    cloned.negativeAlternativeWords.addAll(
      other.negativeAlternativeWords.map(
        (key, value) => MapEntry(key, List<String>.from(value)),
      ),
    );
    cloned.negativeSpacingValues.addAll(other.negativeSpacingValues);
    cloned.isLeftPaneOpen.value = other.isLeftPaneOpen.value;

    if (other.searchBloc.state.searchQuery.trim().isNotEmpty) {
      cloned.updateTitleFromAppliedQuery(other.searchBloc.state.searchQuery);
    }

    return cloned;
  }

  void updateTitleFromAppliedQuery(String query) {
    final newTitle = titleForQuery(query);
    if (title == newTitle) {
      return;
    }
    title = newTitle;
    titleNotifier.value = newTitle;
  }

  /// מחזיר את אפשרויות החיפוש האפקטיביות לפי המצב הנוכחי (גלובלי/פר-מילה).
  /// במצב גלובלי - מרחיב את ההגדרות הגלובליות לכל מילה בשאילתה.
  /// במצב פר-מילה - מחזיר את ההגדרות הפר-מיליות הקיימות.
  Map<String, Map<String, bool>> effectiveSearchOptions({String? query}) {
    return SearchQueryBuilder.effectiveSearchOptions(
      query: query ?? queryController.text,
      useGlobalOptions: useGlobalSearchOptions.value,
      globalOptions: globalSearchOptions,
      perWordOptions: searchOptions,
    );
  }

  Map<String, Map<String, bool>> effectiveNegativeSearchOptions({
    String? query,
  }) {
    return SearchQueryBuilder.effectiveSearchOptions(
      query: query ?? negativeQueryController.text,
      useGlobalOptions: useGlobalNegativeSearchOptions.value,
      globalOptions: negativeGlobalSearchOptions,
      perWordOptions: negativeSearchOptions,
    );
  }

  /// הגדרות החיפוש השמורות בטאב (חיוביות ושליליות), מנורמלות למצב החיפוש
  /// הנוכחי שלו.
  (SearchModeScopedParameters, SearchModeScopedParameters)
  normalizedSearchParameters(String query, String negativeQuery) {
    final searchMode = searchBloc.state.configuration.searchMode;
    return (
      SearchQueryBuilder.normalizeParametersForMode(
        searchMode,
        customSpacing: spacingValues,
        alternativeWords: alternativeWords,
        searchOptions: effectiveSearchOptions(query: query),
      ),
      SearchQueryBuilder.normalizeParametersForMode(
        searchMode,
        customSpacing: negativeSpacingValues,
        alternativeWords: negativeAlternativeWords,
        searchOptions: effectiveNegativeSearchOptions(query: negativeQuery),
      ),
    );
  }

  /// "ניקוד"/"טעמים" מסומנים (במצב מתקדם, גלובלית או פר-מילה), ולכן אסור למחוק
  /// ניקוד מהשאילתה. נבדק על מפות המקור, כי האפקטיביות נבנות אחרי המחיקה.
  bool get requestsVocalizedSearch =>
      searchBloc.state.configuration.searchMode == SearchMode.advanced &&
      (useGlobalSearchOptions.value
          ? SearchQueryBuilder.globalOptionsRequestVocalized(
              globalSearchOptions,
            )
          : SearchQueryBuilder.optionsRequestVocalized(searchOptions));

  /// מעתיק הגדרות פר-מילה לעריכה בטאב הזה. המקור עשוי להיות פלט מנורמל
  /// (רשימות באורך קבוע), ועריכה בטאב אינה משנה אותו.
  void copyWordSettingsFrom({
    required Map<String, Map<String, bool>> searchOptions,
    required Map<int, List<String>> alternativeWords,
    required Map<String, String> spacingValues,
  }) {
    this.searchOptions.addAll(
      searchOptions.map(
        (key, value) => MapEntry(key, Map<String, bool>.from(value)),
      ),
    );
    this.alternativeWords.addAll(
      alternativeWords.map(
        (key, value) => MapEntry(key, List<String>.from(value)),
      ),
    );
    this.spacingValues.addAll(spacingValues);
  }

  @override
  void dispose() {
    titleNotifier.dispose();
    queryController.dispose();
    negativeQueryController.dispose();
    searchFieldFocusNode.dispose();
    searchOptionsChanged.dispose();
    alternativeWordsChanged.dispose();
    spacingValuesChanged.dispose();
    negativeSearchOptionsChanged.dispose();
    negativeAlternativeWordsChanged.dispose();
    negativeSpacingValuesChanged.dispose();
    useGlobalSearchOptions.dispose();
    useGlobalNegativeSearchOptions.dispose();
    externalSearchSummary.dispose();
    externalSearchStatus.dispose();
    previewTarget.dispose();
    filteredOutPreview.dispose();
    // סגירת ה-bloc כדי למנוע דליפה
    searchBloc.close();
    super.dispose();
  }

  factory SearchingTab.fromJson(Map<String, dynamic> json) {
    // ה-configuration מוטמעת ב-SearchBloc בבנייתו ולא דרך events: אלה עלולים
    // להתעבד אחרי החיפוש הראשון של ה-UI, שירוץ עם distance=0 במקום הערך השמור.
    const defaultConfig = SearchConfiguration();
    final distanceJson = json['distance'];
    final searchModeIndex = json['searchMode'];
    final numResultsJson = json['numResults'];
    final sortByIndex = json['sortBy'];
    final rawCurrentFacets = json['currentFacets'];
    final rawScopeFacets = json['searchScopeFacets'];

    final initialDistance = distanceJson is int
        ? distanceJson
        : defaultConfig.distance;
    final initialMode =
        (searchModeIndex is int &&
            searchModeIndex >= 0 &&
            searchModeIndex < SearchMode.values.length)
        ? SearchMode.values[searchModeIndex]
        : defaultConfig.searchMode;
    final initialNumResults = numResultsJson is int
        ? numResultsJson
        : defaultConfig.numResults;
    final initialSortBy =
        (sortByIndex is int &&
            sortByIndex >= 0 &&
            sortByIndex < ResultsOrder.values.length)
        ? ResultsOrder.values[sortByIndex]
        : defaultConfig.sortBy;
    final scopeIndex = json['proximityScope'];
    final initialProximityScope =
        (scopeIndex is int &&
            scopeIndex >= 0 &&
            scopeIndex < SearchScope.values.length)
        ? SearchScope.values[scopeIndex]
        : defaultConfig.proximityScope;
    final groupingIndex = json['resultGrouping'];
    final initialGrouping =
        (groupingIndex is int &&
            groupingIndex >= 0 &&
            groupingIndex < ResultGroupingMode.values.length)
        ? ResultGroupingMode.values[groupingIndex]
        : defaultConfig.resultGrouping;
    final initialCurrentFacets = rawCurrentFacets is List
        ? rawCurrentFacets.map((e) => e.toString()).toList(growable: false)
        : defaultConfig.currentFacets;
    final initialScopeFacets = rawScopeFacets is List
        ? rawScopeFacets.map((e) => e.toString()).toList(growable: false)
        : defaultConfig.searchScopeFacets;
    final wordMatchModeIndex = json['wordMatchMode'];
    final initialWordMatchMode =
        (wordMatchModeIndex is int &&
            wordMatchModeIndex >= 0 &&
            wordMatchModeIndex < WordMatchMode.values.length)
        ? WordMatchMode.values[wordMatchModeIndex]
        : defaultConfig.wordMatchMode;
    final wordMatchCountJson = json['wordMatchCount'];
    final initialWordMatchCount =
        wordMatchCountJson is int && wordMatchCountJson >= 1
        ? wordMatchCountJson
        : defaultConfig.wordMatchCount;

    final initialConfig = SearchConfiguration(
      distance: initialDistance,
      proximityScope: initialProximityScope,
      searchMode: initialMode,
      numResults: initialNumResults,
      sortBy: initialSortBy,
      resultGrouping: initialGrouping,
      currentFacets: initialCurrentFacets,
      searchScopeFacets: initialScopeFacets,
      wordMatchMode: initialWordMatchMode,
      wordMatchCount: initialWordMatchCount,
      anyOrder: json['anyOrder'] == true,
      pluginSearchSelections: switch (json['pluginSearchSelections']) {
        final Map values => {
          for (final entry in values.entries)
            if (entry.key is String && entry.value is bool)
              entry.key as String: entry.value as bool,
        },
        _ => defaultConfig.pluginSearchSelections,
      },
      regexEnabled: json['regexEnabled'] == true,
      caseSensitive: json['caseSensitive'] == true,
      multiline: json['multiline'] == true,
      dotAll: json['dotAll'] == true,
      unicode: json['unicode'] is bool
          ? json['unicode'] as bool
          : defaultConfig.unicode,
    );

    final tab = SearchingTab(
      json['title'],
      json['searchText'],
      isPinned: json['isPinned'] ?? false,
      initialConfiguration: initialConfig,
      autoRunInitialSearch: json['autoRunInitialSearch'] is bool
          ? json['autoRunInitialSearch'] as bool
          : true,
    );
    tab.negativeQueryController.text = json['negativeSearchText'] ?? '';

    final rawSearchOptions = json['searchOptions'];
    if (rawSearchOptions is Map) {
      for (final entry in rawSearchOptions.entries) {
        final value = entry.value;
        if (value is Map) {
          tab.searchOptions[entry.key.toString()] = {
            for (final inner in value.entries)
              inner.key.toString(): inner.value == true,
          };
        }
      }
    }

    final rawGlobalOptions = json['globalSearchOptions'];
    if (rawGlobalOptions is Map) {
      for (final entry in rawGlobalOptions.entries) {
        tab.globalSearchOptions[entry.key.toString()] = entry.value == true;
      }
    }

    final rawNegativeSearchOptions = json['negativeSearchOptions'];
    if (rawNegativeSearchOptions is Map) {
      for (final entry in rawNegativeSearchOptions.entries) {
        final value = entry.value;
        if (value is Map) {
          tab.negativeSearchOptions[entry.key.toString()] = {
            for (final inner in value.entries)
              inner.key.toString(): inner.value == true,
          };
        }
      }
    }

    final rawNegativeGlobalOptions = json['negativeGlobalSearchOptions'];
    if (rawNegativeGlobalOptions is Map) {
      for (final entry in rawNegativeGlobalOptions.entries) {
        tab.negativeGlobalSearchOptions[entry.key.toString()] =
            entry.value == true;
      }
    }

    final useGlobal = json['useGlobalSearchOptions'];
    if (useGlobal is bool) {
      tab.useGlobalSearchOptions.value = useGlobal;
    }

    final useGlobalNegative = json['useGlobalNegativeSearchOptions'];
    if (useGlobalNegative is bool) {
      tab.useGlobalNegativeSearchOptions.value = useGlobalNegative;
    }

    final rawAlternatives = json['alternativeWords'];
    if (rawAlternatives is Map) {
      for (final entry in rawAlternatives.entries) {
        final key = int.tryParse(entry.key.toString());
        final value = entry.value;
        if (key != null && value is List) {
          tab.alternativeWords[key] = value
              .map((e) => e.toString())
              .toList(growable: true);
        }
      }
    }

    final rawSpacing = json['spacingValues'];
    if (rawSpacing is Map) {
      for (final entry in rawSpacing.entries) {
        tab.spacingValues[entry.key.toString()] = entry.value.toString();
      }
    }

    final rawNegativeAlternatives = json['negativeAlternativeWords'];
    if (rawNegativeAlternatives is Map) {
      for (final entry in rawNegativeAlternatives.entries) {
        final key = int.tryParse(entry.key.toString());
        final value = entry.value;
        if (key != null && value is List) {
          tab.negativeAlternativeWords[key] = value
              .map((e) => e.toString())
              .toList(growable: true);
        }
      }
    }

    final rawNegativeSpacing = json['negativeSpacingValues'];
    if (rawNegativeSpacing is Map) {
      for (final entry in rawNegativeSpacing.entries) {
        tab.negativeSpacingValues[entry.key.toString()] = entry.value
            .toString();
      }
    }

    tab.dropStalePerWordStateIfNeeded();

    return tab;
  }

  /// state פר-מילה משוחזר שנבנה על ספירת מילים ישנה (חוקי הפיצול של
  /// המנוע השתנו מאז השמירה, למשל `רמב"ם` שהפך משתי מילים לאחת) נופל
  /// בשקט או זולג למילה הלא-נכונה — במקרה כזה עדיף למחוק אותו כליל
  /// והמשתמש יגדיר מחדש.
  void dropStalePerWordStateIfNeeded() {
    final query = queryController.text;
    if (query.trim().isNotEmpty) {
      bool matches;
      try {
        matches = SearchQueryBuilder.restoredPerWordStateMatches(
          query,
          searchOptions: searchOptions,
          alternativeWords: alternativeWords,
          spacingValues: spacingValues,
        );
      } catch (_) {
        // המנוע עדיין לא אותחל — אין דרך לאמת; משאירים כמות שהוא.
        return;
      }
      if (!matches) {
        searchOptions.clear();
        alternativeWords.clear();
        spacingValues.clear();
      }
    }
    if (negativeQueryController.text.trim().isEmpty) return;
    bool negativeMatches;
    try {
      negativeMatches = SearchQueryBuilder.restoredPerWordStateMatches(
        negativeQueryController.text,
        searchOptions: negativeSearchOptions,
        alternativeWords: negativeAlternativeWords,
        spacingValues: negativeSpacingValues,
      );
    } catch (_) {
      return;
    }
    if (!negativeMatches) {
      negativeSearchOptions.clear();
      negativeAlternativeWords.clear();
      negativeSpacingValues.clear();
    }
  }

  @override
  Map<String, dynamic> toJson() {
    final config = searchBloc.state.configuration;
    return {
      'title': title,
      'searchText': queryController.text,
      'negativeSearchText': negativeQueryController.text,
      'autoRunInitialSearch': autoRunInitialSearch,
      'isPinned': isPinned,
      'type': 'SearchingTabWindow',
      'distance': config.distance,
      'proximityScope': config.proximityScope.index,
      'searchMode': config.searchMode.index,
      'numResults': config.numResults,
      'sortBy': config.sortBy.index,
      'resultGrouping': config.resultGrouping.index,
      'currentFacets': config.currentFacets,
      'searchScopeFacets': config.searchScopeFacets,
      'wordMatchMode': config.wordMatchMode.index,
      'wordMatchCount': config.wordMatchCount,
      'anyOrder': config.anyOrder,
      'pluginSearchSelections': config.pluginSearchSelections,
      'regexEnabled': config.regexEnabled,
      'caseSensitive': config.caseSensitive,
      'multiline': config.multiline,
      'dotAll': config.dotAll,
      'unicode': config.unicode,
      'searchOptions': searchOptions,
      'negativeSearchOptions': negativeSearchOptions,
      'globalSearchOptions': globalSearchOptions,
      'negativeGlobalSearchOptions': negativeGlobalSearchOptions,
      'useGlobalSearchOptions': useGlobalSearchOptions.value,
      'useGlobalNegativeSearchOptions': useGlobalNegativeSearchOptions.value,
      'alternativeWords': {
        for (final entry in alternativeWords.entries)
          entry.key.toString(): entry.value,
      },
      'negativeAlternativeWords': {
        for (final entry in negativeAlternativeWords.entries)
          entry.key.toString(): entry.value,
      },
      'spacingValues': spacingValues,
      'negativeSpacingValues': negativeSpacingValues,
    };
  }
}
