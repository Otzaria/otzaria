import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/external_catalog/repository/external_catalog_repository.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:otzaria/search/magic_dictionary_downloader.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tools/biographies/data/biographies_downloader.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../test_helpers/memory_cache_provider.dart';

/// GitHub מדומה שסופר בקשות: API, הפניית releases/latest, ושאר github.com.
class _FakeGithub {
  _FakeGithub(this.dictionarySha);

  final String dictionarySha;
  final latest = {
    'otzar-HB_catalog': 'catalog-v4',
    'SeforimMagicIndexer': 'v0.3.0',
    'toldot-gedolei-yisrael': 'bio-1',
  };
  String catalogVersion = '4';
  bool redirectWorks = true;
  final requests = <String>[];

  int get api => requests.where((r) => r.contains('//api.github.com/')).length;
  int get redirects =>
      requests.where((r) => r.endsWith('/releases/latest')).length -
      requests
          .where(
            (r) => r.contains('//api.github.com/') && r.endsWith('/latest'),
          )
          .length;

  Map<String, dynamic> _release(String repo) {
    final tag = latest[repo]!;
    final base = 'https://github.com/Otzaria/$repo/releases/download/$tag';
    return {
      'tag_name': tag,
      'assets': switch (repo) {
        'otzar-HB_catalog' => [
          {
            'name': DatabaseConstants.externalCatalogDatabaseFileName,
            'browser_download_url':
                '$base/${DatabaseConstants.externalCatalogDatabaseFileName}',
          },
          {
            'name': DatabaseConstants.externalCatalogVersionFileName,
            'browser_download_url':
                '$base/${DatabaseConstants.externalCatalogVersionFileName}',
          },
        ],
        'SeforimMagicIndexer' => [
          {
            'name': 'lexical.db',
            'browser_download_url': '$base/lexical.db',
            'size': 4,
            'digest': 'sha256:$dictionarySha',
          },
        ],
        _ => [
          {'browser_download_url': '$base/biographies-app.json.gz'},
        ],
      },
    };
  }

  late final client = MockClient((request) async {
    final url = request.url;
    requests.add('${request.method} $url');
    final segments = url.pathSegments;
    if (url.host == 'api.github.com' &&
        segments.length == 5 &&
        segments.last == 'latest') {
      return http.Response(jsonEncode(_release(segments[2])), 200);
    }
    if (url.host == 'github.com' &&
        request.method == 'HEAD' &&
        segments.length == 4 &&
        segments.last == 'latest') {
      if (!redirectWorks) return http.Response('<html>חסום</html>', 200);
      return http.Response(
        '',
        302,
        headers: {
          'location':
              'https://github.com/Otzaria/${segments[1]}/releases/tag/'
              '${latest[segments[1]]}',
        },
      );
    }
    if (url.host == 'github.com' &&
        url.path ==
            '/Otzaria/otzar-HB_catalog/releases/download/'
                '${latest['otzar-HB_catalog']}/'
                '${DatabaseConstants.externalCatalogVersionFileName}') {
      return http.Response('$catalogVersion\n', 200);
    }
    return http.Response('not found', 404);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late String libraryDir;
  late _FakeGithub github;
  final dictionaryBytes = utf8.encode('lexi');
  final dictionarySha = sha256.convert(dictionaryBytes).toString();

  String dictionaryPath() => p.join(libraryDir, 'lexical.db');
  String biographiesPath() => p.join(tempDir.path, 'biographies-app.json.gz');

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('companion_redirect_');
    AppPaths.debugOverrideDataRootPath(tempDir.path);
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryPath,
      tempDir.path,
    );
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryFolderName,
      'Otzaria',
    );
    libraryDir = p.join(tempDir.path, 'Otzaria');
    await Directory(libraryDir).create(recursive: true);
    github = _FakeGithub(dictionarySha);

    // קטלוג גרסה 4, מילון ונתוני ביוגרפיות — כולם כבר בגרסה האחרונה.
    final catalog = sqlite3.open(
      DatabaseConstants.getExternalCatalogDatabasePath(),
    );
    catalog
      ..execute('CREATE TABLE db_meta (key TEXT PRIMARY KEY, value TEXT)')
      ..execute("INSERT INTO db_meta VALUES ('version', '4')")
      ..close();
    await File(dictionaryPath()).writeAsBytes(dictionaryBytes);
    await File('${dictionaryPath()}.version').writeAsString(dictionarySha);
    await File(biographiesPath()).writeAsString('bio');
    await File('${biographiesPath()}.version').writeAsString('bio-1');
  });

  tearDown(() async {
    AppPaths.debugOverrideDataRootPath(null);
    await tempDir.delete(recursive: true);
  });

  ExternalCatalogRepository catalog() =>
      ExternalCatalogRepository(httpClient: github.client);
  MagicDictionaryDownloader dictionary() => MagicDictionaryDownloader(
    client: github.client,
    destinationProvider: () async => dictionaryPath(),
  );
  BiographiesDownloader biographies() => BiographiesDownloader(
    client: github.client,
    destinationProvider: () async => biographiesPath(),
  );

  CompanionAssetsService service() => CompanionAssetsService(
    catalogRepository: catalog,
    dictionaryFactory: dictionary,
    biographiesFactory: biographies,
    invalidateExternalBooksCache: () {},
  );

  group('בדיקה חוזרת בלי release חדש', () {
    test('כל הרכיבים הנלווים: 0 בקשות api.github.com', () async {
      // הבדיקה הראשונה רושמת את המילון שנמצא עדכני; השנייה היא החוזרת.
      expect(await service().verifyAndUpdate(), isFalse);
      github.requests.clear();

      expect(await service().verifyAndUpdate(), isFalse);

      expect(github.api, 0, reason: github.requests.join('\n'));
      expect(github.redirects, 3, reason: github.requests.join('\n'));
    });

    test('הקטלוג: הפניה וקובץ הגרסה מ-github.com, בלי API', () async {
      expect(await catalog().updateDatabaseIfNeeded(), isFalse);

      expect(github.api, 0);
      expect(github.requests, [
        'HEAD https://github.com/Otzaria/otzar-HB_catalog/releases/latest',
        'GET https://github.com/Otzaria/otzar-HB_catalog/releases/download/'
            'catalog-v4/version.txt',
      ]);
    });

    test('הקטלוג: גרסה חדשה בקובץ הגרסה נשאלת מה-API כרגיל', () async {
      github.catalogVersion = '5';

      // הנכס עצמו אינו בשרת המדומה; די לראות שה-API נשאל.
      await expectLater(catalog().updateDatabaseIfNeeded(), throwsA(anything));

      expect(github.api, 1);
    });

    test('הביוגרפיות: תג מותקן זהה להפניה — בלי API', () async {
      final downloader = biographies();
      addTearDown(downloader.dispose);

      expect(await downloader.ensureLatest(), isTrue);

      expect(github.api, 0);
      expect(github.redirects, 1);
    });

    test('הביוגרפיות: תג חדש בהפניה נשאל מה-API', () async {
      github.latest['toldot-gedolei-yisrael'] = 'bio-2';
      final downloader = biographies();
      addTearDown(downloader.dispose);

      await downloader.ensureLatest();

      expect(github.api, 1);
    });

    test('המילון: הבדיקה הראשונה שואלת את ה-API, החוזרת לא', () async {
      final first = dictionary();
      expect(await first.ensureLatest(), isTrue);
      first.dispose();
      expect(github.api, 1);
      github.requests.clear();

      final second = dictionary();
      addTearDown(second.dispose);
      expect(await second.ensureLatest(), isTrue);

      expect(github.api, 0);
      expect(github.redirects, 1);
    });

    test('המילון: רישום בן יותר מ-24 שעות נשאל שוב מה-API', () async {
      final first = dictionary();
      await first.ensureLatest();
      first.dispose();
      final record = File(
        p.join(tempDir.path, 'library_release_cache', 'lexical_release.json'),
      );
      final json = jsonDecode(await record.readAsString()) as Map;
      json['checkedAt'] = DateTime.now()
          .toUtc()
          .subtract(const Duration(hours: 25))
          .toIso8601String();
      await record.writeAsString(jsonEncode(json));
      github.requests.clear();

      final second = dictionary();
      addTearDown(second.dispose);
      expect(await second.ensureLatest(), isTrue);

      expect(github.api, 1);
    });

    test('המילון: מילון מותקן אחר מהרשום נשאל מה-API', () async {
      final first = dictionary();
      await first.ensureLatest();
      first.dispose();
      await File('${dictionaryPath()}.version').writeAsString('v0.2.0');
      github.requests.clear();

      final second = dictionary();
      addTearDown(second.dispose);
      await second.ensureLatest();

      expect(github.api, 1);
    });
  });

  test('הפניה חסומה (דף סינון) — כל רכיב חוזר ל-API כמו קודם', () async {
    expect(await service().verifyAndUpdate(), isFalse);
    github
      ..redirectWorks = false
      ..requests.clear();

    expect(await service().verifyAndUpdate(), isFalse);

    expect(github.api, 3, reason: github.requests.join('\n'));
  });
}
