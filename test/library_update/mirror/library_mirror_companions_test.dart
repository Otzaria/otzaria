import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/core/local_source_client.dart';
import 'package:otzaria/core/download_network_policy.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/external_catalog/repository/external_catalog_repository.dart';
import 'package:otzaria/library_update/mirror/library_mirror.dart';
import 'package:otzaria/library_update/mirror/library_mirror_companions.dart';
import 'package:otzaria/library_update/mirror/mirror_companion_gate.dart';
import 'package:otzaria/library_update/mirror/mirror_read_monitor.dart';
import 'package:otzaria/library_update/mirror/library_mirror_http_client.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:otzaria/search/magic_dictionary_downloader.dart';
import 'package:otzaria/tools/biographies/data/author_biography_links.dart';
import 'package:otzaria/tools/biographies/data/biographies_downloader.dart';
import 'package:otzaria/tools/biographies/repository/biographies_repository.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart'
    show PatchDownloadCancelled;
import 'package:sqlite3/sqlite3.dart' as sqlite3;

final _dictionaryName = DatabaseConstants.lexicalReleaseAssetFileNames.first;
final _dictionaryUrl =
    'https://github.com/Otzaria/SeforimMagicIndexer/releases/download/v1/'
    '$_dictionaryName';
const _biographiesUrl =
    'https://github.com/Otzaria/toldot-gedolei-yisrael/releases/download/v1/'
    'biographies-app.json.gz';

/// כל פנייה לרשת האמיתית נכשלת: ריצת מראה נשארת על הכונן.
class _NoNetwork extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      throw StateError('בקשת רשת בריצת מראה');
}

class _RecordingClient extends http.BaseClient implements LocalSourceClient {
  _RecordingClient(this._inner);

  final http.Client _inner;
  final urls = <Uri>[];

  @override
  bool get isLocalSource => isLocalSourceClient(_inner);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    urls.add(request.url);
    return _inner.send(request);
  }
}

/// לקוח רגיל, בלי סימון מקור מקומי.
class _PlainClient extends http.BaseClient {
  _PlainClient(this._inner);

  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _inner.send(request);
}

/// מחדיר תקלות בכונן: [hook] מחזיר תשובה במקום הכונן, או `null` להמשיך אליו.
class _FaultyClient extends http.BaseClient implements LocalSourceClient {
  _FaultyClient(this._inner, this.hook);

  final http.Client _inner;
  final Future<http.StreamedResponse>? Function(http.BaseRequest request) hook;

  @override
  bool get isLocalSource => true;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      hook(request) ?? _inner.send(request);
}

/// ביוגרפיות שההתקנה שלהן נכשלת אחרי שהשער הציע אותן.
class _FailingBiographies extends BiographiesDownloader {
  _FailingBiographies({
    required super.client,
    required super.destinationProvider,
    required super.loadAsset,
  });

  @override
  Future<bool> ensureLatest({
    bool force = false,
    void Function()? checkCancelled,
    void Function()? onWaitingForWifi,
  }) async => throw StateError('install failed');
}

/// הקטלוג נבדק דרך הלקוח שהוזרק אליו, בלי להוריד מסד אמיתי.
class _CatalogProbe extends ExternalCatalogRepository {
  _CatalogProbe(this.client, this.path, {this.version = 7})
    : super(httpClient: client);

  final http.Client client;
  final String path;
  final int? version;
  final statuses = <int>[];

  @override
  String get databasePath => path;

  @override
  Future<int?> getCurrentDatabaseVersion() async => version;

  @override
  Future<bool> databaseExists() async => true;

  @override
  Future<bool> updateDatabaseIfNeeded({
    void Function()? onUpdateAvailable,
    bool Function()? isCancelled,
    void Function(int received, int? total)? onDownloadProgress,
    void Function(double)? onExtractionProgress,
    void Function()? onWaitingForWifi,
  }) async {
    final response = await client.get(
      Uri.parse(ExternalCatalogRepository.releaseApiUrl),
    );
    statuses.add(response.statusCode);
    return false;
  }
}

/// הקטלוג האמיתי עם ה-timeouts שלו, רק בנתיב של הבדיקה.
class _RealCatalog extends ExternalCatalogRepository {
  _RealCatalog(http.Client client, this.path, {super.apiTimeout})
    : super(httpClient: client);

  final String path;

  @override
  String get databasePath => path;
}

/// גוף שמגיע מהכונן לפי הקצב של הבדיקה, ורושם אם הקורא עזב אותו.
class _DriveBody {
  _DriveBody({List<int>? first}) {
    controller = StreamController<List<int>>(
      onListen: () {
        if (first != null) controller.add(first);
        listened.complete();
      },
      onCancel: () => cancelled = true,
    );
  }

  late final StreamController<List<int>> controller;
  final listened = Completer<void>();
  var cancelled = false;

  http.StreamedResponse response(http.BaseRequest request, int length) =>
      http.StreamedResponse(
        controller.stream,
        200,
        contentLength: length,
        request: request,
      );
}

/// ההורדה עצמה נכשלת או מבוטלת, אחרי שהשער כבר הציע את הפריט.
class _FailingDictionary extends MagicDictionaryDownloader {
  _FailingDictionary({
    required super.client,
    required super.destinationProvider,
    required this.error,
  });

  final Object error;

  @override
  Future<bool> ensureLatest({
    void Function(double progress)? onProgress,
    bool force = false,
    void Function()? checkCancelled,
    void Function()? onWaitingForWifi,
  }) async => throw error;
}

/// מראה בתיקיית temp, כפי שהמעדכן הלא-מקוון כותב אותו.
class _Drive {
  _Drive() : root = Directory.systemTemp.createTempSync('mirror_companions');

  final Directory root;
  final _repositories = <String, String>{};
  final _files = <String, Map<String, Object?>>{};
  var _count = 0;

  /// מחזיר את ה-digest בצורת GitHub; [indexed] — גם באינדקס הכונן.
  String addFile(String url, List<int> bytes, {bool indexed = true}) {
    final relative = 'files/${_count++}';
    File(p.join(root.path, relative))
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes);
    final hex = sha256.convert(bytes).toString();
    _files[url] = {
      'path': relative,
      'size': bytes.length,
      if (indexed) 'sha256': hex,
    };
    return 'sha256:$hex';
  }

  void addReleases(String repository, List<Map<String, Object?>> releases) {
    final relative = 'api/${repository.replaceAll('/', '_')}.json';
    File(p.join(root.path, relative))
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode(releases));
    _repositories[repository] = relative;
  }

  /// מוחק את קובץ הנכס שמאחורי [url], כמו כונן שנשלף אחרי בדיקת ה-releases.
  void removeBacking(String url) =>
      File(p.join(root.path, _files[url]!['path']! as String)).deleteSync();

  File releasesFile(String repository) => File(
    p.join(root.path, 'api', '${repository.replaceAll('/', '_')}.json'),
  );

  LibraryMirror build() => LibraryMirror.parse(root.path, {
    'formatVersion': 1,
    'repositories': {
      for (final MapEntry(:key, :value) in _repositories.entries)
        key: {'releases': value},
    },
    'files': _files,
  });
}

Map<String, Object?> _release(
  String tag,
  List<Map<String, Object?>> assets, {
  String? publishedAt,
}) => {
  'tag_name': tag,
  'draft': false,
  'prerelease': false,
  'published_at': ?publishedAt,
  'assets': assets,
};

/// תאריכים כמו ב-GitHub: הראשון ברשימה חדש מכולם, אלא אם [dates] קובע אחרת.
String? _publishedAt(
  List<String> tags,
  String tag,
  Map<String, String?>? dates,
) {
  if (dates != null) return dates[tag];
  final day = tags.length - tags.indexOf(tag);
  return DateTime.utc(2026, 1, day).toIso8601String();
}

Map<String, Object?> _asset(
  String name,
  String url,
  List<int> bytes,
  String digest,
) => {
  'name': name,
  'browser_download_url': url,
  'size': bytes.length,
  'id': 1,
  'updated_at': '2026-01-01T00:00:00Z',
  'digest': digest,
};

String _hex(String digest) => digest.substring('sha256:'.length);

List<int> _linksBytes(String id) => utf8.encode(
  jsonEncode({
    'version': 1,
    'authors': {'אבן עזרא': id},
  }),
);

void main() {
  late Directory work;
  late _Drive drive;
  late HttpOverrides? previousOverrides;
  List<int>? bundleBiographies;
  List<int>? bundleLinks;
  int? catalogVersion;

  setUp(() {
    bundleBiographies = null;
    bundleLinks = null;
    catalogVersion = 7;
    work = Directory.systemTemp.createTempSync('mirror_companions_work');
    drive = _Drive();
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = _NoNetwork();
  });

  tearDown(() {
    HttpOverrides.global = previousOverrides;
    work.deleteSync(recursive: true);
    drive.root.deleteSync(recursive: true);
  });

  final dictionaryBytes = utf8.encode('lexical database');
  final biographiesBytes = utf8.encode('biographies bundle');

  String dictionaryPath() => p.join(work.path, 'lexical.db');
  String biographiesPath() => p.join(work.path, 'biographies-app.json.gz');
  File linksFile() => File(p.join(work.path, AuthorBiographyLinks.fileName));

  String? readFile(String path) {
    final file = File(path);
    return file.existsSync() ? file.readAsStringSync().trim() : null;
  }

  void installDictionary(String? marker, {String content = 'old'}) {
    File(dictionaryPath()).writeAsStringSync(content);
    if (marker != null) {
      File('${dictionaryPath()}.version').writeAsStringSync(marker);
    }
  }

  void installBiographies(String? marker, {String content = 'old'}) {
    File(biographiesPath()).writeAsStringSync(content);
    if (marker != null) {
      File('${biographiesPath()}.version').writeAsStringSync(marker);
    }
  }

  String addDictionary() {
    final digest = drive.addFile(_dictionaryUrl, dictionaryBytes);
    drive.addReleases('Otzaria/SeforimMagicIndexer', [
      _release('v1', [
        _asset(_dictionaryName, _dictionaryUrl, dictionaryBytes, digest),
      ]),
    ]);
    return _hex(digest);
  }

  /// הכונן מחזיק כמה releases בסדר [tags]; התוכן של כל אחד `lexical <tag>`.
  /// [dates] — published_at לכל תג (חסר = בלי תאריך); בלעדיו החדש ראשון.
  /// [apiDigests]/[indexDigests] — האם ה-digest ב-API ובאינדקס הכונן.
  Map<String, String> addDictionaryReleases(
    List<String> tags, {
    Map<String, String?>? dates,
    bool apiDigests = true,
    bool indexDigests = true,
  }) {
    final digests = <String, String>{};
    final releases = <Map<String, Object?>>[];
    for (final tag in tags) {
      final bytes = utf8.encode('lexical $tag');
      final url =
          'https://github.com/Otzaria/SeforimMagicIndexer/releases/download/'
          '$tag/$_dictionaryName';
      final digest = drive.addFile(url, bytes, indexed: indexDigests);
      digests[tag] = _hex(digest);
      releases.add(
        _release(tag, [
          {
            ..._asset(_dictionaryName, url, bytes, digest),
            if (!apiDigests) 'digest': null,
          },
        ], publishedAt: _publishedAt(tags, tag, dates)),
      );
    }
    drive.addReleases('Otzaria/SeforimMagicIndexer', releases);
    return digests;
  }

  void addLinks({String id = 'b1'}) =>
      drive.addFile(AuthorBiographyLinks.downloadUrl, _linksBytes(id));

  void addBiographies({bool links = true}) {
    final digest = drive.addFile(_biographiesUrl, biographiesBytes);
    drive.addReleases('Otzaria/toldot-gedolei-yisrael', [
      _release('v1', [
        _asset(
          'biographies-app.json.gz',
          _biographiesUrl,
          biographiesBytes,
          digest,
        ),
      ]),
    ]);
    if (links) addLinks();
  }

  /// כמו [addDictionaryReleases]: התוכן של כל release הוא `bio <tag>`.
  Map<String, String> addBiographiesReleases(List<String> tags) {
    final digests = <String, String>{};
    final releases = <Map<String, Object?>>[];
    for (final tag in tags) {
      final bytes = utf8.encode('bio $tag');
      final url =
          'https://github.com/Otzaria/toldot-gedolei-yisrael/releases/'
          'download/$tag/biographies-app.json.gz';
      final digest = drive.addFile(url, bytes);
      digests[tag] = _hex(digest);
      releases.add(
        _release(tag, [
          _asset('biographies-app.json.gz', url, bytes, digest),
        ], publishedAt: _publishedAt(tags, tag, null)),
      );
    }
    drive.addReleases('Otzaria/toldot-gedolei-yisrael', releases);
    addLinks();
    return digests;
  }

  void addCatalog() =>
      drive.addReleases('Otzaria/otzar-HB_catalog', [_release('v7', const [])]);

  late _RecordingClient client;
  late _CatalogProbe catalog;

  /// הנכסים שארוזים באפליקציה, לפי [bundleBiographies] ו-[bundleLinks].
  Future<ByteData> loadAsset(String key) async {
    final bytes = switch (key) {
      BiographiesRepository.bundledAssetKey => bundleBiographies,
      AuthorBiographyLinks.assetKey => bundleLinks,
      _ => null,
    };
    if (bytes == null) throw StateError('no asset $key');
    return ByteData.sublistView(Uint8List.fromList(bytes));
  }

  CompanionAssetsService service({
    MagicDictionaryDownloader Function(http.Client client)? dictionary,
    BiographiesDownloader Function(
      http.Client client,
      Future<String?> Function() authorLinksTag,
    )?
    biographies,
    ExternalCatalogRepository Function(http.Client client)? catalogRepository,
    http.Client Function(http.Client drive)? wrap,
    Duration readTimeout = const Duration(seconds: 60),
  }) {
    final mirror = LibraryMirrorHttpClient(drive.build());
    client = _RecordingClient(wrap?.call(mirror) ?? mirror);
    return libraryMirrorCompanionAssets(
      client,
      readTimeout: readTimeout,
      catalogRepository:
          catalogRepository ??
          (c) => catalog = _CatalogProbe(
            c,
            p.join(work.path, 'catalog.db'),
            version: catalogVersion,
          ),
      dictionaryFactory:
          dictionary ??
          (c) => MagicDictionaryDownloader(
            client: c,
            destinationProvider: () async => dictionaryPath(),
          ),
      biographiesFactory:
          biographies ??
          (c, authorLinksTag) => BiographiesDownloader(
            client: c,
            destinationProvider: () async => biographiesPath(),
            loadAsset: loadAsset,
            authorLinksTag: authorLinksTag,
          ),
      invalidateExternalBooksCache: () {},
    );
  }

  bool downloadedDictionary() =>
      client.urls.any((u) => u.path.endsWith('/$_dictionaryName'));
  bool downloadedBiographies() =>
      client.urls.any((u) => u.path.endsWith('/biographies-app.json.gz'));

  group('כל הנלווים דרך המראה', () {
    test('מותקנים מהכונן, ושום בקשה אינה מגיעה לרשת', () async {
      final dictionary = addDictionary();
      addBiographies();
      addCatalog();
      final mirror = drive.build();

      final changed = await service().verifyAndUpdate();

      expect(changed, isFalse);
      expect(readFile(dictionaryPath()), 'lexical database');
      expect(readFile('${dictionaryPath()}.version'), dictionary);
      expect(readFile(biographiesPath()), 'biographies bundle');
      expect(readFile('${biographiesPath()}.version'), 'v1');
      expect(linksFile().existsSync(), isTrue);
      expect(catalog.statuses, [200]);
      expect(
        client.urls.every(
          (u) => u.host == 'api.github.com' || mirror.file(u) != null,
        ),
        isTrue,
        reason: client.urls.join('\n'),
      );
    });

    test('כונן בלי הפריטים: מדלגים בשקט ולא נוגעים בהתקנה', () async {
      addCatalog();

      final changed = await service().verifyAndUpdate();

      expect(changed, isFalse);
      expect(File(dictionaryPath()).existsSync(), isFalse);
      expect(File(biographiesPath()).existsSync(), isFalse);
    });
  });

  group('המילון: מוצע רק כשחסר או כשהכונן חדש יותר באופן מוכח', () {
    test('סימון שווה ל-digest של המראה: בלי הורדה', () async {
      final dictionary = addDictionary();
      installDictionary(dictionary);

      await service().verifyAndUpdate();

      expect(downloadedDictionary(), isFalse);
      expect(readFile(dictionaryPath()), 'old');
    });

    test('הרצה שנייה אחרי התקנה מהכונן אינה מורידה שוב', () async {
      addDictionary();
      await service().verifyAndUpdate();
      expect(downloadedDictionary(), isTrue);

      await service().verifyAndUpdate();
      expect(downloadedDictionary(), isFalse);
    });

    test('תג מותקן ישן מהכונן: מוחלף', () async {
      final digests = addDictionaryReleases(['v1', 'v0.9']);
      installDictionary('v0.9', content: 'lexical v0.9');

      await service().verifyAndUpdate();

      expect(readFile(dictionaryPath()), 'lexical v1');
      expect(readFile('${dictionaryPath()}.version'), digests['v1']);
    });

    // החלפת קובץ שהסימון אחריה נכשל (התקנה מהרשת): התוכן קובע, לא הסימון.
    test('סימון של release ישן ותוכן חדש מהכונן: אינו נדרס', () async {
      final digests = addDictionaryReleases(['v1', 'v0.9']);
      installDictionary(digests['v0.9'], content: 'newer from network');

      await service().verifyAndUpdate();

      expect(downloadedDictionary(), isFalse);
      expect(readFile(dictionaryPath()), 'newer from network');
    });

    test('תג ישן ותוכן חדש מהכונן: אינו נדרס', () async {
      addDictionaryReleases(['v1', 'v0.9']);
      installDictionary('v0.9', content: 'newer from network');

      await service().verifyAndUpdate();

      expect(downloadedDictionary(), isFalse);
      expect(readFile(dictionaryPath()), 'newer from network');
    });

    test('תג מותקן שאינו בכונן ותוכן לא מוכר: נשאר', () async {
      addDictionaryReleases(['v1', 'v0.9']);
      installDictionary('v0.8');

      await service().verifyAndUpdate();

      expect(downloadedDictionary(), isFalse);
      expect(readFile(dictionaryPath()), 'old');
    });

    test('תג מותקן חדש מהכונן: לא יורד אחורה', () async {
      addDictionary();
      installDictionary('v2', content: 'newer');

      await service().verifyAndUpdate();

      expect(downloadedDictionary(), isFalse);
      expect(readFile(dictionaryPath()), 'newer');
      expect(readFile('${dictionaryPath()}.version'), 'v2');
    });

    test('מכשיר חדש וכונן ישן: digest לא מוכר אינו נדרס', () async {
      addDictionary();
      installDictionary('newer-network-digest', content: 'newer');

      await service().verifyAndUpdate();

      expect(downloadedDictionary(), isFalse);
      expect(readFile(dictionaryPath()), 'newer');
      expect(readFile('${dictionaryPath()}.version'), 'newer-network-digest');
    });

    test('תג שאינו נקודתי-מספרי: הסדר אינו מוכח ולא נוגעים', () async {
      addDictionary();
      installDictionary('nightly', content: 'mine');

      await service().verifyAndUpdate();

      expect(downloadedDictionary(), isFalse);
      expect(readFile(dictionaryPath()), 'mine');
    });

    test('digest של release ישן בכונן: מתעדכן ל-release האחרון', () async {
      final digests = addDictionaryReleases(['v0.4.1', 'v0.3.1']);
      installDictionary(digests['v0.3.1'], content: 'lexical v0.3.1');

      await service().verifyAndUpdate();

      expect(readFile(dictionaryPath()), 'lexical v0.4.1');
      expect(readFile('${dictionaryPath()}.version'), digests['v0.4.1']);
    });

    test('digest של ה-release האחרון: בלי הורדה', () async {
      final digests = addDictionaryReleases(['v0.4.1', 'v0.3.1']);
      installDictionary(digests['v0.4.1'], content: 'lexical v0.4.1');

      await service().verifyAndUpdate();

      expect(downloadedDictionary(), isFalse);
    });

    test('קובץ תקין בלי .version ותוכן לא מוכר: אינו נדרס', () async {
      addDictionaryReleases(['v0.4.1', 'v0.3.1']);
      installDictionary(null, content: 'mine');

      await service().verifyAndUpdate();

      expect(downloadedDictionary(), isFalse);
      expect(readFile(dictionaryPath()), 'mine');
      expect(File('${dictionaryPath()}.version').existsSync(), isFalse);
    });

    test('בלי .version ותוכן של release ישן בכונן: מתעדכן', () async {
      final digests = addDictionaryReleases(['v0.4.1', 'v0.3.1']);
      installDictionary(null, content: 'lexical v0.3.1');

      await service().verifyAndUpdate();

      expect(readFile(dictionaryPath()), 'lexical v0.4.1');
      expect(readFile('${dictionaryPath()}.version'), digests['v0.4.1']);
    });

    test('בלי .version ותוכן של ה-release האחרון: בלי הורדה', () async {
      addDictionaryReleases(['v0.4.1', 'v0.3.1']);
      installDictionary(null, content: 'lexical v0.4.1');

      await service().verifyAndUpdate();

      expect(downloadedDictionary(), isFalse);
    });

    test('נמחק לגמרי: חוזר', () async {
      final dictionary = addDictionary();

      await service().verifyAndUpdate();

      expect(readFile(dictionaryPath()), 'lexical database');
      expect(readFile('${dictionaryPath()}.version'), dictionary);
    });

    test('קובץ ריק נחשב חסר גם עם סימון חדש', () async {
      addDictionary();
      installDictionary('v2', content: '');

      await service().verifyAndUpdate();

      expect(readFile(dictionaryPath()), 'lexical database');
    });

    test('התקנה שנקטעה (סימון בלי קובץ) חוזרת להצעה', () async {
      final dictionary = addDictionary();
      File('${dictionaryPath()}.version').writeAsStringSync(dictionary);

      await service().verifyAndUpdate();

      expect(readFile(dictionaryPath()), 'lexical database');
    });

    test('תג זהה עם תוכן שונה: אינו מוצע (מכוון)', () async {
      addDictionary();
      installDictionary('v1', content: 'same');

      await service().verifyAndUpdate();

      expect(readFile(dictionaryPath()), 'same');
    });
  });

  group('הביוגרפיות וקישורי המחברים', () {
    test('קישורי מחברים שאינם בכונן: הביוגרפיות מותקנות בלי שגיאה', () async {
      addBiographies(links: false);

      await service().verifyAndUpdate();

      expect(readFile(biographiesPath()), 'biographies bundle');
      expect(linksFile().existsSync(), isFalse);
    });

    test('ביוגרפיות חדשות מהכונן: הקובץ והקישורים שלו לא נוגעים', () async {
      addBiographies();
      installBiographies('v9', content: 'newer');
      linksFile().writeAsBytesSync(_linksBytes('b2'));

      await service().verifyAndUpdate();

      expect(readFile(biographiesPath()), 'newer');
      expect(linksFile().readAsBytesSync(), _linksBytes('b2'));
    });

    test('ביוגרפיות בלי .version ותוכן לא מוכר (עותק פרופיל)', () async {
      addBiographiesReleases(['v0.6.0', 'v0.3.1']);
      installBiographies(null, content: 'profile copy');
      linksFile().writeAsBytesSync(_linksBytes('b2'));

      await service().verifyAndUpdate();

      expect(downloadedBiographies(), isFalse);
      expect(readFile(biographiesPath()), 'profile copy');
      expect(File('${biographiesPath()}.version').existsSync(), isFalse);
      expect(linksFile().readAsBytesSync(), _linksBytes('b2'));
    });

    test('בלי .version ותוכן של release ישן: מתעדכנות עם הקישורים', () async {
      addBiographiesReleases(['v0.6.0', 'v0.3.1']);
      installBiographies(null, content: 'bio v0.3.1');
      bundleBiographies = utf8.encode('bio v0.3.1');
      bundleLinks = _linksBytes('b2');
      linksFile().writeAsBytesSync(_linksBytes('b2'));

      await service().verifyAndUpdate();

      expect(readFile(biographiesPath()), 'bio v0.6.0');
      expect(readFile('${biographiesPath()}.version'), 'v0.6.0');
      expect(linksFile().readAsBytesSync(), _linksBytes('b1'));
    });

    test('תג מותקן ישן: מתעדכנות עם הקישורים שלא עודכנו בנפרד', () async {
      addBiographiesReleases(['v0.6.0', 'v0.3.1']);
      installBiographies('v0.3.1', content: 'bio v0.3.1');
      bundleBiographies = utf8.encode('bio v0.3.1');
      bundleLinks = _linksBytes('b2');
      linksFile().writeAsBytesSync(_linksBytes('b2'));

      await service().verifyAndUpdate();

      expect(readFile(biographiesPath()), 'bio v0.6.0');
      expect(linksFile().readAsBytesSync(), _linksBytes('b1'));
    });

    test('ביוגרפיות מעודכנות: קישורים שונים שכבר קיימים אינם נדרסים', () async {
      addBiographies();
      installBiographies('v1', content: 'biographies bundle');
      linksFile().writeAsBytesSync(_linksBytes('b2'));

      await service().verifyAndUpdate();

      expect(readFile(biographiesPath()), 'biographies bundle');
      expect(linksFile().readAsBytesSync(), _linksBytes('b2'));
    });

    test(
      'ביוגרפיות מעודכנות וקישורי מחברים חסרים: רק הקישורים מותקנים',
      () async {
        addBiographies();
        installBiographies('v1', content: 'biographies bundle');

        await service().verifyAndUpdate();

        expect(readFile(biographiesPath()), 'biographies bundle');
        expect(linksFile().existsSync(), isTrue);
      },
    );

    group('סדר גרסאות לקישורים לפי הביוגרפיות שאיתן הגיעו', () {
      File marker() => File('${linksFile().path}.version');

      String? markerTag() => marker().existsSync()
          ? AuthorBiographyLinks.decodeMarker(
              marker().readAsStringSync(),
            )?.tag
          : null;

      void writeMarker(String tag) => marker().writeAsStringSync(
        AuthorBiographyLinks.encodeMarker(
          tag,
          null,
          sha256.convert(linksFile().readAsBytesSync()).toString(),
        ),
      );

      setUp(() {
        addBiographiesReleases(['v0.6.0', 'v0.5.0']);
        installBiographies('v0.6.0', content: 'bio v0.6.0');
        linksFile().writeAsBytesSync(_linksBytes('b2'));
      });

      test('סימון של תוכן אחר (קריסה באמצע התקנה): אינו מוכיח גרסה', () async {
        marker().writeAsStringSync(
          AuthorBiographyLinks.encodeMarker('v0.5.0', null, 'a' * 64),
        );

        await service().verifyAndUpdate();

        expect(linksFile().readAsBytesSync(), _linksBytes('b2'));
      });

      test('קריסה בין כתיבת הסימון להחלפה: הכונן מציע שוב', () async {
        writeMarker('v0.5.0');
        // כך נראה הסימון אחרי שנכתב ולפני שהקובץ הוחלף.
        marker().writeAsStringSync(
          AuthorBiographyLinks.encodeMarker(
                'v0.6.0',
                null,
                sha256.convert(_linksBytes('b1')).toString(),
              ) +
              marker().readAsStringSync(),
        );

        await service().verifyAndUpdate();

        expect(linksFile().readAsBytesSync(), _linksBytes('b1'));
        expect(markerTag(), 'v0.6.0');
      });

      test('הותקנו מכונן ישן: מתעדכנים מכונן חדש', () async {
        writeMarker('v0.5.0');

        await service().verifyAndUpdate();

        expect(linksFile().readAsBytesSync(), _linksBytes('b1'));
        expect(markerTag(), 'v0.6.0');
      });

      for (final tag in ['v0.6.0', 'v0.7.0']) {
        test('הותקנו עם $tag: כונן v0.6.0 אינו דורס', () async {
          writeMarker(tag);

          await service().verifyAndUpdate();

          expect(linksFile().readAsBytesSync(), _linksBytes('b2'));
          expect(markerTag(), tag);
        });
      }

      test('בלי סימון (הורדו מהרשת): הסדר אינו ידוע ואינם נדרסים', () async {
        await service().verifyAndUpdate();

        expect(linksFile().readAsBytesSync(), _linksBytes('b2'));
      });

      test(
        'החבילה שבאפליקציה חדשה מהסימון: אינם נדרסים בגרסה ישנה ממנה',
        () async {
          writeMarker('v0.3.0');
          bundleBiographies = utf8.encode('bio v0.6.0');
          bundleLinks = _linksBytes('b3');

          await service().verifyAndUpdate();

          expect(linksFile().readAsBytesSync(), _linksBytes('b2'));
        },
      );

      test('זהים לחבילה שגרסתה לא ידועה: אינם נדרסים', () async {
        bundleBiographies = utf8.encode('bundled and newer');
        bundleLinks = _linksBytes('b2');

        await service().verifyAndUpdate();

        expect(linksFile().readAsBytesSync(), _linksBytes('b2'));
      });

      test('התקנה מהכונן רושמת את התג ואת החבילה שהיא חדשה ממנה', () async {
        linksFile().deleteSync();
        bundleBiographies = utf8.encode('bio v0.5.0');
        bundleLinks = _linksBytes('b3');

        await service().verifyAndUpdate();

        expect(linksFile().readAsBytesSync(), _linksBytes('b1'));
        final written = AuthorBiographyLinks.decodeMarker(
          marker().readAsStringSync(),
        )!;
        expect(written.tag, 'v0.6.0');
        expect(
          written.bundledSha256,
          sha256.convert(_linksBytes('b3')).toString(),
        );
        expect(
          written.contentSha256,
          sha256.convert(_linksBytes('b1')).toString(),
        );
      });
    });

    test('קישורי מחברים זהים למותקנים: אינם נכתבים שוב', () async {
      addBiographies();
      final links = linksFile()..writeAsBytesSync(_linksBytes('b1'));
      links.setLastModifiedSync(DateTime(2001));
      final before = links.statSync().modified;
      installBiographies('v1', content: 'biographies bundle');

      await service().verifyAndUpdate();

      expect(links.statSync().modified, before);
    });
  });

  group('כשלים בקריאת הכונן', () {
    test('כשל בקריאת ה-releases של המילון מדווח ואינו פריט חסר', () async {
      addDictionary();
      installDictionary('current');
      drive.releasesFile('Otzaria/SeforimMagicIndexer').deleteSync();
      var unreadable = 0;

      await service().verifyAndUpdate(onSourceUnreadable: () => unreadable++);

      expect(unreadable, 1);
      expect(downloadedDictionary(), isFalse);
      expect(readFile(dictionaryPath()), 'old');
      expect(readFile('${dictionaryPath()}.version'), 'current');
    });

    test('פריט שחסר בכונן אינו מדווח ככשל קריאה', () async {
      installDictionary('current');
      addCatalog();
      var unreadable = 0;

      await service().verifyAndUpdate(onSourceUnreadable: () => unreadable++);

      expect(unreadable, 0);
      expect(readFile(dictionaryPath()), 'old');
    });

    test('כשל בקריאת הכונן לביוגרפיות מדווח ואינו פריט חסר', () async {
      addBiographies();
      installBiographies('older', content: 'current');
      drive.releasesFile('Otzaria/toldot-gedolei-yisrael').deleteSync();
      var unreadable = 0;

      await service().verifyAndUpdate(onSourceUnreadable: () => unreadable++);

      expect(unreadable, 1);
      expect(readFile(biographiesPath()), 'current');
      expect(readFile('${biographiesPath()}.version'), 'older');
    });

    test('כשל בקריאת הכונן לקישורי מחברים מדווח ואינו פריט חסר', () async {
      addBiographies();
      installBiographies('v1', content: 'biographies bundle');
      drive.removeBacking(AuthorBiographyLinks.downloadUrl);
      var unreadable = 0;

      await service().verifyAndUpdate(onSourceUnreadable: () => unreadable++);

      expect(unreadable, 1);
      expect(linksFile().existsSync(), isFalse);
    });

    test('קישורי מחברים שאינם בכונן כלל: אינם מדווחים ככשל קריאה', () async {
      addBiographies(links: false);
      var unreadable = 0;

      await service().verifyAndUpdate(onSourceUnreadable: () => unreadable++);

      expect(unreadable, 0);
    });

    test('כונן שנשלף באמצע קריאת גוף המילון: מדווח פעם אחת ועוצר', () async {
      addDictionary();
      addBiographies();
      drive.removeBacking(_dictionaryUrl);
      var unreadable = 0;

      await service().verifyAndUpdate(onSourceUnreadable: () => unreadable++);

      expect(unreadable, 1);
      expect(File(dictionaryPath()).existsSync(), isFalse);
      expect(File(biographiesPath()).existsSync(), isFalse);
      expect(downloadedBiographies(), isFalse);
    });

    test('כונן שנשלף באמצע קריאת גוף הביוגרפיות: מדווח פעם אחת', () async {
      addBiographies();
      drive.removeBacking(_biographiesUrl);
      var unreadable = 0;

      await service().verifyAndUpdate(onSourceUnreadable: () => unreadable++);

      expect(unreadable, 1);
      expect(File(biographiesPath()).existsSync(), isFalse);
      expect(linksFile().existsSync(), isFalse);
      final linksUrl = AuthorBiographyLinks.downloadUrl;
      expect(client.urls.any((u) => u.toString() == linksUrl), isFalse);
    });

    test('כשל בקריאת ה-releases של הקטלוג מדווח ועוצר את השאר', () async {
      addCatalog();
      addDictionary();
      drive.releasesFile('Otzaria/otzar-HB_catalog').deleteSync();
      var unreadable = 0;

      await service().verifyAndUpdate(onSourceUnreadable: () => unreadable++);

      expect(unreadable, 1);
      expect(File(dictionaryPath()).existsSync(), isFalse);
    });

    for (final (name, error) in [
      ('נכשלה', StateError('download failed')),
      ('בוטלה', const PatchDownloadCancelled()),
    ]) {
      test('הורדה שהמילון $name: ההתקנה לא משתנה ואין דיווח', () async {
        final digests = addDictionaryReleases(['v0.4.1', 'v0.3.1']);
        installDictionary(digests['v0.3.1'], content: 'old');
        var unreadable = 0;

        await service(
          dictionary: (c) => _FailingDictionary(
            client: c,
            destinationProvider: () async => dictionaryPath(),
            error: error,
          ),
        ).verifyAndUpdate(onSourceUnreadable: () => unreadable++);

        expect(unreadable, 0);
        expect(readFile(dictionaryPath()), 'old');
        expect(readFile('${dictionaryPath()}.version'), digests['v0.3.1']);
      });
    }
  });

  group('מקור מקומי: בלי מדיניות הורדה של רשת', () {
    late DownloadNetworkPolicy savedPolicy;
    late DownloadNetworkPolicy wifiOnly;

    setUp(() {
      savedPolicy = DownloadNetworkPolicy.instance;
      wifiOnly = DownloadNetworkPolicy(
        isAndroid: true,
        wifiOnlyReader: () => true,
        wifiChanges: () => const Stream<bool>.empty(),
      );
      DownloadNetworkPolicy.instance = wifiOnly;
    });

    tearDown(() async {
      DownloadNetworkPolicy.instance = savedPolicy;
      await wifiOnly.dispose();
    });

    test('הנלווים מותקנים מהכונן גם כש-Wi-Fi בלבד ואין Wi-Fi', () async {
      addDictionary();
      addBiographies();
      addCatalog();
      final statuses = <String>[];

      await service()
          .verifyAndUpdate(onStatus: (message, _) => statuses.add(message))
          .timeout(const Duration(seconds: 20));

      expect(statuses, isNot(contains(CommonMessages.waitingForWifi)));
      expect(readFile(dictionaryPath()), 'lexical database');
      expect(readFile(biographiesPath()), 'biographies bundle');
      expect(linksFile().existsSync(), isTrue);
    });

    test('הורדת קובץ מאומת מהכונן אינה ממתינה ל-Wi-Fi', () async {
      addBiographies();
      var waited = false;
      final destination = p.join(work.path, 'verified.bin');

      await service()
          .downloadVerifiedFile(
            url: _biographiesUrl,
            destPath: destination,
            resumeIdentity: 'test',
            expectedSize: biographiesBytes.length,
            expectedSha256: sha256.convert(biographiesBytes).toString(),
            onWaitingForWifi: () => waited = true,
          )
          .timeout(const Duration(seconds: 20));

      expect(waited, isFalse);
      expect(File(destination).readAsBytesSync(), biographiesBytes);
    });

    test('runDownload: מקור מקומי רץ ישר, ורשת ממתינה', () async {
      var waited = false;
      final local = MirrorReadClient(
        LibraryMirrorHttpClient(drive.build()),
        MirrorReadMonitor(),
      );

      expect(
        await runDownload(local, () async => 1, onWaiting: () => waited = true),
        1,
      );
      expect(waited, isFalse);

      await expectLater(
        runDownload(
          _PlainClient(LibraryMirrorHttpClient(drive.build())),
          () async => 1,
          onWaiting: () => waited = true,
          checkCancelled: () {
            if (waited) throw const PatchDownloadCancelled();
          },
        ),
        throwsA(isA<PatchDownloadCancelled>()),
      );
      expect(waited, isTrue);
      expect(isLocalSourceClient(null), isFalse);
    });

    test('בקרה: אותו מוריד בלי סימון מקור מקומי ממתין ל-Wi-Fi', () async {
      addDictionary();
      var waited = false;
      final plain = _PlainClient(LibraryMirrorHttpClient(drive.build()));
      final downloader = MagicDictionaryDownloader(
        client: plain,
        destinationProvider: () async => dictionaryPath(),
      );

      await downloader.ensureLatest(
        onWaitingForWifi: () => waited = true,
        checkCancelled: () {
          if (waited) throw const PatchDownloadCancelled();
        },
      );

      expect(waited, isTrue);
      expect(File(dictionaryPath()).existsSync(), isFalse);
    });
  });

  group('עותק שארוז באפליקציה וקישורי מחברים', () {
    test('חבילה חדשה מהכונן או לא מוכרת: לא נדרסת', () async {
      addBiographiesReleases(['v0.6.0', 'v0.3.1']);
      bundleBiographies = utf8.encode('bundled and newer');
      bundleLinks = _linksBytes('b2');

      await service().verifyAndUpdate();

      expect(downloadedBiographies(), isFalse);
      expect(File(biographiesPath()).existsSync(), isFalse);
      expect(linksFile().existsSync(), isFalse);
    });

    test('חבילה של release ישן: מתעדכנת עם קישורים שלא עודכנו', () async {
      addBiographiesReleases(['v0.6.0', 'v0.3.1']);
      bundleBiographies = utf8.encode('bio v0.3.1');
      bundleLinks = _linksBytes('b2');

      await service().verifyAndUpdate();

      expect(readFile(biographiesPath()), 'bio v0.6.0');
      expect(linksFile().readAsBytesSync(), _linksBytes('b1'));
    });

    test('חבילה חדשה מהכונן: הקישורים שלה אינם יורדים עם הביוגרפיות', () async {
      addBiographiesReleases(['v0.5.0', 'v0.3.1']);
      installBiographies('v0.3.1', content: 'bio v0.3.1');
      bundleBiographies = utf8.encode('bundled and newer');
      bundleLinks = _linksBytes('b2');

      await service().verifyAndUpdate();

      expect(readFile(biographiesPath()), 'bio v0.5.0');
      expect(linksFile().existsSync(), isFalse);
    });

    test('קישורים שונים מהחבילה: נשארים גם כשהביוגרפיות מתעדכנות', () async {
      addBiographiesReleases(['v0.6.0', 'v0.3.1']);
      installBiographies('v0.3.1', content: 'bio v0.3.1');
      bundleLinks = _linksBytes('b2');
      linksFile().writeAsBytesSync(_linksBytes('b3'));

      await service().verifyAndUpdate();

      expect(readFile(biographiesPath()), 'bio v0.6.0');
      expect(linksFile().readAsBytesSync(), _linksBytes('b3'));
    });

    test('ביוגרפיות שהוצעו וההתקנה נכשלה: הקישורים אינם מותקנים', () async {
      addBiographiesReleases(['v0.6.0', 'v0.3.1']);
      bundleBiographies = utf8.encode('bio v0.3.1');
      bundleLinks = _linksBytes('b2');

      await service(
        biographies: (c, _) => _FailingBiographies(
          client: c,
          destinationProvider: () async => biographiesPath(),
          loadAsset: loadAsset,
        ),
      ).verifyAndUpdate();

      expect(File(biographiesPath()).existsSync(), isFalse);
      expect(linksFile().existsSync(), isFalse);
    });

    test(
      'mirror repairs stale biography tag before installing links',
      () async {
        addBiographiesReleases(['v0.6.0', 'v0.3.1']);
        installBiographies('v0.6.0', content: 'bio v0.3.1');

        await service().verifyAndUpdate();

        expect(readFile(biographiesPath()), 'bio v0.6.0');
        expect(linksFile().existsSync(), isTrue);
      },
    );

    test('stale biography tag cannot authorize newer author links', () async {
      addBiographiesReleases(['v0.6.0', 'v0.3.1']);
      installBiographies('v0.6.0', content: 'bio v0.3.1');

      await service(
        biographies: (c, _) => _FailingBiographies(
          client: c,
          destinationProvider: () async => biographiesPath(),
          loadAsset: loadAsset,
        ),
      ).verifyAndUpdate();

      expect(readFile(biographiesPath()), 'bio v0.3.1');
      expect(linksFile().existsSync(), isFalse);
    });

    test('קישורים חסרים לגמרי: מותקנים גם כשהביוגרפיות מעודכנות', () async {
      addBiographies();
      installBiographies('v1', content: 'biographies bundle');

      await service().verifyAndUpdate();

      expect(linksFile().existsSync(), isTrue);
    });
  });

  group('עותק ממתין, סימונים ופגינציה', () {
    test('עותק ממתין חדש מהכונן: לא נדרס', () async {
      final digests = addDictionaryReleases(['v0.4.1', 'v0.3.1']);
      installDictionary(digests['v0.3.1'], content: 'lexical v0.3.1');
      File('${dictionaryPath()}.next').writeAsStringSync('staged');
      File('${dictionaryPath()}.next.version').writeAsStringSync('v0.9.0');

      await service().verifyAndUpdate();

      expect(downloadedDictionary(), isFalse);
      expect(readFile('${dictionaryPath()}.next'), 'staged');
    });

    test('retry installs the verified dictionary already staged', () async {
      final digests = addDictionaryReleases(['v0.4.1', 'v0.3.1']);
      installDictionary(digests['v0.3.1'], content: 'lexical v0.3.1');
      File('${dictionaryPath()}.next').writeAsStringSync('lexical v0.4.1');
      File('${dictionaryPath()}.next.version')
          .writeAsStringSync(digests['v0.4.1']!);

      await service().verifyAndUpdate();

      expect(readFile(dictionaryPath()), 'lexical v0.4.1');
      expect(downloadedDictionary(), isFalse);
    });

    test('עותק ממתין ישן מהכונן: הכונן מוצע', () async {
      final digests = addDictionaryReleases(['v0.4.1', 'v0.3.5', 'v0.3.1']);
      installDictionary(digests['v0.3.1'], content: 'lexical v0.3.1');
      File('${dictionaryPath()}.next').writeAsStringSync('staged');
      File('${dictionaryPath()}.next.version').writeAsStringSync('v0.3.5');

      await service().verifyAndUpdate();

      expect(readFile(dictionaryPath()), 'lexical v0.4.1');
    });

    test('סימון בכתיב V גדול או digest באותיות גדולות: מזוהה', () async {
      final digests = addDictionaryReleases(['v0.4.1', 'v0.3.1']);
      installDictionary('V0.3.1', content: 'lexical v0.3.1');

      await service().verifyAndUpdate();
      expect(readFile(dictionaryPath()), 'lexical v0.4.1');

      installDictionary(
        '  ${digests['v0.3.1']!.toUpperCase()}\n',
        content: 'lexical v0.3.1',
      );
      await service().verifyAndUpdate();
      expect(readFile(dictionaryPath()), 'lexical v0.4.1');
    });

    test('סימון פגום: התוכן נבדק, וסימון פגום על תוכן ישן מתרפא', () async {
      addDictionaryReleases(['v0.4.1', 'v0.3.1']);
      installDictionary('garbage', content: 'lexical v0.3.1');

      await service().verifyAndUpdate();

      expect(readFile(dictionaryPath()), 'lexical v0.4.1');
    });

    test('סימון פגום על תוכן לא מוכר: נשאר', () async {
      addDictionaryReleases(['v0.4.1', 'v0.3.1']);
      installDictionary('garbage', content: 'mine');

      await service().verifyAndUpdate();

      expect(readFile(dictionaryPath()), 'mine');
    });

    test('digest של release שמעבר לעמוד הראשון נמצא', () async {
      final tags = [for (var i = 104; i >= 0; i--) 'v1.$i'];
      final digests = addDictionaryReleases(tags);
      installDictionary(digests['v1.0'], content: 'lexical v1.0');

      await service().verifyAndUpdate();

      expect(readFile(dictionaryPath()), 'lexical v1.104');
    });

    final valid = {
      'tag_name': 'v1',
      'assets': [
        {
          'name': 'x',
          'browser_download_url':
              'https://github.com/Otzaria/toldot-gedolei-yisrael/releases/'
              'download/v1/biographies-app.json.gz',
        },
      ],
    };

    test('ביוגרפיות: release פגום או בלי נכסים מדולג', () async {
      final downloader = BiographiesDownloader(
        client: MockClient(
          (_) async => http.Response(
            jsonEncode([
              5,
              {'tag_name': 'a'},
              {'tag_name': 'b', 'assets': 'oops'},
              valid,
            ]),
            200,
          ),
        ),
        loadAsset: loadAsset,
      );

      final releases = await downloader.fetchReleases();

      expect(releases.map((r) => r.tag), ['v1']);
    });

    test('מילון: release פגום או בלי נכסים מדולג', () async {
      final url =
          'https://github.com/Otzaria/SeforimMagicIndexer/releases/download/'
          'v1/$_dictionaryName';
      final downloader = MagicDictionaryDownloader(
        client: MockClient(
          (_) async => http.Response(
            jsonEncode([
              'x',
              {'tag_name': 'a'},
              {'tag_name': 'b', 'assets': 7},
              {
                'tag_name': 'v1',
                'assets': [
                  {'name': _dictionaryName, 'browser_download_url': url},
                ],
              },
            ]),
            200,
          ),
        ),
      );

      final releases = await downloader.fetchReleases();

      expect(releases.map((r) => r.tag), ['v1']);
    });

    test('קובץ ריק אינו שמיש, וקריאת תוכן שנכשלה מחזירה null', () async {
      File(biographiesPath()).writeAsStringSync('');
      final downloader = BiographiesDownloader(
        client: MockClient((_) async => http.Response('', 404)),
        destinationProvider: () async => biographiesPath(),
        loadAsset: loadAsset,
      );
      expect(await downloader.hasUsableFile(), isFalse);

      File(biographiesPath()).deleteSync();
      expect(await downloader.hasUsableFile(), isFalse);
      expect(await downloader.installedContentSha256(), isNull);

      final dictionary = MagicDictionaryDownloader(
        client: MockClient((_) async => http.Response('', 404)),
        destinationProvider: () async => dictionaryPath(),
      );
      expect(await dictionary.installedContentSha256(), isNull);
    });
  });

  group('קטלוג מהכונן', () {
    test('קובץ קיים שגרסתו אינה נקראת: אין התקנה מהכונן', () async {
      addCatalog();
      catalogVersion = null;
      File(p.join(work.path, 'catalog.db')).writeAsStringSync('locked');

      await service().verifyAndUpdate();

      expect(catalog.statuses, isEmpty);
    });

    test('קובץ קיים עם גרסה קריאה: נבדק כרגיל', () async {
      addCatalog();
      File(p.join(work.path, 'catalog.db')).writeAsStringSync('db');

      await service().verifyAndUpdate();

      expect(catalog.statuses, [200]);
    });

    test('בלי קובץ: נבדק כרגיל גם בלי גרסה', () async {
      addCatalog();
      catalogVersion = null;

      await service().verifyAndUpdate();

      expect(catalog.statuses, [200]);
    });
  });

  group('כונן תקוע וכשל שהתאושש', () {
    const quick = Duration(milliseconds: 100);

    test('בדיקת המראה של המילון נתקעת: מדווח פעם אחת', () async {
      addDictionary();
      installDictionary('v0.1');
      var unreadable = 0;
      var stalled = 0;

      await service(
        readTimeout: quick,
        wrap: (mirror) => _FaultyClient(mirror, (r) {
          if (!r.url.path.contains('SeforimMagicIndexer')) return null;
          stalled++;
          return Completer<http.StreamedResponse>().future;
        }),
      ).verifyAndUpdate(onSourceUnreadable: () => unreadable++);

      // הדיווח בא מהבקשה התקועה, לא מקריאה קודמת שחרגה מהזמן.
      expect(stalled, 1);
      expect(unreadable, 1);
      expect(readFile(dictionaryPath()), 'old');
    });

    test('גוף ההורדה נתקע: מדווח פעם אחת גם כשהמוריד בולע', () async {
      addDictionary();
      var unreadable = 0;
      var stalled = 0;

      await service(
        readTimeout: quick,
        wrap: (mirror) => _FaultyClient(mirror, (r) {
          if (!r.url.path.endsWith('/$_dictionaryName')) return null;
          stalled++;
          return Future.value(
            http.StreamedResponse(
              Completer<List<int>>().future.asStream(),
              200,
              contentLength: dictionaryBytes.length,
              request: r,
            ),
          );
        }),
      ).verifyAndUpdate(onSourceUnreadable: () => unreadable++);

      expect(stalled, 1);
      expect(unreadable, 1);
      expect(File(dictionaryPath()).existsSync(), isFalse);
    });

    test(
      'קישורי המחברים נתקעים אחרי הבדיקה: מדווח אחרי שהקריאה נחתכה',
      () async {
        addBiographies();
        installBiographies('v1', content: 'biographies bundle');
        const readTimeout = Duration(milliseconds: 400);
        var linkReads = 0;
        var unreadable = 0;
        final clock = Stopwatch()..start();

        await service(
          readTimeout: readTimeout,
          biographies: (c, _) => BiographiesDownloader(
            client: c,
            destinationProvider: () async => biographiesPath(),
            loadAsset: loadAsset,
            apiTimeout: const Duration(milliseconds: 20),
          ),
          wrap: (mirror) => _FaultyClient(mirror, (r) {
            if (r.url.toString() != AuthorBiographyLinks.downloadUrl) {
              return null;
            }
            return ++linkReads == 1
                ? null
                : Completer<http.StreamedResponse>().future;
          }),
        ).verifyAndUpdate(onSourceUnreadable: () => unreadable++);

        expect(linkReads, 2);
        expect(unreadable, 1);
        expect(clock.elapsed, greaterThanOrEqualTo(readTimeout));
        expect(linksFile().existsSync(), isFalse);
      },
    );

    test('בקשה חוזרת לאותה כתובת שהצליחה מבטלת את הכשל', () async {
      addDictionary();
      final monitor = MirrorReadMonitor();
      var calls = 0;
      final faulty = _FaultyClient(
        LibraryMirrorHttpClient(drive.build()),
        (r) => calls++ == 0
            ? Future.error(const FileSystemException('unplugged'))
            : null,
      );
      final client = MirrorReadClient(faulty, monitor);
      final url = Uri.parse(_dictionaryUrl);

      await expectLater(client.get(url), throwsA(isA<FileSystemException>()));
      expect((await client.get(url)).statusCode, 200);

      expect(monitor.take(), isNull);
    });

    test('כשל באמצע גוף ללא בקשה חוזרת נשאר רשום', () async {
      addDictionary();
      final monitor = MirrorReadMonitor();
      final faulty = _FaultyClient(
        LibraryMirrorHttpClient(drive.build()),
        (r) => Future.value(
          http.StreamedResponse(
            Stream<List<int>>.error(const FileSystemException('cut')),
            200,
            request: r,
          ),
        ),
      );
      final client = MirrorReadClient(faulty, monitor);

      await expectLater(
        client.get(Uri.parse(_dictionaryUrl)),
        throwsA(isA<FileSystemException>()),
      );

      expect(monitor.take(), isA<FileSystemException>());
    });

    test('טווח מקביל שהחל לפני הכשל ומסתיים אחריו אינו מבטל אותו', () async {
      addDictionary();
      final monitor = MirrorReadMonitor();
      final earlierBody = StreamController<List<int>>();
      var calls = 0;
      final faulty = _FaultyClient(
        LibraryMirrorHttpClient(drive.build()),
        (r) => switch (calls++) {
          0 => Future.value(
            http.StreamedResponse(earlierBody.stream, 206, request: r),
          ),
          1 => Future.value(
            http.StreamedResponse(
              Stream<List<int>>.error(const FileSystemException('cut')),
              206,
              request: r,
            ),
          ),
          _ => null,
        },
      );
      final client = MirrorReadClient(faulty, monitor);
      final url = Uri.parse(_dictionaryUrl);

      final earlier = client.get(url);
      await expectLater(client.get(url), throwsA(isA<FileSystemException>()));
      earlierBody
        ..add([1])
        ..close();
      expect((await earlier).statusCode, 206);

      expect(monitor.take(), isA<FileSystemException>());
    });

    group('טווחים מקבילים: רק בקשה חוזרת לאותו טווח מבטלת את הכשל שלו', () {
      Future<http.StreamedResponse> cut(http.BaseRequest r) => Future.value(
        http.StreamedResponse(
          Stream<List<int>>.error(const FileSystemException('cut')),
          206,
          request: r,
        ),
      );

      Future<int> range(MirrorReadClient client, int start, int end) async {
        final request = http.Request('GET', Uri.parse(_dictionaryUrl))
          ..headers['range'] = 'bytes=$start-$end';
        final response = await client.send(request);
        await response.stream.drain<void>();
        return response.statusCode;
      }

      test('טווח אחר שהחל אחרי הכשל והסתיים אחריו אינו מבטל אותו', () async {
        addDictionary();
        final monitor = MirrorReadMonitor();
        var calls = 0;
        final client = MirrorReadClient(
          _FaultyClient(
            LibraryMirrorHttpClient(drive.build()),
            (r) => calls++ == 0 ? cut(r) : null,
          ),
          monitor,
        );

        await expectLater(
          range(client, 0, 4),
          throwsA(isA<FileSystemException>()),
        );
        expect(await range(client, 5, 9), 206);

        expect(monitor.take(), isA<FileSystemException>());
      });

      test('המשך הטווח שנכשל, מנקודת ההתקדמות, מבטל את הכשל', () async {
        addDictionary();
        final monitor = MirrorReadMonitor();
        var calls = 0;
        final client = MirrorReadClient(
          _FaultyClient(
            LibraryMirrorHttpClient(drive.build()),
            (r) => calls++ == 0 ? cut(r) : null,
          ),
          monitor,
        );

        await expectLater(
          range(client, 0, 9),
          throwsA(isA<FileSystemException>()),
        );
        expect(await range(client, 3, 9), 206);

        expect(monitor.take(), isNull);
      });

      test('הצלחה חוזרת של טווח אחד אינה מוחקת כשל של טווח אחר', () async {
        addDictionary();
        final monitor = MirrorReadMonitor();
        var calls = 0;
        final client = MirrorReadClient(
          _FaultyClient(
            LibraryMirrorHttpClient(drive.build()),
            (r) => calls++ < 2 ? cut(r) : null,
          ),
          monitor,
        );

        await expectLater(
          range(client, 0, 4),
          throwsA(isA<FileSystemException>()),
        );
        await expectLater(
          range(client, 5, 9),
          throwsA(isA<FileSystemException>()),
        );
        expect(await range(client, 0, 4), 206);

        expect(monitor.take(), isA<FileSystemException>());
      });
    });

    test('הסימון מקור מקומי נגזר מהלקוח שעוטפים', () {
      final monitor = MirrorReadMonitor();
      final plain = _PlainClient(LibraryMirrorHttpClient(drive.build()));

      expect(MirrorReadClient(plain, monitor).isLocalSource, isFalse);
      expect(
        MirrorReadClient(
          LibraryMirrorHttpClient(drive.build()),
          monitor,
        ).isLocalSource,
        isTrue,
      );
    });
  });

  group('בדיקה חוזרת לפני ההחלפה', () {
    test('מילון: עותק שהורד נזרק כשכבר אין הצדקה להחליף', () async {
      addDictionary();
      final downloader = MagicDictionaryDownloader(
        client: LibraryMirrorHttpClient(drive.build()),
        destinationProvider: () async => dictionaryPath(),
        mayInstall: () async => false,
      );

      await downloader.ensureLatest();

      expect(File(dictionaryPath()).existsSync(), isFalse);
      expect(File('${dictionaryPath()}.next').existsSync(), isFalse);
      expect(File('${dictionaryPath()}.next.version').existsSync(), isFalse);
    });

    test('ביוגרפיות: עותק שהורד נזרק ללא סימון וללא קובץ זמני', () async {
      addBiographies();
      final downloader = BiographiesDownloader(
        client: LibraryMirrorHttpClient(drive.build()),
        destinationProvider: () async => biographiesPath(),
        loadAsset: loadAsset,
        mayInstall: () async => false,
      );

      await downloader.ensureLatest();

      expect(File(biographiesPath()).existsSync(), isFalse);
      expect(File('${biographiesPath()}.part').existsSync(), isFalse);
      expect(File('${biographiesPath()}.version').existsSync(), isFalse);
    });

    test('stillOffered: עותק חדש שהותקן בינתיים חוסם', () async {
      InstalledCompanion installed = const AbsentCompanion();
      final gate = MirrorCompanionGate(
        probes: {
          CompanionItem.dictionary: MirrorCompanionProbe(
            onMirror: () async => const CompanionMarker(tag: 'v10'),
            installed: () async => installed,
          ),
        },
      );

      expect(await gate.offers(CompanionItem.dictionary), isTrue);
      expect(await gate.stillOffered(CompanionItem.dictionary), isTrue);
      installed = const MarkedCompanion('v11');
      expect(await gate.stillOffered(CompanionItem.dictionary), isFalse);
    });
  });

  group('קישורי מחברים: לעולם לא חדשים מהביוגרפיות המותקנות', () {
    final releases = [
      CompanionMarker(
        tag: 'v3',
        digest: 'D3',
        publishedAt: DateTime.utc(2026, 1, 3),
      ),
      CompanionMarker(
        tag: 'v2',
        digest: 'D2',
        publishedAt: DateTime.utc(2026, 1, 2),
      ),
    ];

    Future<bool> offersLinks({
      required Future<InstalledCompanion> Function() biographies,
      InstalledCompanion links = const AbsentCompanion(),
      Future<String?> Function()? bundledLinks,
      Future<String?> Function()? bundledBiographies,
    }) {
      final gate = MirrorCompanionGate(
        probes: {
          CompanionItem.biographies: MirrorCompanionProbe(
            onMirror: () async => releases.first,
            releases: () async => releases,
            installed: biographies,
          ),
          CompanionItem.authorLinks: MirrorCompanionProbe(
            followsItem: CompanionItem.biographies,
            baseline: bundledLinks,
            followedBaseline: bundledBiographies,
            onMirror: () async =>
                const CompanionMarker(tag: 'v3', digest: 'LINKS'),
            installed: () async => links,
          ),
        },
      );
      return gate.offers(CompanionItem.authorLinks);
    }

    Future<InstalledCompanion> marked(String v) async => MarkedCompanion(v);

    test('אין קישורים כלל: מוצעים כשהביוגרפיות המותקנות באותו תג', () async {
      expect(await offersLinks(biographies: () => marked('v3')), isTrue);
    });

    test('אין קישורים כלל: ביוגרפיות מותקנות ישנות יותר חוסמות', () async {
      expect(await offersLinks(biographies: () => marked('v2')), isFalse);
    });

    test(
      'ביוגרפיות לא מותקנות: הקישורים נחסמים, ואחרי ההתקנה מוצעים',
      () async {
        InstalledCompanion current = const AbsentCompanion();
        Future<InstalledCompanion> installed() async => current;

        expect(await offersLinks(biographies: installed), isFalse);
        current = const MarkedCompanion('v3');
        expect(await offersLinks(biographies: installed), isTrue);
      },
    );

    test('ביוגרפיות ארוזות בלי סימון: לפי ה-digest של החבילה', () async {
      Future<InstalledCompanion> bundled() async =>
          UnmarkedCompanion(() async => 'D3');

      expect(await offersLinks(biographies: bundled), isTrue);
    });

    test('ביוגרפיות ארוזות ישנות מתג הקישורים: חוסמות', () async {
      Future<InstalledCompanion> bundled() async =>
          UnmarkedCompanion(() async => 'D2');

      expect(await offersLinks(biographies: bundled), isFalse);
    });

    test('תג ביוגרפיות מותקן שאינו ב-releases: חוסם', () async {
      expect(
        await offersLinks(biographies: () => marked('v-unknown')),
        isFalse,
      );
    });
  });

  group('כלל הסדר: published_at, ומיקום רק כשהכיוון ידוע', () {
    DateTime day(int d) => DateTime.utc(2026, 1, d);
    CompanionMarker release(
      String tag,
      String digest, {
      int? published,
      Set<String> assets = const {},
    }) => CompanionMarker(
      tag: tag,
      digest: digest,
      assetDigests: assets,
      publishedAt: published == null ? null : day(published),
    );

    final oldestFirst = [
      release('v1', 'D1', published: 1),
      release('v2', 'D2', published: 2),
      release('v3', 'D3', published: 3),
    ];
    final mixed = [oldestFirst[1], oldestFirst[2], oldestFirst[0]];
    final newestFirstWithUndated = [
      release('v3', 'D3', published: 3),
      release('v2', 'D2'),
      release('v1', 'D1', published: 1),
    ];
    final unsorted = [
      release('v2', 'D2', published: 2),
      release('v4', 'D4'),
      release('v3', 'D3', published: 3),
      release('v1', 'D1', published: 1),
    ];
    final sharedAsset = [
      release('v3', 'D3', published: 3),
      release('v2', 'D2', published: 2, assets: {'X'}),
      release('v1', 'D1', published: 1, assets: {'X'}),
    ];
    final frozenAsset = [
      release('v3', 'D2', published: 3, assets: {'D2', 'D1'}),
      release('v2', 'D1', published: 2),
      release('v1', 'D1', published: 1),
    ];

    // (שם, releases, תג הכונן, סימון מותקן, מצופה)
    final cases = <(String, List<CompanionMarker>, String, String, Matcher)>[
      ('תאריכים, מהישן לחדש: חדש', oldestFirst, 'v3', 'D1', isPositive),
      ('תאריכים, מהישן לחדש: ישן', oldestFirst, 'v1', 'D3', isNegative),
      ('מותקן הוא התג עצמו', oldestFirst, 'v1', 'v3', isNegative),
      ('אותו release', oldestFirst, 'v2', 'D2', equals(0)),
      ('digest לא מוכר', oldestFirst, 'v3', 'D9', isNull),
      ('תג הכונן לא ברשימה', oldestFirst, 'v9', 'D1', isNull),
      ('רשימה מעורבבת: חדש', mixed, 'v3', 'D1', isPositive),
      ('רשימה מעורבבת: ישן', mixed, 'v1', 'D3', isNegative),
      ('בלי תאריך, חדש ראשון', newestFirstWithUndated, 'v3', 'D2', isPositive),
      ('בלי תאריך באמצע', newestFirstWithUndated, 'v2', 'D1', isPositive),
      (
        'בלי תאריך, הרשימה הפוכה: חדש',
        newestFirstWithUndated.reversed.toList(),
        'v3',
        'D2',
        isPositive,
      ),
      (
        'בלי תאריך, הרשימה הפוכה: ישן',
        newestFirstWithUndated.reversed.toList(),
        'v2',
        'D3',
        isNegative,
      ),
      (
        'בלי תאריכים כלל: אין כיוון',
        [release('v3', 'D3'), release('v1', 'D1')],
        'v3',
        'D1',
        isNull,
      ),
      ('תאריכים לא עקביים, release בלי תאריך', unsorted, 'v4', 'D1', isNull),
      ('תאריכים לא עקביים, release עם תאריך', unsorted, 'v3', 'D1', isPositive),
      ('digest של כמה releases: חדש מכולם', sharedAsset, 'v3', 'X', isPositive),
      ('digest של כמה releases: אחד מהם', sharedAsset, 'v2', 'X', equals(0)),
      ('נכס קפוא: ה-release החדש מוצע', frozenAsset, 'v3', 'D1', isPositive),
      ('נכס קפוא: release שמחזיק אותו', frozenAsset, 'v2', 'D1', equals(0)),
    ];

    for (final (name, releases, tag, marker, expected) in cases) {
      test('compareOnDrive: $name', () {
        expect(compareOnDrive(releases, tag, marker), expected);
      });
    }

    test('normalizeMarker מנקה ומאחד סימונים', () {
      final hex = 'AB' * 32;
      expect(
        normalizeMarker(' $hex\n'),
        hex.toLowerCase(),
      );
      expect(normalizeMarker('V0.3'), 'V0.3');
      expect(
        normalizeMarker('v0.3.1-lexical.10\n'),
        'v0.3.1-lexical.10',
      );
      expect(normalizeMarker('two words'), isNull);
      expect(normalizeMarker('  '), isNull);
      expect(normalizeMarker(null), isNull);
    });
  });

  group('תגי המילון בריפו האמיתי: טבלת מצבי הסדר', () {
    // התגים מ-Otzaria/SeforimMagicIndexer לפי סדר הפרסום; אין lexical.6.
    const chronological = [
      'v0.1.0',
      'v0.2.0',
      'v0.3.0',
      'v0.3.1',
      'v0.3.1-lexical.1',
      'v0.3.1-lexical.2',
      'v0.3.1-lexical.3',
      'v0.3.1-lexical.4',
      'v0.3.1-lexical.5',
      'v0.3.1-lexical.7',
      'v0.3.1-lexical.8',
      'v0.3.1-lexical.9',
      'v0.3.1-lexical.10',
      'v0.4.0',
      'v0.4.1',
    ];
    final realDates = {
      for (final (i, tag) in chronological.indexed)
        tag: DateTime.utc(2025, 1, 1 + i).toIso8601String(),
    };
    List<String> newestFirst(String newest) => chronological
        .sublist(0, chronological.indexOf(newest) + 1)
        .reversed
        .toList();

    /// מתקין את [installed] לפי [marking] ומחזיר את התוכן שנשאר אחרי הריצה.
    Future<String?> run(
      List<String> onDrive,
      String installed,
      String marking, {
      Map<String, String?>? dates,
      bool apiDigests = true,
      bool indexDigests = true,
    }) async {
      final digests = addDictionaryReleases(
        onDrive,
        dates: dates ?? realDates,
        apiDigests: apiDigests,
        indexDigests: indexDigests,
      );
      final content = utf8.encode('lexical $installed');
      installDictionary(switch (marking) {
        'digest' => digests[installed] ?? sha256.convert(content).toString(),
        'תג' => installed,
        _ => null,
      }, content: 'lexical $installed');
      await service().verifyAndUpdate();
      return readFile(dictionaryPath());
    }

    for (final marking in ['digest', 'תג', 'בלי סימון']) {
      group('מותקן ב$marking', () {
        test('רשימה מהחדש לישן, כונן חדש: מתעדכן', () async {
          expect(
            await run(newestFirst('v0.4.1'), 'v0.3.1-lexical.9', marking),
            'lexical v0.4.1',
          );
        });

        test('רשימה מהחדש לישן, כונן ישן: לא נדרס', () async {
          expect(
            await run(newestFirst('v0.3.1-lexical.9'), 'v0.4.1', marking),
            'lexical v0.4.1',
          );
          expect(downloadedDictionary(), isFalse);
        });

        test('מותקן ה-release שבראש הכונן: בלי הורדה', () async {
          expect(
            await run(newestFirst('v0.4.1'), 'v0.4.1', marking),
            'lexical v0.4.1',
          );
          expect(downloadedDictionary(), isFalse);
        });

        test('רשימה מהישן לחדש בלי latest: v0.4.1 לא יורד ל-v0.1.0', () async {
          expect(
            await run(chronological, 'v0.4.1', marking),
            'lexical v0.4.1',
          );
          expect(downloadedDictionary(), isFalse);
        });

        test('רשימה מעורבבת עם תאריכים: הכונן חדש לפי התאריך', () async {
          expect(
            await run(
              ['v0.4.1', 'v0.3.1-lexical.5', 'v0.4.0', 'v0.3.1-lexical.10'],
              'v0.3.1-lexical.5',
              marking,
            ),
            'lexical v0.4.1',
          );
        });

        test('הכונן מסדר את lexical.10 מעל v0.4.1: התאריך גובר', () async {
          expect(
            await run(
              ['v0.3.1-lexical.10', 'v0.4.1', 'v0.4.0'],
              'v0.4.1',
              marking,
            ),
            'lexical v0.4.1',
          );
          expect(downloadedDictionary(), isFalse);
        });

        test('המותקן בלי תאריך, הכיוון ידוע: לפי המיקום', () async {
          expect(
            await run(
              newestFirst('v0.4.1'),
              'v0.3.1-lexical.9',
              marking,
              dates: {...realDates, 'v0.3.1-lexical.9': null},
            ),
            'lexical v0.4.1',
          );
        });

        test('בלי תאריכים כלל: הכיוון אינו ידוע ולא נדרס', () async {
          expect(
            await run(
              newestFirst('v0.4.1'),
              'v0.3.1-lexical.9',
              marking,
              dates: const {},
            ),
            'lexical v0.3.1-lexical.9',
          );
          expect(downloadedDictionary(), isFalse);
        });

        test('בלי תאריכים, מותקן ה-release שבראש הכונן: בלי הורדה', () async {
          expect(
            await run(
              newestFirst('v0.4.1'),
              'v0.4.1',
              marking,
              dates: const {},
            ),
            'lexical v0.4.1',
          );
          expect(downloadedDictionary(), isFalse);
        });

        test('release מותקן שנמחק מהרשימה (lexical.6): נשאר נעול', () async {
          expect(
            await run(newestFirst('v0.4.1'), 'v0.3.1-lexical.6', marking),
            'lexical v0.3.1-lexical.6',
          );
          expect(downloadedDictionary(), isFalse);
        });
      });
    }

    test('בלי digest ב-API: ה-sha256 שבאינדקס הכונן מזהה את המותקן', () async {
      expect(
        await run(
          newestFirst('v0.4.1'),
          'v0.3.1-lexical.9',
          'digest',
          apiDigests: false,
        ),
        'lexical v0.4.1',
      );
    });

    test('בלי digest ב-API ובאינדקס: digest מותקן אינו מזוהה ונשאר', () async {
      expect(
        await run(
          newestFirst('v0.4.1'),
          'v0.3.1-lexical.9',
          'digest',
          apiDigests: false,
          indexDigests: false,
        ),
        'lexical v0.3.1-lexical.9',
      );
      expect(downloadedDictionary(), isFalse);
    });

    // התג אינו מאומת מול התוכן, ואולי לא עודכן אחרי החלפת הקובץ.
    test('בלי digest כלל, מותקן בתג: נשאר', () async {
      expect(
        await run(
          newestFirst('v0.4.1'),
          'v0.3.1-lexical.9',
          'תג',
          apiDigests: false,
          indexDigests: false,
        ),
        'lexical v0.3.1-lexical.9',
      );
      expect(downloadedDictionary(), isFalse);
    });
  });

  test('lexical.db של release עם שני נכסי מילון משויך ל-release', () async {
    final releases = <Map<String, Object?>>[];
    final digests = <String, String>{};
    for (final tag in ['v0.4.1', 'v0.4.0']) {
      releases.add(
        _release(
          tag,
          [
            for (final name in DatabaseConstants.lexicalReleaseAssetFileNames)
              () {
                final bytes = utf8.encode('$name $tag');
                final url =
                    'https://github.com/Otzaria/SeforimMagicIndexer/releases/'
                    'download/$tag/$name';
                final digest = drive.addFile(url, bytes);
                digests['$name $tag'] = _hex(digest);
                return _asset(name, url, bytes, digest);
              }(),
          ],
          publishedAt: tag == 'v0.4.1'
              ? '2026-01-02T00:00:00Z'
              : '2026-01-01T00:00:00Z',
        ),
      );
    }
    drive.addReleases('Otzaria/SeforimMagicIndexer', releases);
    final legacy = DatabaseConstants.lexicalReleaseAssetFileNames.last;
    installDictionary(digests['$legacy v0.4.0'], content: '$legacy v0.4.0');

    await service().verifyAndUpdate();

    expect(readFile(dictionaryPath()), '$_dictionaryName v0.4.1');
  });

  group('MirrorCompanionGate', () {
    const mirror = CompanionMarker(tag: 'v10', digest: 'D');
    final known = [
      CompanionMarker(tag: 'v10', digest: 'D', publishedAt: DateTime.utc(3)),
      CompanionMarker(tag: 'v9', digest: 'N9', publishedAt: DateTime.utc(2)),
      CompanionMarker(tag: 'v2', digest: 'N2', publishedAt: DateTime.utc(1)),
    ];

    final table = <(String, InstalledCompanion, bool)>[
      ('חסר', const AbsentCompanion(), true),
      ('digest של המראה', const MarkedCompanion('D'), false),
      ('תג של המראה', const MarkedCompanion('v10'), false),
      ('אותו תג בכתיבה אחרת', const MarkedCompanion('v10.0'), false),
      ('תג ישן', const MarkedCompanion('v9'), true),
      ('תג חדש', const MarkedCompanion('v11'), false),
      ('digest של release ישן', const MarkedCompanion('N9'), true),
      ('digest של release ישן מאוד', const MarkedCompanion('N2'), true),
      ('digest לא מוכר', const MarkedCompanion('unknown'), false),
      ('תג שאינו בכונן', const MarkedCompanion('nightly'), false),
      ('ללא סימון, release ישן', UnmarkedCompanion(() async => 'N9'), true),
      ('ללא סימון, המראה', UnmarkedCompanion(() async => 'D'), false),
      ('ללא סימון, לא מוכר', UnmarkedCompanion(() async => 'zzz'), false),
      ('ללא סימון, לא נקרא', UnmarkedCompanion(() async => null), false),
      (
        'סימון ותוכן של release ישן',
        MarkedCompanion('v9', () async => 'N9'),
        true,
      ),
      ('סימון ישן ותוכן חדש', MarkedCompanion('N9', () async => 'new'), false),
      ('תג ישן ותוכן חדש', MarkedCompanion('v9', () async => 'new'), false),
      ('סימון חדש ותוכן ישן', MarkedCompanion('v11', () async => 'N9'), true),
      ('סימון המראה ותוכן ישן', MarkedCompanion('D', () async => 'N2'), true),
      ('סימון ישן ותוכן המראה', MarkedCompanion('N9', () async => 'D'), false),
      (
        'סימון ישן ותוכן לא נקרא',
        MarkedCompanion('v9', () async => null),
        false,
      ),
    ];

    for (final (name, installed, offered) in table) {
      test('$name → ${offered ? "מוצע" : "לא מוצע"}', () async {
        expect(
          await shouldOffer(
            mirror: mirror,
            installed: installed,
            releases: () async => known,
          ),
          offered,
        );
      });
    }

    test('בלי digest: התג הוא הסימון', () {
      const tagOnly = CompanionMarker(tag: 'v3');
      expect(tagOnly.matches('v3'), isTrue);
      expect(tagOnly.matches('v2'), isFalse);
      expect(tagOnly.matches(''), isFalse);
    });

    MirrorCompanionGate gate({
      Future<CompanionMarker> Function()? onMirror,
      MirrorReadMonitor? monitor,
    }) => MirrorCompanionGate(
      monitor: monitor,
      probes: {
        CompanionItem.dictionary: MirrorCompanionProbe(
          onMirror: onMirror ?? () async => mirror,
          installed: () async => const AbsentCompanion(),
        ),
      },
    );

    group('ביטול של פריט אינו נשאר אחריו', () {
      Future<int> readAfter(MirrorReadMonitor monitor) async {
        addDictionary();
        final client = MirrorReadClient(
          LibraryMirrorHttpClient(drive.build()),
          monitor,
        );
        return (await client.get(Uri.parse(_dictionaryUrl))).statusCode;
      }

      test('פריט שלא הוצע', () async {
        final monitor = MirrorReadMonitor();
        final subject = gate(
          monitor: monitor,
          onMirror: () async => throw Exception('404'),
        );
        await subject.offers(CompanionItem.dictionary, isCancelled: () => true);

        expect(await readAfter(monitor), 200);
      });

      test('פריט שהוצע ונבדק', () async {
        final monitor = MirrorReadMonitor();
        final subject = gate(monitor: monitor);
        var cancelled = false;
        expect(
          await subject.offers(
            CompanionItem.dictionary,
            isCancelled: () => cancelled,
          ),
          isTrue,
        );
        cancelled = true;
        await subject.checkSource(CompanionItem.dictionary);

        expect(await readAfter(monitor), 200);
      });
    });

    test('פריט בלי probe (הקטלוג) מוצע תמיד', () async {
      expect(await gate().offers(CompanionItem.catalog), isTrue);
    });

    test('כשל קריאה של הכונן בבדיקת המראה נזרק כמקור שלא נקרא', () async {
      final subject = gate(
        onMirror: () async => throw const LibraryMirrorException('gone'),
      );

      await expectLater(
        subject.offers(CompanionItem.dictionary),
        throwsA(isA<CompanionSourceUnreadable>()),
      );
    });

    test('פריט שאינו בכונן אינו מוצע ואינו זורק', () async {
      final subject = gate(onMirror: () async => throw Exception('404'));

      expect(await subject.offers(CompanionItem.dictionary), isFalse);
    });

    test('checkSource זורק פעם אחת על כשל שנרשם, ולא על ביטול', () async {
      final monitor = MirrorReadMonitor();
      final subject = gate(monitor: monitor);

      monitor.note(http.RequestAbortedException());
      await subject.checkSource(CompanionItem.dictionary);

      monitor.note(const FileSystemException('unplugged'));
      monitor.note(const LibraryMirrorException('second'));
      await expectLater(
        subject.checkSource(CompanionItem.dictionary),
        throwsA(isA<CompanionSourceUnreadable>()),
      );
      await subject.checkSource(CompanionItem.dictionary);
    });

    test('כשל שנרשם בזמן שהבדיקה שלילית עדיין מדווח', () async {
      final monitor = MirrorReadMonitor();
      final subject = gate(
        monitor: monitor,
        onMirror: () async {
          monitor.note(const FileSystemException('cut'));
          throw Exception('404');
        },
      );

      await expectLater(
        subject.offers(CompanionItem.dictionary),
        throwsA(isA<CompanionSourceUnreadable>()),
      );
    });

    final driveErrors = [TimeoutException('hang'), http.ClientException('x')];
    for (final error in driveErrors) {
      test('${error.runtimeType} בבדיקת המראה: מקור שלא נקרא', () async {
        final subject = gate(onMirror: () async => throw error);

        await expectLater(
          subject.offers(CompanionItem.dictionary),
          throwsA(isA<CompanionSourceUnreadable>()),
        );
      });
    }

    test('offers מנקה כשל שנרשם בפריט הקודם', () async {
      final monitor = MirrorReadMonitor();
      final subject = gate(monitor: monitor);
      monitor.note(const FileSystemException('previous'));

      await subject.offers(CompanionItem.dictionary);

      await subject.checkSource(CompanionItem.dictionary);
    });
  });
  group('מנגנון אחד לכונן תקוע: בלי timeout מתחרה של הקורא', () {
    const catalogRepo = 'Otzaria/otzar-HB_catalog';
    const catalogVersionUrl =
        'https://github.com/Otzaria/otzar-HB_catalog/releases/download/v5/'
        '${DatabaseConstants.externalCatalogVersionFileName}';
    const catalogDbUrl =
        'https://github.com/Otzaria/otzar-HB_catalog/releases/download/v5/'
        '${DatabaseConstants.externalCatalogDatabaseFileName}';

    String catalogPath() => p.join(work.path, 'catalog.db');

    void addCatalogRelease({int version = 5}) {
      final versionBytes = utf8.encode('$version');
      final dbBytes = utf8.encode('not a real catalog');
      drive.addReleases(catalogRepo, [
        _release('v5', [
          _asset(
            DatabaseConstants.externalCatalogVersionFileName,
            catalogVersionUrl,
            versionBytes,
            drive.addFile(catalogVersionUrl, versionBytes),
          ),
          _asset(
            DatabaseConstants.externalCatalogDatabaseFileName,
            catalogDbUrl,
            dbBytes,
            drive.addFile(catalogDbUrl, dbBytes),
          ),
        ]),
      ]);
    }

    // היחס כמו בקוד: API של הקטלוג 15 שניות מול readTimeout של 60.
    const readTimeout = Duration(milliseconds: 600);
    const apiTimeout = Duration(milliseconds: 150);

    test('API הקטלוג נתקע והכונן חוזר: דיווח אחד, על הקטלוג, אחרי '
        'readTimeout', () async {
      addCatalogRelease();
      addDictionary();
      var stalls = 0;
      var unreadable = 0;
      final clock = Stopwatch()..start();

      await service(
        readTimeout: readTimeout,
        catalogRepository: (c) =>
            _RealCatalog(c, catalogPath(), apiTimeout: apiTimeout),
        wrap: (mirror) => _FaultyClient(mirror, (r) {
          if (r.url.toString() != ExternalCatalogRepository.releaseApiUrl ||
              stalls++ > 0) {
            return null;
          }
          return Completer<http.StreamedResponse>().future;
        }),
      ).verifyAndUpdate(onSourceUnreadable: () => unreadable++);
      clock.stop();
      // בקשה נטושה שהייתה נכשלת מאוחר יותר לא תדווח על פריט אחר.
      await Future<void>.delayed(readTimeout);

      expect(stalls, 1);
      expect(unreadable, 1);
      expect(clock.elapsed, greaterThanOrEqualTo(readTimeout));
      expect(downloadedDictionary(), isFalse);
      expect(File(catalogPath()).existsSync(), isFalse);
    });

    test('קטלוג חדש וכונן שנתקע אחרי ה-API: ממתינים לו פעם אחת', () async {
      addCatalogRelease();
      var stuck = 0;
      var unreadable = 0;
      final clock = Stopwatch()..start();

      await service(
        readTimeout: readTimeout,
        catalogRepository: (c) => _RealCatalog(c, catalogPath()),
        wrap: (mirror) => _FaultyClient(mirror, (r) {
          if (r.url.toString() == ExternalCatalogRepository.releaseApiUrl) {
            return null;
          }
          stuck++;
          return Completer<http.StreamedResponse>().future;
        }),
      ).verifyAndUpdate(onSourceUnreadable: () => unreadable++);
      clock.stop();

      expect(stuck, 1);
      expect(unreadable, 1);
      expect(clock.elapsed, greaterThanOrEqualTo(readTimeout));
      expect(File(catalogPath()).existsSync(), isFalse);
    });

    test(
      'התקנת קטלוג שנקטעה וכונן ישן: הקטלוג ששוחזר אינו יורד אחורה',
      () async {
        addCatalogRelease(version: 5);
        final backup = Directory('${catalogPath()}.catalog-update-backup')
          ..createSync();
        File(
          p.join(backup.path, 'state.json'),
        ).writeAsStringSync(jsonEncode([true, false, false, false]));
        final saved = sqlite3.sqlite3.open(p.join(backup.path, '0'));
        saved
          ..execute('CREATE TABLE db_meta (key TEXT PRIMARY KEY, value TEXT)')
          ..execute("INSERT INTO db_meta VALUES ('version', '9')")
          ..close();
        late ExternalCatalogRepository real;
        var unreadable = 0;

        await service(
          catalogRepository: (c) => real = _RealCatalog(c, catalogPath()),
        ).verifyAndUpdate(onSourceUnreadable: () => unreadable++);

        expect(unreadable, 0);
        expect(
          client.urls.map((u) => u.toString()),
          isNot(contains(catalogDbUrl)),
        );
        expect(await real.getCurrentDatabaseVersion(), 9);
      },
    );

    for (final (name, stall, read) in [
      ('שווה ל-readTimeout', readTimeout, readTimeout),
      ('קצר מ-readTimeout', apiTimeout, readTimeout),
    ]) {
      for (final beforeHeaders in [true, false]) {
        final stage = beforeHeaders ? 'לפני התשובה' : 'לפני הבייט הראשון';
        test('מילון נתקע $stage, stall של המוריד $name: דיווח אחד', () async {
          addDictionary();
          addBiographies();
          var unreadable = 0;
          final clock = Stopwatch()..start();

          await service(
            readTimeout: read,
            dictionary: (c) => MagicDictionaryDownloader(
              client: c,
              destinationProvider: () async => dictionaryPath(),
              stallTimeout: stall,
            ),
            wrap: (mirror) => _FaultyClient(mirror, (r) {
              if (!r.url.path.endsWith('/$_dictionaryName')) return null;
              return beforeHeaders
                  ? Completer<http.StreamedResponse>().future
                  : Future.value(
                      _DriveBody().response(r, dictionaryBytes.length),
                    );
            }),
          ).verifyAndUpdate(onSourceUnreadable: () => unreadable++);

          expect(unreadable, 1);
          expect(clock.elapsed, greaterThanOrEqualTo(read));
          expect(File(dictionaryPath()).existsSync(), isFalse);
          expect(downloadedBiographies(), isFalse);
        });
      }

      test(
        'ביוגרפיות נתקעות לפני הבייט הראשון, stall $name: דיווח אחד',
        () async {
          addBiographies();
          var unreadable = 0;

          await service(
            readTimeout: read,
            biographies: (c, _) => BiographiesDownloader(
              client: c,
              destinationProvider: () async => biographiesPath(),
              loadAsset: loadAsset,
              stallTimeout: stall,
            ),
            wrap: (mirror) => _FaultyClient(mirror, (r) {
              if (!r.url.path.endsWith('/biographies-app.json.gz')) return null;
              return Future.value(
                _DriveBody().response(r, biographiesBytes.length),
              );
            }),
          ).verifyAndUpdate(onSourceUnreadable: () => unreadable++);

          expect(unreadable, 1);
          expect(File(biographiesPath()).existsSync(), isFalse);
          expect(linksFile().existsSync(), isFalse);
        },
      );
    }

    for (final item in ['מילון', 'ביוגרפיות']) {
      test('ביטול באמצע קריאת ה$item מהכונן: הקריאה נקטעת מיד', () async {
        addDictionary();
        addBiographies();
        final body = _DriveBody(first: const [1]);
        final suffix = item == 'מילון'
            ? '/$_dictionaryName'
            : '/biographies-app.json.gz';
        var cancelled = false;
        var unreadable = 0;
        unawaited(body.listened.future.then((_) => cancelled = true));

        await service(
              readTimeout: const Duration(seconds: 30),
              wrap: (mirror) => _FaultyClient(mirror, (r) {
                if (!r.url.path.endsWith(suffix)) return null;
                return Future.value(body.response(r, 1000));
              }),
            )
            .verifyAndUpdate(
              isCancelled: () => cancelled,
              onSourceUnreadable: () => unreadable++,
            )
            .timeout(const Duration(seconds: 10));

        expect(body.cancelled, isTrue);
        expect(unreadable, 0);
        expect(File(dictionaryPath()).existsSync(), item != 'מילון');
        expect(File(biographiesPath()).existsSync(), isFalse);
      });
    }
  });

  group('MirrorReadMonitor: קריאות פתוחות וביטול', () {
    late MirrorReadMonitor monitor;
    late StreamController<List<int>> body;
    late Completer<http.StreamedResponse> headers;

    MirrorReadClient readClient({bool stallHeaders = false}) {
      monitor = MirrorReadMonitor(
        cancelPollInterval: const Duration(milliseconds: 10),
      );
      body = StreamController<List<int>>();
      headers = Completer<http.StreamedResponse>();
      return MirrorReadClient(
        _FaultyClient(
          LibraryMirrorHttpClient(drive.build()),
          (r) => stallHeaders
              ? headers.future
              : Future.value(
                  http.StreamedResponse(body.stream, 200, request: r),
                ),
        ),
        monitor,
      );
    }

    final url = Uri.parse(_dictionaryUrl);

    test('הקריאה פעילה מהתשובה ועד סוף הגוף, גם לפני שנקרא', () async {
      final subject = readClient();
      final response = await subject.send(http.Request('GET', url));
      expect(monitor.activeReads, 1);
      var settled = false;
      unawaited(monitor.settled().then((_) => settled = true));
      await pumpEventQueue();
      expect(settled, isFalse);

      final bytes = response.stream.toBytes();
      body
        ..add([1])
        ..close();
      expect(await bytes, [1]);
      await pumpEventQueue();
      expect(settled, isTrue);
      expect(monitor.activeReads, 0);
      expect(monitor.take(), isNull);
    });

    test('תשובה שאיש לא קרא משתחררת אחרי ה-timeout, בלי כשל כונן', () async {
      monitor = MirrorReadMonitor();
      body = StreamController<List<int>>();
      final subject = MirrorReadClient(
        _FaultyClient(
          LibraryMirrorHttpClient(drive.build()),
          (r) => Future.value(http.StreamedResponse(body.stream, 200)),
        ),
        monitor,
        readTimeout: const Duration(milliseconds: 20),
      );
      await subject.send(http.Request('GET', url));
      expect(monitor.activeReads, 1);

      await monitor.settled();

      expect(monitor.activeReads, 0);
      expect(monitor.take(), isNull);
    });

    test('קורא מאוחר לגוף שננטש מקבל שגיאה ולא סטרים ריק, ונרשם', () async {
      monitor = MirrorReadMonitor();
      body = StreamController<List<int>>();
      final subject = MirrorReadClient(
        _FaultyClient(
          LibraryMirrorHttpClient(drive.build()),
          (r) => Future.value(http.StreamedResponse(body.stream, 200)),
        ),
        monitor,
        readTimeout: const Duration(milliseconds: 20),
      );
      final response = await subject.send(http.Request('GET', url));
      await monitor.settled();
      expect(monitor.take(), isNull, reason: 'עוד לא נקרא, אין כשל');

      await expectLater(
        response.stream.toBytes(),
        throwsA(isA<TimeoutException>()),
      );

      expect(monitor.take(), isNull, reason: 'כשל הקורא אינו כשל כונן');
      body = StreamController<List<int>>();
      final next = await subject.send(http.Request('GET', url));
      body
        ..add([1])
        ..close();
      expect(await next.stream.toBytes(), [1], reason: 'הכונן אינו מורעל');
    });

    test('ביטול בין התשובה לקריאת הגוף קוטע את הקריאה', () async {
      final subject = readClient();
      final response = await subject.send(http.Request('GET', url));

      monitor.abortAll();

      await expectLater(
        response.stream.toBytes(),
        throwsA(isA<http.RequestAbortedException>()),
      );
      await monitor.settled();
      expect(monitor.take(), isNull);
    });

    test('settled ממתין לסגירת מקור הגוף, לא רק להפסקת הקריאה', () async {
      final subject = readClient();
      final closing = Completer<void>();
      body.onCancel = () => closing.future;
      final response = await subject.send(http.Request('GET', url));
      final subscription = response.stream.listen(null);
      await pumpEventQueue();

      final cancelled = subscription.cancel();
      var settled = false;
      unawaited(monitor.settled().then((_) => settled = true));
      await pumpEventQueue();
      expect(settled, isFalse, reason: 'המקור עוד נסגר');

      closing.complete();
      await cancelled;
      await monitor.settled();
      expect(monitor.activeReads, 0);
    });

    test('ביטול קוטע שליחה תקועה, וכשל מאוחר שלה אינו נרשם', () async {
      final subject = readClient(stallHeaders: true);
      var cancelled = false;
      monitor.watchCancellation(() => cancelled);
      final pending = subject.send(http.Request('GET', url));
      await Future<void>.delayed(Duration.zero);
      expect(monitor.activeReads, 1);

      cancelled = true;
      await expectLater(pending, throwsA(isA<http.RequestAbortedException>()));
      await monitor.settled();
      final physicalRead = monitor.pendingSourceReads();
      expect(physicalRead, isNotNull);

      headers.completeError(const FileSystemException('late'));
      await physicalRead;
      expect(monitor.pendingSourceReads(), isNull);
      expect(monitor.take(), isNull);
      await expectLater(
        subject.send(http.Request('GET', url)),
        throwsA(isA<http.RequestAbortedException>()),
      );
    });

    test('ביטול קוטע גוף פתוח ומשחרר את הקריאה מהכונן', () async {
      final subject = readClient();
      var cancelled = false;
      var inputCancelled = false;
      body.onCancel = () => inputCancelled = true;
      monitor.watchCancellation(() => cancelled);
      final response = await subject.send(http.Request('GET', url));
      final bytes = response.stream.toBytes();
      await Future<void>.delayed(Duration.zero);

      cancelled = true;
      await expectLater(bytes, throwsA(isA<http.RequestAbortedException>()));
      await monitor.settled();

      expect(inputCancelled, isTrue);
      expect(monitor.take(), isNull);
    });

    test('קורא שעוזב את הגוף אינו כשל ואינו קריאה פתוחה', () async {
      final subject = readClient();
      final response = await subject.send(http.Request('GET', url));
      final subscription = response.stream.listen(null);
      await Future<void>.delayed(Duration.zero);
      expect(monitor.activeReads, 1);

      await subscription.cancel();

      expect(monitor.activeReads, 0);
      expect(monitor.take(), isNull);
    });
  });
}
