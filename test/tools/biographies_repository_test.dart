import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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
    expect(await repo.forCatalogAuthors(['מחבר א']), isEmpty);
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
    'display-only records use exact names without loading biographies',
    () async {
      final requestedAssets = <String>[];
      final repo = BiographiesRepository(
        updatedPathProvider: () async => updatedPath,
        loadAsset: (key) async {
          requestedAssets.add(key);
          if (key != AuthorBiographyLinks.assetKey) {
            throw StateError('no bundle');
          }
          return ByteData.sublistView(
            utf8.encode(
              jsonEncode({
                'version': 1,
                'authors': <String, String>{},
                'displayDetails': {
                  'רמב"ם': {
                    'fullName': 'רבנו משה בן מימון [הרמב"ם] זצ"ל',
                    'years': 'ד׳תתצ״ח–ד׳תתקס״ה',
                    'sourceKey': 'בן מימון משה',
                  },
                },
              }),
            ),
          );
        },
      );
      final found = await repo.detailsForCatalogAuthors([
        'רמב״ם',
        'רמב',
        'בן מימון משה',
        'רמב"ם',
      ]);
      expect(found, hasLength(1));
      expect(found.single.catalogName, 'רמב"ם');
      expect(found.single.biography, isNull);
      expect(found.single.display?.years, 'ד׳תתצ״ח–ד׳תתקס״ה');
      expect(requestedAssets, [AuthorBiographyLinks.assetKey]);
    },
  );

  test(
    'display records preserve biography IDs and prefer the enriched alias',
    () async {
      final payload = samplePayload();
      final firstId = (payload['entries'] as List).first['id'] as String;
      final secondId = (payload['entries'] as List)[1]['id'] as String;
      final map = {
        'version': 1,
        'authors': {'קצר': firstId, 'מלא': firstId, 'אחר': secondId},
        'displayDetails': {
          'מלא': {'fullName': 'אותו שם מוצג', 'sourceKey': 'person-a'},
          'אחר': {'fullName': 'אותו שם מוצג', 'sourceKey': 'person-b'},
        },
      };
      final repo = BiographiesRepository(
        updatedPathProvider: () async => updatedPath,
        loadAsset: (key) async => ByteData.sublistView(
          key == AuthorBiographyLinks.assetKey
              ? utf8.encode(jsonEncode(map))
              : encodeBundle(payload),
        ),
      );
      final authors = await repo.detailsForCatalogAuthors([
        'קצר',
        'מלא',
        'אחר',
      ]);
      expect(authors, hasLength(2));
      expect(authors.map((author) => author.biography!.id), [
        firstId,
        secondId,
      ]);
      expect(authors.first.catalogName, 'מלא');
      expect(authors.map((author) => author.display!.sourceKey), [
        'person-a',
        'person-b',
      ]);
      expect((await repo.forCatalogAuthors(['קצר', 'מלא', 'אחר'])).keys, [
        'קצר',
        'מלא',
        'אחר',
      ]);
    },
  );

  test(
    'a missing biography bundle leaves display data and can recover later',
    () async {
      final payload = samplePayload();
      final id = (payload['entries'] as List).first['id'] as String;
      final mappingFile = File(
        '${tempDir.path}/${AuthorBiographyLinks.fileName}',
      );
      await mappingFile.writeAsString(
        jsonEncode({
          'version': 1,
          'authors': {'מחבר': id},
          'displayDetails': {
            'מחבר': {'fullName': 'מחבר מלא', 'sourceKey': 'person'},
          },
        }),
      );
      final repo = repository();
      var authors = await repo.detailsForCatalogAuthors(['מחבר']);
      expect(authors.single.fullName, 'מחבר מלא');
      expect(authors.single.biography, isNull);

      await File(updatedPath).writeAsBytes(encodeBundle(payload));
      authors = await repo.detailsForCatalogAuthors(['מחבר']);
      expect(authors.single.fullName, 'מחבר מלא');
      expect(authors.single.biography?.id, id);
    },
  );

  test(
    'malformed optional details preserve the original biography display',
    () async {
      final payload = samplePayload();
      final first = (payload['entries'] as List).first as Map;
      final repo = BiographiesRepository(
        updatedPathProvider: () async => updatedPath,
        loadAsset: (key) async => ByteData.sublistView(
          key == AuthorBiographyLinks.assetKey
              ? utf8.encode(
                  jsonEncode({
                    'version': 1,
                    'authors': {'מחבר': first['id']},
                    'displayDetails': {
                      'מחבר': {'fullName': 'incomplete'},
                    },
                  }),
                )
              : encodeBundle(payload),
        ),
      );
      final authors = await repo.detailsForCatalogAuthors(['מחבר']);
      expect(authors.single.biography?.id, first['id']);
      expect(authors.single.fullName, authors.single.biography!.fullName);
      expect(authors.single.display, isNull);
    },
  );

  test(
    'a corrupt downloaded mapping falls back with its optional records',
    () async {
      final file = File('${tempDir.path}/${AuthorBiographyLinks.fileName}');
      await file.writeAsString('broken');
      final repo = BiographiesRepository(
        updatedPathProvider: () async => updatedPath,
        loadAsset: (_) async => ByteData.sublistView(
          utf8.encode(
            jsonEncode({
              'version': 1,
              'authors': <String, String>{},
              'displayDetails': {
                'מחבר': {'fullName': 'מחבר מלא', 'sourceKey': 'person'},
              },
            }),
          ),
        ),
      );
      expect(
        (await repo.detailsForCatalogAuthors(['מחבר'])).single.fullName,
        'מחבר מלא',
      );
      await file.writeAsString('{"version":1,"authors":{}}');
      expect(await repo.detailsForCatalogAuthors(['מחבר']), isEmpty);
    },
  );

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
