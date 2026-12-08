import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:otzaria/update/signature/library_metadata.dart';

/// Persists [LibraryMetadataState] per application release tag in one small JSON file (the same
/// layout as the Python verifier's `--state`). The state never travels with a download.
///
/// A missing or damaged file means "nothing seen yet": the built-in sequence floor still applies.
/// A write never lowers a stored sequence, whatever the caller does.
class LibraryMetadataStateStore {
  LibraryMetadataStateStore(this.file);

  final File file;
  Future<void> _queue = Future<void>.value();

  Future<Map<String, Object?>> _readAll() async {
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map &&
          decoded['schemaVersion'] == 1 &&
          decoded['releases'] is Map) {
        return Map<String, Object?>.from(decoded['releases'] as Map);
      }
    } on Object {
      // missing or damaged: treated as empty
    }
    return <String, Object?>{};
  }

  Future<LibraryMetadataState?> read(String appTag) async =>
      LibraryMetadataState.tryFromJson((await _readAll())[appTag]);

  /// Runs between writing the temporary file and renaming it: tests use it to simulate a crash.
  @visibleForTesting
  Future<void> Function()? beforeRename;

  /// The read-modify-write is serialised inside the process by a queue and across processes by an
  /// exclusive lock on a sibling file. The state is replaced atomically (temporary file, flush, rename), so a
  /// crash leaves the old state or the new one, never a torn file.
  Future<void> write(String appTag, LibraryMetadataState state) {
    final next = _queue.then((_) => _writeLocked(appTag, state));
    _queue = next.catchError((Object _) {});
    return next;
  }

  Future<void> _writeLocked(String appTag, LibraryMetadataState state) async {
    await file.parent.create(recursive: true);
    final lock = await File('${file.path}.lock').open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.blockingExclusive);
      final all = await _readAll();
      final stored = LibraryMetadataState.tryFromJson(all[appTag]);
      if (stored != null) {
        if (stored.sequence > state.sequence) {
          throw StateError('refusing to lower the stored sequence of $appTag');
        }
        if (stored.sequence == state.sequence &&
            stored.documentDigest != state.documentDigest) {
          throw StateError(
            'refusing a different document with the stored sequence of $appTag',
          );
        }
      }
      all[appTag] = state.toJson();
      final temporary = File('${file.path}.$pid.tmp');
      try {
        await temporary.writeAsString(
          '${jsonEncode({'schemaVersion': 1, 'releases': all})}\n',
          flush: true,
        );
        await beforeRename?.call();
        await temporary.rename(file.path);
      } on Object {
        try {
          if (temporary.existsSync()) temporary.deleteSync();
        } on Object {
          // best effort
        }
        rethrow;
      }
    } finally {
      try {
        await lock.unlock();
      } on Object {
        // closing releases the lock anyway
      }
      await lock.close();
    }
  }
}
