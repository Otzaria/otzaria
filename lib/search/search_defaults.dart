import 'dart:convert';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart'
    show ResultsOrder, SearchScope, WordMatchMode;

enum SearchDefaultsScope { library, inBook }

/// ברירות מחדל לחיפוש, נפרדות לכל מצב: אפשרויות החיפוש המתקדם (7 תיבות
/// הסימון + ניקוד/טעמים), אפשרויות החיפוש הרגיל (5 תיבות סימון בלבד)
/// והמרווח בין מילים שלו, מצב החיפוש שבו נפתח הדיאלוג, ותצוגת התוצאות
/// (מיון ואיחוד).
///
/// חיפוש חדש נפתח לפי ברירת המחדל השמורה. למה שנקבע בדיאלוג יש גם שכבת
/// סשן — `remember*Session*` נשמר עד סגירת התוכנה בלבד — ולעומת זאת
/// תצוגת התוצאות, שנקבעת בסרגל התוצאות, נשמרת ישר לברירת המחדל.
class SearchDefaults {
  static const _settingsKey = 'key-search-default-options';
  static const _exactSettingsKey = 'key-search-default-options-exact';
  static const _distanceKey = 'key-search-default-distance';
  static const _modeKey = 'key-search-default-mode';
  static const _semanticModeKey = 'key-search-default-semantic-mode';

  static final _sessions = {
    for (final scope in SearchDefaultsScope.values)
      scope: _SearchDefaultsSession(),
  };

  static _SearchDefaultsSession _session(SearchDefaultsScope scope) =>
      _sessions[scope]!;

  static const _inBookLegacyKey = 'key-in-book-search-defaults-legacy';
  static const _queryKeys = [
    _settingsKey,
    _exactSettingsKey,
    _distanceKey,
    '$_distanceKey-exact',
    '$_distanceKey-advanced',
    '$_distanceKey-fuzzy',
    _modeKey,
    _semanticModeKey,
    _anyOrderKey,
    _proximityScopeKey,
    _wordMatchModeKey,
    _wordMatchCountKey,
    _semanticIncludeLexicalKey,
    _semanticGroupIdenticalKey,
  ];

  /// גם ספק הגיבוי החלופי אוסף את פרופיל החיפוש בתוך ספר.
  static List<String> get inBookSettingsKeys => [
    _inBookLegacyKey,
    for (final key in _queryKeys) _inBookKey(key),
  ];

  static String _inBookKey(String key) => 'key-in-book-${key.substring(4)}';

  /// צילום חד־פעמי לפני השינוי הראשון, כדי שהפרופיל החדש יתחיל מהערכים
  /// הקיימים אבל לא יעקוב אחר שינויים עתידיים בברירות המחדל של הספרייה.
  static Map<String, dynamic> _inBookLegacyDefaults() {
    final raw = Settings.getValue<String>(_inBookLegacyKey);
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) return decoded;
      } on FormatException {
        // הגדרה פגומה אינה מחזירה את התלות בפרופיל הספרייה.
      }
      return {};
    }
    final values = <String, dynamic>{
      for (final key in _queryKeys)
        if (Settings.containsKey(key)) key: Settings.getValue<Object>(key),
    };
    Settings.setValue<String>(_inBookLegacyKey, jsonEncode(values));
    return values;
  }

  static T? _read<T>(String key, SearchDefaultsScope scope) {
    if (!Settings.isInitialized) return null;
    if (scope == SearchDefaultsScope.library) return Settings.getValue<T>(key);
    final legacy = _inBookLegacyDefaults();
    final scopedKey = _inBookKey(key);
    if (Settings.containsKey(scopedKey)) return Settings.getValue<T>(scopedKey);
    final value = legacy[key];
    return value is T ? value : null;
  }

  static void _write<T>(String key, T value, SearchDefaultsScope scope) {
    if (!Settings.isInitialized) return;
    if (_queryKeys.contains(key)) _inBookLegacyDefaults();
    Settings.setValue<T>(
      scope == SearchDefaultsScope.inBook ? _inBookKey(key) : key,
      value,
    );
  }

  SearchDefaults._();

  /// המפתחות שמותר לשמור כברירת מחדל למצב המתקדם: 7 האפשרויות +
  /// האפשרויות הבלעדיות למתקדם (ארמית, גרשיים, תרגום, ר"ת) +
  /// "ניקוד"/"טעמים".
  static const List<String> _allowedOptionKeys = [
    ...SearchQueryBuilder.availableWordOptionKeys,
    ...SearchQueryBuilder.advancedOnlyWordOptionKeys,
    ...SearchQueryBuilder.vocalizedWordOptionKeys,
  ];

  static Map<String, bool> _loadOptions(
    String key,
    List<String> allowedKeys,
    SearchDefaultsScope scope,
  ) {
    final raw = _read<String>(key, scope);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final entry in decoded.entries)
          if (allowedKeys.contains(entry.key.toString()))
            entry.key.toString(): entry.value == true,
      };
    } catch (_) {
      return {};
    }
  }

  // ── חיפוש מתקדם ────────────────────────────────────────────────────

  /// ברירת המחדל השמורה (בין הפעלות) למצב המתקדם. מפתחות לא-מוכרים מסוננים.
  static Map<String, bool> loadDefaults({
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    return _loadOptions(_settingsKey, _allowedOptionKeys, scope);
  }

  /// שומר את [options] כברירת המחדל לחיפושים מתקדמים חדשים.
  static void saveDefaults(
    Map<String, bool> options, {
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    _write<String>(_settingsKey, jsonEncode(options), scope);
    _session(scope).options = Map<String, bool>.from(options);
  }

  /// האפשרויות שאיתן ייפתח חיפוש מתקדם חדש: מצב הסשן אם קיים, אחרת
  /// ברירת המחדל.
  static Map<String, bool> initialOptionsForNewSearch({
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    return Map<String, bool>.from(
      _session(scope).options ?? loadDefaults(scope: scope),
    );
  }

  /// משמר את מצב האפשרויות של המצב המתקדם להמשך הסשן.
  static void rememberSessionOptions(
    Map<String, bool> options, {
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    _session(scope).options = Map<String, bool>.from(options);
  }

  // ── חיפוש רגיל (מדויק) ─────────────────────────────────────────────

  /// ברירת המחדל השמורה (בין הפעלות) למצב הרגיל — רק חמש אפשרויות המילה
  /// שלו (ניקוד/טעמים וקידומות/סיומות כלליות אינם נתמכים בחיפוש הרגיל),
  /// באחסון נפרד לחלוטין מזה של המצב המתקדם.
  static Map<String, bool> loadExactDefaults({
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    return _loadOptions(
      _exactSettingsKey,
      SearchQueryBuilder.exactWordOptionKeys,
      scope,
    );
  }

  /// שומר את [options] כברירת המחדל לחיפושים רגילים חדשים.
  static void saveExactDefaults(
    Map<String, bool> options, {
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    _write<String>(_exactSettingsKey, jsonEncode(options), scope);
    _session(scope).exactOptions = Map<String, bool>.from(options);
  }

  /// האפשרויות שאיתן ייפתח חיפוש רגיל חדש: מצב הסשן אם קיים, אחרת
  /// ברירת המחדל.
  static Map<String, bool> initialExactOptionsForNewSearch({
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    return Map<String, bool>.from(
      _session(scope).exactOptions ?? loadExactDefaults(scope: scope),
    );
  }

  /// משמר את מצב האפשרויות של המצב הרגיל להמשך הסשן.
  static void rememberSessionExactOptions(
    Map<String, bool> options, {
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    _session(scope).exactOptions = Map<String, bool>.from(options);
  }

  /// האפשרויות שאיתן נפתח חיפוש חדש במצב [mode] (במקורב אין אפשרויות מילה).
  static Map<String, bool> initialOptionsForMode(
    SearchMode mode, {
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) => switch (mode) {
    SearchMode.advanced => initialOptionsForNewSearch(scope: scope),
    SearchMode.exact => initialExactOptionsForNewSearch(scope: scope),
    SearchMode.fuzzy => const {},
  };

  // ── מצב החיפוש ──────────────────────────────────────────────────────

  /// מצב החיפוש שבו נפתח חיפוש חדש: מצב הסשן אם קיים (מעבר ידני למצב
  /// אחר נשמר עד הפעלה מחדש), אחרת ברירת המחדל השמורה.
  static SearchMode initialModeForNewSearch({
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    return _session(scope).mode ?? loadModeDefault(scope: scope);
  }

  /// מצב החיפוש השמור (בין הפעלות) לפתיחת חיפוש חדש.
  static SearchMode loadModeDefault({
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) => _loadEnum(_modeKey, SearchMode.values, SearchMode.exact, scope: scope);

  /// שומר את [mode] כמצב שבו ייפתח כל חיפוש חדש.
  static void saveModeDefault(
    SearchMode mode, {
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    _saveEnum(_modeKey, mode.name, scope: scope);
    _session(scope).mode = mode;
    if (Settings.isInitialized) {
      _write<bool>(_semanticModeKey, false, scope);
    }
    _session(scope).semantic = false;
  }

  /// משמר את מצב החיפוש להמשך הסשן (עד הפעלה מחדש של התוכנה).
  static void rememberSessionMode(
    SearchMode mode, {
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    _session(scope).mode = mode;
  }

  // החיפוש החכם אינו SearchMode: הוא נבחר מעל המצב הלקסיקלי, שנשאר כגיבוי
  // כשהמצב החכם אינו זמין.

  /// האם חיפוש חדש נפתח במצב החכם: מצב הסשן אם קיים, אחרת ברירת המחדל.
  static bool initialSemanticForNewSearch({
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) => _session(scope).semantic ?? loadSemanticDefault(scope: scope);

  /// האם המצב החכם נשמר (בין הפעלות) כמצב פתיחת חיפוש חדש.
  static bool loadSemanticDefault({
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    if (!Settings.isInitialized) return false;
    return _read<bool>(_semanticModeKey, scope) ?? false;
  }

  /// שומר את המצב החכם כמצב פתיחת חיפוש חדש; [saveModeDefault] מבטל אותו.
  static void saveSemanticDefault({
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    if (Settings.isInitialized) _write<bool>(_semanticModeKey, true, scope);
    _session(scope).semantic = true;
  }

  /// משמר את בחירת המצב החכם להמשך הסשן.
  static void rememberSessionSemantic(
    bool semantic, {
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    _session(scope).semantic = semantic;
  }

  // ── אפשרויות החיפוש החכם ───────────────────────────────────────────

  static const _semanticIncludeLexicalKey =
      'key-search-semantic-include-lexical';
  static const _semanticGroupIdenticalKey =
      'key-search-semantic-group-identical';

  /// האם "התאמה מילולית" פעילה בחיפוש חכם חדש — בחירת המשתמש האחרונה.
  static bool initialSemanticIncludeLexicalForNewSearch({
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    if (!Settings.isInitialized) return true;
    return _read<bool>(_semanticIncludeLexicalKey, scope) ?? true;
  }

  /// שומר את "התאמה מילולית" כברירת מחדל לחיפושים חכמים הבאים.
  static void saveSemanticIncludeLexicalDefault(
    bool includeLexical, {
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    if (!Settings.isInitialized) return;
    _write<bool>(_semanticIncludeLexicalKey, includeLexical, scope);
  }

  /// האם "איחוד טקסטים זהים" פעיל בחיפוש חכם חדש — בחירת המשתמש האחרונה.
  static bool initialSemanticGroupIdenticalForNewSearch({
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    if (!Settings.isInitialized) return true;
    return _read<bool>(_semanticGroupIdenticalKey, scope) ?? true;
  }

  /// שומר את "איחוד טקסטים זהים" כברירת מחדל לחיפושים חכמים הבאים.
  static void saveSemanticGroupIdenticalDefault(
    bool groupIdentical, {
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    if (!Settings.isInitialized) return;
    _write<bool>(_semanticGroupIdenticalKey, groupIdentical, scope);
  }

  // ── מרווח בין מילים (חיפוש רגיל/מתקדם) ─────────────────────────────
  // לכל מצב ברירת מחדל וסשן משלו, כמו אפשרויות המילה (issue #5758).

  static String _distanceKeyFor(SearchMode mode) =>
      '$_distanceKey-${mode.name}';

  /// ברירת המחדל השמורה (בין הפעלות) למרווח בין מילים במצב [mode]. עד
  /// שנשמר ערך למצב, חל הערך המשותף הישן — כך מי ששמר מרווח לפני
  /// ההפרדה ממשיך לקבל אותו בשני המצבים.
  static int loadDistanceDefault(
    SearchMode mode, {
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    final value =
        _read<int>(_distanceKeyFor(mode), scope) ??
        _read<int>(_distanceKey, scope) ??
        0;
    return value < 0 ? 0 : value;
  }

  /// שומר את [distance] כברירת המחדל למרווח בחיפושים חדשים במצב [mode].
  static void saveDistanceDefault(
    int distance, {
    required SearchMode mode,
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    _write<int>(_distanceKeyFor(mode), distance, scope);
    _session(scope).distance[mode] = distance;
  }

  /// המרווח שאיתו ייפתח חיפוש חדש במצב [mode]: מצב הסשן שלו אם קיים, אחרת
  /// ברירת המחדל שלו. (חיפוש מקורב אינו משתמש בזה — המרחק שם הוא מרחק
  /// עריכה, לא מרווח.)
  static int initialDistanceForNewSearch(
    SearchMode mode, {
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    return _session(scope).distance[mode] ??
        loadDistanceDefault(mode, scope: scope);
  }

  /// משמר את המרווח של [mode] להמשך הסשן.
  static void rememberSessionDistance(
    int distance,
    SearchMode mode, {
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    _session(scope).distance[mode] = distance;
  }

  // ── סדר המילים (חיפוש רגיל/מתקדם) ──────────────────────────────────

  static const _anyOrderKey = 'key-search-default-any-order';

  /// ברירת המחדל השמורה ל"בכל סדר". בלי שמירה: בחיפוש בספרייה — בכל סדר
  /// (issue #7284); בחיפוש בספר — לפי הסדר, כדי שהקלדה תישאר חיפוש מקומי.
  static bool loadAnyOrderDefault({
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    if (!Settings.isInitialized) return false;
    return _read<bool>(_anyOrderKey, scope) ??
        scope == SearchDefaultsScope.library;
  }

  /// שומר את [anyOrder] כברירת המחדל לחיפושים חדשים.
  static void saveAnyOrderDefault(
    bool anyOrder, {
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    if (Settings.isInitialized) _write<bool>(_anyOrderKey, anyOrder, scope);
    _session(scope).anyOrder = anyOrder;
  }

  /// "בכל סדר" שאיתו ייפתח חיפוש חדש: מצב הסשן אם קיים, אחרת ברירת המחדל.
  static bool initialAnyOrderForNewSearch({
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) => _session(scope).anyOrder ?? loadAnyOrderDefault(scope: scope);

  /// משמר את בחירת סדר המילים להמשך הסשן.
  static void rememberSessionAnyOrder(
    bool anyOrder, {
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    _session(scope).anyOrder = anyOrder;
  }

  // ── טווח הקרבה ומצב התאמת המילים (חיפוש מתקדם) ─────────────────────

  static const _proximityScopeKey = 'key-search-default-proximity-scope';
  static const _wordMatchModeKey = 'key-search-default-word-match-mode';
  static const _wordMatchCountKey = 'key-search-default-word-match-count';

  /// טווח הקרבה ומצב התאמת המילים השמורים; בלי שמירה — מרווח וכל המילים.
  static SearchMatchPolicy loadMatchPolicyDefault({
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    if (!Settings.isInitialized) return SearchMatchPolicy.standard;
    final count = _read<int>(_wordMatchCountKey, scope) ?? 2;
    return SearchMatchPolicy(
      proximityScope: _loadEnum(
        _proximityScopeKey,
        SearchScope.values,
        SearchScope.wordDistance,
        scope: scope,
      ),
      wordMatchMode: _loadEnum(
        _wordMatchModeKey,
        WordMatchMode.values,
        WordMatchMode.all,
        scope: scope,
      ),
      wordMatchCount: count < 1 ? 2 : count,
    );
  }

  /// שומר את טווח הקרבה ומצב ההתאמה של [policy] כברירת המחדל.
  static void saveMatchPolicyDefault(
    SearchMatchPolicy policy, {
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    _saveEnum(_proximityScopeKey, policy.proximityScope.name, scope: scope);
    _saveEnum(_wordMatchModeKey, policy.wordMatchMode.name, scope: scope);
    if (Settings.isInitialized) {
      _write<int>(_wordMatchCountKey, policy.wordMatchCount, scope);
    }
    _session(scope).matchPolicy = policy;
  }

  /// טווח הקרבה ומצב ההתאמה שאיתם ייפתח חיפוש חדש: הסשן, אחרת ברירת המחדל.
  static SearchMatchPolicy initialMatchPolicyForNewSearch({
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) => _session(scope).matchPolicy ?? loadMatchPolicyDefault(scope: scope);

  /// משמר את טווח הקרבה ומצב ההתאמה להמשך הסשן.
  static void rememberSessionMatchPolicy(
    SearchMatchPolicy policy, {
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    _session(scope).matchPolicy = policy;
  }

  // ── תצוגת התוצאות: מיון ואיחוד ──────────────────────────────────────
  // שתי ההעדפות נשמרות בשם הערך ולא באינדקסו, כדי שהוספת ערך באמצע ה-enum
  // לא תהפוך העדפה שמורה לערך אחר. (ה-JSON של הטאב אינדקסי מאז ומתמיד.)

  static const _sortOrderKey = 'key-search-results-sort-order';
  static const _groupingKey = 'key-search-results-grouping';

  /// המיון שאיתו נפתח חיפוש חדש — בחירת המשתמש האחרונה במסך התוצאות.
  static ResultsOrder initialSortOrderForNewSearch() => _loadEnum(
    _sortOrderKey,
    ResultsOrder.values,
    const SearchConfiguration().sortBy,
  );

  /// שומר את המיון שהמשתמש בחר כברירת מחדל לחיפושים הבאים.
  static void saveSortOrderDefault(ResultsOrder order) =>
      _saveEnum(_sortOrderKey, order.name);

  /// מצב איחוד התוצאות שאיתו נפתח חיפוש חדש — בחירת המשתמש האחרונה.
  static ResultGroupingMode initialResultGroupingForNewSearch() => _loadEnum(
    _groupingKey,
    ResultGroupingMode.values,
    const SearchConfiguration().resultGrouping,
  );

  /// שומר את מצב איחוד התוצאות שהמשתמש בחר כברירת מחדל לחיפושים הבאים.
  static void saveResultGroupingDefault(ResultGroupingMode grouping) =>
      _saveEnum(_groupingKey, grouping.name);

  static const _treeOpenKey = 'key-search-results-tree-open';

  /// האם עץ סינון התוצאות ייפתח פתוח בחיפוש חדש — בחירת המשתמש האחרונה.
  static bool initialResultsTreeOpenForNewSearch() {
    if (!Settings.isInitialized) return true;
    return Settings.getValue<bool>(_treeOpenKey) ?? true;
  }

  /// שומר את הסתרת/הצגת עץ התוצאות כברירת מחדל לחיפושים הבאים.
  static void saveResultsTreeOpenDefault(bool isOpen) {
    if (!Settings.isInitialized) return;
    Settings.setValue<bool>(_treeOpenKey, isOpen);
  }

  /// [base] בתוספת ברירות המחדל השמורות לתצוגת התוצאות — מיון ואיחוד —
  /// הדורסות את מה שיש ב-[base]. מסלולי השחזור (JSON, שכפול, היסטוריה)
  /// אינם עוברים כאן, כדי שטאב משוחזר יישאר עם הערכים שנשמרו איתו.
  static SearchConfiguration withResultPreferences([
    SearchConfiguration base = const SearchConfiguration(),
  ]) {
    return base.copyWith(
      sortBy: initialSortOrderForNewSearch(),
      resultGrouping: initialResultGroupingForNewSearch(),
    );
  }

  static T _loadEnum<T extends Enum>(
    String key,
    List<T> values,
    T fallback, {
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    // Settings לא אותחל (בדיקות ווידג'ט / אתחול מוקדם) — אין העדפות לקרוא.
    if (!Settings.isInitialized) return fallback;
    final raw = _read<String>(key, scope);
    if (raw == null || raw.isEmpty) return fallback;
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return fallback;
  }

  static void _saveEnum(
    String key,
    String name, {
    SearchDefaultsScope scope = SearchDefaultsScope.library,
  }) {
    if (!Settings.isInitialized) return;
    _write<String>(key, name, scope);
  }
}

class _SearchDefaultsSession {
  Map<String, bool>? options;
  Map<String, bool>? exactOptions;
  SearchMode? mode;
  final Map<SearchMode, int> distance = {};
  bool? semantic;
  bool? anyOrder;
  SearchMatchPolicy? matchPolicy;
}
