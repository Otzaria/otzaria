import 'package:otzaria/search/search_engine_gateway.dart'
    show SearchSnapshotEngineOperations;
import 'package:otzaria/search/search_repository.dart' show SearchRepository;
import 'package:otzaria/semantic_search/models/semantic_plugin_types.dart';

import 'dart:async';
import 'dart:convert' show jsonDecode;
import 'dart:io';
import 'dart:isolate';
import 'dart:math' show min;
import 'dart:typed_data';

import 'package:archive/archive.dart' show ZipDecoder;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/library_update/mirror/library_mirror.dart';
import 'package:otzaria/library_update/mirror/library_mirror_http_client.dart';
import 'package:otzaria/library_update/mirror/mirror_companion_gate.dart'
    show logCompanionGateIssue;
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:otzaria/library_update/services/github_rate_limit.dart';
import 'package:otzaria/library_update/services/update_error_log.dart';
import 'package:otzaria/semantic_search/models/semantic_search_request.dart';
import 'package:otzaria/search_feedback/search_feedback_api.dart';
import 'package:otzaria/search_feedback/search_feedback_service.dart';
import 'package:otzaria/semantic_search/engine/keyed_vectors_updater.dart';
import 'package:otzaria/semantic_search/engine/semantic_engine_backend.dart';
import 'package:otzaria/semantic_search/models/semantic_availability.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/models/semantic_model_identity.dart';
import 'package:otzaria/semantic_search/models/semantic_model_release.dart';
import 'package:otzaria/semantic_search/models/semantic_paths.dart';
import 'package:otzaria/semantic_search/models/semantic_update_frequency.dart';
import 'package:otzaria/semantic_search/models/semantic_vectors_family.dart';
import 'package:otzaria/semantic_search/models/semantic_vectors_release.dart';
import 'package:otzaria/semantic_search/onnx_runtime_locator.dart';
import 'package:otzaria/semantic_search/repository/semantic_data_ownership.dart';
import 'package:otzaria/semantic_search/repository/semantic_download_client.dart';
import 'package:otzaria/semantic_search/repository/semantic_drive_files.dart';
import 'package:otzaria/semantic_search/repository/semantic_catalog_store.dart';
import 'package:otzaria/semantic_search/models/semantic_import_layout.dart';
import 'package:otzaria/semantic_search/models/semantic_model_catalog.dart';
import 'package:otzaria/semantic_search/repository/semantic_mirror_source.dart';
import 'package:otzaria/semantic_search/repository/semantic_prepared_set.dart';
import 'package:otzaria/semantic_search/repository/semantic_platform_support.dart';
import 'package:otzaria/semantic_search/repository/semantic_release_locator.dart';
import 'package:otzaria/semantic_search/repository/semantic_settings_store.dart';
import 'package:otzaria/semantic_search/repository/semantic_staged_import.dart';
import 'package:otzaria/semantic_search/services/semantic_data_failure_log.dart';
import 'package:otzaria/services/data_collection_service.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/utils/file/disk_free_space.dart';
import 'package:otzaria/utils/file/native_sha256.dart';
import 'package:otzaria/utils/file/zip_entry_io.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_types.dart'
    show
        SemanticHighlightTarget,
        SemanticPassageHighlight,
        SemanticRetrievalMode;
import 'package:otzaria_search/semantic_search.dart'
    show SemanticUpdateOutcome, SemanticUpdateProgress;
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart'
    show PatchDownloadCancelled, PatchDownloadException, PatchNetworkException;

part 'semantic_keyed_update.dart';
part 'semantic_mirror_update.dart';

/// בתיקיית הוקטורים: ה-identity digest של סט ממשפחת החלונות.
const String kSemanticWindowsIdentityFileName = '.otzaria-windows-identity';

/// חיפוש החימום שאחרי הפתיחה: החיפוש המסונן הראשון בתהליך אורך כשנייה.
const String kSemanticWarmUpQuery = 'בריאת העולם';
const String kSemanticWarmUpFacet = '/תנ״ך';

/// הורדת קובץ עם resume ואימות SHA-256, כמו
/// [CompanionAssetsService.downloadVerifiedFile].
typedef SemanticFileDownloader = Future<void> Function({
  required String url,
  required String destPath,
  required String resumeIdentity,
  int? expectedSize,
  String? expectedSha256,
  void Function(int received, int? total)? onProgress,
  bool Function()? isCancelled,
});

/// מחזור החיים של החיפוש הסמנטי: זמינות, הורדה והתקנה, פתיחה עצלה וחיפוש.
///
/// שום דבר כאן אינו רץ בעליית התוכנה: [instance] נוצר בגישה הראשונה, והמנוע
/// נפתח רק ב-[ensureOpen] או ב-[search]. ההורדה הראשונה רק דרך
/// [enableAndDownload]; אחריה הוקטורים מתעדכנים ברקע ([scheduleVectorsUpdate]).
class SemanticSearchRepository {
  SemanticSearchRepository({
    SemanticEngineBackend? backend,
    SearchFeedbackConsentStore Function()? consent,
    SemanticSettingsStore? settings,
    Future<SemanticPaths> Function()? paths,
    Future<String> Function(SemanticVectorsFamily family)? identityLoader,
    SemanticVectorsReleaseLocator? locator,
    SemanticFileDownloader? download,
    Future<int?> Function()? libraryVersion,
    String? Function()? onnxRuntimePath,
    bool Function()? isPlatformSupported,
    Future<DiskSpaceInfo> Function(String path)? diskSpace,
    Map<SemanticQuantization, SemanticModelRelease?>? modelReleases,
    Future<String> Function()? indexStamp,
    SemanticCatalogClient? catalogClient,
    KeyedVectorsUpdate? vectorsUpdate,
    this._busyRetryDelay = const Duration(minutes: 2),
  }) : _catalogClient =
           catalogClient ??
           (backend == null && modelReleases == null && identityLoader == null
               ? SemanticCatalogClient()
               : null),
       _vectorsUpdate =
           vectorsUpdate ?? (backend == null ? runKeyedVectorsUpdate : null),
       _indexStamp = indexStamp ?? _defaultIndexStamp,
       _backend = backend ?? createSemanticEngineBackend(),
       _consentFactory = consent ?? (() => SearchFeedbackService.instance),
       _settings = settings ?? const SettingsSemanticSettingsStore(),
       _basePaths = paths ?? _defaultPaths,
       _modelReleaseOverrides = modelReleases,
       _identityLoader =
           identityLoader ??
           ((family) => rootBundle.loadString(family.identityAsset)),
       _locator = locator ?? SemanticVectorsReleaseLocator(),
       _download =
           download ??
           CompanionAssetsService(
             clientFactory: SemanticDownloadClient.new,
           ).downloadVerifiedFile,
       _libraryVersion = libraryVersion ?? _defaultLibraryVersion,
       _onnxRuntimePath = onnxRuntimePath ?? bundledOnnxRuntimePath,
       _isPlatformSupported =
           isPlatformSupported ?? isSemanticSearchPlatformSupported,
       _diskSpace = diskSpace ?? getDiskSpaceInfo;

  static SemanticSearchRepository? _instance;

  /// המופע המשותף; נוצר בגישה הראשונה.
  static SemanticSearchRepository get instance =>
      _instance ??= SemanticSearchRepository();

  static final StreamController<SemanticAvailability> _sharedChanges =
      StreamController<SemanticAvailability>.broadcast();

  /// שינויי המצב של [instance], בלי ליצור אותו: האזנה כאן אינה עבודה בעלייה.
  static Stream<SemanticAvailability> get sharedAvailabilityChanges =>
      _sharedChanges.stream;

  final SemanticEngineBackend _backend;
  final SearchFeedbackConsentStore Function() _consentFactory;
  final SemanticSettingsStore _settings;
  final Future<SemanticPaths> Function() _basePaths;
  final Future<String> Function(SemanticVectorsFamily family) _identityLoader;
  final SemanticVectorsReleaseLocator _locator;
  final SemanticFileDownloader _download;
  final Future<int?> Function() _libraryVersion;
  final String? Function() _onnxRuntimePath;
  final bool Function() _isPlatformSupported;
  final Future<DiskSpaceInfo> Function(String path) _diskSpace;
  final Future<String> Function() _indexStamp;
  final Map<SemanticQuantization, SemanticModelRelease?>?
  _modelReleaseOverrides;

  SemanticModelChoice get modelChoice => _catalogClient != null
      ? SemanticModelChoice.meivin
      : _modelReleaseOverrides?[SemanticQuantization.int8]?.family ==
            SemanticVectorsFamily.pardesWindows
      ? SemanticModelChoice.pardesQa491
      : _settings.modelChoice;

  SemanticModelChoice get activeModelChoice => _vectors?.present == true
      ? (_vectors?.modelFamilyId == kCompactPardesModelFamilyId
            ? SemanticModelChoice.pardesQa491
            : SemanticModelChoice.meivin)
      : modelChoice;

  Map<SemanticQuantization, SemanticModelRelease?> _releasesForModel(
    SemanticModelChoice choice, {
    bool requested = false,
  }) {
    final overridden = _modelReleaseOverrides;
    if (overridden != null &&
        (overridden[SemanticQuantization.int8]?.family ==
                SemanticVectorsFamily.pardesWindows) ==
            (choice == SemanticModelChoice.pardesQa491)) {
      return overridden;
    }
    final profile = requested ? _requestedCatalog : _activeCatalog;
    if (choice == SemanticModelChoice.meivin && profile != null) {
      return {
        SemanticQuantization.int8: profile.release,
        SemanticQuantization.fp32: null,
      };
    }
    return choice == SemanticModelChoice.pardesQa491
        ? kPardesModelReleases
        : kSemanticModelReleases;
  }

  Map<SemanticQuantization, SemanticModelRelease?> get _modelReleases =>
      _releasesForModel(activeModelChoice);
  Map<SemanticQuantization, SemanticModelRelease?>
  get _requestedModelReleases =>
      _releasesForModel(modelChoice, requested: true);

  Future<SemanticPaths> _paths({SemanticModelChoice? model}) async {
    await _loadCatalog();
    final choice = model ?? activeModelChoice;
    final paths = (await _basePaths()).forModel(choice);
    final profile = model != null ? _requestedCatalog : _activeCatalog;
    if (choice != SemanticModelChoice.meivin || profile == null) return paths;
    return paths.forCatalog(
      folder: profile.folder,
      graph: profile.release.graph.name,
      license: profile.release.license.name,
    );
  }

  /// תאימות להגדרות ישנות; קטלוג פעיל אינו מאפשר בחירה מקומית.
  Future<void> setModelChoice(SemanticModelChoice value) async {
    if (_catalogClient != null || value == modelChoice) return;
    _jobCancel.cancel();
    await _job;
    await _settings.setModelChoice(value);
    _invalidateCoveredBooks();
    await _settings.setSkippedVectorsRelease(null);
    _lastFailure = null;
    _unpublishedVersion = null;
    if (_settings.dataEnabled &&
        !_settings.downloadPaused &&
        _isConsentGranted()) {
      await _runJob(userInitiated: true);
    } else {
      await refresh();
    }
  }

  final SemanticCatalogClient? _catalogClient;
  SemanticCatalogStore? _catalog;
  String? _catalogPath;
  Future<void>? _catalogLoad;
  SemanticCatalogProfile? get _requestedCatalog =>
      modelChoice == SemanticModelChoice.meivin ? _catalog?.preferred : null;
  SemanticCatalogProfile? get _activeCatalog => _vectors?.present == true
      ? _catalog?.forFamily(_vectors?.modelFamilyId)
      : _requestedCatalog;
  String? get preferredCatalogLabel => _catalog?.preferred?.label;
  bool get hasCatalogModelInstalled => _activeCatalog != null;
  bool get isCatalogSwitchPending =>
      _vectors?.present == true && _requestedCatalog?.id != _activeCatalog?.id;

  Future<void> _loadCatalog() async {
    if (_catalogClient == null) return;
    final paths = await _basePaths();
    final cache = p.join(
      paths.databaseDirectory,
      kSemanticCatalogCacheFileName,
    );
    if (_catalogPath == cache && _catalogLoad != null) return _catalogLoad;
    _catalogPath = cache;
    final store = SemanticCatalogStore(File(cache), _catalogClient);
    _catalog = store;
    _catalogLoad = () async {
      try {
        await store.refresh(rawJson: await _catalogClient.bundled());
      } on FormatException catch (error, stack) {
        _log('catalog cache', error, stack);
      } on FileSystemException catch (error, stack) {
        _log('catalog cache', error, stack);
      }
      if (store.profiles.isEmpty) return;
      try {
        _vectors = await _backend.vectorsInfo(paths.vectorsDirectory);
      } on SemanticFailure catch (_) {
        /* Existing corruption flow handles it. */
      }
    }();
    return _catalogLoad;
  }

  Future<void> _refreshCatalog() async {
    await _loadCatalog();
    final store = _catalog;
    if (store == null ||
        _jobCancel.isCancelled ||
        _moveInProgress ||
        !_isConsentGranted() ||
        _settings.isOfflineMode) {
      return;
    }
    try {
      await store.refresh();
      if (store.preferred != null &&
          store.current!.replaceLegacySelection &&
          store.migrationRevision < store.current!.revision) {
        await _settings.setModelChoice(SemanticModelChoice.meivin);
        await store.markMigration();
      }
    } on Exception catch (error, stack) {
      _log('catalog refresh', error, stack);
    }
  }

  final Duration _busyRetryDelay;

  /// המעדכן של המנוע; `null` — הסט מגיע כ-segment ב-[SemanticEngineBackend.installVectors].
  final KeyedVectorsUpdate? _vectorsUpdate;

  /// הותקן סט אחרי הפתיחה: החיפוש הבא פותח אותו.
  bool _reopenSet = false;

  final StreamController<SemanticAvailability> _changes =
      StreamController<SemanticAvailability>.broadcast();
  SemanticAvailability _availability = SemanticAvailability.initial;

  late final SearchFeedbackConsentStore _consent = _consentFactory();

  /// נתונים שמסייע ההורדה הכין מחליפים הורדה, רק בתוך עבודה שעברה את ההסכמה.
  late final SemanticStagedImport _staged = SemanticStagedImport(_paths);
  late final SemanticFileDownloader _fetch = _staged.wrap(
    _download,
    isOffline: () => _settings.isOfflineMode,
    onChecking: _showChecking,
    onSource: _showSource,
  );
  StreamSubscription<SearchFeedbackConsent>? _consentSubscription;
  final Map<SemanticVectorsFamily, SemanticModelIdentity> _identities = {};
  SemanticVectorsSummary? _vectors;

  Future<void>? _job;
  SemanticCancelHandle _jobCancel = SemanticCancelHandle();
  Future<void>? _compaction;
  SemanticCancelHandle _compactCancel = SemanticCancelHandle();

  /// הדור שהגיבוי שלו כבר פונה (או שהמנוע סירב לפנות), בסשן הפתוח.
  int? _retiredGeneration;

  /// ה-base שהשרשרת אליו נכשלה; אליו מורידים base בלבד.
  String? _deltaChainFailedFor;
  SemanticAvailabilityPhase? _jobPhase;
  SemanticDownloadProgress? _jobProgress;

  /// השלבים שהעבודה הנוכחית תעבור, וסך הבתים שלה — להתקדמות כוללת אחת.
  List<SemanticDownloadItem> _jobSteps = const [];
  int _jobTotalBytes = 0;
  int _jobModelBytes = 0;
  bool _jobFromStaged = false;
  SemanticFailure? _lastFailure;
  int? _unpublishedVersion;

  /// בקשת משתמש שהצטרפה לעבודה שרצה מקבלת גם היא את הכשל.
  bool _reportJobFailures = false;

  /// המשתמש ביקש במפורש להוריד או לעדכן; עוקף את תדירות העדכון.
  bool _explicitUpdate = false;
  bool _moveInProgress = false;
  bool _removingData = false;
  bool _needsRepair = false;
  String? _libraryTagHint;
  Timer? _busyRetry;
  Timer? _retirementRetry;

  Future<void>? _opening;
  Future<void>? _warmingUp;
  Future<void>? _disablingSession;
  _PassageModelDownload? _passageModelDownload;
  String? _passageModelStagingDirectory;
  Future<void>? _discardingPassageModelStaging;
  ({String path, int size, String sha, DateTime modified, DateTime changed})?
  _passageModelVerification;
  int _lifecycleEpoch = 0;
  bool _repairModel = false;
  bool _updateRequested = false;
  bool _restartCancelledJob = false;
  SemanticQuantization? _openQuantization;
  final SemanticSearchSession _defaultSession = SemanticSearchSession();
  final Set<SemanticCancelHandle> _activeSearches = {};
  _CoveredBooks? _covered;
  bool _coveredValid = false;
  int _coveredEpoch = 0;
  Future<Set<String>?>? _coveredJob;
  final Set<SemanticBackgroundCall> _backgroundCalls = {};
  final Set<SemanticCancelHandle> _foregroundSearches = {};

  /// המצב האחרון שחושב.
  SemanticAvailability get availability => _availability;

  /// משדר כל שינוי במצב.
  Stream<SemanticAvailability> get availabilityChanges => _changes.stream;

  List<SemanticModelChoice> get availableModels => _catalogClient != null
      ? [modelChoice]
      : [
          SemanticModelChoice.meivin,
          if (_backend.supportsLongLineWindows) SemanticModelChoice.pardesQa491,
        ];

  /// הדיוקים שיש להם release להורדה; הממשק מציע רק אותם.
  List<SemanticQuantization> get availableQuantizations => [
    for (final quantization in SemanticQuantization.values)
      if (_modelReleases[quantization] != null) quantization,
  ];

  /// דיוק מודל השאילתות בפועל: הבחירה השמורה, או int8 כשאין לה release.
  SemanticQuantization get quantization {
    final chosen = _settings.quantization;
    return _modelReleases[chosen] != null ? chosen : SemanticQuantization.int8;
  }

  /// טקסט רישיון המודל שהורד, או `null` כשהמודל לא הורד.
  Future<String?> readModelLicense() async {
    final paths = await _paths();
    final directory = _vectorsUpdate == null
        ? paths.modelDirectory
        : _keyedModelDirectory(paths.vectorsDirectory);
    if (directory == null) return null;
    final file = File(p.join(directory, p.basename(paths.licenseFile)));
    if (!await file.exists()) return null;
    final license = await file.readAsString();
    final notice = _modelReleases[quantization]?.notice;
    if (notice == null) return license;
    final attribution = File(p.join(directory, notice.name));
    return await attribution.exists()
        ? '${await attribution.readAsString()}\n\n$license'
        : license;
  }

  /// מחשב מחדש את מצב הזמינות. לעולם אינו זורק.
  Future<SemanticAvailability> refresh() async {
    _listenToConsent();
    final consentGranted = _isConsentGranted();
    SemanticAvailability next;
    try {
      await _loadCatalog();
      try {
        await _catalog?.load();
      } on FormatException catch (error, stack) {
        _log('catalog cache', error, stack);
      } on FileSystemException catch (error, stack) {
        _log('catalog cache', error, stack);
      }
      next = await _compute(consentGranted);
    } catch (error, stackTrace) {
      _log('refresh', error, stackTrace);
      next = SemanticAvailability(
        phase: SemanticAvailabilityPhase.failed,
        consentGranted: consentGranted,
        failure: SemanticFailure(SemanticFailureKind.internal, '$error'),
      );
    }
    _emit(next);
    return next;
  }

  /// הפעלה מפורשת של המשתמש: מוריד ומתקין את המודל ואת הוקטורים. מחייב
  /// הסכמה. התוצאה מתבטאת ב-[availability]; אינו זורק.
  Future<void> enableAndDownload() async {
    _lastFailure = null;
    _unpublishedVersion = null;
    if (!_isConsentGranted()) {
      await refresh();
      return;
    }
    await _settings.setDataEnabled(true);
    await _settings.setDownloadPaused(false);
    _explicitUpdate = true;
    await _runJob(userInitiated: true);
  }

  /// עדכון ברקע אחרי עדכון ספרייה; לא פועל בלי הורדה קודמת, אחרי עצירה
  /// ידנית או בהעברת ספרייה. [libraryTag] חוסך סריקת releases.
  void scheduleVectorsUpdate({String? libraryTag}) {
    try {
      if (!_settings.dataEnabled ||
          _settings.downloadPaused ||
          _moveInProgress) {
        return;
      }
    } catch (error, stackTrace) {
      _log('scheduleVectorsUpdate', error, stackTrace);
      return;
    }
    if (libraryTag != null) _libraryTagHint = libraryTag;
    unawaited(_runJob(userInitiated: false));
  }

  /// מסתיים כשההורדה או ההתקנה שרצות מסתיימות.
  @visibleForTesting
  Future<void> get pendingJob => _job ?? Future.value();

  /// עוצר הורדה או התקנה שרצות; קובץ חלקי נשמר להמשך. עדכוני ספרייה לא
  /// מחדשים את ההורדה עד [enableAndDownload].
  Future<void> cancelDownload() async {
    _jobCancel.cancel();
    _compactCancel.cancel();
    _passageModelDownload?.cancel.cancel();
    await _settings.setDownloadPaused(true);
    await refresh();
  }

  /// בוחר את דיוק המודל; מוריד את החבילה החסרה אם הנתונים מופעלים.
  Future<void> setQuantization(SemanticQuantization value) async {
    if (value == quantization || _modelReleases[value] == null) return;
    await _settings.setQuantization(value);
    await _closeSession();
    _lastFailure = null;
    if (_settings.dataEnabled && _isConsentGranted()) {
      await _runJob(userInitiated: true);
    } else {
      await refresh();
    }
  }

  /// מתי הנתונים מתעדכנים ברקע אחרי עדכון ספרייה.
  SemanticUpdateFrequency get updateFrequency => _settings.updateFrequency;

  @visibleForTesting
  SemanticDataFailureLog failureLog = SemanticDataFailureLog.shared;

  /// מה שדרוש כדי להבין כשל מתוך דיווח: רכיב ההרצה והסט המותקן.
  Map<String, String?> _failureDetails() {
    final vectors = _vectors;
    String? runtime;
    try {
      runtime = _onnxRuntimePath();
    } catch (error) {
      runtime = 'lookup failed: $error';
    }
    return {
      'ONNX Runtime': runtime ?? 'not found next to the executable',
      'Executable': Platform.resolvedExecutable,
      'Quantization': quantization.name,
      'Vectors present': vectors == null ? null : '${vectors.present}',
      'Vectors library version': vectors?.libraryVersion.toString(),
      'Vectors model family': vectors?.modelFamilyId,
      'Offline mode': '${_settings.isOfflineMode}',
    };
  }

  Future<void> setUpdateFrequency(SemanticUpdateFrequency value) =>
      _settings.setUpdateFrequency(value);

  /// מוחק את המודל, הוקטורים וההורדות, ומפסיק את העדכון ברקע.
  Future<void> removeData() async {
    _removingData = true;
    try {
      await _removeData();
    } finally {
      _removingData = false;
    }
  }

  Future<void> _removeData() async {
    _jobCancel.cancel();
    _busyRetry?.cancel();
    await _stopPassageModelDownload();
    await _job;
    await _stopCompaction();
    _busyRetry?.cancel();
    _cancelAllSearches();
    await _closeSession();
    await _settings.setDataEnabled(false);
    await _settings.setDownloadPaused(false);
    _vectors = null;
    _lastFailure = null;
    _unpublishedVersion = null;
    _needsRepair = false;
    _repairModel = false;
    try {
      final paths = await _paths();
      final vectorDirectories = [
        paths.vectorsDirectory,
        paths.vectorsDownloadDirectory,
      ];
      // רק תיקיות שלנו: תיקיית vectors של המשתמש באותו שם לא נמחקת.
      for (final dir in [..._modelDirectories(paths), ...vectorDirectories]) {
        await deleteSemanticOwnedDirectory(
          dir,
          allowVectorMarkers: vectorDirectories.contains(dir),
        );
      }
    } on FileSystemException catch (error) {
      _lastFailure = SemanticFailure(SemanticFailureKind.internal, '$error');
    }
    await refresh();
  }

  /// תיקיות המודל שליד המסד, של כל המודלים והגרסאות.
  Iterable<String> _modelDirectories(SemanticPaths paths) => [
    for (final choice in SemanticModelChoice.values)
      paths.forModel(choice).modelDirectory,
    for (final profile in _catalog?.profiles ?? <SemanticCatalogProfile>[])
      p.join(paths.databaseDirectory, profile.folder),
    ...paths.legacyModelDirectories,
  ];

  /// פותח את הוקטורים והמודל בשימוש הראשון, ומריץ חימום ברקע.
  ///
  /// זורק [SemanticFailure]: [SemanticFailureKind.consentRequired] בלי הסכמה,
  /// [SemanticFailureKind.notReady] כשחסרים נתונים, או את כשל המנוע.
  Future<void> ensureOpen() =>
      _opening ??= _open().whenComplete(() => _opening = null);

  /// חיפוש סמנטי. מבטל רק את החיפוש הקודם של אותו [session].
  ///
  /// מחזיר `null` כשחיפוש חדש יותר החליף את זה (ביטול אינו כשל). זורק
  /// [SemanticFailure] בכל כשל אחר. [onSearching] נקרא כשהפתיחה הסתיימה
  /// והמנוע מתחיל לחפש.
  Future<SemanticSearchOutcome?> search(
    SemanticSearchRequest request, {
    SemanticRankingConfig? ranking,
    SemanticSearchSession? session,
    void Function()? onSearching,
  }) async {
    final handle = (session ?? _defaultSession)._next();
    _activeSearches.add(handle);
    _foregroundSearches.add(handle);
    for (final call in List.of(_backgroundCalls)) {
      call.preempt();
    }
    try {
      await ensureOpen();
      if (handle.isCancelled) return null;
      onSearching?.call();
      return await _backend.search(request, cancel: handle, ranking: ranking);
    } on SemanticFailure catch (failure) {
      if (handle.isCancelled || failure.kind == SemanticFailureKind.cancelled) {
        return null;
      }
      rethrow;
    } finally {
      _activeSearches.remove(handle);
      _foregroundSearches.remove(handle);
    }
  }

  /// מסמן בכל יעד את הקטע הקרוב ל-[query]; רק אחרי חיפוש, ולכן אינו פותח.
  /// [cancel] מבוטל גם כשה-session נסגר. זורק [SemanticFailure] בכשל.
  Future<List<SemanticPassageHighlight>> passageHighlights(
    String query,
    List<SemanticHighlightTarget> targets,
    SemanticCancelHandle cancel,
  ) async {
    if (targets.isEmpty) return const [];
    _activeSearches.add(cancel);
    try {
      await _ensurePassageModel(cancel);
      return await _backend.passageHighlights(query, targets, cancel: cancel);
    } finally {
      _activeSearches.remove(cancel);
    }
  }

  /// רושם פעולה סמנטית של תוסף מתחילת הבקשה ועד מסירת התשובה.
  void Function() registerBackgroundCall(SemanticBackgroundCall call) {
    _listenToConsent();
    if (_foregroundSearches.isNotEmpty) {
      call.preempt();
    } else if (_moveInProgress || !_isConsentGranted()) {
      call.cancel();
    }
    if (!call.isCancelled) _backgroundCalls.add(call);
    return () => _backgroundCalls.remove(call);
  }

  /// בודק שניתן לגשת לנתונים גם לאחר המתנה לטעינת הספרייה או לשיגור.
  void checkBackgroundCall(SemanticBackgroundCall call) {
    if (!call.isCancelled && (_moveInProgress || !_isConsentGranted())) {
      call.cancel();
    }
    if (call.isCancelled || !_backgroundCalls.contains(call)) {
      throw const SemanticFailure(SemanticFailureKind.cancelled);
    }
  }

  /// השורות הקרובות לנקודות של [input].
  Future<SemanticNearestResponse> nearest(
    SemanticNearestInput input, {
    required SemanticBackgroundCall call,
    required Future<void> Function() onSearching,
  }) async {
    checkBackgroundCall(call);
    await ensureOpen();
    checkBackgroundCall(call);
    if (input.points.any((point) => point.asPassage)) {
      await _requireBackgroundPassageModel(call);
    }
    checkBackgroundCall(call);
    await onSearching();
    checkBackgroundCall(call);
    return _backend.nearest(input, cancel: call);
  }

  /// תוסף יכול להשתמש רק במודל קטעים שכבר מותקן; אין כאן הורדה אוטומטית.
  Future<void> _requireBackgroundPassageModel(
    SemanticBackgroundCall call,
  ) async {
    final graph = _modelReleases[_openQuantization]?.passageGraph;
    if (graph == null) return;
    final path = (await _paths()).modelFile(SemanticQuantization.fp32);
    checkBackgroundCall(call);
    if (!await _verifyPassageModelFile(path, graph)) {
      throw const SemanticFailure(SemanticFailureKind.notReady);
    }
    checkBackgroundCall(call);
  }

  /// אצווה אחת בתפקיד אחד. תוצאת המנוע נמסרת רק אם הבקשה עדיין פעילה.
  Future<SemanticEmbeddingBatch> embed(
    List<String> texts, {
    required bool asPassage,
    required SemanticBackgroundCall call,
  }) async {
    checkBackgroundCall(call);
    final epoch = _lifecycleEpoch;
    await ensureOpen();
    void check() {
      if (epoch != _lifecycleEpoch) call.cancel();
      checkBackgroundCall(call);
    }

    check();
    if (asPassage) await _requireBackgroundPassageModel(call);
    check();
    final result = await _backend.embed(
      texts,
      asPassage: asPassage,
      cancel: call,
    );
    check();
    return result;
  }

  /// אורך כל אחד מ-[texts] כשאילתה, בטוקנים.
  Future<SemanticQueryTokens> queryTokens(
    List<String> texts, {
    required SemanticBackgroundCall call,
  }) async {
    checkBackgroundCall(call);
    if (texts.isEmpty) {
      throw const SemanticFailure(SemanticFailureKind.invalidInput);
    }
    await ensureOpen();
    // הקריאה במנוע אינה מקבלת token לביטול, לכן יש נקודת עצירה בין מנות.
    final counts = Uint32List(texts.length);
    SemanticQueryTokens? first;
    const batchSize = 16;
    for (var start = 0; start < texts.length; start += batchSize) {
      checkBackgroundCall(call);
      final end = min(start + batchSize, texts.length);
      final result = await _backend.queryTokens(texts.sublist(start, end));
      first ??= result;
      counts.setRange(start, end, result.counts);
    }
    return SemanticQueryTokens(
      counts: counts,
      queryMaxTokens: first!.queryMaxTokens,
      overheadTokens: first.overheadTokens,
    );
  }

  /// חישוב כיסוי עבור תוסף משתמש באותה בדיקת גרסאות ומטמון כמו החיפוש.
  Future<Set<String>?> loadBackgroundCoveredBooks(SemanticBackgroundCall call) {
    checkBackgroundCall(call);
    return _loadCovered(call);
  }

  /// מבטל את החיפוש הרץ של [session] (ברירת המחדל: מי שלא העביר session).
  void cancelSearch({SemanticSearchSession? session}) =>
      (session ?? _defaultSession).cancel();

  Future<void> endResultSession(String id) async {
    if (_openQuantization == null) return;
    try {
      await _backend.endResultSession(id);
    } catch (error, stackTrace) {
      _log('endResultSession', error, stackTrace);
    }
  }

  void _cancelAllSearches() {
    for (final handle in [..._activeSearches, ..._backgroundCalls]) {
      handle.cancel();
    }
  }

  /// לפני העברת הספרייה: עוצר הורדה/התקנה וחיפושים וסוגר את ה-session.
  /// הוא נפתח שוב מעצמו בחיפוש הבא, מהמיקום החדש.
  /// עד [finishLibraryMove] לא מתחילות הורדות והתקנות חדשות.
  Future<void> releaseForLibraryMove() async {
    _moveInProgress = true;
    _cancelAllSearches();
    _busyRetry?.cancel();
    await _stopPassageModelDownload();
    _jobCancel.cancel();
    await _job;
    await _stopCompaction();
    _busyRetry?.cancel();
    _cancelAllSearches();
    await _closeSession();
    _vectors = null;
  }

  /// סוף העברת הספרייה (בהצלחה או בכשל): מתיר שוב הורדות והתקנות.
  void finishLibraryMove() {
    _moveInProgress = false;
    _vectors = null;
  }

  /// מה מותקן בתיקיית הוקטורים.
  Future<SemanticVectorsSummary> vectorsInfo() async =>
      _vectors = await _backend.vectorsInfo((await _paths()).vectorsDirectory);

  /// בדיקת שלמות מלאה של הוקטורים; זורק [SemanticFailure] על נזק.
  Future<void> verifyVectors({SemanticCancelHandle? cancel}) async =>
      _backend.verifyVectors(
        (await _paths()).vectorsDirectory,
        cancel: cancel ?? SemanticCancelHandle(),
      );

  /// כמה משורות האינדקס הפתוח מכוסות בוקטורים.
  Future<SemanticCoverageSummary> coverage({
    SemanticCancelHandle? cancel,
  }) async => _backend.coverage(
    (await _paths()).vectorsDirectory,
    cancel: cancel ?? SemanticCancelHandle(),
  );

  /// ה-filePath באינדקס של הספרים שיש להם וקטורים, כפי שחושב לאחרונה;
  /// `null` לפני חישוב או אחרי ביטול. יש לטעון מחדש כדי לאמת עדכניות.
  Set<String>? get coveredBookFilePaths =>
      _coveredValid ? _covered?.filePaths : null;

  /// מחשב את [coveredBookFilePaths] כשצריך, בלי לפתוח session; קוראים
  /// במקביל חולקים חישוב אחד. בלי חיפוש שמיש, בכשל או בביטול: `null`.
  Future<Set<String>?> loadCoveredBookFilePaths() =>
      _coveredJob ??= _loadCovered().whenComplete(() => _coveredJob = null);

  Future<Set<String>?> _loadCovered([SemanticCancelHandle? request]) async {
    final cancel = request ?? SemanticCancelHandle();
    if (request == null) _activeSearches.add(cancel);
    try {
      final current = _availability.isUsable ? _availability : await refresh();
      if (!current.isUsable || _moveInProgress || !_isConsentGranted()) {
        return null;
      }
      for (var attempt = 0; attempt < 2 && !cancel.isCancelled; attempt++) {
        final epoch = _coveredEpoch;
        final directory = (await _paths()).vectorsDirectory;
        final stamp = await _coverageStamp(directory);
        if (cancel.isCancelled || !_isConsentGranted()) return null;
        if (epoch != _coveredEpoch) continue;
        final previous = _covered;
        if (_coveredValid &&
            stamp.vectors != null &&
            previous?.cacheable == true &&
            previous?.stamp == stamp) {
          return previous!.filePaths;
        }
        _coveredValid = false;
        final answer = await _backend.coveredBooks(directory, cancel: cancel);
        final after = await _coverageStamp(directory);
        if (cancel.isCancelled || !_isConsentGranted()) return null;
        if (epoch != _coveredEpoch || stamp != after) continue;
        final paths =
            previous?.setKey == answer.setKey &&
                setEquals(previous?.filePaths, answer.filePaths.toSet())
            ? previous!.filePaths
            : Set<String>.unmodifiable(answer.filePaths);
        _covered = _CoveredBooks(
          setKey: answer.setKey,
          stamp: stamp,
          cacheable: !answer.recoveredFromPrevious,
          filePaths: paths,
        );
        _coveredValid = true;
        return paths;
      }
      return null;
    } catch (error, stackTrace) {
      if (!cancel.isCancelled) _coveredValid = false;
      if (error is! SemanticFailure ||
          error.kind != SemanticFailureKind.cancelled) {
        _log('coveredBooks', error, stackTrace);
      }
      return null;
    } finally {
      if (request == null) _activeSearches.remove(cancel);
    }
  }

  Future<_CoverageStamp> _coverageStamp(String directory) async => (
    directory: directory,
    index: await _indexStamp(),
    vectors: await _backend.coveredBooksStamp(directory),
  );

  void _invalidateCoveredBooks() {
    _coveredEpoch++;
    _coveredValid = false;
  }

  /// תמונת המנוע לטלמטריה: מצב, זהות המודל, החבילה והוקטורים המותקנים.
  Future<SemanticEngineSnapshot> engineSnapshot() async {
    final status = await _safeStatus();
    var vectors = _vectors;
    if (vectors == null) {
      try {
        vectors = await vectorsInfo();
      } catch (error, stackTrace) {
        _log('engineSnapshot', error, stackTrace);
      }
    }
    final installed = vectors != null && vectors.present ? vectors : null;
    final family = await _installedFamily(installed);
    SemanticModelIdentity? identity;
    try {
      identity = await _loadIdentity(family);
    } catch (error, stackTrace) {
      _log('engineSnapshot', error, stackTrace);
    }
    final quantization = this.quantization;
    return SemanticEngineSnapshot(
      state: status.rawState,
      modelFamilyId: identity?.familyId,
      modelQuantization: quantization.name,
      modelPackageChecksum: identity?.packageFor(quantization)?.checksum,
      embeddingDim: identity?.embeddingDim,
      vectorsReleaseTag:
          installed == null || installed.libraryReleaseTag.isEmpty
          ? null
          : '${family.releaseTagPrefix}${installed.libraryReleaseTag}',
      vectorsLibraryVersion: installed?.libraryVersion,
      vectorSegments: installed == null || status.vectorSegments == 0
          ? installed?.segments.length
          : status.vectorSegments,
    );
  }

  // ── זמינות ──────────────────────────────────────────────────────────────

  Future<SemanticAvailability> _compute(bool consentGranted) async {
    var installedDataUsable = false;
    SemanticAvailability of(
      SemanticAvailabilityPhase phase, {
      SemanticHiddenReason? hiddenReason,
      SemanticFailure? failure,
      bool stagedDataFound = false,
    }) => SemanticAvailability(
      phase: phase,
      consentGranted: consentGranted,
      hiddenReason: hiddenReason,
      progress: _jobProgress,
      failure: failure,
      unpublishedLibraryVersion: _unpublishedVersion,
      pausedByUser: _settings.downloadPaused,
      stagedDataFound: stagedDataFound,
      installedDataUsable: installedDataUsable,
      catalogRevision: _catalog?.current?.revision,
    );

    if (!_isPlatformSupported()) {
      return of(
        SemanticAvailabilityPhase.hidden,
        hiddenReason: SemanticHiddenReason.unsupportedPlatform,
      );
    }
    final status = await _safeStatus();
    // a keyed set is served by the engine even where the other backend is
    // not in the build
    if (status.state == SemanticBackendState.notInBuild &&
        _vectorsUpdate == null &&
        !await _engineManaged((await _basePaths()).vectorsDirectory)) {
      return of(
        SemanticAvailabilityPhase.hidden,
        hiddenReason: SemanticHiddenReason.engineNotInBuild,
      );
    }
    if (!consentGranted) return of(SemanticAvailabilityPhase.consentRequired);
    final jobPhase = _jobPhase;
    installedDataUsable =
        jobPhase != SemanticAvailabilityPhase.installing &&
        !_repairModel &&
        await _isInstalled();
    if (jobPhase != null) return of(jobPhase);
    final failure = _lastFailure;
    if (failure != null) {
      return of(SemanticAvailabilityPhase.failed, failure: failure);
    }
    if (installedDataUsable) return of(SemanticAvailabilityPhase.ready);
    if (_unpublishedVersion != null) {
      return of(SemanticAvailabilityPhase.vectorsNotPublished);
    }
    return of(
      SemanticAvailabilityPhase.needsDownload,
      stagedDataFound: _vectorsUpdate == null
          ? await _staged.hasData()
          : await _preparedMirror(verify: false) != null,
    );
  }

  /// The vectors folder holds a set in the engine's keyed format: the
  /// engine opens and maintains it, the OXV download path stays out
  /// ([RoutingSemanticBackend.isKeyed], the one decision).
  Future<bool> _engineManaged(String dir) async {
    final backend = _backend;
    return backend is RoutingSemanticBackend && await backend.isKeyed(dir);
  }

  Future<bool> _isInstalled() async {
    try {
      final base = await _basePaths();
      if (await _engineManaged(base.vectorsDirectory)) {
        final vectors = _vectors = await _backend.vectorsInfo(
          base.vectorsDirectory,
        );
        return vectors.present && !_needsRepair;
      }
      final vectors = _vectors = await _backend.vectorsInfo(
        base.vectorsDirectory,
      );
      final paths = await _paths();
      if (!await File(paths.modelFile(quantization)).exists() ||
          !await File(paths.tokenizerFile).exists()) {
        return false;
      }
      return !_needsRepair && await _hasCurrentModel(vectors);
    } on SemanticFailure catch (failure) {
      if (failure.kind != SemanticFailureKind.artifactCorrupt) rethrow;
      _needsRepair = true;
      _lastFailure = failure;
      return false;
    }
  }

  void _emit(SemanticAvailability next) {
    if (next == _availability) return;
    _availability = next;
    _changes.add(next);
    if (identical(this, _instance)) {
      _sharedChanges.add(next);
    }
  }

  bool _isConsentGranted() {
    try {
      return _consent.consent == SearchFeedbackConsent.granted;
    } catch (error, stackTrace) {
      _log('consent', error, stackTrace);
      return false;
    }
  }

  void _listenToConsent() {
    if (_consentSubscription != null) return;
    try {
      _consentSubscription = _consent.changes.listen((consent) async {
        if (consent != SearchFeedbackConsent.granted) {
          _jobCancel.cancel();
          _compactCancel.cancel();
          _cancelAllSearches();
          await _closeSession();
        }
        await refresh();
      });
    } catch (error, stackTrace) {
      _log('consent', error, stackTrace);
    }
  }

  // ── פתיחה ───────────────────────────────────────────────────────────────

  Future<void> _open() async {
    final epoch = _lifecycleEpoch;
    if (_moveInProgress) {
      throw const SemanticFailure(SemanticFailureKind.libraryMoving);
    }
    final availability = await refresh();
    if (!availability.consentGranted) {
      throw const SemanticFailure(SemanticFailureKind.consentRequired);
    }
    if (!availability.isUsable) {
      throw SemanticFailure(
        availability.failure?.kind ?? SemanticFailureKind.notReady,
      );
    }
    final quantization = this.quantization;
    // פתיחה מחדש של האינדקס יוצרת מנוע חדש בלי session; בלי הבדיקה כל
    // חיפוש נופל למילולי עד הפעלה מחדש של התוכנה.
    if (_openQuantization == quantization &&
        !_reopenSet &&
        !{
          SemanticBackendState.notConfigured,
          SemanticBackendState.notInBuild,
        }.contains((await _safeStatus()).state)) {
      if (epoch != _lifecycleEpoch || !_isConsentGranted() || _moveInProgress) {
        throw const SemanticFailure(SemanticFailureKind.cancelled);
      }
      return;
    }
    await _closeSession(waitForOpening: false, invalidateOpening: false);
    _reopenSet = false;
    final paths = await _paths();
    final keyed = await _engineManaged(paths.vectorsDirectory);
    final identity = keyed
        ? null
        : await _loadIdentity(await _installedFamily(_vectors));
    if (epoch != _lifecycleEpoch || !_isConsentGranted() || _moveInProgress) {
      throw const SemanticFailure(SemanticFailureKind.cancelled);
    }
    try {
      await _backend.open(
        SemanticOpenRequest(
          vectorsDir: paths.vectorsDirectory,
          // a keyed set carries its own model
          modelPath: keyed ? '' : paths.modelFile(quantization),
          modelIdentityJson: identity?.rawJson ?? '',
          onnxRuntimePath: _onnxRuntimePath(),
        ),
      );
    } on SemanticFailure catch (failure) {
      // סט פגום, או של מתכון שהמנוע כבר לא קורא, מוחלף בהורדת ה-base מחדש.
      if (failure.kind == SemanticFailureKind.artifactCorrupt ||
          failure.kind == SemanticFailureKind.artifactIncompatible) {
        _needsRepair = true;
      }
      if ({
        SemanticFailureKind.modelInvalid,
        SemanticFailureKind.modelIdentityMismatch,
        SemanticFailureKind.tokenizerMissing,
        if (keyed) SemanticFailureKind.modelMissing,
      }.contains(failure.kind)) {
        _repairModel = true;
      }
      failureLog.record('open', failure, details: _failureDetails);
      if (epoch == _lifecycleEpoch) {
        _lastFailure = failure;
        await refresh();
      }
      rethrow;
    }
    if (epoch != _lifecycleEpoch || !_isConsentGranted() || _moveInProgress) {
      await _backend.disable();
      throw const SemanticFailure(SemanticFailureKind.cancelled);
    }
    _openQuantization = quantization;
    _retiredGeneration = null;
    if (keyed) unawaited(_removeSegmentSetLeftovers());
    final warmUp = _warmingUp = _warmUp();
    unawaited(
      warmUp.whenComplete(() async {
        // ההתקנה יכולה להיכשל לפני שמסלול העדכון מפעיל תחזוקה.
        if (_jobPhase == SemanticAvailabilityPhase.installing) {
          await _job;
          await _compaction;
        }
        if (_warmingUp != warmUp) return;
        _warmingUp = null;
        _compactIfNeeded();
      }),
    );
  }

  Future<void> _warmUp() async {
    final handle = SemanticCancelHandle();
    _activeSearches.add(handle);
    try {
      await _backend.search(
        const SemanticSearchRequest(
          query: kSemanticWarmUpQuery,
          lexicalCount: false,
          facets: [kSemanticWarmUpFacet],
          limit: 1,
          retrievalMode: SemanticRetrievalMode.semanticOnly,
        ),
        cancel: handle,
      );
    } catch (error, stackTrace) {
      _log('warmUp', error, stackTrace);
    } finally {
      _activeSearches.remove(handle);
    }
  }

  Future<void> _closeSession({
    bool waitForOpening = true,
    bool invalidateOpening = true,
  }) async {
    // הסגירה שבתוך פתיחה אינה משנה את הסט; סגירה מבחוץ (מחיקה, העברה) כן.
    if (invalidateOpening) {
      _lifecycleEpoch++;
      for (final call in List.of(_backgroundCalls)) {
        call.cancel();
      }
      _invalidateCoveredBooks();
    }
    final wasOpen = _openQuantization != null;
    _openQuantization = null;
    _warmingUp = null;
    _cancelRetirementRetry();
    _passageModelVerification = null;
    await _stopPassageModelDownload();
    await _discardPassageModelStaging();
    if (waitForOpening) {
      try {
        await _opening;
      } catch (_) {
        /* הפותח כבר קיבל את הכשל. */
      }
    }
    if (!wasOpen && _disablingSession == null) return;
    try {
      await (_disablingSession ??= _backend.disable().whenComplete(
        () => _disablingSession = null,
      ));
    } catch (error, stackTrace) {
      _log('disable', error, stackTrace);
    }
  }

  // ── הורדה והתקנה ────────────────────────────────────────────────────────

  Future<void> _ensurePassageModel(SemanticCancelHandle cancel) async {
    final selected = _openQuantization;
    if (selected == null &&
        _modelReleases[quantization]?.passageGraph != null) {
      throw const SemanticFailure(SemanticFailureKind.notConfigured);
    }
    final release = _modelReleases[selected];
    final file = release?.passageGraph;
    if (release == null || file == null) return;
    final epoch = _lifecycleEpoch;
    void check() {
      if (cancel.isCancelled ||
          epoch != _lifecycleEpoch ||
          _openQuantization != selected ||
          _moveInProgress ||
          _removingData) {
        throw const SemanticFailure(SemanticFailureKind.cancelled);
      }
      if (!_isConsentGranted()) {
        throw const SemanticFailure(SemanticFailureKind.consentRequired);
      }
    }

    check();
    final paths = await _paths();
    check();
    final destination = paths.modelFile(SemanticQuantization.fp32);
    var task = _passageModelDownload;
    while (task != null &&
        (task.cancel.isCancelled ||
            task.epoch != epoch ||
            task.destination != destination)) {
      await _stopPassageModelDownload();
      check();
      task = _passageModelDownload;
    }
    final start = task == null;
    task ??= _PassageModelDownload(destination, epoch);
    _passageModelDownload = task;
    final pending = task;
    final waiter = Object();
    pending.waiters.add(waiter);
    final cancelled = Completer<void>();
    void signalCancellation() {
      if (!cancelled.isCompleted) cancelled.complete();
    }

    final detachRequest = cancel.onCancel(() {
      pending.waiters.remove(waiter);
      if (pending.waiters.isEmpty) pending.cancel.cancel();
      signalCancellation();
    });
    final detachDownload = pending.cancel.onCancel(signalCancellation);
    if (start) {
      pending.future = _preparePassageModel(paths, release, file, pending)
          .whenComplete(() {
            if (identical(_passageModelDownload, pending)) {
              _passageModelDownload = null;
            }
          });
    }
    try {
      await Future.any([pending.future, cancelled.future]);
      check();
      if (pending.cancel.isCancelled) {
        throw const SemanticFailure(SemanticFailureKind.cancelled);
      }
    } finally {
      detachRequest();
      detachDownload();
      pending.waiters.remove(waiter);
      if (pending.waiters.isEmpty) pending.cancel.cancel();
    }
  }

  Future<void> _preparePassageModel(
    SemanticPaths paths,
    SemanticModelRelease release,
    SemanticModelFile file,
    _PassageModelDownload task,
  ) async {
    bool cancelled() =>
        task.cancel.isCancelled ||
        task.epoch != _lifecycleEpoch ||
        _moveInProgress ||
        _removingData ||
        !_isConsentGranted();
    void check() {
      if (cancelled()) {
        throw const SemanticFailure(SemanticFailureKind.cancelled);
      }
    }

    try {
      check();
      await _ensureOwnedOrAbsent(
        paths.modelDirectory,
        allowVectorMarkers: false,
      );
      if (!await _passageModelSourceIsPresent(paths, release)) {
        throw const SemanticFailure(SemanticFailureKind.cancelled);
      }
      if (await _verifyPassageModelFile(task.destination, file)) {
        check();
        await _discardPassageModelStaging();
        return;
      }
      check();
      if (_settings.downloadPaused) {
        throw const SemanticFailure(
          SemanticFailureKind.notReady,
          'passage model download is paused',
        );
      }
      check();
      var staging = _passageModelStagingDirectory;
      if (staging == null ||
          p.dirname(staging) != paths.modelDirectory ||
          !await Directory(staging).exists()) {
        staging = (await Directory(
          paths.modelDirectory,
        ).createTemp('.passage-model-')).path;
        _passageModelStagingDirectory = staging;
      }
      final partial = p.join(staging, '${file.name}.part');
      final staged = await SemanticStagedImport(() async => paths)
          .verifiedStagedFile(
            file.name,
            file.size,
            file.sha256,
            isCancelled: () => cancelled() || _settings.downloadPaused,
          );
      check();
      if (!await _passageModelSourceIsPresent(paths, release)) {
        throw const SemanticFailure(SemanticFailureKind.cancelled);
      }
      if (staged != null) {
        await staged.copy(partial);
      } else {
        if (_settings.isOfflineMode) {
          throw const SemanticFailure(SemanticFailureKind.offline);
        }
        await _download(
          url: release.urlOf(file),
          destPath: partial,
          resumeIdentity: file.sha256,
          expectedSize: file.size,
          expectedSha256: file.sha256,
          isCancelled: () => cancelled() || _settings.downloadPaused,
        );
      }
      check();
      if (!await _passageModelSourceIsPresent(paths, release)) {
        throw const SemanticFailure(SemanticFailureKind.cancelled);
      }
      if (_settings.downloadPaused) {
        throw const SemanticFailure(SemanticFailureKind.cancelled);
      }
      if (!await _verifyModelFile(partial, file.size, file.sha256)) {
        await CompanionAssetsService.discardDownload(partial);
        throw const SemanticFailure(
          SemanticFailureKind.checksumMismatch,
          'passage model size or SHA-256 mismatch',
        );
      }
      check();
      if ((await _paths()).modelDirectory != paths.modelDirectory) {
        throw const SemanticFailure(SemanticFailureKind.cancelled);
      }
      if (!await _passageModelSourceIsPresent(paths, release)) {
        throw const SemanticFailure(SemanticFailureKind.cancelled);
      }
      check();
      try {
        await File(partial).rename(task.destination);
      } on FileSystemException {
        // חלון אחר עשוי לפרסם את אותו קובץ בזמן ההורדה שלנו.
        if (!await _verifyModelFile(task.destination, file.size, file.sha256)) {
          rethrow;
        }
      }
      _passageModelVerification = null;
      await _discardPassageModelStaging();
    } catch (error) {
      if (_isCancellation(error) ||
          cancelled() ||
          !await _passageModelSourceIsPresent(paths, release)) {
        throw const SemanticFailure(SemanticFailureKind.cancelled);
      }
      throw _failureOf(error);
    }
  }

  static Future<bool> _passageModelSourceIsPresent(
    SemanticPaths paths,
    SemanticModelRelease release,
  ) async =>
      await Directory(paths.modelDirectory).exists() &&
      await File(p.join(paths.modelDirectory, release.graph.name)).exists() &&
      await File(paths.tokenizerFile).exists();

  Future<bool> _verifyPassageModelFile(
    String path,
    SemanticModelFile file,
  ) async {
    final stat = await File(path).stat();
    if (stat.type != FileSystemEntityType.file || stat.size != file.size) {
      return false;
    }
    final signature = (
      path: path,
      size: file.size,
      sha: file.sha256,
      modified: stat.modified,
      changed: stat.changed,
    );
    if (_passageModelVerification == signature) return true;
    if (!await _verifyModelFile(path, file.size, file.sha256)) return false;
    final after = await File(path).stat();
    if (after.size != stat.size ||
        after.modified != stat.modified ||
        after.changed != stat.changed) {
      return false;
    }
    _passageModelVerification = signature;
    return true;
  }

  Future<void> _stopPassageModelDownload() async {
    final task = _passageModelDownload;
    if (task == null) return;
    task.cancel.cancel();
    try {
      await task.future;
    } catch (_) {
      // המבקשים מקבלים את הכשל; סגירת הספרייה מחכה רק לסיום הכתיבה.
    }
  }

  Future<void> _discardPassageModelStaging() =>
      _discardingPassageModelStaging ??= _deletePassageModelStaging()
          .whenComplete(() => _discardingPassageModelStaging = null);

  Future<void> _deletePassageModelStaging() async {
    final staging = _passageModelStagingDirectory;
    if (staging == null) return;
    // סגירה מקבילה חייבת להמתין לאותה מחיקה גם אחרי שהבעלות נמסרה לה.
    _passageModelStagingDirectory = null;
    final directory = Directory(staging);
    if (await directory.exists()) await directory.delete(recursive: true);
  }

  Future<void> _runJob({required bool userInitiated}) {
    _listenToConsent();
    if (userInitiated) _reportJobFailures = true;
    if (_job != null) {
      _updateRequested = true;
      if (userInitiated && _jobCancel.isCancelled) _restartCancelledJob = true;
      return _job!;
    }
    return _job = _jobBody().whenComplete(() => _job = null);
  }

  Future<void> _jobBody() async {
    _jobCancel = SemanticCancelHandle();
    try {
      do {
        _updateRequested = false;
        _restartCancelledJob = false;
        try {
          await _performJob();
          _lastFailure = null;
        } on PatchDownloadCancelled {
          // ביטול מפורש אינו כשל.
        } catch (error, stackTrace) {
          final failure = _failureOf(error);
          failureLog.record('download', failure, details: _failureDetails);
          if (failure.kind == SemanticFailureKind.vectorsBusy) {
            _scheduleBusyRetry();
          } else if (failure.kind != SemanticFailureKind.cancelled) {
            _log('download', error, stackTrace);
            // כשל ברקע לא מציף את הממשק; בקשה חדשה מריצה את הגרסה העדכנית.
            if (_reportJobFailures) _lastFailure = failure;
          }
        }
        _jobPhase = null;
        _jobProgress = null;
        await refresh();
        if (_restartCancelledJob &&
            !_settings.downloadPaused &&
            !_moveInProgress &&
            _isConsentGranted()) {
          _jobCancel = SemanticCancelHandle();
        }
      } while (_updateRequested &&
          !_jobCancel.isCancelled &&
          !_settings.downloadPaused &&
          !_moveInProgress &&
          _isConsentGranted());
    } finally {
      _staged.clearVerification();
      _resetJobState();
      _reportJobFailures = false;
      _explicitUpdate = false;
    }
  }

  void _resetJobState() {
    _jobPhase = null;
    _jobProgress = null;
    _jobSteps = const [];
    _jobTotalBytes = 0;
    _jobModelBytes = 0;
    _jobFromStaged = false;
  }

  /// התקנה אחרת של הסט רצה: מנסים שוב מאוחר יותר, בלי כשל.
  void _scheduleBusyRetry() {
    _busyRetry?.cancel();
    _busyRetry = Timer(_busyRetryDelay, scheduleVectorsUpdate);
  }

  /// ברקע מדלג בשקט; בבקשת משתמש זורק [kind].
  void _skipOrThrow(SemanticFailureKind kind) {
    if (_reportJobFailures) throw SemanticFailure(kind);
  }

  Future<void> _performJob() async {
    if (!_isPlatformSupported()) return;
    if (!_isConsentGranted()) {
      return _skipOrThrow(SemanticFailureKind.consentRequired);
    }
    if (_vectorsUpdate case final update?) return _performKeyedJob(update);
    final offline = _settings.isOfflineMode;
    _jobFromStaged = await _staged.hasData();
    if (offline && !_jobFromStaged) {
      return _skipOrThrow(SemanticFailureKind.offline);
    }
    if (_moveInProgress) return _skipOrThrow(SemanticFailureKind.libraryMoving);
    if ((await _safeStatus()).state == SemanticBackendState.notInBuild) return;

    var paths = await _paths(model: modelChoice);
    // a keyed set is the engine's: its own update keeps it current
    if (await _engineManaged(paths.vectorsDirectory)) return;
    final version = await _libraryVersion();
    if (version == null) {
      throw const SemanticFailure(SemanticFailureKind.libraryVersionUnknown);
    }
    SemanticVectorsSummary installed;
    try {
      installed = await _backend.vectorsInfo(paths.vectorsDirectory);
    } on SemanticFailure catch (failure) {
      if (failure.kind != SemanticFailureKind.artifactCorrupt) rethrow;
      installed = SemanticVectorsSummary.absent;
      _needsRepair = true;
    }
    _vectors = installed;
    // בלי רכיב ההרצה הנתונים אינם שמישים; עדיף להיכשל לפני הורדה של כ-1.8GB.
    if (_onnxRuntimePath() == null) {
      throw const SemanticFailure(
        SemanticFailureKind.onnxRuntimeMissing,
        'the bundled ONNX Runtime library is missing',
      );
    }
    final updateDue =
        _explicitUpdate ||
        isSemanticRoutineUpdateDue(
          frequency: _settings.updateFrequency,
          lastUpdate: _settings.lastVectorsUpdate,
          now: DateTime.now(),
        );
    if (!updateDue && isCatalogSwitchPending) return;
    final routineUpdateBlocked =
        !updateDue &&
        installed.libraryVersion != version &&
        await _isRoutineUpdate(installed);
    if (!offline && updateDue) {
      await _refreshCatalog();
      if (_jobCancel.isCancelled) return;
      if (_moveInProgress) {
        return _skipOrThrow(SemanticFailureKind.libraryMoving);
      }
      if (!_isConsentGranted()) {
        return _skipOrThrow(SemanticFailureKind.consentRequired);
      }
      if (_settings.isOfflineMode) {
        return _skipOrThrow(SemanticFailureKind.offline);
      }
      paths = await _paths(model: modelChoice);
    }
    final modelIdentity = await _loadIdentity(
      _requestedModelReleases[quantization]?.family ??
          SemanticVectorsFamily.anchor,
    );
    SemanticVectorsRelease? release;
    if (routineUpdateBlocked) {
      release = await _staged.stagedRelease(
        version,
        await _vectorsCandidates(await _installedFamily(installed)),
      );
      for (final file in release?.files ?? <SemanticVectorsFile>[]) {
        if (await _staged.verifiedStagedFile(
              file.name,
              file.size,
              file.sha256,
              isCancelled: () => _jobCancel.isCancelled,
            ) ==
            null) {
          release = null;
          break;
        }
      }
    }
    if (routineUpdateBlocked && release == null) {
      // הווקטורים ממתינים לתדירות, אבל רכיב החיפוש שנבחר (למשל דיוק אחר) יורד.
      final selected = quantization;
      final model = await _missingModelFiles(paths, selected);
      if (model.missing.isNotEmpty) {
        _jobModelBytes = model.missing.fold(0, (sum, t) => sum + t.file.size);
        _jobTotalBytes = _jobModelBytes;
        _jobSteps = const [SemanticDownloadItem.model];
        await _ensureModel(paths, modelIdentity, model);
      }
      await _removeLegacyModels(paths, selected, model.release, modelIdentity);
      return;
    }

    // ה-release נמצא לפני הורדת המודל: בלי וקטורים לגרסה הזו אין מה להוריד.
    SemanticVectorsRelease? onlineRelease;
    final installedFamily = await _installedFamily(installed);
    final installedModelMatches = await _hasCurrentModel(installed);
    final upToDate =
        installed.present &&
        installed.libraryVersion == version &&
        installedFamily == _preferredFamily &&
        installedModelMatches &&
        !_needsRepair;
    if (!upToDate) {
      final candidates = await _vectorsCandidates(
        installedModelMatches ? installedFamily : null,
      );
      release ??= await _staged.locate(
        version,
        offline: offline,
        candidates: candidates,
        online: () async =>
            onlineRelease = await _locator.findForLibraryVersion(
              version,
              libraryTag: _libraryTagHint,
              candidates: candidates,
            ),
      );
      if (release == null) {
        _unpublishedVersion = version;
      } else {
        _unpublishedVersion = null;
        if (release.releaseTag == _settings.skippedVectorsRelease) {
          release = null;
        } else if (_isInstalledRelease(installed, release)) {
          // המשפחה המועדפת לא פורסמה, והסט של זו שפורסמה כבר מותקן.
          release = null;
        }
      }
    }
    if (release == null &&
        (!installedModelMatches ||
            (_requestedModelReleases[quantization]?.family != null &&
                installedFamily != _preferredFamily))) {
      return;
    }

    // deltas רק מהרשת: נתונים מוכנים של מסייע ההורדה הם base, והוא גובר.
    final chain =
        release != null &&
            identical(release, onlineRelease) &&
            !_jobFromStaged &&
            _deltaChainFailedFor != release.releaseTag &&
            !_needsRepair &&
            installed.present &&
            installedFamily == release.family &&
            installed.identityDigest == release.identityDigest
        ? await _locator.findDeltaChain(
            target: release,
            installedVersion: installed.libraryVersion,
          )
        : null;
    final selected = quantization;
    final model = await _missingModelFiles(paths, selected);
    _jobModelBytes = model.missing.fold(0, (sum, t) => sum + t.file.size);
    _jobTotalBytes = _jobModelBytes + _downloadSizeOf(chain ?? [?release]);
    _jobSteps = [
      if (model.missing.isNotEmpty) SemanticDownloadItem.model,
      if (release != null) ...[
        SemanticDownloadItem.vectors,
        SemanticDownloadItem.install,
      ],
    ];
    await _ensureModel(paths, modelIdentity, model);
    await _removeLegacyModels(paths, selected, model.release, modelIdentity);
    if (_jobCancel.isCancelled) return;
    if (release != null) {
      await _installRelease(
        paths,
        release,
        chain: chain,
        // גם שינוי בקובץ אחרי האימות אינו מתיר מעבר לרשת.
        download: routineUpdateBlocked
            ? _staged.wrap(
                _download,
                isOffline: () => true,
                onChecking: _showChecking,
                onSource: _showSource,
              )
            : _fetch,
      );
      if (_jobCancel.isCancelled) return;
    }
    _compactIfNeeded();
  }

  /// מתקין את [base], או את [chain] — ה-deltas אליו — כשיש. delta שהמנוע
  /// דוחה מחזיר ל-[base]; [vectorsStart] הוא מה שכבר נספר בהתקדמות.
  Future<void> _installRelease(
    SemanticPaths paths,
    SemanticVectorsRelease base, {
    List<SemanticVectorsRelease>? chain,
    int? vectorsStart,
    SemanticFileDownloader? download,
  }) async {
    final plan = chain ?? [base];
    await _stopCompaction();
    if (_jobCancel.isCancelled) return;
    await _ensureOwnedOrAbsent(paths.vectorsDirectory, allowEmpty: true);
    await _ensureOwnedOrAbsent(paths.vectorsDownloadDirectory);
    await markSemanticDirectory(paths.vectorsDownloadDirectory);
    final downloadDir = Directory(paths.vectorsDownloadDirectory);
    await _removeForeignDownloads(downloadDir, plan);
    var done = vectorsStart ?? _jobModelBytes;
    await _ensureDiskSpace(downloadDir.path, plan, done);
    for (final release in plan) {
      bool installed;
      try {
        final segment = await _downloadVectors(
          downloadDir.path,
          release,
          done,
          download: download,
        );
        if (_jobCancel.isCancelled) return;
        installed = await _installStep(paths, release, segment, done);
      } catch (error, stackTrace) {
        if (chain == null || !_isBrokenDelta(error)) rethrow;
        _log('delta ${release.releaseTag}', error, stackTrace);
        installed = false;
      }
      if (!installed) {
        // בלי זה כל עבודה הייתה מחשבת שוב את אותה שרשרת ונכשלת בה.
        _deltaChainFailedFor = base.releaseTag;
        _jobTotalBytes = done + base.downloadSize;
        return _installRelease(
          paths,
          base,
          vectorsStart: done,
          download: download,
        );
      }
      done += release.downloadSize;
      // צעד שהותקן אינו נחוץ עוד; ההורדות החלקיות של הבאים נשמרות.
      if (plan.length > 1) {
        await _removeForeignDownloads(
          downloadDir,
          plan.sublist(plan.indexOf(release) + 1),
        );
      }
    }
    await _settings.setLastVectorsUpdate(DateTime.now());
    try {
      await deleteSemanticOwnedDirectory(downloadDir.path);
    } on FileSystemException catch (error, stackTrace) {
      _log('cleanup', error, stackTrace);
    }
  }

  /// סט תקין של המודל והמשפחה הנוכחיים, שרק גרסת הספרייה שלו ישנה.
  Future<bool> _isRoutineUpdate(SemanticVectorsSummary installed) async =>
      installed.present &&
      !_needsRepair &&
      !_repairModel &&
      await _installedFamily(installed) == _preferredFamily &&
      await _hasCurrentModel(installed);

  /// מתקין release אחד מ-[segment]; `false` כשהצעד אינו ממשיך את הסט.
  /// [before] — הבתים שנספרו לפני ההורדה של [release].
  Future<bool> _installStep(
    SemanticPaths paths,
    SemanticVectorsRelease release,
    String segment,
    int before, {
    String? updateFromIdentityDigest,
  }) async {
    final family = release.family;
    final identity = await _loadIdentity(family);
    _setJob(
      SemanticAvailabilityPhase.installing,
      _progressOf(SemanticDownloadItem.install, before + release.downloadSize),
    );
    final repair = _needsRepair;
    // ב-Windows אי אפשר להחליף קובץ ממופה, ומשפחה אחרת נפתחת עם model.json אחר.
    final identityChanges =
        _vectors?.present == true &&
        (_vectors!.identityDigest != release.identityDigest ||
            family != await _installedFamily(_vectors) ||
            !await _hasCurrentModel(_vectors));
    if (repair || identityChanges) {
      _cancelAllSearches();
      await _closeSession();
    }
    // בהחלפה רגילה כותבים מראש לצורך תאימות. עדכון מהכונן מזהה את
    // המשפחה לפי זהות החלוקה שהמנוע קורא מהדור המותקן.
    if (family == SemanticVectorsFamily.windows &&
        release.identityDigest.isNotEmpty &&
        updateFromIdentityDigest == null) {
      await markSemanticDirectory(paths.vectorsDirectory);
      await File(
        _windowsIdentityFile(paths),
      ).writeAsString(release.identityDigest, flush: true);
    }
    // איחוד או פינוי שהתחילו בזמן ההורדה (אחרי חימום) תופסים את הסט.
    await _stopCompaction();
    try {
      await _backend.installVectors(
        SemanticInstallRequest(
          vectorsDir: paths.vectorsDirectory,
          segmentPath: segment,
          manifestJson: release.manifestJson,
          publishedManifestSha256: release.publishedManifestSha256,
          modelIdentityJson: identity.rawJson,
          updateFromIdentityDigest: updateFromIdentityDigest,
        ),
        cancel: _jobCancel,
      );
    } on SemanticFailure catch (failure) {
      if (failure.kind != SemanticFailureKind.artifactIncompatible) rethrow;
      if (updateFromIdentityDigest != null) {
        if (failure.field == 'update_from_identity_digest') return false;
        rethrow;
      }
      // delta שאינו ממשיך את הסט (delta.*, או פרסום חוזר): ה-base מחליף אותו.
      if (release.isDelta) {
        _log('install', failure, StackTrace.current);
        return false;
      }
      // פרסום חוזר, או chunking/store שהמנוע לא קורא: לא מורידים שוב.
      if (!const {
        'segment_id',
        'model.chunking_identity',
        'store.store_format_version',
        'store.vector_precision',
      }.contains(failure.field)) {
        rethrow;
      }
      _log('install', failure, StackTrace.current);
      await _settings.setSkippedVectorsRelease(release.releaseTag);
    }
    _needsRepair = false;
    if (repair) _lastFailure = null;
    _invalidateCoveredBooks();
    _vectors = await _backend.vectorsInfo(paths.vectorsDirectory);
    return true;
  }

  /// מאחד ברקע סט שהמנוע מבקש לאחד (אחרי deltas), ומפנה את הגיבוי של דור
  /// שהסשן הפתוח משרת; לעולם לא בעליית התוכנה.
  void _compactIfNeeded() {
    if ((_vectors?.needsCompaction != true && !_shouldRetirePrevious) ||
        _compaction != null ||
        _moveInProgress ||
        _removingData) {
      return;
    }
    final cancel = _compactCancel = SemanticCancelHandle();
    _compaction = _compact(cancel).whenComplete(() => _compaction = null);
  }

  Future<void> _compact(SemanticCancelHandle cancel) async {
    var retiring = false;
    try {
      final dir = (await _paths()).vectorsDirectory;
      // גרסת המסד אינה מוכיחה שהאינדקס מלא ועדכני; בלי גרסת אינדקס מאומתת
      // מאחדים בלי לנפות רשומות מול האינדקס, שעשוי להיות חלקי.
      if (_vectors?.needsCompaction == true) {
        await _backend.compactVectors(dir, cancel: cancel);
        _invalidateCoveredBooks();
        if (!cancel.isCancelled) _vectors = await _backend.vectorsInfo(dir);
      }
      if (!_shouldRetirePrevious || cancel.isCancelled) return;
      _cancelRetirementRetry();
      retiring = true;
      _retiredGeneration = _vectors!.generation;
      // המנוע מפנה רק אם הסשן שלו משרת את הדור החי השלם, תחת נעילת הסט.
      final retired = await _backend.retirePreviousGeneration(
        dir,
        cancel: cancel,
      );
      retiring = false;
      if (retired && !cancel.isCancelled) {
        _vectors = await _backend.vectorsInfo(dir);
      }
    } on SemanticFailure catch (failure) {
      if (retiring &&
          (failure.kind == SemanticFailureKind.vectorsBusy ||
              failure.kind == SemanticFailureKind.cancelled)) {
        _retiredGeneration = null;
      }
      if (failure.kind == SemanticFailureKind.vectorsBusy) {
        if (retiring) {
          if (!cancel.isCancelled && _shouldRetirePrevious) {
            _scheduleRetirementRetry();
          }
        } else {
          _scheduleBusyRetry();
        }
      } else if (failure.kind != SemanticFailureKind.cancelled) {
        _log('compact', failure, StackTrace.current);
      }
    } catch (error, stackTrace) {
      _log('compact', error, stackTrace);
    }
  }

  bool get _shouldRetirePrevious =>
      _openQuantization != null &&
      _warmingUp == null &&
      _vectors?.present == true &&
      _vectors?.generation != _retiredGeneration;

  void _scheduleRetirementRetry() {
    _retirementRetry ??= Timer(_busyRetryDelay, () {
      _retirementRetry = null;
      if (_shouldRetirePrevious &&
          _jobPhase != SemanticAvailabilityPhase.installing) {
        _compactIfNeeded();
      }
    });
  }

  void _cancelRetirementRetry() {
    _retirementRetry?.cancel();
    _retirementRetry = null;
  }

  /// מבטל איחוד שרץ וממתין לו: התקנה, מחיקה והעברה צריכות את הסט פנוי.
  Future<void> _stopCompaction() async {
    _cancelRetirementRetry();
    _compactCancel.cancel();
    await _compaction;
  }

  /// delta פגום או נדחה: ה-base מחליף אותו. רשת, מקום וביטול — לא.
  static bool _isBrokenDelta(Object error) => switch (error) {
    PatchDownloadException() => true,
    SemanticFailure(:final kind) => !const {
      SemanticFailureKind.cancelled,
      SemanticFailureKind.vectorsBusy,
      SemanticFailureKind.insufficientDiskSpace,
      SemanticFailureKind.offline,
      SemanticFailureKind.network,
      SemanticFailureKind.rateLimited,
    }.contains(kind),
    _ => false,
  };

  static int _downloadSizeOf(List<SemanticVectorsRelease> plan) =>
      plan.fold(0, (sum, release) => sum + release.downloadSize);

  /// לא כותבים לתוך תיקייה באותו שם שאינה שלנו.
  static Future<void> _ensureOwnedOrAbsent(
    String dir, {
    bool allowEmpty = false,
    bool allowVectorMarkers = true,
  }) async {
    final directory = Directory(dir);
    if (!await directory.exists() ||
        await isSemanticOwnedDirectory(
          dir,
          allowVectorMarkers: allowVectorMarkers,
        )) {
      return;
    }
    if (allowEmpty && await directory.list().isEmpty) return;
    throw SemanticFailure(
      SemanticFailureKind.internal,
      '$dir exists and does not belong to semantic search',
    );
  }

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
    await _ensureOwnedOrAbsent(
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
        await _checkPublishedIdentity(partial, identity);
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
          await _hasLinkedModelFiles(paths) ||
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
      _log('cleanup', error, stackTrace);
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
        _log('cleanup', error, stackTrace);
      }
    }
  }

  // קישורים בתיקיית מודל נוכחית יכולים להפנות לקבצים בתיקייה הישנה.
  static Future<bool> _hasLinkedModelFiles(SemanticPaths paths) async {
    for (final path in {
      paths.modelDirectory,
      for (final choice in SemanticModelChoice.values)
        paths.forModel(choice).modelDirectory,
    }) {
      final directory = Directory(path);
      if (await FileSystemEntity.isLink(directory.path) ||
          (await directory.exists() &&
              await directory
                  .list(followLinks: false)
                  .any((entry) => entry is Link))) {
        return true;
      }
    }
    return false;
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
      if (zipped == null || cancelled() || _isCancellation(error)) rethrow;
      _log('download ${file.name}; trying ${zipped.name}', error, stackTrace);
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

  static bool _isCancellation(Object error) =>
      error is PatchDownloadCancelled ||
      (error is SemanticFailure && error.kind == SemanticFailureKind.cancelled);

  /// ה-model.json שב-release אמור להיות זהה לנכס המצורף; אם לא — הנכס גובר.
  static Future<void> _checkPublishedIdentity(
    String downloaded,
    SemanticModelIdentity bundled,
  ) async {
    final published = await File(downloaded).readAsString();
    if (published != bundled.rawJson) {
      debugPrint(
        '[SemanticSearch] model.json in the release differs from the bundled '
        'asset; using the bundled copy',
      );
    }
  }

  /// [before] — מה שכבר נספר: רכיב החיפוש וצעדים קודמים בשרשרת.
  Future<String> _downloadVectors(
    String downloadDir,
    SemanticVectorsRelease release,
    int before, {
    SemanticFileDownloader? download,
  }) async {
    var done = before;
    final parts = <String>[];
    _reportProgress(SemanticDownloadItem.vectors, done, force: true);
    for (final file in release.files) {
      final dest = p.join(downloadDir, file.name);
      final start = done;
      await (download ?? _fetch)(
        url: file.downloadUrl,
        destPath: dest,
        resumeIdentity:
            '${release.releaseTag}|${file.name}|${file.assetId}|${file.sha256}',
        expectedSize: file.size,
        expectedSha256: file.sha256,
        onProgress: (received, _) =>
            _reportProgress(SemanticDownloadItem.vectors, start + received),
        isCancelled: () => _jobCancel.isCancelled,
      );
      done += file.size;
      parts.add(dest);
    }
    if (parts.length == 1) return parts.single;

    // segment מפוצל: החלקים מחוברים לפי סדר המניפסט ונמחקים בדרך. כל הבתים
    // כבר נספרו, ולכן החיבור מוצג כהתקנה ולא כהורדה שעומדת על 100%.
    _setJob(
      SemanticAvailabilityPhase.installing,
      _progressOf(SemanticDownloadItem.install, done),
    );
    final segment = p.join(downloadDir, release.segmentFileName);
    final sink = File(segment).openWrite();
    try {
      for (final part in parts) {
        await sink.addStream(
          File(part).openRead().map((bytes) {
            if (_jobCancel.isCancelled) throw const PatchDownloadCancelled();
            return bytes;
          }),
        );
        await CompanionAssetsService.discardDownload(part);
      }
    } finally {
      await sink.close();
    }
    return segment;
  }

  /// מוחק מתיקיית ההורדות כל מה שאינו של [plan]; הורדות חלקיות שלו נשמרות.
  Future<void> _removeForeignDownloads(
    Directory dir,
    List<SemanticVectorsRelease> plan,
  ) async {
    final names = [
      for (final release in plan) ...release.files.map((file) => file.name),
    ];
    await for (final entity in dir.list()) {
      final name = p.basename(entity.path);
      if (name == kSemanticOwnerMarker || names.any(name.startsWith)) continue;
      try {
        await entity.delete(recursive: true);
      } on FileSystemException catch (error, stackTrace) {
        _log('cleanup', error, stackTrace);
      }
    }
  }

  /// צריך מקום להורדות שנותרו ול-segments הפרוסים שההתקנות יכתבו.
  Future<void> _ensureDiskSpace(
    String downloadDir,
    List<SemanticVectorsRelease> plan,
    int done,
  ) async {
    final info = await _diskSpace(downloadDir);
    if (info.freeBytes < 0) return;
    _reportProgress(SemanticDownloadItem.vectors, done, force: true);
    var remaining = 0;
    for (final file in plan.expand((release) => release.files)) {
      // קובץ מוכן באותו כונן עובר ב-rename ואינו תופס מקום נוסף.
      final staged = await _staged.stagedFile(file.name);
      if (staged != null &&
          info.volumeId != null &&
          (await _diskSpace(p.dirname(staged.path))).volumeId ==
              info.volumeId &&
          await _staged.verifiedStagedFile(
                file.name,
                file.size,
                file.sha256,
                onChecking: _showChecking,
                isCancelled: () => _jobCancel.isCancelled,
              ) !=
              null) {
        continue;
      }
      final partial = File(p.join(downloadDir, file.name));
      final have = await partial.exists() ? await partial.length() : 0;
      remaining += (file.size - have).clamp(0, file.size);
    }
    final needed =
        remaining +
        plan.fold(0, (sum, release) => sum + release.segmentUncompressedSize);
    if (info.freeBytes < needed) {
      throw SemanticFailure(
        SemanticFailureKind.insufficientDiskSpace,
        'needs $needed bytes, ${info.freeBytes} free',
      );
    }
  }

  void _setJob(
    SemanticAvailabilityPhase phase,
    SemanticDownloadProgress? progress,
  ) {
    _jobPhase = phase;
    _jobProgress = progress;
    _emit(
      SemanticAvailability(
        phase: phase,
        consentGranted: true,
        progress: progress,
        unpublishedLibraryVersion: _unpublishedVersion,
        installedDataUsable:
            phase == SemanticAvailabilityPhase.downloading &&
            _availability.isUsable,
        catalogRevision: _catalog?.current?.revision,
      ),
    );
  }

  /// בדיקת קובץ מוכן: אותו שלב, בלי מדידה.
  void _showChecking(bool checking) {
    final progress = _jobProgress;
    if (progress == null) return;
    _setJob(
      SemanticAvailabilityPhase.downloading,
      progress.withChecking(checking),
    );
  }

  void _showSource(bool staged) {
    if (_jobFromStaged == staged) return;
    _jobFromStaged = staged;
    final progress = _jobProgress;
    if (progress != null) {
      _reportProgress(progress.item, progress.receivedBytes, force: true);
    }
  }

  /// ההתקדמות הכוללת של העבודה בשלב [item], אחרי [received] בתים.
  SemanticDownloadProgress _progressOf(
    SemanticDownloadItem item,
    int received,
  ) {
    final index = _jobSteps.indexOf(item);
    return SemanticDownloadProgress(
      item: item,
      receivedBytes: received,
      totalBytes: _jobTotalBytes > 0 ? _jobTotalBytes : null,
      step: index < 0 ? 1 : index + 1,
      stepCount: _jobSteps.isEmpty ? 1 : _jobSteps.length,
      staged: _jobFromStaged,
    );
  }

  /// מעדכן את ההתקדמות בצעדים של חצי אחוז, לא בכל chunk.
  void _reportProgress(
    SemanticDownloadItem item,
    int received, {
    bool force = false,
  }) {
    final previous = _jobProgress;
    final total = _jobTotalBytes;
    final step = total > 0 ? total ~/ 200 : 1 << 20;
    if (!force &&
        previous != null &&
        previous.item == item &&
        received - previous.receivedBytes < step &&
        received != total) {
      return;
    }
    _setJob(SemanticAvailabilityPhase.downloading, _progressOf(item, received));
  }

  // ── עזרים ───────────────────────────────────────────────────────────────

  Future<SemanticBackendStatus> _safeStatus() async {
    try {
      return await _backend.status();
    } catch (error, stackTrace) {
      _log('status', error, stackTrace);
      return const SemanticBackendStatus(
        state: SemanticBackendState.other,
        rawState: 'unknown',
      );
    }
  }

  Future<SemanticModelIdentity> _loadIdentity(
    SemanticVectorsFamily family,
  ) async => _identities[family] ??= SemanticModelIdentity.parse(
    family.identityJson ?? await _identityLoader(family),
  );

  Future<bool> _hasCurrentModel(SemanticVectorsSummary? vectors) async =>
      vectors != null &&
      vectors.present &&
      vectors.modelFamilyId ==
          (await _loadIdentity(
            _modelReleases[quantization]?.family ??
                await _installedFamily(vectors),
          )).familyId;

  SemanticVectorsFamily get _preferredFamily =>
      _requestedModelReleases[quantization]?.family ??
      (_backend.supportsLongLineWindows
          ? SemanticVectorsFamily.windows
          : SemanticVectorsFamily.anchor);

  /// המשפחות שמחפשים להן release, המועדפת ראשונה. מי שכבר מחזיק סט של
  /// המשפחה המועדפת ממתין לה, ולא יורד בינתיים לסט הישן.
  Future<List<SemanticVectorsCandidate>> _vectorsCandidates(
    SemanticVectorsFamily? installed,
  ) async => [
    for (final family in {
      if (!_preferredFamily.isWindowed || _backend.supportsLongLineWindows)
        _preferredFamily,
      if (_requestedModelReleases[quantization]?.family == null &&
          installed != _preferredFamily)
        SemanticVectorsFamily.anchor,
    })
      (
        family: family,
        modelFamilyId: (await _loadIdentity(family)).familyId,
        chunkingIdentity: (await _loadIdentity(family)).chunkingIdentity,
      ),
  ];

  /// ה-identity digest של משפחת החלונות, בתוך תיקיית הסט: עובר איתה בהעברה
  /// ואינו תלוי בהגדרות.
  static String _windowsIdentityFile(SemanticPaths paths) =>
      p.join(paths.vectorsDirectory, kSemanticWindowsIdentityFileName);

  /// משפחת הסט מזוהה לפי המטא־דאטה שהמנוע קרא מהדור המותקן.
  Future<SemanticVectorsFamily> _installedFamily(
    SemanticVectorsSummary? vectors,
  ) async {
    if (vectors == null || vectors.identityDigest.isEmpty) {
      return SemanticVectorsFamily.anchor;
    }
    final catalogProfile = _catalog?.forFamily(vectors.modelFamilyId);
    if (catalogProfile != null) return catalogProfile.family;
    final chunking = vectors.chunkingIdentity;
    if (chunking != null) {
      for (final family in SemanticVectorsFamily.values) {
        final identity = await _loadIdentity(family);
        if (vectors.modelFamilyId == identity.familyId &&
            chunking == identity.chunkingIdentity) {
          return family;
        }
      }
      return SemanticVectorsFamily.anchor;
    }
    final selectedFamily = _modelReleases[quantization]?.family;
    if (selectedFamily != null &&
        vectors.modelFamilyId ==
            (await _loadIdentity(selectedFamily)).familyId) {
      return selectedFamily;
    }
    final marker = File(_windowsIdentityFile(await _paths()));
    final windows =
        await marker.exists() &&
        (await marker.readAsString()).trim() == vectors.identityDigest;
    return windows
        ? SemanticVectorsFamily.windows
        : SemanticVectorsFamily.anchor;
  }

  /// [installed] הוא כבר הסט של [release]: אותה גרסה ואותה זהות.
  bool _isInstalledRelease(
    SemanticVectorsSummary installed,
    SemanticVectorsRelease release,
  ) =>
      !_needsRepair &&
      installed.present &&
      installed.libraryVersion == release.toLibraryVersion &&
      installed.identityDigest.isNotEmpty &&
      installed.identityDigest == release.identityDigest;

  static SemanticFailure _failureOf(Object error) => switch (error) {
    final SemanticFailure failure => failure,
    GithubRateLimitException() => SemanticFailure(
      SemanticFailureKind.rateLimited,
      '$error',
    ),
    PatchDownloadException() => SemanticFailure(
      SemanticFailureKind.checksumMismatch,
      '$error',
    ),
    PatchNetworkException() ||
    http.ClientException() ||
    SocketException() ||
    TimeoutException() => SemanticFailure(
      SemanticFailureKind.network,
      '$error',
    ),
    _ => SemanticFailure(SemanticFailureKind.internal, '$error'),
  };

  static Future<SemanticPaths> _defaultPaths() async {
    final library =
        Settings.getValue<String>(SettingsRepository.keyLibraryPath) ?? '.';
    return SemanticPaths(
      DatabaseConstants.getDatabaseDirectoryPath(),
      root: p.dirname(library),
    );
  }

  /// משתנה בכל שינוי בתוכן האינדקס הלקסיקלי, שגם בו תלוי הכיסוי.
  static Future<String> _defaultIndexStamp() async =>
      ((await SearchRepository.engineOperations())
              as SearchSnapshotEngineOperations)
          .searchSnapshot();

  static Future<int?> _defaultLibraryVersion() async =>
      int.tryParse(await DataCollectionService().readLibraryVersion());

  static void _log(String step, Object error, StackTrace stackTrace) {
    debugPrint('[SemanticSearch] $step: $error\n$stackTrace');
  }
}

/// תשובת הכיסוי האחרונה, והמצב של הסט והאינדקס שהיא נכונה להם.
class _CoveredBooks {
  const _CoveredBooks({
    required this.setKey,
    required this.stamp,
    required this.cacheable,
    required this.filePaths,
  });

  final String setKey;
  final _CoverageStamp stamp;
  final bool cacheable;
  final Set<String> filePaths;
}

typedef _CoverageStamp = ({String directory, String index, String? vectors});

/// release של רכיב החיפוש והקבצים ממנו שחסרים במכשיר.
typedef _ModelPlan = ({
  SemanticModelRelease release,
  List<({SemanticModelFile file, String dest})> missing,
});

class _PassageModelDownload {
  _PassageModelDownload(this.destination, this.epoch);

  final String destination;
  final int epoch;
  final cancel = SemanticCancelHandle();
  final waiters = <Object>{};
  late final Future<void> future;
}

/// ערוץ חיפוש של צרכן אחד (למשל כרטיסייה): חיפוש חדש מבטל רק את הקודם בו.
class SemanticSearchSession {
  SemanticCancelHandle? _current;

  SemanticCancelHandle _next() {
    _current?.cancel();
    return _current = SemanticCancelHandle();
  }

  /// מבטל את החיפוש הרץ בערוץ, אם יש.
  void cancel() => _current?.cancel();
}

Future<bool> _verifyModelFile(
  String path,
  int expectedSize,
  String expectedSha,
) => Isolate.run(() async {
  final file = File(path);
  if (!await file.exists() || await file.length() != expectedSize) return false;
  return await sha256OfFileFast(path) == expectedSha;
});

/// [file] מתוך ה-zip [archive] אל [dest]: רשומה יחידה בשמו ובגודלו, ואז ה-SHA-256 שלו.
Future<void> _unzipModelFile(
  String archive,
  SemanticModelFile file,
  String dest,
) async {
  final name = file.name;
  final size = file.size;
  final extracted = await Isolate.run(() async {
    final input = openZipInput(archive);
    try {
      final entries = ZipDecoder().decodeStream(input).files;
      if (entries.length != 1) return false;
      final entry = entries.single;
      if (!entry.isFile || entry.name != name || entry.size != size) {
        return false;
      }
      await writeZipEntry(entry, dest);
      File(dest).openSync(mode: FileMode.append)
        ..flushSync()
        ..closeSync();
      return File(dest).lengthSync() == size;
    } on FileSystemException {
      rethrow;
    } catch (_) {
      // zip פגום (גם RangeError של נתונים קטועים) אינו מחזיק את הקובץ.
      return false;
    } finally {
      input.closeSync();
    }
  });
  if (!extracted || !await _verifyModelFile(dest, size, file.sha256)) {
    await CompanionAssetsService.discardDownload(dest);
    throw SemanticFailure(
      SemanticFailureKind.checksumMismatch,
      '${p.basename(archive)} does not hold the published $name',
    );
  }
}
