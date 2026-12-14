import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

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

/// מאמת נתונים עבור גרסת האפליקציה והספרייה שהצרכן עומד להשתמש בהן.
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
  final _running = <String, Future<LibraryMetadataOutcome>>{};
  Future<LibraryMetadataService>? _service;
  PermanentReleaseFiles? _release;

  Future<LibraryMetadataOutcome> run({
    required String libraryTag,
    bool forceRefresh = false,
  }) async {
    if (!enabled) {
      return const LibraryMetadataOutcome.permanentOnly('disabled');
    }
    if (minimumSequence < 1 || minimumSequence > kMaxLibraryMetadataSequence) {
      return const LibraryMetadataOutcome.permanentOnly('not-configured');
    }
    if (!_releaseTag.hasMatch(libraryTag)) {
      return const LibraryMetadataOutcome.permanentOnly(
        'wrong-library-release',
      );
    }
    final running = _running[libraryTag];
    if (running != null) return running;
    final next = _run(libraryTag: libraryTag, forceRefresh: forceRefresh);
    _running[libraryTag] = next;
    try {
      return await next;
    } finally {
      _running.remove(libraryTag);
    }
  }

  Future<LibraryMetadataOutcome> _run({
    required String libraryTag,
    required bool forceRefresh,
  }) async {
    try {
      final tag = await installedAppTag();
      if (tag == null || !_releaseTag.hasMatch(tag)) {
        return const LibraryMetadataOutcome.permanentOnly('no-installed-tag');
      }
      final service = await (_service ??= createService());
      if (service.minimumSequence < minimumSequence) {
        return const LibraryMetadataOutcome.permanentOnly('not-configured');
      }
      final bundle = await service.fetchLatest(
        appTag: tag,
        libraryTag: libraryTag,
        forceRefresh: forceRefresh,
      );
      if (bundle == null) {
        return const LibraryMetadataOutcome.permanentOnly('no-document');
      }
      // דחייה מוקדמת בלבד: המסמך יאומת לפני שימוש, אחרי הורדת קובצי הגרסה.
      final document = LibraryMetadataDocument.parse(bundle.document);
      if (document.appReleaseTag != tag) {
        return const LibraryMetadataOutcome.permanentOnly('wrong-app-release');
      }
      if (document.libraryReleaseTag != libraryTag) {
        return const LibraryMetadataOutcome.permanentOnly(
          'wrong-library-release',
        );
      }
      Future<Uint8List> get(String name, int max) => _fetch(
        Uri.parse('$releaseBase${Uri.encodeComponent(tag)}/$name'),
        max,
      );
      var release = _release;
      if (forceRefresh || release == null || release.appTag != tag) {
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
      final outcome = await service.resolve(
        release,
        libraryTag: libraryTag,
        bundle: bundle,
      );
      if (!outcome.usesPermanentManifestOnly) _release = release;
      return outcome;
    } on Object {
      _service = null;
      return const LibraryMetadataOutcome.permanentOnly('unavailable');
    }
  }
}

final _releaseTag = RegExp(r'^[A-Za-z0-9._+-]{1,128}$');

/// תג הבנייה המדויק קודם לחותם המקומי, כדי שחבילה ניידת תשמור על זהותה.
Future<String?> installedAppTagFromStamp({
  String compiledTag = const String.fromEnvironment('OTZARIA_RELEASE_TAG'),
  String? operatingSystem,
  String? executable,
  String? architecture,
}) async {
  if (compiledTag.isNotEmpty) {
    return _releaseTag.hasMatch(compiledTag) ? compiledTag : null;
  }
  final platform = operatingSystem ?? Platform.operatingSystem;
  if (!const {'windows', 'linux', 'macos'}.contains(platform)) return null;
  final executableDirectory = p.dirname(
    executable ?? Platform.resolvedExecutable,
  );
  final directory = platform == 'macos'
      ? p.join(p.dirname(executableDirectory), 'Resources')
      : executableDirectory;
  final arch =
      architecture ??
      switch (platform) {
        'macos' => 'universal',
        'linux' => Abi.current() == Abi.linuxArm64 ? 'arm64' : 'x64',
        _ => installedWindowsArchitecture(
          isWindowsOnArm: WindowsArchInfo.isWindowsOnArm,
          isEmulatedOnArm: WindowsArchInfo.isEmulatedOnArm,
        ),
      };
  final tag = readInstalledReleaseTag(
    Directory(directory),
    platform: platform,
    architecture: arch,
  );
  return tag != null && _releaseTag.hasMatch(tag) ? tag : null;
}

/// המצב נשמר בפרופיל המשתמש, משותף למסייעים וגם להתקנות ניידות.
LibraryMetadataCheck productionLibraryMetadataCheck({
  bool enabled = const bool.fromEnvironment('OTZARIA_LIBRARY_METADATA'),
}) => LibraryMetadataCheck(
  enabled: enabled,
  createService: () async => LibraryMetadataService(
    store: LibraryMetadataStateStore(libraryMetadataStateFile()),
  ),
  installedAppTag: installedAppTagFromStamp,
);
