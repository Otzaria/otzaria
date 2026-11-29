import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, setEquals;
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_probe.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:path/path.dart' as p;

typedef _PathSettings = ({String? libraries, String? folders});

/// מעביר נתיבי מסדים ותיקיות כיחידה שניתנת להשלמה אחרי כשל בכתיבה.
class AttachedLibraryPortability {
  AttachedLibraryPortability({
    Future<bool> Function(String)? pathExists,
    this.ioTimeout = const Duration(seconds: 15),
  }) : _pathExists = pathExists ?? _exists;

  static AttachedLibraryPortability instance = AttachedLibraryPortability();
  static const journalKey = 'attached-libraries-portable-migration';

  final Future<bool> Function(String) _pathExists;
  final Duration ioTimeout;
  _PortableMove? _unrecordedMove;
  bool _needsPublication = false;
  final _redirectedPaths = <String, String>{};
  final _redirectedLibraries = <(String, String, DateTime), String>{};

  static Future<bool> _exists(String path) async =>
      await FileSystemEntity.type(path) != FileSystemEntityType.notFound;

  /// בזמן ההעברה אין לפתוח נתיב ישן או לפרש קטלוג מושהה כרשימה ריקה.
  bool get hasPending =>
      _unrecordedMove != null ||
      _needsPublication ||
      Settings.isInitialized &&
          (Settings.getValue<String>(journalKey)?.isNotEmpty ?? false);

  /// שומר רק את המעבר; בדיקת קבצים וזהות המסדים נדחית עד חשיפת החלון.
  Future<void> recordMove(String oldRoot, String newRoot) async {
    if (_paths(oldRoot).equals(oldRoot, newRoot)) return;
    final saved = _readSettings();
    if (!hasPending &&
        [saved.libraries, saved.folders].every(
          (value) => value == null || value.isEmpty || value.trim() == '[]',
        )) {
      return;
    }
    _unrecordedMove = _PortableMove(
      _unrecordedMove?.oldRoot ?? oldRoot,
      newRoot,
    );
    await _persistUnrecordedMove();
  }

  Future<void> _persistUnrecordedMove() async {
    final move = _unrecordedMove;
    if (move == null) return;
    final saved = _readMove();
    await _writeMove(saved?.withDestination(move.newRoot) ?? move);
    _unrecordedMove = null;
  }

  /// מופעל בתוך תור הכתיבה, אחרי שער החשיפה ולפני צילום רשימות לסריקה.
  Future<void> recover({
    required Future<AttachedLibraryProbeResult> Function(String) probe,
    required void Function() publish,
  }) async {
    if (!hasPending) return;
    _needsPublication = true;
    await _persistUnrecordedMove();
    var move = _readMove();
    while (move != null) {
      if (move.before == null) {
        final before = _readSettings();
        final after = await _prepare(before, move, probe);
        move = move.prepared(before, after);
        await _writeMove(move);
      }
      final before = move.before!;
      final after = move.after!;
      _checkCurrent(before, after);
      if (_readSettings().libraries != after.libraries) {
        await Settings.setValue<String?>(
          SettingsRepository.keyAttachedLibraries,
          after.libraries,
        );
      }
      _checkCurrent(before, after);
      if (_readSettings().folders != after.folders) {
        await Settings.setValue<String?>(
          SettingsRepository.keyAttachedLibraryFolders,
          after.folders,
        );
      }
      if (_readSettings() != after) {
        throw StateError('Attached library paths changed during relocation');
      }
      _rememberPaths(before, after);
      final next = move.nextRoot;
      move = next == null ? null : _PortableMove(move.newRoot, next);
      await _writeMove(move);
    }
    // גם כתיבת journal שהצליחה ואז זרקה משאירה את הקוראים מושהים עד לפרסום.
    publish();
    _needsPublication = false;
  }

  /// מנתב בחירה שנשלחה לתור לפני ההעברה אל הנתיב שנשמר עבורה.
  String redirectedPath(String path) => _redirectedPaths[path] ?? path;

  /// מזהה את הרשומה שעברה, גם אם הנתיב הישן צורף מאז כמסד אחר.
  String? redirectedLibraryPath(AttachedLibrary selected) =>
      _redirectedLibraries[(selected.path, selected.slug, selected.addedAt)];

  void _rememberPaths(_PathSettings before, _PathSettings after) {
    void remember(dynamic oldPath, dynamic newPath) {
      if (oldPath is! String || newPath is! String || oldPath == newPath) return;
      _redirectedPaths.updateAll(
        (_, target) => target == oldPath ? newPath : target,
      );
      _redirectedPaths[oldPath] = newPath;
      _redirectedPaths.removeWhere((path, target) => path == target);
    }

    final oldEntries = _list(before.libraries);
    final newEntries = _list(after.libraries);
    for (var i = 0; i < oldEntries.length && i < newEntries.length; i++) {
      final oldEntry = oldEntries[i];
      final newEntry = newEntries[i];
      if (oldEntry is Map && newEntry is Map) {
        final oldPath = oldEntry['path'];
        final newPath = newEntry['path'];
        remember(oldPath, newPath);
        if (oldPath is! String || newPath is! String || oldPath == newPath) {
          continue;
        }
        final slug = oldEntry['slug'];
        final rawAddedAt = oldEntry['addedAt'];
        if (slug is! String || rawAddedAt != null && rawAddedAt is! String) {
          continue;
        }
        final addedAt = DateTime.tryParse(rawAddedAt as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0);
        _redirectedLibraries.updateAll(
          (key, target) =>
              key.$2 == slug && key.$3 == addedAt && target == oldPath
              ? newPath
              : target,
        );
        _redirectedLibraries[(oldPath, slug, addedAt)] = newPath;
      }
    }
    final oldFolders = _list(before.folders);
    final newFolders = _list(after.folders);
    for (var i = 0; i < oldFolders.length && i < newFolders.length; i++) {
      remember(oldFolders[i], newFolders[i]);
    }
  }

  static _PathSettings _readSettings() => (
    libraries: Settings.getValue<String>(
      SettingsRepository.keyAttachedLibraries,
    ),
    folders: Settings.getValue<String>(
      SettingsRepository.keyAttachedLibraryFolders,
    ),
  );

  static void _checkCurrent(_PathSettings before, _PathSettings after) {
    final current = _readSettings();
    if ((current.libraries != before.libraries &&
            current.libraries != after.libraries) ||
        (current.folders != before.folders && current.folders != after.folders)) {
      throw StateError('Attached library paths changed outside relocation');
    }
  }

  static _PortableMove? _readMove() {
    final raw = Settings.getValue<String>(journalKey);
    return raw == null || raw.isEmpty
        ? null
        : _PortableMove.fromJson(jsonDecode(raw));
  }

  static Future<void> _writeMove(_PortableMove? move) =>
      Settings.setValue<String?>(
        journalKey,
        move == null ? null : jsonEncode(move.toJson()),
      );

  Future<_PathSettings> _prepare(
    _PathSettings saved,
    _PortableMove move,
    Future<AttachedLibraryProbeResult> Function(String) probe,
  ) async {
    final entries = _list(saved.libraries);
    final folders = _list(saved.folders);
    final rewritten = [...entries];
    final rewrittenFolders = [...folders];
    var librariesChanged = false;
    var foldersChanged = false;

    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      if (entry is! Map) continue;
      final path = entry['path'];
      final origin = entry['origin'];
      final movedPath = path is String ? _underRoot(path, move) : path;
      final movedOrigin = origin is String && origin.startsWith('folder:')
          ? 'folder:${_underRoot(origin.substring(7), move)}'
          : origin;
      if (movedPath != path || movedOrigin != origin) {
        rewritten[i] = {
          ...entry,
          if (movedPath != path) 'path': movedPath,
          if (movedOrigin != origin) 'origin': movedOrigin,
        };
        librariesChanged = true;
      }
    }
    for (var i = 0; i < folders.length; i++) {
      if (folders[i] case final String folder) {
        final moved = _underRoot(folder, move);
        if (moved != folder) {
          rewrittenFolders[i] = moved;
          foldersChanged = true;
        }
      }
    }

    final candidates = <int, (String, bool)>{};
    final models = <int, AttachedLibrary>{};
    for (var i = 0; i < entries.length; i++) {
      final raw = entries[i];
      if (raw is! Map) continue;
      final AttachedLibrary library;
      try {
        library = AttachedLibrary.fromJson(Map<String, dynamic>.from(raw));
      } catch (error) {
        debugPrint('[AttachedLibraryPortability] invalid entry: $error');
        continue;
      }
      models[i] = library;
      if (library.fingerprint == null ||
          _underRoot(library.path, move) != library.path) {
        continue;
      }
      final candidate = await _candidate(library.path, move);
      if (candidate == null ||
          rewritten.any(
            (other) =>
                other is Map &&
                other['path'] is String &&
                p.windows.equals(other['path'] as String, candidate),
          )) {
        continue;
      }
      try {
        final result = await probe(candidate).timeout(ioTimeout);
        if (result.isOk &&
            result.slug == library.slug &&
            result.fingerprint == library.fingerprint &&
            result.bookCount == library.bookCount &&
            setEquals(result.capabilities, library.capabilities) &&
            (!library.rootFolderProbed ||
                result.rootFolder == library.rootFolder) &&
            (!library.updateSourceProbed ||
                result.updateSource == library.updateSource)) {
          candidates[i] = (candidate, result.immutable);
        }
      } catch (error) {
        debugPrint('[AttachedLibraryPortability] probe $candidate: $error');
      }
    }

    final movedFolders = <String, String>{};
    for (var i = 0; i < folders.length; i++) {
      final folder = folders[i];
      if (folder is! String || rewrittenFolders[i] != folder) continue;
      final members = [
        for (var j = 0; j < entries.length; j++)
          if (entries[j] case {'origin': final String origin})
            if (origin.startsWith('folder:') &&
                p.windows.equals(origin.substring(7), folder))
              j,
      ];
      if (members.isEmpty ||
          members.any((index) => !candidates.containsKey(index))) {
        continue;
      }
      final candidate = await _candidate(folder, move);
      if (candidate == null ||
          rewrittenFolders.whereType<String>().any(
            (other) => p.windows.equals(other, candidate),
          ) ||
          members.any(
            (index) => !p.windows.equals(
              p.windows.dirname(candidates[index]!.$1),
              candidate,
            ),
          )) {
        continue;
      }
      movedFolders[folder] = candidate;
      rewrittenFolders[i] = candidate;
      foldersChanged = true;
    }

    for (final MapEntry(key: index, value: (path, immutable))
        in candidates.entries) {
      final library = models[index]!;
      final folder = movedFolders.entries
          .where(
            (entry) =>
                library.folderPath != null &&
                p.windows.equals(entry.key, library.folderPath!),
          )
          .firstOrNull
          ?.value;
      if (library.folderPath != null && folder == null) continue;
      rewritten[index] = {
        ...rewritten[index] as Map,
        'path': path,
        if (folder != null) 'origin': 'folder:$folder',
        if (immutable != library.immutable) 'immutable': immutable,
      };
      librariesChanged = true;
    }
    return (
      libraries: librariesChanged ? jsonEncode(rewritten) : saved.libraries,
      folders: foldersChanged ? jsonEncode(rewrittenFolders) : saved.folders,
    );
  }

  Future<String?> _candidate(String path, _PortableMove move) async {
    final oldDrive = p.windows.rootPrefix(move.oldRoot);
    final newDrive = p.windows.rootPrefix(move.newRoot);
    if (oldDrive.length != 3 ||
        newDrive.length != 3 ||
        p.windows.equals(oldDrive, newDrive) ||
        !p.windows.equals(oldDrive, p.windows.rootPrefix(path))) {
      return null;
    }
    final candidate = newDrive + path.substring(oldDrive.length);
    try {
      return await _pathExists(candidate).timeout(ioTimeout) &&
              !await _pathExists(path).timeout(ioTimeout)
          ? candidate
          : null;
    } catch (error) {
      debugPrint('[AttachedLibraryPortability] check $path: $error');
      return null;
    }
  }

  static List<dynamic> _list(String? raw) {
    if (raw == null || raw.isEmpty) return [];
    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      throw const FormatException('Attached library paths are not a list');
    }
    return decoded;
  }

  static p.Context _paths(String root) =>
      p.windows.rootPrefix(root).length > 1 ? p.windows : p.posix;

  static String _underRoot(String path, _PortableMove move) {
    final paths = _paths(move.oldRoot);
    if (paths.equals(path, move.oldRoot)) return move.newRoot;
    if (!paths.isWithin(move.oldRoot, path)) return path;
    return paths.join(move.newRoot, paths.relative(path, from: move.oldRoot));
  }
}

class _PortableMove {
  const _PortableMove(
    this.oldRoot,
    this.newRoot, {
    this.nextRoot,
    this.before,
    this.after,
  });

  final String oldRoot;
  final String newRoot;
  final String? nextRoot;
  final _PathSettings? before;
  final _PathSettings? after;

  factory _PortableMove.fromJson(dynamic value) {
    if (value case {
      'version': 1,
      'oldRoot': final String oldRoot,
      'newRoot': final String newRoot,
    }) {
      final next = value['nextRoot'];
      if (next != null && next is! String) {
        throw const FormatException('Invalid next portable root');
      }
      final before = value['before'];
      final after = value['after'];
      if (before == null && after == null) {
        return _PortableMove(oldRoot, newRoot, nextRoot: next as String?);
      }
      if (before case [final String? libraries, final String? folders]) {
        if (after case [final String? nextLibraries, final String? nextFolders]) {
          return _PortableMove(
            oldRoot,
            newRoot,
            nextRoot: next as String?,
            before: (libraries: libraries, folders: folders),
            after: (libraries: nextLibraries, folders: nextFolders),
          );
        }
      }
    }
    throw const FormatException('Invalid portable library migration journal');
  }

  _PortableMove withDestination(String destination) => before == null
      ? _PortableMove(oldRoot, destination)
      : _PortableMove(
          oldRoot,
          newRoot,
          nextRoot: destination == newRoot ? null : destination,
          before: before,
          after: after,
        );

  _PortableMove prepared(_PathSettings saved, _PathSettings moved) =>
      _PortableMove(
        oldRoot,
        newRoot,
        nextRoot: nextRoot,
        before: saved,
        after: moved,
      );

  Map<String, dynamic> toJson() => {
    'version': 1,
    'oldRoot': oldRoot,
    'newRoot': newRoot,
    if (nextRoot != null) 'nextRoot': nextRoot,
    if (before != null) 'before': [before!.libraries, before!.folders],
    if (after != null) 'after': [after!.libraries, after!.folders],
  };
}
