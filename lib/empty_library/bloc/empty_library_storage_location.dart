part of 'empty_library_bloc.dart';

extension EmptyLibraryStorageLocation on EmptyLibraryBloc {
  /// [imported] — הרכיבים שהייבוא התקין; אז המצב הסופי נושא דוח רכיבים.
  Future<void> _handleDirectorySelection(
    String directoryPath,
    Emitter<EmptyLibraryState> emit, {
    Set<LibraryComponent>? imported,
  }) async {
    try {
      final directory = Directory(directoryPath);
      if (!await directory.exists()) {
        emit(
          _error(
            errorMessage: 'התיקייה לא קיימת: $directoryPath',
            selectedPath: directoryPath,
          ),
        );
        return;
      }

      // מחפש את המסד בתיקייה שנבחרה (ללא חיפוש עמוק)
      final dbFilePath = path.join(
        directoryPath,
        DatabaseConstants.databaseFileName,
      );
      final dbFile = File(dbFilePath);

      if (!await dbFile.exists()) {
        emit(
          _error(
            errorMessage:
                'לא נמצא מסד הנתונים ${DatabaseConstants.databaseFileName} בתיקייה שנבחרה.',
            selectedPath: directoryPath,
          ),
        );
        return;
      }

      await Settings.setValue(SettingsRepository.keyLibraryPath, directoryPath);
      await Settings.setValue(SettingsRepository.keyLibraryFolderName, '');
      // נקה override קודם אם קיים
      await Settings.setValue(SettingsRepository.keyDbEffectivePath, '');

      final present = imported == null
          ? null
          : await EmptyLibraryBloc._presentComponents(directoryPath);
      if (imported?.contains(LibraryComponent.libraryDb) == true) {
        DbReadWorker.corruptDatabaseDetected.value = false;
      }
      emit(
        EmptyLibraryDirectorySelected(
          selectedPath: directoryPath,
          importReport: imported == null
              ? null
              : LibraryImportReport(
                  imported: imported,
                  // האינדקס נבנה בתוכנה כשאינו בחבילה, ולכן אינו רכיב חסר.
                  missing: {
                    for (final component in LibraryComponent.values)
                      if (component != LibraryComponent.searchIndex &&
                          component != LibraryComponent.talmudBavli &&
                          !imported.contains(component) &&
                          !present!.contains(component))
                        component,
                  },
                ),
        ),
      );
    } catch (e) {
      emit(
        _error(
          errorMessage: 'שגיאה בבדיקת התיקייה: $e',
          selectedPath: directoryPath,
        ),
      );
    }
  }

  /// בודק זמינות אחסון, ואחרי זיהוי הנכסים וקבצי ההמשך גם מקום פנוי.
  Future<String?> _checkSpaceForDownload({
    DownloadSpace? downloadSpace,
    List<_DownloadAsset>? assets,
    String? libraryPath,
    String? downloadDir,
  }) async {
    final checker = downloadSpaceChecker;
    if (checker != null) return checker(downloadSpace?.peak);

    // הספרייה שמורה על כרטיס SD שאינו זמין כרגע — הורדה חדשה תיצור ספרייה
    // כפולה באחסון הפנימי, לכן חוסמים ומסבירים.
    final sdRoot = Platform.isAndroid
        ? Settings.getValue<String>(SettingsRepository.keyAndroidLibraryRoot)
        : null;
    if (sdRoot != null &&
        sdRoot.isNotEmpty &&
        !await Directory(sdRoot).exists()) {
      return 'הספרייה שלך שמורה על כרטיס SD שאינו זמין כעת.\n'
          'יש להכניס את הכרטיס ולהפעיל מחדש את האפליקציה.';
    }

    if (assets == null || downloadSpace == null) return null;
    final sizes = <ArchiveSize>[];
    int? largestFile;
    for (final asset in assets) {
      final knownCompressed = asset.compressedSize > 0;
      final compressed = knownCompressed
          ? asset.compressedSize
          : asset.measuredSize.compressed;
      final contentSize = asset.isCompressed
          ? await _probeArchiveContentSize(asset)
          : (knownCompressed ? compressed : null);
      final measuredSize = knownCompressed
          ? null
          : asset.measuredSize.extracted;
      final extracted = asset.isMainDb
          ? estimatedDatabaseExtractedSize(
              compressed,
              firstFrameSize: contentSize ?? measuredSize,
            )
          : extractedSizeOf(
              compressed,
              archiveContentSize: contentSize ?? measuredSize,
              fallbackRatio: EmptyLibraryBloc._fallbackExpansion(asset),
            );
      sizes.add((compressed: compressed, extracted: extracted));
      // גם כותרת ה-frame הראשון לבדה מספיקה להוכיח חריגה ממגבלת קובץ.
      if (!asset.isTar && contentSize != null) {
        largestFile = math.max(largestFile ?? 0, contentSize);
      }
    }

    final target =
        libraryPath ??
        _defaultLibraryPathOverride ??
        await AppPaths.getDefaultLibraryPath();

    if (Platform.isAndroid &&
        exceedsFat32FileLimit(largestFile) &&
        !await AndroidStorageService.volumeSupportsLargeFiles(target)) {
      return 'כרטיס ה-SD מפורמט ב-FAT32, שאינו תומך בקבצים מעל 4GB — '
          'וקובץ הספרייה (${formatMegabytesLtr(largestFile!, fractionDigits: 0)}) '
          'גדול מכך.\n'
          'יש לבחור באחסון הפנימי, או לפרמט את הכרטיס ל-exFAT.';
    }

    final tempPath = downloadDir ?? await _downloadDirFor(target);
    final temp = await _diskSpaceProvider(tempPath);
    final library = await _diskSpaceProvider(target);
    final sameVolume = isSameVolume(
      tempPath,
      temp,
      target,
      library,
      isAndroid: Platform.isAndroid,
    );
    // שיא החיבור מסתיים לפני החילוץ; רק הארכיונים המחוברים נשארים לחילוץ.
    return insufficientSpaceMessage([
      if (sameVolume)
        VolumeSpaceNeed(
          label: 'הורדה וחילוץ הספרייה',
          volumeId: library.volumeId,
          requiredBytes: withSafetyMargin(
            math.max(
              downloadSpace.peak,
              downloadSpace.retained + peakExtractionGrowth(sizes),
            ),
          ),
          freeBytes: library.freeBytes,
        )
      else ...[
        VolumeSpaceNeed(
          label: 'קבצי ההורדה הזמניים',
          volumeId: null,
          requiredBytes: withSafetyMargin(downloadSpace.peak),
          freeBytes: temp.freeBytes,
        ),
        VolumeSpaceNeed(
          label: 'תיקיית הספרייה',
          volumeId: null,
          requiredBytes: withSafetyMargin(
            sizes.fold<int>(0, (sum, s) => sum + s.extracted),
          ),
          freeBytes: library.freeBytes,
        ),
      ],
    ]);
  }

  /// ה-DB גדול ומפוצל: קוראים רק כותרת 18 בייטים של החלק הראשון.
  /// לנכסים קטנים אחרים בודקים כרגיל את כל ה-frames.
  Future<int?> _probeArchiveContentSize(_DownloadAsset asset) async {
    if (asset.isMainDb) {
      final split = asset.split;
      final url = split != null && split.parts.isNotEmpty
          ? split.parts.first.downloadUrl
          : asset.resolvedUrl ?? asset.url;
      return probeZstdFrameContentSize(
        url,
        client: _httpClient,
        timeout: downloadConnectTimeout,
      );
    }
    if (asset.split != null ||
        asset.compressedSize <= 0 ||
        asset.compressedSize > zstdSizeProbeMaxBytes) {
      return null;
    }
    final url = asset.resolvedUrl;
    if (url == null) return null;
    try {
      final response = await sendGetFollowingRedirects(
        createDownloadClient(_httpClient),
        Uri.parse(url),
        headers: {'Range': 'bytes=0-${asset.compressedSize - 1}'},
        stallTimeout: downloadConnectTimeout,
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.stream.listen((_) {}).cancel();
        return null;
      }
      return await readZstdArchiveContentSize(
        response.stream,
        compressedSize: asset.compressedSize,
      ).timeout(downloadConnectTimeout);
    } catch (_) {
      return null;
    }
  }

  Future<void> _onCheckDiskSpaceRequested(
    CheckDiskSpaceRequested event,
    Emitter<EmptyLibraryState> emit,
  ) async {
    _downloadDisabledReason = await _checkSpaceForDownload();
    if (state is EmptyLibraryInitial) {
      emit(
        EmptyLibraryInitial(downloadDisabledReason: _downloadDisabledReason),
      );
    } else if (state is EmptyLibraryError) {
      emit(
        _error(
          errorMessage: state.errorMessage,
          selectedPath: state.selectedPath,
        ),
      );
    }
  }

  /// שומר את מיקום האחסון שנבחר ומריץ מחדש את בדיקת המקום הפנוי עבור היעד
  /// החדש (הורדה וחילוץ ינותבו לשם דרך getDefaultLibraryPath).
  Future<void> _onStorageLocationSelected(
    StorageLocationSelected event,
    Emitter<EmptyLibraryState> emit,
  ) async {
    await AppPaths.setAndroidLibraryRoot(event.libraryRoot);
    _downloadDisabledReason = await _checkSpaceForDownload();
    emit(EmptyLibraryInitial(downloadDisabledReason: _downloadDisabledReason));
  }
}
