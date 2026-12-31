import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' show Random, max, min;

import 'package:flutter/foundation.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/book_aliases/book_aliases.dart';
import 'package:otzaria/data/cache/acronyms_cache.dart';
import 'package:otzaria/data/cache/books_cache.dart';
import 'package:otzaria/data/cache/generation_cache.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;
import 'package:otzaria/find_ref/book_name_match.dart';
import 'package:otzaria/find_ref/find_ref_preference_store.dart';
import 'package:otzaria/find_ref/repository/alt_toc_flat_entry.dart';
import 'package:otzaria/find_ref/repository/attached_find_ref_worker.dart';
import 'package:otzaria/find_ref/repository/db_commentator_entry.dart';
import 'package:otzaria/find_ref/repository/db_reference_result.dart';
import 'package:otzaria/find_ref/repository/find_ref_db_isolate.dart';
import 'package:otzaria/find_ref/repository/find_ref_ranking.dart';
import 'package:otzaria/find_ref/repository/find_ref_visibility.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/migration/database/daos/line_dh_dao.dart';
import 'package:otzaria/migration/database/db_capabilities.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/search/utils/foundational_book_classifier.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/utils/text/ref_key.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';

/// נזרקת כשמטמון הספרים של האיתור לא הצליח להיטען, ולכן אין במה לחפש.
/// בלעדיה חיפוש על מטמון ריק מחזיר רשימה ריקה — שאינה ניתנת להבחנה מ"הספר
/// לא קיים", והמשתמש מקבל "לא נמצא ספר" בזמן שהספרייה רק עוד לא נטענה.
class ReferenceLibraryNotReadyException implements Exception {
  const ReferenceLibraryNotReadyException();

  @override
  String toString() => 'ReferenceLibraryNotReadyException';
}

/// נזרקת כשקובץ הספרייה (seforim.db) לא קיים — מצב קבוע, לא טעינה שתסתיים.
class ReferenceLibraryMissingException implements Exception {
  const ReferenceLibraryMissingException();

  @override
  String toString() => 'ReferenceLibraryMissingException';
}

/// רשומת ספר אישי מתומצתת (user_books.db) כפי שמשמשת את חיפוש הספרים האישיים.
typedef _UserBookRecord = ({
  int id,
  String title,
  String? filePath,
  String fileType,
  double orderIndex,
  List<String> folderTitles,
});

/// ספר ממסד משני עם השם המנורמל — מחושב פעם אחת בטעינה, לא בכל הקלדה.
/// [folderNameTokens] [i] = סיומת שרשרת התיקיות מ-i ואחריה הכותרת.
class _SecondaryBook {
  _SecondaryBook(_UserBookRecord record)
    : this._(record, [
        for (var i = 0; i < record.folderTitles.length; i++)
          _tokens(
            _normalizedName(
              '${record.folderTitles.sublist(i).join(' ')} ${record.title}',
            ),
          ),
      ]);

  _SecondaryBook._(this.record, this.folderNameTokens)
    : normalizedTitle = _normalizedName(record.title),
      folderMatchTokens = [
        for (final tokens in folderNameTokens)
          tokens.map(_matchToken).toList(growable: false),
      ];

  final _UserBookRecord record;
  final String normalizedTitle;
  final List<List<String>> folderNameTokens;

  /// [folderNameTokens] ב-[bookNameMatchToken], להשוואה מול מילות השאילתה.
  final List<List<String>> folderMatchTokens;

  late final List<String> titleTokens = _tokens(normalizedTitle);

  static String _normalizedName(String name) {
    FindRefRepository.debugSecondaryNameNormalizations++;
    return normalizeForFindRefMatch(name);
  }

  static String _matchToken(String token) {
    FindRefRepository.debugSecondaryNameNormalizations++;
    return bookNameMatchToken(token);
  }

  static List<String> _tokens(String normalized) =>
      normalized.split(' ').where((t) => t.isNotEmpty).toList(growable: false);
}

/// ספרי מסד משני ומנוע ההתאמה שלהם — אותו מנוע של הקטלוג הרשמי, נבנה פעם
/// אחת לכל גרסת תוכן של המסד.
class _SecondaryIndex {
  _SecondaryIndex(
    this.books, {
    Map<int, List<String>>? acronyms,
    this.aliasRules = BookAliasRules.empty,
  }) : byId = {for (final book in books) book.record.id: book},
       folderNames = _FolderNameIndex(books),
       titles = BookTitleIndex(
         books: [
           for (final book in books)
             BookCacheEntry(
               id: book.record.id,
               title: book.record.title,
               filePath: book.record.filePath,
               fileType: book.record.fileType,
               categoryId: 0,
               orderIndex: book.record.orderIndex,
             ),
         ],
         normalizedTitles: {
           for (final book in books) book.record.id: book.normalizedTitle,
         },
         acronymsOf: acronyms == null ? null : (id) => acronyms[id],
         aliasRules: aliasRules,
       );

  final List<_SecondaryBook> books;

  /// כללי המסד הראשי שמהם נבנה; כשהם מתחלפים האינדקס נבנה מחדש. מוצב מחדש אחרי
  /// בנייה ב-isolate: ההעתקה בחזרה יוצרת מופע אחר, ובדיקת הזהות הייתה נכשלת.
  BookAliasRules aliasRules;
  final Map<int, _SecondaryBook> byId;
  final _FolderNameIndex folderNames;
  final BookTitleIndex titles;

  static Future<_SecondaryIndex> build(
    List<_SecondaryBook> books, {
    Map<int, List<String>>? acronyms,
  }) async {
    final aliasRules = AcronymsCache.instance.aliasRules;
    if (books.length < FindRefRepository.secondaryIndexIsolateThreshold) {
      return _SecondaryIndex(books, acronyms: acronyms, aliasRules: aliasRules);
    }
    final rules = aliasRules.withoutCatalogTitles;
    return (await Isolate.run(
      () => _SecondaryIndex(books, acronyms: acronyms, aliasRules: rules),
    ))..aliasRules = aliasRules;
  }

  bool get hasCurrentAliasRules =>
      identical(aliasRules, AcronymsCache.instance.aliasRules);
}

/// מועמדים לפי המילה הראשונה בכל סיומת של שרשרת התיקיות.
class _FolderNameIndex {
  _FolderNameIndex(List<_SecondaryBook> books) {
    final barePrefixes = <String>{};
    final singleWordPrefixes = <String>{};
    final shortestByFirstToken = <String, int>{};
    for (var position = 0; position < books.length; position++) {
      final book = books[position];
      shortestByFirstToken.clear();
      for (final tokens in book.folderMatchTokens) {
        if (tokens.isEmpty) continue;
        final first = tokens.first;
        final folderWords = tokens.length - book.titleTokens.length;
        final previous = shortestByFirstToken[first];
        if (previous == null || folderWords < previous) {
          shortestByFirstToken[first] = folderWords;
        }
      }
      for (final MapEntry(key: first, value: folderWords)
          in shortestByFirstToken.entries) {
        _postings.putIfAbsent(first, () => []).add((position, folderWords));
        if (folderWords <= 0) barePrefixes.add(first);
        if (folderWords <= 1) singleWordPrefixes.add(first);
      }
    }
    _barePrefixes = barePrefixes.toList()..sort();
    _singleWordPrefixes = singleWordPrefixes.toList()..sort();
  }

  final _postings = <String, List<(int, int)>>{};
  late final List<String> _barePrefixes;
  late final List<String> _singleWordPrefixes;

  List<int> candidates(List<String> queryTokens, {required bool partialFirst}) {
    final first = queryTokens.first;
    final exact = [
      for (final (position, folderWords)
          in _postings[first] ?? const <(int, int)>[])
        if (folderWords <= queryTokens.length) position,
    ];
    // בטוקן ראשון חלקי יש בשאילתה מילה אחת בלבד. בכל מקרה אחר
    // תחילית מותרת כאן רק אם שם התיקייה נעלם בנרמול.
    final keys = partialFirst ? _singleWordPrefixes : _barePrefixes;
    final maxFolderWords = partialFirst ? 1 : 0;
    var start = 0;
    var end = keys.length;
    while (start < end) {
      final mid = (start + end) ~/ 2;
      if (keys[mid].compareTo(first) < 0) {
        start = mid + 1;
      } else {
        end = mid;
      }
    }
    Set<int>? combined;
    for (var i = start; i < keys.length && keys[i].startsWith(first); i++) {
      if (keys[i] == first) continue;
      final positions = combined ??= exact.toSet();
      for (final (position, folderWords) in _postings[keys[i]]!) {
        if (folderWords <= maxFolderWords) positions.add(position);
      }
    }
    return combined == null ? exact : (combined.toList()..sort());
  }
}

final Object _searchGenerationZoneKey = Object();

final RegExp _rangeDash = RegExp('[-–־]');

class FindRefRepository {
  int _searchGeneration = 0;
  final int _secondaryScope = AttachedFindRefWorker.allocateSearchScope();
  bool _disposed = false;
  final bool respectHiddenLibrary;
  HiddenLibrarySelection? _visibilitySelection;
  Library? _visibilityLibrary;
  FindRefVisibility? _visibility;

  Future<FindRefVisibility> _currentVisibility({
    bool respectHidden = false,
  }) async {
    if (!respectHiddenLibrary && !respectHidden) {
      return FindRefVisibility.empty();
    }
    // פעם אחת לשאילתה: הקריאה מפענחת JSON מההגדרות.
    final selection = const HiddenLibraryStore().load();
    if (selection.isEmpty) {
      if (_visibilitySelection == selection && _visibility != null) {
        return _visibility!;
      }
      if (_visibilitySelection != selection) _commentatorsCache.clear();
      _visibilitySelection = selection;
      _visibilityLibrary = null;
      _visibility = FindRefVisibility.unlistedOnly();
      return _visibility!;
    }
    final library = await _awaitCurrent(
      (dataRepository ?? DataRepository.instance).library,
    );
    if (selection == _visibilitySelection &&
        identical(library, _visibilityLibrary) &&
        _visibility != null) {
      return _visibility!;
    }
    _commentatorsCache.clear();
    _visibilitySelection = selection;
    _visibilityLibrary = library;
    return _visibility = FindRefVisibility(selection, library);
  }

  /// Invalidates an in-flight search before the debounce starts. Worker work
  /// already running may finish, but its continuation must not submit more.
  void cancelPendingSearch() {
    if (_disposed) return;
    _searchGeneration++;
    beginSearchEpoch?.call();
    AttachedFindRefWorker.instance.cancelSearchScope(
      _secondaryScope,
      _searchGeneration,
    );
  }

  /// The immutable generation captured by the current findRefs invocation.
  int get currentSearchGeneration =>
      Zone.current[_searchGenerationZoneKey] as int? ?? _searchGeneration;

  int get activeSearchGeneration => _searchGeneration;

  void throwIfSearchCancelled() {
    if (_disposed || currentSearchGeneration != _searchGeneration) {
      throw const FindRefQueryCancelled();
    }
  }

  void throwIfSearchGenerationCancelled(int generation) {
    if (_disposed || generation != _searchGeneration) {
      throw const FindRefQueryCancelled();
    }
  }

  Future<T> _awaitCurrent<T>(Future<T> future) async {
    final value = await future;
    throwIfSearchCancelled();
    return value;
  }

  /// הספרייה שלפיה מסוננים הספרים המוסתרים; `null` — [DataRepository.instance].
  final DataRepository? dataRepository;

  final Future<void> Function()? warmUpReferenceBooksCache;
  final bool Function()? isReferenceBooksCacheLoaded;
  final Future<bool> Function()? libraryDatabaseExists;
  final List<ReferenceBookHit> Function(String query, {int limit})?
  searchReferenceBooks;
  final Future<List<Map<String, dynamic>>> Function(
    int bookId,
    String bookTitle, {
    List<String>? queryTokens,
  })?
  getTocEntriesForReference;

  final Future<List<Map<String, dynamic>>> Function(
    int bookId,
    String bookTitle, {
    List<String>? queryTokens,
  })?
  getAltTocEntriesForReference;

  /// תוכן העניינים וה-AltToc של כל הספרים המועמדים בבקשה אחת. In production:
  /// [FindRefDbIsolate.getTocForBooks]; בלעדיו — קריאה לכל ספר דרך השניים שלמעלה.
  final Future<List<TocBatchResult>> Function(List<TocBatchRequest> books)?
  getTocForBooks;

  /// היעד היחיד של מיקום בספר. In production:
  /// [FindRefDbIsolate.getSoleTocLocation]; בלעדיו —
  /// [SeforimRepository.getSoleTocLocation].
  final Future<Map<String, dynamic>?> Function(
    int bookId,
    String bookTitle,
    List<String> locationTokens, {
    int amudTokens,
  })?
  getSoleTocLocation;

  /// Injection for testing: returns the global flat list of AltToc entries
  /// across all books, as raw rows. In production this calls
  /// [SeforimRepository.getAllAltTocFlatEntries].
  ///
  /// כל row כולל את המפתחות: `bookId`, `bookTitle`, `bookOrderIndex`,
  /// `reference` (נתיב מלא יחסי לספר), `segment`, `level`, `dbLineId`.
  final Future<List<Map<String, dynamic>>> Function()? getAllAltTocFlatEntries;

  /// מסלול הייצור של ה-fallback הגלובלי: סינון קאש ה-AltToc השטוח בתוך
  /// ה-worker isolate, שמחזיר רק את ההתאמות. כשהוא `null` (בדיקות / אין
  /// isolate) — נופלים למסלול המקומי דרך [getAllAltTocFlatEntries].
  final Future<List<Map<String, dynamic>>> Function(
    GlobalAltTocRequest request,
  )?
  searchAltTocFlatEntries;

  /// בנייה מוקדמת של קאש ה-AltToc בתוך ה-worker (ראה
  /// [FindRefDbIsolate.prewarmAltTocFlat]); נקרא ברקע בפתיחת החלונית.
  final Future<void> Function()? prewarmAltTocFlatEntries;

  /// מזהי הספרים בעלי מבנה AltToc — מאפשר לדלג על שאילתת AltToc פר-ספר
  /// עבור ~95% מהספרים. כשהוא `null` — אין דילוג.
  final Future<List<int>?> Function()? getAltStructureBookIds;

  /// Injection for testing: returns the category path string for a given bookId.
  /// In production this calls [ReferenceBooksCache.instance.getCategoryPathForBook].
  final Future<String> Function(int bookId)? getCategoryPath;

  /// Injection for testing: returns outline entries for a FS PDF file.
  /// In production this calls [ReferenceBooksCache.instance.getPdfOutlineEntries].
  final Future<List<(String, String, int)>> Function(String filePath)?
  getPdfOutlineEntries;

  /// Injection for testing: returns all books from the user personal books DB.
  /// Each record: (id, title, filePath, fileType, orderIndex).
  /// In production calls [UserBooksDatabaseHolder.instance.repository].
  final Future<
    List<
      ({
        int id,
        String title,
        String? filePath,
        String fileType,
        double orderIndex,
        List<String> folderTitles,
      })
    >
  >
  Function()?
  getAllUserBooks;

  /// Injection for testing: returns TOC entries from the user personal books DB.
  /// In production calls [UserBooksDatabaseHolder.instance.repository].
  final Future<List<Map<String, dynamic>>> Function(
    int bookId,
    String bookTitle, {
    List<String>? queryTokens,
  })?
  getUserBookTocEntries;

  /// Injection for testing: המאגר של user_books.db; בייצור — ה-holder.
  final Future<SeforimRepository> Function()? openUserBooksRepository;

  /// Injection for testing: מחזיר את שורות המפרשים הגולמיות עבור תוצאה.
  /// In production calls [SeforimRepository.getCommentatorsForReference].
  ///
  /// כל row צפוי לכלול לפחות `targetBookTitle` ו-`targetLineIndex` (השורה
  /// הראשונה בספר המפרש על פני טווח הקטע). חישוב הטווח (כותרת עד הכותרת
  /// הבאה / כל הספר כשאין כותרות פנימיות) מתבצע ב-repository ה-DB.
  final Future<List<Map<String, dynamic>>> Function(DbReferenceResult ref)?
  fetchCommentatorRows;

  /// Injection for testing: פותר מפתח הפניה קנוני מול אינדקס `line_ref`
  /// עבור כל הספרים המועמדים בשאילתה מאוגדת אחת (מפתח התוצאה = bookId).
  /// In production calls [FindRefDbIsolate.resolveLineRefs]; כשהאינדקס חסר
  /// במסד ישן מוחזר map ריק והתוצאה נשארת ברמת ה-TOC.
  final Future<Map<int, ({int lineIndex, int lineId, String? heRef})>> Function(
    List<int> bookIds,
    String refKey,
  )?
  resolveLineRefs;

  /// Injection for testing: פותר מפתח חלקי ([buildPartialRefKey]) — הפניה
  /// שהושמט ממנה שם החלק ("טור שט ג"). מחזיר מועמד לכל חלק שבו היא קיימת;
  /// מסד שנבנה לפני המפתחות החלקיים מחזיר map ריק.
  final Future<Map<int, List<({int lineIndex, int lineId, String? heRef})>>>
  Function(List<int> bookIds, String partialKey)?
  resolvePartialLineRefs;

  /// Injection for testing: מחזיר את דיבורי-המתחיל (`line_dh`) שתחילתם
  /// [prefix] בספרים המועמדים, ובספר שיש לו ציון ב-`locations` רק שבתוכו.
  /// In production calls [FindRefDbIsolate.resolveDibburim]; מסד בלי הטבלה
  /// מחזיר רשימה ריקה.
  final Future<List<Map<String, dynamic>>> Function(
    List<int> bookIds,
    String prefix, {
    List<int> containsBookIds,
    Map<int, DibburLocation> locations,
  })?
  resolveDibburim;

  /// Injection for testing: שורות `book_base_text` (bookId, baseBookId,
  /// baseTitle). In production: [FindRefDbIsolate.getBookBaseTexts].
  final Future<List<Map<String, dynamic>>> Function()? loadBookBaseTexts;

  final Future<Map<int, CollectiveWork>> Function()? loadCollectiveWorks;

  /// סדר הדור של ספר רשמי מקאש בזיכרון, או null כשהקאש לא נטען.
  /// In production: [GenerationCache].
  final int? Function(int bookId)? cachedEraOrder;

  /// שנת פטירת המחבר של ספר רשמי מקאש בזיכרון, או null כשאינה ידועה או
  /// שהקאש עוד לא נטען (#6877).
  /// In production: [BookChronologyRepository.cachedDeathYearById].
  final int? Function(int bookId)? cachedDeathYear;

  /// טוען ברקע את השנים של [cachedDeathYear].
  /// In production: [BookChronologyRepository.warmUpDeathYearsById].
  final Future<void> Function()? warmUpDeathYears;

  /// דורות המפרשים שאין להם דור בקאש, לפי שם — בבקשה אחת.
  /// In production: [FindRefDbIsolate.getBookEras].
  final Future<List<CommentaryEra>> Function(List<String> bookTitles)?
  getBookEras;

  /// Injection for testing: גרסה סינכרונית של [getCategoryPath], משמשת את
  /// `_rankResults` כדי לסווג "ספר יסוד" מול "מפרש" לפי הנתיב המלא של
  /// קטגוריית הספר. In production: [ReferenceBooksCache.instance.getCategoryPathForBookSync].
  final String? Function(int bookId)? getCategoryPathSync;

  /// פותח מחזור שאילתה חדש ומורה ל-worker לזרוק את הבקשות הממתינות של
  /// המחזור הקודם. In production: [FindRefDbIsolate.cancelSearchScopeIfRunning].
  final void Function()? beginSearchEpoch;
  final void Function()? releaseSearchScope;

  /// Injection for testing: חיפוש מצב "דור + נושא". In production:
  /// [ReferenceBooksCache.instance.searchByEraAndTopic].
  final List<ReferenceBookHit> Function(
    CommentaryEra era,
    List<String> topicTokens, {
    int limit,
  })?
  searchByEraAndTopic;

  /// קאש בזיכרון. המפתח כולל את כל הפרמטרים שמשפיעים על תוצאת ה-loader
  /// (`bookId`, `sourceLineId`, `isAltToc`, `tocLevel`, `segment`) — לא מספיק
  /// `bookId:sourceLineId` בלבד: TOC רגיל ו-AltToc יכולים לחלוק את אותה שורת
  /// התחלה (למשל "בראשית פרק א" ו"פרשת בראשית" — שניהם בשורה הראשונה), אך
  /// הטווח המחושב להם שונה. LRU: סדר ההכנסה הוא סדר השימוש.
  final Map<String, List<DbCommentatorEntry>> _commentatorsCache = {};

  /// כ-15 שורות גלויות לכל תוצאה — מספיק לעשרות חיפושים אחרונים.
  static const int _maxCommentatorsCacheEntries = 500;

  /// חיתוך בסיס של רשימת התוצאות. מורחב ע"י [_rankResults] לכל מי שחולק את
  /// מפתח-הרלוונטיות של התוצאה ה-20, כך שתוצאות שווֹת-רלוונטיות לא נחתכות
  /// באמצע (ראה גם [_maxResultCap]).
  static const int _baseResultCap = 20;

  /// תקרת-ביטחון מוחלטת על מספר התוצאות — רשת מפני קבוצת-רלוונטיות פתולוגית
  /// (למשל נושא רחב במצב era). הסט הלגיטימי הגדול בפועל קטן בהרבה.
  static const int _maxResultCap = findRefMaxResultCap;

  /// תקרת הספרים שבהם מחפשים דיבור-מתחיל. שאילתה אחת מאוגדת, מוגשת
  /// מהאינדקס — התקרה היא רשת ביטחון מול טוקן-ספר רחב שתפס מאות ספרים.
  static const int _maxDibburBooks = 50;

  /// מסלול "מכיל" סורק את שורות הספר ולכן מוגבל לראש הרשימה בלבד.
  static const int _maxDibburContainsBooks = 10;

  static const int _substringTailQuota = findRefSubstringTailQuota;

  /// מילות-דור של טוקן יחיד שמפעילות את מצב "דור + נושא".
  static const Map<String, CommentaryEra> _singleTokenEras = {
    'גאונים': CommentaryEra.geonim,
    'ראשונים': CommentaryEra.rishonim,
    'אחרונים': CommentaryEra.acharonim,
  };

  /// מפתח לרשומות המפרשים של [ref]: תוצאות שחולקות אותו מחשבות אותו טווח.
  static String commentatorsKeyFor(DbReferenceResult ref) =>
      '${ref.bookId}:${ref.sourceLineId}:${ref.isAltToc ? 1 : 0}'
      ':${ref.isSourceLine ? 1 : 0}:${ref.tocLevel}:${ref.segment.toInt()}';

  /// קאש שטוח של כל ערכי ה-AltToc על פני כל הספרים. נבנה lazy בקריאה
  /// הראשונה ל-fallback הגלובלי, ומשרת את כל ה-sessions שלאחר מכן.
  /// השדה נשמר ברמת ה-instance של [FindRefRepository] (singleton באפליקציה).
  List<AltTocFlatEntry>? _altTocFlatCache;

  /// קאש מזהי הספרים בעלי מבנה AltToc (ראה [getAltStructureBookIds]).
  Set<int>? _altBookIdsCache;

  /// ספרי הבסיס של כל ספר רשמי, לדירוג האישי ולרישום פתיחות.
  Map<int, List<FindRefPreferenceBook>>? _baseBooksCache;

  /// מתחלף ב-[clearCaches], כדי ששליפה שהתחילה לפניו לא תקבע מפה ישנה.
  int _baseBooksEpoch = 0;

  /// מפתחות הדירוג של ספרים רשמיים, והנתיב והדור שמהם חושבו.
  final Map<
    int,
    ({String? path, int? generationEra, String title, FindRefBookRank rank})
  >
  _bookRanks = {};

  ({
    Set<int> ids,
    int generation,
    Map<int, ({String title, FindRefBookRank rank})> ranks,
  })?
  _altBookRanksCache;

  /// הספרים האישיים (user_books.db). נבנה מחדש כשתוכן המסד השתנה (ראו
  /// [_userBooksJob]), ב-[clearCaches] ובסגירת המסד.
  _SecondaryIndex? _userBooksIndex;

  final _userBooksChanges = StreamController<void>.broadcast();

  /// שינוי בקטלוג אישי אחרי טעינה או כתיבה, לרענון התוצאות המוצגות.
  Stream<void> get userBooksChanges => _userBooksChanges.stream;

  /// גרסת התוכן שממנה נבנה [_userBooksIndex].
  _UserBooksVersion? _userBooksContentVersion;

  /// ריענון הספרים האישיים שרץ כעת, משותף לכל הקוראים.
  Future<_SecondaryIndex>? _userBooksRefresh;

  /// מתחלף באיפוס, כדי שריענון שהתחיל לפניו לא ישמור אינדקס ישן.
  int _userBooksEpoch = 0;

  @visibleForTesting
  Future<void>? get debugUserBooksRefresh => _userBooksRefresh;

  @visibleForTesting
  Object? get debugUserBooksIndex => _userBooksIndex;

  @visibleForTesting
  Future<void> Function()? debugAfterUserBooksRead;

  /// נתיב user_books.db, לשאילתות ה-TOC ב-worker; נקבע בטעינת הרשימה.
  String? _userBooksDbPath;

  /// גרסת החיבור של ה-worker ל-user_books.db — מתחלפת בכל [clearCaches].
  int _userBooksVersion = 0;

  /// קאש ספרי המסדים המצורפים לפי slug, עם רשומת המסד והכינויים שמהם נבנה.
  final Map<
    String,
    ({
      AttachedLibrary library,
      Map<int, List<String>>? acronyms,
      _SecondaryIndex index,
    })
  >
  _attachedBooksCache = {};

  /// מעל מספר ספרים זה, מנוע ההתאמה של מסד משני נבנה ב-isolate.
  @visibleForTesting
  static int secondaryIndexIsolateThreshold = 1000;

  /// בדיקות בלבד: כמה שמות ומילות-שם משניים נורמלו (ראו [_SecondaryBook]).
  @visibleForTesting
  static int debugSecondaryNameNormalizations = 0;

  FindRefRepository({
    this.dataRepository,
    this.respectHiddenLibrary = false,
    this.warmUpReferenceBooksCache,
    this.isReferenceBooksCacheLoaded,
    this.libraryDatabaseExists,
    this.searchReferenceBooks,
    this.getTocEntriesForReference,
    this.getAltTocEntriesForReference,
    this.getTocForBooks,
    this.getSoleTocLocation,
    this.getAllAltTocFlatEntries,
    this.searchAltTocFlatEntries,
    this.prewarmAltTocFlatEntries,
    this.getAltStructureBookIds,
    this.getCategoryPath,
    this.getPdfOutlineEntries,
    this.getAllUserBooks,
    this.getUserBookTocEntries,
    this.openUserBooksRepository,
    this.fetchCommentatorRows,
    this.resolveLineRefs,
    this.resolvePartialLineRefs,
    this.resolveDibburim,
    this.loadBookBaseTexts,
    this.loadCollectiveWorks,
    this.cachedEraOrder,
    this.cachedDeathYear,
    this.warmUpDeathYears,
    this.getBookEras,
    this.getCategoryPathSync,
    this.beginSearchEpoch,
    this.releaseSearchScope,
    this.searchByEraAndTopic,
  }) {
    _liveInstances.add(this);
  }

  /// כל ה-instances הפעילים — כדי שמסלולי refresh/reset של הספרייה יוכלו
  /// לאפס את ה-caches שלהם בלי תלות ב-singleton או ב-context. ה-repository
  /// נוצר ב-BlocProvider, ולכן אין נקודה גלובלית אחת לפנות אליה.
  static final Set<FindRefRepository> _liveInstances = <FindRefRepository>{};

  /// מאפס את ה-caches הפנימיים של כל ה-instances הקיימים. נקרא ממסלולי
  /// refresh הספרייה (navigation_repository) ואיפוס runtime (app_runtime_reset).
  static void clearAllCaches() {
    for (final repo in _liveInstances) {
      repo.clearCaches();
    }
    // ה-isolate של איתור מקורות מחזיק חיבור RO וקאש TOC משלו — מאפסים אותם
    // כדי שלא ידלפו נתונים מספרייה ישנה אחרי רענון/החלפה. fire-and-forget.
    FindRefDbIsolate.resetIfRunning();
  }

  /// מסיר את ה-instance מרשימת ה-repositories הפעילים.
  void dispose() {
    if (_disposed) return;
    cancelPendingSearch();
    _disposed = true;
    unawaited(_userBooksChanges.close());
    releaseSearchScope?.call();
    AttachedFindRefWorker.instance.releaseSearchScope(_secondaryScope);
    _liveInstances.remove(this);
  }

  /// בדיקות בלבד: שם תאימות למחיקת הרישום.
  @visibleForTesting
  void disposeForTesting() => dispose();

  @visibleForTesting
  static int get debugLiveInstanceCount => _liveInstances.length;

  /// מנקה את ה-caches הפנימיים של ה-repository (מפרשים ו-AltToc שטוח).
  ///
  /// יש לקרוא לזה במסלולי refresh של הספרייה / איפוס runtime, כדי שתוצאות
  /// מספרייה ישנה לא ידלפו לחיפוש שאחרי הרענון. ה-repository עצמו חי לכל
  /// אורך חיי האפליקציה (singleton ב-main), ולכן בלי ניקוי יזום הקאש ישרוד
  /// עד restart מלא.
  void clearCaches() {
    _commentatorsCache.clear();
    _altTocFlatCache = null;
    _altBookIdsCache = null;
    _baseBooksCache = null;
    _baseBooksEpoch++;
    _bookRanks.clear();
    _altBookRanksCache = null;
    _dropUserBooks();
    _userBooksVersion++;
    _attachedBooksCache.clear();
    _visibility = null;
    _visibilityLibrary = null;
    _visibilitySelection = null;
  }

  /// חימום מוקדם (best-effort) של קאש ה-AltToc הגלובלי, כדי שהחיפוש הראשון
  /// שנופל ל-fallback לא ישלם את מחיר הבנייה. נקרא ברקע בפתיחת החלונית.
  Future<void> prewarmGlobalAltToc() async {
    try {
      final fn = prewarmAltTocFlatEntries;
      if (fn != null) {
        await fn();
      } else if (searchAltTocFlatEntries == null) {
        await _getAltTocFlatCache();
      }
    } catch (e) {
      debugPrint('[FindRef] AltToc prewarm failed: $e');
    }
  }

  /// חלון האיתור קורא לזה כשהוא נפתח, ולא בהקשה הראשונה, כדי שגם החיפוש
  /// הראשון ימוין לפי שנת הפטירה (#6877).
  Future<void> prewarmDeathYears() async {
    await warmUpDeathYears?.call();
  }

  /// מזהי הספרים בעלי AltToc, מהקאש; `null` = אין מידע (אין לדלג על כלום).
  Future<Set<int>?> _getAltBookIds() async {
    final fn = getAltStructureBookIds;
    if (fn == null) return null;
    final cached = _altBookIdsCache;
    if (cached != null) return cached;
    try {
      final ids = await fn();
      if (ids == null) return null;
      return _altBookIdsCache = ids.toSet();
    } on FindRefQueryCancelled {
      rethrow;
    } catch (e) {
      debugPrint('[FindRef] alt book ids fetch failed: $e');
      return null;
    }
  }

  /// ספרי הבסיס מ-`book_base_text`. כשל מחזיר ריק בלי לקבע אותו בקאש.
  Future<Map<int, List<FindRefPreferenceBook>>> _getBaseBooks() async {
    final cached = _baseBooksCache;
    if (cached != null) return cached;
    final epoch = _baseBooksEpoch;
    try {
      final fn = loadBookBaseTexts;
      final List<Map<String, dynamic>> rows;
      if (fn != null) {
        rows = await fn();
      } else {
        final repository = SqliteDataProvider.instance.repository;
        if (repository == null) return const {};
        rows = await repository.loadBookBaseTexts();
      }
      final map = <int, List<FindRefPreferenceBook>>{};
      for (final row in rows) {
        final bookId = row['bookId'];
        final baseId = row['baseBookId'];
        final baseTitle = row['baseTitle'];
        if (bookId is! int || baseId is! int || baseTitle is! String) continue;
        (map[bookId] ??= []).add((
          key: FindRefPreferences.officialBaseKey(baseId),
          title: baseTitle,
        ));
      }
      if (epoch == _baseBooksEpoch) _baseBooksCache = map;
      return map;
    } catch (e) {
      debugPrint('[FindRef] base books fetch failed: $e');
      return const {};
    }
  }

  /// רושם בהעדפות האישיות ספר שנפתח מחלונית האיתור. כשל נבלע.
  /// [openedFrom] — שורת התוצאה שמתפריט המפרשים שלה נפתח הספר; נרשמת איתו.
  /// [query] — השאילתה שהובילה לפתיחה; חזרה עליה מזכה פחות משאילתה חדשה.
  Future<void> recordFindRefOpen({
    required BookSource source,
    required int? bookId,
    required String title,
    bool isPdf = false,
    String filePath = '',
    DbReferenceResult? openedFrom,
    String? query,
  }) async {
    try {
      if (!FindRefPreferenceStore.isEnabled) return;
      final configuration = FindRefPreferenceStore.configurationRevision;
      final libraryEpoch = _baseBooksEpoch;
      // הספר שנפתח ואחריו ספר השורה; מי שאין לו זהות מדולג, והשני נרשם לבדו.
      final opened = <FindRefPreferenceBook>[];
      final bases = <FindRefPreferenceBook>[];
      Future<void> add(
        BookSource source,
        int? bookId,
        String title, {
        bool isPdf = false,
        String filePath = '',
      }) async {
        final key = FindRefPreferences.bookKey(
          source: source,
          bookId: bookId,
          isPdf: isPdf,
          filePath: filePath,
        );
        if (key == null || opened.any((book) => book.key == key)) return;
        opened.add((key: key, title: title));
        if (source.isOfficial && bookId != null && bookId > 0) {
          bases.addAll((await _getBaseBooks())[bookId] ?? const []);
        }
      }

      await add(source, bookId, title, isPdf: isPdf, filePath: filePath);
      if (openedFrom != null) {
        await add(
          openedFrom.source,
          openedFrom.bookId,
          openedFrom.title,
          isPdf: openedFrom.isPdf,
          filePath: openedFrom.filePath,
        );
      }
      if (opened.isEmpty ||
          libraryEpoch != _baseBooksEpoch ||
          configuration != FindRefPreferenceStore.configurationRevision) {
        return;
      }
      final normalizedQuery = query == null
          ? ''
          : _normalizeForMatch(query).trim();
      await FindRefPreferenceStore.recordOpen(
        opened.first,
        baseBooks: bases,
        companions: opened.skip(1),
        queryHash: normalizedQuery.isEmpty
            ? null
            : FindRefPreferences.queryHash(normalizedQuery),
      );
    } catch (e) {
      debugPrint('[FindRef] recording opened book failed: $e');
    }
  }

  void _dropUserBooks() {
    _userBooksDbPath = null;
    _userBooksIndex = null;
    _userBooksContentVersion = null;
    _userBooksRefresh = null;
    _userBooksEpoch++;
  }

  /// הספרים האישיים ומנוע ההתאמה שלהם — דרך [getAllUserBooks] (בדיקות,
  /// פעם אחת עד [clearCaches]) או מ-`user_books.db` דרך ה-worker.
  ///
  /// כשיש אינדקס הוא מוחזר מיד והבדיקה אם המסד השתנה רצה ברקע: המתנה לה
  /// הייתה מעכבת כל הקלדה מאחורי עבודה כבדה בתור הסדרתי של ה-worker.
  Future<_SecondaryIndex> _loadUserBooks() async {
    final injected = getAllUserBooks;
    if (injected != null) {
      final cached = _userBooksIndex;
      if (cached != null && cached.hasCurrentAliasRules) return cached;
      final epoch = _userBooksEpoch;
      final records = await injected();
      final index = await _SecondaryIndex.build([
        for (final record in records) _SecondaryBook(record),
      ]);
      // נשמר גם כשהחיפוש בוטל בינתיים — החיפוש הבא ישתמש בו.
      if (epoch == _userBooksEpoch) _userBooksIndex = index;
      throwIfSearchCancelled();
      return index;
    }

    // הפתיחה דרך ה-holder מריצה את המיגרציות לפני שה-worker קורא מהקובץ.
    final userRepo = await _awaitCurrent(
      openUserBooksRepository?.call() ??
          UserBooksDatabaseHolder.instance.repository,
    );
    final path = userRepo.database.path;
    _userBooksDbPath = path;
    UserBooksDatabaseHolder.instance.addCloseListener(_resetSecondaryWorker);
    final cached = _userBooksIndex;
    if (cached != null) {
      _revalidateUserBooks(path);
      if (cached.hasCurrentAliasRules) return cached;
      final index = await _SecondaryIndex.build(cached.books);
      if (identical(_userBooksIndex, cached)) _userBooksIndex = index;
      return index;
    }
    return _awaitCurrent(_refreshUserBooks(path));
  }

  /// בדיקת רקע אם user_books.db השתנה; כשל אינו נוגע באינדקס הקיים.
  /// אחרי כתיבה, הממתינים לקריאה שהחלה קודם חולקים סבב חדש אחריה.
  void _revalidateUserBooks(String path, {bool afterWrite = false}) {
    final epoch = _userBooksEpoch;
    final running = afterWrite ? _userBooksRefresh : null;
    void report(Object e) =>
        debugPrint('[FindRef] personal books revalidation failed: $e');
    unawaited(
      () async {
        if (running != null) {
          await running.then<void>((_) {}, onError: report);
        }
        if (epoch != _userBooksEpoch || _disposed) return;
        await _refreshUserBooks(path, afterWrite: afterWrite);
      }().then<void>((_) {}, onError: report),
    );
  }

  /// זמן הקריאה המרבי של קטלוג הספרים האישיים — אלפי ספרים במחשב איטי.
  @visibleForTesting
  static Duration userBooksCatalogTimeout = const Duration(minutes: 1);

  /// קורא מה-worker את הספרים האישיים אם התוכן השתנה, ובונה את האינדקס.
  /// האינדקס נשמר גם כשהחיפוש שהתחיל את הקריאה כבר בוטל.
  Future<_SecondaryIndex> _refreshUserBooks(
    String path, {
    bool afterWrite = false,
  }) {
    final running = _userBooksRefresh;
    if (running != null) return running;
    final epoch = _userBooksEpoch;
    final known = _userBooksIndex == null ? null : _userBooksContentVersion;
    late final Future<_SecondaryIndex> refresh;
    refresh = () async {
      try {
        final loaded = await AttachedFindRefWorker.instance.run(
          path,
          immutable: false,
          version: '$_userBooksVersion',
          job: _userBooksJob(known),
          // קריאה איטית של מסד תקין אינה סיבה להשבית את הספרים האישיים.
          background: true,
          trusted: true,
          timeout: userBooksCatalogTimeout,
        );
        final afterRead = debugAfterUserBooksRead;
        if (afterRead != null) await afterRead();
        final current = _userBooksIndex;
        final books = loaded.books;
        final index = books == null && current != null
            ? (current.hasCurrentAliasRules
                  ? current
                  : await _SecondaryIndex.build(current.books))
            : await _SecondaryIndex.build(books ?? const []);
        if (epoch == _userBooksEpoch && !_disposed) {
          _userBooksIndex = index;
          _userBooksContentVersion = loaded.version;
          if ((current != null || afterWrite) && !identical(current, index)) {
            _userBooksChanges.add(null);
          }
        }
        return index;
      } finally {
        if (identical(_userBooksRefresh, refresh)) _userBooksRefresh = null;
      }
    }();
    return _userBooksRefresh = refresh;
  }

  /// מרענן ברקע את הספרים האישיים בכל המופעים — אחרי כתיבה מתוך האפליקציה.
  static void revalidateUserBooks() {
    for (final repo in _liveInstances) {
      final path = repo._userBooksDbPath;
      if (path != null) {
        repo._revalidateUserBooks(path, afterWrite: true);
      }
    }
  }

  /// הקאש הגלובלי של ה-AltToc במסלול המקומי (בלי worker), נטען פעם אחת.
  /// כשל מחזיר רשימה ריקה, כדי שהמסלול הפר-ספר ימשיך.
  Future<List<AltTocFlatEntry>> _getAltTocFlatCache() async {
    final cached = _altTocFlatCache;
    if (cached != null) return cached;

    try {
      final fn = getAllAltTocFlatEntries;
      final rows = fn != null
          ? await fn()
          : (await SqliteDataProvider.instance.repository
                    ?.getAllAltTocFlatEntries() ??
                const <Map<String, dynamic>>[]);

      final list = <AltTocFlatEntry>[];
      for (final r in rows) {
        final reference = r['reference'] as String;
        final refTokens = withParashaKeysOf(
          r,
          findRefHeadingTokens(reference, wholePath: true),
        );
        list.add(
          AltTocFlatEntry(
            bookId: r['bookId'] as int,
            bookTitle: r['bookTitle'] as String,
            // `book.orderIndex` הוא INTEGER NOT NULL בסכמה, אבל לא רוצים לסכן
            // ב-cast קשיח אם בעתיד יוסיפו ספרים בלי orderIndex.
            bookOrderIndex: (r['bookOrderIndex'] as num?)?.toDouble() ?? 999.0,
            reference: reference,
            segment: r['segment'] as int? ?? 0,
            level: r['level'] as int? ?? 0,
            dbLineId: r['dbLineId'] as int? ?? 0,
            refTokens: refTokens,
            chapter: r['chapter'] as int?,
          ),
        );
      }
      _altTocFlatCache = list;
      return list;
    } on FindRefQueryCancelled {
      rethrow;
    } catch (e, st) {
      debugPrint('[FindRef] AltToc flat cache build failed: $e\n$st');
      // הקאש לא נקבע לריק: בכשל זמני (DB נבנה מחדש, נעילה רגעית) השאילתה
      // הבאה תנסה שוב.
      return const [];
    }
  }

  /// מוסיף ל-[results] ערכי AltToc מהקאש הגלובלי שכל טוקני השאילתה מופיעים
  /// בהם — רק מה שהדירוג יכול להציג ([selectGlobalAltTocMatches]).
  /// [maxRefTokens] (מסלול מילה אחת) מגביל את אורך הערך — רק כותרות קצרות
  /// ("נח", "פרשת נח") נכללות, כדי לא להציף בצאצאים ("נח עליה ב").
  Future<void> _addGlobalAltTocMatches(
    List<DbReferenceResult> results,
    List<String> queryTokens, {
    int? maxRefTokens,
    bool preferBavli = false,
    FindRefVisibility? visibility,
  }) async {
    queryTokens = altTocParashaQueryTokens(queryTokens);
    try {
      final occupied = <AltTocResultKey>[];
      final replaceable = <AltTocResultKey>[];
      for (final r in results) {
        if (!r.source.isOfficial || r.isPdf || r.bookId <= 0) continue;
        // התאמה חלקית אינה תופסת את השורה: `_dedupeRefs` מחליף אותה בהתאמה מלאה.
        (r.isPartialTocMatch ? replaceable : occupied).add((
          bookId: r.bookId,
          title: r.title,
          segment: r.segment,
          reference: r.reference,
        ));
      }
      final singleWord = maxRefTokens != null;
      final request = GlobalAltTocRequest(
        queryTokens: queryTokens,
        preferBavli: preferBavli,
        maxRefTokens: maxRefTokens,
        occupied: occupied,
        replaceable: replaceable,
        hiddenBookIds: visibility?.hiddenOfficialTextIds ?? const {},
        bookRanks: await _altBookRanks(),
        perBookCap: globalAltTocPerBookCap(
          queryTokens,
          singleWord: singleWord,
        ),
        substringQuota: singleWord ? _substringTailQuota : 0,
      );

      final searchFn = searchAltTocFlatEntries;
      if (searchFn != null) {
        for (final r in await searchFn(request)) {
          if (request.hiddenBookIds.contains(r['bookId'])) continue;
          final bookTitle = r['bookTitle'] as String;
          results.add(
            DbReferenceResult(
              title: bookTitle,
              reference: qualifyAltTocReference(
                bookTitle,
                r['reference'] as String,
              ),
              segment: r['segment'] as int? ?? 0,
              orderIndex: (r['bookOrderIndex'] as num?)?.toDouble() ?? 999.0,
              tocLevel: r['level'] as int? ?? 0,
              isAltToc: true,
              bookId: r['bookId'] as int,
              fileType: _cachedFileType(r['bookId'] as int),
              filePath: _cachedFilePath(r['bookId'] as int),
              sourceLineId: r['dbLineId'] as int? ?? 0,
            ),
          );
        }
        return;
      }

      final flat = await _getAltTocFlatCache();
      final matches = altTocFlatMatchChapter(queryTokens, (tokens) {
        final dafCitation = parseDafCitationFromDafToken(tokens);
        final volumeDaf = parseVolumeDafCitation(tokens, dafCitation);
        final citesChapter = !identical(tokens, queryTokens);
        return altTocFlatMatchesAll((variants) {
          final hostTitleWords = <String, Set<String>>{};
          final hostTitleTokens = <String, List<String>>{};
          List<String> tokensOfTitle(String title) =>
              hostTitleTokens.putIfAbsent(
                title,
                () => _tokenize(_normalizeForMatch(title)),
              );
          return [
            for (final entry in flat)
              if ((!citesChapter || entry.chapter != null) &&
                  (maxRefTokens == null ||
                      literalTokenCount(entry.refTokens) <= maxRefTokens) &&
                  altTocFlatMatches(
                    citesChapter
                        ? withChapterNumber(entry.refTokens, entry.chapter)
                        : entry.refTokens,
                    tokens,
                    dafCitation: dafCitation,
                    volumeDaf: volumeDaf,
                    hostTitleWords: maxRefTokens != null
                        ? const {}
                        : hostTitleWords.putIfAbsent(
                            entry.bookTitle,
                            () => altTocHostTitleWords(
                              tokens,
                              tokensOfTitle(entry.bookTitle),
                              variants: variants,
                            ),
                          ),
                    hostTitleTokens: volumeDaf != null && maxRefTokens == null
                        ? tokensOfTitle(entry.bookTitle)
                        : const [],
                    variants: variants,
                  ))
                entry,
          ];
        });
      });
      final selected = selectGlobalAltTocMatches(
        matches,
        request: request,
        bookIdOf: (e) => e.bookId,
        bookTitleOf: (e) => e.bookTitle,
        orderIndexOf: (e) => e.bookOrderIndex,
        segmentOf: (e) => e.segment,
        referenceOf: (e) => qualifyAltTocReference(e.bookTitle, e.reference),
        rankOf: _officialBookRank,
      );
      for (final entry in selected) {
        results.add(
          DbReferenceResult(
            title: entry.bookTitle,
            reference: qualifyAltTocReference(
              entry.bookTitle,
              entry.reference,
            ),
            segment: entry.segment,
            orderIndex: entry.bookOrderIndex,
            tocLevel: entry.level,
            isAltToc: true,
            bookId: entry.bookId,
            fileType: _cachedFileType(entry.bookId),
            filePath: _cachedFilePath(entry.bookId),
            sourceLineId: entry.dbLineId,
          ),
        );
      }
    } on FindRefQueryCancelled {
      rethrow; // הקלדה חדשה — התוצאה החלקית הזו כבר לא רלוונטית.
    } catch (e, st) {
      debugPrint('[FindRef] Global AltToc fallback failed: $e\n$st');
    }
  }

  /// סוג הקובץ והנתיב של ספר מ-[BooksCache], לאייקון של תוצאת AltToc גלובלית
  /// (שורת ה-AltToc עצמה אינה נושאת אותם). ספר שאינו במטמון נשאר כברירת מחדל.
  static String _cachedFileType(int bookId) =>
      BooksCache.instance.getBookById(bookId)?.fileType ?? 'txt';

  static String _cachedFilePath(int bookId) =>
      BooksCache.instance.getBookById(bookId)?.filePath ?? '';

  /// דירוג הספרים בעלי AltToc, לבחירה ב-worker. ספר בלי כותרת ידועה חסר כאן,
  /// וה-worker שולח אותו במלואו. בתוך דור של [ReferenceBooksCache] הטבלה
  /// קבועה, וכך היא נשלחת ל-worker פעם אחת.
  Future<Map<int, ({String title, FindRefBookRank rank})>>
  _altBookRanks() async {
    final ids = await _getAltBookIds();
    if (ids == null) return const {};
    final generation = getCategoryPathSync == null
        ? ReferenceBooksCache.instance.generation
        : null;
    final cached = _altBookRanksCache;
    if (generation != null &&
        cached != null &&
        identical(cached.ids, ids) &&
        cached.generation == generation) {
      return cached.ranks;
    }
    final books = BooksCache.instance;
    final ranks = {
      for (final id in ids)
        if (books.getBookById(id)?.title case final title?)
          id: (title: title, rank: _officialBookRank(id, title)),
    };
    // קאש הדורות נטען בבת אחת; לפני כן הדירוג זמני ואין לשמור אותו.
    final eraOrder = cachedEraOrder;
    final erasPending =
        eraOrder != null && ids.isNotEmpty && eraOrder(ids.first) == null;
    if (generation != null && !erasPending) {
      _altBookRanksCache = (ids: ids, generation: generation, ranks: ranks);
    }
    return ranks;
  }

  /// מפתחות הדירוג של ספר רשמי, לפי נתיב הקטגוריה העדכני שלו ודורו. נשמרים
  /// בין שאילתות: ה-AltToc הגלובלי מביא אלפי שורות מעשרות ספרים בלבד.
  FindRefBookRank _officialBookRank(int bookId, String title) {
    final path =
        (getCategoryPathSync ??
        ReferenceBooksCache.instance.getCategoryPathForBookSync)(bookId);
    final generationEra = cachedEraOrder?.call(bookId);
    final cached = _bookRanks[bookId];
    if (cached != null &&
        cached.path == path &&
        cached.generationEra == generationEra &&
        cached.title == title) {
      return cached.rank;
    }
    final rank = _bookRankFor(path, title, generationEra: generationEra);
    _bookRanks[bookId] = (
      path: path,
      generationEra: generationEra,
      title: title,
      rank: rank,
    );
    return rank;
  }

  static FindRefBookRank _bookRankFor(
    String? categoryPath,
    String title, {
    int? generationEra,
  }) {
    final pathEra = categoryPath == null
        ? CommentaryEra.other
        : ReferenceBooksCache.eraFromCategoryPath(categoryPath);
    return (
      foundationalTier: FoundationalBookClassifier.classify(
        categoryPath,
        title,
      ),
      // נתיב בלי תיקיית דור ("כללי הש״ס") אינו קובע דור; אז מכריע book_generation,
      // כמו בספרייה. תיקיית דור מפורשת גוברת: הטבלה סותרת את עצמה שם.
      eraOrder: pathEra == CommentaryEra.other
          ? generationEra ?? pathEra.order
          : pathEra.order,
    );
  }

  /// מחזיר רשימת רשומות מפרשים זמינים עבור תוצאה, מוכנות לפתיחה ישירה.
  ///
  /// כל [DbCommentatorEntry.targetSegment] הוא `MIN(targetLineIndex)` על פני
  /// טווח הקטע — המיקום הראשון בספר המפרש על אותו קטע — או `null` אם ה-row
  /// אינו כולל `targetLineIndex`.
  ///
  /// המתודה רק מנקה כפילויות וממיינת לפי דורות; **חישוב טווח הקטע** (כותרת עד
  /// הכותרת הבאה, או כל הספר כשאין כותרות פנימיות) מתבצע ב-[fetchCommentatorRows]
  /// (בייצור: [SeforimRepository.getCommentatorsForReference]).
  ///
  /// PDFs / ספרים מחוץ ל-DB (bookId <= 0) / ספרים שאינם רשמיים — ריק מיידית:
  /// ה-bookId/sourceLineId שלהם שייכים למסד אחר ולא מתאימים ל-link table של
  /// ה-DB הראשי — שאילתה תחזיר מפרשים שגויים.
  ///
  /// תוצאות נשמרות בקאש בזיכרון לאורך חיי ה-repository.
  Future<List<DbCommentatorEntry>> getCommentatorsForResult(
    DbReferenceResult ref,
  ) async {
    if (ref.isPdf || ref.bookId <= 0 || !ref.source.isOfficial) return const [];

    final cacheKey = commentatorsKeyFor(ref);
    await _currentVisibility();
    final cached = _commentatorsCache.remove(cacheKey);
    if (cached != null) return _commentatorsCache[cacheKey] = cached;

    final repository = SqliteDataProvider.instance.repository;
    final fetchFn =
        fetchCommentatorRows ??
        (repository == null
            ? null
            : (DbReferenceResult r) => repository.getCommentatorsForReference(
                bookId: r.bookId,
                bookTitle: r.title,
                sourceLineId: r.sourceLineId,
                startLineIndex: r.segment.toInt(),
                level: r.tocLevel,
                isAltToc: r.isAltToc,
                isSourceLine: r.isSourceLine,
              ));

    if (fetchFn == null) return const [];

    final rows = await fetchFn(ref);
    final currentVisibility = await _currentVisibility();

    // dedupe על `(title, bookId)` ולא רק `title`: שני מפרשים שונים יכולים
    // לחלוק אותה כותרת ולהיבדל ב-`targetBookId` (למשל "רש"י" שיש לו
    // book records נפרדים על תורה ועל גמרא). dedupe לפי title בלבד היה מוחק
    // אחד מהם ומבטל את הנתון שבזכותו הצרכן יודע לאיזה ספר ללכת.
    //
    // עבור rows ישנים שאין להם `targetBookId` (תאימות לאחור), המפתח (title, null)
    // יחיד — כך שכפילויות אמיתיות עם אותו ספר חסר-id עדיין מסוננות.
    final entries = <({String title, int? bookId, int? segment})>[];
    final seen = <(String, int?)>{};
    for (final row in rows) {
      final title = row['targetBookTitle'] as String?;
      if (title == null || title.isEmpty) continue;
      final int? bookId = row['targetBookId'] as int?;
      if (!currentVisibility.allowsCommentator(title, bookId)) continue;
      if (!seen.add((title, bookId))) continue;

      // `targetLineIndex` — המיקום המקביל הראשון בספר המפרש על פני הקטע.
      final int? segment = row['targetLineIndex'] as int?;
      entries.add((title: title, bookId: bookId, segment: segment));
    }

    if (entries.isEmpty) {
      _cacheCommentators(cacheKey, const []);
      return const [];
    }

    // מיון לפי סדר הדורות (תורה → חז"ל → ראשונים → אחרונים → מודרני → שאר),
    // ובתוך כל דור — אלפביתי. תואם להתנהגות תפריט המפרשים ב-text-book viewer.
    final eraOrders = await _eraOrdersFor(entries);
    final indices = List<int>.generate(entries.length, (i) => i)
      ..sort((a, b) {
        final ea = eraOrders[a];
        final eb = eraOrders[b];
        if (ea != eb) return ea.compareTo(eb);
        return entries[a].title.compareTo(entries[b].title);
      });
    final sorted = [
      for (final i in indices)
        DbCommentatorEntry(
          title: entries[i].title,
          bookId: entries[i].bookId,
          targetSegment: entries[i].segment,
        ),
    ];

    if (respectHiddenLibrary &&
        currentVisibility.selection != const HiddenLibraryStore().load()) {
      return const [];
    }
    _cacheCommentators(cacheKey, sorted);
    return sorted;
  }

  void _cacheCommentators(String key, List<DbCommentatorEntry> entries) {
    _commentatorsCache
      ..remove(key)
      ..[key] = entries;
    if (_commentatorsCache.length > _maxCommentatorsCacheEntries) {
      _commentatorsCache.remove(_commentatorsCache.keys.first);
    }
  }

  /// הקאש מכריע לכל מפרש עם מזהה; השאר נפתרים לפי שם בבקשה מאוגדת אחת.
  Future<List<int>> _eraOrdersFor(
    List<({String title, int? bookId, int? segment})> entries,
  ) async {
    final orders = [
      for (final e in entries)
        e.bookId == null ? null : cachedEraOrder?.call(e.bookId!),
    ];
    final missing = [
      for (var i = 0; i < entries.length; i++)
        if (orders[i] == null) i,
    ];
    if (missing.isNotEmpty) {
      final titles = [for (final i in missing) entries[i].title];
      final eras =
          await (getBookEras?.call(titles) ??
              Future.wait(titles.map(CommentaryService.getBookEra)));
      for (var k = 0; k < missing.length; k++) {
        orders[missing[k]] = eras[k].order;
      }
    }
    return [for (final order in orders) order!];
  }

  /// [preferences] — העדפות אישיות לדירוג; רק חלונית האיתור מעבירה אותן.
  /// בלעדיהן הסדר דטרמיניסטי ואינו תלוי במשתמש.
  Future<List<DbReferenceResult>> findRefs(
    String ref, {
    bool includePersonalBooks = false,
    FindRefPreferences? preferences,
  }) {
    if (_disposed) return Future.error(const FindRefQueryCancelled());
    cancelPendingSearch();
    return _runSearch(
      ref,
      includePersonalBooks: includePersonalBooks,
      preferences: preferences,
    );
  }

  /// כמו [findRefs] בלי לבטל איתורים קודמים — לקוראים שמריצים כמה במקביל
  /// (תוספים). עדיין מתבטל ב-[cancelPendingSearch], ב-[findRefs] וב-dispose.
  /// לעולם אינו מותאם אישית: תוסף חייב לקבל אותו סדר אצל כל משתמש.
  /// [respectHidden] מסנן ספרים מוסתרים בקריאה הזו גם כש-[respectHiddenLibrary]
  /// כבוי.
  Future<List<DbReferenceResult>> findRefsConcurrently(
    String ref, {
    bool includePersonalBooks = false,
    bool respectHidden = false,
  }) {
    if (_disposed) return Future.error(const FindRefQueryCancelled());
    return _runSearch(
      ref,
      includePersonalBooks: includePersonalBooks,
      respectHidden: respectHidden,
    );
  }

  Future<List<DbReferenceResult>> _runSearch(
    String ref, {
    required bool includePersonalBooks,
    bool respectHidden = false,
    FindRefPreferences? preferences,
  }) {
    final generation = _searchGeneration;
    return runZoned(
      () => _findRefs(
        ref,
        includePersonalBooks: includePersonalBooks,
        respectHidden: respectHidden,
        preferences: preferences,
      ),
      zoneValues: {_searchGenerationZoneKey: generation},
    );
  }

  /// "אין ספרייה" מול "עוד לא עלתה": רשימה ריקה הייתה מוצגת כ"לא נמצא ספר",
  /// וקובץ חסר שמדווח כ"לא מוכן" משאיר את המשתמש בהמתנה לנצח.
  Future<Never> _throwLibraryUnavailable() async {
    final dbExists = await _awaitCurrent(
      libraryDatabaseExists?.call() ??
          File(DatabaseConstants.getDatabasePath()).exists(),
    );
    if (!dbExists) throw const ReferenceLibraryMissingException();
    throw const ReferenceLibraryNotReadyException();
  }

  /// מילה שמכריעה בין משנה לגמרא (issue #8411): מחפשים בלעדיה ומשמיטים את
  /// הצד האחר, גם כשלא נשאר דבר ("רש"י שבת כג ב במשנה"). מילה בתחילה שהספרייה
  /// מכירה כחלק משם ספר ("הש"ס עירובין" = גליון הש"ס, "גמרא ברכות") אינה
  /// מכריעה: השאילתה כפי שהיא כבר מוצאת את הספר.
  Future<List<DbReferenceResult>> _findRefs(
    String rawRef, {
    bool includePersonalBooks = false,
    bool respectHidden = false,
    FindRefPreferences? preferences,
  }) async {
    Future<List<DbReferenceResult>> search(String query) => _findRefsExpanded(
      query,
      includePersonalBooks: includePersonalBooks,
      respectHidden: respectHidden,
      preferences: preferences,
    );
    final decided = findRefTalmudLayerWord(rawRef);
    if (decided == null) return search(rawRef);
    if (decided.atStart) {
      final word = rawRef.trim().split(RegExp(r'\s+')).first;
      final literal = await search(rawRef);
      if (literal.any(
        (r) => _isSpecificReference(r) && _nameContainsWord(r, word),
      )) {
        return literal;
      }
    }
    final all = await search(decided.query);
    final results = [
      for (final r in all)
        if (!_isOtherTalmudLayer(r, decided.layer)) r,
    ];
    if (decided.layer == FindRefTalmudLayer.mishna &&
        !results.any(_isSpecificReference)) {
      // אין משנה ולא פרק כזה, אבל יש דף כזה: המשנה שבדף, כמו בלי המילה
      // ("סוטה מט ב משנה", "בבלי שבת ב א משנה"). דף של מפרש לבדו
      // אינו מזהה משנה שבדף.
      final daf = [
        for (final r in all)
          if (_isSpecificReference(r)) r,
      ];
      final hasTractateDaf = daf.any((r) {
        final tier = _officialBookRank(r.bookId, r.title).foundationalTier;
        return tier == 3 || tier == 4;
      });
      if (hasTractateDaf &&
          !results.any((r) => _rootCategory(r.bookId) == 'משנה')) {
        return daf;
      }
      // מה שנשאר מהבבלי רק בהתאמה חלקית של כותרת אינו משנה ("שבת קיג ב
      // משנה": "פסקי תוספות על שבת פירוש קיג" נמצא רק לפי המספר).
      if (results.every((r) => _rootCategory(r.bookId) == 'תלמוד בבלי')) {
        return const [];
      }
    }
    return results;
  }

  /// האם [word] (גם בלי אות שימוש, וגם כקיצור: "גמ'") היא מילה משם הספר של
  /// [r] או המילה הראשונה של אחד מכינוייו: "הש"ס" ב"גליון הש"ס על עירובין",
  /// "גמרא" בכינוי "גמרא ברכות".
  static bool _nameContainsWord(DbReferenceResult r, String word) {
    final plain = normalizeForFindRefMatch(word);
    final forms = {
      plain,
      for (final prefix in const ['ב', 'ה', 'ו', 'וב', 'וה'])
        if (plain.length > prefix.length + 1 && plain.startsWith(prefix))
          plain.substring(prefix.length),
    };
    bool matches(String token) =>
        forms.any((f) => f.length > 1 && token.startsWith(f));
    // הנרמול הופך נקודה לרווח: הכינוי "ש.ס. מכות" מתחיל ב"ש ס".
    return normalizeForFindRefMatch(r.title).split(' ').any(matches) ||
        AcronymsCache.instance
            .aliasesFor(r.source, r.bookId, r.title)
            .any((alias) => matches(normalizeForFindRefMatch(alias)));
  }

  bool _isOtherTalmudLayer(DbReferenceResult r, FindRefTalmudLayer layer) {
    if (r.source != BookSource.official) return false;
    final root = _rootCategory(r.bookId);
    return switch (layer) {
      FindRefTalmudLayer.gemara => root == 'משנה',
      // מסכתות קטנות ("אבות דרבי נתן") הן בתיקיית הבבלי, בלי דפים.
      FindRefTalmudLayer.mishna =>
        (root == 'תלמוד בבלי' || root == 'תלמוד ירושלמי') &&
            r.reference.contains('דף'),
    };
  }

  Future<List<DbReferenceResult>> _findRefsExpanded(
    String rawRef, {
    required bool includePersonalBooks,
    required bool respectHidden,
    FindRefPreferences? preferences,
  }) async {
    final ref = expandQueryAmudMarks(rawRef);
    final expanded = expandQueryLocatorAbbreviations(ref);
    final namedLaws = namedLawsCitation(ref);
    Future<List<DbReferenceResult>> search(String query) => _findRefsForQuery(
      query,
      includePersonalBooks: includePersonalBooks,
      respectHidden: respectHidden,
      preferences: preferences,
    );
    final literalResults = await search(ref);
    if ((expanded == ref && namedLaws == null) ||
        literalResults.any(_isSpecificReference)) {
      return literalResults;
    }

    final expandedResults = expanded == ref
        ? literalResults
        : await search(expanded);
    if (namedLaws == null || expandedResults.any(_isSpecificReference)) {
      return expandedResults.isEmpty ? literalResults : expandedResults;
    }

    final namedResults = await _findRefsForQuery(
      ref,
      includePersonalBooks: false,
      respectHidden: respectHidden,
      preferences: preferences,
      namedLaws: namedLaws,
    );
    if (namedResults.isNotEmpty) return namedResults;
    return expandedResults.isEmpty ? literalResults : expandedResults;
  }

  /// מזהה ציטוט פרק והלכה גם לצורך מפתח החיפוש, בלי לנתח טקסט של דיבור מתחיל.
  static NamedLawsCitation? namedLawsCitation(String ref) {
    final citation = parseNamedLawsCitation(ref);
    if (citation == null) return null;
    final tokens = normalizeForFindRefMatch(ref).split(' ');
    return _detectDibburQuery(tokens) == null ? citation : null;
  }

  static bool _isSpecificReference(DbReferenceResult result) =>
      result.isSourceLine || (result.tocLevel > 0 && !result.isPartialTocMatch);

  Future<List<DbReferenceResult>> _findRefsForQuery(
    String ref, {
    required bool includePersonalBooks,
    required bool respectHidden,
    FindRefPreferences? preferences,
    NamedLawsCitation? namedLaws,
  }) async {
    final names = namedLaws == null ? null : _namedLawsNames(namedLaws);
    final query = _parseQuery(
      namedLaws == null
          ? ref
          : '${names!.name} פרק ${namedLaws.chapter} הלכה ${namedLaws.halakha}',
    );
    if (query == null) return const [];
    var queryTokens = query.tokens;

    final SeforimRepository? repository =
        SqliteDataProvider.instance.repository;
    if (repository == null && getTocEntriesForReference == null) {
      debugPrint('[FindRef] Database not initialized');
      await _throwLibraryUnavailable();
    }
    await _ensureReferenceBooksLoaded();

    final visibility = await _currentVisibility(respectHidden: respectHidden);
    final personal = preferences == null || preferences.isEmpty
        ? null
        : _PersonalRanking(
            preferences,
            preferences.bases.isEmpty
                ? const {}
                : await _awaitCurrent(_getBaseBooks()),
          );
    // בדיקת הגרסה ב-worker רצה בזמן הזיהוי הרשמי, ולא אחריו.
    final userBooks = includePersonalBooks
        ? (_loadUserBooks()..ignore())
        : null;

    var books = _BookSearch(
      injected: searchReferenceBooks,
      queryTokens: queryTokens,
      visibility: visibility,
    );
    _FindRefSearch searchFor(
      List<String> tokens,
      _BookSearch books,
      _BookDetection detection,
    ) => _FindRefSearch(
      rawQuery: query.ref,
      queryTokens: tokens,
      dibburPrefix: query.dibbur?.prefix,
      visibility: visibility,
      books: books,
      detection: detection,
      bookMatchRanks: _bookMatchRanks(detection, tokens),
      includePersonalBooks: includePersonalBooks,
      userBooks: userBooks,
      personal: personal,
    );

    // מצב "דור + נושא": "ראשונים סנהדרין" / "סנהדרין ראשונים" → כל הראשונים על
    // סנהדרין. בלי תוצאות — נופלים למסלול הרגיל.
    final eraQuery = namedLaws == null ? _detectEraQuery(queryTokens) : null;
    if (eraQuery != null) {
      final eraResults = await _awaitCurrent(
        _findByEra(eraQuery.era, eraQuery.topicTokens, visibility, personal),
      );
      if (eraResults.isNotEmpty) {
        final available = _maxResultCap - eraResults.length;
        if (!includePersonalBooks || available <= 0) return eraResults;
        final search = searchFor(queryTokens, books, (
          hits: const [],
          phraseTokenCount: 0,
          secondaryPhraseTokenCount: const {},
        ));
        final secondary = <DbReferenceResult>[];
        await _addSecondaryBookResults(secondary, search);
        if (secondary.isEmpty) return eraResults;
        final ranked = _rankResults(
          suppressDeeperVariants(
            _dedupeRefs(secondary, queryTokens: queryTokens),
          ),
          queryTokens,
          bookMatchRanks: search.bookMatchRanks,
          rawQuery: query.ref,
          personal: personal,
        );
        // רק ספר שכל מילות השאילתה בשמו (או בתיקייה ובכותרת) קודם לספרי
        // הדור. "ראש" הוא גם תחילת "ראשונים", ובלי זה "ראשונים ראש השנה"
        // הקדים כל ספר אישי ששמו "ליקוטי ראשונים ...".
        final words = _nameWords(ref);
        final first = <DbReferenceResult>[], last = <DbReferenceResult>[];
        for (final result in ranked) {
          final names = _nameWords(
            '${result.bookPath} ${result.title} ${result.reference}',
          );
          final namesQuery = words.every(
            (w) => names.any((n) => _startsWithWord(n, w)),
          );
          (namesQuery ? first : last).add(result);
        }
        return [
          ...first.take(available),
          ...eraResults,
          if (first.length < available) ...last.take(available - first.length),
        ];
      }
    }

    Future<List<DbReferenceResult>> resultsFor(
      List<String> tokens,
      _BookSearch books,
      _BookDetection detection,
    ) {
      final search = searchFor(tokens, books, detection);
      return tokens.length == 1
          ? _singleWordResults(search)
          : _multiWordResults(search, repository);
    }

    if (namedLaws case final citation?) {
      final (:name, :alias, :section) = names!;
      List<ReferenceBookHit> exactBooks(String form) => [
        for (final hit in books.search(form, limit: books.bookSearchLimit))
          if (hit.bookId > 0 &&
              hit.namesBookExactly &&
              hit.normalizedTitle.endsWith(' $section'))
            hit,
      ];
      final withMarker = exactBooks(name);
      final hits = withMarker.isEmpty && alias != null
          ? exactBooks(alias)
          : withMarker;
      if (hits.length != 1) return const [];
      final hit = hits.single;
      final detection = (
        hits: hits,
        phraseTokenCount: _tokenize(name).length,
        secondaryPhraseTokenCount: const <ReferenceBookHit, int>{},
      );
      final results = await resultsFor(queryTokens, books, detection);
      return [
        for (final result in results)
          if (result.bookId == hit.bookId &&
              (result.isSourceLine
                  ? buildLineRefKey(result.reference, [result.title]) ==
                        '${citation.chapter} ${citation.halakha}'
                  : !result.isPartialTocMatch &&
                        _normalizeForMatch(result.reference) ==
                            '${hit.normalizedTitle} '
                                'פרק ${citation.chapter} הלכה ${citation.halakha}'))
            result,
      ];
    }
    var detection = _detectBooks(books, queryTokens);
    // קידומת סוגה אינה נגרעת משם מדויק ("שו"ת חתם סופר").
    // בשאר המקרים הזיהוי בלעדיה גובר רק כשהוא מכסה יותר טוקנים.
    if (queryTokens.length > 1 &&
        _genrePrefixes.contains(queryTokens.first) &&
        !_namesBookExactly(detection)) {
      final stripped = queryTokens.sublist(1);
      final retryBooks = _BookSearch(
        injected: searchReferenceBooks,
        queryTokens: stripped,
        visibility: visibility,
      );
      final retry = _detectBooks(retryBooks, stripped);
      if (retry.hits.isNotEmpty &&
          retry.phraseTokenCount > detection.phraseTokenCount) {
        (queryTokens, books, detection) = (stripped, retryBooks, retry);
      }
    }

    final results = await resultsFor(queryTokens, books, detection);
    final soleResult = results.singleOrNull;
    // שו"ת/תשובות עוברים קודם בהחלפת הסוגה, שמוצאת את השם המלא.
    if (queryTokens.length > 1 &&
        query.dibbur == null &&
        !_genrePrefixes.contains(query.tokens.first) &&
        (results.isEmpty ||
            (soleResult != null &&
                detection.phraseTokenCount == queryTokens.length &&
                _isExactAliasBookResult(soleResult, detection)))) {
      final truncated = _truncatedLastWordHits(books, queryTokens);
      // "נימוקי יוסף בב": הכינוי לבבא בתרא נשאר ראשון, ואחריו השלמות ל"בב".
      if (soleResult != null) {
        truncated.removeWhere(
          (hit) => !hit.acronymLastWordTruncated || hit.matchesExactAlias,
        );
      }
      if (truncated.isNotEmpty) {
        final completions = await _awaitCurrent(
          _enrichWithPaths(
            _rankResults(
              [for (final hit in truncated) _bookResult(hit)],
              queryTokens,
              bookMatchRanks: _bookMatchRanks((
                hits: truncated,
                phraseTokenCount: queryTokens.length,
                secondaryPhraseTokenCount: const {},
              ), queryTokens),
              rawQuery: query.ref,
            ),
          ),
        );
        return [
          ...results,
          ...completions.take(_maxResultCap - results.length),
        ];
      }
    }
    final original = query.tokens;
    if (results.isNotEmpty ||
        original.length < 2 ||
        !_genrePrefixes.contains(original.first)) {
      return results;
    }
    throwIfSearchCancelled();
    // "שו"ת הב"ח" הוא "תשובות בית חדש": בלי תוצאה מנסים את הסוגה השנייה.
    // מילת הסוגה לבדה אינה מזהה ספר.
    final swapped = [
      _genrePrefixes.firstWhere((g) => g != original.first),
      ...original.skip(1),
    ];
    final swappedBooks = _BookSearch(
      injected: searchReferenceBooks,
      queryTokens: swapped,
      visibility: visibility,
    );
    final swappedDetection = _detectBooks(swappedBooks, swapped);
    if (swappedDetection.phraseTokenCount < 2) return results;

    final swappedResults = await resultsFor(
      swapped,
      swappedBooks,
      swappedDetection,
    );
    if (query.dibbur != null ||
        swappedDetection.phraseTokenCount != swapped.length) {
      return swappedResults;
    }
    // בהחלפת סוגה, שם או כינוי מלא עדיפים על כינוי ארוך שרק מתחיל
    // באותן מילים ("תשובות בח" לעומת "תשובות הבח על רי״ף תענית").
    final exactBooks = {
      for (final hit in swappedDetection.hits)
        if (hit.namesBookExactly)
          _bookKey(BookSource.official, hit.bookId, hit.filePath),
    };
    if (exactBooks.isEmpty) return swappedResults;
    final exactResults = [
      for (final result in swappedResults)
        if (exactBooks.contains(
          _bookKey(result.source, result.bookId, result.filePath),
        ))
          result,
    ];
    return exactResults.isEmpty ? swappedResults : exactResults;
  }

  ({String name, String? alias, String section}) _namedLawsNames(
    NamedLawsCitation citation,
  ) {
    final subject = _normalizeForMatch(citation.book);
    final book = bookNameMatchForm(subject) == 'רמבם' ? 'משנה תורה' : subject;
    final laws = _normalizeForMatch(citation.section);
    final section = 'הלכות $laws';
    // הקורא עשוי להעביר כותרת שכבר כוללת את שם ההלכות.
    if (book.endsWith(' $section')) {
      return (name: book, alias: null, section: section);
    }
    return (name: '$book $section', alias: '$book $laws', section: section);
  }

  static const _genrePrefixes = {'שות', 'תשובות'};

  static bool _isExactAliasBookResult(
    DbReferenceResult result,
    _BookDetection detection,
  ) =>
      result.source.isOfficial &&
      result.reference == result.title &&
      result.segment == 0 &&
      result.sourceLineId == 0 &&
      !result.isAltToc &&
      !result.isSourceLine &&
      !result.isCategoryMatch &&
      !result.isPartialTocMatch &&
      detection.hits.any(
        (hit) =>
            hit.matchesExactAlias &&
            hit.bookId == result.bookId &&
            (hit.bookId > 0 || hit.filePath == result.filePath),
      );

  /// ספרים שכל מילות השאילתה הן תחיליות רצופות בשמם, למשל "נימוקי יוסף בבא ק".
  List<ReferenceBookHit> _truncatedLastWordHits(
    _BookSearch books,
    List<String> queryTokens,
  ) {
    return [
      // הצירוף שכבר בסריקה המשותפת; ההתאמה לכל השאילתה נבדקת כאן.
      for (final hit in books.search(
        queryTokens.take(books.maxPhraseTokens).join(' '),
        limit: books.bookSearchLimit,
      ))
        if (hit.matchRank == 4
            ? _phraseAppearsAsTokens(
                bookNameMatchForm(hit.matchedTerm ?? '').split(' '),
                queryTokens,
              )
            : hit.matchRank <= 2 &&
                  _phraseAppearsAsTokens(hit.titleTokens, queryTokens))
          hit,
    ];
  }

  /// הטוקנים המנורמלים של השאילתה; `null` כשלא נשאר בה דבר לחפש.
  ({
    String ref,
    List<String> tokens,
    ({List<String> headTokens, String prefix})? dibbur,
  })?
  _parseQuery(String ref) {
    final cleanedQuery = _normalizeForMatch(ref);
    if (cleanedQuery.isEmpty) return null;
    final tokens = _tokenize(cleanedQuery);
    if (tokens.isEmpty) return null;

    // "תוספות ברכות ד"ה מאימתי": הזנב שאחרי הסמן נפתר מול `line_dh`, והראש
    // ממשיך במסלול הרגיל — כאילו הוקלד שם הספר לבדו.
    final dibbur = _detectDibburQuery(tokens);
    return (
      ref: ref,
      tokens: _collapseSmallSeif(dibbur?.headTokens ?? tokens),
      dibbur: dibbur,
    );
  }

  Future<void> _ensureReferenceBooksLoaded() async {
    bool cacheLoaded() =>
        isReferenceBooksCacheLoaded?.call() ??
        ReferenceBooksCache.instance.isLoaded;
    if (isReferenceBooksCacheLoaded?.call() ??
        !ReferenceBooksCache.instance.needsWarmUp) {
      return;
    }
    await _awaitCurrent(
      warmUpReferenceBooksCache?.call() ??
          ReferenceBooksCache.instance.warmUp(),
    );
    // ה-warmUp חוזר בלי לזרוק גם כשהוא נכשל (DB נעול, יציאה ממצב שינה).
    // בלי הבדיקה השנייה נחפש על מטמון ריק ונדווח "לא נמצא ספר".
    if (!cacheLoaded()) await _throwLibraryUnavailable();
  }

  /// אילו ספרים השאילתה מזכירה, ובכמה מטוקני הראש השתמש שם הספר.
  _BookDetection _detectBooks(_BookSearch books, List<String> queryTokens) {
    var bookQueryTokenCount = 1;
    List<ReferenceBookHit> bookHits = const <ReferenceBookHit>[];

    // hits ב-matchRank=2 ("contains") נשמרים כצובר לכל אורך הלולאה: הם
    // לגיטימיים — פרשנויות כמו "פני יהושע על בבא קמא" כשמחפשים "בבא קמא" —
    // אבל לא ראויים "לתפוס" את ה-bookQueryTokenCount, כי הם לא התאמה ישירה
    // של תחילת הכותרת. אם אין hits ראשיים (matchRank<=1 או ==3) באף n, הם
    // עדיין יוצרפו לתוצאות אבל ה-loop ימשיך לנסות n קטן יותר כדי למצוא
    // התאמה ישירה לספר עצמו (למשל "בראשית" עבור "בראשית א").
    final secondaryHits = <ReferenceBookHit>[];

    // אורך ה-phrase שהתיר כל hit משני — הם נאספים ב-n גדול מזה שנקבע לבסוף
    // ב-bookQueryTokenCount, ובליעת ה-prefix שלהם חייבת את ה-n שלהם עצמם.
    final secondaryPhraseTokenCount = <ReferenceBookHit, int>{};

    // צירוף-תחילית מ-n שאין בו primary ("רמב"ם מאכלות" ⊂ "רמב"ם מאכלות אסורות"):
    // ב-n=1 הוא קודם לכל ה-hits, שאחרת היה נחתך בתקרת ה-TOC.
    final longerPrefixHits = <(int, String), ReferenceBookHit>{};

    for (var n = books.maxPhraseTokens; n >= 1; n--) {
      final phrase = queryTokens.take(n).join(' ');
      final hits = books.search(phrase, limit: books.bookSearchLimit);
      if (hits.isEmpty) continue;

      // For single-token queries, keep all hits as usual.
      if (n == 1) {
        bookHits = [
          ...longerPrefixHits.values,
          for (final hit in hits)
            if (!longerPrefixHits.containsKey((hit.bookId, hit.filePath))) hit,
        ];
        bookQueryTokenCount = n;
        break;
      }

      // For multi-token phrases:
      //   matchRank=3 (complete acronym) — תמיד מקובל.
      //   matchRank=4 (acronym prefix) — נדחה כדי לא לבלוע טוקן-סעיף: "טור חושן"
      //     הוא prefix של ה-acronym "טור חושן משפט", וכ-book key לא היה משאיר
      //     remainingTokens לחיפוש TOC. החריג הוא
      //     [ReferenceBookHit.acronymTailIsTitleWords] — ראו למטה.
      //   matchRank=5 (acronym contains) — נדחה.
      //   matchRank=0,1,2 — מקובלים אם טוקני ה-phrase מופיעים כסיקוונס רציף
      //     ב-titleTokens (לאו דווקא בתחילת הכותרת). matchRank=2 נחשב
      //     "secondary" — מציפן בנפרד וממשיכים לחפש n קטן יותר; matchRank=0,1
      //     הם "primary" וגורמים ל-break.
      final phraseTokens = queryTokens.take(n).toList();
      final primaryHits = <ReferenceBookHit>[];

      // rank=4 שכל שאר מילות ראש-התיבות שלו הן מילות-כותרת ("רמב"ם תפילה" ⊂
      // "רמב"ם תפילה וברכת כהנים") — השאילתה מזהה את הספר במלואו, ולכן הוא
      // מצטרף ל-primary. אסור שהצירוף עצמו יגרום ל-break, שאחרת ספרים שנמצאים
      // ב-n קטן יותר ("רש"י בראשית" → "רש"י על בראשית") ייעלמו.
      final joinablePrefixHits = <ReferenceBookHit>[];

      for (final hit in hits) {
        if (hit.matchRank == 3) {
          primaryHits.add(hit);
          continue;
        }
        // התאמה מקורבת מצטרפת כמשנית בלבד, ובלי דרישת רצף-הטוקנים שהיא
        // נכשלת בה מעצם היותה מקורבת. אסור שתכריע אילו טוקנים הם שם הספר —
        // "חדושי הלכות" היה מקצץ אז את הטוקנים הלא-נכונים.
        if (hit.matchRank == ReferenceBooksCache.fuzzyMatchRank) {
          secondaryHits.add(hit);
          secondaryPhraseTokenCount[hit] = n;
          continue;
        }
        if (hit.matchRank >= 4 && hit.spellingVariantTitleIndex == null) {
          if (hit.matchRank == 4 && hit.acronymTailIsTitleWords) {
            joinablePrefixHits.add(hit);
          }
          continue;
        }
        final titleTokens = hit.titleTokens;
        if (!_phraseAppearsAsTokens(titleTokens, phraseTokens)) continue;
        if ((hit.matchRank == 2 || hit.spellingVariantTitleIndex != null) &&
            hit.spellingVariantTitleIndex != 0) {
          secondaryHits.add(hit);
          secondaryPhraseTokenCount[hit] = n;
        } else {
          primaryHits.add(hit);
        }
      }

      // מילה קטועה נדחית מפני ספר שהשאילתה מזהה במילים שלמות ("רמב"ם נזיר"
      // הוא כינוי מדויק של "רמב"ם על משנה נזיר", ולא קטיעה של "נזירות").
      if (hits.any(
        (h) =>
            h.matchRank == 3 ||
            (h.matchRank == 4 &&
                h.acronymTailIsTitleWords &&
                !h.acronymLastWordTruncated),
      )) {
        joinablePrefixHits.removeWhere((h) => h.acronymLastWordTruncated);
      }

      if (primaryHits.isNotEmpty &&
          !_shorterPhraseNamesSameBooks(books, phraseTokens, primaryHits)) {
        bookHits = [...primaryHits, ...joinablePrefixHits];
        bookQueryTokenCount = n;
        break;
      }
      for (final hit in joinablePrefixHits) {
        final key = (hit.bookId, hit.filePath);
        if (longerPrefixHits.containsKey(key)) continue;
        longerPrefixHits[key] = hit;
        secondaryPhraseTokenCount[hit] = n;
      }
    }

    // "זוהר בראשית דף לו": הצירוף הוא ראש-תיבות של מהדורה אחת ("הזוהר המתורגם -
    // בראשית") ולכן הלולאה נעצרת עליו, אבל בציטוט דף הטוקן השני יכול להיות
    // פרשה בתוך ספר שכותרתו הטוקן הראשון לבדו. מצרפים גם את הפירוש הקצר.
    // שם שבלע את כל השאילתה ("שיטה מקובצת ב"מ") אינו משאיר דף לצטט.
    if (bookQueryTokenCount > 1 &&
        bookQueryTokenCount < queryTokens.length &&
        _isSectionThenDafCitation(queryTokens.sublist(1))) {
      final seen = {
        for (final hit in [...bookHits, ...secondaryHits])
          (hit.bookId, hit.filePath),
      };
      for (final hit in books.search(queryTokens.first, limit: 50)) {
        if (!seen.add((hit.bookId, hit.filePath))) continue;
        secondaryHits.add(hit);
        secondaryPhraseTokenCount[hit] = 1;
      }
    }

    // התאמה מקורבת לספר שזוהה גם במילים בולעת את הזנב ("חזוא טהרות טהרות").
    final exactBooks = {for (final hit in bookHits) (hit.bookId, hit.filePath)};
    secondaryHits.removeWhere(
      (hit) =>
          bookQueryTokenCount > 1 &&
          hit.matchRank == ReferenceBooksCache.fuzzyMatchRank &&
          exactBooks.contains((hit.bookId, hit.filePath)),
    );

    // ה-secondary בסוף, כך שיופיעו אחרי ה-primary בדירוג — גם כשאין primary.
    if (secondaryHits.isNotEmpty) {
      bookHits = [...bookHits, ...secondaryHits];
    }
    return (
      hits: bookHits,
      phraseTokenCount: bookQueryTokenCount,
      secondaryPhraseTokenCount: secondaryPhraseTokenCount,
    );
  }

  static bool _namesBookExactly(_BookDetection detection) =>
      detection.phraseTokenCount > 1 &&
      detection.hits.any(
        (hit) =>
            hit.namesBookExactly &&
            !detection.secondaryPhraseTokenCount.containsKey(hit),
      );

  /// מספר בסוף כינוי מילולי נשאר מיקום אם הכינוי הקצר מזהה את אותם ספרים.
  /// בכותרת מדויקת או בכינוי נגזר מלא המספר שייך לשם הספר.
  static bool _shorterPhraseNamesSameBooks(
    _BookSearch books,
    List<String> phraseTokens,
    List<ReferenceBookHit> primaryHits,
  ) {
    if (phraseTokens.length < 2 ||
        !isHebrewNumeral(phraseTokens.last) ||
        primaryHits.any(
          (hit) => hit.matchRank == 0 || hit.matchesDerivedAlias,
        )) {
      return false;
    }
    final named = {
      for (final hit in books.search(
        phraseTokens.take(phraseTokens.length - 1).join(' '),
        limit: books.bookSearchLimit,
      ))
        if (hit.namesBookExactly && (hit.matchRank <= 1 || hit.matchRank == 3))
          (hit.bookId, hit.filePath),
    };
    final primary = {for (final hit in primaryHits) (hit.bookId, hit.filePath)};
    return named.length == primary.length && named.containsAll(primary);
  }

  /// דרגת ההתאמה של שם הספר חייבת לשרוד עד למיון הסופי: תוצאה מקורבת
  /// אינה רשאית לדחוק כינוי מדויק רק בגלל סדר הספרייה או תקרת התוצאות.
  static Map<_BookKey, _BookMatchRank> _bookMatchRanks(
    _BookDetection detection,
    List<String> queryTokens, {
    BookSource source = BookSource.official,
    Map<_BookKey, _BookMatchRank>? into,
  }) {
    final bookMatchRanks = into ?? <_BookKey, _BookMatchRank>{};
    // שם ואחריו מיקום. כינוי שמשותף לכמה ספרים ("רשב"א") אינו שמו של אחד מהם.
    final named = <String, Set<_BookKey>>{};
    if (source.isOfficial && detection.phraseTokenCount < queryTokens.length) {
      for (final hit in detection.hits) {
        if (hit.namesBookExactly &&
            (hit.bookId > 0 || hit.filePath.isNotEmpty) &&
            !detection.secondaryPhraseTokenCount.containsKey(hit)) {
          (named[hit.normalizedTitle] ??= {}).add(
            _bookKey(source, hit.bookId, hit.filePath),
          );
        }
      }
    }
    final namedBooks = named.length == 1
        ? named.values.single
        : const <_BookKey>{};
    for (final hit in detection.hits) {
      if (hit.bookId > 0 || hit.filePath.isNotEmpty) {
        final key = _bookKey(source, hit.bookId, hit.filePath);
        final previous = bookMatchRanks[key];
        final rank = hit.spellingVariantTitleIndex != null && hit.matchRank == 2
            ? ReferenceBooksCache.fuzzyMatchRank
            : hit.matchRank;
        final phraseTokens = queryTokens
            .take(
              detection.secondaryPhraseTokenCount[hit] ??
                  detection.phraseTokenCount,
            )
            .toList(growable: false);
        final titleWords = hit.titleMatchTokens.map(bookNameMatchToken).toSet();
        bookMatchRanks[key] = (
          rank: previous == null || rank < previous.rank ? rank : previous.rank,
          // קטיעה ששרדה את [_detectBooks] מזהה את הספר כמו כינוי מלא (#5077).
          exactAlias:
              hit.matchesExactAlias ||
              (hit.matchRank == 4 && hit.acronymLastWordTruncated) ||
              (previous?.exactAlias ?? false),
          wholeName:
              hit.namesBookExactly ||
              (hit.matchRank == 4 && hit.acronymTailIsTitleWords) ||
              (rank != ReferenceBooksCache.fuzzyMatchRank &&
                  phraseTokens.isNotEmpty &&
                  phraseTokens.every(
                    (token) => titleWords.contains(bookNameMatchToken(token)),
                  )) ||
              (previous?.wholeName ?? false),
          namesBook: namedBooks.contains(key) || (previous?.namesBook ?? false),
        );
      }
    }
    return bookMatchRanks;
  }

  static DbReferenceResult _bookResult(
    ReferenceBookHit hit, {
    bool isCategoryMatch = false,
    bool isPartialTocMatch = false,
  }) => DbReferenceResult(
    title: hit.title,
    reference: hit.title,
    segment: 0,
    isPdf: hit.fileType == 'pdf',
    fileType: hit.fileType,
    filePath: hit.filePath,
    orderIndex: hit.orderIndex,
    bookId: hit.bookId,
    isCategoryMatch: isCategoryMatch,
    isPartialTocMatch: isPartialTocMatch,
  );

  static List<DbReferenceResult> _dibburResults(
    ReferenceBookHit hit,
    Map<int, List<_Dibbur>> dibburim,
  ) => [
    for (final dibbur in dibburim[hit.bookId] ?? const <_Dibbur>[])
      DbReferenceResult(
        title: hit.title,
        reference: '${hit.title} ד"ה ${dibbur.display}',
        segment: dibbur.lineIndex,
        fileType: hit.fileType,
        filePath: hit.filePath,
        orderIndex: hit.orderIndex,
        tocLevel: 3,
        bookId: hit.bookId,
        sourceLineId: dibbur.lineId,
        isSourceLine: true,
      ),
  ];

  /// מילה אחת: בלי חיפוש TOC פר-ספר, אבל כותרות AltToc קצרות נמצאות גלובלית
  /// ("נח" / "פרשת האזינו") — issue #983.
  Future<List<DbReferenceResult>> _singleWordResults(
    _FindRefSearch search,
  ) async {
    final queryTokens = search.queryTokens;
    final results = <DbReferenceResult>[];
    final directMatches = <DbReferenceResult>{};
    final dibburMatches = <DbReferenceResult>{};
    final dibburim = await _resolveDibburim(search, search.detection.hits);
    for (final hit in search.detection.hits) {
      final dibburResults = _dibburResults(hit, dibburim);
      dibburMatches.addAll(dibburResults);
      results
        ..addAll(dibburResults)
        ..add(_bookResult(hit));
    }

    if (queryTokens.first.length >= 2) {
      final start = results.length;
      await _awaitCurrent(
        _addGlobalAltTocMatches(
          results,
          queryTokens,
          maxRefTokens: 2,
          visibility: search.visibilityFilter,
        ),
      );
      directMatches.addAll(results.skip(start));
    }

    await _addSecondaryBookResults(results, search);

    final unique = _dedupeRefs(results, queryTokens: queryTokens);
    final ranked = _rankResults(
      unique,
      queryTokens,
      bookMatchRanks: search.bookMatchRanks,
      directMatches: directMatches,
      dibburMatches: dibburMatches,
      preserveSubstringTail: true,
      rawQuery: search.rawQuery,
      personal: search.personal,
    );
    return await _awaitCurrent(_enrichWithPaths(ranked));
  }

  bool _preferBavli(_BookDetection detection, List<String> queryTokens) =>
      detection.hits.any((hit) {
        if (!queryEndsWithBareNumber(
          queryTokens,
          bookTokenCount:
              detection.secondaryPhraseTokenCount[hit] ??
              detection.phraseTokenCount,
        )) {
          return false;
        }
        return hit.namesBookExactly &&
            hit.bookId > 0 &&
            _officialBookRank(hit.bookId, hit.title).foundationalTier == 3;
      });

  Future<List<DbReferenceResult>> _multiWordResults(
    _FindRefSearch search,
    SeforimRepository? repository,
  ) async {
    final queryTokens = search.queryTokens;
    final detection = search.detection;
    final preferBavli = _preferBavli(detection, queryTokens);
    final amudCitation =
        !search.isDibburQuery &&
            !queryLooksDafCitation(queryTokens) &&
            _amudMarkTokens(search.rawQuery) == 1 &&
            _preferBavli(
              detection,
              queryTokens.sublist(0, queryTokens.length - 1),
            )
        ? parseDafCitation(queryTokens.sublist(queryTokens.length - 2))
        : null;

    // כשהטוקן הראשון תפס ספרים רבים (כמו "ראש") בלי אקרוניום שמצמצם, הספר
    // המכוון עלול לשבת עמוק ברשימה ולהיחתך ע"י התקרה (למשל "ראש בבא בתרא"
    // בלי אקרוניום → הרא"ש על ב"ב במקום ~138). ממיינים כך שספרים שכותרתם
    // מכסה יותר מטוקני-השאילתה (מעבר לאותיות-מיקום בודדות) ייבדקו קודם.
    final titleCoverage = <ReferenceBookHit, int>{};
    final bookHits = _prioritizeByTitleCoverage(
      detection,
      queryTokens,
      titleCoverage,
    );
    final volumeRequirements = _volumeRequirements(bookHits, queryTokens);

    // אורך ה-phrase שזיהה כל hit: זה שנקבע בלולאה, או קצר יותר ל-hits שנאספו
    // בפירוש חלופי — חיתוך לפי האורך הגלובלי היה בולע להם טוקן-קטע.
    final remainingByHit = <ReferenceBookHit, List<String>>{};
    for (final hit in bookHits) {
      final phraseTokenCount =
          detection.secondaryPhraseTokenCount[hit] ??
          detection.phraseTokenCount;
      remainingByHit[hit] = _getRemainingTokens(
        queryTokens,
        hit.titleTokens,
        stripLeadingTokensCount: hit.matchRank >= 3
            ? _aliasPhraseLength(hit, queryTokens, phraseTokenCount)
            : 0,
        prefixMatchTokensCount: hit.matchRank >= 3 ? 0 : phraseTokenCount,
      );
    }

    final dibburim = await _resolveDibburim(
      search,
      bookHits,
      remainingByHit: remainingByHit,
    );
    final plans = await _planTocLookups(
      search,
      bookHits,
      remainingByHit,
      titleCoverage,
    );
    final tocResponses = plans.requests.isEmpty
        ? const <TocBatchResult>[]
        : await _awaitCurrent(_fetchTocBatch(repository, plans.requests));
    final titleSections = <int, String>{
      for (var i = 0; i < bookHits.length; i++)
        if (plans.plans[i].requestIndex case final index?)
          bookHits[i].bookId: ?_titleWordSection(
            bookHits[i],
            tocResponses[index].toc,
            remainingByHit[bookHits[i]]!,
          ),
    };
    final exactLines = await _awaitCurrent(
      _resolveExactLines(
        bookHits,
        remainingByHit,
        titleSections: titleSections,
        namedSectionBookIds: {
          ...titleSections.keys,
          for (var i = 0; i < bookHits.length; i++)
            if (plans.plans[i].requestIndex case final index?)
              if (_tocNamesSection(bookHits[i], tocResponses[index].toc))
                bookHits[i].bookId,
        },
        // זנב הדיבור כבר נחתך מהטוקנים, וספירת טווח מול השאילתה הגולמית
        // הייתה מודדת אותו.
        tokensAfterRange: search.isDibburQuery
            ? 0
            : _tokensAfterRange(search.rawQuery, queryTokens) +
                  _amudMarkTokens(search.rawQuery),
      ),
    );

    // התוצאות, בסדר הספרים.
    final results = <DbReferenceResult>[];
    final dibburMatches = <DbReferenceResult>{};
    final sameSectionMatches = <DbReferenceResult>{};
    for (var i = 0; i < bookHits.length; i++) {
      final hit = bookHits[i];
      final plan = plans.plans[i];
      final remainingTokens = remainingByHit[hit]!;
      if (hit.bookId == -1) {
        results.addAll(await _pdfHitResults(hit, plan, remainingTokens));
        continue;
      }
      final dibburResults = _dibburResults(hit, dibburim);
      dibburMatches.addAll(dibburResults);
      results.addAll(dibburResults);
      final requestIndex = plan.requestIndex;
      final hitResults = _dbHitResults(
        hit,
        remainingTokens,
        exactLines: exactLines[hit.bookId] ?? const <_ExactLine>[],
        toc: requestIndex == null ? null : tocResponses[requestIndex],
        isOverCap: plan.isOverCap,
      );
      if (plan.isSameSection) {
        final full = hitResults.where((ref) => !ref.isPartialTocMatch);
        sameSectionMatches.addAll(full);
        results.addAll(full);
        continue;
      }
      results.addAll(
        plan.isPromoted
            ? hitResults.where((ref) => !ref.isPartialTocMatch)
            : hitResults,
      );
    }

    bool wrongVolume(DbReferenceResult result) {
      final required = volumeRequirements[result.title];
      if (required == null) return false;
      final title = _tokenize(_normalizeForMatch(result.title));
      final path = _tokenize(_normalizeForMatch(result.reference));
      final location = listEquals(path.take(title.length).toList(), title)
          ? path.sublist(title.length)
          : path;
      final volumes = findRefVolumes(location).toList();
      return required.any(
        (part) => !volumes.any(
          (volume) => volume.unit == part.unit && volume.number == part.number,
        ),
      );
    }

    final directMatches = <DbReferenceResult>{};
    // AltToc גלובלי רק כשהלולאה הפר-ספר לא מצאה שום כותרת פנימית (AltToc או
    // TOC ברמה 2+), למשל "נח עליה ב" בלי שם ספר. אחרת התאמות ה-`every(contains)`
    // מספרים מוקדמים דוחקות תוצאות ספציפיות ("ברכות ב" מאבד את ה-PDF של ברכות).
    final perBookHasSpecificMatch = results.any(
      (r) =>
          (r.isAltToc || r.tocLevel >= 2) &&
          !sameSectionMatches.contains(r) &&
          !wrongVolume(r),
    );
    // ספר שנקרא בשמו ובראשי התיבות של מסכתו ("יונה ע"ז") — לא כותרת "דף עז".
    final namedWithTractateInitials = bookHits.any(
      (hit) =>
          remainingByHit[hit]!.isEmpty &&
          queryTokens.any((t) => _isTractateInitials(t, hit.titleTokens)),
    );
    // "פרשת" לבדה מזהה רק ספרים שהמילה בכינוי שלהם ("העמק דבר פרשת שמות"),
    // והפרשה המבוקשת נמצאת גם בשאר הספרים (#8617).
    final parashaWordOnly =
        detection.phraseTokenCount == 1 && queryTokens.first == 'פרשת';
    if ((!perBookHasSpecificMatch || parashaWordOnly) &&
        !namedWithTractateInitials) {
      final start = results.length;
      await _awaitCurrent(
        _addGlobalAltTocMatches(
          results,
          queryTokens,
          preferBavli: preferBavli,
          visibility: search.visibilityFilter,
        ),
      );
      directMatches.addAll(results.skip(start));
    }

    if (volumeRequirements.isNotEmpty) results.removeWhere(wrongVolume);
    await _addSecondaryBookResults(results, search);
    // ציון דף שלא נמצא, למשל בספר שממוספר בהלכות (פסקי הרא"ש, #8379): כשאין
    // שום תוצאה והספר שזוהה הכי טוב הוא אחד, הוא מוצע כתוצאה חלקית, כמו פרק
    // שאינו קיים. כמה ספרים באותה דרגה הם ניחוש, ונשארים בלי תוצאה, וכך גם
    // כותרת שרק מכילה את השאילתה (דירוג 2): "מסכת שקלים" אינו שמו של "מאירי
    // על מסכת שקלים", ראשי-תיבות שרק מכילים אותה (5) וכתיב מקורב (6): "צל"ח
    // מעילה" אינו "ציון לנפש חיה על מגילה".
    if (results.isEmpty) {
      final dafHits = [
        for (var i = 0; i < bookHits.length; i++)
          if (plans.plans[i].requestIndex != null &&
              !plans.plans[i].isSameSection &&
              const {
                'דף',
                'עמוד',
              }.contains(remainingByHit[bookHits[i]]!.first) &&
              parseDafCitation(remainingByHit[bookHits[i]]!) != null)
            bookHits[i],
      ];
      final best = dafHits.map((hit) => hit.matchRank).fold(999, min);
      final bestHits = dafHits.where((hit) => hit.matchRank == best);
      if (best != 2 && best < 5 && bestHits.length == 1) {
        results.add(_bookResult(bestHits.single, isPartialTocMatch: true));
      }
    }

    final unique = _dedupeRefs(results, queryTokens: queryTokens);
    final pruned = suppressDeeperVariants(unique);
    final ranked = _rankResults(
      pruned,
      namedParasha:
          search.detection.phraseTokenCount == queryTokens.indexOf('פרשת') &&
          search.detection.hits.any((hit) => hit.namesBookExactly),
      queryTokens,
      bookMatchRanks: search.bookMatchRanks,
      preferBavli: preferBavli,
      amudCitation: amudCitation,
      directMatches: directMatches,
      dibburMatches: dibburMatches,
      rawQuery: search.rawQuery,
      personal: search.personal,
    );
    // אחרי הדירוג והחיתוך: הרשימה נשארת כמות שהיא, והמיקום רק נוסף לראשה.
    final located =
        ranked.isEmpty ||
            search.isDibburQuery ||
            !search.books.source.isOfficial
        ? null
        : await _soleNamedLocation(search, repository);
    return await _awaitCurrent(
      _enrichWithPaths(withLocationFirst(located, ranked)),
    );
  }

  /// [located] בראש [ranked], בלי ההופעה שלו שם. ההשוואה כוללת את המסד:
  /// ספר מצורף באותו `bookId` ובאותה הפניה הוא ספר אחר.
  @visibleForTesting
  static List<DbReferenceResult> withLocationFirst(
    DbReferenceResult? located,
    List<DbReferenceResult> ranked,
  ) => [
    ?located,
    for (final r in ranked)
      if (located == null ||
          r.source != located.source ||
          r.bookId != located.bookId ||
          r.reference != located.reference)
        r,
  ];

  /// "דברים טו": הצירוף הארוך ("דברים טובים על קהלת") בלע מספר שהוא גם
  /// מיקום בספר ששמו המדויק הוא המילים שלפניו (#7955). המיקום מוחזר רק כשה-
  /// worker מוכיח מהמבנה של הספר שזה היעד היחיד שלו
  /// ([SeforimRepository.getSoleTocLocation]).
  Future<DbReferenceResult?> _soleNamedLocation(
    _FindRefSearch search,
    SeforimRepository? repository,
  ) async {
    final detection = search.detection;
    final queryTokens = search.queryTokens;
    final books = search.books;
    // שם או כינוי מדויק לצירוף הארוך ("לקט נ"ח"): המספר שייך לשם.
    if (detection.phraseTokenCount < 2 ||
        detection.hits.any(
          (hit) =>
              hit.namesBookExactly &&
              !detection.secondaryPhraseTokenCount.containsKey(hit),
        )) {
      return null;
    }
    for (var k = detection.phraseTokenCount - 1; k >= 1; k--) {
      if (!isHebrewNumeral(queryTokens[k])) continue;
      final hits = [
        for (final hit in books.search(
          queryTokens.take(k).join(' '),
          limit: books.bookSearchLimit,
        ))
          // כותרת מלאה או כינוי שלם בלבד, גם כינוי שהוא תחילת הכותרת.
          if (hit.bookId > 0 && hit.fileType != 'pdf' && hit.namesBookExactly)
            hit,
      ];
      if (hits.isEmpty) continue;
      // כמה ספרים באותו שם: אין ספר אחד שהמיקום שלו. כינוי אינו מוכיח את
      // הספר: בספרייה הוא שייך לפעמים לכרך אחד מכמה ("תשובות הרשבא" לחלק ד
      // בלבד), ולכן רק הכותרת המלאה.
      if (hits.length > 1 || hits.single.matchRank != 0) return null;
      final hit = hits.single;
      final tokens = _getRemainingTokens(
        queryTokens,
        hit.titleTokens,
        prefixMatchTokensCount: k,
      );
      if (tokens.isEmpty) return null;
      final place = await _awaitCurrent(
        _fetchSoleTocLocation(
          repository,
          hit.bookId,
          hit.title,
          tokens,
          // סימן העמוד ("דברים טו:") נשאר במילים: ה-worker משמיט אותו רק
          // כשאין לו יעד ואין בספר כותרות של עמודים.
          amudTokens: _amudMarkTokens(search.rawQuery),
        ),
      );
      if (place == null) return null;
      return _dbHitResults(
        hit,
        (place['locationTokens'] as List).cast<String>(),
        exactLines: const [],
        toc: (toc: [place], altToc: const []),
      ).firstOrNull;
    }
    return null;
  }

  Future<Map<String, dynamic>?> _fetchSoleTocLocation(
    SeforimRepository? repository,
    int bookId,
    String bookTitle,
    List<String> locationTokens, {
    required int amudTokens,
  }) {
    final injected = getSoleTocLocation;
    if (injected != null) {
      return injected(
        bookId,
        bookTitle,
        locationTokens,
        amudTokens: amudTokens,
      );
    }
    return repository?.getSoleTocLocation(
          bookId,
          bookTitle,
          locationTokens,
          amudTokens: amudTokens,
        ) ??
        Future.value();
  }

  /// כינוי שמכיל את המילה שזוהתה ("חידושי רבי עקיבא איגר על השס" ל"עקיבא"):
  /// המילים שממשיכות אותה בכינוי ("איגר") הן שם הספר ולא מיקום בתוכו.
  static int _aliasPhraseLength(
    ReferenceBookHit hit,
    List<String> queryTokens,
    int phraseTokenCount,
  ) {
    final term = hit.matchedTerm;
    if (hit.matchRank != 5 || term == null) return phraseTokenCount;
    final alias = bookNameMatchForm(term);
    final title = bookNameMatchForm(hit.normalizedTitle);
    // בכינוי כמו "טור יורה דעה" הזנב מציין חלק פנימי.
    if (alias.startsWith('$title ')) return phraseTokenCount;
    final words = ' $alias ';
    var length = phraseTokenCount;
    while (length < queryTokens.length &&
        words.contains(
          ' ${bookNameMatchForm(queryTokens.take(length + 1).join(' '))} ',
        )) {
      length++;
    }
    return length;
  }

  /// תקרה על חיפושי ה-TOC היקרים (שאילתת DB / outline לכל ספר). ה-limit הגבוה
  /// מאפשר לטוקן ראשון רחב ("ראש") להתאים מאות ספרים; ה-suppress מסנן את רובם
  /// בחינם, אך כשאין טוקן-ספר הבא (אין suppress) התקרה מונעת הצפת שאילתות.
  static const int _maxTocLookups = 50;

  /// אילו ספרים מגיעים לחיפוש תוכן העניינים. התקרה משותפת ל-PDF ולספרי המסד
  /// ונספרת לפי סדר הספרים.
  Future<({List<_TocPlan> plans, List<TocBatchRequest> requests})>
  _planTocLookups(
    _FindRefSearch search,
    List<ReferenceBookHit> bookHits,
    Map<ReferenceBookHit, List<String>> remainingByHit,
    Map<ReferenceBookHit, int> titleCoverage,
  ) async {
    final queryTokens = search.queryTokens;
    // If the *next* token after the matched book-phrase is an exact book match,
    // avoid TOC search to prevent cross-book false positives.
    final nextTokenIndex = search.detection.phraseTokenCount;
    final nextToken = queryTokens.length > nextTokenIndex
        ? queryTokens[nextTokenIndex]
        : '';
    final nextTokenBookIds = nextToken.isEmpty
        ? const <int>[]
        : search.books.exactTitleBookIds(nextToken);
    // ספר מאותו מדור בספרייה כמו הספר שהטוקן נוקב בשמו עשוי להחזיק אותו
    // ככותרת פנימית ("חידושי רע"א על תלמוד בבלי" ← "חולין").
    final nextTokenRoots = {
      for (final bookId in nextTokenBookIds) ?_rootCategory(bookId),
    };

    // ראשי התיבות של מסכת שבשם אחד הספרים ("רעק"א על ב"ק") נוקבים בו, ואינם
    // דף קב בחיבורים על מסכתות אחרות (#8181). רק הראשון: "ב"ק עז" הוא דף עז.
    final tractateInitials = queryTokens
        .where(
          (t) => bookHits.any((hit) => _isTractateInitials(t, hit.titleTokens)),
        )
        .take(1)
        .toSet();
    // ראשי תיבות שרק כלל ה-section מכיר ("... על אורח חיים", בלי "מסכת")
    // חוסמים רק כשאפשר לקרוא אותם כמספר ("בק" ← קב). "או"ח" אינו מספר, ו"בית
    // יוסף" מחפש אותו בתוכן העניינים שלו כמו קודם.
    final blockingInitials = {
      for (final t in tractateInitials)
        if (hebrewTokenAlternatives(t).any(isHebrewNumeral) ||
            bookHits.any(
              (hit) =>
                  _tractateNameAt(hit.titleTokens)?.abbreviation == null &&
                  _isTractateInitials(t, hit.titleTokens),
            ))
          t,
    };
    // לקיצור אחד עשויים להתאים כמה שמות (תה״ש בהלכות שבת ושבועות).
    final tractateNames = {
      if (tractateInitials.isNotEmpty)
        for (final hit in bookHits)
          if (tractateInitials.any(
            (t) => _isTractateInitials(t, hit.titleTokens),
          ))
            _tractateOfTitle(hit.titleTokens),
    };

    // רק ~5% מהספרים הם בעלי מבנה AltToc — לשאר לא מבקשים AltToc כלל.
    final altBookIds = await _awaitCurrent(_getAltBookIds());

    final plans = List.filled(bookHits.length, _TocPlan.none);
    final eligible = <int>[];
    final sameSection = <int>{};
    for (var i = 0; i < bookHits.length; i++) {
      final hit = bookHits[i];
      final remainingTokens = remainingByHit[hit]!;
      // ראשי התיבות חוסמים כשהם באים מיד אחרי השם, או אחרי מילה שאינה שם של
      // ספר בספרייה ("רי"ד", "כתב יד" — 8437s). אחרי שם ספר ("מרדכי עירובין
      // עז"), ובספר שזו המסכת שלו ("פסקי תוספות ע"ז עז"), עז הוא דף. מילת השם
      // שהכותרת לא בלעה ("ראש" מול "לראש השנה") אינה מפרידה ביניהם.
      final phrase = queryTokens.take(
        search.detection.secondaryPhraseTokenCount[hit] ??
            search.detection.phraseTokenCount,
      );
      final rest = [
        for (final t in remainingTokens)
          if (!phrase.contains(t) || tractateInitials.contains(t)) t,
      ];
      final initialsAt = rest.indexWhere(
        (t) =>
            blockingInitials.contains(t) &&
            !_isExplicitLocationToken(queryTokens, t) &&
            !_isTractateInitials(t, hit.titleTokens),
      );
      if ((remainingTokens.isEmpty && _acronymSectionTokens(hit).isEmpty) ||
          (initialsAt >= 0 &&
              (initialsAt == 0 ||
                  search.books
                      .exactTitleBookIds(rest[initialsAt - 1])
                      .isEmpty) &&
              !_namesTractate(queryTokens, hit.titleTokens)) ||
          // ראשי התיבות שנקראו כתחילית של מילה בשם ספר אחר ("ב"ב" ← "בבא" של
          // בבא קמא, "ע"ז" ← "עזרא") אינם מחברים אותו לשאילתה.
          (tractateNames.isNotEmpty &&
              !remainingTokens.any(tractateInitials.contains) &&
              !hit.titleTokens.any(tractateInitials.contains) &&
              // כינוי הספר עצמו הוא ראשי התיבות ("מש" של משנה שבת).
              !(AcronymsCache.instance.getAcronymsForBook(hit.bookId) ??
                      const [])
                  .any(tractateInitials.contains) &&
              !tractateNames.any(
                (name) => ' ${hit.titleTokens.join(' ')} '.contains(' $name '),
              ))) {
        continue;
      }
      // טוקן-ספר אחרי השם ("תורה אור") יוצר התאמות חוצות-ספרים — אלא אם הספר נקרא
      // בשמו המדויק ("זוהר בראשית"), הטוקן בכותרתו, או שבזנב ציטוט דף.
      final suppressTocForCrossBook =
          nextTokenBookIds.isNotEmpty &&
          !hit.namesBookExactly &&
          !hit.titleTokens.contains(nextToken) &&
          !_isSectionThenDafCitation(remainingTokens);
      if (suppressTocForCrossBook) {
        if (nextTokenRoots.contains(_rootCategory(hit.bookId))) {
          sameSection.add(i);
        }
        continue;
      }
      eligible.add(i);
      plans[i] = _TocPlan.overCap;
    }

    final selected = eligible.take(_maxTocLookups).toList();
    var promoted = const <int>{};
    final loadWorks = loadCollectiveWorks;
    if (loadWorks != null &&
        eligible.length > _maxTocLookups &&
        titleCoverage.isNotEmpty &&
        !search.isDibburQuery &&
        !queryTokens.contains('דף') &&
        !queryTokens.contains('עמוד')) {
      final works = await _awaitCurrent(loadWorks());
      if (works.isNotEmpty) {
        promoted = _giveOtherWorksTocSlots(
          bookHits,
          titleCoverage,
          eligible.skip(_maxTocLookups),
          selected,
          queryTokens.first,
          works,
        );
      }
    }

    // חיפושים מאותו מדור ממלאים רק משבצות פנויות אחרי החלוקה הקיימת.
    selected.addAll(sameSection.take(_maxTocLookups - selected.length));

    final requests = <TocBatchRequest>[];
    for (final i in selected) {
      final hit = bookHits[i];
      if (hit.bookId == -1) {
        plans[i] = _TocPlan.pdfOutline;
        continue;
      }
      final remainingTokens = remainingByHit[hit]!;
      // זנב כינוי יכול לציין חלק בתוך הספר ("טור יורה דעה") או מילת קישור.
      final sectionTokens = _acronymSectionTokens(hit);
      final phraseLength =
          search.detection.secondaryPhraseTokenCount[hit] ??
          search.detection.phraseTokenCount;
      final TocBatchRequest request = (
        bookId: hit.bookId,
        bookTitle: hit.title,
        queryTokens: [...sectionTokens, ...remainingTokens],
        fallbackTokens: sectionTokens.isEmpty || remainingTokens.isEmpty
            ? null
            : remainingTokens,
        altTocTokens: altBookIds != null && !altBookIds.contains(hit.bookId)
            ? null
            : [
                ..._spelledOutSection(hit.bookId, sectionTokens),
                ...remainingTokens,
              ],
        responsaUnitAlias: _readsWholeName(hit, queryTokens, phraseLength),
      );
      final existing = requests.indexWhere(
        (other) =>
            other.bookId == request.bookId &&
            other.bookTitle == request.bookTitle &&
            listEquals(other.queryTokens, request.queryTokens) &&
            listEquals(other.fallbackTokens, request.fallbackTokens) &&
            listEquals(other.altTocTokens, request.altTocTokens) &&
            other.responsaUnitAlias == request.responsaUnitAlias,
      );
      plans[i] = _TocPlan.request(
        existing < 0 ? requests.length : existing,
        isPromoted: promoted.contains(i),
        isSameSection: sameSection.contains(i),
      );
      if (existing < 0) requests.add(request);
    }
    return (plans: plans, requests: requests);
  }

  static const _tocVolumesPerWork = 10;

  /// "שאלה"/"תשובה" באה אחרי שם הספר כולו (בלי מספר הכרך שבסופו), ולא
  /// כמילה מתוך שם שהשאילתה קוראת בו ("עמק שאלה", #8486).
  bool _readsWholeName(
    ReferenceBookHit hit,
    List<String> queryTokens,
    int phraseLength,
  ) {
    final phrase = queryTokens.take(phraseLength);
    // "שות" הוא שם הקטגוריה, גם כשהנתונים רושמים אותו ככינוי של ספר.
    if (phrase.any(responsaUnitWords.contains) || phrase.join(' ') == 'שות') {
      return false;
    }
    if (hit.namesBookExactly) return true;
    final List<String> name;
    if (hit.matchRank == 1 && hit.isWholeTitlePrefix) {
      name = hit.titleTokens;
    } else if (hit.matchRank == 4 && hit.matchedTerm != null) {
      name = _tokenize(normalizeForFindRefMatch(hit.matchedTerm!));
    } else {
      return false;
    }
    if (name.length < phraseLength) return false;
    final rest = name.sublist(phraseLength);
    return rest.isEmpty ||
        (rest.length == 2 && findRefVolumes(rest).isNotEmpty);
  }

  /// חיבור שתופס מעל עשר משבצות מפנה מקום לחיבור שטרם נבדק באיכות התאמה
  /// דומה. כיסוי של שתי מילים ומעלה מאפשר לפנות עוד משבצות, עד שנשארות עשר.
  static Set<int> _giveOtherWorksTocSlots(
    List<ReferenceBookHit> hits,
    Map<ReferenceBookHit, int> coverage,
    Iterable<int> waiting,
    List<int> selected,
    String firstToken,
    Map<int, CollectiveWork> collectiveWorks,
  ) {
    // המועמדים כאן מגיעים רק מהקטלוג הרשמי ומקובצי PDF מקומיים.
    Object workOf(ReferenceBookHit hit) =>
        collectiveWorks[hit.bookId] ?? (hit.bookId, hit.filePath);

    final works = [for (final i in selected) workOf(hits[i])];
    final volumes = <Object, Set<int>>{};
    for (var slot = 0; slot < selected.length; slot++) {
      (volumes[works[slot]] ??= {}).add(hits[selected[slot]].bookId);
    }

    final normalizedFirst = bookNameMatchToken(firstToken);
    final donors = <int>[];
    for (var slot = selected.length - 1; slot >= 0; slot--) {
      final work = works[slot];
      final hit = hits[selected[slot]];
      if (work case CollectiveWork(:final title)
          when volumes[work]!.length > _tocVolumesPerWork &&
              (coverage[hit]! >= 2 ||
                  hit.namesBookExactly ||
                  bookNameMatchForm(
                    normalizeForFindRefMatch(title),
                  ).split(' ').contains(normalizedFirst))) {
        donors.add(slot);
      }
    }
    if (donors.isEmpty) return const {};

    final promoted = <int>{};
    final donatedWorks = <Object>{};
    for (final i in waiting) {
      final hit = hits[i];
      if (hit.bookId <= 0 || hit.fileType == 'pdf') continue;
      final work = workOf(hit);
      if (volumes.containsKey(work)) continue;

      final hitCoverage = coverage[hit]!;
      int? replacement;
      var largest = _tocVolumesPerWork;
      for (final slot in donors) {
        final donor = works[slot];
        if (hitCoverage < 2 && donatedWorks.contains(donor)) continue;
        final current = hits[selected[slot]];
        final comparableAlias =
            hitCoverage >= 2 &&
            current.matchRank == 2 &&
            !current.namesBookExactly &&
            hit.matchRank == 5;
        if (volumes[donor]!.length > largest &&
            coverage[current] == hitCoverage &&
            (current.rankOrder >= hit.rankOrder || comparableAlias)) {
          replacement = slot;
          largest = volumes[donor]!.length;
        }
      }
      if (replacement == null) continue;
      donors.remove(replacement);
      donatedWorks.add(works[replacement]);
      volumes[works[replacement]]!.remove(hits[selected[replacement]].bookId);
      selected[replacement] = i;
      promoted.add(i);
      volumes[work] = {hit.bookId};
    }
    return promoted;
  }

  /// PDF ממערכת הקבצים שאינו במסד: ה-outline שלו משמש כתוכן עניינים.
  Future<List<DbReferenceResult>> _pdfHitResults(
    ReferenceBookHit hit,
    _TocPlan plan,
    List<String> remainingTokens,
  ) async {
    final title = hit.title;
    // בלי זנב לא נסקר ה-outline: ב-PDF רבים הוא ברמת דף-לדף, והדפים
    // דחקו החוצה ספרי מסד.
    if (remainingTokens.isEmpty) {
      return [
        DbReferenceResult(
          title: title,
          reference: title,
          segment: 0,
          isPdf: true,
          fileType: hit.fileType,
          filePath: hit.filePath,
          orderIndex: hit.orderIndex,
        ),
      ];
    }
    if (!plan.isPdfOutline) return const [];

    final outlineFn =
        getPdfOutlineEntries ??
        ReferenceBooksCache.instance.getPdfOutlineEntries;
    final outlineEntries = await _awaitCurrent(outlineFn(hit.filePath));
    final normalizedBookTitle = _normalizeForMatch(title);

    // ציטוט דף: התאמה מיקומית (מספר מול מספר, עמוד מול עמוד) — כדי ש-"ב"
    // בודד לא ייתפס ע"י סימון צד ע"ב ("דף ג:") של כל דף ב-outline.
    final cite = parseDafCitation(remainingTokens);

    final results = <DbReferenceResult>[];
    for (final (normChapter, origChapter, pageNumber) in outlineEntries) {
      if (normChapter == normalizedBookTitle) continue;
      final chapterWords = _tokenize(normChapter);
      final matches =
          (cite == null ? null : matchDafCitation(chapterWords, cite)) ??
          remainingTokens.every(
            (t) => chapterWords.any((w) => w.startsWith(t)),
          );
      if (!matches) continue;
      results.add(
        DbReferenceResult(
          title: title,
          reference: '$title $origChapter',
          segment: pageNumber,
          isPdf: true,
          fileType: hit.fileType,
          filePath: hit.filePath,
          orderIndex: hit.orderIndex,
          tocLevel: 2,
        ),
      );
    }
    return results;
  }

  /// תוצאות ספר מהמסד: שורות מדויקות, ותוכן העניינים וה-AltToc שלו מתוך
  /// [toc] (`null` = הספר לא הגיע לחיפוש TOC).
  /// האם כל המיקום של [entry] (אחרי שם הספר) הוא החלק שבזנב הכינוי: "יורה
  /// דעה" עבור "טור יוד", ולא "סימן א" שבתוכו או "דף ב" עבור "פסחים דף".
  bool _isAliasSectionHeading(
    ReferenceBookHit hit,
    Map<String, dynamic> entry,
  ) {
    if (entry['partialMatch'] == true) return false;
    final section = _spelledOutSection(hit.bookId, _acronymSectionTokens(hit));
    final title = hit.titleTokens;
    // "חזון איש יו"ד": החלק הוא כבר שם הספר ("חזון איש, יורה דעה").
    if (section.isEmpty || section.every(title.contains)) return false;
    final words = _tokenize(_normalizeForMatch(entry['reference'] as String));
    final location =
        words.length > title.length &&
            listEquals(words.sublist(0, title.length), title)
        ? words.sublist(title.length)
        : words;
    // ראשי תיבות אינם נקראים כמספר: "פל"א" של "הרד"ל פל"א" אינו "פרק לא".
    return listEquals(location, section) ||
        (section.length == 1 &&
            !location.any(readsAsHebrewNumber) &&
            hebrewAbbreviationMatchesWords(section.single, location));
  }

  DbReferenceResult _tocEntryResult(
    ReferenceBookHit hit,
    Map<String, dynamic> entry,
  ) => DbReferenceResult(
    title: hit.title,
    reference: entry['reference'] as String,
    segment: entry['segment'] as int,
    isPdf: hit.fileType == 'pdf',
    fileType: hit.fileType,
    filePath: hit.filePath,
    orderIndex: hit.orderIndex,
    tocLevel: entry['level'] as int,
    bookId: hit.bookId,
    sourceLineId: entry['dbLineId'] as int? ?? 0,
    isPartialTocMatch: entry['partialMatch'] == true,
    isUnitAlias: entry['unitAlias'] == true,
  );

  List<DbReferenceResult> _dbHitResults(
    ReferenceBookHit hit,
    List<String> remainingTokens, {
    required List<_ExactLine> exactLines,
    required TocBatchResult? toc,
    bool isOverCap = false,
  }) {
    final title = hit.title;
    final bookId = hit.bookId;
    final isPdf = hit.fileType == 'pdf';
    final results = <DbReferenceResult>[];

    for (final exact in exactLines) {
      results.add(
        DbReferenceResult(
          title: title,
          reference: exact.heRef ?? '$title ${remainingTokens.join(' ')}',
          segment: exact.lineIndex,
          fileType: hit.fileType,
          filePath: hit.filePath,
          orderIndex: hit.orderIndex,
          tocLevel: 3,
          bookId: bookId,
          sourceLineId: exact.lineId,
          isSourceLine: true,
        ),
      );
    }

    // הוקלדה רק כותרת הספר — הספר בלבד, בלי ערכי TOC. כינוי שזנבו נוקב בחלק
    // ("טור יוד", #8666) מביא את כותרת החלק עצמה, אם יש כזו בתוכן העניינים.
    if (remainingTokens.isEmpty) {
      final sections = [
        for (final entry in toc?.toc ?? const <Map<String, dynamic>>[])
          if (_isAliasSectionHeading(hit, entry)) _tocEntryResult(hit, entry),
      ];
      return results..addAll(sections.isEmpty ? [_bookResult(hit)] : sections);
    }
    if (toc == null) {
      // בדיקת הקטגוריה אינה שאילתה, ולכן אינה כפופה לתקרת ה-TOC: "רמבם זמנים"
      // תופס עשרות ספרי "רמבם על משנה" שקודמים לספרי משנה תורה.
      // כשה-TOC דולג כי הזנב הוא שם ספר ("רמבם שופטים"), נדרש שם התיקייה כולו.
      if (_remainingTokensAreLeafCategory(
        bookId,
        remainingTokens,
        wholeName: !isOverCap,
      )) {
        results.add(_bookResult(hit, isCategoryMatch: true));
      }
      return results;
    }

    final resultsBeforeToc = results.length;
    results.addAll([for (final entry in toc.toc) _tocEntryResult(hit, entry)]);

    final hasLiteralTocMatch =
        toc.altToc.isNotEmpty &&
        toc.toc.any((entry) {
          if (entry['partialMatch'] == true) return false;
          final reference = entry['reference'] as String;
          final location = reference == title || reference.startsWith('$title ')
              ? reference.substring(title.length).trimLeft()
              : reference;
          final refTokens = _collapseSmallSeif(
            findRefHeadingTokens(location, wholePath: true),
          ).toList();
          // מספר של רמת אב אינו יכול למלא גם את מספר הסעיף.
          return remainingTokens.every(
            (token) => hebrewTokenAlternatives(token).any(refTokens.remove),
          );
        });

    final altTocTokens = altTocParashaQueryTokens(remainingTokens);
    final altTocNumeralTokens = toc.altToc.isEmpty
        ? altTocTokens
        : findRefOrdinalsAsNumerals(altTocTokens);

    // ה-reference של AltToc יחסי לספר ("פרשת לך לך עליה ו" בתוך "בראשית"),
    // ולכן שם הספר מצורף כדי שהתצוגה תזהה לאיזה ספר התוצאה שייכת.
    final chapterTokens = altTocChapterQueryTokens(altTocNumeralTokens);
    bool matchesAll(List<String> query, List<String> refTokens) => query.every(
      (token) =>
          hebrewTokenAlternatives(token).any(refTokens.contains) ||
          matchesOtherVolumeWord(token, refTokens) ||
          (!hasLiteralTocMatch && matchesOtherStructureWord(token, refTokens)),
    );
    for (final entry in toc.altToc) {
      final ref = entry['reference'] as String;
      // כל טוקני הזנב בערך — אחרת ספר שהותאם ברפיון ("נחל שורק" מול "נח")
      // מחזיר את "הפטרת נח" עבור "נח עליה ב".
      final refTokens = withParashaKeysOf(
        entry,
        _collapseSmallSeif(findRefHeadingTokens(ref, wholePath: true)),
      );
      if (!matchesAll(altTocTokens, refTokens) &&
          (identical(altTocNumeralTokens, altTocTokens) ||
              !matchesAll(altTocNumeralTokens, refTokens)) &&
          (chapterTokens == null ||
              !matchesAll(
                chapterTokens,
                withChapterNumber(refTokens, entry['chapter'] as int?),
              ))) {
        continue;
      }

      results.add(
        DbReferenceResult(
          title: title,
          reference: qualifyAltTocReference(title, ref),
          segment: entry['segment'] as int,
          isPdf: isPdf,
          fileType: hit.fileType,
          filePath: hit.filePath,
          orderIndex: hit.orderIndex,
          tocLevel: entry['level'] as int,
          isAltToc: true,
          bookId: bookId,
          sourceLineId: entry['dbLineId'] as int? ?? 0,
        ),
      );
    }

    // מפלט אחרון: הזנב הוא שם הקטגוריה שהספר יושב בה ("רמבם המדע" —
    // "מדע" אינו בשום כותרת או ראש-תיבות, רק בקטגוריה "ספר מדע"). רק
    // כשה-TOC לא החזיר כלום, כדי שכותרת פנימית תמיד תגבר.
    if (results.length == resultsBeforeToc &&
        _remainingTokensAreLeafCategory(bookId, remainingTokens)) {
      results.add(_bookResult(hit, isCategoryMatch: true));
    }
    return results;
  }

  /// הספרים האישיים והמסדים המצורפים, כשהמתג פעיל.
  Future<void> _addSecondaryBookResults(
    List<DbReferenceResult> results,
    _FindRefSearch search,
  ) async {
    if (!search.includePersonalBooks) return;
    results.addAll(await _awaitCurrent(_searchPersonalBooks(search)));
    results.addAll(await _awaitCurrent(_searchAttachedLibraries(search)));
  }

  Future<List<Map<String, dynamic>>> _fetchTocEntries(
    SeforimRepository? repository,
    int bookId,
    String bookTitle, {
    List<String>? queryTokens,
    bool responsaUnitAlias = false,
  }) {
    final injected = getTocEntriesForReference;
    if (injected != null) {
      return injected(bookId, bookTitle, queryTokens: queryTokens);
    }
    return repository!.getTocEntriesForReference(
      bookId,
      bookTitle,
      queryTokens: queryTokens,
      responsaUnitAlias: responsaUnitAlias,
    );
  }

  Future<List<Map<String, dynamic>>> _fetchAltTocEntries(
    SeforimRepository? repository,
    int bookId,
    String bookTitle, {
    List<String>? queryTokens,
  }) {
    final injected = getAltTocEntriesForReference;
    if (injected != null) {
      return injected(bookId, bookTitle, queryTokens: queryTokens);
    }
    return repository?.getAltTocEntriesForReference(
          bookId,
          bookTitle,
          queryTokens: queryTokens,
        ) ??
        Future.value(const []);
  }

  Future<List<TocBatchResult>> _fetchTocBatch(
    SeforimRepository? repository,
    List<TocBatchRequest> books,
  ) async {
    final batch = getTocForBooks;
    if (batch != null) return batch(books);
    final out = <TocBatchResult>[];
    for (final book in books) {
      var toc = await _awaitCurrent(
        _fetchTocEntries(
          repository,
          book.bookId,
          book.bookTitle,
          queryTokens: book.queryTokens,
          responsaUnitAlias: book.responsaUnitAlias,
        ),
      );
      final fallback = book.fallbackTokens;
      final tocFellBack = toc.isEmpty && fallback != null;
      if (tocFellBack) {
        toc = await _awaitCurrent(
          _fetchTocEntries(
            repository,
            book.bookId,
            book.bookTitle,
            queryTokens: fallback,
          ),
        );
      }
      final altTokens = book.altTocTokens;
      var altToc = const <Map<String, dynamic>>[];
      for (final tokens in [
        altTokens,
        if (altTokens != null && tocFellBack) fallback,
      ]) {
        if (tokens == null || altToc.isNotEmpty) continue;
        altToc = await _awaitCurrent(
          _fetchAltTocEntries(
            repository,
            book.bookId,
            book.bookTitle,
            queryTokens: tokens,
          ),
        );
      }
      out.add((toc: toc, altToc: altToc));
    }
    return out;
  }

  /// תוצאות PDF של תלמוד בבלי אינן מוצגות באיתור — מהדורת הטקסט מייצגת את
  /// המסכת, ופורמט הפתיחה בפועל נקבע לפי הגדרת המשתמש בעת הפתיחה.
  static List<DbReferenceResult> _dropTalmudBavliPdfRefs(
    List<DbReferenceResult> results,
  ) => results.where((r) => !isTalmudBavliPdfRef(r)).toList();

  @visibleForTesting
  static bool isTalmudBavliPdfRef(DbReferenceResult r) {
    if (!r.isPdf) return false;
    const bavli = DatabaseConstants.talmudBavliFolderName;
    if (r.bookPath.isNotEmpty) {
      return r.bookPath.split(', ').first.trim() == bavli;
    }
    // PDF מחוץ ל-DB: זיהוי לפי תיקיית הקובץ.
    return r.filePath.contains('/$bavli/') || r.filePath.contains('\\$bavli\\');
  }

  /// מזהה מילת-דור בשאילתה (בכל מיקום) ומחזיר את הדור + טוקני-הנושא שנותרו.
  /// תומך ב"ראשונים"/"אחרונים" (טוקן יחיד) וב"מחברי זמננו" (שני טוקנים).
  ///
  /// מחזיר `null` אם אין מילת-דור, או אם לא נותר טוקן-נושא **משמעותי** (באורך
  /// 2 לפחות) — כדי ש"ראשונים" לבד או "ראשונים ב" לא יציפו מאות ספרים.
  ({CommentaryEra era, List<String> topicTokens})? _detectEraQuery(
    List<String> tokens,
  ) {
    CommentaryEra? era;
    final topic = <String>[];
    for (var i = 0; i < tokens.length; i++) {
      final tok = tokens[i];
      // "מחברי זמננו" — שני טוקנים רצופים.
      if (era == null &&
          tok == 'מחברי' &&
          i + 1 < tokens.length &&
          tokens[i + 1] == 'זמננו') {
        era = CommentaryEra.modern;
        i++; // דלג על "זמננו"
        continue;
      }
      final single = _singleTokenEras[tok];
      if (era == null && single != null) {
        era = single;
        continue;
      }
      topic.add(tok);
    }
    if (era == null) return null;
    // משאירים רק טוקנים משמעותיים (אורך >=2). טוקן של אות בודדת הוא מציין
    // מיקום (דף/פרק) ולא חלק משם הספר — להשאירו בהתאמה היה דורש מילה בכותרת
    // שמתחילה בו ומסנן תוצאות לגיטימיות ("ראשונים סנהדרין ב").
    final meaningful = topic.where((t) => t.length >= 2).toList();
    if (meaningful.isEmpty) return null;
    return (era: era, topicTokens: meaningful);
  }

  /// בונה תוצאות עבור מצב "דור + נושא": כל הספרים בדור [era] שכותרתם תואמת את
  /// [topicTokens]. התוצאות הן ברמת-ספר (פתיחה לתחילת הספר), ועוברות את אותו
  /// דירוג + cap מודע-רלוונטיות של המסלול הרגיל ([_rankResults]).
  Future<List<DbReferenceResult>> _findByEra(
    CommentaryEra era,
    List<String> topicTokens,
    FindRefVisibility visibility,
    _PersonalRanking? personal,
  ) async {
    final injected = searchByEraAndTopic;
    final List<ReferenceBookHit> hits;
    if (injected != null) {
      final candidates = injected(era, topicTokens, limit: _maxResultCap);
      hits = visibility.isUnrestricted
          ? candidates
          : candidates
                .where(
                  (hit) => visibility.allowsCandidate(
                    BookSource.official,
                    hit.bookId,
                    hit.filePath,
                    fileType: hit.fileType,
                  ),
                )
                .toList();
    } else {
      final generations = GenerationCache.instance;
      if (!generations.isLoaded) await _awaitCurrent(generations.warmUp());
      hits = ReferenceBooksCache.instance.searchByEraAndTopic(
        era,
        topicTokens,
        limit: _maxResultCap,
        allowsBook: visibility.isUnrestricted
            ? null
            : (id, path, type) => visibility.allowsCandidate(
                BookSource.official,
                id,
                path,
                fileType: type,
              ),
      );
    }
    if (hits.isEmpty) return const [];

    final results = [
      for (final hit in hits)
        DbReferenceResult(
          title: hit.title,
          reference: hit.title,
          segment: 0,
          isPdf: hit.fileType == 'pdf',
          fileType: hit.fileType,
          filePath: hit.filePath,
          orderIndex: hit.orderIndex,
          bookId: hit.bookId,
        ),
    ];

    final unique = _dedupeRefs(results);
    final ranked = _rankResults(unique, topicTokens, personal: personal);
    return await _enrichWithPaths(ranked);
  }

  /// מסיר ערכי TOC/AltToc כאשר קיים ערך-אב באותו ספר שה-reference שלו הוא
  /// prefix של הערך הנוכחי. הרציונל: השאילתה כבר תאמה ערך רחב (כמו
  /// "אור זרוע פסקי בבא קמא"), ולכן ערכי-ילדים שמרחיבים אותו
  /// ("... סימן ת", "... סימן ב", ...) אינם מוסיפים מידע לחיפוש — הם רק
  /// ממלאים את מכסת התוצאות בפירוט פנימי שאותו המשתמש לא ביקש.
  ///
  /// הסינון הזה הכרחי במיוחד עבור ה-fallback הגלובלי של AltToc: בניגוד לחיפוש
  /// הפר-ספר ([_searchAltTocFlat] ב-seforim_repository) שמחיל "anti-flood"
  /// (הטוקן האחרון חייב להופיע ב-ownTokens), ה-flat cache הגלובלי בודק רק
  /// אם כל הטוקנים מופיעים בנתיב המלא — וכך צאצאי entry שתואם משתחלים גם הם.
  ///
  /// ההשוואה היא לפי `(bookId, source, isAltToc, isPdf)`: TOC ו-AltToc
  /// הם מבנים חלופיים — אחד לא מסתיר את השני. ספרים שונים בכלל אינם
  /// משפיעים אחד על השני. רמת ה-TOC המוחלטת לא רלוונטית כי מבני AltToc
  /// מתחילים ב-DB מ-level 0 בעוד TOC רגיל מ-1 — מה שחשוב הוא היחס prefix
  /// בלבד (כולל רווח בסוף, להבטיח גבול מילה שלמה).
  @visibleForTesting
  static List<DbReferenceResult> suppressDeeperVariants(
    List<DbReferenceResult> entries, {
    void Function()? debugOnPrefixProbe,
  }) {
    if (entries.length < 2) return entries;

    final referencesByGroup = <(int, BookSource, bool, bool), _VariantGroup>{};
    for (final e in entries) {
      final group =
          referencesByGroup[(e.bookId, e.source, e.isAltToc, e.isPdf)] ??=
              _VariantGroup();
      final refs = group.references;
      refs[e.reference] = (refs[e.reference] ?? true) && e.isPartialTocMatch;
      if (e.reference.length < group.shortest) {
        group.shortest = e.reference.length;
      }
    }
    return entries.where((entry) {
      // שורת מקור היא התוצאה הספציפית ביותר — לעולם אינה "וריאנט עמוק" של
      // כותרת. בלי הסייג, תוצאת ספר ("תוספות על ברכות") בלעה את הדיבור שתחתיה.
      if (entry.isSourceLine) return true;
      final group =
          referencesByGroup[(
            entry.bookId,
            entry.source,
            entry.isAltToc,
            entry.isPdf,
          )]!;
      final siblings = group.references;
      // אב = reference אחר שהוא תחילית עד גבול רווח ("פרק א" לא חוסם "פרק אבות").
      // תחילית קצרה מהכתובת הקצרה בקבוצה אינה יכולה להיות אב.
      final reference = entry.reference;
      for (
        var i = reference.indexOf(' ', group.shortest);
        i >= 0;
        i = reference.indexOf(' ', i + 1)
      ) {
        assert(() {
          debugOnPrefixProbe?.call();
          return true;
        }());
        final ancestorIsPartial = siblings[reference.substring(0, i)];
        if (ancestorIsPartial == null) continue;
        if (!ancestorIsPartial || entry.isPartialTocMatch) return false;
      }
      return true;
    }).toList();
  }

  Future<List<DbReferenceResult>> _searchPersonalBooks(
    _FindRefSearch search,
  ) async {
    try {
      final index = await _awaitCurrent(
        search.userBooks ?? _loadUserBooks(),
      );
      if (index.books.isEmpty) return const [];
      return await _searchSecondaryBooks(
        search,
        index: index,
        source: BookSource.user,
        rootPath: 'ספרים אישיים',
        fetchTocBatch: _fetchUserBookTocs,
      );
    } on FindRefQueryCancelled {
      rethrow;
    } catch (e) {
      debugPrint('[FindRef] Personal books search failed: $e');
      return const [];
    }
  }

  static List<String> _nameWords(String text) => _SecondaryBook._tokens(
    bookNameMatchForm(normalizeForFindRefMatch(text)),
  );

  /// [name] מתחיל ב-[word], גם אחרי ו' החיבור ("ואחרונים").
  static bool _startsWithWord(String name, String word) =>
      name.startsWith(word) ||
      (name.length > word.length &&
          name.codeUnitAt(0) == 0x05D5 &&
          name.startsWith(word, 1));

  /// ספרי המסדים המצורפים הגלויים, מסד אחרי מסד לפי סדר העדיפות. כל מסד
  /// נחקר דרך המאגר המוקשח שלו: כותרת, כינויים, תוכן עניינים ו-`line_ref`.
  Future<List<DbReferenceResult>> _searchAttachedLibraries(
    _FindRefSearch search,
  ) async {
    final out = <DbReferenceResult>[];
    final registry = AttachedLibraryRegistry.instance;
    final List<AttachedLibrary> libraries;
    try {
      libraries = registry.visibleLibraries;
      _attachedBooksCache.removeWhere(
        (slug, _) => !libraries.any((library) => library.slug == slug),
      );
      if (libraries.isEmpty) return out;
      await _awaitCurrent(AcronymsCache.instance.warmUpAttached());
    } on FindRefQueryCancelled {
      rethrow;
    } catch (e) {
      debugPrint('[FindRef] attached libraries unavailable: $e');
      return out;
    }

    for (final library in libraries) {
      if (!library.isOk) continue;
      try {
        final index = await _awaitCurrent(_loadAttachedBooks(library));
        if (index.books.isEmpty) continue;
        final worker = AttachedFindRefWorker.instance;
        Future<R> run<R>(AttachedDbJob<R> job, {int calls = 1}) => worker.run(
          library.path,
          immutable: library.immutable,
          version: _attachedVersion(library),
          job: job,
          calls: calls,
        );
        out.addAll(
          await _awaitCurrent(
            _searchSecondaryBooks(
              search,
              index: index,
              source: BookSource.attached(library.slug),
              rootPath: library.rootFolder ?? library.displayName,
              fetchTocBatch: (books) => worker.runBatch(
                library.path,
                immutable: library.immutable,
                version: _attachedVersion(library),
                jobs: [for (final book in books) _attachedTocJob(book)],
                searchScope: _secondaryScope,
                searchEpoch: currentSearchGeneration,
              ),
              resolveLineRefs: (bookIds, refKey) =>
                  run(_attachedLineRefsJob(bookIds, refKey)),
            ),
          ),
        );
      } on FindRefQueryCancelled {
        rethrow;
      } catch (e) {
        debugPrint('[FindRef] attached ${library.slug} search failed: $e');
      }
    }
    return out;
  }

  /// כמה ספרים ממסד משני אחד נשאלים בתוכן העניינים בכל הקלדה — כמו בקטלוג
  /// הרשמי. בלעדיה התאמת "מכיל" רחבה שלחה מאות ספרים לבקשה אחת ב-worker.
  @visibleForTesting
  static int maxSecondaryTocLookups = _maxTocLookups;

  /// תוכן העניינים של כל הספרים האישיים המועמדים — בבקשה אחת ל-worker, כדי
  /// שהשאילתה הסינכרונית לא תחסום את ההקלדה. כשל מדלג על ה-TOC בלבד.
  Future<List<List<Map<String, dynamic>>>> _fetchUserBookTocs(
    List<_SecondaryTocRequest> books,
  ) async {
    final injected = getUserBookTocEntries;
    if (injected != null) {
      final out = <List<Map<String, dynamic>>>[];
      for (final book in books) {
        var toc = await _awaitCurrent(
          injected(book.bookId, book.bookTitle, queryTokens: book.queryTokens),
        );
        final fallback = book.fallbackTokens;
        if (toc.isEmpty && fallback != null) {
          toc = await _awaitCurrent(
            injected(book.bookId, book.bookTitle, queryTokens: fallback),
          );
        }
        out.add(toc);
      }
      return out;
    }
    final path = _userBooksDbPath;
    if (path == null) return [for (final _ in books) const []];
    // סגירת ה-holder (העברת ספרייה, יציאה) חייבת לשחרר גם את חיבור ה-worker.
    UserBooksDatabaseHolder.instance.addCloseListener(_resetSecondaryWorker);
    try {
      return await AttachedFindRefWorker.instance.runBatch(
        path,
        immutable: false,
        version: '$_userBooksVersion',
        jobs: [
          for (final (index, book) in books.indexed)
            _userBookTocJob(book, invalidateCache: index == 0),
        ],
        searchScope: _secondaryScope,
        searchEpoch: currentSearchGeneration,
        trusted: true,
      );
    } on FindRefQueryCancelled {
      rethrow;
    } catch (e) {
      debugPrint('[FindRef] personal TOC lookup failed: $e');
      return [for (final _ in books) const []];
    }
  }

  /// סגירת user_books.db: ה-worker משחרר את הקובץ, והספרים האישיים ייטענו
  /// מחדש — גרסת התוכן של החיבור הישן אינה ברת-השוואה לחדש.
  static Future<void> _resetSecondaryWorker() {
    for (final repo in _liveInstances) {
      repo._dropUserBooks();
    }
    return AttachedFindRefWorker.instance.reset();
  }

  static AttachedDbJob<List<Map<String, dynamic>>> _userBookTocJob(
    _SecondaryTocRequest book, {
    required bool invalidateCache,
  }) => (repository) async {
    if (invalidateCache) {
      await repository.invalidateTocCacheIfChangedExternally();
    }
    return _tocOf(repository, book, includeUserAltToc: true);
  };

  /// ה-TOC של ספר משני; ריק עם זנב ראש-תיבות — חיפוש חוזר בלעדיו, כמו במסד הרשמי.
  /// כשאין בו התאמה מלאה — הכותרות החלופיות של הספר ("פרשת ויצא" מקובץ
  /// הכותרות של ספר אישי), כמו ה-AltToc בקטלוג הרשמי.
  static Future<List<Map<String, dynamic>>> _secondaryToc(
    SeforimRepository repository,
    _SecondaryTocRequest book, {
    required bool includeUserAltToc,
  }) async {
    var toc = await repository.getTocEntriesForReference(
      book.bookId,
      book.bookTitle,
      queryTokens: book.queryTokens,
    );
    final fallback = book.fallbackTokens;
    if (toc.isEmpty && fallback != null) {
      toc = await repository.getTocEntriesForReference(
        book.bookId,
        book.bookTitle,
        queryTokens: fallback,
      );
    }
    if (!includeUserAltToc ||
        toc.any((entry) => entry['partialMatch'] != true)) {
      return toc;
    }
    final alt = await repository.getUserAltTocEntriesForReference(
      book.bookId,
      book.bookTitle,
      queryTokens: fallback ?? book.queryTokens,
    );
    if (alt.isEmpty) return toc;
    return [
      ...toc,
      for (final entry in alt)
        {
          ...entry,
          'reference': qualifyAltTocReference(
            book.bookTitle,
            entry['reference'] as String,
          ),
          'altToc': true,
        },
    ];
  }

  /// מזהה חיבור ייחודי גם בין מופעי worker: מונה החיבורים מתאפס ב-isolate חדש.
  static final int _workerNonce = Random().nextInt(1 << 32);
  static final Expando<int> _connectionSerials = Expando();
  static int _lastConnectionSerial = 0;

  /// רשימת הספרים האישיים, רק אם התוכן השתנה מאז [known]. באותו חיבור PRAGMA
  /// data_version מספיק; בחיבור חדש (אחרי idleClose) מכריעה חתימת התוכן.
  static AttachedDbJob<
    ({_UserBooksVersion version, List<_SecondaryBook>? books})
  >
  _userBooksJob(_UserBooksVersion? known) => (repository) async {
    final db = await repository.database.database;
    final dataVersion =
        db.select('PRAGMA data_version').first.columnAt(0) as int;
    final serial = _connectionSerials[repository] ??= ++_lastConnectionSerial;
    final connection = '$_workerNonce:$serial';
    if (known != null &&
        known.connection == connection &&
        known.dataVersion == dataVersion) {
      return (version: known, books: null);
    }
    final version = (
      connection: connection,
      dataVersion: dataVersion,
      signature: _userBooksSignature(
        db,
        await repository.database.capabilities,
      ),
    );
    if (known != null && known.signature == version.signature) {
      return (version: version, books: null);
    }
    return (version: version, books: await _readSecondaryBooksFrom(repository));
  };

  /// FNV-1a על העמודות ש-[_readSecondaryBooksFrom] קורא בלבד — משתנה בכל
  /// שינוי שמשפיע על האינדקס (הוספה, מחיקה, שינוי שם, העברת תיקייה).
  static int _userBooksSignature(
    sqlite3.Database db,
    DbCapabilities capabilities,
  ) {
    var hash = 0x811c9dc5;
    for (final (table, columns) in const [
      (
        'book',
        ['id', 'categoryId', 'title', 'filePath', 'fileType', 'orderIndex'],
      ),
      ('category', ['id', 'parentId', 'title']),
    ]) {
      if (!capabilities.has(table)) continue;
      final present = [
        for (final column in columns)
          if (capabilities.hasColumn(table, column)) column,
      ].join(', ');
      for (final row
          in db.select('SELECT $present FROM $table ORDER BY id').rows) {
        for (final value in row) {
          for (final unit in '$value\u0001'.codeUnits) {
            hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
          }
        }
      }
    }
    return hash;
  }

  static String _attachedVersion(AttachedLibrary library) {
    final fingerprint = library.fingerprint;
    return fingerprint == null
        ? ''
        : '${fingerprint.size}:${fingerprint.modifiedMs}';
  }

  // העבודות נבנות בפונקציות סטטיות כדי שהסגור לא יגרור את המופע ל-isolate.
  static AttachedDbJob<List<Map<String, dynamic>>> _attachedTocJob(
    _SecondaryTocRequest book,
  ) =>
      (repository) => _tocOf(repository, book);

  /// כשל בספר אחד אינו מונע איתור בשאר הספרים.
  static Future<List<Map<String, dynamic>>> _tocOf(
    SeforimRepository repository,
    _SecondaryTocRequest book, {
    bool includeUserAltToc = false,
  }) async {
    try {
      return await _secondaryToc(
        repository,
        book,
        includeUserAltToc: includeUserAltToc,
      );
    } catch (e) {
      debugPrint('[FindRef] secondary TOC lookup failed: $e');
      return const [];
    }
  }

  static AttachedDbJob<Map<int, _ExactLine>> _attachedLineRefsJob(
    List<int> bookIds,
    String refKey,
  ) =>
      (repository) async => {
        for (final entry in (await repository.resolveRefKeyInBooks(
          bookIds,
          refKey,
        )).entries)
          entry.key: (
            lineIndex: entry.value.lineIndex,
            lineId: entry.value.lineId,
            heRef: entry.value.heRef,
          ),
      };

  static Future<List<_SecondaryBook>> _attachedBooksJob(
    SeforimRepository repository,
  ) => _readSecondaryBooksFrom(repository);

  /// ספרי מסד מצורף ומנוע ההתאמה שלהם, מקאש שנבנה מחדש כשרשומת המסד או
  /// הכינויים שלו השתנו.
  Future<_SecondaryIndex> _loadAttachedBooks(AttachedLibrary library) async {
    final acronyms = AcronymsCache.instance.attachedAcronymsOf(library.slug);
    final cached = _attachedBooksCache[library.slug];
    final sameLibrary = cached != null && cached.library == library;
    if (sameLibrary &&
        identical(cached.acronyms, acronyms) &&
        cached.index.hasCurrentAliasRules) {
      return cached.index;
    }
    final books = sameLibrary
        ? cached.index.books
        : await AttachedFindRefWorker.instance.run(
            library.path,
            immutable: library.immutable,
            version: _attachedVersion(library),
            job: _attachedBooksJob,
          );
    final index = await _SecondaryIndex.build(books, acronyms: acronyms);
    _attachedBooksCache[library.slug] = (
      library: library,
      acronyms: acronyms,
      index: index,
    );
    return index;
  }

  /// הספרים של מסד משני, כל אחד עם שרשרת הקטגוריות שמעליו וטוקני השם.
  static Future<List<_SecondaryBook>> _readSecondaryBooksFrom(
    SeforimRepository repository,
  ) async {
    final raw = await repository.database.bookDao.getAllLocalBooks();
    // שרשרת התיקיות של כל ספר — בספרים אישיים שם הספר יושב לרוב על
    // התיקייה ('חלק א' בתוך 'שות פלוני'), והיא חלק מהתאמת הכותרת.
    final categories = await repository.database.categoryDao.getAllCategories();
    final byId = {for (final c in categories) c.id: c};
    List<String> chainOf(int categoryId) {
      final titles = <String>[];
      for (
        var c = byId[categoryId];
        c != null && titles.length < 12;
        c = c.parentId == null ? null : byId[c.parentId]
      ) {
        titles.insert(0, c.title);
      }
      return titles;
    }

    return [
      for (final b in raw)
        _SecondaryBook((
          id: b.id,
          title: b.title,
          filePath: b.filePath,
          fileType: b.fileType ?? 'txt',
          orderIndex: b.order,
          folderTitles: chainOf(b.categoryId),
        )),
    ];
  }

  /// ספרי מסד משני (אישי או מצורף): זיהוי הספר ב-[_detectBooks], כמו בקטלוג
  /// הרשמי; ואחריו שורה מדויקת דרך [resolveLineRefs] או תוכן העניינים שבמסד.
  Future<List<DbReferenceResult>> _searchSecondaryBooks(
    _FindRefSearch search, {
    required _SecondaryIndex index,
    required BookSource source,
    required String rootPath,
    required Future<List<List<Map<String, dynamic>>>> Function(
      List<_SecondaryTocRequest> books,
    )
    fetchTocBatch,
    Future<Map<int, _ExactLine>> Function(List<int> bookIds, String refKey)?
    resolveLineRefs,
  }) async {
    final queryTokens = search.queryTokens;
    final folderMatchLengths = <ReferenceBookHit, int>{};
    // רק המילה האחרונה עשויה להיות באמצע הקלדה, וראשי-תיבות בגרשיים הם מילה שלמה
    final quoted = quotedWordsOf(search.rawQuery, _normalizeForMatch);
    final partialFolderToken = quoted.contains(queryTokens.last)
        ? -1
        : queryTokens.length - 1;
    final queryMatchTokens = queryTokens
        .map(bookNameMatchToken)
        .toList(growable: false);
    final folderCandidates = index.folderNames.candidates(
      queryMatchTokens,
      partialFirst: partialFolderToken == 0,
    );
    final books = _BookSearch(
      queryTokens: queryTokens,
      visibility: search.visibility,
      index: index.titles,
      source: source,
      extraHits: (phrase, hits) => _folderNameHits(
        index,
        folderCandidates,
        queryMatchTokens,
        phrase,
        hits,
        search.visibility,
        source,
        folderMatchLengths,
        partialFolderToken,
      ),
    );
    final detection = _detectBooks(books, queryTokens);
    _bookMatchRanks(
      detection,
      queryTokens,
      source: source,
      into: search.bookMatchRanks,
    );

    // ספר יכול לעלות בכמה אורכי צירוף ("ספר המצות" מקורב, "ספר" תחילית), וכל
    // פירוש משאיר זנב אחר — כמו בקטלוג הרשמי; רק זנב זהה הוא כפילות.
    final matches = <({_SecondaryBook book, ReferenceBookHit hit})>[];
    final remainingByHit = <ReferenceBookHit, List<String>>{};
    final seen = <String>{};
    for (final hit in detection.hits) {
      final book = index.byId[hit.bookId];
      if (book == null) continue;
      final phraseTokenCount =
          detection.secondaryPhraseTokenCount[hit] ??
          detection.phraseTokenCount;
      // שם תיקייה + כותרת אינו מוגבל ל-3 הטוקנים של שם ספר.
      final folderLength = folderMatchLengths[hit] ?? 0;
      final remaining = _getRemainingTokens(
        queryTokens,
        hit.titleTokens,
        stripLeadingTokensCount: hit.matchRank >= 3 ? phraseTokenCount : 0,
        prefixMatchTokensCount: hit.matchRank >= 3
            ? 0
            : (folderLength > phraseTokenCount
                  ? folderLength
                  : phraseTokenCount),
      );
      if (!seen.add('${hit.bookId}|${remaining.join(' ')}')) continue;
      matches.add((book: book, hit: hit));
      remainingByHit[hit] = remaining;
    }

    // שאילתה מאוגדת אחת לכל מפתח קנוני, כמו במסלול הספרייה הרשמית.
    final exactLines = <int, _ExactLine>{};
    if (resolveLineRefs != null && queryTokens.length > 1) {
      final tokensAfterAmudMark = _amudMarkTokens(search.rawQuery);
      final bookIdsByKey = <String, List<int>>{};
      final bookIdsByPlainKey = <String, List<int>>{};
      for (final (:book, :hit) in matches) {
        final remaining = remainingByHit[hit]!;
        final lineRefTokens =
            tokensAfterAmudMark > 0 && remaining.length > tokensAfterAmudMark
            ? remaining.sublist(0, remaining.length - tokensAfterAmudMark)
            : remaining;
        if (book.record.fileType == 'pdf' || lineRefTokens.length < 2) continue;
        final key = buildRefKey(lineRefTokens.join(' '));
        if (key != null) (bookIdsByKey[key] ??= []).add(book.record.id);
        final plainKey = _plainRefKey(lineRefTokens, key);
        if (plainKey != null) {
          (bookIdsByPlainKey[plainKey] ??= []).add(book.record.id);
        }
      }
      for (final byKey in [bookIdsByKey, bookIdsByPlainKey]) {
        for (final entry in byKey.entries) {
          final unresolved = [
            for (final id in entry.value)
              if (!exactLines.containsKey(id)) id,
          ];
          if (unresolved.isEmpty) continue;
          exactLines.addAll(
            await _awaitCurrent(resolveLineRefs(unresolved, entry.key)),
          );
        }
      }
    }

    // התקרה נותנת את חיפושי ה-TOC לפי איכות ההתאמה (זהה, תחילית, מכיל,
    // מקורב) ואז לפי כיסוי השם ("שות פלוני חלק טו ג" → "חלק טו").
    final wantsToc = <ReferenceBookHit>[
      for (final (book: _, :hit) in matches)
        if (queryTokens.length > 1 &&
            (remainingByHit[hit]!.isNotEmpty ||
                _acronymSectionTokens(hit).isNotEmpty))
          hit,
    ];
    final significant = _significantTokens(queryTokens);
    final ranked = [
      for (var i = 0; i < wantsToc.length; i++)
        (
          index: i,
          hit: wantsToc[i],
          coverage: _titleCoverage(wantsToc[i].titleTokens, significant),
        ),
    ];
    mergeSort(
      ranked,
      compare: (a, b) {
        final byRank = a.hit.rankOrder.compareTo(b.hit.rankOrder);
        if (byRank != 0) return byRank;
        final byCoverage = b.coverage.compareTo(a.coverage);
        return byCoverage != 0 ? byCoverage : a.index.compareTo(b.index);
      },
    );
    final tocAllowed = {
      for (final e in ranked.take(maxSecondaryTocLookups)) e.hit,
    };

    // מילה אחת, רק כותרת, או ספר מעבר לתקרה — הספר בלבד, בלי ערכי TOC.
    final tocRequests = <_SecondaryTocRequest>[];
    final tocIndexByMatch = <int?>[];
    for (final (:book, :hit) in matches) {
      if (!tocAllowed.contains(hit)) {
        tocIndexByMatch.add(null);
        continue;
      }
      final remainingTokens = remainingByHit[hit]!;
      final sectionTokens = _acronymSectionTokens(hit);
      tocIndexByMatch.add(tocRequests.length);
      tocRequests.add((
        bookId: book.record.id,
        bookTitle: book.record.title,
        queryTokens: [...sectionTokens, ...remainingTokens],
        fallbackTokens: sectionTokens.isEmpty || remainingTokens.isEmpty
            ? null
            : remainingTokens,
      ));
    }
    final tocs = tocRequests.isEmpty
        ? const <List<Map<String, dynamic>>>[]
        : await _awaitCurrent(fetchTocBatch(tocRequests));

    final out = <DbReferenceResult>[];
    for (var m = 0; m < matches.length; m++) {
      final (:book, :hit) = matches[m];
      final record = book.record;
      final remainingTokens = remainingByHit[hit]!;
      final isPdf = record.fileType == 'pdf';
      final bookPath = record.folderTitles.isEmpty
          ? rootPath
          : record.folderTitles.join(', ');
      DbReferenceResult result({
        required String reference,
        required int segment,
        int tocLevel = 1,
        int sourceLineId = 0,
        bool isAltToc = false,
        bool isSourceLine = false,
        bool isPartialTocMatch = false,
      }) => DbReferenceResult(
        title: record.title,
        reference: reference,
        segment: segment,
        isPdf: isPdf,
        fileType: record.fileType,
        filePath: record.filePath ?? '',
        orderIndex: record.orderIndex,
        tocLevel: tocLevel,
        bookId: record.id,
        bookPath: bookPath,
        sourceLineId: sourceLineId,
        source: source,
        isAltToc: isAltToc,
        isSourceLine: isSourceLine,
        isPartialTocMatch: isPartialTocMatch,
      );

      final exact = exactLines[record.id];
      if (exact != null) {
        out.add(
          result(
            reference:
                exact.heRef ?? '${record.title} ${remainingTokens.join(' ')}',
            segment: exact.lineIndex,
            tocLevel: 3,
            sourceLineId: exact.lineId,
            isSourceLine: true,
          ),
        );
      }

      final tocIndex = tocIndexByMatch[m];
      if (tocIndex == null) {
        out.add(result(reference: record.title, segment: 0));
        continue;
      }
      final toc = tocs[tocIndex];
      for (final entry in toc) {
        out.add(
          result(
            reference: entry['reference'] as String,
            segment: entry['segment'] as int,
            tocLevel: entry['level'] as int,
            sourceLineId: entry['dbLineId'] as int? ?? 0,
            isAltToc: entry['altToc'] == true,
            isPartialTocMatch: entry['partialMatch'] == true,
          ),
        );
      }
      // כשכינוי אינו מציין חלק, או שהזנב הוא שם התיקייה, מציגים את הספר.
      if (toc.isEmpty &&
          (remainingTokens.isEmpty ||
              (record.folderTitles.isNotEmpty &&
                  _tokensNameLeafCategory(
                    record.folderTitles.last,
                    remainingTokens,
                  )))) {
        out.add(result(reference: record.title, segment: 0));
      }
    }
    return out;
  }

  /// שם התיקייה ואחריו הכותרת ('שות פלוני חלק א'): בספרים אישיים שם הספר יושב
  /// לרוב על התיקייה. רק לספרים שהמנוע לא מצא בצירוף [phrase].
  static List<ReferenceBookHit> _folderNameHits(
    _SecondaryIndex index,
    List<int> candidates,
    List<String> queryMatchTokens,
    String phrase,
    List<ReferenceBookHit> hits,
    FindRefVisibility visibility,
    BookSource source,
    Map<ReferenceBookHit, int> matchLengths,
    int partialFolderToken,
  ) {
    final phraseLength = phrase.split(' ').length;
    final found = {for (final hit in hits) hit.bookId};
    final restrict = !visibility.isUnrestricted;
    final out = <ReferenceBookHit>[];
    for (final position in candidates) {
      final book = index.books[position];
      final record = book.record;
      if (found.contains(record.id)) continue;
      if (restrict &&
          !visibility.allowsCandidate(
            source,
            record.id,
            record.filePath ?? '',
            fileType: record.fileType,
          )) {
        continue;
      }
      for (var i = book.folderNameTokens.length - 1; i >= 0; i--) {
        final candidate = book.folderNameTokens[i];
        final n = _leadingPrefixMatch(
          book.folderMatchTokens[i],
          queryMatchTokens,
          queryMatchTokens.length.clamp(0, candidate.length),
          wholeWords: candidate.length - book.titleTokens.length,
          partialIndex: partialFolderToken,
        );
        // ההתאמה חייבת לכסות את כל מילות התיקייה שבשם — אחרת 'שות' לבדה
        // הייתה גוררת את כל תוכן התיקייה.
        if (n == null ||
            n < candidate.length - book.titleTokens.length ||
            n < phraseLength) {
          continue;
        }
        final name = candidate.join(' ');
        final hit = ReferenceBookHit(
          bookId: record.id,
          title: record.title,
          normalizedTitle: name,
          filePath: record.filePath ?? '',
          fileType: record.fileType,
          matchRank: name == phrase ? 0 : 1,
          isWholeTitlePrefix: bookNameMatchForm(
            name,
          ).startsWith('${bookNameMatchForm(phrase)} '),
          orderIndex: record.orderIndex,
          titleTokens: candidate,
        );
        matchLengths[hit] = n;
        out.add(hit);
        break;
      }
    }
    return out;
  }

  /// מספר הטוקנים המובילים הארוך ביותר (עד [cap]) שכל אחד מהם תחילית של
  /// הטוקן שבאותו מקום ב-[nameTokens]. [wholeWords] הראשונים (מילות התיקייה)
  /// נדרשים במלואם, חוץ מ-[partialIndex] — אחרת "רא"ש" התאים לכל תיקיית "ראשונים".
  /// שני הצדדים כבר ב-[bookNameMatchToken].
  static int? _leadingPrefixMatch(
    List<String> nameTokens,
    List<String> queryTokens,
    int cap, {
    int wholeWords = 0,
    int partialIndex = -1,
  }) {
    final limit = cap < nameTokens.length ? cap : nameTokens.length;
    var n = 0;
    while (n < limit) {
      final name = nameTokens[n];
      final query = queryTokens[n];
      final whole = n < wholeWords && n != partialIndex;
      if (whole ? name != query : !name.startsWith(query)) break;
      n++;
    }
    return n == 0 ? null : n;
  }

  Future<List<DbReferenceResult>> _enrichWithPaths(
    List<DbReferenceResult> results,
  ) async {
    // Only fetch paths for results that don't already have one set.
    // Personal books have bookPath='ספרים אישיים' pre-set; enriching them via
    // the official DB would overwrite that with a colliding official book's path
    // (user_books.db and seforim.db share no bookId namespace).
    final uniqueIds = results
        .where((r) => r.bookPath.isEmpty)
        .map((r) => r.bookId)
        .where((id) => id > 0)
        .toSet();
    if (uniqueIds.isEmpty) return _dropTalmudBavliPdfRefs(results);

    // בייצור הנתיבים כבר בקאש מה-warmUp — Future לכל ספר רק למה שחסר בו.
    final cache = ReferenceBooksCache.instance;
    final pathMap = <int, String>{};
    final missing = <int>[];
    for (final id in uniqueIds) {
      final cached = getCategoryPath == null
          ? cache.getCategoryPathForBookSync(id)
          : null;
      if (cached == null) {
        missing.add(id);
      } else {
        pathMap[id] = cached;
      }
    }
    if (missing.isNotEmpty) {
      final pathFn = getCategoryPath ?? cache.getCategoryPathForBook;
      await Future.wait(
        missing.map((id) async {
          pathMap[id] = await pathFn(id);
        }),
      );
    }

    final enriched = results.map((r) {
      if (r.bookPath.isNotEmpty) return r; // already set — don't overwrite
      final path = r.bookId > 0 ? (pathMap[r.bookId] ?? '') : '';
      if (path.isEmpty) return r;
      return r.copyWith(bookPath: path);
    }).toList();
    return _dropTalmudBavliPdfRefs(enriched);
  }

  /// מילות הכותרת והכינוי חולקות ציון כיסוי, כדי שכינוי קצר לא ידחק נושא
  /// מפורש או כינוי ארוך יותר ממכסת חיפושי תוכן העניינים.
  List<ReferenceBookHit> _prioritizeByTitleCoverage(
    _BookDetection detection,
    List<String> queryTokens,
    Map<ReferenceBookHit, int> coverage,
  ) {
    final hits = detection.hits;
    final significant = _significantTokens(queryTokens);
    if (hits.length <= _maxTocLookups || significant.length < 2) return hits;

    final indexed =
        [
          for (var i = 0; i < hits.length; i++)
            (
              index: i,
              hit: hits[i],
              score: coverage.putIfAbsent(
                hits[i],
                () => _nameCoverage(hits[i], significant),
              ),
            ),
        ]..sort((a, b) {
          final c = b.score.compareTo(a.score);
          return c != 0 ? c : a.index.compareTo(b.index);
        });
    return [for (final e in indexed) e.hit];
  }

  /// כרך אחר דורש התאמה פנימית כשהתגלה כרך מבוקש עם אותו שם חיבור.
  static Map<String, List<({String unit, int number})>> _volumeRequirements(
    List<ReferenceBookHit> hits,
    List<String> queryTokens,
  ) {
    final requested = <String, int>{};
    for (final volume in findRefVolumes(queryTokens)) {
      requested.putIfAbsent(volume.unit, () => volume.number);
    }
    if (requested.isEmpty) return const {};

    final namedWorks = <String>{};
    final otherVolumes =
        <String, List<({String title, String unit, int number})>>{};
    for (final hit in hits) {
      if (hit.titleTokens.length <= 2) continue;
      for (final volume in findRefVolumes(hit.titleTokens)) {
        final number = requested[volume.unit];
        if (number == null) continue;
        final work = ([
          ...hit.titleTokens,
        ]..removeAt(volume.index + 1)).join(' ');
        if (number == volume.number) {
          namedWorks.add(work);
        } else {
          (otherVolumes[work] ??= []).add(
            (title: hit.title, unit: volume.unit, number: number),
          );
        }
      }
    }
    final required = <String, List<({String unit, int number})>>{};
    for (final work in namedWorks) {
      for (final other in otherVolumes[work] ?? const []) {
        (required[other.title] ??= []).add((
          unit: other.unit,
          number: other.number,
        ));
      }
    }
    return required;
  }

  static int _nameCoverage(ReferenceBookHit hit, List<String> tokens) {
    final words = {
      ...hit.titleMatchTokens,
      ...titleMatchTokens(normalizeForFindRefMatch(hit.matchedTerm ?? '')),
    }.map(bookNameMatchToken).toSet();
    return tokens
        .where((token) => words.contains(bookNameMatchToken(token)))
        .length;
  }

  /// טוקני שאילתה שאינם אותיות-מיקום בודדות.
  static List<String> _significantTokens(List<String> queryTokens) =>
      queryTokens.where((t) => t.length >= 2).toList(growable: false);

  /// כמה מ-[significant] מופיעים כטוקן שלם ב-[titleTokens].
  static int _titleCoverage(
    List<String> titleTokens,
    List<String> significant,
  ) {
    var score = 0;
    for (final qt in significant) {
      // התאמת טוקן שלם, כולל אות-חיבור בכותרת — אותם כללים כמו
      // ב-[_getRemainingTokens], אחרת ספר שהותאם דרך ו' החיבור ייחתך בתקרה.
      var inTitle = false;
      for (var ti = 0; ti < titleTokens.length && !inTitle; ti++) {
        final tt = titleTokens[ti];
        inTitle =
            tt == qt ||
            titleTokenWithoutConjunction(tt, allowVav: ti > 0) == qt;
      }
      if (inTitle) score++;
    }
    return score;
  }

  /// זנב כינוי שאינו בשם הספר מציין חלק בתוכו: "טור יורה דעה" → "יורה דעה".
  /// כינוי שמזהה רק את הספר, כמו "שוע אוח", אינו מוסיף טוקני חלק.
  static List<String> _acronymSectionTokens(ReferenceBookHit hit) {
    final term = hit.matchedTerm;
    if (hit.matchRank != 3 || term == null || hit.matchesDerivedAlias) {
      return const [];
    }

    final termTokens = term.split(' ').where((t) => t.isNotEmpty).toList();
    final titleTokens = hit.titleMatchTokens;
    var start = termTokens.length;
    while (start > 0 && !titleTokens.contains(termTokens[start - 1])) {
      start--;
    }
    if (start == 0) return const [];
    final section = termTokens.sublist(start);
    // "תוספות בק" של "תוספות על בבא קמא": "בק" הוא ראשי התיבות של המשך השם, לא
    // חלק בתוכו. בחיפוש ה-TOC הוא נקרא הפוך כדף קב (#7973).
    final at = hit.titleTokens.indexOf(termTokens[start - 1]);
    final rest = at < 0
        ? const <String>[]
        : hit.titleTokens.skip(at + 1).skipWhile((word) => word == 'על');
    if (section.length == 1 &&
        rest.length >= 2 &&
        section.single.replaceAll(RegExp('["\'״׳]'), '') ==
            rest.map((word) => word[0]).join()) {
      return const [];
    }
    return section;
  }

  /// "חומ" ← "חושן משפט": צורת החלק המלאה, כפי שהיא ב-heRef, מתוך כינוי אחר
  /// של אותו ספר ("טור חושן משפט").
  List<String> _spelledOutSection(int bookId, List<String> section) {
    if (section.length != 1) return section;
    final terms = AcronymsCache.instance.getAcronymsForBook(bookId) ?? const [];
    for (final term in terms) {
      final words = _tokenize(term);
      for (var i = 1; i < words.length; i++) {
        final tail = words.sublist(i);
        if (hebrewAbbreviationMatchesWords(section.single, tail)) return tail;
      }
    }
    return section;
  }

  /// מילת כותרת שהיא גם שם החלק ("שב שמעתתא" ← "שמעתתא א"): כשהתאמת TOC
  /// קוראת את המספר המוביל כמספר החלק, מחזירה את המילה.
  String? _titleWordSection(
    ReferenceBookHit hit,
    List<Map<String, dynamic>> toc,
    List<String> remaining,
  ) {
    if (remaining.length < 2) return null;
    final title = hit.titleTokens;
    for (final entry in toc) {
      final words = _tokenize(_normalizeForMatch(entry['reference'] as String));
      // מופע המילה בתוך שם הספר שבראש הנתיב אינו שם חלק.
      final start =
          words.length >= title.length &&
              listEquals(words.sublist(0, title.length), title)
          ? title.length
          : 0;
      for (var i = start; i + 1 < words.length; i++) {
        final word = words[i];
        if (words[i + 1] == remaining.first &&
            word.length > 1 &&
            title.contains(word) &&
            !isStructureWord(word)) {
          return word;
        }
      }
    }
    return null;
  }

  /// האם זנב הכינוי ("טור יוד") הוא חלק שנמצא בתוכן העניינים, ולא סתם המשך
  /// השם ("חזקוני על התורה").
  bool _tocNamesSection(ReferenceBookHit hit, List<Map<String, dynamic>> toc) {
    final section = _spelledOutSection(hit.bookId, _acronymSectionTokens(hit));
    if (section.isEmpty) return false;
    for (final entry in toc) {
      final words = _tokenize(_normalizeForMatch(entry['reference'] as String));
      for (var i = 0; i < words.length; i++) {
        for (var n = 2; section.length == 1 && n <= 3; n++) {
          final window = words.sublist(i, min(i + n, words.length));
          if (hebrewAbbreviationMatchesWords(section.single, window)) {
            return true;
          }
        }
        if (i + section.length <= words.length &&
            listEquals(words.sublist(i, i + section.length), section)) {
          return true;
        }
      }
    }
    return false;
  }

  /// מזהה שאילתת דיבור-המתחיל: סמן ד"ה אחרי שם הספר, ואחריו לפחות מילה אחת.
  /// מחזיר את ראש השאילתה (שם הספר וציון פנימי) ואת טקסט הדיבור.
  @visibleForTesting
  static ({List<String> headTokens, String prefix})?
  detectDibburQueryForTesting(
    List<String> tokens,
  ) => _detectDibburQuery(tokens);

  static ({List<String> headTokens, String prefix})? _detectDibburQuery(
    List<String> tokens,
  ) {
    for (var i = 1; i < tokens.length - 1; i++) {
      final markerLength = _dibburMarkerLength(tokens, i);
      if (markerLength == 0) continue;
      final tail = tokens.sublist(i + markerLength);
      if (tail.isEmpty) return null;
      return (headTokens: tokens.sublist(0, i), prefix: tail.join(' '));
    }
    return null;
  }

  /// אורך הסמן שמתחיל ב-[index], או 0 אם אין שם סמן. הגרשיים כבר הוסרו
  /// בנרמול, ולכן ד"ה הוא הטוקן "דה".
  static int _dibburMarkerLength(List<String> tokens, int index) {
    final token = tokens[index];
    if (token == 'דה' || token == 'דהמתחיל') return 1;
    if (token != 'דיבור' && token != 'דבור') return 0;
    if (index + 1 >= tokens.length) return 0;
    final next = tokens[index + 1];
    return (next == 'המתחיל' || next == 'מתחיל') ? 2 : 0;
  }

  /// דיבורי-המתחיל של שאילתת ד"ה בספרים שזוהו, ממופתחים לפי bookId. ציון
  /// שנשאר לספר ב-[remainingByHit] ("סנהדרין עט") מגביל אותו לדיבורים שבתוכו.
  Future<Map<int, List<_Dibbur>>> _resolveDibburim(
    _FindRefSearch search,
    List<ReferenceBookHit> bookHits, {
    Map<ReferenceBookHit, List<String>> remainingByHit = const {},
  }) async {
    final resolve = resolveDibburim;
    final prefix = search.dibburPrefix;
    if (resolve == null || prefix == null || prefix.isEmpty) return const {};

    final bookIds = <int>[
      for (final hit in bookHits)
        if (hit.bookId > 0 && hit.fileType != 'pdf') hit.bookId,
    ];
    if (bookIds.isEmpty) return const {};

    final searched = bookIds.take(_maxDibburBooks).toList();
    final locations = <int, DibburLocation>{};
    for (final MapEntry(key: hit, value: remaining) in remainingByHit.entries) {
      final keyTokens = refKeyTokens(
        remaining.map((token) => token == 'סי' ? 'סימן' : token).join(' '),
      );
      if (!searched.contains(hit.bookId)) continue;
      locations[hit.bookId] = (bookTitle: hit.title, keyTokens: keyTokens);
    }
    final rows = await _awaitCurrent(
      resolve(
        searched,
        prefix,
        containsBookIds: searched.take(_maxDibburContainsBooks).toList(),
        locations: locations,
      ),
    );

    final resolved = <int, List<_Dibbur>>{};
    for (final row in rows) {
      final display = (row['display'] as String?) ?? '';
      if (display.isEmpty) continue;
      (resolved[row['bookId'] as int] ??= []).add(
        (
          lineIndex: row['lineIndex'] as int,
          lineId: row['lineId'] as int? ?? 0,
          display: display,
        ),
      );
    }
    return resolved;
  }

  /// מיפוי bookId → השורות המדויקות שאליהן מצביעה ההפניה, דרך אינדקס `line_ref`.
  ///
  /// שאילתה מאוגדת אחת לכל מפתח קנוני — לא פנייה לכל ספר מועמד. ריק כשאין
  /// הזרקה (בדיקות) או כשהמסד נבנה לפני האינדקס, ואז נשאר מסלול ה-TOC.
  Future<Map<int, List<_ExactLine>>> _resolveExactLines(
    List<ReferenceBookHit> bookHits,
    Map<ReferenceBookHit, List<String>> remainingByHit, {
    int tokensAfterRange = 0,
    Set<int> namedSectionBookIds = const {},
    Map<int, String> titleSections = const {},
  }) async {
    final resolve = resolveLineRefs;
    if (resolve == null) return const {};

    final bookIdsByKey = <String, List<int>>{};
    final bookIdsBySectionKey = <String, List<int>>{};
    final bookIdsByPlainKey = <String, List<int>>{};
    for (final hit in bookHits) {
      if (hit.bookId <= 0 || hit.fileType == 'pdf') continue;
      // רכיב יחיד ("ישעיהו לב") הוא ברמת TOC — אין מה לחפש ברמת שורה.
      var remaining = remainingByHit[hit] ?? const <String>[];
      // טווח ("לב יא-יג") נפתח בתחילתו; המקף כבר נבלע בנרמול השאילתה.
      if (tokensAfterRange > 0 && remaining.length > tokensAfterRange) {
        remaining = remaining.sublist(0, remaining.length - tokensAfterRange);
      }
      if (remaining.length < 2) continue;
      final key = buildRefKey(remaining.join(' '));
      if (key != null) (bookIdsByKey[key] ??= []).add(hit.bookId);
      final plainKey = _plainRefKey(remaining, key);
      if (plainKey != null) {
        (bookIdsByPlainKey[plainKey] ??= []).add(hit.bookId);
      }
      // החלק שבזנב ראש-התיבות ("טור חושן משפט") הוא חלק מה-heRef של השורה.
      final section = switch (titleSections[hit.bookId]) {
        final word? => [word],
        null => _spelledOutSection(hit.bookId, _acronymSectionTokens(hit)),
      };
      if (section.isEmpty) continue;
      final sectionKey = buildRefKey([...section, ...remaining].join(' '));
      if (sectionKey != null) {
        (bookIdsBySectionKey[sectionKey] ??= []).add(hit.bookId);
      }
    }

    final resolved = <int, List<_ExactLine>>{};
    // מפתח עם החלק נפתר אחרון כדי שיגבר על המפתח בלעדיו.
    for (final byKey in [bookIdsByKey, bookIdsBySectionKey]) {
      for (final entry in byKey.entries) {
        final lines = await _awaitCurrent(resolve(entry.value, entry.key));
        lines.forEach((bookId, line) => resolved[bookId] = [line]);
      }
    }
    // ה-heRef ממוספר בלי מילות המבנה שבשאילתה ("כלל לה דין יא" ← "לה, יא").
    for (final entry in bookIdsByPlainKey.entries) {
      final unresolved = [
        for (final id in entry.value)
          if (!resolved.containsKey(id)) id,
      ];
      if (unresolved.isEmpty) continue;
      final lines = await _awaitCurrent(resolve(unresolved, entry.key));
      lines.forEach((bookId, line) => resolved[bookId] = [line]);
    }

    // שם החלק הושמט ("טור שט ג"): ההפניה עשויה להתקיים בכמה חלקים, וכל אחד
    // מוצע. רק לספרים שהמפתח המלא לא פתר, ולא כשהשאילתה נקבה בחלק ("טור יוד").
    final resolvePartial = resolvePartialLineRefs;
    if (resolvePartial != null) {
      for (final entry in bookIdsByKey.entries) {
        final unresolved = [
          for (final id in entry.value)
            if (!resolved.containsKey(id) && !namedSectionBookIds.contains(id))
              id,
        ];
        if (unresolved.isEmpty) continue;
        final partialKey = buildPartialRefKey(entry.key)!;
        resolved.addAll(
          await _awaitCurrent(resolvePartial(unresolved, partialKey)),
        );
      }
    }
    return resolved;
  }

  /// מספר הטוקנים שאחרי סימן הטווח בשאילתה הגולמית — הנרמול הופך את המקף
  /// לרווח, ובלי הספירה הזו "לב יא-יג" היה נראה כהפניה תלת-רכיבית.
  int _tokensAfterRange(String rawQuery, List<String> queryTokens) {
    final dash = rawQuery.indexOf(_rangeDash);
    if (dash <= 0) return 0;
    final head = _tokenize(_normalizeForMatch(rawQuery.substring(0, dash)));
    final after = queryTokens.length - head.length;
    return after > 0 ? after : 0;
  }

  /// 1 כשהשאילתה מסתיימת בציון עמוד ("מגילה ה." / "ה:"): הנרמול הופך את
  /// הסימן לטוקן "א"/"ב", שהוא עמוד הדף ולא מספר הלכה או פסוק — בלעדיו "ה א"
  /// נפתר כשורה "אסתר, ה, א" שקודמת לגמרא.
  int _amudMarkTokens(String rawQuery) =>
      hasFindRefTrailingAmudMark(rawQuery) ? 1 : 0;

  /// האם [tokens] הם שם-קטע ואחריו ציטוט דף ("בראשית דף לו") — הצורה שבה
  /// מציינים פרשה בזוהר ואת הדף שבתוכה.
  static bool _isSectionThenDafCitation(List<String> tokens) =>
      tokens.length >= 2 && parseDafCitation(tokens.sublist(1)) != null;

  static int _specificityRank(DbReferenceResult r) => findRefSpecificityRank(
    isSourceLine: r.isSourceLine,
    isAltToc: r.isAltToc,
    tocLevel: r.tocLevel,
    isPartialTocMatch: r.isPartialTocMatch,
  );

  /// האם כל [remainingTokens] הם מילים בשם הקטגוריה *הישירה* של הספר. רק
  /// העלה נבדק — segment אב ("הלכה", "מפרשים") משותף לאלפי ספרים והיה מחזיר
  /// כל אחד מהם. טוקן בן אות-שתיים הוא טוקן מיקום ולא שם קטגוריה.
  /// [wholeName] — הזנב חייב לכסות גם את כל מילות השם, מלבד "ספר".
  bool _remainingTokensAreLeafCategory(
    int bookId,
    List<String> remainingTokens, {
    bool wholeName = false,
  }) {
    final leaf = _leafCategory(bookId);
    if (leaf == null) return false;
    return _tokensNameLeafCategory(
      leaf,
      remainingTokens,
      wholeName: wholeName,
    );
  }

  String? _leafCategory(int bookId) {
    final resolver =
        getCategoryPathSync ??
        ReferenceBooksCache.instance.getCategoryPathForBookSync;
    final path = resolver(bookId);
    if (path == null || path.isEmpty) return null;
    return path.split(', ').last;
  }

  String? _rootCategory(int bookId) {
    final resolver =
        getCategoryPathSync ??
        ReferenceBooksCache.instance.getCategoryPathForBookSync;
    final path = resolver(bookId);
    if (path == null || path.isEmpty) return null;
    return path.split(', ').first;
  }

  Set<String> _leafCategoryTokens(int bookId) {
    final leaf = _leafCategory(bookId);
    if (leaf == null) return const {};
    return titleMatchTokens(_normalizeForMatch(leaf));
  }

  /// האם כל [remainingTokens] הם מילים בשם הקטגוריה [leaf].
  bool _tokensNameLeafCategory(
    String leaf,
    List<String> remainingTokens, {
    bool wholeName = false,
  }) {
    if (remainingTokens.isEmpty) return false;
    if (remainingTokens.any((t) => t.length < 3)) return false;
    final leafWords = _normalizeForMatch(leaf).split(' ');
    final leafTokens = titleMatchTokensOf(leafWords);
    final matched = <String>{};
    for (final qt in remainingTokens) {
      if (leafTokens.contains(qt)) {
        matched.add(qt);
        continue;
      }
      final bare = titleTokenWithoutConjunction(qt, allowVav: true);
      if (bare == null || !leafTokens.contains(bare)) return false;
      matched.add(bare);
    }
    // "ספר" לבדו אינו מספיק לשם תיקייה ארוך יותר ("ספר זמנים").
    if (leafWords.length > 1 && matched.every((t) => t == 'ספר')) {
      return false;
    }
    if (!wholeName) return true;
    for (var i = 0; i < leafWords.length; i++) {
      final word = leafWords[i];
      if (word.isEmpty || word == 'ספר' || matched.contains(word)) continue;
      final bare = titleTokenWithoutConjunction(word, allowVav: i > 0);
      if (bare == null || !matched.contains(bare)) return false;
    }
    return true;
  }

  List<String> _getRemainingTokens(
    List<String> queryTokens,
    List<String> titleTokens, {
    int stripLeadingTokensCount = 0,
    int prefixMatchTokensCount = 0,
  }) {
    final remaining = List<String>.from(queryTokens);
    final stripped = <String>[];

    if (stripLeadingTokensCount > 0) {
      final toRemove = stripLeadingTokensCount.clamp(0, remaining.length);
      stripped.addAll(remaining.take(toRemove));
      remaining.removeRange(0, toRemove);
    }

    // בליעת-תחילית מותרת רק לטוקנים שהרכיבו את התאמת שם-הספר — טוקן מיקום
    // (סימן בן 4 אותיות כמו "תרלד") לעולם אינו חלק מה-phrase המוביל הזה.
    final prefixEligible = queryTokens.take(prefixMatchTokensCount).toSet();

    // אות בודדת בכותרת ("חלק א", "א - ב") נבלעת רק מרצף מילות-הכותרת שבראש
    // השאילתה — אחרת היא בולעת את אות המיקום ("סימן לא סעיף ב").
    final titleSet = titleTokens.toSet();
    var titleRun = max(stripped.length, prefixMatchTokensCount);
    while (titleRun < queryTokens.length &&
        titleSet.contains(queryTokens[titleRun])) {
      titleRun++;
    }
    var titleRunLeft = titleRun - stripped.length;

    // מילה של שם המסכת שבלעה מילה מהשאילתה ("ראש" של "על ראש השנה" מול
    // "רא"ש") — המסכת כבר נקראה, וראשי התיבות שלה אינם נבלעים שוב (8437).
    final tractateStart = _tractateNameAt(titleTokens)?.start;
    var tractateWordMatched = false;

    for (var ti = 0; ti < titleTokens.length; ti++) {
      final token = titleTokens[ti];
      // מילת כותרת שהכינוי כבר בלע ("חזוא טהרות") אינה בולעת שוב את הזנב.
      if (stripped.remove(token)) continue;
      var idx = remaining.indexOf(token);
      if (token.length == 1) {
        if (idx >= titleRunLeft) continue;
        if (idx != -1) {
          remaining.removeAt(idx);
          titleRunLeft--;
        }
        continue;
      }
      // אות-חיבור בכותרת שהמשתמש לא הקליד — ראו
      // [titleTokenWithoutConjunction].
      if (idx == -1) {
        final bare = titleTokenWithoutConjunction(token, allowVav: ti > 0);
        if (bare != null) idx = remaining.indexOf(bare);
      }
      // כתיב מלא/חסר קודם לתחילית — אחרת "של" נבלע ב"שלחנו" ו"שולחנו" נשאר.
      if (idx == -1 && prefixEligible.isNotEmpty) {
        final matchToken = bookNameMatchToken(token);
        idx = remaining.indexWhere(
          (t) =>
              prefixEligible.contains(t) &&
              isBookTitleSpellingVariant(bookNameMatchToken(t), matchToken),
        );
      }
      // כתיב מקוצר של שם הספר: "ירמיה" מול "ירמיהו". רצפת 2 תווים —
      // כמו בחריג אות-החיבור, אות בודדת נשארת תמיד טוקן מיקום.
      if (idx == -1 && prefixEligible.isNotEmpty) {
        idx = remaining.indexWhere(
          (t) =>
              t.length >= 2 &&
              prefixEligible.contains(t) &&
              token.startsWith(t),
        );
      }
      // כמו בזיהוי הספר: וו/יי כפולות וה"א לפני ראשי-תיבות ([bookNameMatchToken]).
      if (idx == -1) {
        final matchToken = bookNameMatchToken(token);
        idx = remaining.indexWhere(
          (t) =>
              t.length >= 2 &&
              (bookNameMatchToken(t) == matchToken ||
                  (prefixEligible.contains(t) &&
                      matchToken.startsWith(bookNameMatchToken(t)))),
        );
      }
      if (idx != -1) {
        if (idx < titleRunLeft) titleRunLeft--;
        remaining.removeAt(idx);
        if (tractateStart != null && ti >= tractateStart) {
          tractateWordMatched = true;
        }
      }
    }
    // כינוי שכבר בלע את ראשי התיבות ("פסקי תוספות עז") משאיר את השני כדף.
    final initials = remaining.indexWhere(
      (t) =>
          !tractateWordMatched &&
          _isTractateInitials(t, titleTokens) &&
          !stripped.contains(t) &&
          !_namesTractate(queryTokens, titleTokens) &&
          !_isExplicitLocationToken(queryTokens, t),
    );
    if (initials != -1) remaining.removeAt(initials);

    return remaining;
  }

  static bool _isExplicitLocationToken(List<String> query, String token) {
    const locationWords = {'דף', 'עמוד', 'סימן', 'סי'};
    for (var i = 1; i < query.length; i++) {
      if (query[i] == token && locationWords.contains(query[i - 1])) {
        return true;
      }
    }
    return false;
  }

  /// השאילתה נוקבת במסכת של [title] (מה שאחרי "על" / "על מסכת", או הכותרת
  /// עצמה), ולכן ראשי תיבות של מסכת אחרת שבה הם דף ("מאירי שבת עז").
  static bool _namesTractate(List<String> query, List<String> title) {
    final name = _tractateOfTitle(title);
    return name.isNotEmpty && ' ${query.join(' ')} '.contains(' $name ');
  }

  /// "בבא קמא" של "... על מסכת בבא קמא", "... על בבא קמא" או "משנה בבא קמא";
  /// "שבת" של "מאירי על שבת".
  static String _tractateOfTitle(List<String> title) {
    final al = title.lastIndexOf('על');
    final start =
        _tractateNameAt(title)?.start ??
        (al > 0
            ? al + 1
            : title.isNotEmpty &&
                  (title.first == 'מסכת' || title.first == 'משנה')
            ? 1
            : 0);
    return title.skip(start).join(' ');
  }

  /// "בק" של "... על מסכת בבא קמא": ראשי התיבות של שם המסכת שבסוף שם הספר הם
  /// חלק משמו, לא דף קב בתוכו (#8181).
  static bool _isTractateInitials(String token, List<String> titleTokens) {
    final tractate = _tractateNameAt(titleTokens);
    if (token.length < 2 || tractate == null) return false;
    final words = titleTokens.skip(tractate.start);
    return tractate.abbreviation == token ||
        (tractate.abbreviation == null &&
            words.length == token.length &&
            words.map((word) => word[0]).join() == token);
  }

  /// שם המסכת שבסוף שם הספר: אחרי "על מסכת" / "על משנה", או אחרי "על" כשהוא
  /// `section` בכללי הכינויים ("... על בבא קמא", עם הקיצור שהכלל נותן לו — #8138).
  /// לא סתם אחרי "על", כדי שסימן כמו "שע" לא ייקרא כ"שלחן ערוך".
  static ({int start, String? abbreviation})? _tractateNameAt(
    List<String> title,
  ) {
    final marker = title.lastIndexWhere(
      (word) => word == 'מסכת' || word == 'משנה',
    );
    if (marker > 0 && title[marker - 1] == 'על') {
      return (start: marker + 1, abbreviation: null);
    }
    final al = title.lastIndexOf('על');
    if (al < 1) return null;
    final abbreviation = AcronymsCache.instance.aliasRules.sectionAbbreviation(
      title.skip(al + 1).join(' '),
    );
    return abbreviation == null
        ? null
        : (start: al + 1, abbreviation: abbreviation);
  }

  List<DbReferenceResult> _dedupeRefs(
    List<DbReferenceResult> results, {
    List<String> queryTokens = const [],
  }) {
    final seen = <String>{};
    final out = <DbReferenceResult>[];
    final bookKeys = [for (final r in results) _dedupeBookKey(r)];
    // Reference tokens of TOC results, only on the lines right above AltToc
    // results: [_restatesHeadingAbove] reads no other line.
    final headingLines = <String, Set<num>>{};
    for (var i = 0; i < results.length; i++) {
      final r = results[i];
      if (r.isAltToc) (headingLines[bookKeys[i]] ??= {}).add(r.segment - 1);
    }
    final headings = <String, Map<num, Set<String>>>{};
    for (var i = 0; headingLines.isNotEmpty && i < results.length; i++) {
      final r = results[i];
      if (r.isAltToc || r.isSourceLine || r.isPdf || r.sourceLineId == 0) {
        continue;
      }
      if (!(headingLines[bookKeys[i]]?.contains(r.segment) ?? false)) continue;
      headings
          .putIfAbsent(bookKeys[i], () => {})
          .putIfAbsent(r.segment, () => {})
          .addAll(_tokenize(_normalizeForMatch(r.reference)));
    }

    // המלאות תופסות את המפתחות תחילה, בלי להחליף תוצאה שכבר נשמרה.
    for (final partial in [false, true]) {
      for (var i = 0; i < results.length; i++) {
        final r = results[i];
        if (r.isPartialTocMatch != partial) continue;
        final bookKey = bookKeys[i];
        final segmentKey = '$bookKey|${r.segment}';
        final referenceKey = '$bookKey|ref:${r.reference}';
        // גם שורה או כתובת של כפילה נשארות מוכרות לרשומות הבאות.
        final newSegment = seen.add(segmentKey);
        final newReference = seen.add(referenceKey);
        if (newSegment &&
            newReference &&
            !_restatesHeadingAbove(r, headings[bookKey], queryTokens)) {
          out.add(r);
        }
      }
    }

    return out;
  }

  /// An AltToc leaf on the line right under a TOC heading ("[סימן כה] ..." vs
  /// "סימן כה") that covers no query token the heading lacks: same place.
  bool _restatesHeadingAbove(
    DbReferenceResult r,
    Map<num, Set<String>>? headings,
    List<String> queryTokens,
  ) {
    if (!r.isAltToc) return false;
    final heading = headings?[r.segment - 1];
    if (heading == null) return false;
    final own = _tokenize(_normalizeForMatch(r.reference));
    return queryTokens.every((t) => heading.contains(t) || !own.contains(t));
  }

  /// האם הספר כותב בגרשיים את כל [quotedWords] — בשמו או באחד מכינוייו.
  static bool _spellsQuotedWords(
    DbReferenceResult r,
    Set<String> quotedWords,
  ) {
    final own = quotedWordsOf(r.title, normalizeForFindRefMatch);
    final aliases = r.source.isOfficial && r.bookId > 0
        ? AcronymsCache.instance.quotedWordsForBook(r.bookId)
        : const <String>{};
    return quotedWords.every((w) => own.contains(w) || aliases.contains(w));
  }

  static String _dedupeBookKey(DbReferenceResult r) {
    // ל-PDF מהדיסק אין bookId ייחודי; ב-DB נתיב ריק של fallback אינו ספר אחר.
    final filePathKey = r.bookId == -1 ? r.filePath : '';
    return '${r.bookId}|${r.source.wireKey}|${r.title}|${r.isPdf}|$filePathKey';
  }

  /// שם שהותאם בקירוב אינו שווה לשאילתה מילולית; משווים מילה מול מילה, כדי
  /// ש"עירובים" יקדים את "עירובין" ל"משנה עירובין" כמו בכתיב הנכון.
  static ({bool exactMatch, bool startsWithMatch, List<bool> titleWordMatches})
  _fuzzyTitleMatch(
    FindRefRankQuery query,
    String normTitle,
    ({bool exactMatch, bool startsWithMatch, List<bool> titleWordMatches})
    literal,
  ) {
    final titleWords = bookNameMatchForm(
      normTitle,
    ).split(' ').where((w) => w.isNotEmpty).toList();
    final queryWords = query.matchTokens;
    var startsWith = queryWords.length <= titleWords.length;
    for (var i = 0; startsWith && i < queryWords.length; i++) {
      startsWith =
          queryWords[i] == titleWords[i] ||
          bookSearchWordPairMatches(queryWords[i], titleWords[i]);
    }
    return (
      exactMatch: startsWith && queryWords.length == titleWords.length,
      startsWithMatch: startsWith,
      titleWordMatches: literal.titleWordMatches,
    );
  }

  bool _matchesMarkedAmud(DbReferenceResult result, DafCitation cite) {
    if (cite.amud == null) return false;
    final reference = result.reference;
    final heading = reference.startsWith('${result.title} ')
        ? reference.substring(result.title.length + 1)
        : reference;
    final tokens = _tokenize(_normalizeForMatch(heading));
    final dafAt = tokens.indexOf('דף');
    return dafAt >= 0 && matchDafCitation(tokens.sublist(dafAt), cite) == true;
  }

  List<DbReferenceResult> _rankResults(
    List<DbReferenceResult> results,
    List<String> queryTokens, {
    bool namedParasha = false,
    Map<_BookKey, _BookMatchRank> bookMatchRanks = const {},
    bool preferBavli = false,
    DafCitation? amudCitation,
    Set<DbReferenceResult> directMatches = const {},
    Set<DbReferenceResult> dibburMatches = const {},
    bool preserveSubstringTail = false,
    String rawQuery = '',
    _PersonalRanking? personal,
  }) {
    if (results.length < 2) return results;
    final quotedWords = quotedWordsOf(rawQuery, _normalizeForMatch);
    final punctuationAgrees = <String, bool>{};

    final parashaAt = queryTokens.indexOf('פרשת');
    final parashaPhrase =
        namedParasha && parashaAt > 0 && parashaAt + 1 < queryTokens.length
        ? queryTokens.skip(parashaAt).join(' ')
        : null;
    final query = FindRefRankQuery(queryTokens);
    final rawRef = rawQuery.trimRight();
    // נרמול הופך נקודה ונקודתיים לסימון א/ב; במקור הן מציינות דף במפורש.
    final canPromoteMishnahLine =
        query.isDafCitation &&
        !rawRef.endsWith('.') &&
        !rawRef.endsWith(':') &&
        !queryTokens.contains('דף') &&
        !queryTokens.contains('עמוד');
    var hasPromotedMishnahLine = false;
    // ה-dedupe עשוי לשמור תוצאת ספר שהופיעה לפני AltToc גלובלי באותו מקטע.
    // גם במקרה הזה התוצאה ששרדה מייצגת התאמה ישירה, ולא שם ספר מקורב בלבד.
    final directSegments = {
      for (final r in directMatches)
        (r.bookId, r.source, r.title, r.isPdf, r.segment),
    };
    final directReferences = {
      for (final r in directMatches)
        (r.bookId, r.source, r.title, r.isPdf, r.reference),
    };
    final exactDirectMatches = {
      for (final r in directMatches)
        if (_normalizeForMatch(r.reference) ==
            qualifyAltTocReference(
              _normalizeForMatch(r.title),
              query.text,
            )) ...[
          (r.bookId, r.source, r.title, r.isPdf, r.segment),
          (r.bookId, r.source, r.title, r.isPdf, r.reference),
        ],
    };
    // שורת [DbReferenceResult.isUnitAlias] אינה משנה את דירוג השאר (#8486).
    final hasExactAlias = results.any(
      (r) =>
          !r.isUnitAlias &&
          (bookMatchRanks[_bookKey(r.source, r.bookId, r.filePath)]
                  ?.exactAlias ??
              false),
    );

    // מפתחות הכותרת פעם אחת לכל כותרת; השאילתה מנורמלת במלואה, וכותרת בנרמול
    // חלקי (עם גרשיים) לא תשתווה לה.
    final titleKeys =
        <
          String,
          ({
            String normTitle,
            ({
              bool exactMatch,
              bool startsWithMatch,
              List<bool> titleWordMatches,
            })
            match,
          })
        >{};
    final fuzzyTitleKeys =
        <
          String,
          ({bool exactMatch, bool startsWithMatch, List<bool> titleWordMatches})
        >{};
    final hostTitleWords = <String, Set<String>>{};
    final wholeTitleWords = <String, int>{};
    final decorated = List<FindRefRankKey<DbReferenceResult>>.generate(
      results.length,
      (i) {
        final r = results[i];
        final title = titleKeys.putIfAbsent(r.title, () {
          final normTitle = _normalizeForMatch(r.title);
          return (normTitle: normTitle, match: query.titleMatch(normTitle));
        });
        final bookMatch =
            bookMatchRanks[_bookKey(r.source, r.bookId, r.filePath)];
        final directMatch =
            directMatches.contains(r) ||
            directSegments.contains((
              r.bookId,
              r.source,
              r.title,
              r.isPdf,
              r.segment,
            )) ||
            directReferences.contains((
              r.bookId,
              r.source,
              r.title,
              r.isPdf,
              r.reference,
            ));
        final fuzzyBookMatch =
            !r.isSourceLine &&
            !directMatch &&
            bookMatch?.rank == ReferenceBooksCache.fuzzyMatchRank;
        final match = fuzzyBookMatch
            ? fuzzyTitleKeys.putIfAbsent(
                r.title,
                () => _fuzzyTitleMatch(query, title.normTitle, title.match),
              )
            : title.match;
        late final officialBookRank = _officialBookRank(r.bookId, r.title);
        final isMishnahSourceLine =
            canPromoteMishnahLine &&
            r.isSourceLine &&
            r.bookId > 0 &&
            r.source.isOfficial &&
            officialBookRank.foundationalTier == 2;
        hasPromotedMishnahLine |= isMishnahSourceLine;
        return FindRefRankKey(
          item: r,
          normTitle: title.normTitle,
          answersDibbur: dibburMatches.contains(r),
          fuzzyBookMatch: fuzzyBookMatch,
          exactMatch: match.exactMatch,
          directNameMatch:
              hasExactAlias &&
              ((bookMatch?.wholeName ?? false) ||
                  exactDirectMatches.contains((
                    r.bookId,
                    r.source,
                    r.title,
                    r.isPdf,
                    r.segment,
                  )) ||
                  exactDirectMatches.contains((
                    r.bookId,
                    r.source,
                    r.title,
                    r.isPdf,
                    r.reference,
                  ))),
          exactAliasMatch: bookMatch?.exactAlias ?? false,
          namesBook: !r.isPartialTocMatch && (bookMatch?.namesBook ?? false),
          literalParasha:
              parashaPhrase != null &&
              ' ${normalizeForFindRefMatch(r.reference)} '.contains(
                ' $parashaPhrase ',
              ),
          startsWithMatch: match.startsWithMatch,
          punctuationAgrees:
              quotedWords.isEmpty ||
              punctuationAgrees.putIfAbsent(
                '${r.bookId}|${r.source.wireKey}|${r.title}',
                () => _spellsQuotedWords(r, quotedWords),
              ),
          titleWordMatches: title.match.titleWordMatches,
          wholeTitleWords: wholeTitleWords.putIfAbsent(
            r.title,
            () => query.wholeTitleWords(title.normTitle),
          ),
          citationMatch: amudCitation == null
              ? isMishnahSourceLine ||
                    findRefCitationMatch(query.isDafCitation, r.reference)
              : r.source.isOfficial &&
                    r.bookId > 0 &&
                    (bookMatch?.wholeName ?? false) &&
                    officialBookRank.foundationalTier == 3 &&
                    _matchesMarkedAmud(r, amudCitation),
          // ספר שאינו רשמי: ה-bookId שלו במרחב של מסד אחר ועלול להתנגש במזהה
          // רשמי — שליפת נתיב לפיו הייתה מסווגת אותו לפי ספר זר.
          bookRank: r.bookId > 0 && r.source.isOfficial
              ? officialBookRank
              : _bookRankFor(null, r.title),
          deathYear: r.bookId > 0 && r.source.isOfficial
              ? cachedDeathYear?.call(r.bookId)
              : null,
          isOfficial: r.source.isOfficial,
          orderIndex: r.orderIndex,
          specificity: _specificityRank(r),
          reference: r.reference,
          segment: r.segment,
          bookId: r.bookId,
          categoryTokens: r.isCategoryMatch
              ? _leafCategoryTokens(r.bookId)
              : r.isAltToc && directMatch
              // כמו ב-selectGlobalAltTocMatches: מילים שהגיעו משם הספר המארח.
              ? altTocSuppliedTitleWords(
                  hostTitleWords.putIfAbsent(
                    r.title,
                    () => altTocHostTitleWords(
                      query.tokens,
                      _tokenize(title.normTitle),
                      variants: true,
                    ),
                  ),
                  r.title,
                  r.reference,
                )
              : const {},
        );
      },
    );

    // רק אם שורת משנה מדויקת קודמה, משמרים את הבבלי לפניה בציון דו-משמעי.
    final rankQuery = FindRefRankQuery(
      queryTokens,
      preferBavli:
          preferBavli ||
          (hasPromotedMishnahLine &&
              (queryTokens.length < 3 ||
                  queryTokens[queryTokens.length - 3] != 'פרק')),
      aliasFoundationalTiers: {
        for (final key in decorated)
          if (key.exactAliasMatch && key.bookRank.foundationalTier != null)
            key.bookRank.foundationalTier!,
      },
    );
    decorated.sort((a, b) => compareFindRefRank(a, b, rankQuery));

    // cap מודע-רלוונטיות: חותכים ב-[_baseResultCap], אך מרחיבים לכל מי שחולק
    // את מפתח-הרלוונטיות של התוצאה האחרונה שבחיתוך — כך שתוצאות שווֹת-רלוונטיות
    // מוצגות יחד. הרשימה נעצרת רק כשמגיעים לתוצאה *פחות* רלוונטית.
    // סוף הרשימה אחרי [cap] שורות. שורת [DbReferenceResult.isUnitAlias] אינה
    // נספרת: היא לא דוחקת החוצה שורה שהייתה מוצגת בלעדיה (#8486).
    int capEnd(int cap) {
      var counted = 0;
      for (var i = 0; i < decorated.length; i++) {
        if (!decorated[i].item.isUnitAlias && ++counted == cap) return i + 1;
      }
      return decorated.length;
    }

    var end = capEnd(_baseResultCap);
    if (end < decorated.length) {
      final boundary = decorated[end - 1];
      while (end < decorated.length &&
          compareFindRefRelevance(decorated[end], boundary, rankQuery) == 0) {
        end++;
      }
      final maxEnd = capEnd(_maxResultCap);
      if (end > maxEnd) {
        debugPrint(
          '[FindRef] relevance-tie cap truncated ${decorated.length} → $_maxResultCap',
        );
        end = maxEnd;
      }
    }

    // שורות החלופה ממלאות רק את המקום שנשאר מתחת לתקרה העליונה.
    var aliasRoom =
        _maxResultCap -
        decorated.take(end).where((d) => !d.item.isUnitAlias).length;
    final kept = [
      for (var i = 0; i < end; i++)
        if (!decorated[i].item.isUnitAlias || aliasRoom-- > 0) i,
    ];

    // issue #839: התאמות תת-מחרוזת מדורגות אחרי כל התאמות-התחילית, וחיתוך
    // שגבולו בתוכן מחק אותן כליל — מובטחת להן מכסה בזנב, בלי לשנות דירוג.
    if (preserveSubstringTail && end < decorated.length) {
      var quota =
          _substringTailQuota -
          decorated
              .take(end)
              .where((d) => d.isSubstringMatch(query.text))
              .length;
      for (var i = end; i < decorated.length && quota > 0; i++) {
        if (decorated[i].isSubstringMatch(query.text)) {
          // בתקרה מלאה המכסה דוחקת את התאמת-התחילית האחרונה, ולא נמחקת.
          if (kept.length >= _maxResultCap) {
            kept.removeAt(
              kept.lastIndexWhere(
                (k) => !decorated[k].isSubstringMatch(query.text),
              ),
            );
          }
          kept.add(i);
          quota--;
        }
      }
    }

    return _rankedItems(decorated, kept, end, rankQuery, personal);
  }

  /// [kept] — מה שנשאר מ-[decorated] אחרי החיתוך ב-[cutoff]. בלי העדפות זה
  /// הפלט כולו; איתן הסידור האישי רק מזיז שורות בתוכו ומוסיף מעטות.
  static List<DbReferenceResult> _rankedItems(
    List<FindRefRankKey<DbReferenceResult>> decorated,
    List<int> kept,
    int cutoff,
    FindRefRankQuery query,
    _PersonalRanking? personal,
  ) {
    if (personal == null) return [for (final i in kept) decorated[i].item];
    final books = <String?>[];
    final affinities = <double>[];
    final byBookTitle = <(String, String), double>{};
    for (final key in decorated) {
      final r = key.item;
      final book = personal.keyOf(r);
      books.add(book);
      affinities.add(
        book == null
            ? 0
            : byBookTitle.putIfAbsent(
                (book, r.title),
                () => personal.affinityOf(r, book),
              ),
      );
    }
    personal.addTitleProximity(decorated, kept, cutoff, query, affinities);
    final order = personalizeFindRefOrder(
      decorated,
      kept,
      query,
      cutoff: cutoff,
      books: books,
      affinities: affinities,
    );
    return [for (final i in order) decorated[i].item];
  }

  String _normalizeForMatch(String input) => normalizeForFindRefMatch(input);

  List<String> _tokenize(String text) => text
      .split(' ')
      .where((token) => token.isNotEmpty)
      .toList(growable: false);

  /// "סעיף קטן ב" → "סק ב", כדי שלא יתאים ל"סעיף" המילולי שבתוכן העניינים.
  static List<String> _collapseSmallSeif(List<String> tokens) {
    final at = tokens.indexOf('קטן');
    if (at < 1 || tokens[at - 1] != 'סעיף' || at + 1 >= tokens.length) {
      return tokens;
    }
    return [...tokens.take(at - 1), 'סק', ...tokens.skip(at + 1)];
  }

  /// מפתח ה-line_ref של [remaining] בלי מילות המבנה שלפני מספר ("כלל לה דין
  /// יא" → "לה יא"); null כשאינו שונה מ-[key] או שאינו ברמת שורה.
  static String? _plainRefKey(List<String> remaining, String? key) {
    final plain = [
      for (var i = 0; i < remaining.length; i++)
        if (!isStructureWord(remaining[i]) ||
            i + 1 >= remaining.length ||
            !isHebrewNumeral(remaining[i + 1]))
          remaining[i],
    ];
    if (plain.length < 2) return null;
    final plainKey = buildRefKey(plain.join(' '));
    return plainKey == key ? null : plainKey;
  }

  /// בודק אם [phraseTokens] מופיעים כסיקוונס רציף ב-[titleTokens], כאשר
  /// כל title-token במיקום שלו מתחיל ב-phrase-token המקביל (startsWith).
  ///
  /// מקבל מיקום התחלה כלשהו, לא רק 0 — כדי שכותרת כמו "פני יהושע על בבא קמא"
  /// תתפוס שאילתה "בבא קמא" (start=3). שמירה על רציפות מונעת התאמות חוצות-
  /// ענפים: שאילתה "בבא קמא" לא תתפוס "פסקי בבא בתרא סימן קמא" כי "בבא"
  /// ו"קמא" אינם רצופים שם. ההשוואה ב-[bookNameMatchToken], כמו זיהוי הספר.
  static bool _phraseAppearsAsTokens(
    List<String> titleTokens,
    List<String> phraseTokens,
  ) {
    if (phraseTokens.isEmpty) return true;
    if (phraseTokens.length > titleTokens.length) return false;
    final maxStart = titleTokens.length - phraseTokens.length;
    for (var start = 0; start <= maxStart; start++) {
      var ok = true;
      for (var i = 0; i < phraseTokens.length; i++) {
        final titleToken = bookNameMatchToken(titleTokens[start + i]);
        final phraseToken = bookNameMatchToken(phraseTokens[i]);
        if (!titleToken.startsWith(phraseToken) &&
            !isBookTitleSpellingVariant(phraseToken, titleToken)) {
          ok = false;
          break;
        }
      }
      if (ok) return true;
    }
    return false;
  }
}

typedef _ExactLine = ({int lineIndex, int lineId, String? heRef});

/// כתובות קבוצה אחת ב-[FindRefRepository.suppressDeeperVariants]: האם כל
/// ערכי הכתובת התאמות חלקיות (אב חלקי אינו מסתיר צאצא מלא), ואורך הקצרה.
class _VariantGroup {
  final references = <String, bool>{};
  int shortest = 1 << 30;
}

/// גרסת התוכן של user_books.db: חיבור ה-worker, data_version שלו וחתימת התוכן.
typedef _UserBooksVersion = ({
  String connection,
  int dataVersion,
  int signature,
});

/// ספר בכל מסד: מקור, מזהה, ונתיב הקובץ רק ל-PDF שמחוץ למסד (מזהה שלילי).
typedef _BookKey = (String source, int bookId, String filePath);

typedef _BookMatchRank = ({
  int rank,
  bool exactAlias,
  bool wholeName,
  bool namesBook,
});

_BookKey _bookKey(BookSource source, int bookId, String filePath) =>
    (source.wireKey, bookId, bookId > 0 ? '' : filePath);

typedef _SecondaryTocRequest = ({
  int bookId,
  String bookTitle,
  List<String> queryTokens,
  List<String>? fallbackTokens,
});

typedef _Dibbur = ({int lineIndex, int lineId, String display});

/// מה נקבע לספר בשלב התכנון של חיפוש תוכן העניינים.
class _TocPlan {
  const _TocPlan._(
    this.requestIndex, {
    this.isOverCap = false,
    this.isPdfOutline = false,
    this.isPromoted = false,
    this.isSameSection = false,
  });

  const _TocPlan.request(
    int index, {
    bool isPromoted = false,
    bool isSameSection = false,
  }) : this._(index, isPromoted: isPromoted, isSameSection: isSameSection);

  static const none = _TocPlan._(null);
  static const overCap = _TocPlan._(null, isOverCap: true);
  static const pdfOutline = _TocPlan._(null, isPdfOutline: true);

  /// מקומו של הספר בבקשת התוכן המאוגדת.
  final int? requestIndex;
  final bool isOverCap;
  final bool isPdfOutline;

  /// משבצת שהתפנתה לחיבור נוסף; מוצגות ממנה התאמות תוכן עניינים מלאות.
  final bool isPromoted;

  /// הטוקן שאחרי שם הספר הוא ספר אחר מאותו מדור בספרייה ("חולין" ב"חידושי
  /// רע"א על תלמוד בבלי"): מוצגות ממנו רק התאמות מלאות, והן אינן מבטלות את
  /// החיפוש הגלובלי שהיה רץ בלעדיהן.
  final bool isSameSection;
}

/// הספרים שהשאילתה מזכירה ([FindRefRepository._detectBooks]).
typedef _BookDetection = ({
  List<ReferenceBookHit> hits,
  int phraseTokenCount,
  Map<ReferenceBookHit, int> secondaryPhraseTokenCount,
});

/// חיפוש שמות ספרים לשאילתה אחת, בכפוף להסתרה: בקטלוג הרשמי, או ב-[index]
/// של מסד משני ([source]).
class _BookSearch {
  _BookSearch({
    required this.queryTokens,
    required this.visibility,
    this.injected,
    this.index,
    this.source = BookSource.official,
    this.extraHits,
  }) : maxPhraseTokens = _phraseTokenCap(queryTokens),
       // גבוה בכוונה: ה-hits מסוננים אחרי החיפוש לפי שאר הטוקנים, וחיתוך מוקדם
       // זרק ספרים רלוונטיים. מילה אחת: 200, אחרת "מא" לא מחזיר את יומא (#839).
       bookSearchLimit = queryTokens.length >= 2 ? 1000 : 200;

  final List<ReferenceBookHit> Function(String query, {int limit})? injected;
  final List<String> queryTokens;
  final FindRefVisibility visibility;
  final BookTitleIndex? index;
  final BookSource source;

  /// התאמות שמעבר למנוע, לצירוף [query] — בהינתן מה שהמנוע מצא בו.
  final List<ReferenceBookHit> Function(
    String query,
    List<ReferenceBookHit> hits,
  )?
  extraHits;

  /// הצירוף הארוך ביותר שנבדק כשם ספר: עד 4 מילים בשם ועד 6 כולל מילות קישור.
  final int maxPhraseTokens;

  /// "על" ו"מסכת" שבין מילים מושמטות בהתאמת הכינוי ([bookNameAcronymForm],
  /// [bookNameTractateAcronymForm]), ולכן אינן נספרות במכסה: "תלמוד בבלי מסכת
  /// בבא קמא" הוא הכינוי "תלמוד בבלי בבא קמא" (#7561).
  static int _phraseTokenCap(List<String> tokens) {
    final limit = min(tokens.length, 6);
    var words = 0;
    for (var i = 0; i < limit; i++) {
      final connector =
          i > 0 && (tokens[i] == 'על' || isTractateWord(tokens[i]));
      if (!connector && ++words > 4) return i;
    }
    return limit;
  }

  final int bookSearchLimit;

  ReferenceBookSearchBatch? _batch;

  late final bool Function(int, String, String)? _allows =
      visibility.isUnrestricted
      ? null
      : (int id, String path, String type) =>
            visibility.allowsCandidate(source, id, path, fileType: type);

  // שם הספר בכל אורך, והשאלה אם הטוקן שאחריו הוא כותרת של ספר, נענים
  // מסריקה אחת של הקטלוג במקום סריקה לכל קריאה.
  ReferenceBookSearchBatch _searchBatch() {
    final cached = _batch;
    if (cached != null) return cached;
    final queries = [
      for (var n = maxPhraseTokens; n >= 1; n--) queryTokens.take(n).join(' '),
    ];
    final exactTitles = {
      for (var i = 1; i <= maxPhraseTokens && i < queryTokens.length; i++)
        queryTokens[i],
    };
    final index = this.index;
    return _batch = index == null
        ? ReferenceBooksCache.instance.searchBatch(
            queries,
            limit: bookSearchLimit,
            allowsBook: _allows,
            exactTitles: exactTitles,
          )
        : index.searchBatch(
            queries,
            limit: bookSearchLimit,
            allowsBook: _allows,
            exactTitles: exactTitles,
          );
  }

  List<ReferenceBookHit> search(String query, {int limit = 50}) {
    final injected = this.injected;
    if (injected != null) {
      final hits = injected(query, limit: limit);
      if (visibility.isUnrestricted) return hits;
      return hits
          .where(
            (hit) => visibility.allowsCandidate(
              BookSource.official,
              hit.bookId,
              hit.filePath,
              fileType: hit.fileType,
            ),
          )
          .toList();
    }
    final hits =
        _searchBatch().hitsFor(query, limit: limit) ??
        (index?.search(query, limit: limit, allowsBook: _allows) ??
            ReferenceBooksCache.instance.search(
              query,
              limit: limit,
              allowsBook: _allows,
            ));
    final extraHits = this.extraHits;
    return extraHits == null ? hits : [...hits, ...extraHits(query, hits)];
  }

  /// מזהי הספרים ש-[token] הוא כותרתם המדויקת.
  Iterable<int> exactTitleBookIds(String token) =>
      (injected == null ? _searchBatch().exactTitleBookIds(token) : null) ??
      [
        for (final hit in search(token))
          if (hit.matchRank == 0) hit.bookId,
      ];
}

/// מה שנקבע לשאילתה אחת לפני איסוף התוצאות, משותף לשלבי [FindRefRepository].
class _FindRefSearch {
  _FindRefSearch({
    required this.rawQuery,
    required this.queryTokens,
    required this.dibburPrefix,
    required this.visibility,
    required this.books,
    required this.detection,
    required this.bookMatchRanks,
    required this.includePersonalBooks,
    this.userBooks,
    this.personal,
  });

  /// השאילתה אחרי הרחבת ע"א/ע"ב, לפני הנרמול.
  final String rawQuery;
  final List<String> queryTokens;

  /// טקסט הדיבור שאחרי הסמן ד"ה; `null` כשאין סמן.
  final String? dibburPrefix;
  final FindRefVisibility visibility;
  final _BookSearch books;
  final _BookDetection detection;
  final Map<_BookKey, _BookMatchRank> bookMatchRanks;
  final bool includePersonalBooks;

  /// טעינת הספרים האישיים, שהתחילה עם השאילתה.
  final Future<_SecondaryIndex>? userBooks;

  /// הדירוג האישי של השאילתה; `null` לכל קורא שאינו חלונית האיתור.
  final _PersonalRanking? personal;

  bool get isDibburQuery => dibburPrefix != null;

  FindRefVisibility? get visibilityFilter =>
      visibility.isUnrestricted ? null : visibility;
}

/// ההעדפות האישיות של שאילתה אחת, עם ספרי הבסיס שלפיהם מחושבת הזיקה.
class _PersonalRanking {
  _PersonalRanking(this.preferences, this.baseBooks);

  final FindRefPreferences preferences;
  final Map<int, List<FindRefPreferenceBook>> baseBooks;

  String? keyOf(DbReferenceResult r) => FindRefPreferences.bookKey(
    source: r.source,
    bookId: r.bookId,
    isPdf: r.isPdf,
    filePath: r.filePath,
  );

  double affinityOf(DbReferenceResult r, String key) => preferences.affinity(
    key: key,
    title: r.title,
    // מזהה של ספר לא-רשמי שייך למסד אחר, ואין לו שורות ב-book_base_text.
    baseBooks: r.source.isOfficial && r.bookId > 0
        ? baseBooks[r.bookId] ?? const []
        : const [],
  );

  /// משלים ב-[affinities] זיקה לפי שם לשורות בלי זיקה ישירה או של בסיס — רק
  /// לשורות שבחיתוך ולמעטות שאחריו שעשויות להתווסף, לא לכל הרשימה.
  void addTitleProximity(
    List<FindRefRankKey<DbReferenceResult>> decorated,
    List<int> kept,
    int cutoff,
    FindRefRankQuery query,
    List<double> affinities,
  ) {
    final proximity = FindRefTitleProximity.of(preferences);
    if (proximity.isEmpty) return;
    void fill(int i) {
      if (affinities[i] > 0) return;
      final key = decorated[i];
      if (keyOf(key.item) == null) return;
      affinities[i] = proximity.affinity(key.normTitle);
    }

    kept.forEach(fill);
    if (cutoff <= 0 || cutoff >= decorated.length) return;
    final boundary = decorated[cutoff - 1];
    final scanEnd = min(decorated.length, cutoff + _proximityScanLimit);
    for (var i = cutoff; i < scanEnd; i++) {
      // המיון לפי מחלקה קודם: מכאן והלאה אף שורה אינה יכולה להתווסף.
      if (compareFindRefMatchClass(decorated[i], boundary, query) > 0) break;
      fill(i);
    }
  }

  /// כמה שורות שמעבר לחיתוך נבדקות לכל היותר לזיקה לפי שם.
  static const int _proximityScanLimit = 64;
}
