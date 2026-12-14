import 'dart:convert';
import 'dart:io';

import 'signature/library_metadata.dart';

/// מצב אימות מקומי לכל גרסת תוכנה, משותף לאפליקציה ולמאמת העצמאי.
class LibraryMetadataStateStore {
  LibraryMetadataStateStore(this.file);

  final File file;
  static final _queues = <String, Future<void>>{};

  /// נקודת עצירה לבדיקת התאוששות לפני ההחלפה האטומית.
  Future<void> Function()? beforeRename;

  Future<Map<String, Object?>> _readAll(File source) async {
    try {
      await _rejectLink(source);
      final decoded = jsonDecode(await source.readAsString());
      if (decoded is Map &&
          decoded['schemaVersion'] == 1 &&
          decoded['releases'] is Map) {
        return Map<String, Object?>.from(decoded['releases'] as Map);
      }
    } on FormatException {
      // קובץ פגום אינו מבטל את רצפת הרצף המובנית.
    } on FileSystemException catch (error) {
      if (error.osError?.errorCode != 2 && error.osError?.errorCode != 3) {
        rethrow;
      }
    }
    return <String, Object?>{};
  }

  static Future<void> _rejectLink(File target) async {
    if (await FileSystemEntity.type(target.path, followLinks: false) ==
        FileSystemEntityType.link) {
      throw FileSystemException(
        'library metadata state must not be a symbolic link',
        target.path,
      );
    }
  }

  Future<LibraryMetadataState?> read(String appTag) async =>
      LibraryMetadataState.tryFromJson((await _readAll(file))[appTag]);

  Future<void> write(String appTag, LibraryMetadataState state) =>
      _locked((target) async {
        final all = await _readAll(target);
        final stored = LibraryMetadataState.tryFromJson(all[appTag]);
        final next = _advance(appTag, stored, state);
        if (next == stored) return;
        all[appTag] = next.toJson();
        await _replace(target, all);
      });

  /// האימות מול הרצף האחרון והשמירה נעשים באותה עסקה.
  Future<LibraryMetadataVerdict> accept(
    String appTag,
    LibraryMetadataVerdict Function(LibraryMetadataState? stored) verify,
  ) => _locked((target) async {
    final all = await _readAll(target);
    final stored = LibraryMetadataState.tryFromJson(all[appTag]);
    final verdict = verify(stored);
    final state = verdict.state;
    if (state != null && state != stored) {
      all[appTag] = _advance(appTag, stored, state).toJson();
      await _replace(target, all);
    }
    return verdict;
  });

  static LibraryMetadataState _advance(
    String appTag,
    LibraryMetadataState? stored,
    LibraryMetadataState state,
  ) {
    if (stored == null) return state;
    if (state.sequence < stored.sequence) {
      throw StateError('refusing to lower the stored sequence of $appTag');
    }
    if (state.sequence == stored.sequence &&
        (state.documentDigest != stored.documentDigest ||
            state.contentDigest != stored.contentDigest ||
            state.notAfter != stored.notAfter)) {
      throw StateError(
        'refusing a different document with the stored sequence of $appTag',
      );
    }
    return LibraryMetadataState(
      sequence: state.sequence,
      documentDigest: state.documentDigest,
      contentDigest: state.contentDigest,
      notAfter: state.notAfter,
      highWaterIssuedAt:
          stored.highWaterIssuedAt.compareTo(state.highWaterIssuedAt) > 0
          ? stored.highWaterIssuedAt
          : state.highWaterIssuedAt,
    );
  }

  Future<T> _locked<T>(Future<T> Function(File target) action) async {
    await file.parent.create(recursive: true);
    final parent = await file.parent.resolveSymbolicLinks();
    final name = file.absolute.uri.normalizePath().pathSegments.last;
    final target = File('$parent${Platform.pathSeparator}$name');
    await _rejectLink(target);
    final key = target.path;
    // נעילות POSIX משותפות לתהליך; התור משותף לכל המופעים באותו isolate.
    final previous = _queues[key] ?? Future<void>.value();
    final pending = previous.then((_) async {
      final lock = await File('$key.lock').open(mode: FileMode.append);
      try {
        await lock.lock(FileLock.blockingExclusive, 0, 1);
        return await action(target);
      } finally {
        await lock.close();
      }
    });
    final tail = pending.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _queues[key] = tail;
    try {
      return await pending;
    } finally {
      if (identical(_queues[key], tail)) _queues.remove(key);
    }
  }

  Future<void> _replace(File target, Map<String, Object?> releases) async {
    final temporaryDir = await target.parent.createTemp('.library-metadata-');
    final temporary = File('${temporaryDir.path}/state.tmp');
    try {
      await temporary.writeAsString(
        '${jsonEncode({'schemaVersion': 1, 'releases': releases})}\n',
        flush: true,
      );
      await beforeRename?.call();
      await _rejectLink(target);
      await temporary.rename(target.path);
    } finally {
      await temporaryDir.delete(recursive: true);
    }
  }
}
