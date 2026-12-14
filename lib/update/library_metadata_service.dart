import 'dart:io';
import 'dart:typed_data';

import 'package:otzaria/update/library_metadata_store.dart';
import 'package:otzaria/update/signature/library_metadata.dart';
import 'package:otzaria/update/signature/trusted_release_keys.dart';

/// A downloaded (or offline-package) issuance: the document, its detached signature and the key bundle
/// that came with it.
class LibraryMetadataBundle {
  const LibraryMetadataBundle({
    required this.document,
    required this.signature,
    required this.key,
    this.releaseTag,
  });

  /// The ledger release the three files came from; when set it must be `meta-<signed sequence>`.
  final String? releaseTag;
  final Uint8List document;
  final Uint8List signature;
  final Uint8List key;
}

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

/// Result of [LibraryMetadataService.resolve]. [verdict] is non-null only for a document that may be used;
/// otherwise the caller keeps working from the permanent manifest, exactly like a release without ledger
/// entries ([fallbackReason] is for the log, never for the user).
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

/// The tag of the ledger's latest release (`meta-<n>`), or null when unknown.
typedef LibraryMetadataLatestTag = Future<String?> Function();

final RegExp _ledgerTag = RegExp(r'^meta-[1-9][0-9]*$');

/// Reads the latest tag from the redirect of `/releases/latest` (no API quota). Done once per check: every
/// file of the issuance is then downloaded from that one tag.
Future<String?> resolveLatestLedgerTag({
  String repository = kLibraryMetadataRepository,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
  try {
    final request = await client
        .getUrl(Uri.parse('https://github.com/$repository/releases/latest'))
        .timeout(const Duration(seconds: 30));
    request.followRedirects = false;
    final response = await request.close().timeout(const Duration(seconds: 30));
    await response.drain<void>().timeout(const Duration(seconds: 30));
    final location = response.headers.value(HttpHeaders.locationHeader);
    if (location == null) return null;
    final tag = Uri.parse(location).pathSegments.last;
    return _ledgerTag.hasMatch(tag) ? tag : null;
  } on Object {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// Verifies the ledger's current document for one permanent release, keeps the per-release client state and never
/// throws for a bad, missing or expired document: those leave the permanent manifest in charge.
class LibraryMetadataService {
  LibraryMetadataService({
    required this.store,
    this.fetch,
    this.latestTag,
    DateTime Function()? clock,
    this.ledgerBase =
        'https://github.com/$kLibraryMetadataRepository/releases/download/',
    this.pinnedFingerprints = kTrustedReleaseKeyFingerprints,
    this.revokedSubkeys = kRevokedReleaseSigningSubkeys,
    this.minimumSequence = kMinimumLibraryMetadataSequence,
    this.pollInterval = const Duration(minutes: 5),
  }) : _clock = clock ?? DateTime.now;

  final LibraryMetadataStateStore store;

  /// Online download of one asset (null = not available). Null for an offline-only service.
  final LibraryMetadataFetch? fetch;

  /// Resolves the latest ledger tag; null disables the online download.
  final LibraryMetadataLatestTag? latestTag;
  final DateTime Function() _clock;
  final String ledgerBase;
  final List<String> pinnedFingerprints;
  final List<String> revokedSubkeys;
  final int minimumSequence;
  final Duration pollInterval;
  Future<LibraryMetadataBundle?>? _fetching;
  LibraryMetadataBundle? _cachedBundle;
  DateTime? _nextPoll;

  /// Downloads the latest issuance: the latest tag is resolved once and the three files come from that tag,
  /// so an issuance published in between cannot produce a mixed set. The tag is checked against the signed
  /// sequence in [resolve].
  Future<LibraryMetadataBundle?> fetchLatest({
    bool forceRefresh = false,
  }) async {
    if (minimumSequence < 1 || minimumSequence > kMaxLibraryMetadataSequence) {
      return null;
    }
    final pending = _fetching;
    if (pending != null) return pending;
    final next = _fetchLatest(forceRefresh: forceRefresh);
    _fetching = next;
    try {
      return await next;
    } finally {
      _fetching = null;
    }
  }

  Future<LibraryMetadataBundle?> _fetchLatest({
    required bool forceRefresh,
  }) async {
    final download = fetch;
    final resolveTag = latestTag;
    if (download == null || resolveTag == null) return null;
    final now = _clock();
    if (!forceRefresh && _nextPoll != null && now.isBefore(_nextPoll!)) {
      return _cachedBundle;
    }
    _nextPoll = now.add(pollInterval);
    try {
      final tag = await resolveTag();
      if (tag == null || !_ledgerTag.hasMatch(tag)) {
        _cachedBundle = null;
        return null;
      }
      if (_cachedBundle?.releaseTag == tag) return _cachedBundle;
      _cachedBundle = null;
      final base = '$ledgerBase$tag/';
      final files = await Future.wait([
        download(Uri.parse('$base$kLibraryMetadataAsset')),
        download(Uri.parse('$base$kLibraryMetadataSignatureAsset')),
        download(Uri.parse('$base$kLibraryMetadataKeyAsset')),
      ]);
      final [document, signature, key] = files;
      if (document == null || signature == null || key == null) return null;
      return _cachedBundle = LibraryMetadataBundle(
        document: document,
        signature: signature,
        key: key,
        releaseTag: tag,
      );
    } on Object {
      _cachedBundle = null;
      return null;
    }
  }

  /// [bundle] null means "download it" online and "none available" offline. With [offline] true the result is
  /// authenticity only: never `fresh`, and an expired copy is returned with a warning.
  Future<LibraryMetadataOutcome> resolve(
    PermanentReleaseFiles release, {
    LibraryMetadataBundle? bundle,
    bool offline = false,
  }) async {
    if (minimumSequence < 0 ||
        minimumSequence > kMaxLibraryMetadataSequence ||
        (!offline && minimumSequence == 0)) {
      return const LibraryMetadataOutcome.permanentOnly('not-configured');
    }
    final issuance = bundle ?? (offline ? null : await fetchLatest());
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
      );
    } on LibraryMetadataException catch (e) {
      return LibraryMetadataOutcome.permanentOnly(e.code);
    } on FileSystemException {
      return const LibraryMetadataOutcome.permanentOnly('state-unwritable');
    } on StateError {
      return const LibraryMetadataOutcome.permanentOnly('state-unwritable');
    }
    if (verdict.expired) {
      return const LibraryMetadataOutcome.permanentOnly('expired');
    }
    return LibraryMetadataOutcome.used(verdict);
  }
}
