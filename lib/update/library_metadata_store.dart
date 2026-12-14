import 'dart:convert';
import 'dart:io';

import 'signature/library_metadata.dart';

/// נתיב משתמש קבוע, משותף למסייעים ולאפליקציה גם בהתקנה ניידת.
File libraryMetadataStateFile({
  String? platform,
  Map<String, String>? environment,
}) {
  final os = platform ?? Platform.operatingSystem;
  final env = environment ?? Platform.environment;
  String absoluteHome() {
    final home = env['HOME'];
    if (home == null || !home.startsWith('/')) {
      throw StateError(
        'an absolute HOME is required for library metadata state',
      );
    }
    return home.replaceFirst(RegExp(r'/+$'), '');
  }

  switch (os) {
    case 'windows':
      final appData = env['APPDATA'];
      if (appData == null ||
          !(RegExp(r'^[A-Za-z]:[\\/]').hasMatch(appData) ||
              RegExp(r'^\\\\[^\\/]+[\\/][^\\/]+').hasMatch(appData))) {
        throw StateError(
          'an absolute APPDATA is required for library metadata state',
        );
      }
      return File(
        '${appData.replaceFirst(RegExp(r'[\\/]+$'), '')}\\otzaria\\library_metadata_state.json',
      );
    case 'macos':
      return File(
        '${absoluteHome()}/Library/Application Support/otzaria/library_metadata_state.json',
      );
    case 'linux':
      final xdg = env['XDG_DATA_HOME'];
      final data = xdg != null && xdg.startsWith('/')
          ? xdg.replaceFirst(RegExp(r'/+$'), '')
          : '${absoluteHome()}/.local/share';
      return File('$data/otzaria/library_metadata_state.json');
    default:
      throw UnsupportedError(
        'library metadata state has no desktop path for $os',
      );
  }
}

/// מצב אימות מקומי לכל זוג תוכנה וספרייה, משותף לאפליקציה ולמאמת העצמאי.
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
    } on FileSystemException catch (error) {
      if (error.osError?.errorCode == 2 || error.osError?.errorCode == 3) {
        return <String, Object?>{};
      }
      rethrow;
    }
    throw const FormatException('invalid library metadata state');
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

  static LibraryMetadataState? _record(Map<String, Object?> all, String key) {
    if (!all.containsKey(key)) return null;
    final state = LibraryMetadataState.tryFromJson(all[key]);
    if (state == null) {
      throw FormatException('invalid library metadata state for $key');
    }
    return state;
  }

  static LibraryMetadataState? _forScope(
    Map<String, Object?> all,
    String appTag,
    String libraryTag,
  ) {
    final key = libraryMetadataScopeKey(appTag, libraryTag);
    final scoped = _record(all, key);
    final legacy = _record(all, appTag);
    if (scoped == null) return legacy;
    if (legacy == null) return scoped;
    return scoped.sequence >= legacy.sequence
        ? _advance(key, legacy, scoped)
        : _advance(key, scoped, legacy);
  }

  Future<LibraryMetadataState?> read(
    String appTag, {
    required String libraryTag,
  }) async => _forScope(await _readAll(file), appTag, libraryTag);

  Future<void> write(
    String appTag,
    LibraryMetadataState state, {
    required String libraryTag,
  }) => _locked((target) async {
    final key = libraryMetadataScopeKey(appTag, libraryTag);
    final all = await _readAll(target);
    final stored = _forScope(all, appTag, libraryTag);
    final next = _advance(key, stored, state);
    if (next == _record(all, key)) return;
    all[key] = next.toJson();
    await _replace(target, all);
  });

  /// האימות מול הרצף האחרון והשמירה נעשים באותה עסקה.
  Future<LibraryMetadataVerdict> accept(
    String appTag,
    LibraryMetadataVerdict Function(LibraryMetadataState? stored) verify, {
    required String libraryTag,
  }) => _locked((target) async {
    final key = libraryMetadataScopeKey(appTag, libraryTag);
    final all = await _readAll(target);
    final stored = _forScope(all, appTag, libraryTag);
    final verdict = verify(stored);
    final state = verdict.state;
    if (state != null && state != _record(all, key)) {
      all[key] = _advance(key, stored, state).toJson();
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
