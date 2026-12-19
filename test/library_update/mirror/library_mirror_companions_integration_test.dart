import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/core/download_network_policy.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/external_catalog/repository/external_catalog_repository.dart';
import 'package:otzaria/library_update/bloc/library_update_bloc.dart';
import 'package:otzaria/library_update/mirror/library_mirror.dart';
import 'package:otzaria/library_update/mirror/library_mirror_companions.dart';
import 'package:otzaria/library_update/mirror/mirror_companion_gate.dart';
import 'package:otzaria/library_update/mirror/library_mirror_http_client.dart';
import 'package:otzaria/library_update/mirror/mirror_read_monitor.dart';
import 'package:otzaria/library_update/mirror/mirror_semantic_vectors.dart';
import 'package:otzaria/library_update/repository/library_update_source.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:otzaria/search/magic_dictionary_downloader.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/models/semantic_paths.dart';
import 'package:otzaria/semantic_search/repository/semantic_mirror_source.dart';
import 'package:otzaria/semantic_search/repository/semantic_mirror_vectors.dart';
import 'package:otzaria/semantic_search/repository/semantic_search_repository.dart';
import 'package:otzaria/tools/biographies/data/biographies_downloader.dart';
import 'package:otzaria/tools/biographies/repository/biographies_repository.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart';

import '../../semantic_search/semantic_test_support.dart';
import '../../support/fake_library_update_service.dart';
import '../../support/hanging_abortable_client.dart';
import '../../support/recording_drive.dart';

/// עדכון הנלווים מכונן דרך ה-BLoC, על תיקיית מראה בפורמט שמשגר העדכונים
/// כותב (Otzaria_Offline_update, ענף feat/mirror-release-history): האינדקס,
/// releases.json לכל ריפו עם היסטוריה, וקבצי הנלווים. התוכן ב-fixture:
/// מילון DICT (v2026.11.20) מול DICT-OLD (v2026.10.02), וביוגרפיות BIO
/// (v0.3.0) מול BIO-OLD (v0.2.0). שרשרת ה-DB עצמה מדומה: אין בדיקה כאן ל-DB.
const _fixture = 'test/fixtures/mirror_api_history/mirror';
const _dictionaryDownload =
    'https://github.com/Otzaria/SeforimMagicIndexer/releases/download/'
    'v2026.11.20/lexical-v2.db';

class _NoNetwork extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _NoNetworkClient();
}

/// כל בקשה דרכו נכשלת, וההודעה נושאת את הכתובת שניסתה לצאת לרשת.
class _NoNetworkClient implements HttpClient {
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      throw StateError('בקשת רשת בריצת מראה: $method $url');

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('בקשת רשת בריצת מראה: ${invocation.memberName}');
}

String _sha(String text) => sha256.convert(utf8.encode(text)).toString();

/// קטלוג מעודכן: הנלווים האחרים הם מושא הבדיקה.
class _Catalog extends ExternalCatalogRepository {
  _Catalog(this.path, {super.httpClient});

  final String path;

  @override
  String get databasePath => path;

  @override
  Future<bool> databaseExists() async => true;

  @override
  Future<int?> getCurrentDatabaseVersion() async => 7;

  @override
  Future<bool> updateDatabaseIfNeeded({
    void Function()? onUpdateAvailable,
    bool Function()? isCancelled,
    void Function(int received, int? total)? onDownloadProgress,
    void Function(double)? onExtractionProgress,
    void Function()? onWaitingForWifi,
  }) async => false;
}

/// ריצת רשת שאינה מסתיימת ואינה בודקת ביטול.
class _StuckNetworkCompanions extends CompanionAssetsService {
  final started = Completer<void>();
  final proceed = Completer<void>();

  @override
  Future<bool> verifyAndUpdate({
    CompanionAssetStatusCallback? onStatus,
    void Function(int received, int? total)? onDownloadProgress,
    bool Function()? isCancelled,
    String? libraryReleaseTag,
    void Function()? onSourceUnreadable,
    void Function(String message)? onItemFailed,
    void Function(String message)? onItemUpdated,
  }) async {
    started.complete();
    await proceed.future;
    return false;
  }
}

/// מקור וקטורים שרושם כמה פעמים נשאל ועודכן.
class _RecordingVectors implements MirrorSemanticVectors {
  _RecordingVectors(this.offered);

  final CompanionMarker? offered;
  var offers = 0;
  var updates = 0;

  @override
  Future<CompanionMarker?> offer() async {
    offers++;
    return offered;
  }

  @override
  CompanionSemanticVectorsRun get update =>
      ({onStatus, onDownloadProgress, required isCancelled}) async {
        updates++;
        return false;
      };
}

/// התקנה ראשונה שאינה מגיבה לביטול עד ש-[release] מושלם; הבאות רגילות.
class _StuckOnceBackend extends FakeBackend {
  final installing = Completer<void>();
  final release = Completer<void>();
  var _stuck = true;

  @override
  Future<SemanticInstallSummary> installVectors(
    SemanticInstallRequest request, {
    required SemanticCancelHandle cancel,
  }) async {
    if (!_stuck) return super.installVectors(request, cancel: cancel);
    _stuck = false;
    installRequests.add(request);
    installing.complete();
    await release.future;
    throw const SemanticFailure(SemanticFailureKind.cancelled);
  }
}

/// הסט המותקן מוחלף בחדש ממנו אחרי ההצעה וההכנה, לפני ההתקנה.
class _NewerAfterPrepBackend extends FakeBackend {
  var _calls = 0;

  @override
  Future<SemanticVectorsSummary> vectorsInfo(String vectorsDir) async {
    final current = await super.vectorsInfo(vectorsDir);
    return ++_calls <= 2
        ? current
        : SemanticVectorsSummary(
            present: true,
            modelFamilyId: current.modelFamilyId,
            libraryVersion: current.libraryVersion + 5,
            libraryReleaseTag: 'v45-20261101000000',
          );
  }
}

void main() {
  late Directory work;
  late String mirrorDir;
  late String dictionaryPath;
  late String biographiesPath;
  late RecordingDrive drive;
  late LibraryMirror mirror;
  Uint8List? bundledBiographies;
  HttpOverrides? previousOverrides;

  void write(String path, String content) => File(path)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(content);

  String read(String path) => File(path).readAsStringSync();

  void installDictionary(String content) {
    write(dictionaryPath, content);
    write('$dictionaryPath.version', _sha(content));
  }

  void installBiographies(String content, String tag) {
    write(biographiesPath, content);
    write('$biographiesPath.version', tag);
  }

  /// כונן שלא התרענן מאז ה-release הקודם של המילון: אינו מכיר את החדש.
  void makeDriveOld() {
    final indexFile = File(p.join(mirrorDir, 'otzaria-mirror-api.json'));
    final index = jsonDecode(indexFile.readAsStringSync()) as Map;
    final repository =
        (index['repositories'] as Map)['Otzaria/SeforimMagicIndexer'] as Map;
    repository['latest'] = 'v2026.10.02';
    final files = index['files'] as Map;
    files.remove(_dictionaryDownload);
    files[_dictionaryDownload.replaceFirst('v2026.11.20', 'v2026.10.02')] = {
      'path': 'companions/lexical.db',
      'size': 'DICT-OLD'.length,
      'sha256': _sha('DICT-OLD'),
    };
    indexFile.writeAsStringSync(jsonEncode(index));
    write(p.join(mirrorDir, 'companions', 'lexical.db'), 'DICT-OLD');
    final releasesFile = File(
      p.join(
        mirrorDir,
        'api',
        'Otzaria',
        'SeforimMagicIndexer',
        'releases.json',
      ),
    );
    final releases = jsonDecode(releasesFile.readAsStringSync()) as List;
    releasesFile.writeAsStringSync(jsonEncode(releases.sublist(1)));
  }

  Future<LibraryUpdateBloc> startBloc({
    Future<http.StreamedResponse>? Function(http.BaseRequest request)? before,
    CompanionAssetsService? network,
    MirrorSemanticVectors Function(
      http.Client reads,
      MirrorReadMonitor monitor,
    )?
    semanticVectors,
  }) async {
    mirror = await LibraryMirror.open(mirrorDir);
    drive = RecordingDrive(LibraryMirrorHttpClient(mirror), before: before);
    final source = LibraryUpdateSource(
      library: FakeLibraryUpdateService(
        LibraryUpdatePlan.none(localVersion: 40, targetVersion: 40),
      ),
      companions: libraryMirrorCompanionAssets(
        drive,
        catalogRepository: (c) =>
            _Catalog(p.join(work.path, 'catalog.db'), httpClient: c),
        dictionaryFactory: (c) => MagicDictionaryDownloader(
          client: c,
          destinationProvider: () async => dictionaryPath,
        ),
        biographiesFactory: (c, authorLinksTag) => BiographiesDownloader(
          client: c,
          destinationProvider: () async => biographiesPath,
          authorLinksTag: authorLinksTag,
          loadAsset: (key) async {
            final bytes = key == BiographiesRepository.bundledAssetKey
                ? bundledBiographies
                : null;
            if (bytes == null) throw StateError('no asset $key');
            return ByteData.sublistView(bytes);
          },
        ),
        invalidateExternalBooksCache: () {},
        semanticVectors: semanticVectors,
      ),
      fromNetwork: false,
    );
    final bloc = LibraryUpdateBloc(
      repository: FakeLibraryUpdateService(
        LibraryUpdatePlan.none(localVersion: 40, targetVersion: 40),
      ),
      isOfflineMode: () => false,
      areUpdatesEnabled: () => true,
      allowPrerelease: () => false,
      companionAssets: network,
      hasInternet: () async => true,
      isSourceReachable: () async => true,
      mirrorSource: (_) => source,
    );
    addTearDown(bloc.close);
    return bloc;
  }

  Future<bool> startMirror(LibraryUpdateBloc bloc) {
    final started = Completer<bool>();
    bloc.add(StartLibraryMirrorUpdate(mirror, started: started));
    return started.future;
  }

  Future<LibraryUpdateState> until(
    LibraryUpdateBloc bloc,
    LibraryUpdateStatus status,
  ) => bloc.stream
      .firstWhere((s) => s.status == status)
      .timeout(const Duration(seconds: 10));

  setUp(() {
    work = Directory.systemTemp.createTempSync('mirror_companions_it_');
    mirrorDir = p.join(work.path, 'mirror');
    for (final entity in Directory(
      _fixture,
    ).listSync(recursive: true).whereType<File>()) {
      final target = p.join(mirrorDir, p.relative(entity.path, from: _fixture));
      File(target).parent.createSync(recursive: true);
      entity.copySync(target);
    }
    dictionaryPath = p.join(work.path, 'profile', 'lexical.db');
    biographiesPath = p.join(work.path, 'profile', 'biographies.json.gz');
    bundledBiographies = null;
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = _NoNetwork();
  });

  tearDown(() {
    HttpOverrides.global = previousOverrides;
    work.deleteSync(recursive: true);
  });

  test('מילון ישן והכונן חדש: מתעדכן, והכונן משתחרר רק בסוף', () async {
    installDictionary('DICT-OLD');
    installBiographies('BIO', 'v0.3.0');
    final bloc = await startBloc();
    final states = <(LibraryUpdateState, int)>[];
    final subscription = bloc.stream.listen(
      (s) => states.add((s, drive.urls.length)),
    );
    addTearDown(subscription.cancel);

    final done = until(bloc, LibraryUpdateStatus.completed);
    expect(await startMirror(bloc), isTrue);
    final completed = await done;

    expect(read(dictionaryPath), 'DICT');
    expect(read('$dictionaryPath.version'), _sha('DICT'));
    expect(read(biographiesPath), 'BIO');
    expect(completed.message, 'הספרייה מעודכנת');
    expect(completed.sourceReleased, isTrue);
    final released = states.firstWhere((s) => s.$1.sourceReleased);
    expect(released.$2, drive.urls.length, reason: 'נקרא מהכונן אחרי השחרור');
    expect(
      states.takeWhile((s) => !s.$1.sourceReleased),
      isNotEmpty,
      reason: 'התקדמות לפני השחרור',
    );
    expect(drive.urls.any((u) => u.toString() == _dictionaryDownload), isTrue);
  });

  test('קישורי מחברים שבכונן מותקנים עם תג הביוגרפיות', () async {
    installDictionary('DICT');
    installBiographies('BIO', 'v0.3.0');
    final bloc = await startBloc();

    final done = until(bloc, LibraryUpdateStatus.completed);
    expect(await startMirror(bloc), isTrue);
    await done;

    final linksPath = p.join(
      p.dirname(biographiesPath),
      'author_biographies.json',
    );
    expect(
      read(linksPath),
      read(p.join(mirrorDir, 'companions', 'author_biographies.json')),
    );
    expect(read('$linksPath.version'), startsWith('v0.3.0\n'));
    expect(
      drive.urls.map((u) => u.host),
      contains('raw.githubusercontent.com'),
      reason: 'הכתובת נפתרת מהכונן ואינה פונה לרשת',
    );
  });

  test('מילון חדש וכונן ישן: אינו נדרס', () async {
    makeDriveOld();
    installDictionary('DICT');
    installBiographies('BIO', 'v0.3.0');
    final bloc = await startBloc();

    final done = until(bloc, LibraryUpdateStatus.completed);
    await startMirror(bloc);
    final completed = await done;

    expect(read(dictionaryPath), 'DICT');
    expect(read('$dictionaryPath.version'), _sha('DICT'));
    expect(
      drive.urls.any((u) => u.path.endsWith('/lexical-v2.db')),
      isFalse,
      reason: 'לא הורד מהכונן הישן',
    );
    expect(completed.message, 'הספרייה מעודכנת');
    expect(completed.sourceReleased, isTrue);
  });

  test(
    'ביוגרפיות ארוזות באפליקציה בלי עותק פרופיל והכונן חדש: מותקנות',
    () async {
      bundledBiographies = Uint8List.fromList(utf8.encode('BIO-OLD'));
      installDictionary('DICT');
      final bloc = await startBloc();

      final done = until(bloc, LibraryUpdateStatus.completed);
      await startMirror(bloc);
      await done;

      expect(read(biographiesPath), 'BIO');
      expect(read('$biographiesPath.version'), 'v0.3.0');
      expect(read(dictionaryPath), 'DICT');
    },
  );

  test('כונן שנשלף באמצע: דיווח פעם אחת, והמותקן נשאר', () async {
    installDictionary('DICT-OLD');
    bundledBiographies = Uint8List.fromList(utf8.encode('BIO-OLD'));
    final bloc = await startBloc(
      before: (request) {
        if (request.url.toString() != _dictionaryDownload) return null;
        Directory(mirrorDir).deleteSync(recursive: true);
        return null;
      },
    );

    final done = until(bloc, LibraryUpdateStatus.completed);
    await startMirror(bloc);
    final completed = await done;

    final warning = LibraryMessages.mirrorCompanionsUnreadable('');
    expect(completed.message.split(warning).length - 1, 1);
    expect(completed.message, startsWith('הספרייה מעודכנת'));
    expect(completed.sourceReleased, isTrue);
    expect(read(dictionaryPath), 'DICT-OLD');
    expect(File('$dictionaryPath.part').existsSync(), isFalse);
    expect(File(biographiesPath).existsSync(), isFalse);
    expect(
      drive.urls.any((u) => u.path.endsWith('/biographies-app.json.gz')),
      isFalse,
      reason: 'אין ממשיכים לקרוא מכונן שנקטע',
    );
  });

  test('ביטול בזמן הורדה מהכונן: נעצר, והמותקן נשאר', () async {
    installDictionary('DICT-OLD');
    final stuck = Completer<void>();
    final bloc = await startBloc(
      before: (request) {
        if (request.url.toString() != _dictionaryDownload) return null;
        stuck.complete();
        return Completer<http.StreamedResponse>().future;
      },
    );

    await startMirror(bloc);
    await stuck.future.timeout(const Duration(seconds: 5));
    final cancelled = until(bloc, LibraryUpdateStatus.idle);
    bloc.add(const CancelLibraryUpdate());
    final state = await cancelled;

    expect(state.message, 'העדכון בוטל');
    expect(read(dictionaryPath), 'DICT-OLD');
    expect(File('$dictionaryPath.part').existsSync(), isFalse);
  });

  test(
    'ריצת רשת שאינה נעצרת: הכונן אינו מעדכן, וההודעה אינה מצהירה הצלחה',
    () async {
      installDictionary('DICT-OLD');
      final network = _StuckNetworkCompanions();
      final bloc = await startBloc(network: network);
      addTearDown(() {
        if (!network.proceed.isCompleted) network.proceed.complete();
      });

      bloc.add(const StartLibraryUpdate(automatic: true));
      await network.started.future.timeout(const Duration(seconds: 5));
      final done = until(bloc, LibraryUpdateStatus.completed);
      await startMirror(bloc);
      final completed = await done;

      expect(
        completed.message,
        LibraryMessages.companionsSkippedNetworkBusy('הספרייה מעודכנת'),
      );
      expect(completed.sourceReleased, isTrue);
      expect(read(dictionaryPath), 'DICT-OLD');
    },
  );

  test('ריצת רשת תקועה בבקשה: נקטעת בביטול, והכונן מתעדכן', () async {
    installDictionary('DICT-OLD');
    final hanging = HangingAbortableClient();
    final network = CompanionAssetsService(
      catalogRepository: () =>
          _Catalog(p.join(work.path, 'catalog.db'), httpClient: hanging),
      dictionaryFactory: () => MagicDictionaryDownloader(
        client: hanging,
        destinationProvider: () async => dictionaryPath,
      ),
    );
    final bloc = await startBloc(network: network);

    bloc.add(const StartLibraryUpdate(automatic: true));
    await hanging.firstRequestStuck().timeout(const Duration(seconds: 5));
    final done = until(bloc, LibraryUpdateStatus.completed);
    await startMirror(bloc);
    final completed = await done;

    expect(hanging.aborted, 1);
    expect(completed.message, 'הספרייה מעודכנת');
    expect(read(dictionaryPath), 'DICT');
  });

  group('חיפוש חכם', () {
    const vectorsDir = 'semantic/v40-20261201064231/vectors';
    const segmentName = 'otzaria-vectors-0e87cbd9-v40-base.oxv.zst';
    late Directory data;
    late FakeBackend backend;
    late FakeSettingsStore settings;
    late SemanticSearchRepository repository;

    SemanticVectorsSummary vectorsOf(int version) => SemanticVectorsSummary(
      present: true,
      identityDigest: 'ef' * 32,
      modelFamilyId: kTestModelFamilyId,
      libraryVersion: version,
      libraryReleaseTag: 'v$version-20261101000000',
    );

    void installVectors(int version) {
      backend.vectors = vectorsOf(version);
    }

    MirrorSemanticVectors Function(http.Client, MirrorReadMonitor) vectors() =>
        (reads, monitor) => SemanticSearchMirrorVectors(
          SemanticMirrorSource.viaClient(mirror, reads, monitor),
          repository: () => repository,
          dataEnabled: () => settings.dataEnabled,
        );

    Future<LibraryUpdateState> runMirror({
      Future<http.StreamedResponse>? Function(http.BaseRequest request)? before,
    }) async {
      final bloc = await startBloc(before: before, semanticVectors: vectors());
      final done = until(bloc, LibraryUpdateStatus.completed);
      await startMirror(bloc);
      return done;
    }

    String vectorsRequests() =>
        drive.urls.where((u) => u.path.contains('vectors-')).join(' ');

    setUp(() {
      data = Directory.systemTemp.createTempSync('mirror_semantic_it_');
      installModelFiles(data);
      backend = FakeBackend()
        ..installResults.add(
          const SemanticInstallSummary(
            kind: 'base',
            libraryVersion: 40,
            segments: 1,
            bytesOnDisk: 10,
            needsCompaction: false,
            alreadyApplied: false,
          ),
        );
      installVectors(39);
      settings = FakeSettingsStore()..dataEnabled = true;
      repository = buildRepository(
        root: data,
        backend: backend,
        settings: settings,
        libraryVersion: 40,
      );
      installDictionary('DICT');
      installBiographies('BIO', 'v0.3.0');
    });

    tearDown(() => data.deleteSync(recursive: true));

    /// ה-segment מפוצל לשני חלקים כמו שהמפרסם מעלה, והמניפסט, רשימת ה-releases
    /// והאינדקס מתואמים אליהם.
    void splitSegment() {
      const parts = ['SEGM', 'ENT'];
      final dir = p.join(mirrorDir, vectorsDir);
      final names = [
        for (var i = 0; i < parts.length; i++) '$segmentName.part-00$i',
      ];
      File(p.join(dir, segmentName)).deleteSync();
      for (final (i, name) in names.indexed) {
        write(p.join(dir, name), parts[i]);
      }
      final manifestName = segmentName.replaceFirst(
        '.oxv.zst',
        '.manifest.json',
      );
      final manifestFile = File(p.join(dir, manifestName));
      final manifest = jsonDecode(manifestFile.readAsStringSync()) as Map;
      manifest['files'] = [
        for (final (i, name) in names.indexed)
          {'file': name, 'size': parts[i].length, 'sha256': _sha(parts[i])},
      ];
      manifestFile.writeAsStringSync(jsonEncode(manifest));
      final manifestSha = _sha(manifestFile.readAsStringSync());
      const base =
          'https://github.com/Otzaria/SeforimLibrary/releases/download/'
          'vectors-qa491-v40-20261201064231';
      final indexFile = File(p.join(mirrorDir, 'otzaria-mirror-api.json'));
      final index = jsonDecode(indexFile.readAsStringSync()) as Map;
      final files = index['files'] as Map;
      files.remove('$base/$segmentName');
      files['$base/$manifestName'] = {
        'path': '$vectorsDir/$manifestName',
        'size': manifestFile.lengthSync(),
        'sha256': manifestSha,
      };
      for (final (i, name) in names.indexed) {
        files['$base/$name'] = {
          'path': '$vectorsDir/$name',
          'size': parts[i].length,
          'sha256': _sha(parts[i]),
        };
      }
      indexFile.writeAsStringSync(jsonEncode(index));
      final releasesFile = File(
        p.join(mirrorDir, 'api', 'Otzaria', 'SeforimLibrary', 'releases.json'),
      );
      final releases = jsonDecode(releasesFile.readAsStringSync()) as List;
      final release = releases.cast<Map>().firstWhere(
        (r) => (r['tag_name'] as String).startsWith('vectors-'),
      );
      release['assets'] = [
        {
          'name': manifestName,
          'size': manifestFile.lengthSync(),
          'digest': 'sha256:$manifestSha',
          'browser_download_url': '$base/$manifestName',
        },
        for (final (i, name) in names.indexed)
          {
            'name': name,
            'size': parts[i].length,
            'digest': 'sha256:${_sha(parts[i])}',
            'browser_download_url': '$base/$name',
          },
      ];
      releasesFile.writeAsStringSync(jsonEncode(releases));
    }

    test('סט חדש בכונן: מותקן במקום מקובץ הכונן, והכונן משתחרר אחרי', () async {
      final completed = await runMirror();

      expect(
        backend.installRequests.single.segmentPath,
        p.join(mirrorDir, vectorsDir, segmentName),
      );
      expect(backend.vectors.libraryVersion, 40);
      expect(
        completed.message,
        LibraryMessages.withCompanionFailure(
          'הספרייה מעודכנת',
          LibraryMessages.mirrorSemanticUpdated,
        ),
      );
      expect(completed.sourceReleased, isTrue);
    });

    test(
      'segment מפוצל: מועתק דרך לקוח המראה גם ב-Wi-Fi בלבד בלי Wi-Fi',
      () async {
        splitSegment();
        final saved = DownloadNetworkPolicy.instance;
        final wifiOnly = DownloadNetworkPolicy(
          isAndroid: true,
          wifiOnlyReader: () => true,
          wifiChanges: () => const Stream<bool>.empty(),
        );
        DownloadNetworkPolicy.instance = wifiOnly;
        addTearDown(() async {
          DownloadNetworkPolicy.instance = saved;
          await wifiOnly.dispose();
        });
        final statuses = <String>[];
        final bloc = await startBloc(semanticVectors: vectors());
        final subscription = bloc.stream.listen((s) => statuses.add(s.message));
        addTearDown(subscription.cancel);

        final done = until(bloc, LibraryUpdateStatus.completed);
        await startMirror(bloc);
        final completed = await done;

        final downloads = SemanticPaths(
          p.join(data.path, 'otzaria'),
        ).vectorsDownloadDirectory;
        final segment = backend.installRequests.single.segmentPath;
        expect(p.dirname(p.dirname(segment)), downloads);
        expect(Directory(downloads).existsSync(), isFalse);
        expect(backend.vectors.libraryVersion, 40);
        expect(statuses, isNot(contains(CommonMessages.waitingForWifi)));
        expect(
          completed.message,
          LibraryMessages.withCompanionFailure(
            'הספרייה מעודכנת',
            LibraryMessages.mirrorSemanticUpdated,
          ),
        );
        expect(vectorsRequests(), contains('.part-000'));
      },
    );

    test('כשל קריאת חלק מהכונן מדווח בלי ניסיונות חוזרים של הרשת', () async {
      splitSegment();
      var requests = 0;
      final completed = await runMirror(
        before: (request) {
          if (!request.url.path.endsWith('.part-000')) return null;
          requests++;
          if (requests != 1) return null;
          return Future.error(http.ClientException('drive disconnected'));
        },
      );
      expect(requests, 1);
      expect(backend.vectors.libraryVersion, 39);
      expect(backend.installRequests, isEmpty);
      expect(
        completed.message,
        LibraryMessages.mirrorCompanionsUnreadable('הספרייה מעודכנת'),
      );
      expect(completed.sourceReleased, isTrue);
    });

    test('מותקן חדש מהכונן: לא נדרס ולא מוצג כשל', () async {
      installVectors(41);

      final completed = await runMirror();

      expect(backend.installRequests, isEmpty);
      expect(backend.vectors.libraryVersion, 41);
      expect(completed.message, 'הספרייה מעודכנת');
    });

    test('התקנה ראשונה נשארת בהורדה מהרשת: הכונן לא נקרא', () async {
      backend.vectors = SemanticVectorsSummary.absent;

      final completed = await runMirror();

      expect(backend.installRequests, isEmpty);
      expect(vectorsRequests(), isEmpty);
      expect(completed.message, 'הספרייה מעודכנת');
    });

    test('החיפוש החכם כבוי: הכונן אינו נשאל על וקטורים', () async {
      settings.dataEnabled = false;

      await runMirror();

      expect(backend.installRequests, isEmpty);
      expect(vectorsRequests(), isEmpty);
    });

    test('segment שהשתנה בכונן: דיווח כונן לא נקרא, והסט הישן נשאר', () async {
      File(
        p.join(mirrorDir, vectorsDir, segmentName),
      ).writeAsStringSync('CORRUPT');

      final completed = await runMirror();

      expect(
        completed.message,
        LibraryMessages.mirrorCompanionsUnreadable('הספרייה מעודכנת'),
      );
      expect(backend.installRequests, isEmpty);
      expect(backend.vectors.libraryVersion, 39);
      expect(completed.sourceReleased, isTrue);
    });

    test('כשל קריאה של רשימת ה-releases: הכונן אינו נקרא, והסט נשאר', () async {
      final completed = await runMirror(
        before: (request) =>
            request.url.path.contains('/releases/tags/vectors-')
            ? Future.error(const FileSystemException('drive unplugged'))
            : null,
      );

      expect(
        completed.message,
        LibraryMessages.mirrorCompanionsUnreadable('הספרייה מעודכנת'),
      );
      expect(backend.installRequests, isEmpty);
      expect(completed.sourceReleased, isTrue);
    });

    test(
      'ביטול כשההתקנה תקועה: הריצה הבאה אינה מדולגת, ואינה מתחילה במקביל',
      () async {
        final stuck = _StuckOnceBackend()
          ..vectors = vectorsOf(39)
          ..installResults.addAll(backend.installResults);
        backend = stuck;
        repository = buildRepository(
          root: data,
          backend: stuck,
          settings: settings,
          libraryVersion: 40,
        );
        addTearDown(() {
          if (!stuck.release.isCompleted) stuck.release.complete();
        });
        final bloc = await startBloc(semanticVectors: vectors());

        await startMirror(bloc);
        await stuck.installing.future;
        final cancelled = until(bloc, LibraryUpdateStatus.idle);
        final stopwatch = Stopwatch()..start();
        bloc.add(const CancelLibraryUpdate());
        await cancelled;
        expect(stopwatch.elapsed, lessThan(const Duration(seconds: 2)));
        var done = until(bloc, LibraryUpdateStatus.completed);
        await startMirror(bloc);
        final busy = await done;

        expect(
          busy.message,
          LibraryMessages.withCompanionFailure(
            'הספרייה מעודכנת',
            LibraryMessages.mirrorSemanticBusy,
          ),
          reason: 'ההתקנה שנזנחה עוד רצה: לא עבודה מקבילה ולא "רשת עסוקה"',
        );
        expect(stuck.installRequests, hasLength(1));

        stuck.release.complete();
        await repository.pendingJob;
        done = until(bloc, LibraryUpdateStatus.completed);
        await startMirror(bloc);
        final completed = await done;

        expect(
          completed.message,
          LibraryMessages.withCompanionFailure(
            'הספרייה מעודכנת',
            LibraryMessages.mirrorSemanticUpdated,
          ),
        );
      },
    );

    test('סט חדש שהותקן בינתיים: אין הודעת עדכון מטעה בסיכום', () async {
      final newer = _NewerAfterPrepBackend()..vectors = vectorsOf(39);
      backend = newer;
      repository = buildRepository(
        root: data,
        backend: newer,
        settings: settings,
        libraryVersion: 40,
      );

      final completed = await runMirror();

      expect(completed.message, 'הספרייה מעודכנת');
      expect(newer.installRequests, isEmpty);
    });

    for (final (name, marker) in <(String, CompanionMarker?)>[
      ('אין סט חדש: הגוף אינו רץ', null),
      ('יש סט חדש: הגוף רץ פעם אחת', const CompanionMarker(tag: 'v40-x')),
    ]) {
      test('הרכבה אמיתית: $name', () async {
        final vectors = _RecordingVectors(marker);
        final bloc = await startBloc(semanticVectors: (_, _) => vectors);

        final done = until(bloc, LibraryUpdateStatus.completed);
        await startMirror(bloc);
        await done;

        expect(vectors.offers, 1);
        expect(vectors.updates, marker == null ? 0 : 1);
      });
    }

    test('המנוע דוחה את הסט: ההודעה מצורפת לסיכום העדכון', () async {
      backend.installFailures.add(
        const SemanticFailure(SemanticFailureKind.internal),
      );

      final completed = await runMirror();

      expect(
        completed.message,
        LibraryMessages.withCompanionFailure(
          'הספרייה מעודכנת',
          LibraryMessages.mirrorSemanticFailed,
        ),
      );
      expect(backend.vectors.libraryVersion, 39);
    });
  });
}
