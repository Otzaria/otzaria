part of 'semantic_search_repository.dart';

/// התקנה ועדכון של סט במבנה של המנוע: המנוע מאתר, מוריד, מאמת ומחליף, וכאן
/// ההסכמה, התדירות, ההתקדמות והכשלים.
extension SemanticKeyedUpdate on SemanticSearchRepository {
  Future<void> _performKeyedJob(KeyedVectorsUpdate update) async {
    final offline = _settings.isOfflineMode;
    final prepared = await _preparedMirror();
    if (offline && prepared == null) {
      return _skipOrThrow(SemanticFailureKind.offline);
    }
    if (_moveInProgress) return _skipOrThrow(SemanticFailureKind.libraryMoving);
    final due = await _keyedUpdateDue();
    if (!due && prepared == null) return;
    await (due ? _refreshCatalog() : _loadCatalog());
    if (_jobCancel.isCancelled) return;
    final target = await _keyedTarget();
    final installed = _vectors = target.installed;
    if (installed.present &&
        installed.libraryVersion == target.version &&
        !isCatalogSwitchPending &&
        !_needsRepair &&
        !_repairModel) {
      _unpublishedVersion = null;
      if (prepared != null) await _removePrepared(prepared, target.version);
      return;
    }
    // בלי רכיב ההרצה הנתונים אינם שמישים; עדיף להיכשל לפני הורדה של כ-3GB.
    if (_onnxRuntimePath() == null) {
      throw const SemanticFailure(
        SemanticFailureKind.onnxRuntimeMissing,
        'the bundled ONNX Runtime library is missing',
      );
    }
    if (prepared != null &&
        await _installPrepared(update, target, prepared, offline: offline)) {
      return;
    }
    if (_jobCancel.isCancelled || !due) return;
    if (offline) return _skipOrThrow(SemanticFailureKind.offline);
    final client = http.Client();
    try {
      await _updateKeyedSet(update, target, client: client);
    } finally {
      client.close();
    }
  }

  /// הנתונים שמסייע ההורדה או המתקין הניחו ליד תיקיית הספרייה, או `null`:
  /// מראה עם אינדקס, או קובצי ה-release של הסט כמות שהם.
  Future<LibraryMirror?> _preparedMirror({bool verify = true}) async {
    final directory = SemanticStagedImport.directoryOf(await _basePaths());
    final index = File(p.join(directory, LibraryMirror.indexFileName));
    try {
      if (await index.exists()) return await LibraryMirror.open(directory);
      final vectors = p.join(directory, kSemanticImportVectorsFolderName);
      if (!await Directory(vectors).exists()) return null;
      await _loadCatalog();
      final profile = _requestedCatalog;
      final version = await _libraryVersion();
      if (profile == null || version == null) return null;
      return await preparedKeyedMirror(
        directory,
        profile,
        version,
        verify: verify,
      );
    } on Exception catch (error, stackTrace) {
      if (error is! LibraryMirrorException && error is! FileSystemException) {
        rethrow;
      }
      SemanticSearchRepository._log('prepared data', error, stackTrace);
      return null;
    }
  }

  /// `true` כשהותקן הסט שבתיקייה המוכנה; הקבצים שלה נמחקים.
  Future<bool> _installPrepared(
    KeyedVectorsUpdate update,
    _KeyedTarget target,
    LibraryMirror prepared, {
    required bool offline,
  }) async {
    final client = LibraryMirrorHttpClient(prepared);
    try {
      if (!await _updateKeyedSet(
        update,
        target,
        client: client,
        fromDrive: true,
      )) {
        return false;
      }
    } on SemanticFailure catch (failure, stackTrace) {
      final fromFiles =
          failure.kind == SemanticFailureKind.network ||
          failure.kind == SemanticFailureKind.releaseMalformed;
      if (offline || !fromFiles) rethrow;
      SemanticSearchRepository._log('prepared data', failure, stackTrace);
      return false;
    } finally {
      client.close();
    }
    await _removePrepared(prepared, target.version);
    return true;
  }

  /// מוחק את מה שהאינדקס של [prepared] מונה, אלא אם יש שם סט לספרייה חדשה
  /// מ-[installed], שעוד לא הותקנה. האינדקס אחרון, כדי שאפשר יהיה להמשיך.
  Future<void> _removePrepared(LibraryMirror prepared, int installed) async {
    try {
      for (final list in prepared.releaseLists) {
        final releases = jsonDecode(await File(list).readAsString()) as List;
        for (final release in releases) {
          final tag = _setTag.firstMatch('${(release as Map)['tag_name']}');
          if (tag != null && int.parse(tag[1]!) > installed) return;
        }
      }
      await SemanticStagedImport.deleteFiles(prepared.rootPath, [
        ...prepared.paths,
        p.join(prepared.rootPath, LibraryMirror.indexFileName),
      ]);
    } catch (error, stackTrace) {
      SemanticSearchRepository._log('cleanup', error, stackTrace);
    }
  }

  static final _setTag = RegExp(r'(?:^|-)v(\d+)-\d+$');

  /// התדירות נוגעת לסט שמשרת חיפוש. בלי סט כזה הנתונים חסרים למי שכבר הפעיל,
  /// ורק מי שבחר לעדכן בעצמו ממתין ללחיצה שלו.
  Future<bool> _keyedUpdateDue() async {
    if (_explicitUpdate || _needsRepair || _repairModel) return true;
    final frequency = _settings.updateFrequency;
    final directory = (await _paths()).vectorsDirectory;
    if (await _engineManaged(directory)) {
      return isSemanticRoutineUpdateDue(
        frequency: frequency,
        lastUpdate: _settings.lastVectorsUpdate,
        now: DateTime.now(),
      );
    }
    return frequency != SemanticUpdateFrequency.manual ||
        !await File(p.join(directory, 'CURRENT')).exists();
  }

  Future<_KeyedTarget> _keyedTarget() async {
    final paths = await _paths(model: modelChoice);
    final version = await _libraryVersion();
    if (version == null) {
      throw const SemanticFailure(SemanticFailureKind.libraryVersionUnknown);
    }
    final catalogue = _catalog?.current?.rawJson;
    if (catalogue == null || _requestedCatalog == null) {
      throw const SemanticFailure(SemanticFailureKind.modelSourceNotConfigured);
    }
    SemanticVectorsSummary installed;
    try {
      installed = await _backend.vectorsInfo(paths.vectorsDirectory);
    } on SemanticFailure catch (failure) {
      if (failure.kind != SemanticFailureKind.artifactCorrupt) rethrow;
      installed = SemanticVectorsSummary.absent;
      _needsRepair = true;
    }
    return (
      directory: paths.vectorsDirectory,
      version: version,
      catalogue: catalogue,
      installed: installed,
    );
  }

  /// `true` כשהותקן סט חדש.
  Future<bool> _updateKeyedSet(
    KeyedVectorsUpdate update,
    _KeyedTarget target, {
    required http.Client client,
    bool fromDrive = false,
    void Function(int received, int? total)? onProgress,
  }) async {
    final directory = target.directory;
    await _stopCompaction();
    if (_jobCancel.isCancelled) return false;
    await SemanticSearchRepository._ensureOwnedOrAbsent(
      directory,
      allowEmpty: true,
    );
    await markSemanticDirectory(directory);
    await _discardDamagedKeyedSet(directory);
    final modelInstalled = await Directory(
      _keyedModelDirectory(directory)!,
    ).exists();
    _jobFromStaged = fromDrive;
    _jobSteps = [
      if (!modelInstalled) SemanticDownloadItem.model,
      SemanticDownloadItem.vectors,
      SemanticDownloadItem.install,
    ];
    _jobModelBytes = modelInstalled ? 0 : _keyedModelBytes;
    void report(SemanticUpdateProgress progress) {
      if (_jobCancel.isCancelled || progress.bytesTotal == 0) return;
      _jobTotalBytes = progress.bytesTotal;
      final done = progress.bytesDone;
      switch (progress.phase) {
        case 'download':
          _reportProgress(
            done < _jobModelBytes
                ? SemanticDownloadItem.model
                : SemanticDownloadItem.vectors,
            done,
          );
          onProgress?.call(done, progress.bytesTotal);
        case 'install' when _jobPhase != SemanticAvailabilityPhase.installing:
          _setJob(
            SemanticAvailabilityPhase.installing,
            _progressOf(SemanticDownloadItem.install, done),
          );
      }
    }

    final SemanticUpdateOutcome outcome;
    try {
      outcome = await update(
        KeyedVectorsRequest(
          vectorsDir: directory,
          libraryVersion: target.version,
          libraryTag: fromDrive ? null : _libraryTagHint,
          catalogue: target.catalogue,
          client: client,
          localFiles: modelInstalled ? const {} : await _downloadedModelFiles(),
          fromDrive: fromDrive,
          cancel: _jobCancel,
          onProgress: report,
        ),
      );
    } on SemanticFailure catch (failure) {
      // המנוע בודק מקום לפני הווקטורים; דיסק שהתמלא בדרך הוא אצלו כשל כתיבה.
      final free = failure.kind == SemanticFailureKind.internal
          ? (await _diskSpace(directory)).freeBytes
          : -1;
      if (free < 0 || free >= _kDiskFullBytes) rethrow;
      throw SemanticFailure(
        SemanticFailureKind.insufficientDiskSpace,
        failure.message,
      );
    }
    if (!fromDrive) _unpublishedVersion = outcome.unpublishedVersion;
    if (!outcome.updated && outcome.model?.downloaded != true) return false;
    _needsRepair = false;
    _repairModel = false;
    _reopenSet = true;
    _invalidateCoveredBooks();
    _vectors = await _backend.vectorsInfo(directory);
    if (outcome.updated) {
      _lastFailure = null;
      _unpublishedVersion = null;
      await _settings.setLastVectorsUpdate(DateTime.now());
    }
    return outcome.updated;
  }

  /// סט או מודל שלא נפתחו נראים למנוע מותקנים; בלי ההצבעה אליהם הוא מתקין
  /// אותם מחדש.
  Future<void> _discardDamagedKeyedSet(String directory) async {
    if (_needsRepair) {
      for (final pointer in const ['CURRENT', 'PREVIOUS']) {
        final file = File(p.join(directory, pointer));
        if (await file.exists()) await file.delete();
      }
    }
    if (_repairModel) {
      final model = Directory(_keyedModelDirectory(directory)!);
      if (await model.exists()) await model.delete(recursive: true);
    }
  }

  /// קובצי המודל שהמשתמש כבר הוריד לסט במבנה הקודם, לפי כתובת ההורדה שלהם.
  Future<Map<String, File>> _downloadedModelFiles() async {
    final release = _requestedCatalog?.release;
    if (release == null || _repairModel) return const {};
    final directory = (await _paths(model: modelChoice)).modelDirectory;
    final found = <String, File>{};
    for (final file in [release.graph, release.tokenizer]) {
      final local = File(p.join(directory, file.name));
      if (await local.exists() &&
          await _verifyModelFile(
            local.path,
            file.size,
            file.sha256,
          )) {
        found['${release.baseUrl}/${file.name}'] = local;
      }
    }
    return found;
  }

  /// המודל של הקטלוג, כפי שהמנוע מתקין אותו לצד הסט.
  String? _keyedModelDirectory(String vectorsDirectory) {
    final checksum = _requestedCatalog?.identity
        .packageFor(SemanticQuantization.int8)
        ?.checksum;
    return checksum == null
        ? null
        : p.join(vectorsDirectory, 'models', checksum);
  }

  int get _keyedModelBytes => switch (_requestedCatalog?.release) {
    null => 0,
    final release => [
      release.graph,
      release.tokenizer,
      release.identity,
      release.license,
      ?release.notice,
    ].fold(0, (sum, file) => sum + file.size),
  };

  /// אחרי שהסט של המנוע נפתח: המודלים וההורדות של המבנה הקודם מיותרים.
  Future<void> _removeSegmentSetLeftovers() async {
    try {
      final paths = await _paths();
      for (final dir in [
        ..._modelDirectories(paths),
        paths.vectorsDownloadDirectory,
      ]) {
        if (_moveInProgress || _removingData) return;
        await deleteSemanticOwnedDirectory(
          dir,
          allowVectorMarkers: dir == paths.vectorsDownloadDirectory,
        );
      }
      await _staged.deleteSegmentData();
    } on FileSystemException catch (error, stackTrace) {
      SemanticSearchRepository._log('cleanup', error, stackTrace);
    }
  }

  // ── כונן העדכון ─────────────────────────────────────────────────────────

  /// יעד העדכון מהכונן, או `null` כשהמשתמש לא הפעיל, עצר, או שהכול מעודכן.
  Future<_KeyedTarget?> _keyedMirrorTarget() async {
    if (!_isPlatformSupported() ||
        !_settings.dataEnabled ||
        _settings.downloadPaused ||
        _moveInProgress ||
        _removingData ||
        !_isConsentGranted() ||
        _onnxRuntimePath() == null) {
      return null;
    }
    final target = await _keyedTarget();
    return target.installed.present &&
            !_needsRepair &&
            target.installed.libraryVersion >= target.version
        ? null
        : target;
  }

  /// תג הסט שבכונן שיותקן, או `null`.
  Future<String?> _keyedMirrorOffer(
    KeyedVectorsUpdate update,
    SemanticMirrorSource source,
  ) async {
    final target = await _localStep(_keyedMirrorTarget);
    if (target == null) return null;
    try {
      final outcome = await update(
        KeyedVectorsRequest(
          vectorsDir: target.directory,
          libraryVersion: target.version,
          catalogue: target.catalogue,
          client: source.client!,
          fromDrive: true,
          checkOnly: true,
          cancel: SemanticCancelHandle(),
        ),
      );
      final releases = outcome.plan?.releases ?? const [];
      if (releases.isNotEmpty) return releases.last.releaseTag;
    } on SemanticFailure catch (failure, stackTrace) {
      Error.throwWithStackTrace(_keyedMirrorFailure(failure), stackTrace);
    }
    await _failOnUnrecognizedVectors(source, target.version);
    return null;
  }

  Future<bool> _performKeyedMirrorJob(
    KeyedVectorsUpdate update,
    SemanticMirrorSource source,
    CompanionAssetStatusCallback? onStatus,
    void Function(int received, int? total)? onProgress,
  ) async {
    final target = await _localStep(_keyedMirrorTarget);
    if (target == null || _jobCancel.isCancelled) return false;
    _vectors = target.installed;
    onStatus?.call(
      LibraryMessages.mirrorSemanticCopying,
      CompanionAssetPhase.downloading,
    );
    try {
      return await _updateKeyedSet(
        update,
        target,
        client: source.client!,
        fromDrive: true,
        onProgress: onProgress,
      );
    } on SemanticFailure catch (failure, stackTrace) {
      Error.throwWithStackTrace(_keyedMirrorFailure(failure), stackTrace);
    }
  }

  /// בקשה שלא נענתה, כשהמקור הוא כונן, היא קובץ חסר או פגום בו.
  static Exception _keyedMirrorFailure(SemanticFailure failure) =>
      failure.kind == SemanticFailureKind.network
      ? CompanionSourceUnreadable(failure)
      : mirrorFailureOf(failure);
}

/// מתחת לזה כשל כתיבה באמצע ההתקנה הוא דיסק מלא.
const int _kDiskFullBytes = 64 << 20;

typedef _KeyedTarget = ({
  String directory,
  int version,
  String catalogue,
  SemanticVectorsSummary installed,
});
