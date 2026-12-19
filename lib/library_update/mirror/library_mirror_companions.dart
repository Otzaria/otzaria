import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/external_catalog/repository/external_catalog_repository.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:otzaria/search/magic_dictionary_downloader.dart';
import 'package:otzaria/tools/biographies/data/biographies_downloader.dart';

import 'mirror_companion_gate.dart';
import 'mirror_read_monitor.dart';
import 'mirror_semantic_vectors.dart';

/// הנלווים מהמראה דרך [mirrorClient] מאחורי [MirrorCompanionGate]; הוקטורים
/// מתעדכנים רק עם [semanticVectors]. [monitor] משותף לקוראים נוספים.
CompanionAssetsService libraryMirrorCompanionAssets(
  http.Client mirrorClient, {
  MirrorReadMonitor? monitor,
  MirrorSemanticVectors Function(http.Client reads, MirrorReadMonitor monitor)?
  semanticVectors,
  ExternalCatalogRepository Function(http.Client client)? catalogRepository,
  MagicDictionaryDownloader Function(http.Client client)? dictionaryFactory,
  BiographiesDownloader Function(
    http.Client client,
    Future<String?> Function() authorLinksTag,
  )?
  biographiesFactory,
  VoidCallback? invalidateExternalBooksCache,
  Duration readTimeout = const Duration(seconds: 60),
}) {
  final reads = monitor ?? MirrorReadMonitor();
  final client = MirrorReadClient(
    mirrorClient,
    reads,
    readTimeout: readTimeout,
  );
  final catalog =
      catalogRepository?.call(client) ??
      ExternalCatalogRepository(httpClient: client);
  final wiring = _MirrorCompanionWiring(
    client: client,
    monitor: reads,
    catalog: catalog,
    dictionaryFactory: dictionaryFactory,
    biographiesFactory: biographiesFactory,
    vectors: semanticVectors?.call(client, reads),
  );
  return CompanionAssetsService(
    clientFactory: () => client,
    catalogRepository: () => catalog,
    dictionaryFactory: wiring.dictionary,
    biographiesFactory: wiring.biographies,
    invalidateExternalBooksCache: invalidateExternalBooksCache,
    itemGate: wiring.gate,
    semanticVectorsFromMirror: wiring.vectors?.update,
  );
}

/// מחבר את המורידים של הנלווים לשער: איך כל פריט נקרא מהכונן ומהמותקן.
class _MirrorCompanionWiring {
  _MirrorCompanionWiring({
    required this.client,
    required MirrorReadMonitor monitor,
    required this.catalog,
    required this._dictionaryFactory,
    required this._biographiesFactory,
    this.vectors,
  }) {
    gate = MirrorCompanionGate(
      monitor: monitor,
      provenOffers: {
        if (vectors != null) CompanionItem.semanticVectors: vectors!.offer,
      },
      catalogReadable: catalog.isInstalledCatalogReadable,
      probes: {
        CompanionItem.dictionary: _dictionaryProbe(),
        CompanionItem.biographies: _biographiesProbe(),
        CompanionItem.authorLinks: _authorLinksProbe(),
      },
    );
  }

  final http.Client client;
  final ExternalCatalogRepository catalog;
  final MagicDictionaryDownloader Function(http.Client client)?
  _dictionaryFactory;
  final BiographiesDownloader Function(
    http.Client client,
    Future<String?> Function() authorLinksTag,
  )?
  _biographiesFactory;
  final MirrorSemanticVectors? vectors;
  late final MirrorCompanionGate gate;

  MagicDictionaryDownloader dictionary() =>
      _dictionaryFactory?.call(client) ??
      MagicDictionaryDownloader(
        client: client,
        aroundReplace:
            TantivyDataProvider.instance.replaceMagicDictionaryDetached,
        mayInstall: () => gate.stillOffered(CompanionItem.dictionary),
      );

  BiographiesDownloader biographies() =>
      _biographiesFactory?.call(client, _authorLinksTag) ??
      BiographiesDownloader(
        client: client,
        mayInstall: () => gate.stillOffered(CompanionItem.biographies),
        authorLinksTag: _authorLinksTag,
      );

  Future<String?> _authorLinksTag() async =>
      gate.offeredTag(CompanionItem.authorLinks);

  Future<T> _withDictionary<T>(
    Future<T> Function(MagicDictionaryDownloader) use,
  ) async {
    final downloader = dictionary();
    try {
      return await use(downloader);
    } finally {
      downloader.dispose();
    }
  }

  Future<T> _withBiographies<T>(
    Future<T> Function(BiographiesDownloader) use,
  ) async {
    final downloader = biographies();
    try {
      return await use(downloader);
    } finally {
      downloader.dispose();
    }
  }

  InstalledCompanion _marked(
    String? raw, [
    Future<String?> Function()? contentDigest,
  ]) {
    final marker = normalizeMarker(raw);
    return marker == null
        ? UnmarkedCompanion(contentDigest ?? () async => null)
        : MarkedCompanion(marker, contentDigest);
  }

  MirrorCompanionProbe _dictionaryProbe() => MirrorCompanionProbe(
    onMirror: () => _withDictionary((d) async {
      final release = await d.fetchLatestRelease();
      return CompanionMarker(tag: release.tag, digest: release.sha256);
    }),
    releases: () => _withDictionary(
      (d) async => [
        for (final r in await d.fetchReleases())
          CompanionMarker(
            tag: r.tag,
            digest: r.sha256,
            assetDigests: r.assetSha256s,
            publishedAt: r.publishedAt,
          ),
      ],
    ),
    installed: () => _withDictionary<InstalledCompanion>((d) async {
      if (!await d.hasUsableFile()) return const AbsentCompanion();
      return _marked(
        await d.installedVersion(),
        () => _withDictionary((x) => x.installedContentSha256()),
      );
    }),
    staged: () => _withDictionary<InstalledCompanion>((d) async {
      final raw = await d.stagedVersion();
      return raw == null ? const AbsentCompanion() : _marked(raw);
    }),
  );

  MirrorCompanionProbe _biographiesProbe() => MirrorCompanionProbe(
    onMirror: () => _withBiographies((b) async {
      final release = await b.fetchLatestRelease();
      return CompanionMarker(tag: release.tag, digest: release.sha256);
    }),
    releases: () => _withBiographies(
      (b) async => [
        for (final r in await b.fetchReleases())
          CompanionMarker(
            tag: r.tag,
            digest: r.sha256,
            publishedAt: r.publishedAt,
          ),
      ],
    ),
    installed: () => _withBiographies<InstalledCompanion>((b) async {
      if (await b.hasUsableFile()) {
        return _marked(
          await b.installedTag(),
          () => _withBiographies((x) => x.installedContentSha256()),
        );
      }
      final bundled = await b.bundledContentSha256();
      return bundled == null
          ? const AbsentCompanion()
          : UnmarkedCompanion(() async => bundled);
    }),
  );

  /// הכותב של המשגר מייצא את הקובץ רק כשהוא בכונן; בלעדיו הפריט אינו מוצע.
  MirrorCompanionProbe _authorLinksProbe() => MirrorCompanionProbe(
    followsItem: CompanionItem.biographies,
    baseline: () => _withBiographies((b) => b.bundledAuthorLinksSha256()),
    followedBaseline: () => _withBiographies((b) => b.bundledContentSha256()),
    onMirror: () => _withBiographies((b) async {
      final sha256 = await b.fetchAuthorLinksSha256();
      if (sha256 == null) throw const CompanionAbsentOnMirror();
      final release = await b.fetchLatestRelease();
      return CompanionMarker(tag: release.tag, digest: sha256);
    }),
    installed: () => _withBiographies<InstalledCompanion>((b) async {
      final sha256 = await b.installedAuthorLinksSha256();
      if (sha256 == null) return const AbsentCompanion();
      return _marked(await b.installedAuthorLinksTag(), () async => sha256);
    }),
  );
}
