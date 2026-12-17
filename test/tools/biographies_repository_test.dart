import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tools/biographies/data/author_biography_links.dart';
import 'package:otzaria/tools/biographies/repository/biographies_repository.dart';

import 'biographies_codec_test.dart' show encodeBundle, samplePayload;

void main() {
  late Directory tempDir;
  late String updatedPath;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('bio_repo_test_');
    updatedPath = '${tempDir.path}${Platform.pathSeparator}bio.json.gz';
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Map<String, dynamic> payloadWithRelease(String release) =>
      samplePayload()..['release'] = release;

  BiographiesRepository repository({Uint8List? asset}) => BiographiesRepository(
    updatedPathProvider: () async => updatedPath,
    loadAsset: (key) async {
      expect(key, BiographiesRepository.bundledAssetKey);
      if (asset == null) throw StateError('no asset');
      return ByteData.sublistView(asset);
    },
  );

  test('matches exact catalog names and IDs, with an offline fallback', () async {
    final payload = samplePayload();
    final id = (payload['entries'] as List).first['id'] as String;
    final bundledLinks = jsonEncode({
      'version': 1,
      'authors': {'מחבר א': id, 'מחבר ב': 'missing'},
    });
    final linksFile = File(
      '${tempDir.path}${Platform.pathSeparator}${AuthorBiographyLinks.fileName}',
    );
    await linksFile.writeAsString('corrupt');
    final repo = BiographiesRepository(
      updatedPathProvider: () async => updatedPath,
      loadAsset: (key) async => ByteData.sublistView(
        key == AuthorBiographyLinks.assetKey
            ? utf8.encode(bundledLinks)
            : encodeBundle(payload),
      ),
    );
    final found = await repo.forCatalogAuthors(['מחבר א', 'מחבר ב', 'מחבר']);
    expect(found.keys, ['מחבר א']);
    expect(found['מחבר א']?.id, id);

    await linksFile.writeAsString('{"version":1,"authors":{}}');
    repo.invalidateAuthorLinks();
    expect(await repo.forCatalogAuthors(['מחבר א']), isEmpty);
  });

  group('a copy installed from a drive and the bundled copy', () {
    final payload = samplePayload();
    final id = (payload['entries'] as List).first['id'] as String;
    String links(String author) => jsonEncode({
      'version': 1,
      'authors': {author: id},
    });

    Future<Set<String>> shown({
      required String bundled,
      required String? markerBundle,
      String? markerContent,
      String newerRecord = '',
    }) async {
      final dir = tempDir.path;
      final sep = Platform.pathSeparator;
      final drive = links('מהכונן');
      await File('$dir$sep${AuthorBiographyLinks.fileName}').writeAsString(
        drive,
      );
      await File(
        '$dir$sep${AuthorBiographyLinks.markerFileName}',
      ).writeAsString(
        newerRecord +
            AuthorBiographyLinks.encodeMarker(
              'v1',
              markerBundle,
              markerContent ?? sha256.convert(utf8.encode(drive)).toString(),
            ),
      );
      final repo = BiographiesRepository(
        updatedPathProvider: () async => updatedPath,
        loadAsset: (key) async => ByteData.sublistView(
          key == AuthorBiographyLinks.assetKey
              ? utf8.encode(bundled)
              : encodeBundle(payload),
        ),
      );
      return (await repo.forCatalogAuthors(['מהכונן', 'מהחבילה'])).keys.toSet();
    }

    test(
      'the bundle it was proven newer than: the drive copy is shown',
      () async {
        final bundled = links('מהחבילה');
        final sha = sha256.convert(utf8.encode(bundled)).toString();

        expect(await shown(bundled: bundled, markerBundle: sha), {'מהכונן'});
      },
    );

    test('a marker of other content (interrupted install): the bundle is '
        'shown', () async {
      final bundled = links('מהחבילה');
      final sha = sha256.convert(utf8.encode(bundled)).toString();

      expect(
        await shown(bundled: bundled, markerBundle: sha, markerContent: 'a'),
        {'מהחבילה'},
      );
    });

    test(
      'interrupted before replacing it: the installed copy stays shown',
      () async {
        final bundled = links('מהחבילה');
        final sha = sha256.convert(utf8.encode(bundled)).toString();

        expect(
          await shown(
            bundled: bundled,
            markerBundle: sha,
            newerRecord: AuthorBiographyLinks.encodeMarker('v2', sha, 'b' * 64),
          ),
          {'מהכונן'},
        );
      },
    );

    test(
      'a bundle that changed since (app update): the bundle is shown',
      () async {
        expect(
          await shown(bundled: links('מהחבילה'), markerBundle: 'a' * 64),
          {'מהחבילה'},
        );
      },
    );
  });

  group('the author mapping is read once until it is replaced', () {
    final payload = samplePayload();
    final id = (payload['entries'] as List).first['id'] as String;
    String links(String author) => jsonEncode({
      'version': 1,
      'authors': {author: id},
    });
    late File linksFile;
    late File marker;
    var assetLoads = 0;

    BiographiesRepository linksRepository(String bundled) {
      assetLoads = 0;
      return BiographiesRepository(
        updatedPathProvider: () async => updatedPath,
        loadAsset: (key) async {
          if (key == AuthorBiographyLinks.assetKey) assetLoads++;
          return ByteData.sublistView(
            key == AuthorBiographyLinks.assetKey
                ? utf8.encode(bundled)
                : encodeBundle(payload),
          );
        },
      );
    }

    setUp(() {
      final dir = tempDir.path;
      linksFile = File(
        '$dir${Platform.pathSeparator}${AuthorBiographyLinks.fileName}',
      );
      marker = File(
        '$dir${Platform.pathSeparator}${AuthorBiographyLinks.markerFileName}',
      );
    });

    test('a marked drive copy is verified against the bundle once', () async {
      final bundled = links('מהחבילה');
      final drive = links('מהכונן');
      await linksFile.writeAsString(drive);
      await marker.writeAsString(
        AuthorBiographyLinks.encodeMarker(
          'v1',
          sha256.convert(utf8.encode(bundled)).toString(),
          sha256.convert(utf8.encode(drive)).toString(),
        ),
      );
      final repo = linksRepository(bundled);

      expect((await repo.forCatalogAuthors(['מהכונן'])).keys, ['מהכונן']);
      expect((await repo.forCatalogAuthors(['מהכונן'])).keys, ['מהכונן']);
      expect(assetLoads, 1);

      await linksFile.writeAsString(links('חדש'));
      repo.invalidateAuthorLinks();
      expect(await repo.forCatalogAuthors(['מהכונן']), isEmpty);
    });

    test('a copy over the size limit is ignored for the bundle', () async {
      final drive = links('מהכונן');
      await linksFile.writeAsString(
        drive.padRight(AuthorBiographyLinks.maxBytes + 1),
      );
      final repo = linksRepository(links('מהחבילה'));

      expect(
        (await repo.forCatalogAuthors(['מהכונן', 'מהחבילה'])).keys,
        ['מהחבילה'],
      );
    });
  });

  test('an outdated read that fails cannot evict the new release', () async {
    final started = Completer<void>();
    final stale = Completer<ByteData>();
    final repo = BiographiesRepository(
      updatedPathProvider: () async => updatedPath,
      loadAsset: (_) {
        started.complete();
        return stale.future;
      },
    );
    final oldRead = repo.loadBundle();
    await started.future;
    await File(updatedPath)
        .writeAsBytes(encodeBundle(payloadWithRelease('new')));
    repo.invalidateBundle();
    final newRead = repo.loadBundle();
    final newBundle = await newRead;
    stale.completeError(StateError('old asset unavailable'));
    expect(await oldRead, same(newBundle));
    expect(repo.loadBundle(), same(newRead));
  });

  test('prefers the downloaded copy', () async {
    await File(updatedPath)
        .writeAsBytes(encodeBundle(payloadWithRelease('new')));
    final bundle = await repository(
      asset: encodeBundle(payloadWithRelease('packed')),
    ).loadBundle();
    expect(bundle.release, 'new');
  });

  test(
    'falls back to the packed copy when the download is unreadable',
    () async {
      await File(updatedPath).writeAsBytes([1, 2, 3]);
      final bundle = await repository(
        asset: encodeBundle(payloadWithRelease('packed')),
      ).loadBundle();
      expect(bundle.release, 'packed');
    },
  );

  test('throws when no copy exists, and retries on the next call', () async {
    final repo = repository();
    await expectLater(repo.loadAll(), throwsStateError);

    await File(
      updatedPath,
    ).writeAsBytes(encodeBundle(payloadWithRelease('new')));
    expect((await repo.loadAll()).length, 2);
  });
}
