import 'dart:io';
import 'dart:typed_data';

import 'library_metadata_store.dart';
import 'signature/library_metadata.dart';
import 'signature/library_metadata_discovery.dart';
import 'signature/release_data.dart';
import 'signature/trusted_release_keys.dart';

export 'signature/library_metadata_discovery.dart';

/// The permanent release files the document is bound to. The caller has already obtained them from the
/// release (online) or from the offline folder; they are verified here against the pinned key.
class PermanentReleaseFiles {
  const PermanentReleaseFiles({
    required this.appTag,
    required this.sums,
    required this.sumsSignature,
    required this.sumsKey,
    required this.manifest,
  });
  final String appTag;
  final Uint8List sums;
  final Uint8List sumsSignature;
  final Uint8List sumsKey;
  final Uint8List manifest;
}

/// תוצאה תקפה נמסרת רק לאחר שמירה; בכשל אין להשתמש ברכיבים סמנטיים מרוחקים.
class LibraryMetadataOutcome {
  const LibraryMetadataOutcome.used(LibraryMetadataVerdict this.verdict)
    : fallbackReason = null;
  const LibraryMetadataOutcome.permanentOnly(String this.fallbackReason)
    : verdict = null;

  final LibraryMetadataVerdict? verdict;
  final String? fallbackReason;
  bool get usesPermanentManifestOnly => verdict == null;

  /// Set only for a stale offline copy: show it as "may not be current".
  String? get warning => verdict?.warning;
}

typedef LibraryMetadataFetch = Future<Uint8List?> Function(Uri url);

typedef LibraryMetadataLatestTag = Future<String?> Function({
  required String appTag,
  required String libraryTag,
});

/// אימות ושמירה לכל זוג גרסאות; כשל משאיר זמינים רק רכיבים קבועים מאומתים.
class LibraryMetadataService {
  LibraryMetadataService({
    required this.store,
    this.fetch,
    this.latestTag,
    this.request,
    DateTime Function()? clock,
    this.ledgerBase =
        'https://github.com/$kLibraryMetadataRepository/releases/download/',
    this.pinnedFingerprints = kTrustedReleaseKeyFingerprints,
    this.revokedSubkeys = kRevokedReleaseSigningSubkeys,
    this.minimumSequence = kMinimumLibraryMetadataSequence,
    this.pollInterval = const Duration(minutes: 5),
  }) : _clock = clock ?? DateTime.now;

  final LibraryMetadataStateStore store;

  /// הזרקה לבדיקות; ללא הזרקות השירות משתמש בגילוי והורדה משותפים ל־CLI.
  final LibraryMetadataFetch? fetch;

  /// הגילוי חייב להיות לפי הזוג המבוקש.
  final LibraryMetadataLatestTag? latestTag;
  final LibraryMetadataRequest? request;
  final DateTime Function() _clock;
  final String ledgerBase;
  final List<String> pinnedFingerprints;
  final List<String> revokedSubkeys;
  final int minimumSequence;
  final Duration pollInterval;
  final _fetching = <String, Future<LibraryMetadataBundle?>>{};
  final _cachedBundles = <String, LibraryMetadataBundle>{};
  final _nextPoll = <String, DateTime>{};

  /// Downloads the latest issuance: the latest tag is resolved once and the three files come from that tag,
  /// so an issuance published in between cannot produce a mixed set. The tag is checked against the signed
  /// sequence in [resolve].
  Future<LibraryMetadataBundle?> fetchLatest({
    required String appTag,
    required String libraryTag,
    bool forceRefresh = false,
  }) async {
    if (minimumSequence < 1 || minimumSequence > kMaxLibraryMetadataSequence) {
      return null;
    }
    final scope = libraryMetadataScopeKey(appTag, libraryTag);
    final pending = _fetching[scope];
    if (pending != null) return pending;
    final next = _fetchLatest(
      appTag: appTag,
      libraryTag: libraryTag,
      scope: scope,
      forceRefresh: forceRefresh,
    );
    _fetching[scope] = next;
    try {
      return await next;
    } finally {
      _fetching.remove(scope);
    }
  }

  Future<LibraryMetadataBundle?> _fetchLatest({
    required String appTag,
    required String libraryTag,
    required String scope,
    required bool forceRefresh,
  }) async {
    final download = fetch;
    final resolveTag = latestTag;
    final now = _clock();
    final nextPoll = _nextPoll[scope];
    if (!forceRefresh && nextPoll != null && now.isBefore(nextPoll)) {
      return _cachedBundles[scope];
    }
    _nextPoll[scope] = now.add(pollInterval);
    try {
      if (download == null && resolveTag == null) {
        final bundle = await fetchLibraryMetadataBundle(
          appTag: appTag,
          libraryTag: libraryTag,
          request: request,
          cachedBundle: _cachedBundles[scope],
        );
        if (bundle == null) {
          _cachedBundles.remove(scope);
        } else {
          _cachedBundles[scope] = bundle;
        }
        return bundle;
      }
      if (download == null || resolveTag == null) {
        _cachedBundles.remove(scope);
        return null;
      }
      final tag = await resolveTag(
        appTag: appTag,
        libraryTag: libraryTag,
      ).timeout(kLibraryMetadataNetworkTimeout);
      if (tag == null ||
          libraryMetadataSequenceForTag(tag, appTag, libraryTag) == null) {
        _cachedBundles.remove(scope);
        return null;
      }
      if (_cachedBundles[scope]?.releaseTag == tag) {
        return _cachedBundles[scope];
      }
      _cachedBundles.remove(scope);
      final base = '$ledgerBase$tag/';
      final files = await Future.wait([
        download(Uri.parse('$base$kLibraryMetadataAsset')),
        download(Uri.parse('$base$kLibraryMetadataSignatureAsset')),
        download(Uri.parse('$base$kLibraryMetadataKeyAsset')),
      ]).timeout(kLibraryMetadataNetworkTimeout);
      final [document, signature, key] = files;
      if (document == null || signature == null || key == null) return null;
      if (document.length > kMaxLibraryMetadataBytes ||
          signature.length > kMaxSignatureBytes ||
          key.length > kMaxKeyBlockBytes) {
        return null;
      }
      return _cachedBundles[scope] = LibraryMetadataBundle(
        document: document,
        signature: signature,
        key: key,
        releaseTag: tag,
      );
    } on Object {
      _cachedBundles.remove(scope);
      return null;
    }
  }

  /// [bundle] null means "download it" online and "none available" offline. With [offline] true the result is
  /// authenticity only: never `fresh`, and an expired copy is returned with a warning.
  Future<LibraryMetadataOutcome> resolve(
    PermanentReleaseFiles release, {
    required String libraryTag,
    LibraryMetadataBundle? bundle,
    bool offline = false,
  }) async {
    if (minimumSequence < 0 ||
        minimumSequence > kMaxLibraryMetadataSequence ||
        (!offline && minimumSequence == 0)) {
      return const LibraryMetadataOutcome.permanentOnly('not-configured');
    }
    final issuance =
        bundle ??
        (offline
            ? null
            : await fetchLatest(
                appTag: release.appTag,
                libraryTag: libraryTag,
              ));
    if (issuance == null) {
      return const LibraryMetadataOutcome.permanentOnly('no-document');
    }
    final LibraryMetadataVerdict verdict;
    try {
      verdict = await store.accept(
        release.appTag,
        (stored) => verifyLibraryMetadata(
          document: issuance.document,
          documentSignature: issuance.signature,
          documentKey: issuance.key,
          sums: release.sums,
          sumsSignature: release.sumsSignature,
          sumsKey: release.sumsKey,
          manifest: release.manifest,
          appTag: release.appTag,
          libraryTag: libraryTag,
          pinnedFingerprints: pinnedFingerprints,
          now: _clock(),
          state: stored,
          offline: offline,
          minimumSequence: minimumSequence,
          ledgerTag: issuance.releaseTag,
          revokedSubkeys: revokedSubkeys,
          minimumKeyUpdate: kMinimumReleaseKeyBundleUpdatedSeconds == 0
              ? null
              : DateTime.fromMillisecondsSinceEpoch(
                  kMinimumReleaseKeyBundleUpdatedSeconds * 1000,
                  isUtc: true,
                ),
        ),
        libraryTag: libraryTag,
      );
    } on LibraryMetadataException catch (e) {
      return LibraryMetadataOutcome.permanentOnly(e.code);
    } on FileSystemException {
      return const LibraryMetadataOutcome.permanentOnly('state-unwritable');
    } on StateError {
      return const LibraryMetadataOutcome.permanentOnly('state-unwritable');
    } on FormatException {
      return const LibraryMetadataOutcome.permanentOnly('invalid-state');
    }
    if (verdict.expired) {
      return const LibraryMetadataOutcome.permanentOnly('expired');
    }
    return LibraryMetadataOutcome.used(verdict);
  }
}
