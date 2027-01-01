part of 'attached_libraries_repository.dart';

/// פעולות הקבצים של המסדים המצורפים: העתקת קובץ מיובא לתיקייה המנוהלת,
/// החלפת קובץ מסד עם גיבוי ושחזור, ורשימה, העתקה ומחיקה של קובצי מסד.
extension _AttachedLibrariesFileOps on AttachedLibrariesRepository {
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
    final holder = result.isOk
        ? AttachedLibrariesRepository._slugHolder(libraries, result.slug)
        : null;
    final problem = !result.isOk
        ? result.problem!
        : holder != null || libraries.any((l) => p.equals(l.path, target))
        ? AttachedLibraryProblem.duplicateSlug
        : null;
    if (problem != null) {
      await _deleteDirectory(tempDirectory);
      return AttachResult.failure(problem, conflict: holder);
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
    final library = AttachedLibrariesRepository._fromProbe(
      target,
      result,
      mode: AttachedLibraryMode.copy,
      priority: AttachedLibrariesRepository._nextPriority(libraries),
    );
    await _commit([...libraries, library]);
    return AttachResult.success(library);
  }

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
}
