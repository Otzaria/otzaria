import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/library_update/repository/library_update_source.dart';
import 'package:otzaria/library_update/repository/library_update_repository.dart';
import 'package:seforim_library_updater/seforim_library_updater.dart'
    show GithubLibraryReleaseClient, OfflineLibraryUpdateDiscovery;

import 'library_mirror.dart';
import 'library_mirror_http_client.dart';
import 'library_mirror_patch_downloader.dart';

/// מקור עדכון מהמראה שבכונן: התכנון לפי המדיניות שבנתה את המראה, וההורדה
/// והאימות כמו בעדכון מהרשת, כשכל בקשה נענית מהכונן. ה-patches נקראים ישירות
/// מהכונן אל המחלץ, והבא מוכן בזמן שהנוכחי מוחל.
LibraryUpdateSource libraryMirrorUpdateSource(LibraryMirror mirror) {
  final client = LibraryMirrorHttpClient(mirror);
  return LibraryUpdateSource(
    library: LibraryUpdateRepository(
      plans: MirrorLibraryUpdatePlans(
        OfflineLibraryUpdateDiscovery(
          client: GithubLibraryReleaseClient(httpClient: client),
          supportedDbSchemaVersion: DatabaseConstants.readableDbSchemaVersion,
        ),
      ),
      downloader: LibraryMirrorPatchDownloader(
        mirror: mirror,
        httpClient: client,
      ),
      pipeline: LibraryUpdatePipeline.overlapped,
      fullDbSizeProbe: (asset) =>
          LibraryUpdateRepository.probeReleaseDbSize(asset, client: client),
    ),
    fromNetwork: false,
  );
}
