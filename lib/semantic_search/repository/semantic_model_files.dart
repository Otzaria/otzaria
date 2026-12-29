part of 'semantic_search_repository.dart';

extension SemanticModelFiles on SemanticSearchRepository {
  /// קבצי רכיב החיפוש שחסרים (או פגומים בתיקון) ל-[quantization].
  Future<_ModelPlan> _missingModelFiles(
    SemanticPaths paths,
    SemanticQuantization quantization,
  ) async {
    final profile = _catalog?.forFolder(p.basename(paths.modelDirectory));
    final release = profile != null
        ? profile.release
        : _releasesForModel(paths.modelChoice)[quantization];
    if (release == null) {
      throw SemanticFailure(
        SemanticFailureKind.modelSourceNotConfigured,
        'no release for ${quantization.name}',
      );
    }
    final targets = [
      (file: release.graph, dest: paths.modelFile(quantization)),
      (file: release.tokenizer, dest: paths.tokenizerFile),
      (file: release.license, dest: paths.licenseFile),
      if (release.notice case final notice?)
        (file: notice, dest: p.join(paths.modelDirectory, notice.name)),
      if (!await File(paths.identityFile).exists())
        (file: release.identity, dest: paths.identityFile),
    ];
    final missing = <({SemanticModelFile file, String dest})>[];
    for (final target in targets) {
      if (!await File(target.dest).exists() ||
          (_repairModel &&
              !await _verifyModelFile(
                target.dest,
                target.file.size,
                target.file.sha256,
              ))) {
        missing.add(target);
      }
    }
    return (release: release, missing: missing);
  }

  Future<void> _ensureModel(
    SemanticPaths paths,
    SemanticModelIdentity identity,
    _ModelPlan model,
  ) async {
    final release = model.release;
    final missing = model.missing;
    await SemanticSearchRepository._ensureOwnedOrAbsent(
      paths.modelDirectory,
      allowEmpty: true,
      allowVectorMarkers: false,
    );
    await markSemanticDirectory(paths.modelDirectory);
    final identityFile = File(paths.identityFile);
    var done = 0;
    for (final target in missing) {
      // הורדה לשם זמני: קובץ חלקי בשם הסופי היה נחשב מותקן.
      final partial = '${target.dest}.part';
      final before = done;
      _reportProgress(SemanticDownloadItem.model, before, force: true);
      await _fetchModelFile(release, target.file, partial, before);
      done += target.file.size;
      if (target.file == release.identity) {
        await SemanticSearchRepository._checkPublishedIdentity(
          partial,
          identity,
        );
        await CompanionAssetsService.discardDownload(partial);
      } else {
        await File(partial).rename(target.dest);
        await CompanionAssetsService.discardDownload(partial);
      }
    }
    _repairModel = false;
    // המנוע מקבל את הנכס המצורף; העותק שבתיקייה תמיד זהה לו.
    if (!await identityFile.exists() ||
        await identityFile.readAsString() != identity.rawJson) {
      await identityFile.writeAsString(identity.rawJson, flush: true);
    }
  }

  Future<void> _removeLegacyModels(
    SemanticPaths paths,
    SemanticQuantization selected,
    SemanticModelRelease release,
    SemanticModelIdentity identity,
  ) async {
    bool cancelled() =>
        _jobCancel.isCancelled ||
        _moveInProgress ||
        _removingData ||
        selected != quantization ||
        !_isConsentGranted();

    final List<String> owned;
    try {
      if (cancelled()) return;
      owned = [
        for (final dir in paths.legacyModelDirectories)
          if (await isSemanticOwnedDirectory(dir, allowVectorMarkers: false))
            dir,
      ];
      if (owned.isEmpty ||
          !await isSemanticOwnedDirectory(
            paths.modelDirectory,
            allowVectorMarkers: false,
          ) ||
          await File(paths.identityFile).readAsString() != identity.rawJson ||
          await SemanticSearchRepository._hasLinkedModelFiles(paths) ||
          cancelled()) {
        return;
      }
      // קובץ שכבר קיים לא בהכרח אומת בעבודת ההורדה הזאת.
      if (!await _verifyModelFile(
            paths.modelFile(selected),
            release.graph.size,
            release.graph.sha256,
          ) ||
          cancelled() ||
          !await _verifyModelFile(
            paths.tokenizerFile,
            release.tokenizer.size,
            release.tokenizer.sha256,
          )) {
        return;
      }
    } on FileSystemException catch (error, stackTrace) {
      SemanticSearchRepository._log('cleanup', error, stackTrace);
      return;
    }
    for (final dir in owned) {
      if (cancelled()) return;
      try {
        await deleteSemanticOwnedDirectory(
          dir,
          allowVectorMarkers: false,
          isCancelled: cancelled,
        );
      } on FileSystemException catch (error, stackTrace) {
        SemanticSearchRepository._log('cleanup', error, stackTrace);
      }
    }
  }

  /// [file] אל [partial]; אם הורדתו נכשלה (לא בביטול) ויש לו zip — ממנו.
  Future<void> _fetchModelFile(
    SemanticModelRelease release,
    SemanticModelFile file,
    String partial,
    int before,
  ) async {
    void progress(int received, int? _) =>
        _reportProgress(SemanticDownloadItem.model, before + received);
    bool cancelled() => _jobCancel.isCancelled;
    try {
      await _fetch(
        url: release.urlOf(file),
        destPath: partial,
        resumeIdentity: file.sha256,
        expectedSize: file.size,
        expectedSha256: file.sha256,
        onProgress: progress,
        isCancelled: cancelled,
      );
      return;
    } catch (error, stackTrace) {
      final zipped = file.zipped;
      if (zipped == null ||
          cancelled() ||
          SemanticSearchRepository._isCancellation(error)) {
        rethrow;
      }
      SemanticSearchRepository._log(
        'download ${file.name}; trying ${zipped.name}',
        error,
        stackTrace,
      );
    }
    final zipped = file.zipped!;
    await CompanionAssetsService.discardDownload(partial);
    final archive = '${p.withoutExtension(partial)}.zip.part';
    await _fetch(
      url: release.urlOf(zipped),
      destPath: archive,
      resumeIdentity: zipped.sha256,
      expectedSize: zipped.size,
      expectedSha256: zipped.sha256,
      onProgress: progress,
      isCancelled: cancelled,
    );
    try {
      await _unzipModelFile(archive, file, partial);
    } finally {
      await CompanionAssetsService.discardDownload(archive);
    }
  }
}
