part of 'external_catalog_repository.dart';

String _catalogBackupPath(String target) => '$target.catalog-update-backup';

Future<void> _removeCatalogFamily(String target) async {
  for (final suffix in ExternalCatalogRepository._catalogSuffixes) {
    final file = File('$target$suffix');
    if (await file.exists()) await file.delete();
  }
}

Future<void> _prepareStagedCatalog(String target) => Isolate.run(() {
  _closeCatalogGuard(_prepareCatalogForSwap(target));
});

sqlite3.Database? _prepareCatalogForSwap(String target) {
  if (!File(target).existsSync()) return null;
  sqlite3.Database? db;
  try {
    db = sqlite3.sqlite3.open(target, mode: sqlite3.OpenMode.readWrite);
    db.execute('PRAGMA busy_timeout=0');
    db.execute('PRAGMA mmap_size=0');
    db.execute('PRAGMA cache_size=-8192');
    // WAL פעיל מחייב סגירת הקוראים; אין לנתק WAL ממסד שנמצא עדיין בשימוש.
    final journal = db.select('PRAGMA journal_mode=DELETE');
    if (journal.single.values.first.toString().toLowerCase() != 'delete') {
      throw ExternalCatalogDatabaseBusyException(target);
    }
    final locking = db.select('PRAGMA locking_mode=EXCLUSIVE');
    if (locking.single.values.first.toString().toLowerCase() != 'exclusive') {
      throw ExternalCatalogDatabaseBusyException(target);
    }
    db.execute('BEGIN EXCLUSIVE');
    return db;
  } catch (error, stack) {
    db?.close();
    if (error is sqlite3.SqliteException &&
        (error.resultCode == 5 || error.resultCode == 6)) {
      Error.throwWithStackTrace(
        ExternalCatalogDatabaseBusyException(target, error),
        stack,
      );
    }
    rethrow;
  }
}

void _closeCatalogGuard(sqlite3.Database? guard) {
  if (guard == null) return;
  try {
    guard.execute('ROLLBACK');
  } finally {
    guard.close();
  }
}

Future<void> _cleanCommittedCatalogBackup(Directory backup) async {
  await for (final entry in backup.list(followLinks: false)) {
    if (path.basename(entry.path) != 'committed') {
      await entry.delete(recursive: true);
    }
  }
  await File(path.join(backup.path, 'committed')).delete();
  await backup.delete();
}

void _checkCancelled(bool Function()? isCancelled) {
  if (isCancelled?.call() ?? false) throw PatchDownloadCancelled();
}

Future<void> _validateCatalog(String filePath) => Isolate.run(() {
  if (File(filePath).lengthSync() == 0) {
    throw const FormatException('Catalog database is empty');
  }
  final input = File(filePath).openSync();
  try {
    final header = input.readSync(16);
    if (String.fromCharCodes(header) != 'SQLite format 3\u0000') {
      throw const FormatException('Catalog SQLite header is invalid');
    }
  } finally {
    input.closeSync();
  }
  sqlite3.Database? db;
  try {
    db = sqlite3.sqlite3.open(filePath, mode: sqlite3.OpenMode.readOnly);
    db.execute('PRAGMA mmap_size=0');
    db.execute('PRAGMA cache_size=-8192');
    final rows = db.select('PRAGMA quick_check');
    if (rows.isEmpty || rows.any((row) => row.values.first != 'ok')) {
      throw const FormatException('Catalog SQLite quick_check failed');
    }
  } on sqlite3.SqliteException catch (error) {
    if (error.resultCode == 11 || error.resultCode == 26) {
      throw FormatException('Invalid catalog database: $error');
    }
    rethrow;
  } finally {
    db?.close();
  }
});

Future<void> _discardDownload(String filePath) async {
  for (final name in [filePath, PatchDownloader.resumeSidecarPath(filePath)]) {
    final file = File(name);
    if (await file.exists()) await file.delete();
  }
}

extension _ExternalCatalogInstall on ExternalCatalogRepository {
  /// משחזר התקנה שנקטעה, כדי שההחלטה אם להוריד תשווה מול הקטלוג ששוחזר.
  Future<void> _recoverInterruptedInstall() async {
    final destination = databasePath;
    if (!Directory(_catalogBackupPath(destination)).existsSync() &&
        !File('$destination.bak').existsSync()) {
      return;
    }
    await withFileOperationLock(
      destination,
      () => _withCatalogMutation(destination, () async {
        await _recoverCatalogFamily(destination);
        // שחזור הגיבוי הישן אינו משנה את נתיבי ה-sidecars.
        if (!File(destination).existsSync() &&
            File('$destination.bak').existsSync()) {
          _renameCatalogFile('$destination.bak', destination);
        }
      }),
    );
  }

  Future<void> _downloadReleaseDatabase(
    ExternalCatalogReleaseAsset asset, {
    bool Function()? isCancelled,
    void Function(int received, int? total)? onDownloadProgress,
    void Function(double)? onExtractionProgress,
    VoidCallback? onWaitingForWifi,
    int? version,
  }) async {
    final dbDir = Directory(path.dirname(databasePath));
    if (!await dbDir.exists()) {
      await dbDir.create(recursive: true);
    }
    final destination = databasePath;
    await withFileOperationLock(
      destination,
      () => _downloadAndInstall(
        destination,
        asset,
        isCancelled,
        onDownloadProgress,
        onExtractionProgress,
        onWaitingForWifi,
        version,
      ),
    );
  }

  Future<void> _downloadAndInstall(
    String databasePath,
    ExternalCatalogReleaseAsset asset,
    bool Function()? isCancelled,
    void Function(int received, int? total)? onDownloadProgress,
    void Function(double)? onExtractionProgress,
    VoidCallback? onWaitingForWifi,
    int? version,
  ) async {
    final tempFile = File('$databasePath.download');
    final archiveFile = File('$databasePath.download.zst');
    var replaced = false;
    try {
      _checkCancelled(isCancelled);
      if (await Directory(_catalogBackupPath(databasePath)).exists()) {
        await _withCatalogMutation(
          databasePath,
          () => _recoverCatalogFamily(databasePath),
        );
      }
      await _removeCatalogFamily(tempFile.path);
      // Keep the verified download separate from the staging output so a
      // cancelled extraction or validation can reuse it on the next attempt.
      await _downloadAssetToFile(
        asset,
        archiveFile.path,
        isCancelled,
        onDownloadProgress,
        onWaitingForWifi,
      );
      if (asset.isCompressed) {
        await _extractZst(
          archiveFile.path,
          tempFile.path,
          maxOutputBytes: maxOutputBytes,
          isCancelled: isCancelled,
          onProgress: onExtractionProgress,
        );
      } else {
        await _copyCatalog(archiveFile, tempFile, isCancelled);
      }
      if (await tempFile.length() > maxOutputBytes) {
        throw ZstdOutputLimitExceeded(maxOutputBytes);
      }
      _checkCancelled(isCancelled);
      await _validateCatalog(tempFile.path);
      _checkCancelled(isCancelled);
      if (version != null) _ensureVersionStamped(version, tempFile.path);
      await _prepareStagedCatalog(tempFile.path);
      if (tempFile.lengthSync() > maxOutputBytes) {
        throw ZstdOutputLimitExceeded(maxOutputBytes);
      }
      _checkCancelled(isCancelled);
      await _withCatalogMutation(databasePath, () {
        _checkCancelled(isCancelled);
        _swapCatalogFamily(databasePath, tempFile.path);
      });
      replaced = true;
      try {
        await _cleanCommittedCatalogBackup(
          Directory(_catalogBackupPath(databasePath)),
        );
      } on FileSystemException catch (error) {
        debugPrint('Catalog installed; backup cleanup deferred: $error');
      }
    } on FormatException {
      await _discardDownload(archiveFile.path);
      rethrow;
    } finally {
      try {
        await _removeCatalogFamily(tempFile.path);
      } on FileSystemException catch (error) {
        debugPrint('Could not remove catalog staging files: $error');
      }
      if (replaced) await _discardDownload(archiveFile.path);
    }
  }

  Future<T> _withCatalogMutation<T>(
    String target,
    FutureOr<T> Function() mutation,
  ) async {
    final key = ExternalCatalogRepository._catalogKey(target);
    final finished = Completer<void>();
    ExternalCatalogRepository._catalogSwaps[key] = finished.future;
    try {
      // קוראים חדשים ממתינים לשינוי הקובץ; הקיימים חייבים לסגור את ה-handle.
      await Future.wait(
        ExternalCatalogRepository._mappingQueries[key] ??
            const <Future<void>>[],
      );
      return await mutation();
    } finally {
      ExternalCatalogRepository._catalogSwaps.remove(key);
      finished.complete();
    }
  }

  void _renameCatalogFile(String source, String destination) {
    _beforeFileRename?.call(source, destination);
    File(source).renameSync(destination);
  }

  void _swapCatalogFamily(String target, String staged) {
    final backup = Directory(_catalogBackupPath(target));
    final paths = [
      for (final suffix in ExternalCatalogRepository._catalogSuffixes)
        '$target$suffix',
    ];
    var guard = _prepareCatalogForSwap(target);
    var prepared = false;
    try {
      // ב-Windows SQLite אוסר rename עם handle פתוח; handles אחרים יכשילו
      // את ה-rename. ב-POSIX הנעילה נשארת עד שכל פעולות ההחלפה הסתיימו.
      if (Platform.isWindows) {
        _closeCatalogGuard(guard);
        guard = null;
      }
      final existed = [for (final name in paths) File(name).existsSync()];
      backup.createSync();
      final state = File(path.join(backup.path, 'state.json.tmp'));
      state.writeAsStringSync(jsonEncode(existed), flush: true);
      state.renameSync(path.join(backup.path, 'state.json'));
      prepared = true;
      for (var i = 0; i < paths.length; i++) {
        if (existed[i]) {
          _renameCatalogFile(paths[i], path.join(backup.path, '$i'));
        }
      }
      // אין await או נקודת ביטול בתוך ההחלפה; ההחלטה נשמרת לפני ניקוי הגיבוי.
      _renameCatalogFile(staged, target);
      for (var i = 1; i < paths.length; i++) {
        final source =
            '$staged${ExternalCatalogRepository._catalogSuffixes[i]}';
        if (File(source).existsSync()) _renameCatalogFile(source, paths[i]);
      }
      final committed = File(path.join(backup.path, 'committed.tmp'));
      committed.writeAsStringSync('1', flush: true);
      _renameCatalogFile(committed.path, path.join(backup.path, 'committed'));
    } catch (error, stack) {
      try {
        if (prepared) {
          _restoreUncommittedCatalogFamily(target);
        } else if (backup.existsSync()) {
          backup.deleteSync(recursive: true);
        }
      } catch (recoveryError) {
        debugPrint('Catalog rollback deferred to next start: $recoveryError');
      }
      if (error is FileSystemException &&
          ExternalCatalogRepository._isFileInUseError(error)) {
        Error.throwWithStackTrace(
          ExternalCatalogDatabaseBusyException(target, error),
          stack,
        );
      }
      rethrow;
    } finally {
      _closeCatalogGuard(guard);
    }
  }

  Future<void> _recoverCatalogFamily(String target) async {
    final backup = Directory(_catalogBackupPath(target));
    if (!await backup.exists()) return;
    if (await File(path.join(backup.path, 'committed')).exists()) {
      await _cleanCommittedCatalogBackup(backup);
      return;
    }
    _restoreUncommittedCatalogFamily(target);
  }

  void _restoreUncommittedCatalogFamily(String target) {
    final backup = Directory(_catalogBackupPath(target));
    final state = File(path.join(backup.path, 'state.json'));
    if (!state.existsSync() &&
        backup.listSync().every(
          (entry) => path.basename(entry.path) == 'state.json.tmp',
        )) {
      backup.deleteSync(recursive: true);
      return;
    }
    final dynamic existed = jsonDecode(state.readAsStringSync());
    if (existed is! List ||
        existed.length != ExternalCatalogRepository._catalogSuffixes.length ||
        existed.any((dynamic value) => value is! bool)) {
      throw StateError('Invalid catalog recovery journal: ${backup.path}');
    }
    // הקובץ החדש יורד ראשון והישן חוזר אחרון, כדי שלא ייפתח מסד עם WAL זר.
    if (File(path.join(backup.path, '0')).existsSync()) {
      final live = File(target);
      if (live.existsSync()) live.deleteSync();
    }
    for (
      var i = ExternalCatalogRepository._catalogSuffixes.length - 1;
      i >= 0;
      i--
    ) {
      final saved = File(path.join(backup.path, '$i'));
      final live = File(
        '$target${ExternalCatalogRepository._catalogSuffixes[i]}',
      );
      if (saved.existsSync()) {
        if (live.existsSync()) live.deleteSync();
        _renameCatalogFile(saved.path, live.path);
      } else if (existed[i] == false && live.existsSync()) {
        live.deleteSync();
      }
    }
    for (final entry in backup.listSync(followLinks: false)) {
      if (path.basename(entry.path) != 'state.json') {
        entry.deleteSync(recursive: true);
      }
    }
    state.deleteSync();
    backup.deleteSync();
  }

  Future<void> _copyCatalog(
    File source,
    File output,
    bool Function()? isCancelled,
  ) async {
    final target = await output.open(mode: FileMode.writeOnly);
    try {
      var written = 0;
      await for (final chunk in source.openRead()) {
        _checkCancelled(isCancelled);
        if (chunk.length > maxOutputBytes - written) {
          throw ZstdOutputLimitExceeded(maxOutputBytes);
        }
        await target.writeFrom(chunk);
        written += chunk.length;
      }
      await target.flush();
      _checkCancelled(isCancelled);
    } finally {
      await target.close();
    }
  }
}
