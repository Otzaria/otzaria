import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/utils/text/find_ref_text_matching.dart';

/// ספר לצורך העדפות האיתור: המפתח היציב שלו והכותרת שאיתה נרשם.
typedef FindRefPreferenceBook = ({String key, String title});

/// ניקוד של ספר והכותרת שאיתה נצבר; כותרת אחרת לאותו מזהה = ספר אחר.
typedef FindRefPreferenceEntry = ({double score, String title});

/// תמונת מצב קבועה של ההעדפות, כפי שהדירוג של שאילתה אחת רואה אותן.
@immutable
class FindRefPreferences {
  const FindRefPreferences({
    this.books = const {},
    this.bases = const {},
    this.queries = const {},
  });

  static const FindRefPreferences empty = FindRefPreferences();

  /// מקדם הדעיכה של כל הניקודים בכל פתיחה מהאיתור.
  static const double decay = 0.95;

  /// מתחת לסף זה הזיקה אינה משפיעה על הסדר (כ-3 פתיחות אחרונות).
  static const double affinityThreshold = 2.0;

  /// הניקוד שאליו מתכנסות פתיחות רצופות; ערך שמור גבוה ממנו נחתך אליו.
  static const double maxScore = 1 / (1 - decay);

  /// רשומה שדעכה מתחת לסף זה נמחקת.
  static const double negligibleScore = 0.05;

  /// מספר הרשומות המרבי בכל מפה; הנמוכות מושלכות.
  static const int maxEntries = 200;

  /// התוספת לספר בפתיחה משאילתה שכבר הובילה אליו (+1 לשאילתה חדשה).
  static const double repeatQueryIncrement = 0.25;

  /// כמה שאילתות אחרונות נזכרות לכל ספר (כגיבוב, לא כטקסט).
  static const int maxQueriesPerBook = 8;

  /// ניקוד לפי ספר שנפתח.
  final Map<String, FindRefPreferenceEntry> books;

  /// ניקוד לפי ספר בסיס — נצבר גם מפתיחת מפרשיו.
  final Map<String, FindRefPreferenceEntry> bases;

  /// גיבובי השאילתות האחרונות שהובילו לכל מפתח, החדשה בסוף. נשמרים בנפרד
  /// מהניקוד, ולכן אינם מפוענחים בדירוג של כל הקלדה.
  final Map<FindRefPreferenceBook, List<int>> queries;

  bool get isEmpty => books.isEmpty && bases.isEmpty;

  /// גיבוב יציב (FNV-1a, 32 סיביות) של שאילתה מנורמלת.
  static int queryHash(String normalizedQuery) {
    var hash = 0x811C9DC5;
    for (final byte in utf8.encode(normalizedQuery)) {
      hash = ((hash ^ byte) * 0x01000193) & 0xFFFFFFFF;
    }
    return hash;
  }

  /// המפתח היציב של ספר: מקור + מזהה במסד, ול-PDF מהדיסק הנתיב. `null` = אין זהות.
  static String? bookKey({
    required BookSource source,
    required int? bookId,
    bool isPdf = false,
    String filePath = '',
  }) {
    if (bookId != null && bookId > 0) {
      return '${source.wireKey}|$bookId${isPdf ? '|pdf' : ''}';
    }
    return filePath.isEmpty ? null : 'f|$filePath';
  }

  /// המפתח של ספר בסיס רשמי (טבלת `book_base_text`).
  static String officialBaseKey(int bookId) =>
      '${BookSource.official.wireKey}|$bookId';

  /// הניקוד הישיר של הספר, או 0 כשהכותרת השמורה אינה שלו.
  double directScore(String? key, String title) => _score(books, key, title);

  /// ניקוד הבסיס של המפתח, או 0 כשהכותרת השמורה אינה שלו.
  double baseScore(String? key, String title) => _score(bases, key, title);

  static double _score(
    Map<String, FindRefPreferenceEntry> map,
    String? key,
    String title,
  ) {
    if (key == null) return 0;
    final entry = map[key];
    return entry == null || entry.title != title ? 0 : entry.score;
  }

  /// הזיקה שמשפיעה על הסדר: הגבוה בין הניקודים, ו-0 מתחת ל-[affinityThreshold].
  double affinity({
    required String? key,
    required String title,
    Iterable<FindRefPreferenceBook> baseBooks = const [],
  }) {
    var best = math.max(directScore(key, title), baseScore(key, title));
    for (final base in baseBooks) {
      best = math.max(best, baseScore(base.key, base.title));
    }
    return best < affinityThreshold ? 0 : best;
  }

  /// ההעדפות אחרי פתיחת [book] מהאיתור: דעיכה לכולם, ואז +1 לספר ולבסיסיו —
  /// או [repeatQueryIncrement] כש-[queryHash] כבר הוביל אליהם.
  /// [companions] — ספרים שנפתחו באותה פעולה (שורת התוצאה של מפרש).
  FindRefPreferences recordOpen(
    FindRefPreferenceBook book, {
    Iterable<FindRefPreferenceBook> baseBooks = const [],
    Iterable<FindRefPreferenceBook> companions = const [],
    int? queryHash,
  }) {
    final opened = <String, String>{book.key: book.title};
    for (final companion in companions) {
      opened.putIfAbsent(companion.key, () => companion.title);
    }
    // גם הספרים עצמם: ספר בסיס שנלמד מקבל זיקה גם מפתיחת מפרשיו.
    final baseTargets = {...opened};
    for (final base in baseBooks) {
      baseTargets.putIfAbsent(base.key, () => base.title);
    }
    double increment(FindRefPreferenceBook book) =>
        queryHash != null && (queries[book]?.contains(queryHash) ?? false)
        ? repeatQueryIncrement
        : 1;
    final nextBooks = _bumped(books, opened, increment);
    final nextBases = _bumped(bases, baseTargets, increment);
    bool remains(FindRefPreferenceBook book) =>
        nextBooks[book.key]?.title == book.title ||
        nextBases[book.key]?.title == book.title;
    final nextQueries = <FindRefPreferenceBook, List<int>>{
      for (final MapEntry(:key, :value) in queries.entries)
        if (remains(key)) key: value,
    };
    if (queryHash != null) {
      for (final MapEntry(:key, value: title) in baseTargets.entries) {
        final target = (key: key, title: title);
        if (!remains(target)) continue;
        final recent = [
          for (final hash in nextQueries[target] ?? const <int>[])
            if (hash != queryHash) hash,
          queryHash,
        ];
        nextQueries[target] = recent.length <= maxQueriesPerBook
            ? recent
            : recent.sublist(recent.length - maxQueriesPerBook);
      }
    }
    return FindRefPreferences(
      books: nextBooks,
      bases: nextBases,
      queries: nextQueries,
    );
  }

  static Map<String, FindRefPreferenceEntry> _bumped(
    Map<String, FindRefPreferenceEntry> current,
    Map<String, String> targets,
    double Function(FindRefPreferenceBook book) increment,
  ) {
    final next = <String, FindRefPreferenceEntry>{};
    for (final MapEntry(:key, :value) in current.entries) {
      final score = value.score * decay;
      if (score < negligibleScore) continue;
      next[key] = (score: score, title: value.title);
    }
    for (final MapEntry(key: key, value: title) in targets.entries) {
      final previous = next[key];
      // כותרת שהתחלפה לאותו מזהה היא ספר אחר, והניקוד מתחיל מחדש.
      final carried = previous != null && previous.title == title
          ? previous.score
          : 0.0;
      next[key] = (
        score: math.min(
          carried + increment((key: key, title: title)),
          maxScore,
        ),
        title: title,
      );
    }
    if (next.length <= maxEntries) return next;
    final ordered = next.entries.toList()..sort(_byScoreThenKey);
    return {for (final e in ordered.take(maxEntries)) e.key: e.value};
  }

  static int _byScoreThenKey(
    MapEntry<String, FindRefPreferenceEntry> a,
    MapEntry<String, FindRefPreferenceEntry> b,
  ) {
    final byScore = b.value.score.compareTo(a.value.score);
    return byScore != 0 ? byScore : a.key.compareTo(b.key);
  }

  Map<String, Object?> toJson() => {
    'v': 1,
    'books': _encode(books),
    'bases': _encode(bases),
  };

  /// [queries] לשמירה בנפרד מהניקוד.
  List<Object?> queriesToJson() => [
    for (final MapEntry(key: book, value: hashes) in queries.entries)
      [book.key, book.title, hashes],
  ];

  /// ההעדפות עם [queries] מערך שמור; ערך פגום או חסר = בלי היסטוריה.
  FindRefPreferences withQueriesFromJson(Object? decoded) {
    if (decoded is! List) return this;
    final out = <FindRefPreferenceBook, List<int>>{};
    for (final entry in decoded) {
      if (entry case [
        final String key,
        final String title,
        final List values,
      ]) {
        if (books[key]?.title != title && bases[key]?.title != title) continue;
        final hashes = <int>{};
        for (final hash in values.reversed) {
          if (hash is! int || hash < 0 || hash > 0xFFFFFFFF) continue;
          hashes.add(hash);
          if (hashes.length == maxQueriesPerBook) break;
        }
        if (hashes.isNotEmpty) {
          out[(key: key, title: title)] = hashes.toList().reversed.toList();
        }
      }
    }
    return FindRefPreferences(books: books, bases: bases, queries: out);
  }

  static Map<String, Object?> _encode(
    Map<String, FindRefPreferenceEntry> map,
  ) => {
    for (final MapEntry(:key, :value) in map.entries)
      key: [value.score, value.title],
  };

  /// מפענח ערך שמור; כל חלק פגום מדולג, כך שערך שבור אינו מפיל את האיתור.
  static FindRefPreferences fromJson(Object? decoded) {
    if (decoded is! Map) return empty;
    return FindRefPreferences(
      books: _decode(decoded['books']),
      bases: _decode(decoded['bases']),
    );
  }

  static Map<String, FindRefPreferenceEntry> _decode(Object? raw) {
    if (raw is! Map) return const {};
    final out = <String, FindRefPreferenceEntry>{};
    for (final MapEntry(:key, :value) in raw.entries) {
      if (key is! String || key.isEmpty) continue;
      if (value is! List || value.length != 2) continue;
      final score = value[0];
      final title = value[1];
      if (score is! num || title is! String) continue;
      final asDouble = score.toDouble();
      if (!asDouble.isFinite || asDouble < negligibleScore) continue;
      out[key] = (score: math.min(asDouble, maxScore), title: title);
    }
    if (out.length <= maxEntries) return Map.unmodifiable(out);
    final ordered = out.entries.toList()..sort(_byScoreThenKey);
    return Map.unmodifiable({
      for (final e in ordered.take(maxEntries)) e.key: e.value,
    });
  }
}

/// זיקה חלשה לפי שם: ספר שלא נלמד ששמו מכיל את רוב המילים המובחנות של ספר
/// שנלמד ("שער הציון על משנה ברורה" ← "משנה ברורה"). נבנית פעם אחת לכל תמונת מצב.
class FindRefTitleProximity {
  FindRefTitleProximity._(FindRefPreferences preferences) {
    final learned = [
      for (final entry in preferences.books.values)
        if (entry.score * factor >= FindRefPreferences.affinityThreshold) entry,
    ]..sort((a, b) => b.score.compareTo(a.score));
    for (final entry in learned.take(maxLearned)) {
      final (:tokens, :head) = _learnedTitle(entry.title);
      // שם של מילה אחת ("ברכות") תואם כל מפרש עליו — זה תפקיד ספרי הבסיס.
      if (tokens.length < 2) continue;
      final index = _tokens.length;
      _tokens.add(tokens);
      _scores.add(entry.score);
      for (final token in head) {
        (_byHeadToken[token] ??= []).add(index);
      }
    }
  }

  /// ניתוח כותרת נלמדת, שמור בין תמונות מצב: כל פתיחה בונה את האינדקס מחדש.
  static final Map<String, ({Set<String> tokens, Set<String> head})>
  _learnedTitles = {};

  static ({Set<String> tokens, Set<String> head}) _learnedTitle(String raw) {
    final cached = _learnedTitles[raw];
    if (cached != null) return cached;
    if (_learnedTitles.length >= maxCachedTitles) _learnedTitles.clear();
    final title = normalizeForFindRefMatch(raw);
    final tokens = distinctiveTokens(title);
    // שם החיבור עצמו, שלפני "על"; הבסיס שאחריו לבדו אינו קרבה.
    final at = title.indexOf(' על ');
    final head = at < 0 ? tokens : distinctiveTokens(title.substring(0, at));
    return _learnedTitles[raw] = (tokens: tokens, head: head);
  }

  factory FindRefTitleProximity.of(FindRefPreferences preferences) =>
      _cache[preferences] ??= FindRefTitleProximity._(preferences);

  static final Expando<FindRefTitleProximity> _cache = Expando();

  /// משקל הזיקה לפי שם ביחס לניקוד הספר שנלמד; גם אחריו חל סף הזיקה.
  static const double factor = 0.5;

  /// תקרה לחישוב בכל שורה. הדעיכה מגבילה את סכום הניקודים, ולכן בפועל רק
  /// כעשרה ספרים עוברים את הסף; התקרה חלה רק על ערך שמור חריג.
  static const int maxLearned = 32;

  /// החלק המזערי ממילות הספר שנלמד שצריך להופיע בשם.
  static const double minOverlap = 0.75;

  /// מילים שאינן מבחינות בין ספרים.
  static const Set<String> genericWords = {
    'על',
    'עם',
    'של',
    'ספר',
    'פירוש',
    'פרוש',
    'ביאור',
    'באור',
    'חידושי',
    'חדושי',
    'הגהות',
    'שות',
    'מסכת',
    'הלכות',
    'חלק',
    'סדר',
    'קונטרס',
    'ליקוטי',
    'לקוטי',
    'רבינו',
    'רבנו',
    'רבי',
  };

  final List<Set<String>> _tokens = [];
  final List<double> _scores = [];

  /// לכל מילה משם החיבור: הספרים הנלמדים שבשמם היא מופיעה. ספר שאין לו מילה
  /// כזו בשורה אינו נבדק כלל, גם כשמילים נפוצות ("שולחן ערוך") משותפות לרבים.
  final Map<String, List<int>> _byHeadToken = {};

  bool get isEmpty => _tokens.isEmpty;

  /// המילים המובחנות של כותרת מנורמלת: בלי מילים כלליות, אותיות בודדות ומספרים.
  static Set<String> distinctiveTokens(String normalizedTitle) => {
    for (final token in normalizedTitle.split(' '))
      if (token.length > 1 &&
          !genericWords.contains(token) &&
          int.tryParse(token) == null)
        token,
  };

  /// התוצאה לכל כותרת, כדי שהקלדה אינה מחשבת שוב את אותן שורות.
  final Map<String, double> _byTitle = {};
  static const int maxCachedTitles = 2048;

  /// הזיקה לפי שם של [normalizedTitle], תמיד מתחת ל-1 — ולכן מתחת לכל זיקה
  /// ישירה או של בסיס (שאינה פחותה מהסף). 0 = אין דמיון מספיק.
  double affinity(String normalizedTitle) {
    if (_tokens.isEmpty) return 0;
    final cached = _byTitle[normalizedTitle];
    if (cached != null) return cached;
    if (_byTitle.length >= maxCachedTitles) {
      _byTitle.remove(_byTitle.keys.first);
    }
    return _byTitle[normalizedTitle] = _compute(normalizedTitle);
  }

  /// מילות כותרות השורות, שמורות בין תמונות מצב כדי שהשאילתה הראשונה אחרי
  /// פתיחה אינה מפרקת שוב את אותן כותרות.
  static final Map<String, Set<String>> _rowTokens = {};

  double _compute(String normalizedTitle) {
    var tokens = _rowTokens[normalizedTitle];
    if (tokens == null) {
      if (_rowTokens.length >= maxCachedTitles) _rowTokens.clear();
      tokens = _rowTokens[normalizedTitle] = distinctiveTokens(normalizedTitle);
    }
    final checked = <int>{};
    var best = 0.0;
    for (final token in tokens) {
      for (final i in _byHeadToken[token] ?? const <int>[]) {
        if (!checked.add(i) || _scores[i] <= best) continue;
        final learned = _tokens[i];
        final count = learned.where(tokens.contains).length;
        // שם זהה במקור אחר הוא ספר אחר, כמו בניקוד הישיר.
        if (count >= learned.length * minOverlap &&
            !(count == learned.length && count == tokens.length)) {
          best = _scores[i];
        }
      }
    }
    final raw = best * factor;
    if (raw < FindRefPreferences.affinityThreshold) return 0;
    return raw / (factor * FindRefPreferences.maxScore + 1);
  }
}

/// העדפות האיתור האישיות: אילו ספרים נפתחו מהאיתור לאחרונה. נשמרות בהגדרות
/// כ-JSON; הדעיכה לפי פתיחות ולא לפי שעון, ולכן דטרמיניסטית.
class FindRefPreferenceStore {
  FindRefPreferenceStore._();

  static const String scoresKey = 'key-find-ref-preference-scores';
  static const String enabledKey = 'key-find-ref-preference-enabled';

  /// גיבובי השאילתות לכל ספר; נקרא רק ברישום פתיחה, לא בכל הקלדה.
  static const String queriesKey = 'key-find-ref-preference-queries';

  static int _revision = 0;

  /// משתנה בעקבות רישום פתיחה, מחיקה או שינוי המתג.
  static int get revision => _revision;

  /// שינוי יזום שמבטל רישום פתיחה שעדיין ממתין לספרי הבסיס.
  static int _configurationRevision = 0;
  static int get configurationRevision => _configurationRevision;

  /// האם האיתור מותאם אישית. כבוי = לא מדרגים וגם לא רושמים.
  static bool get isEnabled =>
      Settings.getValue<bool>(enabledKey, defaultValue: true) ?? true;

  static Future<void> setEnabled(bool value) async {
    _configurationRevision++;
    _revision++;
    await Settings.setValue<bool>(enabledKey, value);
  }

  /// מוחק את כל ההעדפות שנצברו.
  static void clear() {
    _configurationRevision++;
    _revision++;
    Settings.setValue<String>(scoresKey, '');
    Settings.setValue<String>(queriesKey, '');
  }

  /// האם נשמר משהו שאפשר לאפס, בלי לפענח את ה-JSON.
  static bool get hasData =>
      (Settings.getValue<String>(scoresKey, defaultValue: '') ?? '').isNotEmpty;

  static String? _loadedRaw;
  static FindRefPreferences _loaded = FindRefPreferences.empty;

  /// כל מה שנשמר, גם כשהמתג כבוי. אותו ערך שמור מחזיר את אותו מופע, כך
  /// שהקלדה אינה מפענחת שוב ומטמון הזיקה לפי שם נשמר בין שאילתות.
  static FindRefPreferences load() {
    final raw = Settings.getValue<String>(scoresKey, defaultValue: '') ?? '';
    if (raw == _loadedRaw) return _loaded;
    FindRefPreferences decoded;
    try {
      decoded = raw.isEmpty
          ? FindRefPreferences.empty
          : FindRefPreferences.fromJson(jsonDecode(raw));
    } catch (_) {
      // ערך פגום בהגדרות לא ימנע את האיתור.
      decoded = FindRefPreferences.empty;
    }
    _loadedRaw = raw;
    return _loaded = decoded;
  }

  static FindRefPreferences _loadWithQueries() {
    final preferences = load();
    final raw = Settings.getValue<String>(queriesKey, defaultValue: '') ?? '';
    if (raw.isEmpty || preferences.isEmpty) return preferences;
    try {
      return preferences.withQueriesFromJson(jsonDecode(raw));
    } catch (_) {
      return preferences;
    }
  }

  /// ההעדפות לדירוג שאילתה, או `null` כשהמתג כבוי או שלא נצבר דבר.
  static FindRefPreferences? snapshot() {
    if (!isEnabled) return null;
    final preferences = load();
    return preferences.isEmpty ? null : preferences;
  }

  /// רושם פתיחה של [book] מדיאלוג האיתור. כשהמתג כבוי אינו רושם.
  static Future<void> recordOpen(
    FindRefPreferenceBook book, {
    Iterable<FindRefPreferenceBook> baseBooks = const [],
    Iterable<FindRefPreferenceBook> companions = const [],
    int? queryHash,
  }) async {
    if (!isEnabled) return;
    final next = _loadWithQueries().recordOpen(
      book,
      baseBooks: baseBooks,
      companions: companions,
      queryHash: queryHash,
    );
    _revision++;
    final queries = next.queries.isEmpty
        ? ''
        : jsonEncode(next.queriesToJson());
    // שתי הכתיבות מתחילות יחד, כך שרישום שאינו ממתין נקרא מיד במלואו.
    await Future.wait([
      if (queries != (Settings.getValue<String>(queriesKey) ?? ''))
        Settings.setValue<String>(queriesKey, queries),
      Settings.setValue<String>(scoresKey, jsonEncode(next.toJson())),
    ]);
  }
}
