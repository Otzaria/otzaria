import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/semantic_search/models/semantic_availability.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_model_identity.dart';
import 'package:otzaria/semantic_search/models/semantic_model_release.dart';
import 'package:otzaria/semantic_search/models/semantic_vectors_family.dart';
import 'package:otzaria/semantic_search/models/semantic_vectors_release.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_types.dart'
    show SemanticHighlightTarget;

import 'semantic_test_support.dart';

void main() {
  const family = SemanticVectorsFamily.pardesWindows;
  const published = SemanticModelRelease(
    family: family,
    baseUrl: 'https://models.test/pardes',
    graph: SemanticModelFile(
      name: 'model.onnx',
      size: 167030219,
      sha256:
          'c0a9ca9d764ae40ebba313150305702fd82832312ae9e11a7eb449e5a388f090',
    ),
    tokenizer: SemanticModelFile(
      name: 'tokenizer.json',
      size: 3375427,
      sha256:
          'd491690794a1abea341790598b8d55d581c2d33b1e3e282d2666641f1b4e35ac',
    ),
    identity: SemanticModelFile(
      name: 'model.json',
      size: 500,
      sha256:
          '317b75deb75b1158a327934173cf55dab63843002688746e9aa54bd09b383a76',
    ),
    license: SemanticModelFile(
      name: 'LICENSE-AGPL-3.0.txt',
      size: 36318,
      sha256:
          '6fce79142e9d5f34747ea752013fb203f84611552faeca96b78c76de9119dafd',
    ),
    notice: SemanticModelFile(
      name: 'Pardes_NOTICE.txt',
      size: 1995,
      sha256:
          'd69c76d2efd180cf34cc8007fa3e50d50c261f2c0eb009b5da740464ac4c18e1',
    ),
  );
  const releases = {
    SemanticQuantization.int8: published,
    SemanticQuantization.fp32: null,
  };

  test('זהות פרדס המצורפת תואמת בדיוק להורדה; Meivin נשמר כמשפחה נפרדת', () {
    final bytes = File(family.identityAsset).readAsBytesSync();
    final identity = SemanticModelIdentity.parse(utf8.decode(bytes));
    expect(bytes.length, published.identity.size);
    expect(sha256.convert(bytes).toString(), published.identity.sha256);
    expect(identity.familyId, 'otzaria/Pardes-QA491-int8-384');
    expect(identity.embeddingDim, 384);
    expect(identity.tokenizerChecksum, published.tokenizer.sha256);
    expect(identity.queryPackages, hasLength(1));
    expect(identity.packageFor(SemanticQuantization.fp32), isNull);
    expect(
      SemanticModelIdentity.parse(bundledModelJson()).familyId,
      isNot(identity.familyId),
    );
  });

  test('UInt64 גבוה נקרא ללא עיגול גם במודל וגם במניפסט', () {
    final raw = bundledModelJson(family);
    final adjacent = raw.replaceFirst(
      '13334152532150206612',
      '13334152532150206613',
    );
    // jsonDecode לבדו מעגל את שני המספרים לאותו double.
    expect(
      (jsonDecode(raw) as Map)['chunking_identity'],
      (jsonDecode(adjacent) as Map)['chunking_identity'],
    );
    final first = SemanticModelIdentity.parse(raw);
    final second = SemanticModelIdentity.parse(adjacent);
    expect(first.chunkingIdentity, isNot(second.chunkingIdentity));
    expect(
      BigInt.from(first.chunkingIdentity).toUnsigned(64).toString(),
      '13334152532150206612',
    );
    final manifest = '{"identity":{"model":$raw}}';
    expect(
      SemanticVectorsRelease.identityOf(
        jsonDecode(manifest) as Map<String, dynamic>,
        rawJson: manifest,
      ).chunkingIdentity,
      first.chunkingIdentity,
    );
    expect(
      () => SemanticModelIdentity.parse(
        raw.replaceFirst('13334152532150206612', '18446744073709551616'),
      ),
      throwsFormatException,
    );
  });

  group('מעבר אטומי לוקטורים של פרדס', () {
    late Directory root;
    setUp(() {
      root = Directory.systemTemp.createTempSync('compact_pardes_app_');
      installModelFiles(root);
    });
    tearDown(() => root.deleteSync(recursive: true));

    test('פרסום Meivin אינו מפעיל הורדת פרדס או התקנת אינדקס שגוי', () async {
      final backend = FakeBackend()
        ..supportsLongLineWindows = true
        ..vectors = installedV30;
      final locator = FakeLocator(releaseV30());
      final downloads = FakeDownloads();
      final repository = buildRepository(
        root: root,
        backend: backend,
        locator: locator,
        download: downloads.call,
        modelReleases: releases,
        settings: FakeSettingsStore()..dataEnabled = true,
      );
      repository.scheduleVectorsUpdate();
      await repository.pendingJob;
      expect(locator.candidates.single.map((c) => c.family), [family]);
      expect(downloads.urls, isEmpty);
      expect(backend.installRequests, isEmpty);
      expect(backend.vectors.modelFamilyId, kTestModelFamilyId);
      expect(
        repository.availability.phase,
        SemanticAvailabilityPhase.ready,
      );
    });

    test(
      'פרסום תואם מחליף באותה ספרייה, פותח פרדס ולא מוריד גרף פסקאות',
      () async {
        final backend = FakeBackend()
          ..supportsLongLineWindows = true
          ..vectors = installedV30
          ..installedIdentityDigest = '22' * 32;
        final locator = FakeLocator(
          releaseV30(family: family, identityDigest: '22' * 32),
        );
        final downloads = FakeDownloads();
        final repository = buildRepository(
          root: root,
          backend: backend,
          locator: locator,
          download: downloads.call,
          modelReleases: releases,
          settings: FakeSettingsStore()..dataEnabled = true,
        );
        repository.scheduleVectorsUpdate();
        await repository.pendingJob;
        expect(
          backend.installRequests.single.modelIdentityJson,
          bundledModelJson(family),
        );
        expect(backend.vectors.modelFamilyId, 'otzaria/Pardes-QA491-int8-384');
        expect(locator.chainLookups, isEmpty);
        await repository.ensureOpen();
        expect(
          backend.openRequests.single.modelIdentityJson,
          bundledModelJson(family),
        );
        expect(backend.openRequests.single.modelPath, endsWith('model.onnx'));
        final before = downloads.urls.length;
        await repository.passageHighlights('מצות תפילין', [
          SemanticHighlightTarget(filePath: 'id:1', id: BigInt.one),
        ], SemanticCancelHandle());
        expect(downloads.urls.length, before);
        expect(
          downloads.urls.where((url) => url.endsWith('Pardes_NOTICE.txt')),
          hasLength(1),
        );
        expect(
          downloads.urls.where((url) => url.endsWith('document.fp32.onnx')),
          isEmpty,
        );
        repository.scheduleVectorsUpdate();
        await repository.pendingJob;
        expect(backend.installRequests, hasLength(1));
        expect(repository.availability.phase, SemanticAvailabilityPhase.ready);
        await repository.releaseForLibraryMove();
      },
    );
  });
}
