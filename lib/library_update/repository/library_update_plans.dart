import 'package:otzaria/data/constants/database_constants.dart';
import 'package:seforim_library_updater/seforim_library_updater.dart';

/// מגלה את העדכונים הזמינים במקור ומתכנן מהם עדכון לגרסה המקומית.
abstract interface class LibraryUpdatePlans {
  Future<LibraryUpdatePlan> plan({
    required LocalDbVersion local,
    required int? localDbSizeBytes,
    required bool allowPrerelease,
  });
}

/// עדכון מ-GitHub: מסד מלא מוצע רק בגרסה האחרונה.
class NetworkLibraryUpdatePlans implements LibraryUpdatePlans {
  const NetworkLibraryUpdatePlans(
    this.discovery, {
    this.planner = const LibraryUpdatePlanner(
      supportedDbSchemaVersion: DatabaseConstants.readableDbSchemaVersion,
    ),
  });

  final LibraryUpdateDiscovery discovery;
  final LibraryUpdatePlanner planner;

  @override
  Future<LibraryUpdatePlan> plan({
    required LocalDbVersion local,
    required int? localDbSizeBytes,
    required bool allowPrerelease,
  }) async {
    final result = await discovery.discover(allowPrerelease: allowPrerelease);
    return planner.plan(
      localDbSizeBytes: localDbSizeBytes,
      localVersion: local.dbVersion,
      localSchemaVersion: local.schemaVersion,
      hasLocalVersionMeta: local.hasVersionMeta,
      latestVersion: result.latestVersion,
      latestDbSchemaVersion: result.latestDbSchemaVersion,
      edges: result.edges,
      latestFullDbAsset: result.latestFullDbAsset,
      latestReleaseTag: result.latestReleaseTag,
    );
  }
}

/// עדכון ממראה בכונן, לפי המדיניות שבנתה אותו: המראה שומרת מסד מלא גם כשהוא
/// ישן מהגרסה האחרונה, והתוכנית משלימה אותו ב-[LibraryUpdatePlan.followUpDelta].
class MirrorLibraryUpdatePlans implements LibraryUpdatePlans {
  const MirrorLibraryUpdatePlans(
    this.discovery, {
    this.planner = const OfflineLibraryUpdatePlanner(),
  });

  final OfflineLibraryUpdateDiscovery discovery;
  final OfflineLibraryUpdatePlanner planner;

  @override
  Future<LibraryUpdatePlan> plan({
    required LocalDbVersion local,
    required int? localDbSizeBytes,
    required bool allowPrerelease,
  }) async {
    final result = await discovery.discover(allowPrerelease: allowPrerelease);
    return planner.plan(
      localVersion: local.dbVersion,
      hasLocalVersionMeta: local.hasVersionMeta,
      latestVersion: result.latestVersion,
      edges: result.edges,
      latestFullDbAsset: result.latestFullDbAsset,
      fullDbReleaseTag: result.fullDbReleaseTag,
      latestFullDbVersion: result.latestFullDbVersion,
      latestContentTag: result.latestContentTag,
      blockingSchemaVersion: result.blockingSchemaVersion,
      blockingPatchFormatVersion: result.blockingPatchFormatVersion,
    );
  }
}
