part of 'empty_library_bloc.dart';

extension EmptyLibraryDownload on EmptyLibraryBloc {
  Future<void> _onDownloadLibraryRequested(
    DownloadLibraryRequested event,
    Emitter<EmptyLibraryState> emit,
  ) => NativeIncidentContext.track(IncidentActivity.libraryUpdate, () async {
    _httpClient.forget();
    emit(EmptyLibraryLoading(selectedPath: event.targetPath));
    try {
      final libraryPath =
          event.targetPath ??
          _defaultLibraryPathOverride ??
          await AppPaths.getDefaultLibraryPath();
      await EmptyLibraryBloc._withLibraryOperationLocks(libraryPath, () async {
        if (await File(EmptyLibraryBloc._dbPathIn(libraryPath)).exists()) {
          // A retry may target an existing installation even from the setup
          // screen. Retain its full SQLite family until every asset succeeds.
          await _updateLibraryLocked(
            UpdateLibraryRequested(
              targetPath: libraryPath,
              existingLibraryPath: libraryPath,
            ),
            emit,
          );
        } else {
          await _downloadLibrary(libraryPath, emit);
        }
      });
    } catch (e, st) {
      _logError('Library Download Error', e, st);
      // קבצי ה-temp נשמרים בכוונה — ישמשו ל-resume בניסיון הבא
      emit(
        EmptyLibraryError(
          errorMessage: await _downloadFailureMessage(
            e,
            LibraryMessages.libraryDownloadFailed,
          ),
        ),
      );
    }
  });

  /// הבטחת המשך רק כשההורדה נקטעה (רשת או מכסת הרקע) ונשמר קובץ חלקי.
  Future<String> _downloadFailureMessage(Object error, String fallback) async {
    if (error is LibraryDbNotReleased) return error.message;
    if (error is LibrarySuspendFailed) return error.message;
    final certificateFailure = EmptyLibraryBloc._certificateFailure(error);
    if (certificateFailure != null) {
      // תעודה פגה מצביעה בדרך כלל על שעון מחשב שגוי או תעודת סינון ישנה.
      return certificateFailure.contains('certificate has expired')
          ? LibraryMessages.libraryDownloadCertificateExpired
          : LibraryMessages.libraryDownloadCertificateRejected;
    }
    if (error is _LibraryReleaseTransportFailure) {
      return LibraryMessages.invalidLibraryReleaseResponse;
    }
    if (error case FormatException(source: final String source)
        when source.trimLeft().startsWith('<')) {
      return LibraryMessages.invalidLibraryReleaseResponse;
    }
    final osCode = error is FileSystemException
        ? error.osError?.errorCode
        : null;
    // קודי Win32 ו-errno חופפים, אבל משמעותם שונה.
    if (Platform.isWindows ? osCode == 112 || osCode == 39 : osCode == 28) {
      return LibraryMessages.libraryDownloadDiskFull;
    }
    final cause = error is PatchDownloadCancelled && _foregroundTimedOut
        ? LibraryMessages.backgroundTimeLimitReached
        : error is PatchDownloadCancelled && _downloadCancelled
        ? 'הפעולה בוטלה'
        : PatchDownloader.isTransientNetworkError(error)
        ? LibraryMessages.updateNetworkInterrupted
        : null;
    if (cause != null &&
        await EmptyLibraryBloc._hasReusableAssets(
          _downloadAssets,
          _downloadDir,
        )) {
      return '${LibraryMessages.downloadPausedResumable}\n$cause';
    }
    return fallback;
  }

  /// מוריד ומחלץ את חבילת הספרייה המלאה אל [libraryPath]. זורק בכשל אמיתי;
  /// כשל מקום פנוי פולט שגיאה ומחזיר בלי DirectorySelected (לבדיקת המצב אצל הקורא).
  Future<void> _downloadLibrary(
    String libraryPath,
    Emitter<EmptyLibraryState> emit,
  ) async {
    _foregroundTimedOut = false;
    _downloadCancelled = false;
    _checkDownloadCancelled();
    _downloadAssets = const [];
    _downloadDir = await _downloadDirFor(libraryPath);
    _checkDownloadCancelled();
    _foregroundWork.acquire(
      this,
      notice: (
        channelName: LibraryMessages.libraryDownloadNotificationChannel,
        title: LibraryMessages.libraryDownloadNotificationTitle,
        text: LibraryMessages.libraryDownloadNotificationText,
      ),
      onTimeout: () => _foregroundTimedOut = true,
      userInitiated: true,
    );
    try {
      final latestAsset = await _fetchLatestDatabaseAsset();

      // ה-API מוסר את הנכס המועדף ואת ה-digest שלו; בכשל — כתובת ה-latest.
      MagicDictionaryRelease? lexicalRelease;
      try {
        lexicalRelease = await MagicDictionaryDownloader(client: _httpClient)
            .fetchLatestRelease();
      } catch (e) {
        debugPrint('איתור release של המילון נכשל: $e');
      }

      // שלושת הקבצים מורדים יחד ואז מחולצים יחד. פס ההתקדמות בשני השלבים
      // מתייחס לסכום שלושתם; רק כותרת המשנה משתנה לפי הקובץ הנוכחי.
      final assets = <_DownloadAsset>[
        _DownloadAsset(
          url: latestAsset.downloadUrl,
          measuredSize: measuredDatabaseArchive,
          tempFileName: 'otzaria_${latestAsset.assetName}',
          downloadTitle: 'מוריד את ספריית אוצריא',
          extractTitle: 'מחלץ את ספריית אוצריא',
          isTar: false,
          outputFileName: DatabaseConstants.databaseFileName,
          isMainDb: true,
          split: latestAsset.split,
          sha256: latestAsset.sha256,
        ),
        _DownloadAsset(
          url: 'https://github.com/Otzaria/otzar-HB_catalog/releases/latest/download/otzar-HB_catalog.db.zst',
          measuredSize: measuredCatalogArchive,
          tempFileName: 'otzaria_otzar-HB_catalog.db.zst',
          downloadTitle: 'מוריד את הקטלוגים',
          extractTitle: 'מחלץ את הקטלוגים',
          isTar: false,
          outputFileName: DatabaseConstants.externalCatalogDatabaseFileName,
        ),
        // מילון החיפוש המקורב — אינו דחוס ו-best-effort: כשל אינו חוסם כניסה
        // לספרייה (החיפוש המקורב יפעל ללא הרחבה מורפולוגית).
        _DownloadAsset(
          url:
              lexicalRelease?.downloadUrl.toString() ??
              'https://github.com/Otzaria/SeforimMagicIndexer/releases/latest/download/${DatabaseConstants.lexicalReleaseAssetFileNames.first}',
          measuredSize: measuredLexicalArchive,
          tempFileName: 'otzaria_lexical.db',
          downloadTitle: 'מוריד מילון לחיפוש המקורב',
          extractTitle: 'מתקין מילון לחיפוש המקורב',
          isTar: false,
          outputFileName: DatabaseConstants.lexicalDatabaseFileName,
          isCompressed: false,
          optional: true,
          sha256: lexicalRelease?.sha256,
        ),
      ];
      _downloadAssets = assets;

      emit(
        const EmptyLibraryDownloading(progress: 0.0, message: 'מתחבר לשרת...'),
      );

      // פתרון redirect-ים מראש (package:http מאבד את ה-Range בעת redirect) +
      // קריאת גודל כל קובץ דחוס, לחישוב פס התקדמות וזמן משוער מאוחדים.
      for (final asset in assets) {
        if (asset.skipped) continue;
        final split = asset.split;
        if (split != null) {
          // גודל וזהות של נכס מפוצל באים מהמניפסט; לכל חלק כתובת משלו.
          asset.compressedSize = split.size;
          asset.identity = 'split|${split.sha256}';
          continue;
        }
        try {
          final resolved = await _resolveRedirectWithSize(asset.url);
          asset.resolvedUrl = resolved.url;
          asset.compressedSize = resolved.size;
          asset.identity = resolved.identity;
          asset.releaseTag = resolved.releaseTag;
        } catch (e) {
          if (!asset.optional) rethrow;
          debugPrint('פתרון כתובת ${asset.tempFileName} (אופציונלי) נכשל: $e');
          asset.skipped = true;
        }
      }
      final grandTotal = assets.fold<int>(
        0,
        (sum, a) => sum + a.compressedSize,
      );

      // הנכסים מורדים לפי הסדר; ארכיון מפוצל נשמר בחלקיו עד החילוץ.
      final activeAssets = assets.where((asset) => !asset.skipped).toList();
      final location = await selectLibraryDownloadDir(
        preferredDir: _downloadDir,
        legacyDir: Directory.systemTemp.path,
        hasReusable: (directory) =>
            EmptyLibraryBloc._hasReusableAssets(activeAssets, directory),
        checkSpace: (directory) async => _checkSpaceForDownload(
          downloadSpace: await _downloadSpaceForAssets(activeAssets, directory),
          assets: activeAssets,
          libraryPath: libraryPath,
          downloadDir: directory,
        ),
      );
      _checkDownloadCancelled();
      if (location.spaceError case final spaceError?) {
        emit(_error(errorMessage: spaceError));
        return;
      }
      _downloadDir = location.directory;

      // יצירת תיקיית הספרייה אם לא קיימת
      final libraryDir = Directory(libraryPath);
      if (!await libraryDir.exists()) {
        await libraryDir.create(recursive: true);
      }
      await Directory(_downloadDir).create(recursive: true);

      // שלב 1 — הורדת כל הקבצים יחד (פס וזמן משוער מאוחדים). הזמן המשוער כולל
      // גם את החיבור והחילוץ שאחרי ההורדה.
      final eta = _EtaLine(
        grandTotal > 0 && activeAssets.every((a) => a.compressedSize > 0)
            ? (DownloadEtaEstimator()..planPhases([
                for (final asset in activeAssets) asset.extractPhase,
              ]))
            : null,
      );
      // בלי דיווחי התקדמות (תקיעה, חיבור חלקים) השורה עדיין מתעדכנת.
      final etaTicker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!emit.isDone) eta.refresh?.call();
      });
      try {
        await _downloadAndExtractAssets(
          assets: assets,
          grandTotal: grandTotal,
          libraryPath: libraryPath,
          eta: eta,
          emit: emit,
        );
      } finally {
        etaTicker.cancel();
      }
      _checkDownloadCancelled();

      emit(
        const EmptyLibraryExtracting(
          selectedPath: '',
          progress: 1.0,
          message: 'החילוץ הושלם',
        ),
      );

      await Settings.setValue(SettingsRepository.keyLibraryPath, libraryPath);
      await Settings.setValue(SettingsRepository.keyLibraryFolderName, '');
      // ניקוי override Android — ה-DB החדש נמצא ישירות בספרייה
      await Settings.setValue(SettingsRepository.keyDbEffectivePath, '');

      if (!_accessGate.isSuspending) {
        DbReadWorker.corruptDatabaseDetected.value = false;
      }
      emit(EmptyLibraryDirectorySelected(selectedPath: libraryPath));
    } finally {
      _foregroundWork.release(this);
    }
  }

  Future<DownloadSpace> _downloadSpaceForAssets(
    List<_DownloadAsset> assets,
    String directory,
  ) async {
    final downloader = _createDownloader();
    DownloadSpace total = (peak: 0, retained: 0);
    for (final asset in assets) {
      final measuredBytes = asset.measuredSize.compressed;
      final space = asset.compressedSize > 0
          ? await additionalDownloadSpace(
              downloader: downloader,
              destPath: path.join(directory, asset.tempFileName),
              identity: asset.identity!,
              size: asset.compressedSize,
              url: asset.resolvedUrl ?? asset.url,
              sha256: asset.sha256,
              split: asset.split,
            )
          : (peak: measuredBytes, retained: measuredBytes);
      total = (
        peak: math.max(total.peak, total.retained + space.peak),
        retained: total.retained + space.retained,
      );
    }
    return total;
  }
}
