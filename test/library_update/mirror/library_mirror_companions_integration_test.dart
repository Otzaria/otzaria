import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/core/local_source_client.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/external_catalog/repository/external_catalog_repository.dart';
import 'package:otzaria/library_update/bloc/library_update_bloc.dart';
import 'package:otzaria/library_update/mirror/library_mirror.dart';
import 'package:otzaria/library_update/mirror/library_mirror_companions.dart';
import 'package:otzaria/library_update/mirror/library_mirror_http_client.dart';
import 'package:otzaria/library_update/repository/library_update_source.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:otzaria/search/magic_dictionary_downloader.dart';
import 'package:otzaria/tools/biographies/data/biographies_downloader.dart';
import 'package:otzaria/tools/biographies/repository/biographies_repository.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart';

import '../../support/fake_library_update_service.dart';
import '../../support/hanging_abortable_client.dart';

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
  HttpClient createHttpClient(SecurityContext? context) =>
      throw StateError('בקשת רשת בריצת מראה');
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

/// רושם כל בקשה לכונן, ומאפשר להחדיר תקלה לפני שהיא מגיעה אליו.
class _Drive extends http.BaseClient implements LocalSourceClient {
  _Drive(this._inner, {this.before});

  final http.Client _inner;
  final Future<http.StreamedResponse>? Function(http.BaseRequest request)?
  before;
  final urls = <Uri>[];

  @override
  bool get isLocalSource => true;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    urls.add(request.url);
    return before?.call(request) ?? _inner.send(request);
  }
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

void main() {
  late Directory work;
  late String mirrorDir;
  late String dictionaryPath;
  late String biographiesPath;
  late _Drive drive;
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
  }) async {
    mirror = await LibraryMirror.open(mirrorDir);
    drive = _Drive(LibraryMirrorHttpClient(mirror), before: before);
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
}
