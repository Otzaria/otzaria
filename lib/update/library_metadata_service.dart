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
  });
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
  const LibraryMetadataOutcome.used(LibraryMetadataVerdict this.verdict) : fallbackReason = null;
  const LibraryMetadataOutcome.permanentOnly(String this.fallbackReason) : verdict = null;

  final LibraryMetadataVerdict? verdict;
  final String? fallbackReason;
  bool get usesPermanentManifestOnly => verdict == null;

  /// Set only for a stale offline copy: show it as "may not be current".
  String? get warning => verdict?.warning;
}

typedef LibraryMetadataFetch = Future<Uint8List?> Function(Uri url);

/// Verifies the ledger's current document for one permanent release, keeps the per-release client state and never
/// throws for a bad, missing or expired document: those leave the permanent manifest in charge.
class LibraryMetadataService {
  LibraryMetadataService({
    required this.store,
    this.fetch,
    DateTime Function()? clock,
    this.ledgerBase = 'https://github.com/$kLibraryMetadataRepository/releases/latest/download/',
    this.pinnedFingerprints = kTrustedReleaseKeyFingerprints,
    this.revokedSubkeys = kRevokedReleaseSigningSubkeys,
    this.minimumSequence = kMinimumLibraryMetadataSequence,
  }) : _clock = clock ?? DateTime.now;

  final LibraryMetadataStateStore store;

  /// Online download of one asset (null = not available). Null for an offline-only service.
  final LibraryMetadataFetch? fetch;
  final DateTime Function() _clock;
  final String ledgerBase;
  final List<String> pinnedFingerprints;
  final List<String> revokedSubkeys;
  final int minimumSequence;

  /// Downloads the latest issuance. The three assets are separate redirects, so a ledger release published
  /// between them yields a mismatching pair; that fails closed and the next call succeeds.
  Future<LibraryMetadataBundle?> fetchLatest() async {
    final download = fetch;
    if (download == null) return null;
    try {
      final document = await download(Uri.parse('$ledgerBase$kLibraryMetadataAsset'));
      final signature = await download(Uri.parse('$ledgerBase$kLibraryMetadataSignatureAsset'));
      final key = await download(Uri.parse('$ledgerBase$kLibraryMetadataKeyAsset'));
      if (document == null || signature == null || key == null) return null;
      return LibraryMetadataBundle(document: document, signature: signature, key: key);
    } on Object {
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
    final issuance = bundle ?? (offline ? null : await fetchLatest());
    if (issuance == null) {
      return const LibraryMetadataOutcome.permanentOnly('no-document');
    }
    final stored = await store.read(release.appTag);
    final LibraryMetadataVerdict verdict;
    try {
      verdict = verifyLibraryMetadata(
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
        revokedSubkeys: revokedSubkeys,
        minimumKeyUpdate: kMinimumReleaseKeyBundleUpdatedSeconds == 0
            ? null
            : DateTime.fromMillisecondsSinceEpoch(
                kMinimumReleaseKeyBundleUpdatedSeconds * 1000,
                isUtc: true,
              ),
      );
    } on LibraryMetadataException catch (e) {
      return LibraryMetadataOutcome.permanentOnly(e.code);
    }
    if (verdict.expired) return const LibraryMetadataOutcome.permanentOnly('expired');
    final next = verdict.state;
    if (next != null && next != stored) {
      try {
        await store.write(release.appTag, next);
      } on Object {
        // An unwritable state only weakens rollback memory for the next run; the verified document is still valid.
      }
    }
    return LibraryMetadataOutcome.used(verdict);
  }
}
