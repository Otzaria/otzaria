import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/external_catalog/repository/external_catalog_repository.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:otzaria/search/magic_dictionary_downloader.dart';
import 'package:otzaria/tools/biographies/data/biographies_downloader.dart';

import 'library_mirror.dart';
import 'mirror_companion_delivery_store.dart';

/// סימון הגרסה של פריט נלווה במראה: ה-digest של הנכס, ובהיעדרו תג ה-release.
class CompanionMarker {
  const CompanionMarker({required this.tag, this.digest});

  /// פריט שאין לו תג, רק תוכן.
  const CompanionMarker.content(String sha256) : tag = sha256, digest = sha256;

  final String tag;
  final String? digest;

  /// מה נרשם כנמסר.
  String get record => digest ?? tag;

  /// הסימון המותקן יכול להיות תג (התקנות ישנות) או digest, ושניהם זהים.
  bool matches(String? marker) =>
      marker != null &&
      marker.isNotEmpty &&
      (marker == digest || marker == tag);
}

/// איך שער המראה קורא פריט אחד: מה במראה, ומה מותקן.
class MirrorCompanionProbe {
  const MirrorCompanionProbe({required this.onMirror, required this.installed});

  /// זורק כשהפריט אינו במראה או שאי אפשר לקרוא אותו.
  final Future<CompanionMarker> Function() onMirror;

  /// `null` כשהפריט חסר או לא שלם.
  final Future<String?> Function() installed;
}

class _AbsentOnMirror implements Exception {
  const _AbsentOnMirror();
}

/// מונע הורדה אחורה מכונן ישן: פריט מוצע כשהוא חסר או שהמראה שונה גם ממה
/// שמותקן וגם ממה שנמסר ממנו. פריט בלי probe (הקטלוג) תמיד מוצע.
class MirrorCompanionGate implements CompanionItemGate {
  MirrorCompanionGate({
    required this.deliveries,
    required this._probes,
  });

  final MirrorCompanionDeliveryStore deliveries;
  final Map<CompanionItem, MirrorCompanionProbe> _probes;
  final _offered = <CompanionItem, CompanionMarker>{};

  static bool shouldOffer({
    required CompanionMarker mirror,
    required String? installed,
    required Iterable<String> delivered,
  }) =>
      installed == null ||
      !(mirror.matches(installed) || delivered.any(mirror.matches));

  @override
  Future<bool> offers(CompanionItem item) async {
    _offered.remove(item);
    final probe = _probes[item];
    if (probe == null) return true;
    final mirror = await _readMirror(item, probe);
    if (mirror == null) return false;
    final installed = await probe.installed();
    final delivered = await deliveries.read(item);
    final offer = shouldOffer(
      mirror: mirror,
      installed: installed,
      delivered: delivered,
    );
    if (offer) {
      _offered[item] = mirror;
    } else if (mirror.matches(installed) && !delivered.any(mirror.matches)) {
      await _record(item, mirror);
    }
    return offer;
  }

  @override
  Future<void> settle(CompanionItem item) async {
    final mirror = _offered.remove(item);
    if (mirror == null) return;
    final String? installed;
    try {
      installed = await _probes[item]!.installed();
    } on Exception catch (e) {
      debugPrint('[MirrorCompanions] reading installed $item failed: $e');
      return;
    }
    if (mirror.matches(installed)) await _record(item, mirror);
  }

  /// `null` כשהפריט אינו במראה; כשל בקריאת הכונן עצמו נזרק כ-
  /// [CompanionSourceUnreadable].
  Future<CompanionMarker?> _readMirror(
    CompanionItem item,
    MirrorCompanionProbe probe,
  ) async {
    try {
      return await probe.onMirror();
    } on LibraryMirrorException catch (e) {
      throw CompanionSourceUnreadable(e);
    } on FileSystemException catch (e) {
      throw CompanionSourceUnreadable(e);
    } on TypeError catch (e) {
      debugPrint('[MirrorCompanions] $item is malformed on the drive: $e');
      return null;
    } on Exception catch (e) {
      debugPrint('[MirrorCompanions] $item is not on the drive: $e');
      return null;
    }
  }

  Future<void> _record(CompanionItem item, CompanionMarker mirror) async {
    try {
      await deliveries.record(item, mirror.record);
    } on FileSystemException catch (e) {
      debugPrint('[MirrorCompanions] recording $item failed: $e');
    }
  }
}

/// השירות לריצת עדכון מהמראה: כל בקשה עוברת ב-[client] מאחורי
/// [MirrorCompanionGate]. וקטורי החיפוש הסמנטי יורדים מהרשת ואינם כלולים.
CompanionAssetsService libraryMirrorCompanionAssets(
  http.Client client, {
  MirrorCompanionDeliveryStore? deliveries,
  ExternalCatalogRepository Function(http.Client client)? catalogRepository,
  MagicDictionaryDownloader Function(http.Client client)? dictionaryFactory,
  BiographiesDownloader Function(http.Client client)? biographiesFactory,
  VoidCallback? invalidateExternalBooksCache,
}) {
  final catalog =
      catalogRepository?.call(client) ??
      ExternalCatalogRepository(httpClient: client);
  MagicDictionaryDownloader dictionary() =>
      dictionaryFactory?.call(client) ??
      MagicDictionaryDownloader(
        client: client,
        aroundReplace:
            TantivyDataProvider.instance.replaceMagicDictionaryDetached,
      );
  BiographiesDownloader biographies() =>
      biographiesFactory?.call(client) ?? BiographiesDownloader(client: client);

  return CompanionAssetsService(
    clientFactory: () => client,
    catalogRepository: () => catalog,
    dictionaryFactory: dictionary,
    biographiesFactory: biographies,
    invalidateExternalBooksCache: invalidateExternalBooksCache,
    itemGate: MirrorCompanionGate(
      deliveries: deliveries ?? MirrorCompanionDeliveryStore(),
      probes: {
        CompanionItem.dictionary: MirrorCompanionProbe(
          onMirror: () async {
            final downloader = dictionary();
            try {
              final release = await downloader.fetchLatestRelease();
              return CompanionMarker(tag: release.tag, digest: release.sha256);
            } finally {
              downloader.dispose();
            }
          },
          installed: () async {
            final downloader = dictionary();
            try {
              return await downloader.usableInstalledVersion();
            } finally {
              downloader.dispose();
            }
          },
        ),
        CompanionItem.biographies: MirrorCompanionProbe(
          onMirror: () async {
            final downloader = biographies();
            try {
              return CompanionMarker(
                tag: (await downloader.fetchLatestRelease()).tag,
              );
            } finally {
              downloader.dispose();
            }
          },
          installed: () async {
            final downloader = biographies();
            try {
              return await downloader.usableInstalledTag();
            } finally {
              downloader.dispose();
            }
          },
        ),
        CompanionItem.authorLinks: MirrorCompanionProbe(
          onMirror: () async {
            final downloader = biographies();
            try {
              final sha256 = await downloader.fetchAuthorLinksSha256();
              if (sha256 == null) throw const _AbsentOnMirror();
              return CompanionMarker.content(sha256);
            } finally {
              downloader.dispose();
            }
          },
          installed: () async {
            final downloader = biographies();
            try {
              return await downloader.installedAuthorLinksSha256();
            } finally {
              downloader.dispose();
            }
          },
        ),
      },
    ),
  );
}
