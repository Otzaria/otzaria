import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:otzaria/book_aliases/book_aliases.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/find_ref/repository/alt_toc_flat_entry.dart';
import 'package:otzaria/find_ref/repository/alt_toc_flat_match.dart';
import 'package:otzaria/find_ref/repository/find_ref_ranking.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/daos/line_dh_dao.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/models/toc_entry.dart';
import 'package:otzaria/migration/database/query_loader.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show normalizeForFindRefMatch;

export 'package:otzaria/find_ref/repository/alt_toc_flat_match.dart';

part 'find_ref_db_worker.dart';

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
