import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/book_common/repository/book_chronology_repository.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tools/biographies/data/author_biography_links.dart';
import 'package:otzaria/tools/biographies/data/biographies_downloader.dart';
import 'package:otzaria/tools/biographies/repository/biographies_repository.dart';
import 'package:path/path.dart' as p;

import '../helpers/memory_settings_cache.dart';
import 'biographies_codec_test.dart' show encodeBundle, samplePayload;

void main() {
  late Directory tempDir;
  late String dest;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('bio_dl_test_');
    dest = '${tempDir.path}${Platform.pathSeparator}biographies-app.json.gz';
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  final releaseJson = jsonEncode({
    'tag_name': 'bio-1',
    'assets': [
      {'browser_download_url': 'https://example.com/a/biographies-app.json.gz'},
    ],
  });

  BiographiesDownloader downloader(
    Stream<List<int>> Function() assetBody, {
    String? release,
  }) => BiographiesDownloader(
    destinationProvider: () async => dest,
    client: MockClient.streaming((request, _) async {
      final url = request.url.toString();
      if (url == BiographiesDownloader.latestReleaseApi) {
        return http.StreamedResponse(
          Stream.value(utf8.encode(release ?? releaseJson)),
          200,
        );
      }
      if (url == 'https://example.com/a/biographies-app.json.gz') {
        return http.StreamedResponse(
          const Stream.empty(),
          302,
          headers: {
            'location': 'https://cdn.example.com/biographies-app.json.gz',
          },
        );
      }
      return http.StreamedResponse(assetBody(), 200);
    }),
  );

  test('refreshes author links and preserves them on an invalid response', () async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    AppPaths.debugOverrideDataRootPath(tempDir.path);
    addTearDown(() => AppPaths.debugOverrideDataRootPath(null));
    final data = DataRepository.instance;
    data.library = Future.value(
      Library(categories: [])
        ..books.add(TextBook(title: 'ספר', author: 'מחבר ממופה', id: 7)),
    );
    addTearDown(data.invalidateLibraryCache);
    final bios = BiographiesRepository.instance;
    addTearDown(bios.invalidateBundle);
    final payload = samplePayload()
      ..['entries'] = [
        {
          'id': 'Q26456',
          'name': 'מחבר ממופה',
          'died': {'gregorian': '1105'},
        },
      ];
    await File(dest).writeAsBytes(encodeBundle(payload));
    final bundle = bios.loadBundle();
    await bundle;
    final chronology = BookChronologyRepository(biographies: bios);
    await chronology.warmUpDeathYearsById();
    expect(chronology.cachedDeathYearById(7), isNull);

    final mapping = jsonEncode({
      'version': 1,
      'authors': {'מחבר ממופה': 'Q26456'},
    });
    var body = mapping;
    final client = MockClient((request) async {
      expect(request.url.toString(), AuthorBiographyLinks.downloadUrl);
      return http.Response.bytes(utf8.encode(body), 200);
    });
    addTearDown(client.close);
    final downloader = BiographiesDownloader(
      destinationProvider: () async => dest,
      client: client,
    );
    addTearDown(downloader.dispose);
    final linksFile = File(
      '${tempDir.path}${Platform.pathSeparator}${AuthorBiographyLinks.fileName}',
    );

    final driveMarker = File(
      '${tempDir.path}${Platform.pathSeparator}${AuthorBiographyLinks.markerFileName}',
    )..writeAsStringSync(AuthorBiographyLinks.encodeMarker('v1', null, 'a'));
    await downloader.refreshAuthorLinks();
    expect(await linksFile.readAsString(), mapping);
    // עותק מהרשת אינו נושא את גרסת הכונן הקודם.
    expect(driveMarker.existsSync(), isFalse);
    await chronology.warmUpDeathYearsById();
    expect(chronology.cachedDeathYearById(7), 1105);
    expect(bios.loadBundle(), same(bundle));

    body = '{"version":2,"authors":{}}';
    await expectLater(downloader.refreshAuthorLinks(), throwsFormatException);
    expect(await linksFile.readAsString(), mapping);
  });

  test(
    'an installed release refreshes the already loaded repository',
    () async {
      AppPaths.debugOverrideDataRootPath(tempDir.path);
      addTearDown(() => AppPaths.debugOverrideDataRootPath(null));
      final repo = BiographiesRepository.instance;
      addTearDown(repo.invalidateBundle);
      final before = samplePayload()..['release'] = 'old';
      await File(dest).writeAsBytes(encodeBundle(before));
      expect((await repo.loadBundle()).release, 'old');

      final after = samplePayload()
        ..['release'] = 'bio-1'
        ..['entries'] = [
          {'id': 'retained', 'era': 'tannaim', 'name': 'מחבר מעודכן'},
        ];
      final client = downloader(() => Stream.value(encodeBundle(after)));
      addTearDown(client.dispose);
      expect(await client.ensureLatest(), isTrue);
      expect(await File('$dest.version').readAsString(), 'bio-1');
      expect((await repo.loadAll()).map((e) => e.id), ['retained']);
      final loaded = repo.loadBundle();
      expect(await client.ensureLatest(), isTrue);
      expect(repo.loadBundle(), same(loaded));

      final offline = downloader(
        () => Stream.error(const SocketException('offline')),
      );
      addTearDown(offline.dispose);
      expect(await offline.ensureLatest(force: true), isTrue);
      expect(repo.loadBundle(), same(loaded));
    },
  );

  group('author links from a drive', () {
    final installed = utf8.encode('{"version":1,"authors":{"א":"Q1"}}');
    final fromDrive = utf8.encode('{"version":1,"authors":{"ב":"Q2"}}');
    late File links;
    late File marker;

    setUp(() {
      links = File(p.join(tempDir.path, AuthorBiographyLinks.fileName))
        ..writeAsBytesSync(installed);
      marker = File(p.join(tempDir.path, AuthorBiographyLinks.markerFileName));
    });

    BiographiesDownloader linksDownloader(List<int> body) =>
        BiographiesDownloader(
          destinationProvider: () async => dest,
          loadAsset: (_) async => throw StateError('no bundle'),
          authorLinksTag: () async => 'v2',
          client: MockClient((_) async => http.Response.bytes(body, 200)),
        );

    test(
      'an interrupted install keeps the installed copy\'s version',
      () async {
        marker.writeAsStringSync(
          AuthorBiographyLinks.encodeMarker(
            'v1',
            null,
            sha256.convert(installed).toString(),
          ),
        );
        final downloader = linksDownloader(fromDrive);
        addTearDown(downloader.dispose);

        await expectLater(
          IOOverrides.runZoned(
            downloader.refreshAuthorLinks,
            createFile: (path) => p.basename(p.dirname(path)).startsWith('.')
                ? _UnrenamableFile(path)
                : Zone.root.run(() => File(path)),
          ),
          throwsA(isA<FileSystemException>()),
        );

        expect(links.readAsBytesSync(), installed);
        expect(await downloader.installedAuthorLinksTag(), 'v1');

        await downloader.refreshAuthorLinks();

        expect(links.readAsBytesSync(), fromDrive);
        expect(await downloader.installedAuthorLinksTag(), 'v2');
      },
    );

    test(
      'an interrupted install over an unmarked copy marks nothing',
      () async {
        final downloader = linksDownloader(fromDrive);
        addTearDown(downloader.dispose);

        await expectLater(
          IOOverrides.runZoned(
            downloader.refreshAuthorLinks,
            createFile: (path) => p.basename(p.dirname(path)).startsWith('.')
                ? _UnrenamableFile(path)
                : Zone.root.run(() => File(path)),
          ),
          throwsA(isA<FileSystemException>()),
        );

        expect(links.readAsBytesSync(), installed);
        expect(await downloader.installedAuthorLinksTag(), isNull);
      },
    );

    test('a marker cut short by a crash is not trusted', () async {
      marker.writeAsStringSync('v1\n');
      final downloader = linksDownloader(fromDrive);
      addTearDown(downloader.dispose);

      expect(await downloader.installedAuthorLinksTag(), isNull);
    });

    test('a network refresh clears the drive marker before replacing', () async {
      marker.writeAsStringSync(
        AuthorBiographyLinks.encodeMarker(
          'v1',
          null,
          sha256.convert(installed).toString(),
        ),
      );
      final downloader = BiographiesDownloader(
        destinationProvider: () async => dest,
        loadAsset: (_) async => throw StateError('no bundle'),
        client: MockClient((_) async => http.Response.bytes(fromDrive, 200)),
      );
      addTearDown(downloader.dispose);

      await expectLater(
        IOOverrides.runZoned(
          downloader.refreshAuthorLinks,
          createFile: (path) => p.basename(p.dirname(path)).startsWith('.')
              ? _UnrenamableFile(path)
              : Zone.root.run(() => File(path)),
        ),
        throwsA(isA<FileSystemException>()),
      );

      expect(links.readAsBytesSync(), installed);
      expect(marker.existsSync(), isFalse);
      expect(await downloader.installedAuthorLinksTag(), isNull);

      await downloader.refreshAuthorLinks();

      expect(links.readAsBytesSync(), fromDrive);
      expect(marker.existsSync(), isFalse);
    });

    test('an installed drive copy is marked with its content', () async {
      final downloader = linksDownloader(fromDrive);
      addTearDown(downloader.dispose);

      await downloader.refreshAuthorLinks();

      expect(links.readAsBytesSync(), fromDrive);
      expect(await downloader.installedAuthorLinksTag(), 'v2');
    });

    test('a mapping over the size cap is rejected', () async {
      final oversized = [
        ...utf8.encode('{"version":1,"authors":{},"x":"'),
        ...List.filled(AuthorBiographyLinks.maxBytes, 0x61),
        ...utf8.encode('"}'),
      ];
      final downloader = linksDownloader(oversized);
      addTearDown(downloader.dispose);

      await expectLater(downloader.refreshAuthorLinks(), throwsFormatException);
      expect(links.readAsBytesSync(), installed);
      expect(marker.existsSync(), isFalse);
    });
  });

  test('follows the redirect and installs the streamed file', () async {
    final ok = await downloader(
      () => Stream.fromIterable([
        [1, 2],
        [3],
      ]),
    ).ensureLatest();

    expect(ok, isTrue);
    expect(await File(dest).readAsBytes(), [1, 2, 3]);
    expect(await File('$dest.version').readAsString(), 'bio-1');
    expect(await File('$dest.part').exists(), isFalse);
  });

  test('removes the Ta Shma file of earlier versions once installed', () async {
    final legacy = File(
      '${tempDir.path}${Platform.pathSeparator}biographies.tsb',
    );
    await legacy.writeAsBytes([9]);
    await File('${legacy.path}.version').writeAsString('bio-0');

    final ok = await downloader(() => Stream.value([1])).ensureLatest();

    expect(ok, isTrue);
    expect(await legacy.exists(), isFalse);
    expect(await File('${legacy.path}.version').exists(), isFalse);
  });

  test('a body that fails midway leaves no .part and no file', () async {
    Stream<List<int>> broken() async* {
      yield [1, 2];
      throw const SocketException('reset');
    }

    final ok = await downloader(broken).ensureLatest();

    expect(ok, isFalse);
    expect(await File(dest).exists(), isFalse);
    expect(await File('$dest.part').exists(), isFalse);
  });

  String releaseWithDigest(List<int> content) => jsonEncode({
    'tag_name': 'bio-3',
    'assets': [
      {
        'browser_download_url': 'https://example.com/a/biographies-app.json.gz',
        'digest': 'sha256:${sha256.convert(content)}',
      },
    ],
  });

  test(
    'a file that does not match the release digest is not installed',
    () async {
      await File(dest).writeAsBytes([1]);
      await File('$dest.version').writeAsString('bio-1');

      final ok = await downloader(
        () => Stream.value([9, 9]),
        release: releaseWithDigest([7, 7]),
      ).ensureLatest();

      expect(ok, isTrue);
      expect(await File(dest).readAsBytes(), [1]);
      expect(await File('$dest.version').readAsString(), 'bio-1');
      expect(await File('$dest.part').exists(), isFalse);
    },
  );

  test('a matching digest installs the file', () async {
    final ok = await downloader(
      () => Stream.value([7, 7]),
      release: releaseWithDigest([7, 7]),
    ).ensureLatest();

    expect(ok, isTrue);
    expect(await File(dest).readAsBytes(), [7, 7]);
    expect(await File('$dest.version').readAsString(), 'bio-3');
  });

  test(
    'new content never keeps the old marker when writing the marker fails',
    () async {
      await File(dest).writeAsBytes([1]);
      await File('$dest.version').writeAsString('bio-1');

      final ok = await IOOverrides.runZoned(
        () => downloader(
          () => Stream.value([3, 3]),
          release: releaseWithDigest([3, 3]),
        ).ensureLatest(),
        createFile: (path) => path.startsWith('$dest.version')
            ? _UnwritableFile(path)
            : Zone.root.run(() => File(path)),
      );

      expect(ok, isTrue);
      expect(await File(dest).readAsBytes(), [3, 3]);
      expect(await File('$dest.version').exists(), isFalse);
    },
  );
}

/// סימון גרסה שהכתיבה אליו נכשלת, כמו קריסה בין ההחלפה לסימון.
class _UnwritableFile implements File {
  _UnwritableFile(String path) : _file = Zone.root.run(() => File(path));

  final File _file;

  @override
  String get path => _file.path;

  @override
  Future<bool> exists() => _file.exists();

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) =>
      _file.delete(recursive: recursive);

  @override
  Future<String> readAsString({Encoding encoding = utf8}) =>
      _file.readAsString(encoding: encoding);

  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) async => throw FileSystemException('disk full', path);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A staged file whose move into place fails, like a crash between the steps.
class _UnrenamableFile implements File {
  _UnrenamableFile(String path) : _file = Zone.root.run(() => File(path));

  final File _file;

  @override
  String get path => _file.path;

  @override
  Future<File> writeAsBytes(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) => _file.writeAsBytes(bytes, mode: mode, flush: flush);

  @override
  Future<File> rename(String newPath) async =>
      throw FileSystemException('interrupted', path);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
