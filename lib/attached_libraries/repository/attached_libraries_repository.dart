import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_book/repository/book_notes_repository.dart';
import 'package:otzaria/divine_names/repository/divine_names_repository.dart';
import 'package:flutter/foundation.dart'
    show ValueNotifier, debugPrint, setEquals, visibleForTesting;
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/models/attached_library_folder_location_result.dart';
import 'package:otzaria/attached_libraries/models/attached_library_location_result.dart';
import 'package:otzaria/attached_libraries/models/official_attached_library.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_probe.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_portability.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_store.dart';
import 'package:otzaria/attached_libraries/repository/update/attached_update_file_swap.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/migration/database/journal_mode.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/utils/file/native_sha256.dart';
import 'package:path/path.dart' as p;

typedef AttachedLibraryProbeFn = Future<AttachedLibraryProbeResult> Function(
  String path,
);

/// The new database did not pass the post-install checks.
class AttachedUpdateVerificationFailed implements Exception {
  const AttachedUpdateVerificationFailed();
}

/// בקשת התקנה לגרסה ישנה מהעותק הקיים.
class AttachedOfficialOlderVersion implements Exception {
  const AttachedOfficialOlderVersion();
}

/// תוצאת צירוף קובץ: [library] בהצלחה, אחרת [problem].
class AttachResult {
  final AttachedLibrary? library;
  final AttachedLibraryProblem? problem;

  const AttachResult.success(AttachedLibrary this.library) : problem = null;
  const AttachResult.failure(AttachedLibraryProblem this.problem)
    : library = null;

  bool get isOk => library != null;
}

/// הפעולות על המסדים המצורפים: צירוף, תיקיות מסדים, סריקה, סדר והסרה.
///
/// כל שינוי נשמר ב-[AttachedLibraryStore], מעודכן ב-[AttachedLibraryRegistry]
/// ומשודר ב-[changes] — המאזין בונה מחדש את עץ הספרייה.
class AttachedLibrariesRepository {
  AttachedLibrariesRepository({
    this._store = const AttachedLibraryStore(),
    AttachedLibraryRegistry? registry,
    AttachedLibraryProbeFn? probe,
    Future<String> Function()? copyDirectory,
    bool? copyByDefault,
    this.probeTimeout = const Duration(seconds: 15),
  }) : _registryOverride = registry,
       _probeFn = probe ?? AttachedLibraryProbe.probe,
       _copyDirectory = copyDirectory ?? AppPaths.getAttachedLibrariesCopyPath,
       copyByDefault = copyByDefault ?? (Platform.isAndroid || Platform.isIOS);

  /// ניתן להחלפה בבדיקות.
  static AttachedLibrariesRepository instance = AttachedLibrariesRepository();

  /// בדיקת כוננים ניידים מתחילה רק אחרי חשיפת החלון הראשי.
  static Future<void> Function() portableMigrationGate = () async {};

  final AttachedLibraryStore _store;
  final AttachedLibraryRegistry? _registryOverride;
  final AttachedLibraryProbeFn _probeFn;

  /// מסד שבדיקתו לא הסתיימה בזמן (כונן רשת מת) נחשב לא-זמין, כדי שהתור
  /// הסריאלי לא ייתקע מאחוריו.
  final Duration probeTimeout;

  Future<AttachedLibraryProbeResult> _probe(String path) =>
      _probeFn(path).timeout(
        probeTimeout,
        onTimeout: () => const AttachedLibraryProbeResult.failure(
          AttachedLibraryProblem.notFound,
        ),
      );
  final Future<String> Function() _copyDirectory;

  /// במובייל SQLite אינו פותח קבצים מחוץ לאחסון האפליקציה, ולכן מעתיקים.
  final bool copyByDefault;

  final _changes = StreamController<Set<String>>.broadcast();
  Future<void> _tail = Future.value();

  AttachedLibraryRegistry get _registry =>
      _registryOverride ?? AttachedLibraryRegistry.instance;

  /// משודר אחרי כל שינוי ברשימה שמשפיע על עץ הספרייה, עם ה-slug של כל מסד
  /// שהקובץ שלו השתנה (טביעת האצבע) — ספריו דורשים אינדוקס מחדש.
  Stream<Set<String>> get changes => _changes.stream;

  /// נתיבי המסדים שקריאת הקטלוג שלהם עדיין רצה. לתצוגה בכרטיס בלבד — אינו
  /// משודר ב-[changes] ואינו משנה את עץ הספרייה.
  final ValueNotifier<Set<String>> loadingPaths = ValueNotifier(const {});

  void setLoading(String path, {required bool loading}) {
    final current = loadingPaths.value;
    if (current.contains(path) == loading) return;
    loadingPaths.value = {
      for (final other in current)
        if (other != path) other,
      if (loading) path,
    };
  }

  /// האם המסד מוצג "נטען": קריאתו עדיין רצה והוא טרם סומן זמין.
  bool isLoading(AttachedLibrary library) =>
      library.status == AttachedLibraryStatus.unreachable &&
      loadingPaths.value.contains(library.path);

  List<AttachedLibrary> get libraries => _registry.libraries;
  List<String> get folders => _store.loadFolders();

  AttachedLibraryMode get defaultMode =>
      copyByDefault ? AttachedLibraryMode.copy : AttachedLibraryMode.link;

  /// פעולות רצות בזו אחר זו — סריקה ברקע וצירוף מהממשק כותבים לאותה רשימה.
  Future<T> _serial<T>(Future<T> Function() operation) {
    final result = _tail.then((_) async {
      if (AttachedLibraryPortability.instance.hasPending) {
        await _preparePortablePaths();
      }
      return operation();
    });
    _tail = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  /// מסיים העברה ממתינה באותו תור שבו פועלות הסריקה ושמירת ההעדפות.
  Future<void> preparePortablePaths() =>
      AttachedLibraryPortability.instance.hasPending
      ? _serial(() async {})
      : Future.value();

  /// מצלם את שתי הגדרות המסדים אחרי הכתיבות שכבר נכנסו לתור.
  Future<({Object? libraries, Object? folders})> settingsForBackup() => _serial(
    () async => (
      libraries: Settings.getValue<Object?>(
        SettingsRepository.keyAttachedLibraries,
      ),
      folders: Settings.getValue<Object?>(
        SettingsRepository.keyAttachedLibraryFolders,
      ),
    ),
  );

  /// משחזר הגדרות מסדים אחרי סיום כל העברה שהתחילה בהתקנה הנוכחית.
  Future<void> restoreAttachedSettings(Map<String, Object?> settings) =>
      _serial(() async {
        const librariesKey = SettingsRepository.keyAttachedLibraries;
        const foldersKey = SettingsRepository.keyAttachedLibraryFolders;
        for (final key in const [librariesKey, foldersKey]) {
          if (settings.containsKey(key)) {
            await Settings.setValue(key, settings[key]);
          }
        }
        if (settings.containsKey(librariesKey)) await _store.forgetUpdatePins();
        await _registry.reset();
      });

  Future<void> _preparePortablePaths() async {
    final portability = AttachedLibraryPortability.instance;
    if (!portability.hasPending) return;
    await portableMigrationGate();
    await portability.recover(
      probe: _probe,
      publish: () {
        final libraries = _store.loadLibrariesOrNull();
        if (libraries == null) {
          throw StateError('Relocated attached library list is unreadable');
        }
        _registry.update(libraries);
        _clearStoredLineCaches();
        _changes.add(const {});
      },
    );
  }

  /// מצרף את קובץ המסד [sourcePath]. במצב העתקה הקובץ מועתק לתיקייה
  /// שהתוכנה מנהלת; במצב קישור הוא נקרא במקומו ולעולם אינו נכתב.
  Future<AttachResult> importFile(
    String sourcePath, {
    AttachedLibraryMode? mode,
  }) => _serial(() async {
    final libraries = [..._registry.libraries];
    if (libraries.any((l) => p.equals(l.path, sourcePath))) {
      return const AttachResult.failure(AttachedLibraryProblem.alreadyAttached);
    }
    final effectiveMode = mode ?? defaultMode;
    if (effectiveMode == AttachedLibraryMode.copy) {
      return _importCopy(sourcePath, libraries);
    }

    final result = await _probe(sourcePath);
    if (!result.isOk) return AttachResult.failure(result.problem!);
    if (_slugTaken(libraries, result.slug)) {
      return const AttachResult.failure(AttachedLibraryProblem.duplicateSlug);
    }
    final library = _fromProbe(
      sourcePath,
      result,
      mode: AttachedLibraryMode.link,
      priority: _nextPriority(libraries),
    );
    await _commit([...libraries, library]);
    return AttachResult.success(library);
  });

  /// קובץ מקושר עצמאי בעל זהות שמורה יכול לעבור למיקום שהמשתמש בחר.
  static bool canSelectNewLocation(AttachedLibrary library) =>
      library.mode == AttachedLibraryMode.link &&
      library.folderPath == null &&
      library.fingerprint != null;

  /// מחליף נתיב בלבד אחרי אימות אותו מסד, בלי לכתוב לקובץ שנבחר.
  Future<AttachedLibraryLocationResult> selectNewLocation(
    AttachedLibrary selected,
    String targetPath,
  ) => _serial(() async {
    const unsupported = AttachedLibraryLocationResult.failure(
      AttachedLibraryLocationProblem.unsupported,
    );
    const changed = AttachedLibraryLocationResult.failure(
      AttachedLibraryLocationProblem.selectionChanged,
    );
    if (!canSelectNewLocation(selected)) return unsupported;
    var stored = _store.loadLibrariesOrNull();
    var current = _locationSelection(stored, selected);
    if (current == null) return changed;
    if (!canSelectNewLocation(current)) return unsupported;
    if (current.isOk && p.equals(current.path, targetPath)) {
      return AttachedLibraryLocationResult.success(current);
    }
    if (!p.isAbsolute(targetPath)) {
      return const AttachedLibraryLocationResult.failure(
        AttachedLibraryLocationProblem.targetUnavailable,
      );
    }
    if (stored!.any(
      (library) =>
          !identical(library, current) && p.equals(library.path, targetPath),
    )) {
      return const AttachedLibraryLocationResult.failure(
        AttachedLibraryLocationProblem.targetInUse,
      );
    }
    if (await _locationExists(current.path)) {
      return const AttachedLibraryLocationResult.failure(
        AttachedLibraryLocationProblem.originalAvailable,
      );
    }
    final result = await _probe(targetPath);
    if (!result.isOk) {
      return const AttachedLibraryLocationResult.failure(
        AttachedLibraryLocationProblem.targetUnavailable,
      );
    }
    if (!_sameLocationDatabase(current, result)) {
      return const AttachedLibraryLocationResult.failure(
        AttachedLibraryLocationProblem.identityMismatch,
      );
    }
    stored = _store.loadLibrariesOrNull();
    current = _locationSelection(stored, selected);
    if (current == null || !canSelectNewLocation(current)) return changed;
    if (!_sameLocationDatabase(current, result)) return changed;
    final portability = AttachedLibraryPortability.instance;
    portability.deferFileRelocation(
      current,
      current.copyWith(path: targetPath),
    );
    await _registry.close(current.slug);
    final targetStat = await File(targetPath).stat().timeout(probeTimeout);
    final originalAvailable = await _locationExists(current.path);
    stored = _store.loadLibrariesOrNull();
    current = _locationSelection(stored, selected);
    final AttachedLibraryLocationProblem? problem;
    if (current == null || !canSelectNewLocation(current)) {
      problem = AttachedLibraryLocationProblem.selectionChanged;
    } else if (stored!.any(
      (library) =>
          !identical(library, current) && p.equals(library.path, targetPath),
    )) {
      problem = AttachedLibraryLocationProblem.targetInUse;
    } else if (originalAvailable) {
      problem = AttachedLibraryLocationProblem.originalAvailable;
    } else if (targetStat.type != FileSystemEntityType.file) {
      problem = AttachedLibraryLocationProblem.targetUnavailable;
    } else if (!_sameLocationDatabase(current, result) ||
        result.fingerprint!.fileDiffers(
          size: targetStat.size,
          modifiedMs: targetStat.modified.millisecondsSinceEpoch,
        )) {
      problem = AttachedLibraryLocationProblem.identityMismatch;
    } else {
      problem = null;
    }
    if (problem != null) {
      await _preparePortablePaths();
      return AttachedLibraryLocationResult.failure(problem);
    }
    final updated = current!.copyWith(
      path: targetPath,
      immutable: result.immutable,
      status: AttachedLibraryStatus.ok,
      clearProblem: true,
    );
    await _store.saveLibraries(
      _resolveLibraries([
        for (final library in stored!)
          identical(library, current) ? updated : library,
      ]),
    );
    await _preparePortablePaths();
    final relocated = _locationSelection(_registry.libraries, updated);
    return relocated == null
        ? changed
        : AttachedLibraryLocationResult.success(relocated);
  });

  Future<bool> _locationExists(String path) async =>
      await FileSystemEntity.type(path).timeout(probeTimeout) !=
      FileSystemEntityType.notFound;

  static bool _sameLocationDatabase(
    AttachedLibrary library,
    AttachedLibraryProbeResult result,
  ) =>
      result.isOk &&
      result.slug == library.slug &&
      result.fingerprint == library.fingerprint &&
      result.bookCount == library.bookCount &&
      setEquals(result.capabilities, library.capabilities) &&
      (!library.rootFolderProbed || result.rootFolder == library.rootFolder) &&
      (!library.updateSourceProbed ||
          result.updateSource == library.updateSource);

  static AttachedLibrary? _locationSelection(
    List<AttachedLibrary>? libraries,
    AttachedLibrary selected,
  ) {
    final path =
        AttachedLibraryPortability.instance.redirectedLibraryPath(selected) ??
        selected.path;
    final matching = libraries?.where(
      (library) =>
          p.equals(library.path, path) &&
          library.slug == selected.slug &&
          library.addedAt == selected.addedAt &&
          library.fingerprint == selected.fingerprint &&
          library.folderPath == selected.folderPath &&
          library.mode == selected.mode,
    );
    return matching?.length == 1 ? matching!.single : null;
  }

  /// תיקייה ניתנת להעברה רק כאשר כל חבריה מזוהים וקושרו במקומם.
  static bool canSelectNewFolderLocation(
    AttachedLibraryFolderSelection selected,
  ) =>
      p.isAbsolute(selected.path) &&
      selected.libraries.isNotEmpty &&
      selected.libraries.every(
        (library) =>
            library.mode == AttachedLibraryMode.link &&
            library.fingerprint != null &&
            library.folderPath != null &&
            p.equals(library.folderPath!, selected.path) &&
            p.equals(p.dirname(library.path), selected.path),
      ) &&
      selected.libraries.map((library) => library.slug).toSet().length ==
          selected.libraries.length;

  /// מעביר את רשומת התיקייה ואת כל מסדיה דרך יומן before/after אחד.
  Future<AttachedLibraryFolderLocationResult> selectNewFolderLocation(
    AttachedLibraryFolderSelection selected,
    String targetPath,
  ) => _serial(() async {
    const changed = AttachedLibraryFolderLocationResult.failure(
      AttachedLibraryLocationProblem.selectionChanged,
    );
    if (!canSelectNewFolderLocation(selected)) {
      return const AttachedLibraryFolderLocationResult.failure(
        AttachedLibraryLocationProblem.unsupported,
      );
    }
    var saved = _readFolderLocationSettings();
    var current = _folderLocationSelection(saved, selected);
    if (saved == null || current == null) return changed;
    if (p.equals(current.path, targetPath) &&
        current.libraries.every((library) => library.isOk)) {
      return AttachedLibraryFolderLocationResult.success(current);
    }
    final first = await _checkFolderDestination(saved, current, targetPath);
    if (first.problem != null) {
      return AttachedLibraryFolderLocationResult.failure(first.problem!);
    }
    final originalPath = current.path;
    final root = await AppPaths.getDataRootPath();
    saved = _readFolderLocationSettings();
    current = _folderLocationSelection(saved, selected);
    if (saved == null ||
        current == null ||
        !p.equals(current.path, originalPath)) {
      return changed;
    }

    final portability = AttachedLibraryPortability.instance;
    portability.deferFolderRelocation();
    for (final library in current.libraries) {
      await _registry.close(library.slug);
    }
    saved = _readFolderLocationSettings();
    current = _folderLocationSelection(saved, selected);
    if (saved == null ||
        current == null ||
        !p.equals(current.path, originalPath)) {
      await _preparePortablePaths();
      return changed;
    }
    final checked = await _checkFolderDestination(saved, current, targetPath);
    if (checked.problem != null) {
      await _preparePortablePaths();
      return AttachedLibraryFolderLocationResult.failure(checked.problem!);
    }
    // הניסוי/סגירת SQLite עשויים להמתין; כתיבה חיצונית אינה נדרסת.
    if (_readFolderRawSettings() != saved.rawSettings) {
      await _preparePortablePaths();
      return changed;
    }
    final afterLibraries = <Map<String, dynamic>>[
      for (var index = 0; index < saved.libraries.length; index++)
        if (_inFolder(saved.libraries[index], originalPath))
          ({
            ...saved.rawLibraries[index],
            'path': p.join(targetPath, p.basename(saved.libraries[index].path)),
            'origin': 'folder:${targetPath}',
            'immutable': checked.probes[saved.libraries[index].path]!.immutable,
            'status': AttachedLibraryStatus.ok.name,
          }..remove('problem'))
        else
          saved.rawLibraries[index],
    ];
    final afterFolders = [
      for (final folder in saved.folders)
        p.equals(folder, originalPath) ? targetPath : folder,
    ];
    await portability.persistFolderRelocation(
      currentRoot: root,
      before: saved.rawSettings,
      after: (
        libraries: jsonEncode(afterLibraries),
        folders: jsonEncode(afterFolders),
      ),
    );
    await _preparePortablePaths();
    final relocated = _folderLocationSelection(
      _readFolderLocationSettings(),
      selected,
    );
    if (relocated == null || !p.equals(relocated.path, targetPath)) {
      return const AttachedLibraryFolderLocationResult.failure(
        AttachedLibraryLocationProblem.identityMismatch,
      );
    }
    return AttachedLibraryFolderLocationResult.success(relocated);
  });

  Future<
    ({
      AttachedLibraryLocationProblem? problem,
      Map<String, AttachedLibraryProbeResult> probes,
    })
  >
  _checkFolderDestination(
    _FolderLocationSettings saved,
    AttachedLibraryFolderSelection selected,
    String targetPath,
  ) async {
    const unavailable = (
      problem: AttachedLibraryLocationProblem.targetUnavailable,
      probes: <String, AttachedLibraryProbeResult>{},
    );
    if (!p.isAbsolute(targetPath)) return unavailable;
    if (saved.folders.any((folder) => p.equals(folder, targetPath)) ||
        saved.libraries.any(
          (library) =>
              !_inFolder(library, selected.path) &&
              p.equals(p.dirname(library.path), targetPath),
        )) {
      return (
        problem: AttachedLibraryLocationProblem.targetInUse,
        probes: <String, AttachedLibraryProbeResult>{},
      );
    }
    if (await _locationExists(selected.path)) {
      return (
        problem: AttachedLibraryLocationProblem.originalAvailable,
        probes: <String, AttachedLibraryProbeResult>{},
      );
    }
    final List<String> files;
    try {
      files = await _listDatabaseFiles(targetPath).timeout(probeTimeout);
    } on FileSystemException {
      return unavailable;
    } on TimeoutException {
      return unavailable;
    }
    final targets = [
      for (final library in selected.libraries)
        p.join(targetPath, p.basename(library.path)),
    ];
    if (files.length != targets.length ||
        targets.any((path) => !files.any((file) => p.equals(path, file)))) {
      return (
        problem: AttachedLibraryLocationProblem.identityMismatch,
        probes: <String, AttachedLibraryProbeResult>{},
      );
    }
    final probes = <String, AttachedLibraryProbeResult>{};
    for (final library in selected.libraries) {
      final path = p.join(targetPath, p.basename(library.path));
      final result = await _probe(path);
      if (!result.isOk) return unavailable;
      if (!_sameLocationDatabase(library, result)) {
        return (
          problem: AttachedLibraryLocationProblem.identityMismatch,
          probes: <String, AttachedLibraryProbeResult>{},
        );
      }
      probes[library.path] = result;
    }
    return (problem: null, probes: probes);
  }

  static ({String? libraries, String? folders}) _readFolderRawSettings() => (
    libraries: Settings.getValue<String>(
      SettingsRepository.keyAttachedLibraries,
    ),
    folders: Settings.getValue<String>(
      SettingsRepository.keyAttachedLibraryFolders,
    ),
  );

  static _FolderLocationSettings? _readFolderLocationSettings() {
    try {
      final raw = _readFolderRawSettings();
      final dynamic libraries = raw.libraries == null || raw.libraries!.isEmpty
          ? <dynamic>[]
          : jsonDecode(raw.libraries!);
      final dynamic folders = raw.folders == null || raw.folders!.isEmpty
          ? <dynamic>[]
          : jsonDecode(raw.folders!);
      if (libraries is! List ||
          folders is! List ||
          folders.any((folder) => folder is! String || folder.isEmpty)) {
        return null;
      }
      final rawLibraries = [
        for (final value in libraries) Map<String, dynamic>.from(value as Map),
      ];
      return (
        libraries: [
          for (final rawLibrary in rawLibraries)
            AttachedLibrary.fromJson(rawLibrary),
        ],
        folders: folders.cast<String>(),
        rawLibraries: rawLibraries,
        rawSettings: raw,
      );
    } catch (_) {
      return null;
    }
  }

  static AttachedLibraryFolderSelection? _folderLocationSelection(
    _FolderLocationSettings? saved,
    AttachedLibraryFolderSelection selected,
  ) {
    if (saved == null || !canSelectNewFolderLocation(selected)) return null;
    final portability = AttachedLibraryPortability.instance;
    final paths = [
      for (final library in selected.libraries)
        portability.redirectedLibraryPath(library) ?? library.path,
    ];
    final path = p.dirname(paths.first);
    if (paths.any((member) => !p.equals(p.dirname(member), path)) ||
        saved.folders.where((folder) => p.equals(folder, path)).length != 1) {
      return null;
    }
    final members = [
      for (final library in saved.libraries)
        if (_inFolder(library, path)) library,
    ];
    if (members.length != selected.libraries.length) return null;
    for (var index = 0; index < selected.libraries.length; index++) {
      final previous = selected.libraries[index];
      final matches = members.where(
        (library) =>
            p.equals(library.path, paths[index]) &&
            library.slug == previous.slug &&
            library.addedAt == previous.addedAt &&
            library.fingerprint == previous.fingerprint &&
            library.mode == previous.mode,
      );
      if (matches.length != 1) return null;
    }
    final result = AttachedLibraryFolderSelection(
      path: path,
      libraries: members,
    );
    return canSelectNewFolderLocation(result) ? result : null;
  }

  Future<AttachResult> _importCopy(
    String sourcePath,
    List<AttachedLibrary> libraries,
  ) async {
    final directory = await _copyDirectory();
    // שם הקובץ נשמר בעותק הזמני: ממנו נגזרים ה-slug ושם התצוגה.
    final tempDirectory = p.join(
      directory,
      '.import-${DateTime.now().microsecondsSinceEpoch}',
    );
    final temp = p.join(tempDirectory, p.basename(sourcePath));
    try {
      await Directory(tempDirectory).create(recursive: true);
      await _copyWithSideFiles(sourcePath, temp);
      // העותק שלנו: מותר להחיל עליו יומן תלוי ולהעבירו ל-DELETE.
      await Isolate.run(
        () => normalizeJournalModeForReadOnly(temp, untrusted: true),
      );
    } catch (e) {
      debugPrint('[AttachedLibraries] copy of $sourcePath failed: $e');
      await _deleteDirectory(tempDirectory);
      return const AttachResult.failure(AttachedLibraryProblem.copyFailed);
    }

    final result = await _probe(temp);
    final target = result.isOk ? p.join(directory, '${result.slug}.db') : '';
    final problem = !result.isOk
        ? result.problem!
        : _slugTaken(libraries, result.slug) ||
              libraries.any((l) => p.equals(l.path, target))
        ? AttachedLibraryProblem.duplicateSlug
        : null;
    if (problem != null) {
      await _deleteDirectory(tempDirectory);
      return AttachResult.failure(problem);
    }

    try {
      // קובץ יתום באותו שם (עותק שהוסר מהרשימה) אינו שייך לאף מסד.
      await _deleteDatabaseFiles(target);
      await File(temp).rename(target);
    } catch (e) {
      debugPrint('[AttachedLibraries] rename to $target failed: $e');
      return const AttachResult.failure(AttachedLibraryProblem.copyFailed);
    } finally {
      await _deleteDirectory(tempDirectory);
    }
    final library = _fromProbe(
      target,
      result,
      mode: AttachedLibraryMode.copy,
      priority: _nextPriority(libraries),
    );
    await _commit([...libraries, library]);
    return AttachResult.success(library);
  }

  /// מוסיף תיקיית מסדים וסורק אותה. קובצי `*.db` שבה (לא בתתי-תיקיות)
  /// מצורפים במצב קישור.
  Future<bool> addFolder(String folderPath) async {
    await _serial(() async {
      final folders = _store.loadFolders();
      if (folders.any((f) => p.equals(f, folderPath))) return;
      await _store.saveFolders([...folders, folderPath]);
    });
    return rescan();
  }

  /// מסיר תיקיית מסדים ואת כל המסדים שצורפו ממנה. הקבצים עצמם לא נמחקים.
  Future<void> removeFolder(String folderPath) => _serial(() async {
    final folders = _store.loadFolders();
    final currentFolder = folders.any((folder) => p.equals(folder, folderPath))
        ? folderPath
        : AttachedLibraryPortability.instance.redirectedPath(folderPath);
    await _store.saveFolders([
      for (final folder in folders)
        if (!p.equals(folder, currentFolder)) folder,
    ]);
    final libraries = _registry.libraries;
    for (final library in libraries) {
      if (_inFolder(library, currentFolder)) {
        await _registry.close(library.slug);
      }
    }
    await _commit([
      for (final library in libraries)
        if (!_inFolder(library, currentFolder)) library,
    ]);
  });

  /// מסיר מסד מהרשימה. קובץ מקושר לעולם אינו נמחק; עותק שהתוכנה מנהלת נמחק
  /// כש-[deleteCopy].
  Future<void> remove(AttachedLibrary library, {bool deleteCopy = true}) =>
      _serial(() async {
        final current = _currentLibrary(library);
        if (current == null) return;
        await _registry.close(current.slug);
        if (current.mode == AttachedLibraryMode.copy && deleteCopy) {
          final directory = await _copyDirectory();
          if (p.isWithin(directory, current.path)) {
            await _deleteDatabaseFiles(current.path);
          }
        }
        await _commit([
          for (final other in _registry.libraries)
            if (!p.equals(other.path, current.path)) other,
        ]);
      });

  Future<void> setPlacement(
    AttachedLibrary library,
    AttachedLibraryPlacement placement,
  ) => _update(library, (l) => l.copyWith(placement: placement));

  Future<void> setHidden(AttachedLibrary library, bool hidden) =>
      _update(library, (l) => l.copyWith(hidden: hidden));

  /// מזיז את המסד [delta] מקומות בסדר ההצגה.
  Future<void> move(AttachedLibrary library, int delta) => _serial(() async {
    final current = _currentLibrary(library);
    if (current == null) return;
    final libraries = [..._registry.libraries];
    final index = libraries.indexOf(current);
    if (index < 0) return;
    final target = (index + delta).clamp(0, libraries.length - 1);
    if (target == index) return;
    libraries.insert(target, libraries.removeAt(index));
    await _commit([
      for (var i = 0; i < libraries.length; i++)
        libraries[i].copyWith(priority: i),
    ]);
  });

  /// מסמן את המסד שב-[path] לא-זמין (קריאתו נכשלה או לא הסתיימה), או זמין
  /// שוב. מסד במצב אחר (פגום, כפול) אינו משתנה.
  Future<void> setReachable(String path, {required bool reachable}) =>
      _serial(() async {
        final from = reachable
            ? AttachedLibraryStatus.unreachable
            : AttachedLibraryStatus.ok;
        final to = reachable
            ? AttachedLibraryStatus.ok
            : AttachedLibraryStatus.unreachable;
        await _commit([
          for (final library in _registry.libraries)
            p.equals(library.path, path) && library.status == from
                ? library.copyWith(status: to)
                : library,
        ]);
      });

  /// משחרר את נעילת הקובץ. הוא ייפתח שוב בגישה הבאה לספר ממנו.
  Future<void> release(AttachedLibrary library) async {
    await _registry.close(library.slug);
    await _registry.syncEngineSources();
  }

  /// מתקין קובץ מסד מעודכן במקום הקובץ של [library] (עדכון במקום, גם בקישור).
  ///
  /// Releases the open handles, swaps [stagedPath] in with a backup, probes the
  /// new file and keeps it only if [accept] approves; otherwise the backup is
  /// restored and the error rethrown. Serialized with rescans.
  Future<AttachedLibrary> installUpdate(
    AttachedLibrary library,
    String stagedPath, {
    required bool Function(AttachedLibraryProbeResult result) accept,
    AttachedUpdateFileSwap swap = const AttachedUpdateFileSwap(),
    AttachedOfficialInstall? official,
  }) => _serial(() async {
    final current = _currentLibrary(library);
    if (current == null) {
      throw FileSystemException('library is no longer attached', library.path);
    }
    return _replaceAndCommit(
      target: current.path,
      stagedPath: stagedPath,
      slug: current.slug,
      previousAtTarget: current,
      accept: accept,
      official: official,
      swap: swap,
      commit: (result) async {
        final updated = _applyProbe(
          current.copyWith(clearUpdateSource: true, official: official),
          result,
        );
        await _commit(
          [
            for (final other in _registry.libraries)
              p.equals(other.path, current.path) ? updated : other,
          ],
          alsoChanged: {current.slug},
        );
        return updated;
      },
    );
  });

  /// מיקום העותק המנוהל של מסד רשמי — בתיקייה נפרדת, כדי שעותק ידני של קובץ
  /// עם אותו `library_id` לא יתנגש בו.
  Future<String> officialPathFor(String libraryId) async =>
      p.join(await _copyDirectory(), 'official', '$libraryId.db');

  /// מתקין עותק מנוהל מאומת, תוך שמירת העותק הקיים עד לסיום ההתקנה.
  /// [replacing] הוא העותק המקושר שאת העדפותיו מעבירים בלי לכתוב לקובץ שלו.
  Future<AttachedLibrary> installOfficial(
    String stagedPath, {
    required AttachedOfficialInstall official,
    required bool Function(AttachedLibraryProbeResult result) accept,
    AttachedLibrary? replacing,
    AttachedUpdateFileSwap swap = const AttachedUpdateFileSwap(),
  }) => _serial(() async {
    final libraries = [..._registry.libraries];
    final target = await officialPathFor(official.libraryId);
    final previous = replacing == null
        ? null
        : libraries.where((l) => p.equals(l.path, replacing.path)).firstOrNull;
    if (replacing != null && previous == null) {
      throw FileSystemException(
        'library is no longer attached',
        replacing.path,
      );
    }
    if (libraries.any(
      (l) =>
          l.official?.libraryId == official.libraryId &&
          !p.equals(l.path, target) &&
          !identical(l, previous),
    )) {
      throw FileSystemException('already installed', official.libraryId);
    }
    final stale = libraries.where((l) => p.equals(l.path, target)).firstOrNull;
    final preferred = previous ?? stale;
    return _replaceAndCommit(
      target: target,
      stagedPath: stagedPath,
      slug: stale?.slug ?? official.libraryId,
      previousAtTarget: stale,
      accept: accept,
      official: official,
      swap: swap,
      commit: (result) async {
        var library = _fromProbe(
          target,
          result,
          mode: AttachedLibraryMode.copy,
          priority: preferred?.priority ?? _nextPriority(libraries),
          official: official,
        );
        if (preferred != null) {
          library = library.copyWith(
            placement: preferred.placement,
            hidden: preferred.hidden,
          );
        }
        await _commit(
          [
            for (final other in libraries)
              if (!p.equals(other.path, target))
                identical(other, previous)
                    ? other.copyWith(clearOfficial: true)
                    : other,
            library,
          ],
          alsoChanged: {if (preferred != null) library.slug},
        );
        return library;
      },
    );
  });

  Future<AttachedLibrary> _replaceAndCommit({
    required String target,
    required String stagedPath,
    required String slug,
    required AttachedLibrary? previousAtTarget,
    required bool Function(AttachedLibraryProbeResult result) accept,
    required AttachedOfficialInstall? official,
    required AttachedUpdateFileSwap swap,
    required Future<AttachedLibrary> Function(AttachedLibraryProbeResult)
    commit,
  }) async {
    await _registry.close(slug);
    var installed = false;
    final bool hadFile;
    final AttachedLibrary updated;
    try {
      if (!await _discardCommittedOfficialBackup(previousAtTarget, swap)) {
        await swap.restore(target);
      }
      final file = File(target);
      hadFile = await file.exists();
      if (hadFile) {
        if (official != null) {
          final onDisk = await _probe(target);
          final version = int.tryParse(onDisk.fingerprint?.dbVersion ?? '');
          if (onDisk.slug == official.libraryId &&
              version != null &&
              version > official.dbVersion) {
            throw const AttachedOfficialOlderVersion();
          }
        }
        await swap.swapIn(target, stagedPath);
      } else if (official != null && !hasPendingJournalSync(target)) {
        await File(stagedPath).rename(target);
      } else {
        throw FileSystemException('previous database is missing', target);
      }
      installed = true;
      final result = await _probe(target);
      if (!result.isOk || !accept(result)) {
        throw const AttachedUpdateVerificationFailed();
      }
      updated = await commit(result);
    } catch (_) {
      if (installed) {
        await _registry.close(slug);
        if (await File(AttachedUpdateFileSwap.backupPathFor(target)).exists()) {
          await swap.restore(target);
        } else {
          await _deleteDatabaseFiles(target);
        }
      }
      rethrow;
    } finally {
      await _registry.syncEngineSources();
    }
    if (hadFile) {
      try {
        await swap.discardBackup(target);
      } on FileSystemException catch (e) {
        debugPrint(
          '[AttachedLibraries] could not discard backup for $target: $e',
        );
      }
    }
    return updated;
  }

  Future<bool> _discardCommittedOfficialBackup(
    AttachedLibrary? library,
    AttachedUpdateFileSwap swap,
  ) async {
    if (library == null || !library.isOfficial) return false;
    final path = library.path;
    if (!await File(AttachedUpdateFileSwap.backupPathFor(path)).exists() ||
        !await File(path).exists()) {
      return false;
    }
    final String sha256;
    try {
      sha256 = await Isolate.run(() => sha256OfFileFast(path));
    } on FileSystemException {
      return false;
    }
    if (sha256 != library.official!.sha256) return false;
    // הרשומה כבר נשמרה. שחזור כאן היה מחזיר מסד ישן במקום הקובץ המאומת.
    await swap.discardBackup(path);
    return true;
  }

  /// מסמן את הקובץ שב-[path] כעותק רשמי מאומת, בלי להחליף אותו ובלי לכתוב
  /// אליו. [accept] בודק את הקובץ במקומו; קובץ בלי רשומה מצורף רק בנתיב הרשמי.
  Future<AttachedLibrary?> adoptOfficial(
    String path, {
    required AttachedOfficialInstall official,
    required bool Function(AttachedLibraryProbeResult result) accept,
  }) => _serial(() async {
    final libraries = [..._registry.libraries];
    // עותק מאומת אחר כבר קיים; עותק רשמי שאינו מאומת אינו חוסם.
    if (libraries.any(
      (l) =>
          l.isOfficial &&
          l.official!.libraryId == official.libraryId &&
          !p.equals(l.path, path),
    )) {
      return null;
    }
    final result = await _probe(path);
    if (!result.isOk || !accept(result)) return null;
    final index = libraries.indexWhere((l) => p.equals(l.path, path));
    final AttachedLibrary adopted;
    if (index >= 0) {
      adopted = _applyProbe(
        libraries[index].copyWith(clearUpdateSource: true, official: official),
        result,
      );
      libraries[index] = adopted;
    } else if (p.equals(path, await officialPathFor(official.libraryId))) {
      adopted = _fromProbe(
        path,
        result,
        mode: AttachedLibraryMode.copy,
        priority: _nextPriority(libraries),
        official: official,
      );
      libraries.add(adopted);
    } else {
      return null;
    }
    await _commit(libraries);
    return adopted;
  });

  /// Restores databases left mid-swap by a crash. Runs before [rescan] at
  /// startup so the fingerprints are taken from the restored files.
  Future<void> recoverInterruptedUpdates({
    AttachedUpdateFileSwap swap = const AttachedUpdateFileSwap(),
  }) => _serial(() async {
    for (final library in _registry.libraries) {
      try {
        await _discardCommittedOfficialBackup(library, swap);
        if (await swap.recover(library.path)) {
          await _registry.close(library.slug);
        }
      } catch (e) {
        debugPrint('[AttachedLibraries] recovery of ${library.path}: $e');
      }
    }
  });

  /// סורק את תיקיות המסדים ובודק כל מסד רשום: קובץ שנעלם מסומן "לא זמין",
  /// וקובץ שטביעת האצבע שלו השתנתה נבדק מחדש. מחזיר האם משהו השתנה.
  Future<bool> rescan() => _serial(() async {
    final libraries = [..._registry.libraries];
    final probed = <String>{};

    for (final folder in _store.loadFolders()) {
      final List<String> files;
      try {
        files = await _listDatabaseFiles(folder);
      } on FileSystemException {
        // תיקייה לא נגישה: המסדים נשארים ומסומנים לא-זמינים למטה.
        continue;
      }
      libraries.removeWhere(
        (l) => _inFolder(l, folder) && !files.any((f) => p.equals(f, l.path)),
      );
      for (final file in files) {
        if (libraries.any((l) => p.equals(l.path, file))) continue;
        final result = await _probe(file);
        probed.add(file);
        libraries.add(
          _fromProbe(
            file,
            result,
            folderPath: folder,
            mode: AttachedLibraryMode.link,
            priority: _nextPriority(libraries),
          ),
        );
      }
    }

    for (var i = 0; i < libraries.length; i++) {
      final library = libraries[i];
      if (probed.contains(library.path)) continue;
      final refreshed = await _refresh(library).timeout(
        probeTimeout,
        onTimeout: () =>
            library.copyWith(status: AttachedLibraryStatus.unreachable),
      );
      if (refreshed != library) {
        await _registry.close(library.slug);
        libraries[i] = refreshed;
      }
    }
    return _commit(libraries);
  });

  Future<AttachedLibrary> _refresh(AttachedLibrary library) async {
    final file = File(library.path);
    if (!await file.exists()) {
      return library.copyWith(status: AttachedLibraryStatus.unreachable);
    }
    final stat = await file.stat();
    final fingerprint = library.fingerprint;
    final unchanged =
        fingerprint != null &&
        !fingerprint.fileDiffers(
          size: stat.size,
          modifiedMs: stat.modified.millisecondsSinceEpoch,
        );
    if (unchanged &&
        library.updateSourceProbed &&
        library.rootFolderProbed &&
        library.status != AttachedLibraryStatus.unreachable &&
        library.status != AttachedLibraryStatus.invalid) {
      return library;
    }
    final refreshed = _applyProbe(library, await _probe(library.path));
    // קובץ רשמי שהשתנה שלא דרך ההתקנה אינו מאומת עוד.
    final official = refreshed.official;
    if (!unchanged && official != null) {
      return refreshed.copyWith(official: official.unverified);
    }
    return refreshed;
  }

  AttachedLibrary? _currentLibrary(AttachedLibrary selected) {
    final libraries = _registry.libraries;
    final path = AttachedLibraryPortability.instance.redirectedLibraryPath(
      selected,
    );
    if (path != null) {
      return libraries
          .where(
            (library) =>
                p.equals(library.path, path) &&
                library.slug == selected.slug &&
                library.addedAt == selected.addedAt,
          )
          .firstOrNull;
    }
    return libraries
        .where((library) => p.equals(library.path, selected.path))
        .firstOrNull;
  }

  Future<void> _update(
    AttachedLibrary library,
    AttachedLibrary Function(AttachedLibrary) change,
  ) => _serial(() async {
    final current = _currentLibrary(library);
    if (current == null) return;
    await _commit([
      for (final other in _registry.libraries)
        identical(other, current) ? change(other) : other,
    ]);
  });

  /// שומר, מעדכן את ה-registry ומשדר כשהרשימה השתנתה. מסדים עם slug זהה —
  /// אחד תקין ([_slugRank], ואז הראשון בסדר) והשאר מסומנים כפולים; כפול
  /// שבן-זוגו הוסר חוזר לתקין. [alsoChanged] — slugs שהקובץ שלהם הוחלף בנתיב אחר.
  Future<bool> _commit(
    List<AttachedLibrary> libraries, {
    Set<String> alsoChanged = const {},
  }) async {
    final resolved = _resolveLibraries(libraries);
    final before = _registry.libraries;
    final changed =
        alsoChanged.isNotEmpty ||
        before.length != resolved.length ||
        [
          for (var i = 0; i < resolved.length; i++) before[i] != resolved[i],
        ].any((differs) => differs);
    if (!changed) {
      // מסד שנסגר לפני פעולת קובץ חוזר למנוע גם כשהרשימה לא השתנתה.
      await _registry.syncEngineSources();
      return false;
    }
    final contentChanged = {
      ..._contentChangedSlugs(before, resolved),
      ...alsoChanged,
    };
    await _store.saveLibraries(resolved);
    _registry.update(resolved);
    _clearStoredLineCaches();
    _changes.add(contentChanged);
    return true;
  }

  static List<AttachedLibrary> _resolveLibraries(
    List<AttachedLibrary> libraries,
  ) {
    final sorted = [...libraries]
      ..sort((a, b) => a.priority.compareTo(b.priority));
    final winners = <String, AttachedLibrary>{};
    for (final library in sorted.where(_isSlugCandidate)) {
      final current = winners[library.slug];
      if (current == null || _slugRank(library) > _slugRank(current)) {
        winners[library.slug] = library;
      }
    }
    return [
      for (final library in sorted)
        if (!_isSlugCandidate(library))
          library
        else if (identical(winners[library.slug], library))
          _asResolved(library)
        else
          library.copyWith(
            status: AttachedLibraryStatus.duplicateSlug,
            problem: AttachedLibraryProblem.duplicateSlug,
          ),
    ];
  }

  static void _clearStoredLineCaches() {
    Link.clearContentCache();
    BookNotesRepository.instance.clear();
    DivineNamesRepository.instance.clear();
  }

  static Set<String> _contentChangedSlugs(
    List<AttachedLibrary> before,
    List<AttachedLibrary> after,
  ) => {
    for (final library in after)
      if (library.isOk && library.fingerprint != null)
        for (final old in before)
          if (p.equals(old.path, library.path) &&
              old.slug == library.slug &&
              old.fingerprint != null &&
              old.fingerprint != library.fingerprint)
            library.slug,
  };

  static bool _isSlugCandidate(AttachedLibrary library) =>
      library.status == AttachedLibraryStatus.ok ||
      library.status == AttachedLibraryStatus.duplicateSlug;

  /// בין עותקים של אותו מסד: רשמי מאומת, אחר כך רשמי שאינו מאומת, ובכל
  /// אחד מהם העותק המנוהל קודם. שאר המסדים — לפי הסדר בלבד.
  static int _slugRank(AttachedLibrary library) => switch (library.official) {
    null => 0,
    final official =>
      (official.verified ? 4 : 2) +
          (library.mode == AttachedLibraryMode.copy ? 1 : 0),
  };

  static AttachedLibrary _asResolved(AttachedLibrary library) =>
      library.status == AttachedLibraryStatus.duplicateSlug
      ? library.copyWith(status: AttachedLibraryStatus.ok, clearProblem: true)
      : library;

  /// מזהה של מסד רשמי אינו נדחה: העותק מצורף, ואחד העותקים מסומן כפול.
  static bool _slugTaken(List<AttachedLibrary> libraries, String slug) =>
      OfficialAttachedLibraries.byId(slug) == null &&
      libraries.any((l) => l.slug == slug && (l.isOk || l.official != null));

  static bool _inFolder(AttachedLibrary library, String folder) =>
      library.folderPath != null && p.equals(library.folderPath!, folder);

  static int _nextPriority(List<AttachedLibrary> libraries) =>
      libraries.fold(-1, (max, l) => l.priority > max ? l.priority : max) + 1;

  static AttachedLibrary _fromProbe(
    String path,
    AttachedLibraryProbeResult result, {
    String? folderPath,
    required AttachedLibraryMode mode,
    required int priority,
    AttachedOfficialInstall? official,
  }) {
    final baseName = p.basenameWithoutExtension(path);
    final placeholder = AttachedLibrary(
      slug: AttachedLibraryProbe.slugFor(fileName: baseName),
      displayName: baseName,
      path: path,
      folderPath: folderPath,
      mode: mode,
      priority: priority,
      addedAt: DateTime.now(),
      official: official,
    );
    return _applyProbe(placeholder, result);
  }

  static AttachedLibrary _applyProbe(
    AttachedLibrary library,
    AttachedLibraryProbeResult result,
  ) {
    if (!result.isOk) {
      return library.copyWith(
        status: result.problem == AttachedLibraryProblem.notFound
            ? AttachedLibraryStatus.unreachable
            : AttachedLibraryStatus.invalid,
        problem: result.problem,
      );
    }
    final official = library.official?.libraryId == result.slug
        ? library.official
        : null;
    if (official != null) {
      // מקור העדכון של מסד רשמי בא מהקוד בלבד, לא מהקובץ.
      final entry = OfficialAttachedLibraries.byId(official.libraryId);
      final source = entry?.source;
      return _withProbe(library, result).copyWith(
        displayName: entry?.displayName,
        updateSource: source,
        clearUpdateSource: source == null,
        updateSourceMismatch: false,
      );
    }
    final declared = result.updateSource;
    // נעיצה (TOFU): לאותו slug הנעוץ נשמר, וסטייה רק מסומנת. slug אחר הוא
    // מסד אחר, ונעוץ מחדש כמו בצירוף.
    final pinned = library.slug == result.slug ? library.updateSource : null;
    return _withProbe(library, result).copyWith(
      updateSource: pinned ?? declared,
      clearUpdateSource: pinned == null && declared == null,
      updateSourceMismatch: pinned != null && pinned != declared,
    );
  }

  static AttachedLibrary _withProbe(
    AttachedLibrary library,
    AttachedLibraryProbeResult result,
  ) {
    final keepsOfficial = library.official?.libraryId == result.slug;
    return library.copyWith(
      clearOfficial: !keepsOfficial,
      slug: result.slug,
      displayName: result.displayName,
      rootFolder: result.rootFolder,
      clearRootFolder: result.rootFolder == null,
      updateSourceProbed: true,
      rootFolderProbed: true,
      status: AttachedLibraryStatus.ok,
      clearProblem: true,
      capabilities: result.capabilities,
      bookCount: result.bookCount,
      fingerprint: result.fingerprint,
      immutable: result.immutable,
    );
  }

  /// קובצי `*.db` שבתיקייה עצמה — לא ברקורסיה: תיקיית מסדים היא רשימה
  /// שטוחה, וסריקה עמוקה של תיקייה גדולה הייתה מאיטה כל רענון.
  static Future<List<String>> _listDatabaseFiles(String folder) async {
    final files = <String>[];
    await for (final entity in Directory(folder).list(followLinks: false)) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (name.startsWith('.')) continue;
      if (p.extension(name).toLowerCase() != '.db') continue;
      files.add(entity.path);
    }
    files.sort();
    return files;
  }

  static Future<void> _copyWithSideFiles(String source, String target) async {
    await File(source).copy(target);
    for (final suffix in const ['-wal', '-journal']) {
      final side = File('$source$suffix');
      if (await side.exists()) await side.copy('$target$suffix');
    }
  }

  static Future<void> _deleteDirectory(String path) async {
    try {
      final directory = Directory(path);
      if (await directory.exists()) await directory.delete(recursive: true);
    } catch (e) {
      debugPrint('[AttachedLibraries] could not delete $path: $e');
    }
  }

  static Future<void> _deleteDatabaseFiles(String path) async {
    for (final suffix in const ['', '-wal', '-shm', '-journal']) {
      try {
        final file = File('$path$suffix');
        if (await file.exists()) await file.delete();
      } catch (e) {
        debugPrint('[AttachedLibraries] could not delete $path$suffix: $e');
      }
    }
  }

  @visibleForTesting
  Future<void> dispose() => _changes.close();
}

typedef _FolderLocationSettings = ({
  List<AttachedLibrary> libraries,
  List<String> folders,
  List<Map<String, dynamic>> rawLibraries,
  ({String? libraries, String? folders}) rawSettings,
});
