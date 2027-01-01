part of 'find_ref_db_isolate.dart';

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
