part of 'reference_books_cache.dart';

class ReferenceBookHit {
  final int bookId;
  final String title;

  /// הכותרת לאחר [normalizeForFindRefMatch], מחושבת מראש במטמון
  /// כדי לחסוך נורמליזציה חוזרת בצרכן.
  final String normalizedTitle;
  final String filePath;
  final String fileType;
  final int matchRank;
  final String? matchedTerm;

  /// הכינוי המלא נגזר מכותרת הספר, וכל מילותיו שייכות לשם.
  final bool matchesDerivedAlias;
  final double orderIndex;

  /// עבור [matchRank] == 4 (השאילתה היא תחילית-טוקנים של [matchedTerm]): האם
  /// שאר מילות ראש-התיבות כולן מילים מכותרת הספר. אם כן — השאילתה מזהה את
  /// הספר במלואו ("רמב"ם תפילה" ⊂ "רמב"ם תפילה וברכת כהנים"); אם לא — ההמשך
  /// הוא כותרת פנימית ("טור חושן" ⊂ "טור חושן משפט", ו"משפט" אינה בכותרת "טור").
  /// כך גם כשרק המילה האחרונה של הכינוי נקטעה — ראו [acronymLastWordTruncated].
  final bool acronymTailIsTitleWords;

  /// [acronymTailIsTitleWords] נובע מהשלמת מילה אחרונה קטועה ("רשב"א עירו").
  final bool acronymLastWordTruncated;

  /// השאילתה היא גם כינוי מדויק של ספר שהותאם לפי כותרתו ("זהר" ל"ספר הזהר").
  final bool isExactAlias;

  /// תחילת כותרת המסתיימת בגבול מילה, בלי לשנות את משמעות [matchRank].
  final bool isWholeTitlePrefix;

  /// מקום מילות השאילתה בכותרת כשהותאמו בכתיב מלא/חסר, גם לצד כינוי מילולי.
  final int? spellingVariantTitleIndex;

  /// מילות כותרת שלמות קודמות לכינוי, וכינוי מדויק קודם למילה חלקית.
  /// [matchRank] נשמר לצורך פירוש טוקני המיקום.
  double get rankOrder => matchRank == 1 && isWholeTitlePrefix
      ? 0.25
      : matchRank != 0 && matchesExactAlias
      ? 0.5
      : spellingVariantTitleIndex != null && matchRank == 2
      ? 5.5
      : matchRank.toDouble();

  /// כינוי מדויק, גם כשהספר הותאם תחילה לפי כותרתו.
  bool get matchesExactAlias => matchRank == 3 || isExactAlias;

  /// השאילתה היא שמו המדויק של הספר — כותרת מלאה או כינוי.
  bool get namesBookExactly => matchRank == 0 || matchesExactAlias;

  ReferenceBookHit({
    required this.bookId,
    required this.title,
    required this.normalizedTitle,
    required this.filePath,
    required this.fileType,
    required this.matchRank,
    required this.orderIndex,
    this.matchedTerm,
    this.matchesDerivedAlias = false,
    this.acronymTailIsTitleWords = false,
    this.acronymLastWordTruncated = false,
    this.isExactAlias = false,
    this.isWholeTitlePrefix = false,
    this.spellingVariantTitleIndex,
    List<String>? titleTokens,
  }) : _givenTitleTokens = titleTokens;

  final List<String>? _givenTitleTokens;

  /// טוקני [normalizedTitle]; בדרך כלל מחושבים מראש במטמון.
  late final List<String> titleTokens =
      _givenTitleTokens ?? _splitTitleTokens(normalizedTitle);

  /// [titleMatchTokensOf] של [titleTokens] — מילות הכותרת גם בלי אות-חיבור.
  late final Set<String> titleMatchTokens = titleMatchTokensOf(titleTokens);
}

class _FuzzyVocabularyIndex {
  _FuzzyVocabularyIndex(this._words) {
    for (var i = 0; i < _words.length; i++) {
      final word = _words[i];
      (_byLength[word.length] ??= []).add(i);
      for (final pair in _consonantPairs(word)) {
        final indexes = _byConsonantPair[pair] ??= [];
        if (indexes.isEmpty || indexes.last != i) indexes.add(i);
      }
    }
  }

  final List<String> _words;
  final _byLength = <int, List<int>>{};
  final _byConsonantPair = <int, List<int>>{};

  static const _maxEdits = 4;

  static Iterable<int> _consonantPairs(String word) sync* {
    var previous = -1;
    for (var i = 0; i < word.length; i++) {
      final current = word.codeUnitAt(i);
      if (current == 0x05D5 || current == 0x05D9) continue;
      if (previous >= 0) yield (previous << 16) | current;
      previous = current;
    }
  }

  // לפי מדרגות המרחק של bookSearchWordPairMatches, הקובעת לפי המילה הארוכה.
  static bool _withinEditBand(int queryLength, int wordLength) {
    final longest = queryLength > wordLength ? queryLength : wordLength;
    final difference = (queryLength - wordLength).abs();
    return difference <= _maxEdits && difference <= (longest - 1) ~/ 4;
  }

  Iterable<int> candidatesFor(String query) sync* {
    List<int>? rarest;
    // הכלה וכתיב מלא/חסר משמרים כל זוג אחרי הסרת ו/י בשני הצדדים.
    for (final pair in _consonantPairs(query)) {
      final indexes = _byConsonantPair[pair] ?? const <int>[];
      if (rarest == null || indexes.length < rarest.length) rarest = indexes;
      if (indexes.isEmpty) break;
    }
    if (rarest == null) {
      // בלי זוג אין חסם להכלה.
      for (var i = 0; i < _words.length; i++) {
        yield i;
      }
      return;
    }

    for (
      var length = query.length - _maxEdits;
      length <= query.length + _maxEdits;
      length++
    ) {
      if (_withinEditBand(query.length, length)) {
        yield* _byLength[length] ?? const <int>[];
      }
    }
    for (final i in rarest) {
      if (!_withinEditBand(query.length, _words[i].length)) yield i;
    }
  }
}

/// מקום [queryWords] כרצף במילות [titleTokens], כשאחת לפחות בכתיב מלא/חסר
/// ([isBookTitleSpellingVariant]) והשאר זהות; `null` אם אין.
int? _spellingVariantStart(List<String> queryWords, List<String> titleTokens) {
  final n = queryWords.length;
  for (var s = 0; s + n <= titleTokens.length; s++) {
    var variants = 0;
    var i = 0;
    for (; i < n; i++) {
      final titleWord = bookNameMatchToken(titleTokens[s + i]);
      if (titleWord == queryWords[i]) continue;
      if (!isBookTitleSpellingVariant(queryWords[i], titleWord)) break;
      variants++;
    }
    if (i == n && variants > 0) return s;
  }
  return null;
}

List<String> _splitTitleTokens(String normalizedTitle) => normalizedTitle
    .split(' ')
    .where((t) => t.isNotEmpty)
    .toList(growable: false);

/// תוצאות [ReferenceBooksCache.searchBatch]: כל שאילתה נענית כמו ב-[search].
class ReferenceBookSearchBatch {
  ReferenceBookSearchBatch._(this._scanByRaw, this._exactTitleBookIds);

  final Map<String, _QueryScan?> _scanByRaw;
  final Map<String, List<int>> _exactTitleBookIds;

  /// ספרים גלויים שכותרתם המנורמלת היא [token] (דירוג 0), ללא תקרת חיפוש.
  /// `null` אם [token] לא נכלל ב-`exactTitles`.
  Iterable<int>? exactTitleBookIds(String token) => _exactTitleBookIds[token];

  /// האם יש ספר גלוי שכותרתו המנורמלת היא [token].
  bool? hasExactTitle(String token) => exactTitleBookIds(token)?.isNotEmpty;

  /// התוצאות של [query] עד [limit], או `null` אם לא נכללה בסריקה.
  List<ReferenceBookHit>? hitsFor(String query, {required int limit}) {
    if (!_scanByRaw.containsKey(query)) return null;
    return _scanByRaw[query]?.hits(limit) ?? const <ReferenceBookHit>[];
  }
}

/// כותרות שיש בהן מילת קישור, בצורותיהן בלעדיה ([BookTitleIndex._titleAliasIndex]).
typedef _TitleAliasIndex = ({
  Map<int, ({String relaxed, String tractate})> forms,
  Map<String, List<int>> byRelaxed,
  Map<String, List<int>> byTractate,
  AcronymCacheData index,
});

/// שאילתה אחת בתוך סריקה משותפת: אוספת התאמות ובוחרת רק את הטובות ביותר.
enum _ExactAcronymMatch { direct, relaxed, tractate }

class _QueryScan {
  _QueryScan(
    this.q,
    this.mq,
    this.acronymQueries,
    this.words,
    this.acronymCandidates,
    this.fuzzyCandidates,
  );

  final String q;

  /// [q] ב-[bookNameMatchForm] — מול כותרות.
  final String mq;

  /// צורות ההשוואה הישירות והצורות ללא מילת קישור.
  final _AcronymForms acronymQueries;
  final List<String> words;
  late final String? tractateName = mq.startsWith('מסכת ')
      ? mq.substring('מסכת '.length)
      : null;
  late final List<String> matchWords = words
      .map(bookNameMatchToken)
      .toList(growable: false);

  /// לכל צורה ב-[acronymQueries]; `null` = אין צמצום.
  final List<AcronymCandidateBooks?> acronymCandidates;
  final Set<int> fuzzyCandidates;

  bool canPruneBy(_QueryScan parent) =>
      mq.contains(parent.mq) &&
      acronymQueries.direct.every(
        (form) => parent.acronymQueries.direct.any(form.contains),
      ) &&
      acronymQueries.relaxed.every(
        (form) => parent.acronymQueries.relaxed.any(form.contains),
      ) &&
      acronymQueries.tractate.every(
        (form) => parent.acronymQueries.tractate.any(form.contains),
      );

  /// ראו [BookTitleIndex._titleAliasMatches]; נקבע לפני סריקת הספרים.
  Map<int, int> titleAliasMatches = const {};

  bool mayHaveAcronymMatch(int bookId) {
    for (final c in acronymCandidates) {
      if (c == null || c.contains(bookId)) return true;
    }
    return false;
  }

  List<ReferenceBookHit> _starts = <ReferenceBookHit>[];
  List<ReferenceBookHit> _contains = <ReferenceBookHit>[];
  final _connectorAliases = <ReferenceBookHit>[];
  final _tractateAliases = <ReferenceBookHit>[];
  int _startsCount = 0;
  int _containsCount = 0;
  int _selected = 0;

  void add(ReferenceBookHit hit) =>
      (hit.rankOrder <= 1 ? _starts : _contains).add(hit);

  void addConnectorAlias(ReferenceBookHit hit) => _connectorAliases.add(hit);

  void addTractateAlias(ReferenceBookHit hit) => _tractateAliases.add(hit);

  void select(int limit) {
    // מילת קישור חסרה יכולה להצביע גם על כינוי שגוי של כרך אחר.
    final aliases = _connectorAliases.isEmpty
        ? _tractateAliases
        : _connectorAliases;
    if (aliases.isNotEmpty && !_starts.any((hit) => hit.namesBookExactly)) {
      final ids = aliases.map((hit) => hit.bookId).toSet();
      _starts.removeWhere((hit) => ids.contains(hit.bookId));
      _contains.removeWhere((hit) => ids.contains(hit.bookId));
      _starts.addAll(aliases);
    }
    _connectorAliases.clear();
    _tractateAliases.clear();
    _startsCount = _starts.length;
    _containsCount = _contains.length;
    _selected = limit;
    _starts = _topK(_starts, limit);
    _contains = _topK(_contains, limit);
  }

  List<ReferenceBookHit> hits(int limit) {
    assert(limit <= _selected, 'limit גדול מזה שנבחר בסריקה');
    if (limit <= 0) return const <ReferenceBookHit>[];
    if (_startsCount + _containsCount <= limit) {
      return <ReferenceBookHit>[..._starts, ..._contains];
    }

    // מכסת תת-מחרוזות מונעת מתחיליות לדחוק אותן כליל, אך אינה דוחקת
    // כותרות וכינויים מדויקים.
    const containsReserve = 10;
    if (_startsCount >= limit && _containsCount > 0) {
      var reserve = containsReserve < _containsCount
          ? containsReserve
          : _containsCount;
      if (reserve >= limit) reserve = limit - 1;
      final exactCount = _starts
          .take(limit)
          .takeWhile((hit) => hit.namesBookExactly)
          .length;
      if (reserve > limit - exactCount) reserve = limit - exactCount;
      return [..._starts.take(limit - reserve), ..._contains.take(reserve)];
    }
    return [..._starts, ..._contains].take(limit).toList();
  }

  /// [k] ההתאמות הטובות ביותר, ממוינות — בלי למיין את כולן (אות בודדת תופסת
  /// אלפי ספרים). כשאין חיתוך — אותו מיון בדיוק כמו תמיד, גם בסדר השוויונות.
  static List<ReferenceBookHit> _topK(List<ReferenceBookHit> hits, int k) {
    if (k <= 0 || hits.isEmpty) return const <ReferenceBookHit>[];
    if (hits.length <= k) return hits..sort(_compareHits);
    // בחיתוך שובר-השוויון הוא סדר ההוספה, כדי שהבחירה תהיה דטרמיניסטית.
    int compare(int a, int b) {
      final r = _compareHits(hits[a], hits[b]);
      return r != 0 ? r : a.compareTo(b);
    }

    // ערימת-מקסימום של k הנבחרים: בשורש — הגרוע שבהם.
    final heap = List<int>.generate(k, (i) => i);
    void siftDown(int i) {
      while (true) {
        final left = 2 * i + 1;
        if (left >= k) return;
        final right = left + 1;
        var worst = left;
        if (right < k && compare(heap[right], heap[left]) > 0) worst = right;
        if (compare(heap[worst], heap[i]) <= 0) return;
        final tmp = heap[i];
        heap[i] = heap[worst];
        heap[worst] = tmp;
        i = worst;
      }
    }

    for (var i = k ~/ 2 - 1; i >= 0; i--) {
      siftDown(i);
    }
    for (var i = k; i < hits.length; i++) {
      if (compare(i, heap[0]) < 0) {
        heap[0] = i;
        siftDown(0);
      }
    }
    heap.sort(compare);
    return [for (final i in heap) hits[i]];
  }

  static int _compareHits(ReferenceBookHit a, ReferenceBookHit b) {
    final r = a.rankOrder.compareTo(b.rankOrder);
    if (r != 0) return r;
    // Prefer lower orderIndex, then shorter title.
    final o = a.orderIndex.compareTo(b.orderIndex);
    if (o != 0) return o;
    return a.title.length.compareTo(b.title.length);
  }
}
