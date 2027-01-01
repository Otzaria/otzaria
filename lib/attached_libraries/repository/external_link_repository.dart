import 'dart:async';
import 'dart:io';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/attached_libraries/repository/external_link_core.dart';
import 'package:otzaria/data/data_providers/cache_database_holder.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;
import 'package:otzaria/migration/database/db_capabilities.dart';
import 'package:otzaria/migration/database/untrusted_database.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';

part 'external_link_sync.dart';

/// התקדמות בניית האינדקס של מסד אחד: [done] שורות נסרקו מתוך [total] שורות
/// `external_link` במסד המקור.
class ExternalLinkBuildProgress {
  const ExternalLinkBuildProgress({required this.done, required this.total});

  final int done;
  final int total;

  double get fraction => total <= 0 ? 0 : (done / total).clamp(0.0, 1.0);
}

/// קישורים חוצי-מסדים מטבלת `external_link` של מסד מצורף.
///
/// כיוון ישיר (קורא ספר מהמסד המצורף) נפתר בזמן הקריאה. כיוון הפוך (מפרש
/// במסד מצורף מוצג על ספר רשמי) נשען על אינדקס-צד ב-cache.db, שנבנה מחדש רק
/// כשהמסד המצורף או אחד ממסדי היעד השתנה.
class ExternalLinkRepository {
  ExternalLinkRepository({
    AttachedLibraryRegistry? registry,
    Future<String> Function()? cacheDbPath,
    ReadOnlyDbTarget? Function()? officialTarget,
  }) : _registryOverride = registry,
       _cacheDbPath = cacheDbPath ?? CacheDatabaseHolder.resolveDbPath,
       _officialTargetOverride = officialTarget;

  static ExternalLinkRepository instance = ExternalLinkRepository();

  final AttachedLibraryRegistry? _registryOverride;
  final Future<String> Function() _cacheDbPath;
  final ReadOnlyDbTarget? Function()? _officialTargetOverride;

  Future<String?>? _officialVersion;
  Future<void> _tail = Future.value();
  bool _syncOnNextUse = false;

  AttachedLibraryRegistry get _registry =>
      _registryOverride ?? AttachedLibraryRegistry.instance;

  List<AttachedLibrary> get _withExternalLinks => [
    for (final library in _registry.libraries)
      if (library.isOk &&
          library.fingerprint != null &&
          library.capabilities.contains(
            AttachedLibraryCapability.externalLinks,
          ))
        library,
  ];

  /// מנקה את מצב הזיכרון אחרי בנייה מחדש של הריצה (למשל עדכון ספרייה). האינדקס
  /// נבנה שוב בשימוש הבא, כי גרסת המסד הרשמי עשויה להשתנות.
  void resetRuntime() {
    _officialVersion = null;
    _syncOnNextUse = true;
  }

  static String fingerprintKey(AttachedLibraryFingerprint fingerprint) =>
      '${fingerprint.size}:${fingerprint.modifiedMs}:'
      '${fingerprint.dbVersion ?? ''}';

  ReadOnlyDbTarget? _officialDb() {
    final override = _officialTargetOverride;
    if (override != null) return override();
    final sqlite = SqliteDataProvider.instance;
    if (!sqlite.isInitialized || sqlite.repository == null) return null;
    return trustedDbTarget(sqlite.dbPath);
  }

  Future<String?> _currentOfficialVersion() {
    final existing = _officialVersion;
    if (existing != null) return existing;
    final future = _readCurrentOfficialVersion();
    _officialVersion = future;
    // אין מסד — לא שומרים null לתמיד; ננסה שוב בפעם הבאה.
    future.then<void>(
      (version) {
        if (version == null && identical(_officialVersion, future)) {
          _officialVersion = null;
        }
      },
      onError: (Object _) {
        if (identical(_officialVersion, future)) _officialVersion = null;
      },
    );
    return future;
  }

  Future<String?> _readCurrentOfficialVersion() async {
    final target = _officialDb();
    if (target == null) return null;
    try {
      return await _inIsolate(_readOfficialVersion, target);
    } catch (e) {
      if (isTransientExternalLinkLock(e)) rethrow;
      debugPrint('[ExternalLinks] official version: $e');
      return null;
    }
  }

  Future<List<ExternalTargetDb>> _targets() async {
    final officialVersion = await _currentOfficialVersion();
    final officialDb = officialVersion == null ? null : _officialDb();
    return [
      if (officialDb != null)
        (
          wireKey: BookSource.official.wireKey,
          slug: null,
          target: officialDb,
          version: officialVersion!,
        ),
      for (final library in _registry.libraries)
        if (library.isOk && library.fingerprint != null)
          (
            wireKey: BookSource.attached(library.slug).wireKey,
            slug: library.slug,
            target: (
              path: library.path,
              untrusted: true,
              immutable: library.immutable,
            ),
            version: fingerprintKey(library.fingerprint!),
          ),
    ];
  }

  /// הגרסה הנוכחית של המסד [source] — שורות אינדקס שנפתרו מול גרסה אחרת לא
  /// מוגשות.
  Future<String?> _versionOf(BookSource source) async => switch (source) {
    OfficialBookSource() => await _currentOfficialVersion(),
    AttachedBookSource(:final slug) => switch (_registry
        .libraryFor(slug)
        ?.fingerprint) {
      final fingerprint? => fingerprintKey(fingerprint),
      null => null,
    },
    UserBookSource() => null,
  };

  /// הקישורים החיצוניים של ספר בטווח השורות (0-based, כולל): הישירים כשהספר
  /// ממסד מצורף, וההפוכים מכל מסד מצורף שמצביע אליו. נעילה זמנית נזרקת.
  Future<List<Link>> linksInRange({
    required String title,
    required int? categoryId,
    required BookSource source,
    required int startLineIndex,
    required int endLineIndex,
    List<String>? targetBookTitles,
  }) async {
    if (source.isUser) return const [];
    await AttachedLibraryRegistry.waitForPortablePaths();
    try {
      if (_withExternalLinks.isEmpty) return const [];
      final forward = await _forwardBookRows(title, categoryId, source);
      final links = [
        for (final row in _forwardRowsInRange(
          forward,
          startLineIndex,
          endLineIndex,
        ))
          _forwardLink(row),
        for (final row in await _reverseRows(
          title,
          categoryId,
          source,
          lineRange: (startLineIndex, endLineIndex),
        ))
          _reverseLink(row),
      ];
      return _filterCommentators(links, targetBookTitles);
    } catch (e) {
      if (isTransientExternalLinkLock(e)) rethrow;
      debugPrint('[ExternalLinks] "$title": $e');
      return const [];
    }
  }

  static Iterable<ResolvedExternalLink> _forwardRowsInRange(
    List<ResolvedExternalLink> rows,
    int startLineIndex,
    int endLineIndex,
  ) sync* {
    // השאילתה ממיינת לפי שורת מקור. מחפשים את תחילת הטווח, כולל כפילויות.
    var low = 0;
    var high = rows.length;
    while (low < high) {
      final middle = low + ((high - low) >> 1);
      if (rows[middle].sourceLineIndex < startLineIndex) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    for (var i = low; i < rows.length; i++) {
      final row = rows[i];
      if (row.sourceLineIndex > endLineIndex) break;
      yield row;
    }
  }

  static Link _forwardLink(ResolvedExternalLink row) => Link(
    heRef: row.targetHeRef ?? row.targetTitle,
    index1: row.sourceLineIndex + 1,
    path2: row.targetTitle,
    index2: row.targetLineIndex + 1,
    connectionType: row.connectionType,
    targetCategoryId: row.targetCategoryId,
    targetBookId: row.targetBookId,
    targetSource: BookSource.tryParse(row.targetWireKey) ?? BookSource.official,
  );

  static Link _reverseLink(_ReverseRow row) => Link(
    heRef: row.sourceHeRef ?? row.sourceTitle,
    index1: row.targetLineIndex + 1,
    path2: row.sourceTitle,
    index2: row.sourceLineIndex + 1,
    connectionType: LinkTypes.inverse(row.connectionType),
    targetCategoryId: row.sourceCategoryId,
    targetBookId: row.sourceBookId,
    targetSource: BookSource.attached(row.sourceSlug),
  );

  /// סיכום הקישורים החיצוניים של הספר כולו לפי (יעד, סוג), מנקודת המבט של
  /// הספר הנקרא, והשורה הגבוהה ביותר שיש עליה קישור (1-based; 0 אם אין).
  Future<({List<LinkTargetSummary> targets, int maxSourceLine})>
  targetsSummary({
    required String title,
    required int? categoryId,
    required BookSource source,
    Map<BookSource, Set<int>> hiddenCommentaryIds = const {},
  }) async {
    const empty = (targets: <LinkTargetSummary>[], maxSourceLine: 0);
    if (source.isUser) return empty;
    await AttachedLibraryRegistry.waitForPortablePaths();
    try {
      if (_withExternalLinks.isEmpty) return empty;
      final counts =
          <(String, String, BookSource), ({int count, Set<int> ids})>{};
      var maxLine = -1;
      void add(
        String target,
        String type,
        BookSource targetSource,
        int bookId,
        int line,
      ) {
        if (line > maxLine) maxLine = line;
        if (hiddenCommentaryIds[targetSource]?.contains(bookId) == true &&
            LinkTypes.isDependentTextLink(type)) {
          return;
        }
        final key = (target, type, targetSource);
        final previous = counts[key];
        final ids = previous?.ids ?? <int>{};
        ids.add(bookId);
        counts[key] = (count: (previous?.count ?? 0) + 1, ids: ids);
      }

      for (final row in await _forwardBookRows(title, categoryId, source)) {
        add(
          row.targetTitle,
          row.connectionType,
          BookSource.tryParse(row.targetWireKey) ?? BookSource.official,
          row.targetBookId,
          row.sourceLineIndex,
        );
      }
      for (final row in await _reverseRows(title, categoryId, source)) {
        add(
          row.sourceTitle,
          LinkTypes.inverse(row.connectionType),
          BookSource.attached(row.sourceSlug),
          row.sourceBookId,
          row.targetLineIndex,
        );
      }
      return (
        targets: [
          for (final MapEntry(key: (target, type, targetSource), :value)
              in counts.entries)
            LinkTargetSummary(
              targetTitle: target,
              connectionType: type,
              linkCount: value.count,
              targetSource: targetSource,
              targetBookIds: value.ids.toList(),
            ),
        ],
        maxSourceLine: maxLine + 1,
      );
    } catch (e) {
      if (isTransientExternalLinkLock(e)) rethrow;
      debugPrint('[ExternalLinks] summary "$title": $e');
      return empty;
    }
  }

  /// הקישורים הישירים של הספר כולו, פתורים — נשמרים לפי ספר וגרסאות המסדים,
  /// כך שגלילה אינה פותחת מחדש את מסדי היעד בכל חלון.
  Future<List<ResolvedExternalLink>> _forwardBookRows(
    String title,
    int? categoryId,
    BookSource source,
  ) async {
    final slug = source.attachedSlug;
    final library = slug == null ? null : _registry.libraryFor(slug);
    if (library == null ||
        !library.capabilities.contains(
          AttachedLibraryCapability.externalLinks,
        )) {
      return const [];
    }
    final targets = await _targets();
    final key = _cacheKey([
      source.wireKey,
      library.path,
      if (library.fingerprint case final fingerprint?)
        fingerprintKey(fingerprint),
      for (final t in targets) '${t.wireKey}=${t.version}',
      title,
      '$categoryId',
    ]);
    final cached = _forwardCache.remove(key);
    if (cached != null) return _forwardCache[key] = cached;

    final sourceTarget = (
      path: library.path,
      untrusted: true,
      immutable: library.immutable,
    );
    final future = _inIsolate(_forwardRows, (
      sourceTarget,
      source.wireKey,
      targets,
      title,
      categoryId,
    ));
    _forwardCache[key] = future;
    if (_forwardCache.length > _forwardCacheSize) {
      _forwardCache.remove(_forwardCache.keys.first);
    }
    future.then<void>(
      (_) {},
      onError: (Object _) {
        if (identical(_forwardCache[key], future)) _forwardCache.remove(key);
      },
    );
    return future;
  }

  static const _forwardCacheSize = 8;
  final Map<String, Future<List<ResolvedExternalLink>>> _forwardCache = {};

  /// שורות האינדקס ההפוך שמצביעות אל הספר. בלי [lineRange] — הספר כולו.
  Future<List<_ReverseRow>> _reverseRows(
    String title,
    int? categoryId,
    BookSource source, {
    (int, int)? lineRange,
    String? connectionType,
  }) async {
    _maybeSyncAfterReset();
    final served = _servedSources(exclude: source);
    if (served.isEmpty) return const [];
    final version = await _versionOf(source);
    if (version == null) return const [];
    final path = await _cacheDbPath();
    final targetWireKey = source.wireKey;
    // יציאה מוקדמת בלי isolate על cache.db לספר שאין אליו קישור הפוך.
    final indexed = await _indexedTargets(path, served);
    if (!indexed.contains(_targetKey(targetWireKey, title))) return const [];
    return _inIsolate(_queryReverseRows, (
      path: path,
      served: served,
      targetWireKey: targetWireKey,
      targetVersion: version,
      targetTitle: title,
      targetCategoryId: categoryId,
      lineRange: lineRange,
      connectionType: connectionType,
    ));
  }

  static String _targetKey(String wireKey, String title) =>
      _cacheKey([wireKey, title]);

  /// מפתח מטמון מרכיבים שעשויים להכיל כל תו — מופרדים בתו NUL.
  static String _cacheKey(List<String> parts) => parts.join('\u0000');

  Future<Set<String>> _indexedTargets(String path, Map<String, String> served) {
    final key = [
      for (final entry in served.entries) '${entry.key}=${entry.value}',
    ].join(';');
    final cached = _indexedTargetsCache;
    if (cached != null && cached.key == key) return cached.titles;
    final titles = _inIsolate(_queryIndexedTargets, path);
    _indexedTargetsCache = (key: key, titles: titles);
    titles.then<void>(
      (_) {},
      onError: (Object _) {
        if (identical(_indexedTargetsCache?.titles, titles)) {
          _indexedTargetsCache = null;
        }
      },
    );
    return titles;
  }

  ({String key, Future<Set<String>> titles})? _indexedTargetsCache;

  /// מה שנגזר מהאינדקס ההפוך מתאפס כשהוא נבנה מחדש. המטמון הישיר אינו תלוי
  /// בו — המפתח שלו כולל את גרסאות המסדים.
  void _invalidateIndexCaches() {
    _indexedTargetsCache = null;
    _commentatorSourcesCache.clear();
  }

  /// slug → טביעת האצבע, לכל מסד מצורף תקין שאינו [exclude]. שורות של מסד לא
  /// נגיש, או שנבנו מגרסה אחרת שלו, אינן מוגשות.
  Map<String, String> _servedSources({BookSource? exclude}) => {
    for (final library in _withExternalLinks)
      if (library.slug != exclude?.attachedSlug)
        library.slug: fingerprintKey(library.fingerprint!),
  };

  /// המפרשים שמקורם בקישורים חיצוניים, עם המסד שממנו כל אחד — לסיווג לדורות
  /// לפי המסד שלו. פתיחת ספר מבקשת אותם פעמיים, ולכן התוצאה נשמרת.
  Future<Map<String, BookSource>> commentatorSources({
    required String title,
    required int? categoryId,
    required BookSource source,
  }) async {
    final sources = await commentatorTargetSources(
      title: title,
      categoryId: categoryId,
      source: source,
    );
    return {for (final entry in sources.entries) entry.key: entry.value.first};
  }

  /// כל מקורות היעד לכל כותרת, כדי שמיון לא ישייך שנה לכותרת דו-משמעית.
  Future<Map<String, Set<BookSource>>> commentatorTargetSources({
    required String title,
    required int? categoryId,
    required BookSource source,
  }) async {
    final targets = await commentatorTargets(
      title: title,
      categoryId: categoryId,
      source: source,
    );
    return {
      for (final entry in targets.entries)
        entry.key: {for (final target in entry.value) target.source},
    };
  }

  /// כל ספרי היעד המזוהים בקישורים חוצי-מסדים, לפי הכותרת המוצגת.
  Future<Map<String, Set<LinkTargetIdentity>>> commentatorTargets({
    required String title,
    required int? categoryId,
    required BookSource source,
  }) async {
    if (!source.isUser) {
      await AttachedLibraryRegistry.waitForPortablePaths();
    }
    if (source.isUser || _withExternalLinks.isEmpty) {
      return const {};
    }
    final key = _cacheKey([
      source.wireKey,
      title,
      '$categoryId',
      for (final entry in _servedSources(exclude: source).entries)
        '${entry.key}=${entry.value}',
    ]);
    final future =
        _commentatorSourcesCache.remove(key) ??
        _readCommentatorTargets(title, categoryId, source);
    _commentatorSourcesCache[key] = future;
    if (_commentatorSourcesCache.length > _forwardCacheSize) {
      _commentatorSourcesCache.remove(_commentatorSourcesCache.keys.first);
    }
    try {
      return await future;
    } catch (e) {
      if (identical(_commentatorSourcesCache[key], future)) {
        _commentatorSourcesCache.remove(key);
      }
      if (isTransientExternalLinkLock(e)) rethrow;
      debugPrint('[ExternalLinks] commentators "$title": $e');
      return const {};
    }
  }

  final _commentatorSourcesCache =
      <String, Future<Map<String, Set<LinkTargetIdentity>>>>{};

  Future<Map<String, Set<LinkTargetIdentity>>> _readCommentatorTargets(
    String title,
    int? categoryId,
    BookSource source,
  ) async {
    final result = <String, Set<LinkTargetIdentity>>{};
    for (final row in await _forwardBookRows(title, categoryId, source)) {
      if (!LinkTypes.isDependentTextLink(row.connectionType)) continue;
      final target = BookSource.tryParse(row.targetWireKey);
      if (target != null) {
        result.putIfAbsent(row.targetTitle, () => {}).add((
          source: target,
          bookId: row.targetBookId,
        ));
      }
    }
    for (final row in await _reverseRows(
      title,
      categoryId,
      source,
      connectionType: LinkTypes.source,
    )) {
      result.putIfAbsent(row.sourceTitle, () => {}).add((
        source: BookSource.attached(row.sourceSlug),
        bookId: row.sourceBookId,
      ));
    }
    return result;
  }

  void _maybeSyncAfterReset() {
    if (!_syncOnNextUse) return;
    _syncOnNextUse = false;
    unawaited(
      sync().then<void>(
        (_) {},
        onError: (Object e) {
          if (isTransientExternalLinkLock(e)) _syncOnNextUse = true;
          debugPrint('[ExternalLinks] sync failed: $e');
        },
      ),
    );
  }

  /// בונה מחדש את אינדקס הכיוון ההפוך לכל מסד שהשתנה (או שמסד יעד שלו
  /// השתנה), ומוחק את שורותיו של מסד שהוסר. מסד לא נגיש נשמר כמות שהוא.
  /// מחזיר את ה-slugs שנבנו מחדש.
  Future<Set<String>> sync({bool autoResume = false}) =>
      _enqueue(() => _sync(autoResume: autoResume));

  Future<T> _enqueue<T>(Future<T> Function() task) {
    final result = _tail.then((_) => task());
    _tail = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  /// אחרי כשל, [incompleteSlugs] ו-[tooLargeSlugs] נשארים עם ערכם הקודם.
  Future<Set<String>> _sync({
    String? resumeSlug,
    String? rebuildSlug,
    bool autoResume = false,
  }) async {
    await AttachedLibraryRegistry.waitForPortablePaths();
    final libraries = _registry.libraries;
    if (libraries.isEmpty) {
      tooLargeSlugs.value = const {};
      incompleteSlugs.value = const {};
    }
    // בלי מסדים מצורפים — ניקוי בלבד, ורק אם נבנה אי-פעם אינדקס.
    if (libraries.isEmpty && _indexKnownAbsent) return const {};
    final path = await _cacheDbPath();
    if (libraries.isEmpty && !await File(path).exists()) return const {};
    final jobs = [
      for (final library in libraries)
        (
          slug: library.slug,
          status: !library.isOk || library.fingerprint == null
              ? _SyncStatus.keep
              : library.capabilities.contains(
                  AttachedLibraryCapability.externalLinks,
                )
              ? _SyncStatus.build
              : _SyncStatus.clear,
          fingerprint: library.fingerprint == null
              ? ''
              : fingerprintKey(library.fingerprint!),
          source: (
            path: library.path,
            untrusted: true,
            immutable: library.immutable,
          ),
        ),
    ];
    // פתיחת המסדים לחישוב הגרסאות — רק כשיש מה לבנות.
    final targets = jobs.any((job) => job.status == _SyncStatus.build)
        ? await _targets()
        : const <ExternalTargetDb>[];
    // מילת בקרה בזיכרון משותף: ה-isolate של הבנייה סינכרוני, ולכן קורא אותה
    // בין מנות במקום להאזין להודעות.
    final control = calloc<Int32>();
    _control = control;
    try {
      onBuildStart?.call();
      final result = await _syncInIsolate((
        path: path,
        jobs: jobs,
        targets: targets,
        maxRows: maxIndexRows,
        batchSize: insertBatchSize,
        progressIntervalMs: progressInterval.inMilliseconds,
        batchPauseMs: batchPause.inMilliseconds,
        resumeSlug: resumeSlug,
        rebuildSlug: rebuildSlug,
        autoResume: autoResume,
        control: control.address,
      ), _onSyncMessage);
      _indexKnownAbsent = jobs.isEmpty && result.hadIndex == false;
      tooLargeSlugs.value = result.tooLarge;
      incompleteSlugs.value = result.incomplete;
      if (result.rebuilt.isNotEmpty) _invalidateIndexCaches();
      return result.rebuilt;
    } catch (_) {
      _invalidateIndexCaches();
      rethrow;
    } finally {
      _control = null;
      calloc.free(control);
      buildProgress.value = const {};
      buildingSlugs.value = const {};
      buildPaused.value = false;
      buildEconomy.value = false;
    }
  }

  /// הודעה מה-isolate של הסנכרון: רשימת ה-slugs שייבנו (בתחילתו), או
  /// התקדמות של מסד אחד.
  void _onSyncMessage(Object? message) {
    switch (message) {
      case List<Object?> pending:
        buildProgress.value = {
          for (final slug in pending)
            slug as String: const ExternalLinkBuildProgress(done: 0, total: 0),
        };
        buildingSlugs.value = buildProgress.value.keys.toSet();
      case (String slug, int done, int total):
        buildProgress.value = {
          ...buildProgress.value,
          slug: ExternalLinkBuildProgress(done: done, total: total),
        };
    }
  }

  Pointer<Int32>? _control;

  void _setControlBit(int bit, bool on) {
    final control = _control;
    if (control == null) return;
    control.value = on ? control.value | bit : control.value & ~bit;
  }

  /// משהה בנקודת הבקרה הקרובה, אחרי שמירת המנה שנצברה. ההשהיה מחזיקה את
  /// שרשרת הסנכרונים: [sync] ו-[rebuild] אחרים ממתינים עד [resumeBuild] או
  /// [cancelBuild]. אין השפעה כשאין בנייה.
  void pauseBuild() {
    if (_control == null) return;
    _setControlBit(_ctlPaused, true);
    buildPaused.value = true;
  }

  void resumeBuild() {
    if (_control == null) return;
    _setControlBit(_ctlPaused, false);
    buildPaused.value = false;
  }

  /// עוצר את הבנייה בנקודת הבקרה הקרובה ושומר את ההתקדמות. הסימון `!building`
  /// נשאר, והמסד נחשב לא שלם ([incompleteSlugs]) עד [requestResume] (המשך) או
  /// [requestRebuild] (מאפס).
  void cancelBuild() {
    _setControlBit(_ctlCancel, true);
  }

  /// מצב חסכוני: מנות קטנות יותר והשהיה קצרה ביניהן.
  void setBuildEconomy(bool on) {
    if (_control == null) return;
    _setControlBit(_ctlEconomy, on);
    buildEconomy.value = on;
  }

  /// בונה מחדש את אינדקס הקישורים של [slug] מאפס. רץ באותה שרשרת של [sync],
  /// והאיפוס מתחיל רק אחרי קריאת גרסאות היעד. הממשק משתמש ב-[requestRebuild].
  @visibleForTesting
  Future<void> rebuild(String slug) => _enqueue(() async {
    await _sync(rebuildSlug: slug);
  });

  /// ממשיך בנייה שנקטעה ([cancelBuild], קריסה) מהנקודה השמורה: שורות האינדקס
  /// שכבר נכתבו נשמרות. תקף רק לאותו קובץ ואותם מסדי יעד, אחרת המסד נבנה מאפס.
  /// המשך אוטומטי בהפעלה מתבצע ב-`sync(autoResume: true)`.
  void requestResume(String slug) {
    _request(slug, () => _enqueue(() => _sync(resumeSlug: slug)));
  }

  /// בנייה מאפס מהממשק: מוחק את הסימון והשורות של [slug].
  void requestRebuild(String slug) {
    _request(slug, () => rebuild(slug));
  }

  final Set<String> _requestedSlugs = {};

  /// בקשת משתמש לגבי [slug] שכבר מתבצעת (לחיצה כפולה) אינה מתחילה שוב. כשל
  /// נרשם ואינו הופך לשגיאה אסינכרונית לא נתפסת.
  void _request(String slug, Future<Object?> Function() task) {
    if (!_requestedSlugs.add(slug)) return;
    unawaited(
      task()
          .then<void>(
            (_) {},
            onError: (Object e) =>
                debugPrint('[ExternalLinks] request "$slug" failed: $e'),
          )
          .whenComplete(() {
            _requestedSlugs.remove(slug);
            // משחרר גם כפתורים של בקשה שנכשלה לפני הודעת ההתקדמות הראשונה.
            if (_requestedSlugs.isEmpty && _control == null) {
              buildingSlugs.value = {...buildingSlugs.value};
            }
          }),
    );
  }

  /// תקרת השורות למסד אחד בבניית האינדקס — עוברת ל-isolate כארגומנט.
  @visibleForTesting
  static int maxIndexRows = kMaxExternalLinkRows;

  @visibleForTesting
  static int insertBatchSize = kExternalLinkInsertBatchSize;

  /// קצב מרבי של דיווחי ההתקדמות מה-isolate.
  @visibleForTesting
  static Duration progressInterval = const Duration(milliseconds: 200);

  /// השהיה קבועה אחרי כל מנה — לבדיקות שצריכות לתפוס בנייה באמצע.
  @visibleForTesting
  static Duration batchPause = Duration.zero;

  /// נקודת סנכרון לבדיקה: הבקרה מוכנה וה-isolate טרם התחיל לקרוא מנות.
  @visibleForTesting
  VoidCallback? onBuildStart;

  /// התקדמות הבנייה לכל מסד שנבנה כעת (המפתחות זהים ל-[buildingSlugs]):
  /// `done` שורות נסרקו מתוך `total` שורות `external_link` במקור.
  final ValueNotifier<Map<String, ExternalLinkBuildProgress>> buildProgress =
      ValueNotifier(const {});

  /// הבנייה מושהית ([pauseBuild]); מתאפס בסיום הסנכרון.
  final ValueNotifier<bool> buildPaused = ValueNotifier(false);

  /// מצב חסכוני ([setBuildEconomy]); מתאפס בסיום הסנכרון.
  final ValueNotifier<bool> buildEconomy = ValueNotifier(false);

  /// ה-slugs של מסדים שקישוריהם החיצוניים לא נטענו כי עברו את תקרת השורות.
  final ValueNotifier<Set<String>> tooLargeSlugs = ValueNotifier(const {});

  /// ה-slugs של מסדים שאינדקס הקישורים שלהם נבנה כעת. עד הסיום המפרשים שלהם
  /// אינם מוצגים על ספרים רשמיים.
  final ValueNotifier<Set<String>> buildingSlugs = ValueNotifier(const {});

  /// ה-slugs של מסדים שהבנייה שלהם נקטעה (הסימון `!building` נשאר). האינדקס
  /// חלקי ואינו מוגש, והבנייה אינה מנוסה שוב עד ש-[rebuild] מוחק את הסימון.
  final ValueNotifier<Set<String>> incompleteSlugs = ValueNotifier(const {});

  /// אחרי סנכרון שמצא cache.db בלי אינדקס ובלי מסדים — אין מה לנקות עוד.
  bool _indexKnownAbsent = false;
}

/// מריץ את [computation] ב-isolate. הסגור נבנה כאן, מחוץ למתודת מופע, כדי
/// שלא ילכוד את ההקשר שלה (Future וכד') שאינו עובר את גבול ה-isolate.
Future<R> _inIsolate<A, R>(R Function(A) computation, A argument) =>
    Isolate.run(() => computation(argument));
