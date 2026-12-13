import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/find_ref/repository/attached_find_ref_worker.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';

/// כתובת שורה: `heRef` או נתיב הכותרות.
typedef LineRefRequest = ({int bookId, int lineIndex, bool heRef});

typedef _BatchTarget = ({
  String path,
  bool immutable,
  String version,
  int generation,
});

/// כתובות שורות ממסד מצורף, ב-[AttachedFindRefWorker] ולא על ה-UI. בקשות מאותו
/// סבב (כל המפרשים שנבנו באותו פריים) נשלחות כעבודה אחת לכל מסד.
class AttachedLineRefReader {
  AttachedLineRefReader._();

  static final Map<_BatchTarget, List<(LineRefRequest, Completer<String?>)>>
  _pending = {};

  @visibleForTesting
  static int workerRuns = 0;

  static Future<String?> readForSlug(
    String slug,
    LineRefRequest request,
  ) async {
    final worker = AttachedFindRefWorker.instance;
    final generation = worker.generation;
    await AttachedLibraryRegistry.startupGate();
    await AttachedLibraryRegistry.waitForPortablePaths();
    if (generation != worker.generation) return null;
    final library = AttachedLibraryRegistry.instance.libraryFor(slug);
    return library == null ? null : await read(library, request);
  }

  @visibleForTesting
  static Future<String?> read(AttachedLibrary library, LineRefRequest request) {
    final fingerprint = library.fingerprint;
    final target = (
      path: library.path,
      immutable: library.immutable,
      version: fingerprint == null
          ? ''
          : '${fingerprint.size}:${fingerprint.modifiedMs}',
      generation: AttachedFindRefWorker.instance.generation,
    );
    final completer = Completer<String?>();
    if (_pending.isEmpty) scheduleMicrotask(_flush);
    (_pending[target] ??= []).add((request, completer));
    return completer.future;
  }

  static void _flush() {
    final batches = Map.of(_pending);
    _pending.clear();
    batches.forEach((target, batch) => unawaited(_runBatch(target, batch)));
  }

  static Future<void> _runBatch(
    _BatchTarget target,
    List<(LineRefRequest, Completer<String?>)> batch,
  ) async {
    final worker = AttachedFindRefWorker.instance;
    if (target.generation != worker.generation) {
      for (final (_, completer) in batch) {
        completer.complete(null);
      }
      return;
    }
    try {
      workerRuns++;
      final results = await worker.run(
        target.path,
        immutable: target.immutable,
        version: target.version,
        calls: batch.length,
        job: _lineRefsJob([for (final (request, _) in batch) request]),
      );
      for (var i = 0; i < batch.length; i++) {
        batch[i].$2.complete(results[i]);
      }
    } catch (error, stackTrace) {
      for (final (_, completer) in batch) {
        completer.completeError(error, stackTrace);
      }
    }
  }
}

// פונקציה סטטית: סגירה בתוך _runBatch הייתה לוכדת את ה-Completer-ים, שאינם נשלחים.
AttachedDbJob<List<String?>> _lineRefsJob(List<LineRefRequest> requests) =>
    (repository) async {
      final results = <String?>[];
      for (final request in requests) {
        results.add(await _readOne(repository, request));
      }
      return results;
    };

/// בקשה שנכשלה (שורה חסרה, סכמה ישנה) מחזירה null בלי לפגוע באחרות.
Future<String?> _readOne(
  SeforimRepository repository,
  LineRefRequest request,
) async {
  try {
    return request.heRef
        ? await repository.getLineHeRef(request.bookId, request.lineIndex)
        : await repository.getLineBreadcrumb(request.bookId, request.lineIndex);
  } catch (_) {
    return null;
  }
}
