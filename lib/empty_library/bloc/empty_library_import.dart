part of 'empty_library_bloc.dart';

extension EmptyLibraryImport on EmptyLibraryBloc {
  /// מצביע על ספרייה קיימת בלי להעתיק דבר — מאמת שיש seforim.db בתיקייה
  /// ושומר אותה כנתיב הספרייה.
  Future<void> _onUseLibraryInPlaceRequested(
    UseLibraryInPlaceRequested event,
    Emitter<EmptyLibraryState> emit,
  ) async {
    emit(EmptyLibraryLoading(selectedPath: event.folderPath));
    await _handleDirectorySelection(event.folderPath, emit);
  }

  /// מייבא את נכסי הספרייה הגולמיים שזוהו בתיקייה (ראה [scanRawLibraryAssets]).
  Future<void> _onImportLibraryFolderRequested(
    ImportLibraryFolderRequested event,
    Emitter<EmptyLibraryState> emit,
  ) => _replaceLibrarySafely(
    emit,
    targetPath: event.targetPath,
    backupPath: event.backupExistingPath,
    validateSources: () => EmptyLibraryBloc._validateReplacementSources(
      event.targetPath,
      event.backupExistingPath,
      [
        for (final asset in event.assets.assets.values) ...[
          if (asset.directoryPath case final source?)
            (path: source, directory: true),
          for (final part in asset.parts)
            if (asset.folder.localPath(part.entry) case final source?)
              (path: source, directory: false),
        ],
      ],
    ),
    body: () => _importRawAssets(event.assets, event.targetPath, emit),
    onError: (e) => _error(
      errorMessage: EmptyLibraryBloc.packageImportErrorMessage(
        e,
        assistantFiles: false,
      ),
      selectedPath: event.targetPath,
    ),
  );

  /// מריץ ייבוא שמחליף את הספרייה. עם [backupPath] (עדכון במקום) המסד מושעה
  /// בתהליך, ה-DB הישן מגובה, ומשוחזר אם [body] לא הסתיים בבחירת ספרייה.
  Future<void> _replaceLibrarySafely(
    Emitter<EmptyLibraryState> emit, {
    required String targetPath,
    required String? backupPath,
    required Future<void> Function() validateSources,
    required Future<void> Function() body,
    required EmptyLibraryState Function(Object error) onError,
    Future<void> Function()? afterReplacement,
  }) => NativeIncidentContext.track(IncidentActivity.libraryUpdate, () async {
    try {
      // Includes the files opened as locks, so validation precedes acquisition.
      await validateSources();
      await EmptyLibraryBloc._withLibraryOperationLocks(targetPath, () async {
        await validateSources();
        await _replaceLibrarySafelyLocked(
          emit,
          backupPath: backupPath,
          body: body,
          onError: onError,
          afterReplacement: afterReplacement,
        );
      }, previousPath: backupPath);
    } catch (error) {
      emit(onError(error));
    }
  });

  Future<void> _replaceLibrarySafelyLocked(
    Emitter<EmptyLibraryState> emit, {
    required String? backupPath,
    required Future<void> Function() body,
    required EmptyLibraryState Function(Object error) onError,
    Future<void> Function()? afterReplacement,
  }) => IndexingRepository.withIndexingSuspended(
    () => _replaceLibraryWithIndexingStopped(
      emit,
      backupPath: backupPath,
      body: body,
      onError: onError,
      afterReplacement: afterReplacement,
    ),
  );

  Future<void> _replaceLibraryWithIndexingStopped(
    Emitter<EmptyLibraryState> emit, {
    required String? backupPath,
    required Future<void> Function() body,
    required EmptyLibraryState Function(Object error) onError,
    Future<void> Function()? afterReplacement,
  }) async {
    emit(const EmptyLibraryLoading());
    String? backupDir;
    var writeSessionStarted = false;
    LibrarySuspension? suspension;
    try {
      if (backupPath != null) {
        suspension = await _accessGate.suspendAll();
        await SqliteDataProvider.instance.closeForExternalWrite();
        writeSessionStarted = true;
        await _accessGate.verifyReleased(
          EmptyLibraryBloc._dbPathIn(backupPath),
        );
        backupDir = await _backupDatabaseFiles(backupPath);
      }
      await body();
      if (backupDir != null) {
        if (state is EmptyLibraryDirectorySelected) {
          await EmptyLibraryBloc._cleanupCommittedImport(
            'גיבוי המסד',
            () => EmptyLibraryBloc._discardBackupDir(backupDir!),
          );
        } else {
          await EmptyLibraryBloc._restoreDatabaseFiles(backupDir, backupPath!);
        }
      }
    } catch (e) {
      if (backupDir != null) {
        await EmptyLibraryBloc._restoreDatabaseFiles(backupDir, backupPath!);
      }
      emit(onError(e));
    } finally {
      if (writeSessionStarted) {
        await SqliteDataProvider.instance.reopenAfterExternalWrite(
          reopenDatabase: false,
        );
      }
      await afterReplacement?.call();
      await EmptyLibraryBloc.clearFilePickerCache();
      if (suspension != null) {
        await _accessGate.resumeAll(
          suspension,
          dbReplaced: state is EmptyLibraryDirectorySelected,
        );
      }
    }
  }

  /// מייבא את קובצי הספרייה (ואופציונלית האינדקס) שמסייע ההורדה הכין.
  Future<void> _onImportLibraryPackageRequested(
    ImportLibraryPackageRequested event,
    Emitter<EmptyLibraryState> emit,
  ) async {
    var indexReleased = false;
    await _replaceLibrarySafely(
      emit,
      targetPath: event.targetPath,
      backupPath: event.backupExistingPath,
      validateSources: () async {
        final indexTarget = event.packages.index == null
            ? null
            : await LibraryPackageImporter.indexTargetFor(event.targetPath);
        await EmptyLibraryBloc._validateReplacementSources(
          event.targetPath,
          event.backupExistingPath,
          [
            for (final package in [
              event.packages.library,
              ?event.packages.index,
            ])
              for (final part in package.parts)
                if (event.packages.folder.localPath(part.entry)
                    case final source?)
                  (path: source, directory: false),
          ],
          additionalPaths: [
            if (indexTarget != null)
              LibraryPackageImporter.indexStagingRootFor(
                event.targetPath,
                indexTarget,
              ),
          ],
        );
      },
      body: () => _importLibraryPackage(
        event.packages,
        event.targetPath,
        emit,
        onIndexReleased: () => indexReleased = true,
      ),
      afterReplacement: () async {
        // פתיחה מחדש חייבת לראות גם את המסד שהוחזר בכשל, לפני חידוש החלונות.
        if (indexReleased) {
          await _packageImporter.reopenIndex().catchError(
            (Object e) => debugPrint('[EmptyLibrary] פתיחת האינדקס נכשלה: $e'),
          );
        }
      },
      onError: (e) => _error(
        // באנדרואיד החבילה מגיעה בדרך כלל מכרכי ה-ZIP שהורדו, לא מהמסייע.
        errorMessage: EmptyLibraryBloc.packageImportErrorMessage(
          e,
          assistantFiles: !Platform.isAndroid,
        ),
        selectedPath: event.packages.folder.displayName,
      ),
    );
  }

  /// פריסה ל-staging (ניתנת לביטול), בדיקת ה-DB, החלפת האינדקס והעברת
  /// הספרים ליעד. כשל לפני ההעברה אינו נוגע ביעד.
  Future<void> _importLibraryPackage(
    LibraryPackageSet packages,
    String target,
    Emitter<EmptyLibraryState> emit, {
    required VoidCallback onIndexReleased,
  }) async {
    void report(String message, double progress, {bool cancellable = true}) =>
        emit(
          EmptyLibraryExtracting(
            selectedPath: target,
            progress: progress,
            message: message,
            cancellable: cancellable,
          ),
        );

    report('בודק מקום פנוי...', 0, cancellable: false);
    final indexTarget = packages.index == null
        ? null
        : await LibraryPackageImporter.indexTargetFor(target);
    await _packageImporter.checkSpace(packages, target, indexTarget);

    if (_closing) throw const LibraryImportCancelled();
    final cancel = ZstdCancelFlag();
    _activeImportCancel = cancel;
    final StagedLibraryPackage staged;
    try {
      staged = await _packageImporter.stage(
        packages: packages,
        booksTarget: target,
        indexTarget: indexTarget,
        cancel: cancel,
        onProgress: (kind, done, total) => report(
          '${kind == LibraryPackageKind.searchIndex ? 'מאמת ופורס את אינדקס החיפוש' : 'מאמת ופורס את הספרייה'}\n'
          '${formatMegabytesProgressHebrew(done, total)}',
          total > 0 ? (done / total).clamp(0.0, 1.0) : 0,
        ),
      );
    } finally {
      _activeImportCancel = null;
      cancel.dispose();
    }

    final hasIndex = indexTarget != null && staged.indexDir != null;
    final previousSettings = {
      for (final key in [
        SettingsRepository.keyIndexPath,
        SettingsRepository.keyLibraryPath,
        SettingsRepository.keyLibraryFolderName,
        SettingsRepository.keyDbEffectivePath,
      ])
        key: Settings.getValue<String>(key),
    };
    Future<void> rollback() async {
      if (hasIndex) await _packageImporter.rollbackIndex(indexTarget);
      for (final entry in previousSettings.entries) {
        if (Settings.getValue<String>(entry.key) != entry.value) {
          await Settings.setValue<String?>(entry.key, entry.value);
        }
      }
    }

    try {
      report('מעביר את הספרייה למקומה...', 1, cancellable: false);
      final stagedDb = EmptyLibraryBloc._dbPathIn(staged.booksDir);
      if (!await File(stagedDb).exists()) {
        throw FormatException(
          'בספרייה שהורדה חסר ${DatabaseConstants.databaseFileName}',
        );
      }
      await _checkDbSchemaOffThread(stagedDb);
      if (_closing) throw const LibraryImportCancelled();
      final imported = {
        ...await EmptyLibraryBloc._presentComponents(staged.booksDir),
        if (hasIndex) LibraryComponent.searchIndex,
      };
      if (hasIndex) {
        onIndexReleased();
        await _packageImporter.installIndex(staged, indexTarget);
      }
      try {
        if (!await EmptyLibraryBloc.promoteStagedImport(
          staged.booksDir,
          target,
        )) {
          imported.remove(LibraryComponent.talmudBavli);
        }
        if (hasIndex) {
          await Settings.setValue<String>(
            SettingsRepository.keyIndexPath,
            indexTarget,
          );
        }
        await _handleDirectorySelection(target, emit, imported: imported);
      } catch (_) {
        await rollback();
        rethrow;
      }
      if (state is EmptyLibraryDirectorySelected) {
        if (hasIndex) {
          await EmptyLibraryBloc._cleanupCommittedImport(
            'גיבוי האינדקס',
            () => _packageImporter.commitIndex(indexTarget),
          );
        }
      } else {
        await rollback();
      }
    } finally {
      if (state is EmptyLibraryDirectorySelected) {
        await EmptyLibraryBloc._cleanupCommittedImport(
          'תיקיית הפריסה הזמנית',
          () => _packageImporter.discard(staged),
        );
      } else {
        await _packageImporter.discard(staged);
      }
    }
  }

  Future<void> _checkDbSchemaOffThread(String dbPath) =>
      _verifyDatabase(dbPath, verifyLibrarySchema: true);

  /// פריסת הנכסים ל-staging (ניתנת לביטול), בדיקת ה-DB והעברה ליעד —
  /// seforim.db אחרון. כשל לפני ההעברה אינו נוגע ביעד.
  Future<void> _importRawAssets(
    RawLibraryScan raw,
    String target,
    Emitter<EmptyLibraryState> emit,
  ) async {
    void report(String message, double progress, {bool cancellable = true}) =>
        emit(
          EmptyLibraryExtracting(
            selectedPath: target,
            progress: progress,
            message: message,
            cancellable: cancellable,
          ),
        );

    report('בודק מקום פנוי...', 0, cancellable: false);
    final importsDb = raw.assets.containsKey(LibraryComponent.libraryDb);
    // ייבוא נלווים בלבד מותר רק אל ספרייה שכבר יש בה מסד.
    if (!importsDb &&
        !await File(EmptyLibraryBloc._dbPathIn(target)).exists()) {
      throw FormatException(
        'לא נמצא ${DatabaseConstants.databaseFileName} '
        '(או הגרסה הדחוסה שלו) בתיקייה שנבחרה',
      );
    }
    await _packageImporter.checkRawSpace(raw, target);

    if (_closing) throw const LibraryImportCancelled();
    final cancel = ZstdCancelFlag();
    _activeImportCancel = cancel;
    String? staging;
    final imported = raw.assets.keys.toSet();
    try {
      staging = await _packageImporter.stageRaw(
        raw: raw,
        booksTarget: target,
        cancel: cancel,
        onProgress: (component, done, total) => report(
          '${EmptyLibraryBloc._extractTitle(component)}\n'
          '${formatMegabytesProgressHebrew(done, total)}',
          total > 0 ? (done / total).clamp(0.0, 1.0) : 0,
        ),
      );
      if (importsDb) {
        await _checkDbSchemaOffThread(EmptyLibraryBloc._dbPathIn(staging));
      }
      if (Pointer<Uint8>.fromAddress(cancel.address).value != 0) {
        throw const LibraryImportCancelled();
      }
      report('מעביר את הספרייה למקומה...', 1, cancellable: false);
      if (!await EmptyLibraryBloc.promoteStagedImport(staging, target)) {
        imported.remove(LibraryComponent.talmudBavli);
      }
    } finally {
      _activeImportCancel = null;
      cancel.dispose();
      if (staging != null) await _packageImporter.discardRaw(staging);
    }
    await _handleDirectorySelection(target, emit, imported: imported);
  }
}
