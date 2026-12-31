part of 'library_bloc.dart';

/// תיקיות הספרייה: החלפת תיקיית הספרייה ותיקיית HebrewBooks, חילוץ קובץ
/// zip של ספרייה, וניקוי ספרים של תיקיות אישיות שהוסרו.
extension _LibraryBlocPaths on LibraryBloc {
  Future<void> _pruneRemovedCustomFoldersIfNeeded() async {
    final sqliteProvider = SqliteDataProvider.instance;
    if (!sqliteProvider.isInitialized) {
      await sqliteProvider.initialize();
    }

    final repository = sqliteProvider.repository;
    if (repository == null) {
      return;
    }

    final customFoldersJson = Settings.getValue<String>(
      SettingsRepository.keyCustomFolders,
    );
    final customFolders = CustomFoldersManager.loadFolders(customFoldersJson);

    // התיקיות המותאמות אישית חיות ב-user_books.db. ה-FileSyncService
    // צריך גישה לשני ה-DBs (seforim לקריאה בלבד, user_books ל-prune).
    final userBooksDbPath = await UserBooksDatabaseHolder.resolveDbPath();
    if (!await File(userBooksDbPath).exists()) {
      return;
    }

    final userBooksRepository =
        await UserBooksDatabaseHolder.instance.repository;
    final syncService = await FileSyncService.getInstance(
      repository,
      userBooksRepository: userBooksRepository,
    );
    if (syncService == null) {
      return;
    }

    await syncService.refreshSourcesAndPruneRemovedCustomFolders(customFolders);
  }

  /// בדיקה וחילוץ קובץ ZIP אם קיים; false כשהחילוץ נכשל (השגיאה כבר במצב).
  Future<bool> _extractZipIfNeeded(
    String path,
    Emitter<LibraryState> emit,
  ) async {
    final extractionResult =
        await ZipExtractorService.checkAndExtractZipIfNeeded(path);
    if (!extractionResult.success) {
      emit(
        state.copyWith(
          error: extractionResult.errorMessage ?? 'שגיאה בחילוץ קובץ דחוס',
          isLoading: false,
        ),
      );
      return false;
    }
    // אם חולץ קובץ, נמתין רגע
    if (extractionResult.successfullyExtracted) {
      developer.log(
        'ZIP file extracted: ${extractionResult.extractedFileName}',
        name: 'LibraryBloc',
      );
      await Future.delayed(const Duration(milliseconds: 500));
    }
    return true;
  }

  Future<void> _onUpdateLibraryPath(
    UpdateLibraryPath event,
    Emitter<LibraryState> emit,
  ) async {
    emit(state.copyWith(isLoading: true));
    try {
      if (!await _extractZipIfNeeded(event.path, emit)) return;

      await Settings.setValue<String>(
        SettingsRepository.keyLibraryPath,
        event.path,
      );
      await Settings.setValue<String>(
        SettingsRepository.keyLibraryFolderName,
        '',
      );
      // ניקוי override Android — DB החדש נמצא ישירות בספרייה
      await Settings.setValue<String>(
        SettingsRepository.keyDbEffectivePath,
        '',
      );
      // האינדקס יושב לצד הספרייה; בלי הצמדה מפורשת getIndexPath נופל ל-fallback
      // ה-legacy וממשיך לכתוב אינדקס במיקום הישן.
      await Settings.setValue<String>(
        SettingsRepository.keyIndexPath,
        p.join(p.dirname(event.path), 'index'),
      );

      FileSystemData.instance.libraryPath = event.path;
      DataRepository.instance.library = FileSystemData.instance.getLibrary();
      DataRepository.instance.invalidateExternalBooksCache();

      // פתיחה מחדש של אינדקס החיפוש
      try {
        await TantivyDataProvider.instance.reopenIndex();
      } catch (e) {
        developer.log(
          'Warning: Could not reopen search index',
          name: 'LibraryBloc',
          error: e,
        );
      }

      await _emitLibraryRoot(emit);
      _announceCatalogChanged();
    } catch (e) {
      emit(
        state.copyWith(
          error: e.toString(),
          isLoading: false,
        ),
      );
    }
  }

  Future<void> _onUpdateHebrewBooksPath(
    UpdateHebrewBooksPath event,
    Emitter<LibraryState> emit,
  ) async {
    emit(state.copyWith(isLoading: true));
    try {
      if (!await _extractZipIfNeeded(event.path, emit)) return;

      await Settings.setValue<String>(
        SettingsRepository.keyHebrewBooksPath,
        event.path,
      );

      // רענון הספרייה כדי לטעון את הספרים החדשים
      DataRepository.instance.library = FileSystemData.instance.getLibrary();
      DataRepository.instance.invalidateExternalBooksCache();

      await _emitLibraryRoot(emit, changedHebrewBooksPath: event.path);
      _announceCatalogChanged();
    } catch (e) {
      emit(
        state.copyWith(
          error: e.toString(),
          isLoading: false,
        ),
      );
    }
  }

  /// הסרת מיקום ספרי היברובוקס
  Future<void> _onRemoveHebrewBooksPath(
    RemoveHebrewBooksPath event,
    Emitter<LibraryState> emit,
  ) async {
    emit(state.copyWith(isLoading: true));
    try {
      // מחיקת הנתיב מההגדרות
      await Settings.setValue<String>(
        SettingsRepository.keyHebrewBooksPath,
        '',
      );

      // רענון הספרייה כדי להסיר את ספרי היברובוקס
      DataRepository.instance.library = FileSystemData.instance.getLibrary();
      DataRepository.instance.invalidateExternalBooksCache();

      await _emitLibraryRoot(emit, changedHebrewBooksPath: '');
      _announceCatalogChanged();

      developer.log(
        'Hebrew books path removed successfully',
        name: 'LibraryBloc',
      );
    } catch (e) {
      emit(
        state.copyWith(
          error: e.toString(),
          isLoading: false,
        ),
      );
    }
  }
}
