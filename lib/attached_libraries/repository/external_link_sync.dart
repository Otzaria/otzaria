part of 'external_link_repository.dart';

/// מריץ את סנכרון האינדקס ב-isolate אחד; הודעות ההתקדמות שלו מגיעות ל-
/// [onMessage] בזמן הריצה.
Future<_SyncResult> _syncInIsolate(
  _SyncArgs args,
  void Function(Object? message) onMessage,
) {
  final port = ReceivePort();
  port.listen(onMessage);
  final sendPort = port.sendPort;
  return Isolate.run(() => _syncIndex(args, sendPort)).whenComplete(port.close);
}

/// ספר שעבר את התקרה מחזיר ריק (ולא זורק), כדי שהתוצאה תישמר במטמון ולא
/// תיקרא מחדש בכל גלילה.
List<ResolvedExternalLink> _forwardRows(
  (ReadOnlyDbTarget, String, List<ExternalTargetDb>, String, int?) args,
) {
  try {
    return readResolvedExternalLinks(
      source: args.$1,
      sourceWireKey: args.$2,
      targets: args.$3,
      book: (title: args.$4, categoryId: args.$5),
      maxRows: kMaxExternalLinkRowsPerBook,
    );
  } on ExternalLinksTooLargeException {
    return const [];
  }
}

/// קבוצת-על של היעדים המוגשים, מתוך אינדקס מכסה; [_queryReverseRows]
/// מסנן את שורות הקישורים לפי המקורות המוגשים וגרסאותיהם.
Set<String> _queryIndexedTargets(String path) {
  if (!File(path).existsSync()) return const {};
  final db = _openCacheDb(path);
  try {
    if (!_hasTable(db, _indexTable)) return const {};
    return {
      for (final row in db.select(
        'SELECT DISTINCT targetSource, targetTitle FROM $_indexTable',
      ))
        ExternalLinkRepository._targetKey(
          row['targetSource'] as String,
          row['targetTitle'] as String,
        ),
    };
  } finally {
    db.close();
  }
}

typedef _SyncArgs = ({
  String path,
  List<_SyncJob> jobs,
  List<ExternalTargetDb> targets,
  int maxRows,
  int batchSize,
  int progressIntervalMs,
  int batchPauseMs,
  String? resumeSlug,
  String? rebuildSlug,
  bool autoResume,
  int control,
});

const _ctlPaused = 1;
const _ctlCancel = 2;
const _ctlEconomy = 4;

/// נזרק בין מנות כשהבנייה בוטלה; הסימון `!building` נשאר.
class _BuildCancelled implements Exception {
  const _BuildCancelled();
}

/// נקודת בקרה בין מנות: ממתין בזמן השהיה (בלי לצרוך CPU), זורק בעצירה, ובמצב
/// חסכוני נח בין המנות.
void _controlPoint(Pointer<Int32> control, int batchPauseMs) {
  while (true) {
    final state = control.value;
    if (state & _ctlCancel != 0) throw const _BuildCancelled();
    if (state & _ctlPaused == 0) break;
    sleep(const Duration(milliseconds: 50));
  }
  final economyMs = control.value & _ctlEconomy != 0 ? 100 : 0;
  final pauseMs = batchPauseMs + economyMs;
  if (pauseMs > 0) sleep(Duration(milliseconds: pauseMs));
}

enum _SyncStatus { build, clear, keep }

typedef _SyncJob = ({
  String slug,
  _SyncStatus status,
  String fingerprint,
  ReadOnlyDbTarget source,
});

typedef _ReverseRow = ({
  String sourceSlug,
  int sourceBookId,
  String sourceTitle,
  int? sourceCategoryId,
  int sourceLineIndex,
  String? sourceHeRef,
  int targetLineIndex,
  String connectionType,
});

const _indexTable = 'attached_external_link_index';
const _metaTable = 'attached_external_link_meta';
const _targetTable = 'attached_external_link_target';

bool _hasTable(sqlite3.Database db, String name) => db.select(
  "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
  [name],
).isNotEmpty;

void _ensureSchema(sqlite3.Database db) {
  db.execute('''
    CREATE TABLE IF NOT EXISTS $_indexTable (
      sourceSlug TEXT NOT NULL,
      sourceBookId INTEGER NOT NULL,
      sourceTitle TEXT NOT NULL,
      sourceCategoryId INTEGER,
      sourceLineIndex INTEGER NOT NULL,
      sourceHeRef TEXT,
      targetSource TEXT NOT NULL,
      targetTitle TEXT NOT NULL,
      targetCategoryId INTEGER,
      targetLineIndex INTEGER NOT NULL,
      connectionType TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_${_indexTable}_target
      ON $_indexTable (targetSource, targetTitle, targetLineIndex);
    CREATE INDEX IF NOT EXISTS idx_${_indexTable}_source
      ON $_indexTable (sourceSlug);
    CREATE TABLE IF NOT EXISTS $_metaTable (
      sourceSlug TEXT PRIMARY KEY,
      fingerprint TEXT NOT NULL,
      targetsSignature TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS $_targetTable (
      sourceSlug TEXT NOT NULL,
      targetSource TEXT NOT NULL,
      targetVersion TEXT NOT NULL,
      PRIMARY KEY (sourceSlug, targetSource)
    );
  ''');
}

sqlite3.Database _openCacheDb(String path) {
  final db = sqlite3.sqlite3.open(path);
  try {
    // cache.db נכתב גם מחיבורים אחרים; בלי המתנה הבנייה נכשלת על נעילה.
    db.execute('PRAGMA busy_timeout=5000');
  } catch (_) {
    db.close();
    rethrow;
  }
  return db;
}

String? _readOfficialVersion(ReadOnlyDbTarget target) {
  final file = File(target.path);
  if (!file.existsSync()) return null;
  final db = openReadOnlyTarget(target);
  try {
    db.execute(
      'PRAGMA busy_timeout=${ExternalTargetResolver.targetBusyTimeoutMs}',
    );
    final hasMeta = db
        .select(
          "SELECT 1 FROM sqlite_master WHERE type = 'table' "
          "AND name = 'schema_meta'",
        )
        .isNotEmpty;
    if (hasMeta) {
      final rows = db.select(
        "SELECT value FROM schema_meta WHERE key = 'db_version'",
      );
      final value = rows.isEmpty ? null : rows.first['value'];
      if (value != null) return 'v:$value';
    }
    final stat = file.statSync();
    return 'f:${stat.size}:${stat.modified.millisecondsSinceEpoch}';
  } finally {
    db.close();
  }
}

typedef _ReverseQuery = ({
  String path,
  Map<String, String> served,
  String targetWireKey,
  String targetVersion,
  String targetTitle,
  int? targetCategoryId,
  (int, int)? lineRange,
  String? connectionType,
});

List<_ReverseRow> _queryReverseRows(_ReverseQuery query) {
  final (
    :path,
    :served,
    :targetWireKey,
    :targetVersion,
    :targetTitle,
    :targetCategoryId,
    :lineRange,
    :connectionType,
  ) = query;
  if (!File(path).existsSync()) return const [];
  final db = _openCacheDb(path);
  try {
    if (!_hasTable(db, _indexTable)) return const [];
    final pairs = served.entries.toList();
    final pairPlaceholders = List.filled(pairs.length, '(?, ?)').join(', ');
    final rows = db.select(
      '''
      WITH served(slug, fingerprint) AS (VALUES $pairPlaceholders)
      SELECT i.sourceSlug, i.sourceBookId, i.sourceTitle, i.sourceCategoryId,
        i.sourceLineIndex, i.sourceHeRef, i.targetLineIndex, i.connectionType
      FROM $_indexTable i
      JOIN $_metaTable m ON m.sourceSlug = i.sourceSlug
      JOIN served s ON s.slug = m.sourceSlug AND s.fingerprint = m.fingerprint
      JOIN $_targetTable t
        ON t.sourceSlug = i.sourceSlug AND t.targetSource = i.targetSource
      WHERE i.targetSource = ? AND i.targetTitle = ? AND t.targetVersion = ?
        ${targetCategoryId != null ? 'AND i.targetCategoryId = ?' : ''}
        ${lineRange != null ? 'AND i.targetLineIndex BETWEEN ? AND ?' : ''}
        ${connectionType != null ? 'AND i.connectionType = ?' : ''}
      ORDER BY i.targetLineIndex, i.sourceSlug, i.sourceBookId,
        i.sourceLineIndex
      ''',
      [
        for (final pair in pairs) ...[pair.key, pair.value],
        targetWireKey,
        targetTitle,
        targetVersion,
        ?targetCategoryId,
        if (lineRange != null) ...[lineRange.$1, lineRange.$2],
        ?connectionType,
      ],
    );
    return [
      for (final row in rows)
        (
          sourceSlug: row['sourceSlug'] as String,
          sourceBookId: row['sourceBookId'] as int,
          sourceTitle: row['sourceTitle'] as String,
          sourceCategoryId: row['sourceCategoryId'] as int?,
          sourceLineIndex: row['sourceLineIndex'] as int,
          sourceHeRef: row['sourceHeRef'] as String?,
          targetLineIndex: row['targetLineIndex'] as int,
          connectionType: row['connectionType'] as String,
        ),
    ];
  } finally {
    db.close();
  }
}

typedef _SyncResult = ({
  Set<String> rebuilt,
  bool hadIndex,
  Set<String> tooLarge,
  Set<String> incomplete,
});

/// גודל מנת הכנסה — טרנזקציה קצרה, כדי שכותבים אחרים ל-cache.db לא יקבלו BUSY.
const kExternalLinkInsertBatchSize = 5000;

/// סימון שנכתב ל-meta לפני הבנייה: אם הוא נשאר (קריסה, מסד גדול מדי), הבנייה
/// לא תנוסה שוב עד שהקובץ או מסדי היעד ישתנו.
///
/// אחרי ה-signature יכולה לבוא סיומת, בלי שינוי סכמה: `\u0001stop` - עצירה
/// ידנית (אין המשך אוטומטי בהפעלה), או `\u0001auto=N` - המשך אוטומטי שהתחיל
/// כש-N שורות היו באינדקס (אין המשך אוטומטי נוסף בלי התקדמות מעבר ל-N).
String _buildingMarker(String signature, {String suffix = ''}) =>
    '!building:$signature$suffix';

const _stoppedSuffix = '\u0001stop';
String _autoSuffix(int rows) => '\u0001auto=$rows';

/// מצב סימון `!building` של [signature] ב-[value], או null כשאינו כזה.
({int? autoRows, bool stopped})? _buildingState(
  String value,
  String signature,
) {
  final base = _buildingMarker(signature);
  if (!value.startsWith(base)) return null;
  final rest = value.substring(base.length);
  if (rest.isEmpty) return (autoRows: null, stopped: false);
  if (rest == _stoppedSuffix) return (autoRows: null, stopped: true);
  const autoPrefix = '\u0001auto=';
  if (!rest.startsWith(autoPrefix)) return null;
  final rows = int.tryParse(rest.substring(autoPrefix.length));
  return rows == null ? null : (autoRows: rows, stopped: false);
}

/// סימון מסד שעבר את תקרת השורות — קישוריו לא נטענו, והכרטיס שלו מציג זאת.
const _tooLargePrefix = '!toolarge:';
String _tooLargeMarker(String signature) => '$_tooLargePrefix$signature';

/// חתימת מסדי היעד שהאינדקס של [wireKey] נבנה מולם (בלי המסד עצמו).
String _signatureFor(String wireKey, List<ExternalTargetDb> targets) => [
  for (final t in targets)
    if (t.wireKey != wireKey) '${t.wireKey}=${t.version}',
].join(';');

/// האם ה-meta הקיים מכסה את [fingerprint] וה-[signature]: אינדקס שנבנה, או
/// סימון שמונע ניסיון חוזר (`!building` אחרי הפסקה, `!toolarge`).
bool _isCurrentOrMarked(
  (String, String)? previous,
  String fingerprint,
  String signature,
) =>
    previous != null &&
    previous.$1 == fingerprint &&
    (previous.$2 == signature ||
        _buildingState(previous.$2, signature) != null ||
        previous.$2 == _tooLargeMarker(signature));

/// מספר שורות `external_link` במסד המקור — היעד של דיווח ההתקדמות — ומספר
/// השורות שמתחת ל-[resumeFrom], שכבר נסרקו בבנייה שנקטעה.
({int total, int before}) _countExternalLinks(
  ReadOnlyDbTarget source,
  (int, int)? resumeFrom,
) {
  final db = openReadOnlyTarget(source);
  try {
    if (!DbCapabilities.probe(db).hasExternalLinks) {
      return (total: 0, before: 0);
    }
    final row = db.select(
      'SELECT COUNT(*) AS total, '
      '${resumeFrom == null ? '0' : 'COALESCE(SUM((sourceBookId, sourceLineIndex) < (?, ?)), 0)'} '
      'AS before FROM external_link',
      [?resumeFrom?.$1, ?resumeFrom?.$2],
    ).first;
    return (total: row['total'] as int, before: row['before'] as int);
  } finally {
    db.close();
  }
}

_SyncResult _syncIndex(_SyncArgs args, SendPort progress) {
  final (
    :path,
    :jobs,
    :targets,
    :maxRows,
    :batchSize,
    :progressIntervalMs,
    :batchPauseMs,
    :resumeSlug,
    :rebuildSlug,
    :autoResume,
    control: controlAddress,
  ) = args;
  final control = Pointer<Int32>.fromAddress(controlAddress);
  // מצב חסכוני: חצי ממנת ההכנסה הרגילה.
  int currentBatchSize() => control.value & _ctlEconomy != 0
      ? (batchSize ~/ 2).clamp(1, batchSize)
      : batchSize;
  final db = _openCacheDb(path);
  try {
    final hadIndex = _hasTable(db, _metaTable);
    // בלי מסדים מצורפים לא יוצרים טבלאות ב-cache.db של משתמש שלא צירף מעולם.
    if (jobs.isEmpty && !hadIndex) {
      return (
        rebuilt: const {},
        hadIndex: false,
        tooLarge: const {},
        incomplete: const {},
      );
    }
    _ensureSchema(db);
    final known = {for (final job in jobs) job.slug};
    final stored = {
      for (final row in db.select(
        'SELECT sourceSlug, fingerprint, targetsSignature FROM $_metaTable',
      ))
        row['sourceSlug'] as String: (
          row['fingerprint'] as String,
          row['targetsSignature'] as String,
        ),
    };

    void clear(String slug) {
      db.execute('DELETE FROM $_indexTable WHERE sourceSlug = ?', [slug]);
      db.execute('DELETE FROM $_targetTable WHERE sourceSlug = ?', [slug]);
      db.execute('DELETE FROM $_metaTable WHERE sourceSlug = ?', [slug]);
    }

    void writeMeta(String slug, String fingerprint, String signature) =>
        db.execute('INSERT OR REPLACE INTO $_metaTable VALUES (?, ?, ?)', [
          slug,
          fingerprint,
          signature,
        ]);

    for (final slug in stored.keys) {
      if (!known.contains(slug)) _transaction(db, () => clear(slug));
    }
    if (rebuildSlug != null) stored.remove(rebuildSlug);

    int indexRowCount(String slug) =>
        db.select(
              'SELECT COUNT(*) AS c FROM $_indexTable WHERE sourceSlug = ?',
              [slug],
            ).first['c']
            as int;

    // המשך תקף רק לאותו מקור ויעדים; המשך אוטומטי דורש התקדמות מאז הניסיון
    // הקודם ולא אחרי עצירה ידנית, כדי למנוע לולאת קריסות.
    ({bool resume, int? autoRows}) resumeDecision(
      _SyncJob job,
      (String, String)? previous,
      String signature,
    ) {
      final state = previous == null || previous.$1 != job.fingerprint
          ? null
          : _buildingState(previous.$2, signature);
      if (state == null) return (resume: false, autoRows: null);
      if (job.slug == resumeSlug) return (resume: true, autoRows: null);
      if (!autoResume || state.stopped) return (resume: false, autoRows: null);
      final rows = indexRowCount(job.slug);
      final progressed = state.autoRows == null || rows > state.autoRows!;
      return rows > 0 && progressed
          ? (resume: true, autoRows: rows)
          : (resume: false, autoRows: null);
    }

    final pending = [
      for (final job in jobs)
        if (job.status == _SyncStatus.build)
          if (_signatureFor(BookSource.attached(job.slug).wireKey, targets)
              case final signature)
            if (resumeDecision(job, stored[job.slug], signature).resume ||
                !_isCurrentOrMarked(
                  stored[job.slug],
                  job.fingerprint,
                  signature,
                ))
              job.slug,
    ];
    if (pending.isNotEmpty) progress.send(pending);

    final rebuilt = <String>{};
    jobsLoop:
    for (final job in jobs) {
      switch (job.status) {
        case _SyncStatus.keep:
          continue;
        case _SyncStatus.clear:
          if (stored.containsKey(job.slug)) {
            _transaction(db, () => clear(job.slug));
          }
          continue;
        case _SyncStatus.build:
          break;
      }
      final wireKey = BookSource.attached(job.slug).wireKey;
      final jobTargets = [
        for (final t in targets)
          if (t.wireKey != wireKey) t,
      ];
      final signature = _signatureFor(wireKey, targets);
      final previous = stored[job.slug];
      final decision = resumeDecision(job, previous, signature);
      if (!decision.resume &&
          _isCurrentOrMarked(previous, job.fingerprint, signature)) {
        continue;
      }
      // שורות יעד נכתבות רק בסיום: הן של אינדקס קודם שהושלם, לא של בנייה שנקטעה.
      final resuming =
          decision.resume &&
          db.select(
            'SELECT 1 FROM $_targetTable WHERE sourceSlug = ? LIMIT 1',
            [job.slug],
          ).isEmpty;
      // הסימון ומחיקת האינדקס הישן אטומיים. שורות בלי יעד ב-_targetTable
      // אינן מוגשות, ולכן כתיבה במנות אינה חושפת אינדקס חלקי.
      _transaction(db, () {
        writeMeta(
          job.slug,
          job.fingerprint,
          _buildingMarker(
            signature,
            suffix: !resuming || decision.autoRows == null
                ? ''
                : _autoSuffix(decision.autoRows!),
          ),
        );
        if (!resuming) {
          db.execute('DELETE FROM $_indexTable WHERE sourceSlug = ?', [
            job.slug,
          ]);
          db.execute('DELETE FROM $_targetTable WHERE sourceSlug = ?', [
            job.slug,
          ]);
        }
      });
      var scanned = 0;
      var total = 0;
      (int, int)? resumeFrom;
      if (resuming) {
        final last = db.select(
          'SELECT sourceBookId, sourceLineIndex FROM $_indexTable '
          'WHERE sourceSlug = ? '
          'ORDER BY sourceBookId DESC, sourceLineIndex DESC LIMIT 1',
          [job.slug],
        );
        if (last.isNotEmpty) {
          final from = (
            last.first['sourceBookId'] as int,
            last.first['sourceLineIndex'] as int,
          );
          resumeFrom = from;
          // מנה יכולה להיחתך באמצע קישורי אותה שורה — קוראים אותה כולה מחדש.
          _transaction(db, () {
            db.execute(
              'DELETE FROM $_indexTable WHERE sourceSlug = ? '
              'AND sourceBookId = ? AND sourceLineIndex = ?',
              [job.slug, from.$1, from.$2],
            );
          });
        }
      }
      final clock = Stopwatch()..start();
      var lastReportMs = -progressIntervalMs;
      void report({bool force = false}) {
        final now = clock.elapsedMilliseconds;
        if (!force && now - lastReportMs < progressIntervalMs) return;
        lastReportMs = now;
        progress.send((job.slug, force ? total : scanned, total));
      }

      final batch = <ResolvedExternalLink>[];
      var scannedInBatch = 0;
      var batchStartedMs = clock.elapsedMilliseconds;
      void flush([VoidCallback? releaseTargetReads]) {
        releaseTargetReads?.call();
        if (batch.isNotEmpty) {
          _transaction(db, () => _insertRows(db, job.slug, batch));
        }
        batch.clear();
        scannedInBatch = 0;
        report();
        _controlPoint(control, batchPauseMs);
        batchStartedMs = clock.elapsedMilliseconds;
      }

      void markStopped() => _transaction(
        db,
        () => writeMeta(
          job.slug,
          job.fingerprint,
          _buildingMarker(signature, suffix: _stoppedSuffix),
        ),
      );

      try {
        final counts = _countExternalLinks(job.source, resumeFrom);
        total = counts.total;
        scanned = counts.before;
        report();
        readResolvedExternalLinks(
          source: job.source,
          sourceWireKey: wireKey,
          targets: jobTargets,
          maxRows: maxRows - counts.before,
          resumeFrom: resumeFrom,
          onScanned: (releaseTargetReads) {
            scanned++;
            // בקשת בקרה מקצרת מנה אחרי תקציב של 50ms, בין שורות בלבד.
            // שאילתת SQLite שכבר התחילה אינה נקטעת.
            if (++scannedInBatch >= currentBatchSize() ||
                (control.value & (_ctlPaused | _ctlCancel) != 0 &&
                    clock.elapsedMilliseconds - batchStartedMs >= 50)) {
              flush(releaseTargetReads);
            }
          },
          onRow: batch.add,
        );
        if (scannedInBatch > 0) flush();
        report(force: true);
      } on _BuildCancelled {
        // השורות שנכתבו נשארות — המשך מהנקודה השמורה, רק לבקשת המשתמש.
        markStopped();
        break jobsLoop;
      } on ExternalLinksTooLargeException {
        // הסימון נשאר — לא ננסה שוב עד שהקובץ ישתנה.
        _transaction(db, () {
          clear(job.slug);
          writeMeta(job.slug, job.fingerprint, _tooLargeMarker(signature));
        });
        continue;
      } catch (e, stackTrace) {
        if (control.value & _ctlCancel != 0) {
          markStopped();
          break jobsLoop;
        }
        // סימון הבנייה נשאר גם בכשל ראשון, כדי לא להציג אינדקס חלקי כמעודכן.
        debugPrint(
          '[ExternalLinks] build of "${job.slug}" failed '
          'after $scanned/$total rows: $e\n$stackTrace',
        );
        continue;
      }
      _transaction(db, () {
        for (final t in jobTargets) {
          db.execute('INSERT INTO $_targetTable VALUES (?, ?, ?)', [
            job.slug,
            t.wireKey,
            t.version,
          ]);
        }
        writeMeta(job.slug, job.fingerprint, signature);
      });
      rebuilt.add(job.slug);
    }
    final tooLarge = {
      for (final row in db.select(
        'SELECT sourceSlug FROM $_metaTable WHERE targetsSignature LIKE ?',
        ['$_tooLargePrefix%'],
      ))
        row['sourceSlug'] as String,
    };
    final incomplete = {
      for (final row in db.select(
        'SELECT sourceSlug FROM $_metaTable WHERE targetsSignature LIKE ?',
        ['!building:%'],
      ))
        row['sourceSlug'] as String,
    };
    return (
      rebuilt: rebuilt,
      hadIndex: true,
      tooLarge: tooLarge,
      incomplete: incomplete,
    );
  } finally {
    db.close();
  }
}

void _insertRows(
  sqlite3.Database db,
  String slug,
  List<ResolvedExternalLink> rows,
) {
  final insert = db.prepare(
    'INSERT INTO $_indexTable (sourceSlug, sourceBookId, sourceTitle, '
    'sourceCategoryId, sourceLineIndex, sourceHeRef, targetSource, '
    'targetTitle, targetCategoryId, targetLineIndex, connectionType) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
  );
  try {
    for (final r in rows) {
      insert.execute([
        slug,
        r.sourceBookId,
        r.sourceTitle,
        r.sourceCategoryId,
        r.sourceLineIndex,
        r.sourceHeRef,
        r.targetWireKey,
        r.targetTitle,
        r.targetCategoryId,
        r.targetLineIndex,
        r.connectionType,
      ]);
    }
  } finally {
    insert.close();
  }
}

void _transaction(sqlite3.Database db, void Function() body) {
  db.execute('BEGIN IMMEDIATE');
  try {
    body();
    db.execute('COMMIT');
  } catch (_) {
    db.execute('ROLLBACK');
    rethrow;
  }
}

List<Link> _filterCommentators(List<Link> links, List<String>? selected) {
  if (selected == null) return links;
  final titles = selected.toSet();
  return [
    for (final link in links)
      if (!LinkTypes.isDependentTextLink(link.connectionType) ||
          titles.contains(link.path2))
        link,
  ];
}
