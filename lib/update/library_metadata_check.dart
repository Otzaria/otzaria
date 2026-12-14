import 'dart:io';
import 'dart:typed_data';

import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/plugins/services/windows_arch_info.dart';
import 'package:otzaria/update/differential/differential_update_service.dart';
import 'package:otzaria/update/differential/installed_release.dart';
import 'package:otzaria/update/library_metadata_service.dart';
import 'package:otzaria/update/library_metadata_store.dart';
import 'package:otzaria/update/signature/library_metadata.dart';
import 'package:otzaria/update/signature/release_data.dart';
import 'package:otzaria/update/signature/release_verification.dart';
import 'package:otzaria/update/signature/trusted_release_keys.dart';
import 'package:path/path.dart' as p;

typedef ReleaseAssetFetch = Future<Uint8List> Function(Uri url, int maxBytes);

/// בדיקה מפורשת של ה-ledger. כשל משאיר את המניפסט הקבוע בתוקף.
class LibraryMetadataCheck {
  LibraryMetadataCheck({
    required this.createService,
    required this.installedAppTag,
    this.enabled = false,
    this.minimumSequence = kMinimumLibraryMetadataSequence,
    ReleaseAssetFetch? fetchAsset,
    this.releaseBase =
        'https://github.com/$kReleaseRepository/releases/download/',
  }) : _fetch =
           fetchAsset ?? ((url, max) => fetchSmallFile(url, maxBytes: max));

  /// Built on first use, so no path lookup happens before the check runs.
  final Future<LibraryMetadataService> Function() createService;

  /// The tag of the installed release, or null when it is not known (the check is then skipped).
  final Future<String?> Function() installedAppTag;
  final String releaseBase;
  final ReleaseAssetFetch _fetch;
  final bool enabled;
  final int minimumSequence;
  Future<LibraryMetadataOutcome>? _running;
  Future<LibraryMetadataService>? _service;
  PermanentReleaseFiles? _release;

  Future<LibraryMetadataOutcome> run({bool forceRefresh = false}) async {
    if (!enabled) {
      return const LibraryMetadataOutcome.permanentOnly('disabled');
    }
    if (minimumSequence < 1 || minimumSequence > kMaxLibraryMetadataSequence) {
      return const LibraryMetadataOutcome.permanentOnly('not-configured');
    }
    final running = _running;
    if (running != null) return running;
    final next = _run(forceRefresh: forceRefresh);
    _running = next;
    try {
      return await next;
    } finally {
      _running = null;
    }
  }

  Future<LibraryMetadataOutcome> _run({required bool forceRefresh}) async {
    try {
      final tag = await installedAppTag();
      if (tag == null) {
        return const LibraryMetadataOutcome.permanentOnly('no-installed-tag');
      }
      final service = await (_service ??= createService());
      if (service.minimumSequence < minimumSequence) {
        return const LibraryMetadataOutcome.permanentOnly('not-configured');
      }
      final bundle = await service.fetchLatest(forceRefresh: forceRefresh);
      if (bundle == null) {
        return const LibraryMetadataOutcome.permanentOnly('no-document');
      }
      // דחייה מוקדמת בלבד: המסמך יאומת לפני שימוש, אחרי הורדת קובצי הגרסה.
      if (LibraryMetadataDocument.parse(bundle.document).appReleaseTag != tag) {
        return const LibraryMetadataOutcome.permanentOnly('wrong-app-release');
      }
      Future<Uint8List> get(String name, int max) => _fetch(
        Uri.parse('$releaseBase${Uri.encodeComponent(tag)}/$name'),
        max,
      );
      var release = _release;
      if (release == null || release.appTag != tag) {
        final files = await Future.wait([
          get(kReleaseSumsAsset, kMaxSignedListBytes),
          get(kReleaseSumsSignatureAsset, kMaxSignatureBytes),
          get(kReleaseKeyAsset, kMaxKeyBlockBytes),
          get(kLibraryMetadataPermanentManifestAsset, kMaxSignedListBytes),
        ]);
        release = PermanentReleaseFiles(
          appTag: tag,
          sums: files[0],
          sumsSignature: files[1],
          sumsKey: files[2],
          manifest: files[3],
        );
      }
      final outcome = await service.resolve(release, bundle: bundle);
      if (!outcome.usesPermanentManifestOnly) _release = release;
      return outcome;
    } on Object {
      _service = null;
      return const LibraryMetadataOutcome.permanentOnly('unavailable');
    }
  }
}

/// The installed release tag from the stamp beside the executable; Windows only for now (null elsewhere).
Future<String?> installedAppTagFromStamp() async {
  if (!Platform.isWindows) return null;
  return readInstalledReleaseTag(
    Directory(p.dirname(Platform.resolvedExecutable)),
    platform: 'windows',
    architecture: installedWindowsArchitecture(
      isWindowsOnArm: WindowsArchInfo.isWindowsOnArm,
      isEmulatedOnArm: WindowsArchInfo.isEmulatedOnArm,
    ),
  );
}

/// The production check: state under the data root, downloads from the official repositories.
LibraryMetadataCheck productionLibraryMetadataCheck({
  bool enabled = const bool.fromEnvironment('OTZARIA_LIBRARY_METADATA'),
}) => LibraryMetadataCheck(
  enabled: enabled,
  createService: () async => LibraryMetadataService(
    store: LibraryMetadataStateStore(
      File(
        p.join(await AppPaths.getDataRootPath(), 'library_metadata_state.json'),
      ),
    ),
    latestTag: resolveLatestLedgerTag,
    fetch: (url) async {
      try {
        return await fetchSmallFile(url, maxBytes: kMaxLibraryMetadataBytes);
      } on Object {
        return null;
      }
    },
  ),
  installedAppTag: installedAppTagFromStamp,
);
