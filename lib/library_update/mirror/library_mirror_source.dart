import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/library_update/changes_notes/library_changes_notes.dart';
import 'package:otzaria/library_update/repository/library_update_source.dart';
import 'package:otzaria/library_update/repository/library_update_repository.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:otzaria/semantic_search/repository/semantic_mirror_source.dart';
import 'package:otzaria/semantic_search/repository/semantic_mirror_vectors.dart';
import 'package:seforim_library_updater/seforim_library_updater.dart'
    show GithubLibraryReleaseClient, OfflineLibraryUpdateDiscovery;

import 'library_mirror.dart';
import 'library_mirror_companions.dart';
import 'mirror_read_monitor.dart';
import 'mirror_semantic_vectors.dart';
import 'library_mirror_http_client.dart';
import 'library_mirror_patch_downloader.dart';

/// מקור עדכון מהכונן: כל קריאה עוברת ב-[MirrorReadClient] אחד, וה-patches
/// מחולצים ישירות מהכונן; ביטול לפני כתיבת ה-DB אינו משאיר דבר.
LibraryUpdateSource libraryMirrorUpdateSource(
  LibraryMirror mirror, {
  LibraryChangesNotes? notes,
  @visibleForTesting MirrorReadMonitor? readMonitor,
  @visibleForTesting
  MirrorSemanticVectors Function(http.Client reads, MirrorReadMonitor monitor)?
  semanticVectors,
}) {
  final client = LibraryMirrorHttpClient(mirror);
  final monitor = readMonitor ?? MirrorReadMonitor();
  final reads = MirrorReadClient(client, monitor);
  return LibraryUpdateSource(
    library: LibraryUpdateRepository(
      plans: MirrorLibraryUpdatePlans(
        OfflineLibraryUpdateDiscovery(
          client: GithubLibraryReleaseClient(httpClient: reads),
          supportedDbSchemaVersion: DatabaseConstants.readableDbSchemaVersion,
        ),
      ),
      downloader: LibraryMirrorPatchDownloader(
        mirror: mirror,
        httpClient: reads,
      ),
      pipeline: LibraryUpdatePipeline.overlapped,
      fullDbSizeProbe: (asset) =>
          LibraryUpdateRepository.probeReleaseDbSize(asset, client: reads),
    ),
    companions: libraryMirrorCompanionAssets(
      client,
      monitor: monitor,
      semanticVectors:
          semanticVectors ??
          (reads, monitor) => SemanticSearchMirrorVectors(
            SemanticMirrorSource.viaClient(mirror, reads, monitor),
          ),
    ),
    fetchChangesNotes: (tags, {isCancelled}) async {
      monitor
        ..clear()
        ..watchCancellation(isCancelled);
      try {
        await (notes ?? LibraryChangesNotes.instance).fetchThrough(
          tags,
          () => reads,
        );
        await monitor.settled();
      } finally {
        monitor.watchCancellation(null);
      }
      final failure = monitor.take();
      if (failure != null) throw CompanionSourceUnreadable(failure);
    },
    pendingSourceReads: monitor.pendingSourceReads,
    fromNetwork: false,
  );
}
