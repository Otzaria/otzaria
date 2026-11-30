import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, mapEquals, setEquals;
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
  static const journalKey =
      SettingsRepository.keyAttachedLibraryPortableMigration;
  static const _rootPrefix = 'root:';
  static const _relocatedFields = [
    'path',
    'origin',
    'immutable',
    'status',
    'problem',
  ];

  final Future<bool> Function(String) _pathExists;
  final Duration ioTimeout;
  _PortableMove? _unrecordedMove;
  bool _needsPublication = false;
  (AttachedLibrary, AttachedLibrary)? _pendingFileRelocation;
  final _redirectedPaths = <String, String>{};
  final _redirectedLibraries = <(String, String, DateTime), String>{};

  static Future<bool> _exists(String path) async =>
      await FileSystemEntity.type(path) != FileSystemEntityType.notFound;

  /// בזמן ההעברה אין לפתוח נתיב ישן או לפרש קטלוג מושהה כרשימה ריקה.
  bool get hasPending =>
      _unrecordedMove != null || _needsPublication || _isPending(_savedState);

  static String? get _savedState =>
      Settings.isInitialized ? Settings.getValue<String>(journalKey) : null;

  static bool _isPending(String? state) =>
      state != null && state.isNotEmpty && !state.startsWith(_rootPrefix);

  /// שורשים שנדרשים לשכתוב נתיבי ההפעלה לפני השלמת העברת המסדים.
  Iterable<String> get knownRoots sync* {
    final settled = _settledRoot(_savedState);
    if (settled != null) yield settled;
    final move = _readMove();
    if (move != null) yield* move.roots;
  }

  static String? _settledRoot(String? state) =>
      state != null && state.startsWith(_rootPrefix)
      ? state.substring(_rootPrefix.length)
      : null;

  /// שומר רק את המעבר; בדיקת קבצים וזהות המסדים נדחית עד חשיפת החלון.
  Future<void> recordMove(String? markerRoot, String newRoot) async {
    final state = _savedState;
    final saved = _readMove();
    final destination =
        saved?.nextRoot ?? saved?.newRoot ?? _settledRoot(state) ?? markerRoot;
    if (destination == null ||
        _paths(destination).equals(destination, newRoot)) {
      if (_unrecordedMove != null) {
        await _persistUnrecordedMove();
      } else if (state == null || state.isEmpty) {
        _unrecordedMove = _PortableMove(newRoot, newRoot);
        await _settle(newRoot);
        _unrecordedMove = null;
      }
      return;
    }
    _unrecordedMove = _PortableMove(
      _unrecordedMove?.oldRoot ?? destination,
      newRoot,
      intermediateRoots:
          {
              ...?_unrecordedMove?.intermediateRoots,
              ?markerRoot,
            }
            ..remove(destination)
            ..remove(newRoot),
    );
    await _persistUnrecordedMove();
  }

  Future<void> _persistUnrecordedMove() async {
    final move = _unrecordedMove;
    if (move == null) return;
    final saved = _readMove();
    await _writeMove(
      saved?.withDestination(move.newRoot, move.intermediateRoots) ?? move,
    );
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
    await Settings.flush();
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
      var current = _readSettings();
      if (move.explicitFolder &&
          !await _verifyFolderRelocation(before, after, probe)) {
        move = await _reconcile(move, _readSettings(), before, after);
        continue;
      }
      current = _readSettings();
      if (!_canApply(current, before, after)) {
        move = await _reconcile(move, current, before, after);
        continue;
      }
      if (current.libraries != after.libraries) {
        await _saveLibraries(after.libraries);
      }
      final updated = _readSettings();
      if (!_canApply(updated, before, after)) continue;
      if (updated.folders != after.folders) {
        await _saveFolders(after.folders);
      }
      if (_readSettings() != after) {
        throw StateError('Attached library paths changed during relocation');
      }

      await Settings.flush();
      _rememberPaths(before, after);
      final next = move.nextRoot;
      if (next == null) {
        await _settle(move.newRoot);
        break;
      }
      move = move.unpreparedBetween(move.newRoot, next);
      await _writeMove(move);
    }
    // גם כתיבה שהצליחה ואז זרקה משאירה את הקוראים מושהים עד לפרסום.
    _rememberFileRelocation();
    publish();
    _pendingFileRelocation = null;
    _needsPublication = false;
  }


  /// מפסיק פרסום ופתיחת מסדים עוד לפני סגירת החיבורים לתיקייה הישנה.
  void deferFolderRelocation() {
    if (hasPending) {
      throw StateError('An attached library relocation is already pending');
    }
    _needsPublication = true;
  }

  /// הזוג נכתב תחילה ליומן הקיים; recover מפרסם רק אחרי שתי הכתיבות ו-flush.
  Future<void> persistFolderRelocation({
    required String currentRoot,
    required ({String? libraries, String? folders}) before,
    required ({String? libraries, String? folders}) after,
  }) async {
    if (!_needsPublication ||
        _unrecordedMove != null ||
        _readMove() != null ||
        _readSettings() != before) {
      throw StateError('Attached folder changed before saving');
    }
    final root = _settledRoot(_savedState) ?? currentRoot;
    await _writeMove(
      _PortableMove(
        root,
        root,
        before: before,
        after: after,
        explicitFolder: true,
      ),
    );
  }

  /// גם חזרה לאחר עצירת התהליך מאמתת את כל המסדים, ולא רק את שם התיקייה.
  Future<bool> _verifyFolderRelocation(
    _PathSettings before,
    _PathSettings after,
    Future<AttachedLibraryProbeResult> Function(String) probe,
  ) async {
    try {
      final oldFolders = _list(before.folders);
      final newFolders = _list(after.folders);
      if (oldFolders.length != newFolders.length) return false;
      final changed = [
        for (var index = 0; index < oldFolders.length; index++)
          if (oldFolders[index] != newFolders[index]) index,
      ];
      if (changed.length != 1) return false;
      final oldFolder = oldFolders[changed.single];
      final newFolder = newFolders[changed.single];
      if (oldFolder is! String ||
          newFolder is! String ||
          !p.isAbsolute(oldFolder) ||
          !p.isAbsolute(newFolder) ||
          p.equals(oldFolder, newFolder) ||
          await _pathExists(oldFolder).timeout(ioTimeout)) {
        return false;
      }
      final oldEntries = _list(before.libraries);
      final newEntries = _list(after.libraries);
      if (oldEntries.length != newEntries.length) return false;
      final members = <(AttachedLibrary, AttachedLibrary)>[];
      for (var index = 0; index < oldEntries.length; index++) {
        final previous = AttachedLibrary.fromJson(
          Map<String, dynamic>.from(oldEntries[index] as Map),
        );
        if (previous.folderPath == null ||
            !p.equals(previous.folderPath!, oldFolder)) {
          continue;
        }
        final next = AttachedLibrary.fromJson(
          Map<String, dynamic>.from(newEntries[index] as Map),
        );
        if (previous.mode != AttachedLibraryMode.link ||
            previous.fingerprint == null ||
            !p.equals(p.dirname(previous.path), oldFolder) ||
            next.folderPath == null ||
            !p.equals(next.folderPath!, newFolder) ||
            !p.equals(
              next.path,
              p.join(newFolder, p.basename(previous.path)),
            ) ||
            next.slug != previous.slug ||
            next.addedAt != previous.addedAt ||
            next.mode != previous.mode ||
            next.fingerprint != previous.fingerprint) {
          return false;
        }
        members.add((previous, next));
      }
      if (members.isEmpty) return false;
      Future<bool> sameFiles() async {
        final files = await Directory(newFolder)
            .list(followLinks: false)
            .where(
              (entry) =>
                  entry is File &&
                  !p.basename(entry.path).startsWith('.') &&
                  p.extension(entry.path).toLowerCase() == '.db',
            )
            .map((entry) => entry.path)
            .toList()
            .timeout(ioTimeout);
        return files.length == members.length &&
            members.every(
              (pair) => files.any((file) => p.equals(file, pair.$2.path)),
            );
      }

      if (!await sameFiles()) return false;
      for (final (previous, next) in members) {
        final result = await probe(next.path).timeout(ioTimeout);
        if (!result.isOk ||
            result.slug != previous.slug ||
            result.fingerprint != previous.fingerprint ||
            result.bookCount != previous.bookCount ||
            !setEquals(result.capabilities, previous.capabilities) ||
            previous.rootFolderProbed &&
                result.rootFolder != previous.rootFolder ||
            previous.updateSourceProbed &&
                result.updateSource != previous.updateSource) {
          return false;
        }
      }
      // קובץ מוקדם יכול להשתנות בזמן בדיקת מסד אחר.
      for (final (previous, next) in members) {
        final stat = await File(next.path).stat().timeout(ioTimeout);
        if (stat.type != FileSystemEntityType.file ||
            previous.fingerprint!.fileDiffers(
              size: stat.size,
              modifiedMs: stat.modified.millisecondsSinceEpoch,
            )) {
          return false;
        }
      }
      return !await _pathExists(oldFolder).timeout(ioTimeout) &&
          await sameFiles();
    } catch (error) {
      debugPrint('[AttachedLibraryPortability] folder verification: $error');
      return false;
    }
  }

  /// הרשימה נכתבת במפתח יחיד; גם כשל לאחר כתיבה מחייב פרסום חוזר.
  void deferFileRelocation(AttachedLibrary before, AttachedLibrary after) {
    if (hasPending) {
      throw StateError('An attached library relocation is already pending');
    }
    _pendingFileRelocation = (before, after);
    _needsPublication = true;
  }

  void _rememberFileRelocation() {
    final pending = _pendingFileRelocation;
    if (pending == null) return;
    final (before, after) = pending;
    final entries = _list(_readSettings().libraries);
    final originalRemains = entries.whereType<Map>().any(
      (entry) =>
          entry['path'] == before.path &&
          entry['slug'] == before.slug &&
          (DateTime.tryParse(entry['addedAt'] as String? ?? '') ??
                  DateTime.fromMillisecondsSinceEpoch(0)) ==
              before.addedAt,
    );
    if (originalRemains) return;
    // גם יעד שהוסר נשאר alias: בחירה ישנה לא תיפול למסד חדש בנתיב הישן.
    final target = after.copyWith(
      path: redirectedLibraryPath(after) ?? after.path,
    );
    _rememberPaths(
      (libraries: jsonEncode([before.toJson()]), folders: null),
      (libraries: jsonEncode([target.toJson()]), folders: null),
    );
  }

  /// מנתב בחירה שנשלחה לתור לפני ההעברה אל הנתיב שנשמר עבורה.
  String redirectedPath(String path) => _redirectedPaths[path] ?? path;

  /// מזהה את הרשומה שעברה, גם אם הנתיב הישן צורף מאז כמסד אחר.
  String? redirectedLibraryPath(AttachedLibrary selected) =>
      _redirectedLibraries[(selected.path, selected.slug, selected.addedAt)];

  void _rememberPaths(_PathSettings before, _PathSettings after) {
    void remember(dynamic oldPath, dynamic newPath) {
      if (oldPath is! String || newPath is! String || oldPath == newPath) {
        return;
      }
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
        final addedAt =
            DateTime.tryParse(rawAddedAt as String? ?? '') ??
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

  static Future<void> _saveLibraries(String? libraries) =>
      Settings.setValue(SettingsRepository.keyAttachedLibraries, libraries);

  static Future<void> _saveFolders(String? folders) =>
      Settings.setValue(SettingsRepository.keyAttachedLibraryFolders, folders);

  static bool _canApply(
    _PathSettings current,
    _PathSettings before,
    _PathSettings after,
  ) =>
      (current.libraries == before.libraries ||
          current.libraries == after.libraries) &&
      (current.folders == before.folders || current.folders == after.folders);

  /// עריכה מקבילה מבטלת את השדות שהעברנו, כדי להכין מעבר מהזוג העדכני.
  Future<_PortableMove> _reconcile(
    _PortableMove move,
    _PathSettings current,
    _PathSettings before,
    _PathSettings after,
  ) async {
    final libraries = _revertLibraryPaths(
      current.libraries,
      before.libraries,
      after.libraries,
    );
    final folders = _revertFolders(
      current.folders,
      before.folders,
      after.folders,
    );
    if (libraries != current.libraries) await _saveLibraries(libraries);
    if (_readSettings().folders == current.folders &&
        folders != current.folders) {
      await _saveFolders(folders);
    }
    await Settings.flush();
    final next = move.unpreparedBetween(
      move.oldRoot,
      move.nextRoot ?? move.newRoot,
    );
    await _writeMove(next);
    return next;
  }

  static String? _revertLibraryPaths(
    String? current,
    String? before,
    String? after,
  ) {
    if (before == after || current == before) return current;
    if (current == after) return before;
    final original = _list(before);
    final moved = _list(after);
    final entries = _list(current);
    final changes = <String, (Map, Map)>{
      for (var i = 0; i < original.length; i++)
        if (original[i] case final Map previous)
          if (moved[i] case final Map next)
            if (next['path'] case final String path)
              if (_relocatedFields.any(
                (field) => previous[field] != next[field],
              ))
                path: (previous, next),
    };
    var changed = false;
    for (final entry in entries.whereType<Map>()) {
      final change = changes[entry['path']];
      if (change == null) continue;
      final (previous, next) = change;
      if (entry['slug'] != next['slug'] ||
          entry['addedAt'] != next['addedAt'] ||
          !_sameFingerprint(entry['fingerprint'], next['fingerprint']) ||
          entry['origin'] != next['origin']) {
        continue;
      }
      for (final field in _relocatedFields) {
        if (previous[field] == next[field] || entry[field] != next[field]) {
          continue;
        }
        if (previous.containsKey(field)) {
          entry[field] = previous[field];
        } else {
          entry.remove(field);
        }
        changed = true;
      }
    }
    return changed ? jsonEncode(entries) : current;
  }

  static bool _sameFingerprint(Object? first, Object? second) =>
      first == second ||
      first is Map && second is Map && mapEquals(first, second);

  static String? _revertFolders(
    String? current,
    String? before,
    String? after,
  ) {
    if (before == after || current == before) return current;
    if (current == after) return before;
    final original = _list(before);
    final moved = _list(after);
    final folders = _list(current);
    final changed = <String, String>{
      for (var i = 0; i < original.length; i++)
        if (original[i] case final String previous)
          if (moved[i] case final String next)
            if (previous != next &&
                folders.contains(next) &&
                !folders.contains(previous))
              next: previous,
    };
    return changed.isEmpty
        ? current
        : jsonEncode([for (final folder in folders) changed[folder] ?? folder]);
  }

  static _PortableMove? _readMove() {
    final state = _savedState;
    return _isPending(state)
        ? _PortableMove.fromJson(jsonDecode(state!))
        : null;
  }

  static Future<void> _writeMove(_PortableMove move) =>
      _saveState(jsonEncode(move.toJson()));

  static Future<void> _settle(String root) => _saveState(_rootPrefix + root);

  static Future<void> _saveState(String state) async {
    await Settings.setValue(journalKey, state);
    await Settings.flush();
  }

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
    this.intermediateRoots = const {},
    this.before,
    this.after,
    this.explicitFolder = false,
  });

  final String oldRoot;
  final String newRoot;
  final String? nextRoot;
  final Set<String> intermediateRoots;
  final _PathSettings? before;
  final _PathSettings? after;
  final bool explicitFolder;

  Set<String> get roots => {oldRoot, newRoot, ?nextRoot, ...intermediateRoots};

  factory _PortableMove.fromJson(dynamic value) {
    if (value case {
      'version': 1,
      'oldRoot': final String oldRoot,
      'newRoot': final String newRoot,
    }) {
      final explicitFolder = value['explicitFolder'] ?? false;
      if (explicitFolder is! bool || explicitFolder && oldRoot != newRoot) {
        throw const FormatException('Invalid explicit folder relocation');
      }
      final next = value['nextRoot'];
      if (next != null && next is! String) {
        throw const FormatException('Invalid next portable root');
      }
      final intermediateRoots =
          (value['intermediateRoots'] as List?)?.whereType<String>().toSet() ??
          const <String>{};
      final before = value['before'];
      final after = value['after'];
      if (before == null && after == null) {
        if (explicitFolder) {
          throw const FormatException('Missing explicit folder snapshot');
        }
        return _PortableMove(
          oldRoot,
          newRoot,
          nextRoot: next as String?,
          intermediateRoots: intermediateRoots,
        );
      }
      if (before case [final String? libraries, final String? folders]) {
        if (after case [
          final String? nextLibraries,
          final String? nextFolders,
        ]) {
          return _PortableMove(
            oldRoot,
            newRoot,
            nextRoot: next as String?,
            intermediateRoots: intermediateRoots,
            before: (libraries: libraries, folders: folders),
            after: (libraries: nextLibraries, folders: nextFolders),
            explicitFolder: explicitFolder,
          );
        }
      }
    }
    throw const FormatException('Invalid portable library migration journal');
  }

  _PortableMove withDestination(
    String destination,
    Set<String> additionalRoots,
  ) {
    final known = {...roots, ...additionalRoots}
      ..remove(oldRoot)
      ..remove(destination);
    if (before == null) {
      return _PortableMove(oldRoot, destination, intermediateRoots: known);
    }
    return _PortableMove(
      oldRoot,
      newRoot,
      nextRoot: destination == newRoot ? null : destination,
      intermediateRoots: known..remove(newRoot),
      before: before,
      after: after,
      explicitFolder: explicitFolder,
    );
  }

  _PortableMove unpreparedBetween(String source, String destination) =>
      _PortableMove(
        source,
        destination,
        intermediateRoots: roots
          ..remove(source)
          ..remove(destination),
      );

  _PortableMove prepared(_PathSettings saved, _PathSettings moved) =>
      _PortableMove(
        oldRoot,
        newRoot,
        nextRoot: nextRoot,
        intermediateRoots: intermediateRoots,
        before: saved,
        after: moved,
        explicitFolder: explicitFolder,
      );

  Map<String, dynamic> toJson() => {
    'version': 1,
    'oldRoot': oldRoot,
    'newRoot': newRoot,
    if (explicitFolder) 'explicitFolder': true,
    if (nextRoot != null) 'nextRoot': nextRoot,
    if (intermediateRoots.isNotEmpty)
      'intermediateRoots': intermediateRoots.toList(),
    if (before != null) 'before': [before!.libraries, before!.folders],
    if (after != null) 'after': [after!.libraries, after!.folders],
  };
}
