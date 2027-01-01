part of 'empty_library_bloc.dart';

extension EmptyLibraryAssets on EmptyLibraryBloc {
  Future<void> _downloadAndExtractAssets({
    required List<_DownloadAsset> assets,
    required int grandTotal,
    required String libraryPath,
    required _EtaLine eta,
    required Emitter<EmptyLibraryState> emit,
  }) async {
    var downloadedBase = 0;
    for (final asset in assets) {
      _checkDownloadCancelled();
      if (!asset.skipped) {
        try {
          await _downloadAsset(
            asset: asset,
            cumulativeBase: downloadedBase,
            grandTotal: grandTotal,
            eta: eta,
            emit: emit,
          );
        } catch (e) {
          eta.estimator?.endPhase();
          if (e is PatchDownloadCancelled) rethrow;
          if (!asset.optional) rethrow;
          debugPrint('הורדת ${asset.tempFileName} (אופציונלי) נכשלה: $e');
          asset.skipped = true;
          eta.estimator?.dropPhase(asset.extractPhase.id);
        }
      }
      downloadedBase += asset.compressedSize;
      // נכס אופציונלי שדולג/נכשל לא פלט את המשקל שלו — משלימים את הפס כדי
      // שלא ייתקע מתחת ל-100% לפני המעבר לחילוץ (best-effort: שקוף למשתמש).
      if (asset.skipped && grandTotal > 0) {
        emit(
          EmptyLibraryDownloading(
            progress: (downloadedBase / grandTotal).clamp(0.0, 1.0),
            message: asset.downloadTitle,
          ),
        );
      }
    }

    eta.estimator?.finishDownload();

    // שלב 2 — חילוץ כל הקבצים יחד (פס מאוחד, משוקלל לפי הגודל הדחוס)
    var extractBase = 0;
    for (final asset in assets) {
      _checkDownloadCancelled();
      if (!asset.skipped) {
        try {
          await _extractAsset(
            asset: asset,
            weightBase: extractBase,
            totalWeight: grandTotal,
            outputDir: libraryPath,
            eta: eta,
            emit: emit,
          );
        } catch (e) {
          if (e is PatchDownloadCancelled) rethrow;
          if (!asset.optional) rethrow;
          debugPrint('חילוץ ${asset.tempFileName} (אופציונלי) נכשל: $e');
          asset.skipped = true;
        } finally {
          eta.estimator?.endPhase();
        }
      }
      extractBase += asset.compressedSize;
    }
  }

  /// מוריד קובץ דחוס יחיד (עם resume) ומדווח התקדמות מאוחדת על פני כל
  /// הקבצים: [cumulativeBase] = סכום הגדלים הדחוסים של הקבצים שכבר הורדו
  /// במלואם, [grandTotal] = סך הגדלים הדחוסים של כל הקבצים.
  Future<void> _downloadAsset({
    required _DownloadAsset asset,
    required int cumulativeBase,
    required int grandTotal,
    required _EtaLine eta,
    required Emitter<EmptyLibraryState> emit,
  }) async {
    final tempPath = _downloadPathOf(asset);
    final tempFile = File(tempPath);
    final identity = asset.identity ??=
        '${asset.resolvedUrl}|${asset.compressedSize}';

    // הבייטים שהיו כבר על הדיסק כשההורדה חודשה (0 = הורדה חדשה). נקבע סופית
    // אחרי טיפול בקוד התגובה, ומשמש להצגת חיווי "ממשיך הורדה".
    var resumeFromBytes = await _reusableDownloadOffset(
      tempFile,
      identity,
      asset.compressedSize,
    );

    final split = asset.split;
    // סופי החלקים (פרט לאחרון): אחרי כל אחד יש שקט ידוע עד תחילת החלק הבא.
    final partEnds = <int>{};
    if (split != null) {
      var end = 0;
      for (final part in split.parts.take(split.parts.length - 1)) {
        partEnds.add(end += part.size);
      }
    }
    var downloadedBytes = 0;
    var sawProgress = false;
    var postDownloadStarted = false;
    // תחילת האימות הרץ (צירוף הטווחים ו-sha256 של חלק או של הקובץ); null
    // כשאין אימות מדווח כעת.
    int? verifyFrom;

    // מדווח התקדמות מאוחדת לפי הבייטים שהורדו עד כה בקובץ הנוכחי.
    void emitProgress() {
      if (grandTotal <= 0) {
        emit(
          EmptyLibraryDownloading(progress: 0.0, message: asset.downloadTitle),
        );
        return;
      }
      final cumulative = cumulativeBase + downloadedBytes;
      final etaText = eta.estimator?.statusText();
      final etaLine = etaText != null ? '\n$etaText' : '';
      final resumeLine = resumeFromBytes > 0
          ? '\nממשיך הורדה מ-${formatMegabytesLtr(resumeFromBytes)}'
          : '';
      emit(
        EmptyLibraryDownloading(
          progress: (cumulative / grandTotal).clamp(0.0, 1.0),
          message:
              '${asset.downloadTitle}$resumeLine\n'
              '${formatMegabytesProgressHebrew(cumulative, grandTotal)}$etaLine',
        ),
      );
    }

    // המונה כולל בייטים שכבר היו על הדיסק; המעריך מבחין בהם לפי הקפיצה.
    void onProgress(int downloaded) {
      final firstReport = !sawProgress;
      sawProgress = true;
      downloadedBytes = downloaded;
      final estimator = eta.estimator;
      if (verifyFrom != null) {
        verifyFrom = null;
        estimator?.endPhase();
      }
      if (estimator != null) {
        // הקובץ השלם לא אומת ומורד מחדש — חוזרים למצב הורדה רגיל.
        if (postDownloadStarted && downloaded < asset.compressedSize) {
          postDownloadStarted = false;
          estimator.endPhase();
        }
        estimator.addProgress(cumulativeBase + downloaded, grandTotal);
        if (!postDownloadStarted && downloaded >= asset.compressedSize) {
          postDownloadStarted = true;
          if (firstReport && (split != null || asset.sha256 != null)) {
            // קובץ שכבר היה שלם על הדיסק מאומת ממנו בלי דיווח התקדמות.
            estimator.startPhase(asset.hashPhase, tracksProgress: false);
          } else {
            estimator.pause();
          }
        } else if (partEnds.contains(downloaded)) {
          estimator.pause();
        }
      }
      emitProgress();
    }

    // בלי זה הפס עומד והזמן הנותר קפוא לאורך כל האימות (בחלק של ~2GB: עשרות
    // שניות). [total] בנכס מפוצל הוא גודל הארכיון כולו, ו-[verified] נמדד
    // מתחילתו.
    void onVerifyProgress(int verified, int total) {
      final estimator = eta.estimator;
      final from = verifyFrom;
      if (from == null) {
        // בדיווח מפוצל total הוא גודל הארכיון, אך האימות מתבצע לחלק יחיד.
        final phaseEnd = split == null
            ? total
            : partEnds.firstWhere(
                (end) => end >= verified,
                orElse: () => split.size,
              );
        if (phaseEnd <= verified || partEnds.contains(verified)) {
          emitProgress();
          return;
        }
        verifyFrom = verified;
        estimator?.startPhase(
          EtaPhase(asset.hashPhase.id, EtaPhaseKind.hash, phaseEnd - verified),
        );
      }
      estimator?.phaseProgress(verified - (from ?? verified));
      emitProgress();
    }

    eta.refresh = emitProgress;
    eta.estimator?.pause();

    // מנקה sidecar מהפורמט המקומי הישן. מכאן ואילך PatchDownloader מנהל
    // Range/If-Range, אימות 206/416, גודל, timeout וסגירת משאבים במקום אחד.
    await deleteDownloadSidecar(tempPath);
    final downloader = _createDownloader();
    await DownloadNetworkPolicy.instance.runResumable(
      () async {
        if (split != null) {
          // החלקים הם הארכיון: החילוץ קורא אותם ישירות, בלי עותק מחובר.
          asset.sourcePaths = await downloader.downloadSplitParts(
            split: split,
            destPath: tempPath,
            resumeToken: identity,
            onProgress: (downloaded, _) => onProgress(downloaded),
            onVerifyProgress: onVerifyProgress,
            isCancelled: () => _isDownloadCancelled,
          );
        } else {
          await downloader.downloadToFile(
            url: asset.resolvedUrl!,
            destPath: tempPath,
            expectedSize: asset.compressedSize > 0
                ? asset.compressedSize
                : null,
            expectedSha256: asset.sha256,
            resumeToken: identity,
            onProgress: (downloaded, _) => onProgress(downloaded),
            onVerifyProgress: onVerifyProgress,
            isCancelled: () => _isDownloadCancelled,
          );
        }
      },
      checkCancelled: _checkDownloadCancelled,
      onWaiting: () {
        eta.estimator?.pause();
        emit(
          EmptyLibraryDownloading(
            progress: grandTotal > 0
                ? ((cumulativeBase + downloadedBytes) / grandTotal).clamp(
                    0.0,
                    1.0,
                  )
                : 0,
            message: CommonMessages.waitingForWifi,
            cancellable: true,
          ),
        );
      },
    );
    eta.estimator
      ?..endPhase()
      ..pause();
  }

  /// המוריד של ההתקנה; גם אומדן המקום נשען עליו, כדי שתכנית הטווחים תהיה זהה.
  PatchDownloader _createDownloader() => PatchDownloader(
    decompress: (_) async => null,
    httpClient: createDownloadClient(_httpClient),
    connectTimeout: downloadConnectTimeout,
    stallTimeout: EmptyLibraryBloc._downloadStallTimeout,
  );

  Future<int> _reusableDownloadOffset(
    File file,
    String identity,
    int expectedSize,
  ) async {
    return reusableDownloadBytes(file.path, identity, expectedSize);
  }

  /// מחלץ קובץ דחוס יחיד ומדווח התקדמות מאוחדת, משוקללת לפי הגודל הדחוס
  /// ([weightBase] = סכום הגדלים של הקבצים שכבר חולצו, [totalWeight] = סך
  /// הכול). החילוץ מדווח לפי בייטים דחוסים שנקראו, ולכן שקלול לפי הגודל
  /// הדחוס נותן פס התקדמות לינארי ומדויק על פני שלושת הקבצים.
  Future<void> _extractAsset({
    required _DownloadAsset asset,
    required int weightBase,
    required int totalWeight,
    required String outputDir,
    required _EtaLine eta,
    required Emitter<EmptyLibraryState> emit,
  }) async {
    final tempPath = _downloadPathOf(asset);
    var assetProgress = 0.0;

    void emitProgress() {
      final combined = totalWeight > 0
          ? ((weightBase + asset.compressedSize * assetProgress) / totalWeight)
                .clamp(0.0, 1.0)
          : assetProgress;
      final etaText = eta.estimator?.statusText();
      emit(
        EmptyLibraryExtracting(
          selectedPath: tempPath,
          progress: combined,
          cancellable: true,
          message: etaText != null
              ? '${asset.extractTitle}\n$etaText'
              : asset.extractTitle,
        ),
      );
    }

    void report(double progress) {
      assetProgress = progress;
      eta.estimator?.phaseProgress((asset.compressedSize * progress).round());
      emitProgress();
    }

    eta.estimator?.startPhase(asset.extractPhase, tracksProgress: true);
    eta.refresh = emitProgress;
    report(0.0);
    _checkDownloadCancelled();

    try {
      if (asset.isTar) {
        await _extractTalmudDownload(
          tempPath,
          outputDir,
          report,
          asset.sha256 ?? asset.releaseTag,
        );
      } else if (!asset.isCompressed) {
        // קובץ לא דחוס (lexical.db) — מועתק מ-temp ליעד ללא חילוץ.
        final outputPath = path.join(outputDir, asset.outputFileName!);
        String? digest;
        await _writeDbAtomically(
          outputPath,
          (staged) async {
            digest = await _copyDownloadedFile(tempPath, staged, report);
            if (asset.sha256 != null && digest != asset.sha256) {
              throw const FormatException('SHA-256 של הקובץ המועתק אינו תואם');
            }
          },
          verifySchema: false,
          maxOutputBytes: maxExtractedBytes,
          isCancelled: () => _isDownloadCancelled,
        );
        // בלי סימון גרסה, בדיקת העדכון הבאה תוריד את המילון מחדש בכל הפעלה.
        final version = asset.sha256 ?? asset.releaseTag ?? digest;
        if (asset.outputFileName == DatabaseConstants.lexicalDatabaseFileName) {
          if (version != null) {
            await MagicDictionaryDownloader.writeVersionMarker(
              outputPath,
              version,
            );
          } else {
            await MagicDictionaryDownloader.writeFileDigestMarker(outputPath);
          }
        }
        report(1.0);
      } else {
        final outputPath = path.join(outputDir, asset.outputFileName!);

        if (asset.isMainDb) {
          // הסגירה משחררת את ה-handle של seforim.db לפני מחיקתו והחלפתו;
          // מחיקת shm/wal (בתוך ההעברה האטומית) מונעת מ-SQLite לקרוא WAL ישן.
          await SqliteDataProvider.instance.dispose();
        }
        final split = asset.split;
        final parts = asset.sourcePaths;
        await _writeDbAtomically(
          outputPath,
          (dbTempPath) => split != null && parts != null
              ? _extractCompressedParts(
                  parts,
                  dbTempPath,
                  expectedSize: split.size,
                  expectedSha256: split.sha256,
                  onProgress: report,
                  maxOutputBytes: maxExtractedBytes,
                  isCancelled: () => _isDownloadCancelled,
                )
              : _extractCompressedDatabase(
                  tempPath,
                  dbTempPath,
                  report,
                  maxOutputBytes: maxExtractedBytes,
                  isCancelled: () => _isDownloadCancelled,
                ),
          verifySchema: asset.isMainDb,
          maxOutputBytes: maxExtractedBytes,
          isCancelled: () => _isDownloadCancelled,
        );
      }
    } on Exception catch (e) {
      if (asset.split != null) {
        // גודל/sha256 של השלם, פענוח או בדיקת התקינות נכשלו: בתי החלקים
        // נשמרים, אך הניסיון הבא מאמת כל חלק מחדש ומוריד רק חלק פגום — כמו
        // כשל חיבור החלקים עד כה.
        if (e is FormatException || e is PatchDownloadException) {
          await PatchDownloader.invalidateSplitParts(tempPath);
        }
      } else if (e is FormatException) {
        // חילוץ שנכשל על קובץ שלם (פגום/franken) משאיר temp שיגרום לדילוג על
        // ההורדה בניסיון הבא ולולאה אינסופית — מוחקים כדי לכפות הורדה מחדש.
        await deleteDownloadWithSidecars(tempPath);
      }
      rethrow;
    }

    // מחיקת קובץ ה-temp (או חלקי הנכס המפוצל) לאחר חילוץ מוצלח.
    if (asset.split != null) {
      await PatchDownloader.deleteSplitDownload(tempPath);
    }
    await deleteDownloadWithSidecars(tempPath);
  }

  Future<String> _copyDownloadedFile(
    String source,
    String output,
    void Function(double) onProgress,
  ) async {
    _checkDownloadCancelled();
    final sourceFile = File(source);
    final expected = await sourceFile.length();
    if (expected > maxExtractedBytes) {
      throw ZstdOutputLimitExceeded(maxExtractedBytes);
    }
    final hash = Sha256Stream();
    RandomAccessFile? target;
    var written = 0;
    try {
      final out = target = await File(output).open(mode: FileMode.write);
      await for (final bytes in sourceFile.openRead()) {
        _checkDownloadCancelled();
        if (bytes.length > maxExtractedBytes - written) {
          throw ZstdOutputLimitExceeded(maxExtractedBytes);
        }
        if (bytes.length > expected - written) {
          throw const FormatException('קובץ המקור השתנה בזמן ההעתקה');
        }
        await out.writeFrom(bytes);
        hash.add(bytes);
        written += bytes.length;
        onProgress(expected == 0 ? 1 : written / expected);
        _checkDownloadCancelled();
      }
      if (written != expected) {
        throw const FormatException('קובץ המקור השתנה בזמן ההעתקה');
      }
      await out.flush();
      _checkDownloadCancelled();
      return hash.close();
    } finally {
      await target?.close();
      hash.dispose();
    }
  }

  Future<void> _extractTalmudDownload(
    String archive,
    String outputDir,
    void Function(double) onProgress,
    String? version,
  ) async {
    final staging = await Directory(outputDir).createTemp('.talmud-extract-');
    try {
      await _extractTarArchive(
        archive,
        staging.path,
        onProgress,
        maxOutputBytes: maxExtractedBytes,
        isCancelled: () => _isDownloadCancelled,
      );
      _checkDownloadCancelled();
      final entries = await staging.list(followLinks: false).toList();
      final name = DatabaseConstants.talmudBavliFolderName;
      if (entries.length != 1 ||
          entries.single is! Directory ||
          path.basename(entries.single.path) != name) {
        throw const FormatException('ארכיון התלמוד מכיל תיקיית שורש לא צפויה');
      }
      await EmptyLibraryBloc._writeTalmudVersionMarker(staging.path, version);
      final target = Directory(path.join(outputDir, name));
      final previous = Directory('${target.path}.replaced');
      if (!await EmptyLibraryBloc._recoverLegacyTalmudReplacement(outputDir)) {
        return;
      }
      final hadPrevious = await target.exists();
      if (hadPrevious) {
        await CompanionAssetsService.preserveTalmudEntries(
          target.list(followLinks: false),
          Directory(path.join(staging.path, name)),
          maxOutputBytes: maxExtractedBytes,
          isCancelled: () => _isDownloadCancelled,
        );
      }
      _checkDownloadCancelled();
      final expectedTargetType = hadPrevious
          ? FileSystemEntityType.directory
          : FileSystemEntityType.notFound;
      if (FileSystemEntity.typeSync(previous.path, followLinks: false) !=
              FileSystemEntityType.notFound ||
          FileSystemEntity.typeSync(target.path, followLinks: false) !=
              expectedTargetType) {
        return;
      }
      if (hadPrevious) target.renameSync(previous.path);
      try {
        Directory(path.join(staging.path, name)).renameSync(target.path);
      } catch (_) {
        if (hadPrevious) previous.renameSync(target.path);
        rethrow;
      }
      if (hadPrevious) await EmptyLibraryBloc._deleteEntity(previous.path);
    } finally {
      await EmptyLibraryBloc._deleteEntity(staging.path);
    }
  }
}
