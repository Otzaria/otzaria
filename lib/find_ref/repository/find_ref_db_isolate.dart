import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:otzaria/book_aliases/book_aliases.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/find_ref/repository/alt_toc_flat_entry.dart';
import 'package:otzaria/find_ref/repository/find_ref_ranking.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/daos/line_dh_dao.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/models/toc_entry.dart';
import 'package:otzaria/migration/database/query_loader.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show
        altTocParashaQueryTokens,
        hebrewTokenAlternatives,
        normalizeForFindRefMatch,
        parseDafCitationFromDafToken,
        parseVolumeDafCitation;

/// נזרק כשבקשה נזרקה מתור ה-worker בגלל הקלדה חדשה. אינו שגיאה — הקורא
/// אמור לנטוש בשקט את השאילתה שהתיישנה.
class FindRefQueryCancelled implements Exception {
  const FindRefQueryCancelled();

  @override
  String toString() => 'FindRefQueryCancelled';
}

/// ספר אחד בבקשת תוכן-העניינים המאוגדת ([FindRefDbIsolate.getTocForBooks]).
/// [fallbackTokens] — חיפוש חוזר כשה-TOC ריק; [altTocTokens] `null` = בלי AltToc.
/// [responsaUnitAlias] — ראו `getTocEntriesForReference` של המאגר.
typedef TocBatchRequest = ({
  int bookId,
  String bookTitle,
  List<String> queryTokens,
  List<String>? fallbackTokens,
  List<String>? altTocTokens,
  bool responsaUnitAlias,
});

/// שם מקבץ מפורש ומזהי מחבריו בקטלוג הרשמי.
typedef CollectiveWork = ({String title, String authorIds, int sourceId});

typedef TocBatchResult = ({
  List<Map<String, dynamic>> toc,
  List<Map<String, dynamic>> altToc,
});

/// מריץ את שאילתות ה-DB הכבדות של "איתור מקורות" ב-isolate נפרד, כך שהן
/// אינן חוסמות את ה-thread של ה-UI בזמן הקלדה.
///
/// הרקע: שאילתות ה-TOC/AltToc/מפרשים רצות דרך `package:sqlite3` הסינכרוני
/// ([MyDatabase]); כשהן מורצות על ה-main isolate הן מקפיאות את ההקלדה בדיוק
/// כשהמשתמש מקליד את המילה השנייה (שמפעילה את מסלול ה-TOC הכבד). ה-isolate
/// הזה מחזיק חיבור read-only **משלו** ל-`seforim.db` ומשרת בקשות נקודתיות,
/// כך שה-main isolate נשאר פנוי לקלוט קלט.
///
/// המופע הוא singleton עצל — נוצר בקריאה הראשונה ([instance]) ושורד לכל אורך
/// חיי האפליקציה. הקאש הפנימי של ה-`SeforimRepository` (TOC per-book, וכו')
/// מצטבר בתוך ה-isolate בין הקלדות. בעת רענון/החלפת ספרייה יש לקרוא ל-
/// [resetIfRunning] כדי לסגור את החיבור הישן ולנקות את הקאש.
///
/// **צרכנים:** מלבד "איתור מקורות", ה-isolate משרת גם את הקאש המשותף של טבלת
/// `book` ואת טעינת ה-TOC בפתיחת ספר — שאילתות ארוכות שאין להריץ על ה-isolate
/// של ה-UI. כולן חולקות את חיבור ה-RO היחיד (32MB cache + 64MB mmap).
///
/// **תחום:** רק שאילתות `seforim.db`. הספרים האישיים (`user_books.db`) והמסדים
/// המצורפים נשאלים ב-`AttachedFindRefWorker`.
class FindRefDbIsolate {
  FindRefDbIsolate._();

  static FindRefDbIsolate? _instance;
  static Future<FindRefDbIsolate>? _spawnFuture;
  static final Map<int, int> _pendingSearchEpochs = {};
  static int _nextSearchScope = 1;

  /// Each panel/repository owns a scope so one window cannot cancel another.
  static int allocateSearchScope() => _nextSearchScope++;

  /// נתיב reset שהתבקש בזמן ש-spawn עדיין רץ. מוחל כפקודה הראשונה ברגע
  /// שה-isolate מוכן (ראה [instance]) — לפני כל בקשת חיפוש שכבר ממתינה ל-
  /// spawn, כך שה-worker לא יעבד אפילו שאילתה אחת מול נתיב DB ישן.
  static String? _pendingResetPath;

  /// כתיבה חיצונית (עדכון ספרייה) מוחקת ומחליפה את קובץ ה-DB. ב-Windows
  /// מחיקת קובץ עם handle פתוח נכשלת, ולכן ה-worker חייב להישאר בלי חיבור.
  static bool _suspendedForExternalWrite = false;

  /// בדיקות בלבד: גודל מקטע בכל שלבי בניית קאש ה-AltToc, והשהיה אחרי כל מקטע
  /// של שלבי השאילתה/הנתיבים ושל הנרמול. נקרא ב-spawn.
  @visibleForTesting
  static ({int chunkSize, Duration phaseDelay, Duration normalizeDelay})?
  debugAltTocBuildTuning;

  /// בדיקות בלבד: השהיה בין ספר לספר בבקשת TOC מאוגדת. נקרא ב-spawn.
  @visibleForTesting
  static Duration? debugTocBatchBookDelay;

  /// מחזיר את המופע הפעיל, ומאתחל (spawn) בעצלתיים בקריאה הראשונה.
  /// קריאות מקבילות שמגיעות בזמן ה-spawn חולקות את אותו Future.
  static Future<FindRefDbIsolate> instance() {
    final existing = _instance;
    if (existing != null && !existing._disposed) return Future.value(existing);
    return _spawnFuture ??= _spawn().then(
      (service) {
        _instance = service;
        _spawnFuture = null;
        // reset שהתבקש תוך כדי spawn נשלח **כאן**, סינכרונית בתוך ה-then
        // ולפני `return service`. בכך פקודת ה-reset נכנסת לתור ה-worker לפני
        // הבקשות של הממתינים על ה-spawn (ש-continuation שלהם מתוזמן רק אחרי
        // ש-`return service` מסיים את ה-Future) — מסדר הזרקה דטרמיניסטי.
        final pendingPath = _pendingResetPath;
        _pendingResetPath = null;
        if (pendingPath != null) {
          service._request('reset', {'dbPath': pendingPath}).ignore();
        }
        // אותו סדר הזרקה: השהיה שהתבקשה תוך כדי spawn נכנסת לתור לפני כל
        // שאילתה ממתינה, כך שה-worker לא יפתח חיבור בחלון הכתיבה החיצונית.
        if (_suspendedForExternalWrite) {
          service._request('suspend', const {}).ignore();
        }
        for (final entry in _pendingSearchEpochs.entries) {
          service._cancelSearchScope(entry.key, entry.value);
        }
        _pendingSearchEpochs.clear();
        return service;
      },
      onError: (Object error, StackTrace st) {
        _spawnFuture = null;
        // spawn נכשל — מנקים את ה-reset הממתין כדי שלא יוחל בטעות על spawn
        // עתידי שכבר לכד את הנתיב העדכני בעצמו.
        _pendingResetPath = null;
        _pendingSearchEpochs.clear();
        throw error;
      },
    );
  }

  static Future<FindRefDbIsolate> _spawn() async {
    // QueryLoader חייב להיות מאותחל על ה-main isolate כדי שנוכל להעביר את
    // ה-snapshot ל-worker (rootBundle אינו זמין שם).
    await QueryLoader.initialize();

    final service = FindRefDbIsolate._();
    final receivePort = ReceivePort();
    final errorPort = ReceivePort();
    final exitPort = ReceivePort();
    service._receivePort = receivePort;
    service._errorPort = errorPort;
    service._exitPort = exitPort;
    service._messagesSub = receivePort.listen(service._handleMessage);
    service._errorSub = errorPort.listen(service._handleWorkerError);
    service._exitSub = exitPort.listen(service._handleWorkerExit);

    service._isolate = await Isolate.spawn<_Bootstrap>(
      _workerMain,
      _Bootstrap(
        mainSendPort: receivePort.sendPort,
        queryCache: QueryLoader.cacheSnapshot,
        dbPath: DatabaseConstants.getDatabasePath(),
        altTocTuning: debugAltTocBuildTuning,
        tocBatchBookDelay: debugTocBatchBookDelay,
      ),
      debugName: 'find_ref_db_worker',
      onError: errorPort.sendPort,
      onExit: exitPort.sendPort,
    );

    await service._readyCompleter.future;
    return service;
  }

  late final ReceivePort _receivePort;
  late final ReceivePort _errorPort;
  late final ReceivePort _exitPort;
  late final StreamSubscription<dynamic> _messagesSub;
  late final StreamSubscription<dynamic> _errorSub;
  late final StreamSubscription<dynamic> _exitSub;

  final Completer<void> _readyCompleter = Completer<void>();
  final Map<int, Completer<dynamic>> _pending = {};
  Isolate? _isolate;
  SendPort? _commandPort;
  int _nextId = 0;
  int _epoch = 0;
  bool _disposed = false;

  // ── Public query API (מופעל מתוך ה-proxy hooks של FindRefRepository) ────────

  Future<List<Map<String, dynamic>>> getTocEntries(
    int bookId,
    String bookTitle, {
    List<String>? queryTokens,
    int searchScope = 0,
    int? searchEpoch,
  }) async {
    final res = await _request(
      'toc',
      {
        'bookId': bookId,
        'bookTitle': bookTitle,
        'queryTokens': queryTokens,
      },
      cancellable: true,
      searchScope: searchScope,
      searchEpoch: searchEpoch,
    );
    return _castRows(res);
  }

  Future<List<Map<String, dynamic>>> getAltTocEntries(
    int bookId,
    String bookTitle, {
    List<String>? queryTokens,
    int searchScope = 0,
    int? searchEpoch,
  }) async {
    final res = await _request(
      'altToc',
      {
        'bookId': bookId,
        'bookTitle': bookTitle,
        'queryTokens': queryTokens,
      },
      cancellable: true,
      searchScope: searchScope,
      searchEpoch: searchEpoch,
    );
    return _castRows(res);
  }

  /// [SeforimRepository.getSoleTocLocation] ב-worker: רק היעד חוזר, לא
  /// תוכן העניינים.
  Future<Map<String, dynamic>?> getSoleTocLocation(
    int bookId,
    String bookTitle,
    List<String> locationTokens, {
    int amudTokens = 0,
    int searchScope = 0,
    int? searchEpoch,
  }) async {
    final res = await _request(
      'soleTocLocation',
      {
        'bookId': bookId,
        'bookTitle': bookTitle,
        'locationTokens': locationTokens,
        'amudTokens': amudTokens,
      },
      cancellable: true,
      searchScope: searchScope,
      searchEpoch: searchEpoch,
    );
    return res == null ? null : Map<String, dynamic>.from(res as Map);
  }

  /// תוכן העניינים וה-AltToc של כמה ספרים בבקשה אחת, בסדר [books]. ה-worker
  /// עונה לבקשות אחרות ובודק ביטול בין ספר לספר.
  Future<List<TocBatchResult>> getTocForBooks(
    List<TocBatchRequest> books, {
    int searchScope = 0,
    int? searchEpoch,
  }) async {
    final res = await _request(
      'tocBatch',
      {
        'books': [
          for (final b in books)
            {
              'bookId': b.bookId,
              'bookTitle': b.bookTitle,
              'queryTokens': b.queryTokens,
              'fallbackTokens': b.fallbackTokens,
              'altTocTokens': b.altTocTokens,
              'responsaUnitAlias': b.responsaUnitAlias,
            },
        ],
      },
      cancellable: true,
      searchScope: searchScope,
      searchEpoch: searchEpoch,
    );
    return [
      for (final item in res as List)
        (
          toc: _castRows((item as Map)['toc']),
          altToc: _castRows(item['altToc']),
        ),
    ];
  }

  Future<List<Map<String, dynamic>>> getAllAltTocFlat() async {
    final res = await _request('allAltTocFlat', const {});
    return _castRows(res);
  }

  /// מסנן את קאש ה-AltToc השטוח **בתוך ה-worker** ומחזיר רק את מה שהדירוג
  /// יכול להציג ([selectGlobalAltTocMatches]) — הקאש לא חוצה את גבול ה-isolate.
  Future<List<Map<String, dynamic>>> searchAltTocFlat(
    GlobalAltTocRequest request, {
    int searchScope = 0,
    int? searchEpoch,
  }) async {
    // הטבלה נשלחת רק כשתוכנה התחלף (כל repository בונה עותק משלו); worker
    // שאין לו אותה (בקשה שבוטלה בתור) מדווח, והיא נשלחת שוב.
    final sent = _sentBookRanks;
    final send =
        sent == null ||
        !identical(request.bookRanks, sent) &&
            !mapEquals(request.bookRanks, sent);
    if (send) {
      _sentBookRanks = request.bookRanks;
      _bookRanksVersion++;
    }
    final res = await _request(
      'searchAltTocFlat',
      {
        ...request.encode(includeBookRanks: send),
        'bookRanksVersion': _bookRanksVersion,
      },
      cancellable: true,
      searchScope: searchScope,
      searchEpoch: searchEpoch,
    );
    final reply = res as Map;
    if (reply['bookRanksMissing'] == true) _sentBookRanks = null;
    return _castRows(reply['rows']);
  }

  Map<int, ({String title, FindRefBookRank rank})>? _sentBookRanks;
  int _bookRanksVersion = 0;

  /// בונה מראש את קאש ה-AltToc השטוח בתוך ה-worker, כדי שהחיפוש הראשון
  /// לא ישלם את המחיר. רץ בנתיב הרקע במקטעים, כך שאינו מעכב בקשות אחרות.
  Future<void> prewarmAltTocFlat() async {
    await _request('prewarmAltTocFlat', const {}, background: true);
  }

  /// מזהי הספרים שיש להם מבנה AltToc — מאפשר לדלג על שאילתות AltToc
  /// עבור ~95% מהספרים שאין להם כזה.
  Future<List<int>?> getAltStructureBookIds({
    int searchScope = 0,
    int? searchEpoch,
  }) async {
    final res = await _request(
      'altBookIds',
      const {},
      cancellable: searchEpoch != null,
      searchScope: searchScope,
      searchEpoch: searchEpoch,
    );
    if (res == null) return null;
    return (res as List).cast<int>();
  }

  /// פותר מפתח הפניה קנוני מול אינדקס `line_ref` עבור כל הספרים המועמדים
  /// בשאילתה מאוגדת אחת. מפתח התוצאה הוא ה-bookId.
  Future<Map<int, ({int lineIndex, int lineId, String? heRef})>>
  resolveLineRefs(
    List<int> bookIds,
    String refKey, {
    int searchScope = 0,
    int? searchEpoch,
  }) async {
    final res = await _request(
      'lineRefs',
      {
        'bookIds': bookIds,
        'refKey': refKey,
      },
      cancellable: true,
      searchScope: searchScope,
      searchEpoch: searchEpoch,
    );
    return {
      for (final row in _castRows(res))
        row['bookId'] as int: (
          lineIndex: row['lineIndex'] as int,
          lineId: row['lineId'] as int,
          heRef: row['heRef'] as String?,
        ),
    };
  }

  /// דיבורי-המתחיל שתחילתם [prefix] בספרים המועמדים (`line_dh`).
  /// [containsBookIds] הוא מסלול הנסיגה של "מכיל", ראה
  /// [SeforimRepository.resolveDibburimInBooks].
  Future<List<Map<String, dynamic>>> resolveDibburim(
    List<int> bookIds,
    String prefix, {
    List<int> containsBookIds = const [],
    Map<int, DibburLocation> locations = const {},
    int searchScope = 0,
    int? searchEpoch,
  }) async {
    final res = await _request(
      'dibburim',
      {
        'bookIds': bookIds,
        'prefix': prefix,
        'containsBookIds': containsBookIds,
        'locations': locations,
      },
      cancellable: true,
      searchScope: searchScope,
      searchEpoch: searchEpoch,
    );
    return _castRows(res);
  }

  /// פותר מפתח חלקי ([buildPartialRefKey]) — כמה מועמדים לספר, אחד לכל חלק.
  Future<Map<int, List<({int lineIndex, int lineId, String? heRef})>>>
  resolvePartialLineRefs(
    List<int> bookIds,
    String partialKey, {
    int searchScope = 0,
    int? searchEpoch,
  }) async {
    final res = await _request(
      'partialLineRefs',
      {'bookIds': bookIds, 'refKey': partialKey},
      cancellable: true,
      searchScope: searchScope,
      searchEpoch: searchEpoch,
    );
    final resolved =
        <int, List<({int lineIndex, int lineId, String? heRef})>>{};
    for (final row in _castRows(res)) {
      (resolved[row['bookId'] as int] ??= []).add((
        lineIndex: row['lineIndex'] as int,
        lineId: row['lineId'] as int,
        heRef: row['heRef'] as String?,
      ));
    }
    return resolved;
  }

  Future<List<Map<String, dynamic>>> getCommentatorRows({
    required int bookId,
    required String bookTitle,
    required int sourceLineId,
    required int startLineIndex,
    required int level,
    required bool isAltToc,
    required bool isSourceLine,
    int searchScope = 0,
    int? searchEpoch,
  }) async {
    final res = await _request(
      'commentators',
      {
        'bookId': bookId,
        'bookTitle': bookTitle,
        'sourceLineId': sourceLineId,
        'startLineIndex': startLineIndex,
        'level': level,
        'isAltToc': isAltToc,
        'isSourceLine': isSourceLine,
      },
      cancellable: true,
      searchScope: searchScope,
      searchEpoch: searchEpoch,
    );
    return _castRows(res);
  }

  /// דורות המפרשים לפי שמם, בסדר [bookTitles] — בקשה אחת לכל הרשימה.
  /// הזיהוי מול ה-DB נעשה ב-isolate וחוזר כ-`order`.
  Future<List<CommentaryEra>> getBookEras(
    List<String> bookTitles, {
    int searchScope = 0,
    int? searchEpoch,
  }) async {
    final orders = await _request(
      'eras',
      {'bookTitles': bookTitles},
      cancellable: true,
      searchScope: searchScope,
      searchEpoch: searchEpoch,
    );
    return [
      for (final order in (orders as List).cast<int>())
        CommentaryEra.values.firstWhere(
          (e) => e.order == order,
          orElse: () => CommentaryEra.other,
        ),
    ];
  }

  // ── Shared seforim.db queries (צרכנים מחוץ ל"איתור מקורות") ────────────────

  /// כל הספרים המקומיים בהקרנה רזה (id/title/filePath/fileType/categoryId/
  /// orderIndex) — סריקת טבלת `book` המלאה מקפיאה את ה-UI על ספרייה גדולה.
  Future<List<Map<String, dynamic>>> getAllLocalBooksSlim() async {
    final res = await _request('allLocalBooksSlim', const {});
    return _castRows(res);
  }

  /// כל טבלת `book_base_text` (ספר → ספרי הבסיס שלו, עם כותרותיהם).
  Future<List<Map<String, dynamic>>> getBookBaseTexts() async {
    final res = await _request('bookBaseTexts', const {});
    return _castRows(res);
  }

  Future<Map<int, CollectiveWork>>? _collectiveWorks;

  /// זהות חיבורים, נטענת רק כאשר תקרת ה-TOC מחייבת בחירה בין ספרים.
  Future<Map<int, CollectiveWork>> getBookCollectiveWorks() async {
    final request = _collectiveWorks ??= _request(
      'bookCollectiveWorks',
      const {},
    ).then((result) => (result as Map).cast<int, CollectiveWork>());
    try {
      final works = await request;
      if (!identical(_collectiveWorks, request)) {
        throw const FindRefQueryCancelled();
      }
      return works;
    } catch (_) {
      if (identical(_collectiveWorks, request)) _collectiveWorks = null;
      rethrow;
    }
  }

  /// שולף ומכין את קאש הכינויים כולו ב-worker, בלי לממש עשרות אלפי שורות
  /// SQLite על ה-UI isolate.
  Future<AcronymCacheData> getBookAcronymCache() async {
    final raw = (await _request('bookAcronymCache', const {}) as Map)
        .cast<String, Object?>();
    return AcronymCacheData(
      acronymsByBookId: (raw['acronymsByBookId'] as Map)
          .cast<int, List<String>>(),
      titlesByBookId: (raw['titlesByBookId'] as Map).cast<int, String>(),
      bookIdsByBigram: (raw['bookIdsByBigram'] as Map).cast<int, List<int>>(),
      rowCount: raw['rowCount'] as int,
      quotedWordsByBookId: (raw['quotedWordsByBookId'] as Map)
          .cast<int, Set<String>>(),
      aliasRules: raw['aliasRules'] as BookAliasRules,
    );
  }

  /// ערכי ה-TOC של ספר מ-`seforim.db`. נשלחים כאובייקטים ולא כ-Map: העתקת
  /// אלפי Map ל-isolate הראשי חוסמת אותו פי 10 יותר (בית יוסף, 20 אלף ערכים).
  Future<List<TocEntry>> getBookTocEntries(int bookId) async {
    return await _request('bookToc', {'bookId': bookId}) as List<TocEntry>;
  }

  // ── Reset / lifecycle ───────────────────────────────────────────────────────

  /// מאפס את חיבור ה-DB והקאשים בתוך ה-isolate (בעת רענון/החלפת ספרייה).
  /// no-op אם ה-isolate עדיין לא נוצר. fire-and-forget — מסלול הרענון אינו
  /// צריך להמתין לסיום.
  static void resetIfRunning() {
    // נלכד את הנתיב **עכשיו** (לאחר שהספרייה כבר הוחלפה) כדי שגם reset שמתעכב
    // עד סיום spawn ישתמש בנתיב החדש.
    final dbPath = DatabaseConstants.getDatabasePath();
    final service = _instance;
    if (service != null && !service._disposed) {
      service._collectiveWorks = null;
      service._request('reset', {'dbPath': dbPath}).ignore();
      return;
    }
    // ה-isolate עדיין באמצע spawn (_instance עוד null): מסמנים reset ממתין.
    // הוא יישלח כפקודה הראשונה ברגע שה-isolate מוכן (ב-[instance]), לפני כל
    // חיפוש שכבר ממתין על אותו spawn-future — כך ה-worker לא יעבד אפילו
    // שאילתה אחת מול נתיב ה-DB הישן שנלכד ב-spawn.
    if (_spawnFuture != null) {
      _pendingResetPath = dbPath;
    }
  }

  /// תקרת המתנה לפקודות ההשהיה/השחרור. worker תקוע אינו זורק, ולכן בלי
  /// תקרה `closeForExternalWrite` (מחוץ ל-try של העדכון) היה חוסם לנצח.
  @visibleForTesting
  static Duration lifecycleCommandTimeout = const Duration(seconds: 10);

  /// משחרר את חיבור ה-RO של ה-worker לפני שכתיבה חיצונית מחליפה את קובץ
  /// ה-DB, ומונע פתיחה מחדש עד [resumeAfterExternalWrite].
  ///
  /// מחזיר האם שחרור ה-handle **אומת**. `false` פירושו שהחיבור עשוי להיות
  /// עוד פתוח, ולכן מחיקה/החלפה של קובץ ה-DB עלולה להיכשל.
  static Future<bool> suspendForExternalWrite() async {
    _suspendedForExternalWrite = true;
    final service = _instance;
    // אין מופע: אין חיבור פתוח, וה-spawn הבא יקבל את ההשהיה כפקודה ראשונה.
    if (service == null || service._disposed) return true;
    service._collectiveWorks = null;
    final request = service._request('suspend', const {});
    try {
      final released = await request.timeout(lifecycleCommandTimeout);
      if (released == true) return true;
      debugPrint(
        '[FindRef isolate] suspend: close failed in worker — '
        'DB handle may still be open',
      );
      return false;
    } on TimeoutException {
      // תשובה מאוחרת לא תיפול כשגיאה לא-מטופלת.
      request.ignore();
      debugPrint(
        '[FindRef isolate] suspend timed out — DB handle may still be open',
      );
      return false;
    } catch (e) {
      // ללא אישור מה-worker אין ודאות שה-handle כבר שוחרר.
      debugPrint(
        '[FindRef isolate] suspend failed ($e) — DB handle may still be open',
      );
      return false;
    }
  }

  /// מתיר ל-worker לפתוח מחדש חיבור, על נתיב ה-DB המעודכן.
  static Future<void> resumeAfterExternalWrite() async {
    _suspendedForExternalWrite = false;
    final service = _instance;
    if (service == null || service._disposed) return;
    final request = service._request('resume', {
      'dbPath': DatabaseConstants.getDatabasePath(),
    });
    try {
      await request.timeout(lifecycleCommandTimeout);
    } on TimeoutException {
      request.ignore();
      debugPrint('[FindRef isolate] resume timed out');
    } catch (e) {
      debugPrint('[FindRef isolate] resume failed: $e');
    }
  }

  static void cancelSearchScopeIfRunning(int scope, int epoch) {
    final service = _instance;
    if (service != null && !service._disposed) {
      service._cancelSearchScope(scope, epoch);
    } else if (_spawnFuture != null) {
      _pendingSearchEpochs[scope] = epoch;
    }
  }

  /// Called after the repository has invalidated its generation. All requests
  /// already sent precede this message on the same port, so their cancellation
  /// is processed before the worker forgets the scope's watermark.
  static void releaseSearchScope(int scope) {
    _pendingSearchEpochs.remove(scope);
    final service = _instance;
    if (service == null || service._disposed) return;
    service._commandPort?.send({'method': 'releaseScope', 'scope': scope});
  }

  /// בדיקות בלבד — סוגר את ה-isolate ומשחרר את ה-singleton, כדי שקובץ בדיקה
  /// לא ישאיר worker חי אחרי סיומו.
  @visibleForTesting
  void disposeForTesting() => _tearDown();

  /// שולח בקשה ל-worker. [cancellable] מסמן אותה כשייכת למחזור חיפוש;
  /// ה-proxy מעביר [searchEpoch] שנלכד לפני await של ה-spawn, כך שבקשה
  /// ישנה לא תיחתום בטעות על המחזור החדש.
  /// בקשות שאינן שייכות לאיתור מקורות (קאש הספרים, TOC בפתיחת ספר) נשלחות
  /// בלי epoch ולעולם אינן מבוטלות. [background] — חימום שמטופל רק כשאין
  /// בקשה אחרת בתור.
  Future<dynamic> _request(
    String method,
    Map<String, Object?> args, {
    bool cancellable = false,
    int searchScope = 0,
    int? searchEpoch,
    bool background = false,
  }) async {
    if (_disposed) {
      throw StateError('FindRefDbIsolate was disposed');
    }
    if (!_readyCompleter.isCompleted) await _readyCompleter.future;
    final id = _nextId++;
    final completer = Completer<dynamic>();
    _pending[id] = completer;
    _commandPort!.send({
      'id': id,
      'method': method,
      'args': args,
      // בקריאות של repository ה-epoch נלכד בתחילת הפעולה ומועבר במפורש.
      // קריאות ישירות ממשיכות להשתמש ב-_epoch המקומי לצורך תאימות.
      if (cancellable) 'epoch': searchEpoch ?? _epoch,
      if (cancellable) 'scope': searchScope,
      if (background) 'lane': _backgroundLane,
    });
    return completer.future;
  }

  /// מקדם את מחזור השאילתות ומורה ל-worker לזרוק כל בקשה **ממתינה** של
  /// מחזורים קודמים. הבקשה שכבר רצה ב-worker מסתיימת (sqlite3 סינכרוני), אבל
  /// היא אחת — ולא עשרות שאילתות TOC של ההקלדה הקודמת.
  ///
  /// נקרא בתחילת כל חיפוש. בטוח לקריאה גם לפני ש-spawn הסתיים.
  void beginSearchEpoch() {
    _epoch++;
    _cancelSearchScope(0, _epoch);
  }

  void _cancelSearchScope(int scope, int epoch) {
    final port = _commandPort;
    if (port == null || _disposed) return;
    port.send({'method': 'cancel', 'scope': scope, 'epoch': epoch});
  }

  void _handleMessage(dynamic message) {
    if (message is SendPort) {
      _commandPort = message;
      if (!_readyCompleter.isCompleted) _readyCompleter.complete();
      return;
    }
    if (message is! Map) return;
    final id = message['id'] as int?;
    if (id == null) return;
    final completer = _pending.remove(id);
    if (completer == null || completer.isCompleted) return;
    if (message['cancelled'] == true) {
      completer.completeError(const FindRefQueryCancelled());
    } else if (message.containsKey('error')) {
      completer.completeError(StateError(message['error'].toString()));
    } else {
      completer.complete(message['result']);
    }
  }

  void _handleWorkerError(dynamic message) {
    _failAllPending(StateError('find_ref DB isolate error: $message'));
    if (kReleaseMode) {
      ErrorLogFile.appendInBackground(
        title: 'FindRef DB Isolate Error',
        error: message?.toString() ?? 'unknown',
        stackTrace: StackTrace.current,
        details: const {'Service': 'FindRefDbIsolate'},
      );
    }
    _tearDown();
  }

  void _handleWorkerExit(dynamic _) {
    if (_disposed) return;
    _failAllPending(StateError('find_ref DB isolate exited unexpectedly'));
    _tearDown();
  }

  /// מסיים את כל הבקשות הממתינות בשגיאה — כדי שלא ייתקעו לנצח אם ה-isolate נפל.
  void _failAllPending(Object error) {
    if (!_readyCompleter.isCompleted) _readyCompleter.completeError(error);
    final pending = List<Completer<dynamic>>.from(_pending.values);
    _pending.clear();
    for (final c in pending) {
      if (!c.isCompleted) c.completeError(error);
    }
  }

  /// מנקה את המשאבים ומשחרר את ה-singleton, כך שהקריאה הבאה תיצור isolate חדש.
  void _tearDown() {
    if (_disposed) return;
    _disposed = true;
    _messagesSub.cancel();
    _errorSub.cancel();
    _exitSub.cancel();
    _receivePort.close();
    _errorPort.close();
    _exitPort.close();
    // ניתוק ה-finalizer של SQLite חייב להסתיים לפני עצירת ה-isolate.
    _isolate?.kill(priority: Isolate.beforeNextEvent);
    if (identical(_instance, this)) _instance = null;
  }

  static List<Map<String, dynamic>> _castRows(dynamic res) => (res as List)
      .map((e) => (e as Map).cast<String, dynamic>())
      .toList(growable: false);
}

const String _backgroundLane = 'background';

/// ההתאמות ל-[queryTokens] ב-[index], בסדר הקאש — בדיוק [altTocFlatMatches]
/// על טוקני כל ערך. הסינונים המוקדמים (מסכה, טוקנים לפי טקסט, מספר הדף)
/// הם תנאים הכרחיים שלו, כך שהטוקנים נבנים רק לערכים שעשויים להתאים.
List<int> matchAltTocFlatIndex(
  AltTocFlatIndex index,
  List<String> query, {
  int? maxRefTokens,
}) {
  final queryTokens = altTocParashaQueryTokens(query);
  List<int> match(List<String> tokens) {
    // הסינון המוקדם משותף לשני הכתיבים.
    List<int>? candidates;
    return altTocFlatMatchesAll(
      (variants) => _matchAltTocFlatIndex(
        index,
        tokens,
        maxRefTokens: maxRefTokens,
        variants: variants,
        candidates: candidates,
        onCandidates: (found) => candidates = found,
      ),
    );
  }

  return index.hasChapterNumbers
      ? altTocFlatMatchChapter(queryTokens, match)
      : match(queryTokens);
}

List<int> _matchAltTocFlatIndex(
  AltTocFlatIndex index,
  List<String> queryTokens, {
  required int? maxRefTokens,
  required bool variants,
  required List<int>? candidates,
  required void Function(List<int>) onCandidates,
}) {
  final dafCitation = parseDafCitationFromDafToken(queryTokens);
  final volumeDaf = parseVolumeDafCitation(queryTokens, dafCitation);
  // אחרי "דף" הכתיבים נבדקים מיקומית; "דף" עצמו חייב להופיע בנתיב.
  final required = dafCitation == null
      ? queryTokens.toSet().toList()
      : {...queryTokens.takeWhile((t) => t != 'דף'), 'דף'}.toList();
  final words = [
    for (final token in required) AltTocQueryWord(token, variants: variants),
  ];
  final queryMask = altTocTokenMask(required);
  final hostTitles = maxRefTokens == null;
  // לכל ספר: ביטי מילות השאילתה ששמו עשוי לספק; null כשאף ספר אינו מספק.
  final titleMasks = hostTitles
      ? _titleQueryMasks(
          index,
          altTocTokenMask(
            words.where((w) => w.canComeFromTitle).map((w) => w.text),
          ),
        )
      : null;
  final hostWords = hostTitles
      ? List<Set<String>?>.filled(index.bookCount, null)
      : null;
  Set<String> hostWordsOf(int book) =>
      hostWords![book] ??= altTocHostTitleWords(
        queryTokens,
        index.bookTitleTokensAt(book),
        variants: variants,
      );
  final dafNumber = dafCitation == null
      ? null
      : hebrewTokenAlternatives(dafCitation.number);
  final dafSlots = dafNumber == null
      ? null
      : Uint8List.fromList([
          for (final token in index.dafTokens)
            dafNumber.contains(token) ? 1 : 0,
        ]);
  bool dafMatches(int i) {
    final slot = index.dafNumberSlotOf(i);
    return slot >= 0 && dafSlots![slot] == 1;
  }

  // לכל טקסט (בעצלתיים): אילו מהטוקנים הנדרשים מופיעים בו. ערך מתאים רק
  // כשהשרשרת שלו מכסה את כולם, או את השאר משם הספר המארח.
  final textBits = required.length > 30
      ? null
      : (Int32List(index.textCount)..fillRange(0, index.textCount, -1));
  final allBits = (1 << required.length) - 1;
  var wordBits = 0;
  for (var k = 0; k < words.length; k++) {
    if (words[k].isWord) wordBits |= 1 << k;
  }

  int bitsOf(int slot) {
    final known = textBits![slot];
    if (known >= 0) return known;
    final tokens = index.textTokensAt(slot);
    var bits = 0;
    for (var k = 0; k < words.length; k++) {
      if (words[k].inTokens(tokens)) bits |= 1 << k;
    }
    return textBits[slot] = bits;
  }

  final titleBits = hostTitles && textBits != null
      ? (Int32List(index.bookCount)..fillRange(0, index.bookCount, -1))
      : null;
  int titleBitsOf(int book) {
    final known = titleBits![book];
    if (known >= 0) return known;
    final named = hostWordsOf(book);
    var bits = 0;
    for (var k = 0; k < required.length; k++) {
      if (named.contains(required[k])) bits |= 1 << k;
    }
    return titleBits[book] = bits;
  }

  // לערכים אחים בסדר הקאש יש אותה מסכת אבות.
  var lastParent = -1;
  var lastParentBits = 0;
  bool coversRequired(int i) {
    var bits = bitsOf(index.textSlotOf(i));
    if (bits != allBits) {
      final parent = index.parentOf(i);
      if (parent != lastParent) {
        lastParent = parent;
        lastParentBits = 0;
        for (var j = parent; j >= 0; j = index.parentOf(j)) {
          lastParentBits |= bitsOf(index.textSlotOf(j));
        }
      }
      bits |= lastParentBits;
    }
    if (bits == allBits) {
      return !variants ||
          altTocExpandedDafMatches(index.refTokensOf(i), queryTokens);
    }
    if (titleBits == null ||
        !altTocHostTitleMayComplete(
          pathCovered: _bitCount(bits),
          pathCoversWord: bits & wordBits != 0,
        )) {
      return false;
    }
    final missing = allBits & ~bits;
    return titleBitsOf(index.bookSlotOf(i)) & missing == missing &&
        altTocExpandedDafMatches(index.refTokensOf(i), queryTokens);
  }

  Set<String> hostTitleWordsOf(int i) =>
      hostTitles ? hostWordsOf(index.bookSlotOf(i)) : const {};

  final masks = index.refMasks;
  final pool =
      candidates ??
      [
        for (var i = 0; i < masks.length; i++)
          if ((masks[i] & queryMask == queryMask ||
                  titleMasks != null &&
                      (masks[i] | titleMasks[index.bookSlotOf(i)]) &
                              queryMask ==
                          queryMask) &&
              (maxRefTokens == null ||
                  index.refTokenCountOf(i) <= maxRefTokens) &&
              (dafSlots == null || dafMatches(i)))
            i,
      ];
  onCandidates(pool);
  return [
    for (final i in pool)
      if ((textBits == null || coversRequired(i)) &&
          // בלי ציון דף הכיסוי הוא בדיוק בדיקת הטוקנים של altTocFlatMatches.
          (textBits != null && dafCitation == null && volumeDaf == null ||
              altTocFlatMatches(
                index.refTokensOf(i),
                queryTokens,
                maxRefTokens: maxRefTokens,
                dafCitation: dafCitation,
                volumeDaf: volumeDaf,
                hostTitleWords: hostTitleWordsOf(i),
                hostTitleTokens: volumeDaf != null && hostTitles
                    ? index.bookTitleTokensAt(index.bookSlotOf(i))
                    : const [],
                variants: variants,
              )))
        i,
  ];
}

Int64List? _titleQueryMasks(AltTocFlatIndex index, int wordMask) {
  if (wordMask == 0) return null;
  final titles = index.bookTitleMasks;
  final masks = Int64List(titles.length);
  var any = false;
  for (var b = 0; b < titles.length; b++) {
    masks[b] = titles[b] & wordMask;
    if (masks[b] != 0) any = true;
  }
  return any ? masks : null;
}

int _bitCount(int bits) {
  var count = 0;
  for (var b = bits; b != 0; b &= b - 1) {
    count++;
  }
  return count;
}

/// [qualifyAltTocReference] של [AltTocFlatIndex.referenceOf] בשרשור אחד
/// לערך: נתיבי האבות נשמרים, גם עם שם הספר.
class AltTocQualifiedReferences {
  AltTocQualifiedReferences(this.index);

  final AltTocFlatIndex index;
  final Map<int, String> _paths = {};
  final Map<int, String> _prefixes = {};

  String _pathOf(int i) {
    final cached = _paths[i];
    if (cached != null) return cached;
    final parent = index.parentOf(i);
    final parentPath = parent < 0 ? '' : _pathOf(parent);
    final text = index.textOf(i);
    return _paths[i] = parentPath.isEmpty ? text : '$parentPath $text';
  }

  String of(int i) {
    final title = index.bookOf(i).title;
    final parent = index.parentOf(i);
    final text = index.textOf(i);
    if (parent < 0 || text.isEmpty || title.isEmpty) {
      final parentPath = parent < 0 ? '' : _pathOf(parent);
      final reference = text.isEmpty
          ? parentPath
          : parentPath.isEmpty
          ? text
          : '$parentPath $text';
      return qualifyAltTocReference(title, reference);
    }
    final prefix = _prefixes[parent];
    if (prefix != null) return '$prefix $text';
    final parentPath = _pathOf(parent);
    if (parentPath.isEmpty) return qualifyAltTocReference(title, text);
    final startsWithTitle = _startsWithTitle(parentPath, text, title);
    final qualified = startsWithTitle ? parentPath : '$title $parentPath';
    // כשנתיב ההורה אינו קצר משם הספר, ההכרעה אינה תלויה בטקסט של הילד.
    if (parentPath.length >= title.length) _prefixes[parent] = qualified;
    return '$qualified $text';
  }

  /// האם "$parentPath $text" הוא [title] או מתחיל ב-"$title " — אז
  /// [qualifyAltTocReference] לא מצרף את שם הספר.
  static bool _startsWithTitle(String parentPath, String text, String title) {
    final length = parentPath.length + 1 + text.length;
    if (length < title.length) return false;
    int unitAt(int i) => i < parentPath.length
        ? parentPath.codeUnitAt(i)
        : i == parentPath.length
        ? 0x20
        : text.codeUnitAt(i - parentPath.length - 1);
    if (length > title.length && unitAt(title.length) != 0x20) return false;
    for (var i = 0; i < title.length; i++) {
      if (unitAt(i) != title.codeUnitAt(i)) return false;
    }
    return true;
  }
}

/// בקשה בתור ה-worker.
class _Job {
  _Job(this.id, this.method, this.args, this.epoch, this.scope);

  final int id;
  final String method;
  final Map<String, Object?> args;
  final int? epoch;
  final int scope;

  /// ביטול שנקבע על הבקשה עצמה, כדי ששחרור ה-scope (שמוחק את סימן הביטול
  /// שלו) לא יחזיר לחיים עבודה שכבר בוטלה.
  bool cancelled = false;

  /// מצב אצוות TOC: מתקדמת ספר אחד בכל סבב וחוזרת לסוף התור, כך שבקשות
  /// שהגיעו בינתיים (פתיחת ספר, חיפוש) נענות בין ספר לספר.
  _TocBatchProgress? tocBatch;
}

class _TocBatchProgress {
  _TocBatchProgress(this.repository);

  final SeforimRepository? repository;
  final List<Map<String, Object?>> out = [];
}

// ── Worker bootstrap & entry point ──────────────────────────────────────────

class _Bootstrap {
  final SendPort mainSendPort;
  final Map<String, Map<String, String>> queryCache;
  final String dbPath;
  final ({int chunkSize, Duration phaseDelay, Duration normalizeDelay})?
  altTocTuning;
  final Duration? tocBatchBookDelay;

  const _Bootstrap({
    required this.mainSendPort,
    required this.queryCache,
    required this.dbPath,
    required this.altTocTuning,
    required this.tocBatchBookDelay,
  });
}

void _workerMain(_Bootstrap bootstrap) {
  // אין גישה ל-rootBundle ב-isolate — נזרע את ה-QueryLoader מה-snapshot.
  QueryLoader.seedCache(bootstrap.queryCache);

  final receivePort = ReceivePort();
  bootstrap.mainSendPort.send(receivePort.sendPort);

  // נפתח read-only — SqliteDataProvider על ה-main כבר נרמל את היומן ל-DELETE,
  // כך שפתיחת RO בטוחה. החיבור נוצר עצל בבקשה הראשונה.
  var dbPath = bootstrap.dbPath;
  SeforimRepository? repository;
  var suspended = false;

  // קאש AltToc שטוח — נבנה פעם אחת ב-worker ומשרת את searchAltTocFlat.
  // חי עד reset (רענון/החלפת ספרייה).
  AltTocFlatIndex? altTocFlatCache;
  AltTocFlatIndexBuild? altTocBuild;

  // דירוג הספרים מ-main (ראו GlobalAltTocRequest.bookRanks); אינו נגזר מהמסד
  // ולכן שורד reset — ספרייה חדשה מביאה טבלה חדשה.
  Map<int, ({String title, FindRefBookRank rank})> bookRanks = const {};
  int? bookRanksVersion;

  Future<SeforimRepository?> ensureRepo() async {
    if (suspended) return null;
    if (repository != null) return repository;
    try {
      final db = MyDatabase.withPath(dbPath, readOnly: true, official: true);
      final repo = SeforimRepository(db);
      await repo.ensureInitialized();
      repository = repo;
      return repo;
    } catch (e) {
      // כשל פתיחה (DB חסר/נעול רגעית) — null; כל פקודה מחזירה ברירת מחדל או זורקת.
      debugPrint('[FindRef isolate] DB open failed for $dbPath: $e');
      return null;
    }
  }

  /// מקטע אחד של בניית הקאש, משותף לחימום ולחיפוש שממתין לו. מחזיר את
  /// הקאש כשהוא מוכן, ריק כשאין מסד, ו-null כשנותרו מקטעים.
  Future<AltTocFlatIndex?> advanceAltTocBuild() async {
    final cached = altTocFlatCache;
    if (cached != null) return cached;
    var build = altTocBuild;
    if (build == null) {
      final repo = await ensureRepo();
      if (repo == null) return AltTocFlatIndex.empty;
      final chunk = bootstrap.altTocTuning?.chunkSize;
      build = altTocBuild = chunk == null
          ? repo.beginAltTocFlatIndex()
          : repo.beginAltTocFlatIndex(
              rowsPerStep: chunk,
              textsPerStep: chunk,
              linesPerStep: chunk,
            );
    }
    final repo = repository;
    final tuning = bootstrap.altTocTuning;
    final delay = build.isNormalizing
        ? tuning?.normalizeDelay
        : tuning?.phaseDelay;
    final done = await build.step();
    if (delay != null && delay > Duration.zero) await Future.delayed(delay);
    // reset באמצע ההשהיה: הבנייה הזו כבר נזרקה.
    if (!identical(altTocBuild, build) || !done) return null;
    altTocBuild = null;
    final index = build.index;
    repo?.attachAltTocIndex(index);
    return altTocFlatCache = index;
  }

  // עיבוד סדרתי: בקשות מקבילות היו פותחות כמה חיבורים, ו-reset היה סוגר חיבור
  // באמצע שאילתה. הרקע (חימום) מתקדם מקטע אחד בכל סבב, רק כשהתור הראשי ריק.
  final queue = <_Job>[];
  _Job? running;
  final backgroundQueue = <Map<String, Object?>>[];
  var draining = false;

  // בקשות שנשלחו עם `epoch` קטן מזה נזרקות מהתור. הבקשה שכבר רצה אינה
  // ניתנת לקטיעה — sqlite3 סינכרוני.
  final minEpochByScope = <int, int>{};

  bool isStale(_Job job) {
    final epoch = job.epoch;
    return job.cancelled ||
        epoch != null && epoch < (minEpochByScope[job.scope] ?? 0);
  }

  void reply(int id, {Object? result, String? error, bool cancelled = false}) {
    bootstrap.mainSendPort.send({
      'id': id,
      'error': ?error,
      if (cancelled) 'cancelled': true,
      if (error == null && !cancelled) 'result': result,
    });
  }

  // reset/השהיה באמצע חימום: הבנייה החלקית נזרקת והממתינים לה משוחררים.
  void dropAltTocCache() {
    altTocFlatCache = null;
    altTocBuild = null;
    for (final message in backgroundQueue) {
      reply(message['id'] as int);
    }
    backgroundQueue.clear();
  }

  Future<Object?> dispatch(String method, Map<String, Object?> args) async {
    switch (method) {
      case 'reset':
        repository?.database.close();
        repository = null;
        dropAltTocCache();
        final newPath = args['dbPath'] as String?;
        if (newPath != null && newPath.isNotEmpty) dbPath = newPath;
        return null;
      case 'suspend':
        // הדגל והאיפוס קודמים ל-close: גם אם הסגירה זורקת, ensureRepo לא
        // יחזיר את החיבור הישן ולא ייצור handle נוסף.
        suspended = true;
        dropAltTocCache();
        final closing = repository;
        repository = null;
        try {
          closing?.database.close();
          return true;
        } catch (e) {
          // מוחזר false כדי שהקורא לא ידווח על שחרור שלא אומת.
          debugPrint('[FindRef isolate] close during suspend failed: $e');
          return false;
        }
      case 'resume':
        suspended = false;
        final resumePath = args['dbPath'] as String?;
        if (resumePath != null && resumePath.isNotEmpty) dbPath = resumePath;
        return null;
      case 'toc':
        final repo = await ensureRepo();
        if (repo == null) return const <Map<String, dynamic>>[];
        return repo.getTocEntriesForReference(
          args['bookId'] as int,
          args['bookTitle'] as String,
          queryTokens: (args['queryTokens'] as List?)?.cast<String>(),
        );
      case 'soleTocLocation':
        final repo = await ensureRepo();
        if (repo == null) return null;
        return repo.getSoleTocLocation(
          args['bookId'] as int,
          args['bookTitle'] as String,
          (args['locationTokens'] as List).cast<String>(),
          amudTokens: args['amudTokens'] as int,
        );
      case 'altToc':
        final repo = await ensureRepo();
        if (repo == null) return const <Map<String, dynamic>>[];
        return repo.getAltTocEntriesForReference(
          args['bookId'] as int,
          args['bookTitle'] as String,
          queryTokens: (args['queryTokens'] as List?)?.cast<String>(),
        );
      case 'allLocalBooksSlim':
        final repo = await ensureRepo();
        if (repo == null) {
          throw StateError('seforim.db unavailable for allLocalBooksSlim');
        }
        return repo.database.bookDao.selectAllLocalBooksSlim();
      case 'bookBaseTexts':
        final repo = await ensureRepo();
        if (repo == null) {
          throw StateError('seforim.db unavailable for bookBaseTexts');
        }
        return repo.loadBookBaseTexts();
      case 'bookCollectiveWorks':
        final repo = await ensureRepo();
        if (repo == null) {
          throw StateError('seforim.db unavailable for bookCollectiveWorks');
        }
        final capabilities = await repo.database.capabilities;
        if (!capabilities.hasAuthors ||
            !capabilities.hasColumn('book', 'collectiveTitleHe') ||
            !capabilities.hasColumn('book', 'sourceId')) {
          return const <int, CollectiveWork>{};
        }

        final db = await repo.database.database;
        final books =
            <int, ({String title, int sourceId, List<int> authors})>{};
        for (final row in db.select('''
          SELECT b.id, b.collectiveTitleHe, b.sourceId, ba.authorId
          FROM book b JOIN book_author ba ON ba.bookId = b.id
          WHERE b.collectiveTitleHe <> '' AND b.sourceId IS NOT NULL
          ORDER BY b.id, ba.authorId
        ''')) {
          final id = row['id'] as int;
          final title = row['collectiveTitleHe'] as String;
          final book = books.putIfAbsent(
            id,
            () => (title: title, sourceId: row['sourceId'] as int, authors: []),
          );
          book.authors.add(row['authorId'] as int);
        }
        return <int, CollectiveWork>{
          for (final entry in books.entries)
            entry.key: (
              title: entry.value.title,
              sourceId: entry.value.sourceId,
              authorIds: entry.value.authors.join(','),
            ),
        };
      case 'bookAcronymCache':
        final repo = await ensureRepo();
        if (repo == null) {
          throw StateError('seforim.db unavailable for bookAcronymCache');
        }
        final db = await repo.database.database;
        final capabilities = await repo.database.capabilities;
        final hasTitles = capabilities.hasColumn('book', 'title');
        final rows = capabilities.hasAcronyms
            ? db.select(
                hasTitles
                    ? 'SELECT a.bookId, a.term, b.title FROM book_acronym a '
                          'LEFT JOIN book b ON b.id = a.bookId ORDER BY a.bookId'
                    : 'SELECT bookId, term FROM book_acronym ORDER BY bookId',
              )
            : const <Map<String, Object?>>[];
        var aliasRules = capabilities.hasAliasRules
            ? BookAliasRules.fromSqlRows(
                db.select(
                  'SELECT id, kind, pattern, replacement FROM book_alias_rule',
                ),
              )
            : BookAliasRules.empty;
        var data = buildAcronymCacheData(
          rows.map(
            (row) => (row['bookId'] as int, (row['term'] as String?) ?? ''),
          ),
          normalizeForFindRefMatch,
        );
        final withCategories =
            aliasRules.hasCategoryRules &&
            hasTitles &&
            capabilities.hasCategoryClosure &&
            capabilities.hasColumn('book', 'categoryId') &&
            capabilities.hasColumn('book', 'isBaseBook');
        final books = [
          if (withCategories || (!aliasRules.isEmpty && hasTitles))
            for (final row in db.select(
              withCategories
                  ? 'SELECT b.id, b.title, CASE WHEN b.isBaseBook = 1 THEN '
                        '(SELECT r.title FROM category_closure cc '
                        'JOIN category r ON r.id = cc.ancestorId '
                        'WHERE cc.descendantId = b.categoryId '
                        'AND r.parentId IS NULL LIMIT 1) END AS root '
                        'FROM book b'
                  : 'SELECT id, title FROM book',
            ))
              if ((row['id'], row['title']) case (
                final int id,
                final String title,
              ))
                (
                  id: id,
                  title: title,
                  baseCategory: withCategories ? row['root'] as String? : null,
                ),
        ];
        if (withCategories) {
          data = withCategoryAliases(data, books, aliasRules);
        }
        if (!aliasRules.isEmpty && hasTitles) {
          aliasRules = aliasRules.withLegacyAliases().withCatalogBooks([
            for (final (:id, :title, baseCategory: _) in books)
              (title, data.acronymsByBookId[id]),
          ]);
        }
        final titlesByBookId = <int, String>{
          for (final row in rows)
            if ((row['bookId'], row['title']) case (
              final int id,
              final String title,
            ))
              id: title,
        };
        // ספר יסוד שכל כינוייו מכלל category אינו ב-book_acronym.
        if (withCategories) {
          for (final (:id, :title, baseCategory: _) in books) {
            if (data.acronymsByBookId.containsKey(id)) {
              titlesByBookId.putIfAbsent(id, () => title);
            }
          }
        }
        return {
          'acronymsByBookId': data.acronymsByBookId,
          'titlesByBookId': titlesByBookId,
          'bookIdsByBigram': data.bookIdsByBigram,
          'rowCount': data.rowCount,
          'quotedWordsByBookId': data.quotedWordsByBookId,
          'aliasRules': aliasRules,
        };
      case 'bookToc':
        final repo = await ensureRepo();
        if (repo == null) {
          throw StateError('seforim.db unavailable for bookToc');
        }
        return repo.database.tocDao.selectByBookId(args['bookId'] as int);
      case 'allAltTocFlat':
        final repo = await ensureRepo();
        if (repo == null) return const <Map<String, dynamic>>[];
        return repo.getAllAltTocFlatEntries();
      case 'searchAltTocFlat':
        // ה-drain מריץ את הבקשה רק אחרי שהקאש מוכן (ראו advanceAltTocBuild).
        final index = altTocFlatCache ?? AltTocFlatIndex.empty;
        final ranksVersion = args['bookRanksVersion'] as int;
        final ranksSent = args.containsKey('rankIds');
        final ranksMissing = !ranksSent && ranksVersion != bookRanksVersion;
        final request = GlobalAltTocRequest.decode(
          args,
          bookRanks: ranksMissing ? const {} : bookRanks,
        );
        if (ranksSent) {
          bookRanks = request.bookRanks;
          bookRanksVersion = ranksVersion;
        }
        final references = AltTocQualifiedReferences(index);
        final rows = [
          for (final i in selectGlobalAltTocMatches(
            matchAltTocFlatIndex(
              index,
              request.queryTokens,
              maxRefTokens: request.maxRefTokens,
            ),
            request: request,
            bookIdOf: (i) => index.bookOf(i).id,
            bookTitleOf: (i) => index.bookOf(i).title,
            orderIndexOf: (i) => index.bookOf(i).orderIndex,
            segmentOf: index.segmentOf,
            referenceOf: references.of,
          ))
            index.flatRowOf(i),
        ];
        return {'rows': rows, if (ranksMissing) 'bookRanksMissing': true};
      case 'altBookIds':
        final repo = await ensureRepo();
        if (repo == null) return null;
        return repo.getAltStructureBookIds();
      case 'lineRefs':
        final repo = await ensureRepo();
        if (repo == null) return const <Map<String, dynamic>>[];
        final resolved = await repo.resolveRefKeyInBooks(
          (args['bookIds'] as List).cast<int>(),
          args['refKey'] as String,
        );
        return [
          for (final entry in resolved.entries)
            {
              'bookId': entry.key,
              'lineIndex': entry.value.lineIndex,
              'lineId': entry.value.lineId,
              'heRef': entry.value.heRef,
            },
        ];
      case 'dibburim':
        final repo = await ensureRepo();
        if (repo == null) return const <Map<String, dynamic>>[];
        final found = await repo.resolveDibburimInBooks(
          (args['bookIds'] as List).cast<int>(),
          args['prefix'] as String,
          containsBookIds: (args['containsBookIds'] as List).cast<int>(),
          locations: (args['locations'] as Map).cast<int, DibburLocation>(),
        );
        return [
          for (final dibbur in found)
            {
              'bookId': dibbur.bookId,
              'lineIndex': dibbur.lineIndex,
              'lineId': dibbur.lineId,
              'display': dibbur.display,
              'heRef': dibbur.heRef,
            },
        ];
      case 'partialLineRefs':
        final repo = await ensureRepo();
        if (repo == null) return const <Map<String, dynamic>>[];
        final resolved = await repo.resolvePartialRefKeyInBooks(
          (args['bookIds'] as List).cast<int>(),
          args['refKey'] as String,
        );
        return [
          for (final candidates in resolved.values)
            for (final candidate in candidates)
              {
                'bookId': candidate.bookId,
                'lineIndex': candidate.lineIndex,
                'lineId': candidate.lineId,
                'heRef': candidate.heRef,
              },
        ];
      case 'commentators':
        final repo = await ensureRepo();
        if (repo == null) return const <Map<String, dynamic>>[];
        return repo.getCommentatorsForReference(
          bookId: args['bookId'] as int,
          bookTitle: args['bookTitle'] as String,
          sourceLineId: args['sourceLineId'] as int,
          startLineIndex: args['startLineIndex'] as int,
          level: args['level'] as int,
          isAltToc: args['isAltToc'] as bool,
          isSourceLine: args['isSourceLine'] as bool? ?? false,
        );
      case 'eras':
        final titles = (args['bookTitles'] as List).cast<String>();
        final repo = await ensureRepo();
        if (repo == null) {
          return [for (final _ in titles) CommentaryEra.other.order];
        }
        return [
          for (final title in titles)
            switch (await repo.getBookGenerationInfoByTitle(title)) {
              null => CommentaryEra.other.order,
              final info => CommentaryEra.fromHebrewName(
                info.generationName,
              ).order,
            },
        ];
      default:
        throw StateError('Unknown find_ref DB isolate method: $method');
    }
  }

  /// ספר אחד של אצוות TOC. מחזיר true כשהאצווה הושלמה.
  Future<bool> tocBatchStep(_Job job) async {
    final books = (job.args['books'] as List).cast<Map>();
    var progress = job.tocBatch;
    if (progress == null) {
      progress = job.tocBatch = _TocBatchProgress(await ensureRepo());
    } else {
      final delay = bootstrap.tocBatchBookDelay;
      if (delay != null) await Future<void>.delayed(delay);
      // reset/השהיה נכנסו בין הספרים: שאר האצווה היה נשלף ממסד אחר.
      if (!identical(repository, progress.repository)) {
        throw const FindRefQueryCancelled();
      }
    }
    if (progress.out.length >= books.length) return true;
    final repo = progress.repository;
    final book = books[progress.out.length];
    if (repo == null) {
      progress.out.add(const {'toc': [], 'altToc': []});
    } else {
      final bookId = book['bookId'] as int;
      final title = book['bookTitle'] as String;
      final fallback = (book['fallbackTokens'] as List?)?.cast<String>();
      final altTokens = (book['altTocTokens'] as List?)?.cast<String>();
      var toc = await repo.getTocEntriesForReference(
        bookId,
        title,
        queryTokens: (book['queryTokens'] as List).cast<String>(),
        responsaUnitAlias: book['responsaUnitAlias'] == true,
      );
      final tocFellBack = toc.isEmpty && fallback != null;
      if (tocFellBack) {
        toc = await repo.getTocEntriesForReference(
          bookId,
          title,
          queryTokens: fallback,
        );
      }
      var altToc = const <Map<String, dynamic>>[];
      for (final tokens in [
        altTokens,
        if (altTokens != null && tocFellBack) fallback,
      ]) {
        if (tokens == null || altToc.isNotEmpty) continue;
        altToc = await repo.getAltTocEntriesForReference(
          bookId,
          title,
          queryTokens: tokens,
        );
      }
      progress.out.add({'toc': toc, 'altToc': altToc});
    }
    return progress.out.length >= books.length;
  }

  Future<void> runBackgroundStep() async {
    final message = backgroundQueue.first;
    bool done;
    String? error;
    try {
      done = await advanceAltTocBuild() != null;
    } catch (e) {
      done = true;
      error = e.toString();
    }
    if (done && backgroundQueue.remove(message)) {
      reply(message['id'] as int, error: error);
    }
  }

  Future<void> drain() async {
    if (draining) return;
    draining = true;
    try {
      while (queue.isNotEmpty || backgroundQueue.isNotEmpty) {
        // חובה למסור את התור לתור-האירועים בין בקשה לבקשה: `await` על
        // dispatch מתוזמן כ-microtask, וכל עוד יש microtasks הודעות ה-
        // ReceivePort אינן נמסרות — פקודת 'cancel' הייתה מגיעה רק אחרי
        // שהתור התרוקן, כלומר בדיוק מתי שהיא כבר חסרת תועלת.
        await Future<void>.delayed(Duration.zero);
        if (queue.isEmpty) {
          if (backgroundQueue.isNotEmpty) await runBackgroundStep();
          continue;
        }
        final job = queue.removeAt(0);
        if (isStale(job)) {
          reply(job.id, cancelled: true);
          continue;
        }
        running = job;
        try {
          if (job.method == 'searchAltTocFlat' &&
              await advanceAltTocBuild() == null) {
            // הקאש נבנה במקטעים בתור הראשי: בקשות אחרות וביטולים נענים ביניהם.
            if (isStale(job)) {
              reply(job.id, cancelled: true);
            } else {
              queue.add(job);
            }
          } else if (job.method != 'tocBatch') {
            reply(job.id, result: await dispatch(job.method, job.args));
          } else if (await tocBatchStep(job)) {
            reply(job.id, result: job.tocBatch!.out);
          } else if (isStale(job)) {
            reply(job.id, cancelled: true);
          } else {
            queue.add(job);
          }
        } on FindRefQueryCancelled {
          reply(job.id, cancelled: true);
        } catch (e) {
          reply(job.id, error: e.toString());
        } finally {
          running = null;
        }
      }
    } finally {
      draining = false;
    }
  }

  receivePort.listen((dynamic message) {
    if (message is! Map) return;

    // 'cancel' מטופלת **מיד** ולא נכנסת לתור — אחרת היא הייתה ממתינה בדיוק
    // מאחורי העבודה שהיא באה לבטל.
    if (message['method'] == 'cancel') {
      final epoch = message['epoch'] as int? ?? 0;
      final scope = message['scope'] as int? ?? 0;
      if (epoch > (minEpochByScope[scope] ?? 0)) {
        minEpochByScope[scope] = epoch;
      }
      queue.removeWhere((queued) {
        if (queued.scope != scope || !isStale(queued)) return false;
        reply(queued.id, cancelled: true);
        return true;
      });
      return;
    }

    if (message['method'] == 'releaseScope') {
      final scope = message['scope'] as int;
      for (final job in [...queue, ?running]) {
        if (job.scope == scope && isStale(job)) job.cancelled = true;
      }
      minEpochByScope.remove(scope);
      return;
    }

    final id = message['id'] as int?;
    final method = message['method'] as String?;
    if (id == null || method == null) return;
    if (message['lane'] == _backgroundLane) {
      backgroundQueue.add({'id': id, 'method': method});
    } else {
      queue.add(
        _Job(
          id,
          method,
          (message['args'] as Map?)?.cast<String, Object?>() ?? const {},
          message['epoch'] as int?,
          message['scope'] as int? ?? 0,
        ),
      );
    }
    drain();
  });
}
