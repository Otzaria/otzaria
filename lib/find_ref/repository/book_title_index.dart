part of 'reference_books_cache.dart';

/// הספרים שמעבר לקטלוג ([ReferenceBooksCache._matchFsPdfBooks]): נסרקים אחרי
/// ספרי הקטלוג, לתוך אותן שאילתות.
typedef _ExtraBooksMatcher = void Function(
  List<_QueryScan> active,
  Set<String>? visibleDbPdfTitles,
  bool Function(int bookId, String filePath, String fileType)? allowsBook,
  Map<String, List<int>> exactTitleBookIds,
);

typedef _AcronymForms = ({
  List<String> direct,
  List<String> relaxed,
  List<String> tractate,
});

/// מנוע ההתאמה של שמות ספרים לשאילתת איתור: כותרת (זהה/תחילית/מכילה),
/// ראשי-תיבות והתאמה מקורבת. אותו מנוע משרת את הקטלוג הרשמי ואת המסדים המשניים.
class BookTitleIndex {
  /// אינדקס של רשימת ספרים קבועה (מסד משני). [normalizedTitles] — אחרי
  /// [normalizeForFindRefMatch]; [acronymsOf] — מונחים מנורמלים.
  BookTitleIndex({
    required List<BookCacheEntry> books,
    required Map<int, String> normalizedTitles,
    List<String>? Function(int bookId)? acronymsOf,
    BookAliasRules aliasRules = BookAliasRules.empty,
  }) : _books = (() => books),
       _acronymsOf = acronymsOf ?? _noAcronyms,
       _aliasRules = (() => aliasRules),
       _acronymCandidates = _noAcronymFilter,
       _onCatalogScan = null,
       _isMishnahTractate = null,
       _extraBooks = null {
    installTitles(normalizedTitles);
    final booksByWord = <String, List<int>>{};
    collectFuzzyWords(booksByWord, normalizedTitles.entries);
    installFuzzyVocabulary(booksByWord);
  }

  BookTitleIndex._official(
    this._onCatalogScan,
    this._extraBooks,
    this._isMishnahTractate,
  ) : _books = (() => BooksCache.instance.books),
      _acronymsOf = AcronymsCache.instance.getAcronymsForBook,
      _aliasRules = (() => AcronymsCache.instance.aliasRules),
      _acronymCandidates = AcronymsCache.instance.candidatesFor;

  final Iterable<BookCacheEntry> Function() _books;
  final List<String>? Function(int bookId) _acronymsOf;
  final BookAliasRules Function() _aliasRules;

  /// `null` = אין צמצום, כל ספר נבדק מול כינוייו (ראו [AcronymsCache.candidatesFor]).
  final AcronymCandidateBooks? Function(String normalizedQuery)
  _acronymCandidates;
  final void Function()? _onCatalogScan;
  final _ExtraBooksMatcher? _extraBooks;
  final bool Function(BookCacheEntry)? _isMishnahTractate;

  static List<String>? _noAcronyms(int bookId) => null;
  static AcronymCandidateBooks? _noAcronymFilter(String normalizedQuery) =>
      null;

  final Map<int, String> _normalizedTitles = <int, String>{};

  /// טוקני הכותרת המנורמלת לכל ספר — מחושבים פעם אחת עם הכותרות, ועוברים
  /// ל-[ReferenceBookHit] כדי שהצרכנים לא יפצלו מחדש בכל הקלדה.
  final Map<int, List<String>> _titleTokens = <int, List<String>>{};

  /// הכותרות ב-[bookNameMatchForm]; ההחלטה אם יש התאמה נעשית בהן.
  final Map<int, String> _matchTitles = <int, String>{};

  /// [titleMatchTokens] של [_matchTitles], בעצלתיים — רק מעטים מגיעים למסלול שצריך אותם.
  final Map<int, Set<String>> _matchTitleTokens = <int, Set<String>>{};

  /// כינויי הספר ב-[bookNameAcronymForm], לפי אותו סדר. נבנים מחדש כשהקאש נטען מחדש.
  final _matchAcronyms = <int, (List<String>, _AcronymForms)>{};

  /// [bookAliasesOf] לספרים שיש להם כינוי נגזר, לפי זהות הרשימה המילולית.
  final _aliasLists = <int, (List<String>?, List<String>?)>{};

  /// כל כינויי הספר — המילוליים ואחריהם הנגזרים מכותרתו.
  List<String>? _aliasesOf(int bookId) {
    final literal = _acronymsOf(bookId);
    if (!_derivedAliasIndex.acronymsByBookId.containsKey(bookId)) {
      return literal;
    }
    final cached = _aliasLists[bookId];
    if (cached != null && identical(cached.$1, literal)) return cached.$2;
    final all = bookAliasesOf(
      literal,
      _normalizedTitles[bookId] ?? '',
      BookAliasRules.empty,
      derived: _derivedAliasIndex.acronymsByBookId[bookId],
    );
    _aliasLists[bookId] = (literal, all);
    return all;
  }

  /// כינויים נגזרים בלבד, ואינדקס הביגרמים שלהם — בעצלתיים, פעם אחת לכל טעינה.
  AcronymCacheData? _derivedAliases;
  AcronymCacheData get _derivedAliasIndex => _derivedAliases ??=
      _buildDerivedAliasIndex(_normalizedTitles, _acronymsOf, _aliasRules());

  /// מונה [installTitles], לזיהוי כותרות שהוחלפו בזמן בנייה ב-isolate.
  int _titlesGeneration = 0;

  /// בונה את [_derivedAliasIndex] ב-isolate: בספרייה מלאה זו עבודה של מאות
  /// מילישניות, שעל ה-isolate של ה-UI הייתה מקפיאה פריימים.
  Future<void> prewarmDerivedAliases() async {
    final rules = _aliasRules();
    if (_derivedAliases != null || rules.isEmpty) return;
    final generation = _titlesGeneration;
    final titles = Map.of(_normalizedTitles);
    final literals = {
      for (final id in titles.keys) id: ?_acronymsOf(id),
    };
    final data = await Isolate.run(
      () => _buildDerivedAliasIndex(titles, (id) => literals[id], rules),
    );
    if (generation == _titlesGeneration) _derivedAliases ??= data;
  }

  static AcronymCacheData _buildDerivedAliasIndex(
    Map<int, String> titles,
    List<String>? Function(int bookId) literalOf,
    BookAliasRules rules,
  ) {
    final aliases = derivedBookAliasesOfCatalog(titles, literalOf, rules);
    return AcronymCacheData(
      acronymsByBookId: aliases,
      bookIdsByBigram: buildBookAliasBigrams(aliases),
      rowCount: aliases.length,
    );
  }

  /// הכותרת עצמה כשמושמטות ממנה מילות קישור ([bookNameAcronymForm],
  /// [bookNameTractateAcronymForm]) — כינוי בכללים לכל ספר, גם בלי טבלת כינויים.
  /// רק לכותרות שיש בהן מילת קישור, עם אינדקס ביגרמים כמו לכינויים.
  _TitleAliasIndex? _titleAliases;
  _TitleAliasIndex get _titleAliasIndex => _titleAliases ??= () {
    final forms = <int, ({String relaxed, String tractate})>{};
    for (final MapEntry(key: id, value: mt) in _matchTitles.entries) {
      final relaxed = bookNameAcronymForm(mt);
      final tractate = bookNameTractateAcronymForm(relaxed);
      if (relaxed != bookNameSpellingForm(mt) || tractate != relaxed) {
        forms[id] = (relaxed: relaxed, tractate: tractate);
      }
    }
    final terms = {
      for (final MapEntry(key: id, value: f) in forms.entries)
        id: [f.relaxed, if (f.tractate != f.relaxed) f.tractate],
    };
    final byRelaxed = <String, List<int>>{};
    final byTractate = <String, List<int>>{};
    for (final MapEntry(key: id, value: f) in forms.entries) {
      (byRelaxed[f.relaxed] ??= []).add(id);
      (byTractate[f.tractate] ??= []).add(id);
    }
    return (
      forms: forms,
      byRelaxed: byRelaxed,
      byTractate: byTractate,
      index: AcronymCacheData(
        acronymsByBookId: terms,
        bookIdsByBigram: buildBookAliasBigrams(terms),
        rowCount: forms.length,
      ),
    );
  }();

  /// כל המילים השונות שבכותרות ובכינויים, ומזהי הספרים לכל מילה. הספרייה
  /// כולה מכילה ~6,900 מילים שונות בלבד, ולכן ההתאמה המקורבת רצה עליהן פעם
  /// אחת לכל מילת שאילתה במקום על ~190,000 המילים שבספרים.
  List<String> _fuzzyVocabulary = const [];
  final List<Iterable<int>> _fuzzyVocabularyBooks = <Iterable<int>>[];
  _FuzzyVocabularyIndex? _fuzzyVocabularyIndex;
  final Map<String, Set<int>> _exactShortWordBooks = <String, Set<int>>{};

  /// מטמון חסום של המסננת לפי מילת שאילתה: `findRefs` קורא ל-[search] עד
  /// ארבע פעמים על אותה שאילתה, וההקלדה הבאה חוזרת על כל המילים חוץ מהאחרונה.
  final Map<String, Set<int>> _fuzzyWordCandidates = <String, Set<int>>{};
  static const int _fuzzyWordCandidatesLimit = 128;

  /// [titleTokens] ו-[matchTitles] — תוצאות מחושבות מראש של [titles] (מהלולאה
  /// עם ה-yield בטעינה); בלעדיהן הן מחושבות כאן, בבלוק סינכרוני אחד.
  void installTitles(
    Map<int, String> titles, {
    Map<int, List<String>>? titleTokens,
    Map<int, String>? matchTitles,
  }) {
    _normalizedTitles
      ..clear()
      ..addAll(titles);
    _titleTokens
      ..clear()
      ..addAll(
        titleTokens ??
            {
              for (final entry in titles.entries)
                entry.key: _splitTitleTokens(entry.value),
            },
      );
    _matchTitles
      ..clear()
      ..addAll(
        matchTitles ??
            {
              for (final entry in titles.entries)
                entry.key: bookNameMatchForm(entry.value),
            },
      );
    _matchTitleTokens.clear();
    _matchAcronyms.clear();
    _aliasLists.clear();
    _derivedAliases = null;
    _titlesGeneration++;
    _titleAliases = null;
  }

  void clearTitles() {
    installTitles(const {});
    installFuzzyVocabulary(const {});
  }

  List<ReferenceBookHit> search(
    String query, {
    int limit = 50,
    bool Function(int bookId, String filePath, String fileType)? allowsBook,
  }) {
    if (limit <= 0) return const <ReferenceBookHit>[];
    return searchBatch(
      [query],
      limit: limit,
      allowsBook: allowsBook,
    ).hitsFor(query, limit: limit)!;
  }

  /// כל שאילתה נענית כמו ב-[search]; [limit] — הגבול הגדול ביותר שיתבקש.
  /// ל-[exactTitles] נאספים רק מזהי ספרים גלויים שזו כותרתם (דירוג 0).
  ReferenceBookSearchBatch searchBatch(
    Iterable<String> queries, {
    required int limit,
    bool Function(int bookId, String filePath, String fileType)? allowsBook,
    Set<String> exactTitles = const <String>{},
  }) {
    final scanByRaw = <String, _QueryScan?>{};
    final scans = <String, _QueryScan>{};
    for (final raw in queries) {
      if (scanByRaw.containsKey(raw)) continue;
      final q = normalizeForFindRefMatch(raw);
      scanByRaw[raw] = q.isEmpty
          ? null
          : scans.putIfAbsent(q, () {
              final words = q.split(' ');
              final mq = bookNameMatchForm(q);
              final spelling = bookNameSpellingForm(q);
              final direct = [spelling, if (mq != spelling) mq];
              final sq = bookNameAcronymForm(q);
              final amq = bookNameAcronymForm(mq);
              final aq = sq == spelling && amq == mq
                  ? direct
                  : [sq, if (amq != sq) amq];
              final tractate = aq.any((form) => form.contains(' מסכת '))
                  ? aq.map(bookNameTractateAcronymForm).toSet().toList()
                  : aq;
              return _QueryScan(
                q,
                mq,
                (direct: direct, relaxed: aq, tractate: tractate),
                words,
                // מסננת הביגרמים חוסכת את המעבר על כינויי כל הספרים — כינוי מתאים מכיל כל
                // ביגרם של השאילתה: אין השמטת ה"א, והשמטת מילה שלמה אינה יוצרת ביגרם חדש.
                [
                  for (final form in direct) _acronymCandidates(form),
                  for (final form in aq)
                    if (!direct.contains(form)) _acronymCandidates(form),
                  for (final form in tractate)
                    if (!direct.contains(form) && !aq.contains(form))
                      _acronymCandidates(form),
                  // הכינויים הנגזרים, באינדקס משלהם; מועמדים ריקים אינם נבדקים.
                  if (_derivedAliasIndex.acronymsByBookId.isNotEmpty)
                    for (final form in {...direct, ...aq, ...tractate})
                      if (_derivedAliasIndex.candidatesFor(form) case final c
                          when c == null || c.length > 0)
                        c,
                ],
                // בלעדיה כל שאילתה הייתה מריצה מרחק-עריכה על כל ספר.
                _fuzzyCandidateBooks(words),
              );
            });
    }
    final exactTitleBookIds = {for (final title in exactTitles) title: <int>[]};
    if (scans.isEmpty && exactTitles.isEmpty) {
      return ReferenceBookSearchBatch._(scanByRaw, exactTitleBookIds);
    }
    _onCatalogScan?.call();

    // שאילתה שמכילה שאילתה קצרה ממנה ("ברכות ב" ⊃ "ברכות") נבדקת רק בספרים
    // שהקצרה לא נפסלה בהם — הקצרות קודמות, והאב הוא הארוך שבהן.
    final active = scans.values.toList(growable: false)
      ..sort((a, b) => a.q.length.compareTo(b.q.length));
    final parentOf = List<int>.filled(active.length, -1);
    for (var i = 0; i < active.length; i++) {
      for (var j = 0; j < i; j++) {
        if (active[i].canPruneBy(active[j])) {
          parentOf[i] = j;
        }
      }
    }
    final isParent = List<bool>.filled(active.length, false);
    for (final parent in parentOf) {
      if (parent >= 0) isParent[parent] = true;
    }
    for (var i = 0; i < active.length; i++) {
      final scan = active[i];
      scan.titleAliasMatches = _titleAliasMatches(
        scan.acronymQueries.relaxed,
        scan.acronymQueries.tractate,
        withContains: isParent[i],
      );
    }
    final masks = List<int>.filled(active.length, 0);

    final visibleDbPdfTitles = allowsBook == null ? null : <String>{};
    for (final book in _books()) {
      if (allowsBook != null &&
          !allowsBook(book.id, book.filePath ?? '', book.fileType)) {
        continue;
      }
      final t = _normalizedTitles[book.id] ?? '';
      if (t.isEmpty) continue;
      if (book.fileType == 'pdf') visibleDbPdfTitles?.add(book.title);
      exactTitleBookIds[t]?.add(book.id);
      for (var i = 0; i < active.length; i++) {
        final parent = parentOf[i];
        masks[i] = _matchBook(
          active[i],
          book,
          t,
          parent < 0 ? _mayMatchAll : masks[parent],
        );
      }
    }

    _extraBooks?.call(
      active,
      visibleDbPdfTitles,
      allowsBook,
      exactTitleBookIds,
    );

    for (final scan in active) {
      scan.select(limit);
    }
    return ReferenceBookSearchBatch._(scanByRaw, exactTitleBookIds);
  }

  /// הספרים שכותרתם בלי מילות קישור מכילה את צורות השאילתה [relaxed] /
  /// [tractate], עם [_titleAliasEqual] / [_titleAliasTractateEqual] כשהיא שווה
  /// להן. נבדקים רק מועמדי הביגרמים, פעם אחת לשאילתה.
  /// [withContains] — רק לשאילתה שמשמשת אב לשאילתה ארוכה ממנה בסריקה, שצריכה
  /// לדעת אם הכותרת עוד עלולה להתאים לה; אחרת רק שוויון, בחיפוש במפה.
  Map<int, int> _titleAliasMatches(
    List<String> relaxed,
    List<String> tractate, {
    required bool withContains,
  }) {
    final titles = _titleAliasIndex;
    if (titles.forms.isEmpty) return const {};
    final out = <int, int>{};
    if (!withContains) {
      for (final query in relaxed) {
        for (final id in titles.byRelaxed[query] ?? const <int>[]) {
          out[id] = _titleAliasContains | _titleAliasEqual;
        }
      }
      for (final query in tractate) {
        for (final id in titles.byTractate[query] ?? const <int>[]) {
          out[id] = (out[id] ?? _titleAliasContains) | _titleAliasTractateEqual;
        }
      }
      return out;
    }
    void check(List<String> queries, bool isTractate) {
      for (final query in queries) {
        final ids =
            titles.index.candidatesFor(query)?.bookIds ?? titles.forms.keys;
        for (final id in ids) {
          final forms = titles.forms[id]!;
          final form = isTractate ? forms.tractate : forms.relaxed;
          if (!form.contains(query)) continue;
          var bits = (out[id] ?? 0) | _titleAliasContains;
          if (form == query) {
            bits |= isTractate ? _titleAliasTractateEqual : _titleAliasEqual;
          }
          out[id] = bits;
        }
      }
    }

    check(relaxed, false);
    check(tractate, true);
    return out;
  }

  static const int _titleAliasContains = 1;
  static const int _titleAliasEqual = 2;
  static const int _titleAliasTractateEqual = 4;

  /// מה שנשאר אפשרי בספר אחרי בדיקת שאילתה — מסנן את השאילתות שמכילות אותה.
  static const int _titleMay = 1;
  static const int _acronymMay = 2;
  static const int _mayMatchAll = _titleMay | _acronymMay;

  /// מוסיף את התאמת [book] ל-[scan], ומחזיר מה עוד אפשרי בו לשאילתה ארוכה
  /// יותר שמכילה את `scan.q`. [parentMask] — אותו דבר, לשאילתה הקצרה שבתוכה.
  int _matchBook(
    _QueryScan scan,
    BookCacheEntry book,
    String t,
    int parentMask,
  ) {
    final q = scan.mq;
    final mt = _matchTitles[book.id] ?? bookNameMatchForm(t);
    int? matchRank;
    String? matchedTerm;
    var tailIsTitleWords = false;
    var lastWordTruncated = false;
    var exactAlias = false;
    ({String term, bool derived})? connectorAlias;
    ({String term, bool derived})? tractateAlias;
    _ExactAcronymMatch? titleAliasMatch;
    var mask = 0;

    if (parentMask & _titleMay != 0) {
      if (mt == q) {
        matchRank = 0;
      } else if (mt.startsWith(q)) {
        matchRank = 1;
      } else if (mt.contains(q)) {
        matchRank = 2;
      }
    }
    if (matchRank != null) {
      // ענף הכינויים לא נבדק — אין מידע שמותר לפסול בו.
      mask = _mayMatchAll;
      if (matchRank > 0 && scan.mayHaveAcronymMatch(book.id)) {
        titleAliasMatch = _exactAcronymMatch(book.id, scan.acronymQueries);
        exactAlias = titleAliasMatch == _ExactAcronymMatch.direct;
      }
    } else if (parentMask & _acronymMay != 0 &&
        scan.mayHaveAcronymMatch(book.id)) {
      // התאמת ראשי תיבות — המונחים כבר מנורמלים בעת טעינת הקאש.
      final normalizedAcronyms = _aliasesOf(book.id);
      if (normalizedAcronyms != null) {
        final matchAcronyms = _matchAcronymsFor(book.id, normalizedAcronyms);
        final literalCount = _acronymsOf(book.id)?.length ?? 0;
        // עצל: רק התאמת-תחילית של ראשי-תיבות צריכה את טוקני הכותרת.
        Set<String>? titleTokens;
        final queries = scan.acronymQueries;
        for (var i = 0; i < normalizedAcronyms.length; i++) {
          final a = normalizedAcronyms[i];
          final direct = matchAcronyms.direct[i];
          final relaxed = matchAcronyms.relaxed[i];
          final tractate = matchAcronyms.tractate[i];
          if (queries.direct.contains(direct)) {
            // כינוי נגזר שווה לשאילתה — גיבוי כמו השמטת מילת קישור: כינוי
            // מילולי או כותרת מדויקת של ספר אחר קודמים לו.
            if (i >= literalCount) {
              connectorAlias ??= (term: a, derived: true);
              mask = _acronymMay;
              continue;
            }
            matchRank = 3;
            matchedTerm = a;
            connectorAlias = null;
            tractateAlias = null;
            break;
          }
          if (relaxed != direct ||
              !identical(queries.direct, queries.relaxed)) {
            // בן יכול להתאים בדיוק אחרי השמטת מילה גם כשהאב הוא רק תחילית.
            if (queries.relaxed.any(relaxed.contains)) mask = _acronymMay;
            if (queries.relaxed.contains(relaxed)) {
              connectorAlias ??= (term: a, derived: i >= literalCount);
            }
          }
          if (connectorAlias == null &&
              (tractate != relaxed ||
                  !identical(queries.relaxed, queries.tractate))) {
            if (queries.tractate.any(tractate.contains)) mask = _acronymMay;
            if (queries.tractate.contains(tractate)) {
              tractateAlias ??= (term: a, derived: i >= literalCount);
            }
          }
          final aq = queries.direct.firstWhereOrNull(direct.startsWith);
          if (aq != null) {
            titleTokens ??= _matchTitleTokens[book.id] ??= titleMatchTokensOf(
              _splitTitleTokens(mt),
            );
            // הכותרת בצורת ההשוואה, ולכן גם הזנב — ה"א שבכינוי אינה מבדילה כאן.
            final acronymForm = bookNameMatchForm(direct);
            final queryForm = bookNameMatchForm(aq);
            final wholeWordsTail = ReferenceBooksCache._acronymTailIsTitleWords(
              acronymForm,
              queryForm,
              titleTokens,
            );
            final truncated =
                !wholeWordsTail &&
                ReferenceBooksCache._acronymCompletesLastWord(
                  acronymForm,
                  queryForm,
                  titleTokens,
                );
            final tailIsTitle = wholeWordsTail || truncated;
            // דירוג טוב יותר גובר על קודמיו — אחרת מונח "contains" (5) שנסרק
            // קודם היה מקבע 5 ומונע מהתאמת-התחילית הזו לדרג 4.
            if (matchRank == null ||
                matchRank > 4 ||
                (tailIsTitle && !tailIsTitleWords) ||
                (wholeWordsTail && lastWordTruncated)) {
              matchRank = 4;
              matchedTerm = a;
              tailIsTitleWords = tailIsTitle;
              lastWordTruncated = truncated;
            }
          } else if (queries.direct.any(direct.contains)) {
            // הכלה בכינוי נגזר מספיקה לצמצום החיפוש, אבל לא להחזרת הספר.
            mask = _acronymMay;
            if (matchRank == null && i < literalCount) {
              matchRank = 5;
              matchedTerm = a;
            }
          }
        }
      }
      if (matchRank != null) mask = _acronymMay;
    }

    // הכותרת בלי מילות קישור היא כינוי בכללים ("רשבא בבא קמא" ל"רשבא על בבא
    // קמא"), באותה שכבת גיבוי של כינוי בלי מילת קישור.
    var titleConnectorAlias = false;
    var titleTractateAlias = false;
    final titleAlias =
        scan.titleAliasMatches.isEmpty ||
            matchRank == 0 ||
            parentMask & _acronymMay == 0
        ? null
        : scan.titleAliasMatches[book.id];
    if (titleAlias != null) {
      titleConnectorAlias = titleAlias & _titleAliasEqual != 0;
      titleTractateAlias =
          !titleConnectorAlias && titleAlias & _titleAliasTractateEqual != 0;
      mask |= _acronymMay;
    }

    // הכתיב החלופי מזהה את טוקני שם הספר, בלי לדרוס התאמת כינוי מילולית.
    int? spellingVariantTitleIndex;
    if ((matchRank == null || matchRank >= 4) &&
        scan.fuzzyCandidates.contains(book.id)) {
      final start = _spellingVariantStart(
        scan.matchWords,
        _titleTokens[book.id] ?? _splitTitleTokens(t),
      );
      if (start != null) {
        matchRank ??= 2;
        mask = _mayMatchAll;
        spellingVariantTitleIndex = start;
      }
    }

    // מפלט אחרון: התאמה מקורבת (issue #1310), מדורגת מתחת לכל ההתאמות
    // המילוליות — כך סדר התוצאות הקיים אינו זז.
    if (matchRank == null && scan.fuzzyCandidates.contains(book.id)) {
      final matched = _fuzzyMatchedTerm(scan.words, t, book.id);
      if (matched != null) {
        matchRank = ReferenceBooksCache.fuzzyMatchRank;
        // כותרת שהותאמה אינה "מונח" — matchedTerm שמור לראשי-תיבות.
        if (matched != t) matchedTerm = matched;
      }
    }

    ReferenceBookHit hit(
      int rank,
      String? term, {
      bool hasAlias = false,
      bool matchesDerivedAlias = false,
    }) => ReferenceBookHit(
      bookId: book.id,
      title: book.title,
      normalizedTitle: t,
      filePath: book.filePath ?? '',
      fileType: book.fileType,
      matchRank: rank,
      matchedTerm: term,
      orderIndex: book.orderIndex,
      acronymTailIsTitleWords: rank == 4 && tailIsTitleWords,
      acronymLastWordTruncated: rank == 4 && lastWordTruncated,
      isExactAlias: hasAlias,
      matchesDerivedAlias: matchesDerivedAlias,
      isWholeTitlePrefix: rank == 1 && mt.startsWith('$q '),
      spellingVariantTitleIndex: rank == 3 ? null : spellingVariantTitleIndex,
      titleTokens: _titleTokens[book.id],
    );
    final rank = matchRank;
    // התאמה מקורבת לא מורידה את הכותרת המדויקת בלי מילת הקישור (#5710).
    ReferenceBookHit titleAsAlias() =>
        rank == null || rank == ReferenceBooksCache.fuzzyMatchRank
        ? hit(3, null)
        : hit(rank, matchedTerm, hasAlias: true);
    if (matchRank != null) {
      scan.add(hit(matchRank, matchedTerm, hasAlias: exactAlias));
    }
    if (titleAliasMatch == _ExactAcronymMatch.relaxed) {
      scan.addConnectorAlias(hit(matchRank!, matchedTerm, hasAlias: true));
    } else if (connectorAlias case final alias?) {
      scan.addConnectorAlias(
        hit(3, alias.term, matchesDerivedAlias: alias.derived),
      );
    } else if (titleConnectorAlias) {
      scan.addConnectorAlias(titleAsAlias());
    } else if (titleAliasMatch == _ExactAcronymMatch.tractate) {
      scan.addTractateAlias(hit(matchRank!, matchedTerm, hasAlias: true));
    } else if (tractateAlias case final alias?) {
      scan.addTractateAlias(
        hit(3, alias.term, matchesDerivedAlias: alias.derived),
      );
    } else if (titleTractateAlias) {
      scan.addTractateAlias(titleAsAlias());
    } else if (scan.tractateName case final name? when mt.startsWith('משנה ')) {
      final title = mt.substring('משנה '.length);
      // בקטלוג ישן ייתכן שטרם קיים הכינוי המלא למסכת משנה.
      if ((title == name || isBookTitleSpellingVariant(title, name)) &&
          _isMishnahTractate?.call(book) == true) {
        scan.addTractateAlias(hit(3, scan.q));
      }
    }
    return mask;
  }

  _ExactAcronymMatch? _exactAcronymMatch(int bookId, _AcronymForms queries) {
    final acronyms = _aliasesOf(bookId);
    if (acronyms == null) return null;
    final forms = _matchAcronymsFor(bookId, acronyms);
    final literalCount = _acronymsOf(bookId)?.length ?? 0;
    for (var i = 0; i < forms.direct.length; i++) {
      if (queries.direct.contains(forms.direct[i])) {
        // כינוי נגזר — באותה שכבת גיבוי של השמטת מילת קישור.
        return i < literalCount
            ? _ExactAcronymMatch.direct
            : _ExactAcronymMatch.relaxed;
      }
    }
    if (forms.relaxed.any(queries.relaxed.contains)) {
      return _ExactAcronymMatch.relaxed;
    }
    if (identical(forms.tractate, forms.relaxed) &&
        identical(queries.tractate, queries.relaxed)) {
      return null;
    }
    return forms.tractate.any(queries.tractate.contains)
        ? _ExactAcronymMatch.tractate
        : null;
  }

  _AcronymForms _matchAcronymsFor(int bookId, List<String> acronyms) {
    final cached = _matchAcronyms[bookId];
    if (cached != null && identical(cached.$1, acronyms)) return cached.$2;
    final relaxed = acronyms.map(bookNameAcronymForm).toList(growable: false);
    final forms = (
      direct: acronyms.map(bookNameSpellingForm).toList(growable: false),
      relaxed: relaxed,
      tractate: relaxed.any((form) => form.contains(' מסכת '))
          ? relaxed.map(bookNameTractateAcronymForm).toList(growable: false)
          : relaxed,
    );
    _matchAcronyms[bookId] = (acronyms, forms);
    return forms;
  }

  /// אורך המילה המינימלי להתאמה מקורבת.
  static const int _minFuzzyWordLength = 3;

  /// אוסף ל-[booksByWord] את מילות הכותרת והכינויים של [entries]. כל ספר
  /// נסרק במלואו בבת אחת, ולכן מזההו תמיד בקצה הרשימה — כפילות נמנעת
  /// בהשוואה לאחרון, בלי Set לכל מילה.
  void collectFuzzyWords(
    Map<String, List<int>> booksByWord,
    Iterable<MapEntry<int, String>> entries,
  ) {
    void addWords(int bookId, String text) {
      for (final word in text.split(' ')) {
        if (word.isEmpty) continue;
        final books = booksByWord.putIfAbsent(word, () => <int>[]);
        if (books.isEmpty || books.last != bookId) books.add(bookId);
      }
    }

    for (final entry in entries) {
      addWords(entry.key, entry.value);
      final acronyms = _aliasesOf(entry.key);
      if (acronyms == null) continue;
      for (final term in acronyms) {
        addWords(entry.key, term);
      }
    }
  }

  void installFuzzyVocabulary(Map<String, List<int>> booksByWord) {
    _fuzzyWordCandidates.clear();
    _fuzzyVocabularyIndex = null;
    _exactShortWordBooks.clear();
    _fuzzyVocabulary = booksByWord.keys.toList(growable: false);
    _fuzzyVocabularyBooks.clear();
    for (final entry in booksByWord.entries) {
      final ids = Uint32List.fromList(entry.value);
      if (entry.key.length < _minFuzzyWordLength) {
        final books = ids.toSet();
        _exactShortWordBooks[entry.key] = books;
        _fuzzyVocabularyBooks.add(books);
      } else {
        _fuzzyVocabularyBooks.add(ids);
      }
    }
  }

  Future<void> _prepareFuzzyVocabularyIndex() async {
    final words = _fuzzyVocabulary;
    if (words.isEmpty) return;

    // שאילתה שממתינה לחימום יכולה להמשיך לפני שליחת המילים ל-isolate.
    await Future<void>.delayed(Duration.zero);
    if (!identical(words, _fuzzyVocabulary)) return;
    final index = await compute(_FuzzyVocabularyIndex.new, words);
    if (identical(words, _fuzzyVocabulary)) _fuzzyVocabularyIndex = index;
  }

  /// מזהי הספרים שבהם לכל אחת מ-[queryWords] יש מילה מתאימה — קבוצת-העל של
  /// ההתאמה המקורבת. [_fuzzyMatchedTerm] נשאר הפוסק, כי הוא דורש שכל המילים
  /// יימצאו ב**אותו** טקסט; כאן הן עשויות לבוא מכינויים שונים.
  Set<int> _fuzzyCandidateBooks(List<String> queryWords) {
    if (!queryWords.any((w) => w.length >= _minFuzzyWordLength)) {
      return const <int>{};
    }

    Set<int>? candidates;
    bool intersect(Set<int> forWord) {
      if (forWord.isEmpty) return false;
      final current = candidates;
      if (current == null) {
        candidates = forWord;
        return true;
      }
      // שתי הקבוצות עשויות להיות במטמון. חיתוך סורק רק את הקטנה מהן.
      final common = current.length <= forWord.length
          ? current.intersection(forWord)
          : forWord.intersection(current);
      candidates = common;
      return common.isNotEmpty;
    }

    // מילה קצרה דורשת התאמה מדויקת. בודקים אותה לפני סריקת אוצר המילים.
    for (final word in queryWords) {
      if (word.isEmpty || word.length >= _minFuzzyWordLength) continue;
      final exact = _exactShortWordBooks[word];
      if (exact == null || !intersect(exact)) return const <int>{};
    }
    for (final word in queryWords) {
      if (word.length < _minFuzzyWordLength) continue;
      if (!intersect(_fuzzyCandidatesForWord(word))) return const <int>{};
    }
    return candidates ?? const <int>{};
  }

  /// מזהי הספרים שיש בהם מילה המתאימה ל-[word], מהמטמון או מאינדקס האוצר.
  Set<int> _fuzzyCandidatesForWord(String word) {
    final cached = _fuzzyWordCandidates[word];
    if (cached != null) return cached;

    final books = <int>{};
    final index = _fuzzyVocabularyIndex;
    if (index == null) {
      for (var i = 0; i < _fuzzyVocabulary.length; i++) {
        if (bookSearchWordPairMatches(word, _fuzzyVocabulary[i])) {
          books.addAll(_fuzzyVocabularyBooks[i]);
        }
      }
    } else {
      for (final i in index.candidatesFor(word)) {
        if (bookSearchWordPairMatches(word, _fuzzyVocabulary[i])) {
          books.addAll(_fuzzyVocabularyBooks[i]);
        }
      }
    }

    if (_fuzzyWordCandidates.length >= _fuzzyWordCandidatesLimit) {
      _fuzzyWordCandidates.remove(_fuzzyWordCandidates.keys.first);
    }
    _fuzzyWordCandidates[word] = books;
    return books;
  }

  /// מחזיר את הכותרת או המונח שכל [queryWords] נמצאו בו, או `null`.
  ///
  /// כל מילות השאילתה חייבות להיכנס ב**אותו** טקסט — אחרת "חדושי הלכות" היה
  /// מותאם לספר שרק "הלכות" מופיע בו. הכותרת נבדקת ראשונה, ואם נכשלה נבדק
  /// כל כינוי, כי "רמבם תפלה" חי בכינוי ולא בכותרת.
  ///
  /// טוקן קצר ("ב" של פרק ב) נדרש כמילה שלמה ולא בקירוב: בלעדיו
  /// "רמב"ם תפילה ב" היה נראה כזיהוי מלא של הספר, וטוקן המיקום לא היה מגיע
  /// לחיפוש הכותרות הפנימיות.
  String? _fuzzyMatchedTerm(List<String> queryWords, String title, int bookId) {
    bool allWordsIn(String text) {
      List<String>? textWords;
      for (final word in queryWords) {
        if (word.length < _minFuzzyWordLength) {
          textWords ??= text.split(' ');
          if (!textWords.contains(word)) return false;
        } else if (!bookSearchWordMatchesFuzzy(word, text)) {
          return false;
        }
      }
      return true;
    }

    if (allWordsIn(title)) return title;
    final acronyms = _acronymsOf(bookId);
    if (acronyms == null) return null;
    for (final term in acronyms) {
      if (allWordsIn(term)) return term;
    }
    return null;
  }
}

class _PdfFileMetadataReadResult {
  final ({int fileSize, int lastModified})? metadata;
  final bool isMissing;

  const _PdfFileMetadataReadResult.available(
    ({int fileSize, int lastModified}) this.metadata,
  ) : isMissing = false;

  const _PdfFileMetadataReadResult.missing()
    : metadata = null,
      isMissing = true;

  const _PdfFileMetadataReadResult.unavailable()
    : metadata = null,
      isMissing = false;
}
