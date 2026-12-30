import 'dart:convert';

import 'package:otzaria/bookmarks/models/semantic_search_history.dart';

import 'package:otzaria/bookmarks/utils/search_history_key.dart';
import 'package:otzaria/bookmarks/utils/reading_history_key.dart';
import 'package:otzaria/history/utils/history_cap.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/settings/services/backup/backup_report_format.dart';
import 'package:otzaria/settings/services/backup/shamor_zachor_backup_merge.dart';
import 'package:path/path.dart' as p;

/// מיזוג מניפסטים של גיבוי לארכיון מתגלגל — איחוד לפי זהות פריט.
///
/// עיקרון: פריט שקיים בגיבוי החדש מנצח; פריט שקיים רק בישן נשמר עם
/// `lastSeenAt` (מועד הגיבוי האחרון שהכיל אותו), כך שמחיקות מכוונות של
/// המשתמש אינן "קמות לתחייה" בגיבויים רגילים אך נשמרות בארכיון.
class BackupMerge {
  /// פריט ארכיון שלא נראה מעל תקופה זו נמחק סופית בעת המיזוג הבא.
  static const Duration archiveItemMaxAge = Duration(days: 365 * 3);

  /// ממיר timestamp של מניפסט (ISO עם `-` במקום `:`) ל-DateTime.
  static DateTime? parseManifestTimestamp(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final fixed = raw.replaceFirstMapped(
      RegExp(r'T(\d{2})-(\d{2})-(\d{2})'),
      (m) => 'T${m[1]}:${m[2]}:${m[3]}',
    );
    return DateTime.tryParse(fixed);
  }

  /// ממזג את [newer] לתוך [older] (הארכיון הקיים) ומחזיר מניפסט ארכיון חדש.
  ///
  /// [olderTimestamp]/[newerTimestamp] — מועדי הגיבויים, לסימון `lastSeenAt`.
  /// [now] מוזרק כדי לאפשר בדיקות דטרמיניסטיות של גיזום לפי גיל.
  static Map<String, dynamic> merge(
    Map<String, dynamic> older,
    Map<String, dynamic> newer, {
    required DateTime olderTimestamp,
    required DateTime newerTimestamp,
    required DateTime now,
  }) {
    final cutoff = now.subtract(archiveItemMaxAge);
    final olderSeen = olderTimestamp.toIso8601String();
    final newerSeen = newerTimestamp.toIso8601String();

    final result = <String, dynamic>{
      'version': '2.0',
      'origin': 'archive',
      'timestamp': newer['timestamp'] ?? older['timestamp'],
      'includes': _mergeIncludes(older, newer),
    };

    // הגדרות: החדש מנצח תמיד — ערכים ישנים (כמו נתיב ספרייה שהוחלף) מזיקים.
    final settings = newer['settings'] ?? older['settings'];
    if (settings != null) result['settings'] = settings;

    // החתימה שייכת למניפסט שממנו נבחר סעיף ההגדרות בפועל.
    final settingsSource = newer['settings'] != null
        ? newer['settingsSource']
        : older['settingsSource'];
    if (settingsSource != null) result['settingsSource'] = settingsSource;

    // התאמות פר-ספר: איחוד לפי שם הקובץ, החדש מנצח. אין גיזום לפי גיל —
    // הערכים הם מחרוזות JSON של הקובץ עצמו, ואין לזהם אותן ב-lastSeenAt.
    final perBook = _mergeStringMaps(
      _asStringMap(older['perBookSettings']),
      _asStringMap(newer['perBookSettings']),
    );
    if (perBook != null) result['perBookSettings'] = perBook;

    // דיווחים שמורים: החדש מנצח בשלמותו. השחזור עצמו ממזג מול התור המקומי
    // ומדלג על מה שנשלח מאז, ולכן אין צורך לשמר כאן דיווחים ישנים.
    final reportQueues = newer['reportQueues'] ?? older['reportQueues'];
    if (reportQueues != null) result['reportQueues'] = reportQueues;

    // user_books.db הוא עותק שלם אחד — החדש מנצח.
    final userBooks = newer['userBooks'] ?? older['userBooks'];
    if (userBooks != null) result['userBooks'] = userBooks;

    final bookmarks = _mergeItemLists(
      older['bookmarks'],
      newer['bookmarks'],
      keyOf: _bookmarkKey,
      olderSeen: olderSeen,
      newerSeen: newerSeen,
      cutoff: cutoff,
    );
    if (bookmarks != null) result['bookmarks'] = bookmarks;

    final bookmarkGroups = _mergeItemLists(
      older['bookmarkGroups'],
      newer['bookmarkGroups'],
      keyOf: (m) => (m['id'] ?? '').toString(),
      olderSeen: olderSeen,
      newerSeen: newerSeen,
      cutoff: cutoff,
    );
    if (bookmarkGroups != null) result['bookmarkGroups'] = bookmarkGroups;

    final history = _mergeItemLists(
      older['history'],
      newer['history'],
      keyOf: _historyKey,
      olderSeen: olderSeen,
      newerSeen: newerSeen,
      cutoff: cutoff,
      maxItems: _maxHistoryEntries,
    );
    if (history != null) result['history'] = history;

    final notes = _mergeNotes(
      older['notes'],
      newer['notes'],
      olderSeen: olderSeen,
      newerSeen: newerSeen,
      cutoff: cutoff,
    );
    if (notes != null) result['notes'] = notes;

    final marker = _mergeMarker(
      older['marker'],
      newer['marker'],
      olderSeen: olderSeen,
      newerSeen: newerSeen,
      cutoff: cutoff,
    );
    if (marker != null) result['marker'] = marker;

    final workspaces = _mergeItemLists(
      older['workspaces'],
      newer['workspaces'],
      keyOf: (m) => (m['id'] ?? m['name'] ?? '').toString(),
      olderSeen: olderSeen,
      newerSeen: newerSeen,
      cutoff: cutoff,
    );
    if (workspaces != null) {
      result['workspaces'] = workspaces;
      result['currentWorkspace'] =
          newer['currentWorkspace'] ?? older['currentWorkspace'];
    }

    // הטאבים הפתוחים: החדש מנצח בשלמותו. מיזוג רשימות טאבים משני מועדים
    // היה מחזיר לחיים כל ספר שנסגר מאז, ומשאיר את הטאב הפעיל תלוש.
    final openTabs = newer['openTabs'] ?? older['openTabs'];
    if (openTabs != null) result['openTabs'] = openTabs;

    final shamorZachor = _mergeShamorZachor(
      _asStringMap(older['shamorZachor']),
      _asStringMap(newer['shamorZachor']),
    );
    if (shamorZachor != null) result['shamorZachor'] = shamorZachor;

    final plugins = _mergeItemLists(
      older['plugins'],
      newer['plugins'],
      keyOf: (m) {
        final installation = m['installation'];
        return installation is Map
            ? (installation['plugin_id'] ?? '').toString()
            : '';
      },
      olderSeen: olderSeen,
      newerSeen: newerSeen,
      cutoff: cutoff,
    );
    if (plugins != null) result['plugins'] = plugins;

    // קבוצות הן snapshot: איחוד חברות ישנה היה מחזיר תוספים שהוצאו מקבוצה.
    final groupSource = newer.containsKey('pluginGroups') ? newer : older;
    if (groupSource.containsKey('pluginGroups')) {
      result['pluginGroups'] = groupSource['pluginGroups'];
      result['pluginGroupScope'] = groupSource['pluginGroupScope'];
    }
    final toolGroupSource = newer.containsKey('toolGroups') ? newer : older;
    if (toolGroupSource.containsKey('toolGroups')) {
      result['toolGroups'] = toolGroupSource['toolGroups'];
    }

    setReportAwareBackupVersion(result);
    return result;
  }

  /// לכל שולחן בנפרד, והחיפושים הגלובליים כקבוצה אחת.
  static const int _maxHistoryEntries = 500;

  /// סימוני המרקר מתאחדים לפי מזהה, כמו ההערות; שאר הסעיף (הפלטה, הגרסה)
  /// מהגיבוי החדש. מזהי התוסף הישן שיובאו מתאחדים, כי הם רק מתווספים.
  static Map<String, dynamic>? _mergeMarker(
    Object? older,
    Object? newer, {
    required String olderSeen,
    required String newerSeen,
    required DateTime cutoff,
  }) {
    final olderMap = older is Map ? older.cast<String, dynamic>() : null;
    final newerMap = newer is Map ? newer.cast<String, dynamic>() : null;
    final base = newerMap ?? olderMap;
    if (base == null) return null;
    final result = {...base};
    final highlights = _mergeItemLists(
      olderMap?['highlights'],
      newerMap?['highlights'],
      keyOf: (m) => (m['id'] ?? '').toString(),
      olderSeen: olderSeen,
      newerSeen: newerSeen,
      cutoff: cutoff,
    );
    if (highlights != null) result['highlights'] = highlights;
    final legacy = <String, Map<String, dynamic>>{
      for (final source in [olderMap, newerMap])
        for (final entry in _asItemList(source?['importedLegacy']) ?? const [])
          (entry['id'] ?? '').toString(): entry,
    };
    if (legacy.isNotEmpty) result['importedLegacy'] = legacy.values.toList();
    return result;
  }

  static Map<String, dynamic> _mergeIncludes(
    Map<String, dynamic> older,
    Map<String, dynamic> newer,
  ) {
    final merged = <String, dynamic>{};
    for (final src in [older['includes'], newer['includes']]) {
      if (src is! Map) continue;
      for (final entry in src.entries) {
        merged[entry.key.toString()] =
            (merged[entry.key.toString()] == true) || (entry.value == true);
      }
    }
    return merged;
  }

  /// איחוד רשימות פריטים לפי מפתח זהות: פריטי החדש קודמים ומנצחים,
  /// פריטים ישנים-בלבד מצורפים אחריהם, ופריטים שחצו את גיל הארכיון נגזמים.
  static List<Map<String, dynamic>>? _mergeItemLists(
    Object? olderRaw,
    Object? newerRaw, {
    required String Function(Map<String, dynamic>) keyOf,
    required String olderSeen,
    required String newerSeen,
    required DateTime cutoff,
    int? maxItems,
  }) {
    final olderList = _asItemList(olderRaw);
    final newerList = _asItemList(newerRaw);
    if (olderList == null && newerList == null) return null;

    final merged = <String, Map<String, dynamic>>{};

    for (final item in newerList ?? const <Map<String, dynamic>>[]) {
      merged[keyOf(item)] = {...item, 'lastSeenAt': newerSeen};
    }
    for (final item in olderList ?? const <Map<String, dynamic>>[]) {
      final key = keyOf(item);
      if (merged.containsKey(key)) continue;
      merged[key] = {...item, 'lastSeenAt': item['lastSeenAt'] ?? olderSeen};
    }

    final pruned = merged.values.where((item) {
      final seen = DateTime.tryParse(item['lastSeenAt']?.toString() ?? '');
      return seen == null || seen.isAfter(cutoff);
    }).toList();

    if (maxItems == null) return pruned;
    return capPerGroup(
      pruned,
      maxItems,
      (item) => historyCapGroup(
        isSearch: item['isSearch'] == true,
        workspaceId: item['workspaceId'] is String
            ? item['workspaceId'] as String
            : null,
        workspaceName: item['workspaceName'] is String
            ? item['workspaceName'] as String
            : null,
      ),
    );
  }

  static List<Map<String, dynamic>>? _asItemList(Object? raw) {
    if (raw is! List) return null;
    return raw.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
  }

  /// איחוד שתי מפות שם→ערך, כשערכי [newer] דורסים.
  static Map<String, dynamic>? _mergeStringMaps(
    Map<String, dynamic>? older,
    Map<String, dynamic>? newer,
  ) {
    if (older == null && newer == null) return null;
    return {...?older, ...?newer};
  }

  static Map<String, dynamic>? _asStringMap(Object? raw) {
    if (raw is! Map) return null;
    return raw.cast<String, dynamic>();
  }

  /// סדר העדיפויות תואם ל-`bookIdentity` בלי לפענח כל רשומה לאובייקט.
  static String _bookIdentityOf(Map<String, dynamic> m) {
    final book = m['book'];
    if (book is! Map) return '';

    final type = book['type'];
    final id = type == 'ExternalLibraryBook'
        ? (book['id'] ?? book['otzarId'])
        : book['id'];
    final bookSource = BookSource.fromJson(book);
    final source = bookSource.identitySuffix;
    if (type == 'PdfBook' && (bookSource.isOfficial || id == null)) {
      final externalId = book['externalLibraryId'];
      if (externalId is String && externalId.isNotEmpty) {
        return 'external:$externalId|pdf$source';
      }
      final path = book['path'];
      if (path is String && path.isNotEmpty) {
        return 'file:${p.normalize(path)}|pdf$source';
      }
    }
    late final String base;
    if (id != null) {
      final pdf = type == 'PdfBook' ? '|pdf' : '';
      base = 'id:$id$pdf$source';
    } else {
      final externalId = book['externalLibraryId'];
      final path = book['path'];
      final filePath = book['filePath'];
      final categoryId = book['categoryId'];
      final title = book['title'] ?? '';
      final fileType = book['fileType'] ?? '';

      if (externalId is String && externalId.isNotEmpty) {
        base = 'external:$externalId$source';
      } else if (path is String && path.isNotEmpty) {
        base = 'file:$path$source';
      } else if (filePath is String && filePath.isNotEmpty) {
        base = 'filePath:$filePath$source';
      } else if (categoryId != null) {
        base = 'category:$categoryId|title:$title|type:$fileType$source';
      } else {
        base = 'title:$title$source';
      }
    }

    final version = type == 'TextBook' ? book['versionTitle'] : null;
    return version == null ? base : '$base|version:$version';
  }

  static String _targetKindOf(Map<String, dynamic> m) =>
      m['targetKind'] == 'commentators' ? 'commentators' : 'book';

  static String _bookmarkKey(Map<String, dynamic> m) {
    if (m['isSearch'] == true) {
      return _semanticSearchKey(m) ?? 'search:${m['ref']}';
    }
    final workspaceId = m['workspaceId'];
    final position = m['followsLastPosition'] == true ? 'last' : m['index'];
    final base = '${_bookIdentityOf(m)}|$position|${_targetKindOf(m)}';
    return workspaceId is String && workspaceId.isNotEmpty
        ? '$base@ws:$workspaceId'
        : base;
  }

  /// זהות זהה להיסטוריה החיה, כדי שמיזוג לא ידרוס מקום משולחן אחר.
  static String _historyKey(Map<String, dynamic> m) {
    if (m['isSearch'] == true) {
      return _semanticSearchKey(m) ??
          searchHistoryKey(
            query: (m['ref'] ?? '').toString(),
            scopeFacets: (m['searchScopeFacets'] as List?)?.cast<String>(),
            filterFacets: (m['searchFilterFacets'] as List?)?.cast<String>(),
          );
    }
    String? text(String key) => m[key] is String ? m[key] as String : null;
    return readingHistoryKey(
      bookKey: _bookIdentityOf(m),
      targetKind: _targetKindOf(m),
      historySlot: text('historySlot'),
      workspaceId: text('workspaceId'),
      workspaceName: text('workspaceName'),
    );
  }

  static String? _semanticSearchKey(Map<String, dynamic> item) {
    final search = item['semanticSearch'];
    return search is Map
        ? SemanticSearchHistory.fromJson(Map<String, dynamic>.from(search))
              .historyKey
        : null;
  }

  /// מיזוג הערות: איחוד לפי `note.id`, ה-`updatedAt` המאוחר מנצח.
  static List<Map<String, dynamic>>? _mergeNotes(
    Object? olderRaw,
    Object? newerRaw, {
    required String olderSeen,
    required String newerSeen,
    required DateTime cutoff,
  }) {
    final olderList = _asItemList(olderRaw);
    final newerList = _asItemList(newerRaw);
    if (olderList == null && newerList == null) return null;

    // noteId → (הערה, lastSeenAt)
    final byId = <String, Map<String, dynamic>>{};

    void absorb(List<Map<String, dynamic>>? bookEntries, String seenAt) {
      for (final bookEntry in bookEntries ?? const <Map<String, dynamic>>[]) {
        final notes = _asItemList(bookEntry['notes']);
        for (final note in notes ?? const <Map<String, dynamic>>[]) {
          final id = note['id']?.toString();
          if (id == null) continue;
          final existing = byId[id];
          if (existing != null &&
              !_isNewerNote(candidate: note, existing: existing)) {
            continue;
          }
          byId[id] = {...note, 'lastSeenAt': note['lastSeenAt'] ?? seenAt};
        }
      }
    }

    // הישן נקלט קודם כדי שהחדש ידרוס אותו בשוויון updatedAt.
    absorb(olderList, olderSeen);
    absorb(newerList, newerSeen);

    final byBook = <String, List<Map<String, dynamic>>>{};
    for (final note in byId.values) {
      final seen = DateTime.tryParse(note['lastSeenAt']?.toString() ?? '');
      if (seen != null && !seen.isAfter(cutoff)) continue;
      final bookId = note['bookId']?.toString() ?? '';
      byBook.putIfAbsent(bookId, () => []).add(note);
    }

    return byBook.entries
        .map((e) => <String, dynamic>{'bookId': e.key, 'notes': e.value})
        .toList();
  }

  static bool _isNewerNote({
    required Map<String, dynamic> candidate,
    required Map<String, dynamic> existing,
  }) {
    final candidateUpdated = DateTime.tryParse(
      candidate['updatedAt']?.toString() ?? '',
    );
    final existingUpdated = DateTime.tryParse(
      existing['updatedAt']?.toString() ?? '',
    );
    if (candidateUpdated == null) return false;
    if (existingUpdated == null) return true;
    return !candidateUpdated.isBefore(existingUpdated);
  }

  /// שמור-וזכור: מיזוג פר-ספר בתוך `sz:progress_by_id` (החדש מנצח לכל ספר,
  /// ספר ישן-בלבד נשמר). מיזוג פר-דף אסור — היה מחזיר סימונים שבוטלו בכוונה.
  static Map<String, dynamic>? _mergeShamorZachor(
    Map<String, dynamic>? olderSnapshot,
    Map<String, dynamic>? newerSnapshot,
  ) {
    if (olderSnapshot == null && newerSnapshot == null) return null;
    final older = ShamorZachorBackupMerge.withoutPdfData(olderSnapshot ?? {});
    final newer = ShamorZachorBackupMerge.withoutPdfData(newerSnapshot ?? {});
    final merged = <String, dynamic>{...older, ...newer};

    const progressKey = 'sz:progress_by_id';
    final olderProgress = _decodeJsonMap(older[progressKey]);
    final newerProgress = _decodeJsonMap(newer[progressKey]);
    if (olderProgress != null || newerProgress != null) {
      merged[progressKey] = json.encode({...?olderProgress, ...?newerProgress});
    }
    final pdf = ShamorZachorBackupMerge.mergePdfData(
      newerSnapshot ?? {},
      olderSnapshot ?? {},
    );
    ShamorZachorBackupMerge.addPdfData(merged, pdf.data, merged);
    return merged;
  }

  static Map<String, dynamic>? _decodeJsonMap(Object? raw) {
    if (raw is! String || raw.isEmpty) return null;
    try {
      final decoded = json.decode(raw);
      return decoded is Map ? decoded.cast<String, dynamic>() : null;
    } catch (_) {
      return null;
    }
  }
}
