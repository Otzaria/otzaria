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

/// Resolves the ledger's current document for the installed release. It runs after an online library
/// update check, never at startup, and never throws: any failure leaves the permanent manifest in charge.
class LibraryMetadataCheck {
  LibraryMetadataCheck({
    required this.createService,
    required this.installedAppTag,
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

  Future<LibraryMetadataOutcome> run() async {
    try {
      final tag = await installedAppTag();
      if (tag == null) {
        return const LibraryMetadataOutcome.permanentOnly('no-installed-tag');
      }
      Future<Uint8List> get(String name, int max) => _fetch(
        Uri.parse('$releaseBase${Uri.encodeComponent(tag)}/$name'),
        max,
      );
      final release = PermanentReleaseFiles(
        appTag: tag,
        sums: await get(kReleaseSumsAsset, kMaxSignedListBytes),
        sumsSignature: await get(
          kReleaseSumsSignatureAsset,
          kMaxSignatureBytes,
        ),
        sumsKey: await get(kReleaseKeyAsset, kMaxKeyBlockBytes),
        manifest: await get(kReleaseManifestAsset, kMaxSignedListBytes),
      );
      return await (await createService()).resolve(release);
    } on Object {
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
LibraryMetadataCheck productionLibraryMetadataCheck() => LibraryMetadataCheck(
  createService: () async => LibraryMetadataService(
    store: LibraryMetadataStateStore(
      File(
        p.join(
          await AppPaths.getDataRootPath(),
          'library_metadata_state.json',
        ),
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
