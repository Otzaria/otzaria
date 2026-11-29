import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:otzaria/utils/file/native_sha256.dart';

import 'openpgp.dart';
import 'trusted_release_keys.dart';

/// Why a downloaded update was refused. Messages are stable, diagnostic and never contain
/// secrets; [userMessageHe] / [userMessageEn] are what the UI shows.
class ReleaseVerificationException implements Exception {
  ReleaseVerificationException(this.code, this.detail);

  /// Machine readable reason (also used by tests).
  final ReleaseVerificationFailure code;
  final String detail;

  String get userMessageHe => switch (code) {
    ReleaseVerificationFailure.unsigned => 'הגרסה החדשה אינה חתומה כנדרש, ולכן העדכון נעצר. אפשר להוריד ידנית מ-otzaria.org.',
    ReleaseVerificationFailure.badSignature => 'חתימת הגרסה החדשה אינה תקינה, ולכן העדכון נעצר. אל תתקינו את הקובץ שהורד.',
    ReleaseVerificationFailure.untrustedKey =>
      'הגרסה נחתמה במפתח שאוצריא אינה מכירה, ולכן העדכון נעצר.',
    ReleaseVerificationFailure.mismatch =>
      'הקובץ שהורד אינו תואם לרשימה החתומה של הגרסה, ולכן העדכון נעצר.',
    ReleaseVerificationFailure.wrongRelease =>
      'החתימה שייכת לגרסה אחרת, ולכן העדכון נעצר.',
    ReleaseVerificationFailure.network =>
      'לא ניתן היה לאמת את חתימת הגרסה (בעיית רשת). נסו שוב מאוחר יותר.',
  };

  String get userMessageEn => switch (code) {
    ReleaseVerificationFailure.unsigned => 'The new release is not signed as required. The update was stopped; download it manually from otzaria.org.',
    ReleaseVerificationFailure.badSignature => 'The release signature is invalid. The update was stopped; do not install the downloaded file.',
    ReleaseVerificationFailure.untrustedKey => 'The release was signed with a key Otzaria does not know. The update was stopped.',
    ReleaseVerificationFailure.mismatch => 'The downloaded file does not match the signed list of the release. The update was stopped.',
    ReleaseVerificationFailure.wrongRelease =>
      'The signature belongs to a different release. The update was stopped.',
    ReleaseVerificationFailure.network => 'The release signature could not be checked (network problem). Please try again later.',
  };

  @override
  String toString() => 'ReleaseVerificationException(${code.name}): $detail';
}

enum ReleaseVerificationFailure {
  unsigned,
  badSignature,
  untrustedKey,
  mismatch,
  wrongRelease,
  network,
}

/// Fetches a small file. Implementations must enforce [maxBytes].
typedef ReleaseFileFetcher = Future<Uint8List> Function(
  Uri url, {
  required int maxBytes,
});

/// Verifies the files of ONE GitHub release against its signed checksum list.
///
/// 1. `SHA256SUMS` and `otzaria-release-assets.json` must each carry a valid OpenPGP
///    signature from a key whose primary fingerprint is pinned ([pinnedFingerprints]);
/// 2. the signed manifest must name exactly this release ([releaseTag]): signed files of an
///    OLDER release replayed under a newer tag are refused;
/// 3. every downloaded file is hashed (streaming) and must match both signed lists.
///
/// With no pinned key ([enforced] is false) nothing is verifiable and every check is a
/// logged no-op, which is the behaviour before the production key exists.
class ReleaseVerifier {
  ReleaseVerifier({
    required this.releaseTag,
    required List<Map<String, dynamic>> releaseAssets,
    required ReleaseFileFetcher fetch,
    Iterable<String> pinnedFingerprints = kTrustedReleaseKeyFingerprints,
    DateTime Function()? now,
  }) : _assets = {
         for (final a in releaseAssets)
           if (a['name'] is String && a['browser_download_url'] is String)
             a['name'] as String: a,
       },
       // ignore: prefer_initializing_formals
       _fetch = fetch,
       pinnedFingerprints = Set.unmodifiable({
         for (final f in pinnedFingerprints) normalizeFingerprint(f),
       }),
       _now = now ?? (() => DateTime.now().toUtc());

  final String releaseTag;
  final Set<String> pinnedFingerprints;
  final Map<String, Map<String, dynamic>> _assets;
  final ReleaseFileFetcher _fetch;
  final DateTime Function() _now;

  Future<_VerifiedRelease>? _verified;

  bool get enforced => pinnedFingerprints.isNotEmpty;

  /// Verifies the signed lists once before download. Safe to call repeatedly.
  Future<void> verifyRelease() async {
    if (!enforced) return;
    await (_verified ??= _verifyRelease());
  }

  /// A callback for the download code: verifies the file downloaded from [url] under the
  /// asset name that is the last path segment of that URL.
  Future<void> Function(File file) downloadVerifierFor(String url) {
    final name = Uri.parse(url).pathSegments.last;
    return (file) => verifyFile(file, name);
  }

  /// Checks one downloaded [file] that is the release asset [assetName].
  /// Throws [ReleaseVerificationException]; returns normally only for a verified file.
  Future<void> verifyFile(File file, String assetName) async {
    if (!enforced) {
      debugPrint(
        '[Update] release signature verification is not configured; skipping $assetName',
      );
      return;
    }
    final release = await (_verified ??= _verifyRelease());
    final signedHash = release.sums[assetName];
    if (signedHash == null) {
      throw ReleaseVerificationException(
        ReleaseVerificationFailure.mismatch,
        '$assetName is not in the signed SHA256SUMS of $releaseTag',
      );
    }
    final manifested = release.manifestAssets[assetName];
    if (manifested == null || manifested['sha256'] != signedHash) {
      throw ReleaseVerificationException(
        ReleaseVerificationFailure.mismatch,
        '$assetName is not in the signed manifest of $releaseTag or disagrees with SHA256SUMS',
      );
    }
    final size = await file.length();
    if (manifested['size'] != size) {
      throw ReleaseVerificationException(
        ReleaseVerificationFailure.mismatch,
        '$assetName has $size bytes, the signed manifest says ${manifested['size']}',
      );
    }
    final actual = await sha256OfFile(file);
    if (actual != signedHash) {
      throw ReleaseVerificationException(
        ReleaseVerificationFailure.mismatch,
        '$assetName has SHA-256 $actual, the signed list says $signedHash',
      );
    }
  }

  Future<_VerifiedRelease> _verifyRelease() async {
    Future<Uint8List> get(String name, int max) async {
      final asset = _assets[name];
      if (asset == null) {
        throw ReleaseVerificationException(
          ReleaseVerificationFailure.unsigned,
          'release $releaseTag has no $name',
        );
      }
      try {
        return await _fetch(
          Uri.parse(asset['browser_download_url'] as String),
          maxBytes: max,
        );
      } on ReleaseVerificationException {
        rethrow;
      } on Object catch (e) {
        throw ReleaseVerificationException(
          ReleaseVerificationFailure.network,
          'could not download $name: $e',
        );
      }
    }

    return compute(_verifyReleaseFiles, (
      releaseTag: releaseTag,
      pinnedFingerprints: pinnedFingerprints,
      sums: await get(kReleaseSumsAsset, 8 * 1024 * 1024),
      sumsSig: await get(kReleaseSumsSignatureAsset, 64 * 1024),
      keyBytes: await get(kReleaseKeyAsset, 256 * 1024),
      manifest: await get(kReleaseManifestAsset, 8 * 1024 * 1024),
      manifestSig: await get(kReleaseManifestSignatureAsset, 64 * 1024),
      now: _now(),
    ));
  }

  static _VerifiedRelease _verifyReleaseFiles(
    ({
      String releaseTag,
      Set<String> pinnedFingerprints,
      DateTime now,
      Uint8List sums,
      Uint8List sumsSig,
      Uint8List keyBytes,
      Uint8List manifest,
      Uint8List manifestSig,
    })
    files,
  ) {
    final (
      :releaseTag,
      :pinnedFingerprints,
      :now,
      :sums,
      :sumsSig,
      :keyBytes,
      :manifest,
      :manifestSig,
    ) = files;

    final OpenPgpKeyBundle key;
    try {
      key = parsePublicKeyBlock(
        utf8.decode(keyBytes),
        pinnedFingerprints: pinnedFingerprints,
        now: now,
      );
    } on Object catch (e) {
      throw ReleaseVerificationException(
        ReleaseVerificationFailure.untrustedKey,
        'unreadable release key: $e',
      );
    }
    void check(Uint8List data, Uint8List armoredSignature, String what) {
      try {
        key.verifyDetached(
          data: data,
          signature: dearmor(
            utf8.decode(armoredSignature),
            expectedLabel: 'PGP SIGNATURE',
          ),
          now: now,
        );
      } on Object catch (e) {
        throw ReleaseVerificationException(
          ReleaseVerificationFailure.badSignature,
          '$what: $e',
        );
      }
    }

    check(sums, sumsSig, kReleaseSumsAsset);
    check(manifest, manifestSig, kReleaseManifestAsset);

    final Map<String, dynamic> manifestJson;
    final Map<String, Map<String, dynamic>> manifestAssets = {};
    final Map<String, String> parsedSums;
    try {
      manifestJson = jsonDecode(utf8.decode(manifest)) as Map<String, dynamic>;
      final entries = manifestJson['assets'] as List;
      for (final entry in entries) {
        final asset = entry as Map<String, dynamic>;
        final name = asset['name'] as String;
        if (manifestAssets.containsKey(name) ||
            asset['size'] is! int ||
            (asset['size'] as int) < 0 ||
            asset['sha256'] is! String) {
          throw const FormatException('invalid or duplicate manifest asset');
        }
        manifestAssets[name] = asset;
      }
      parsedSums = parseSums(utf8.decode(sums));
    } on ReleaseVerificationException {
      rethrow;
    } on Object catch (e) {
      throw ReleaseVerificationException(
        ReleaseVerificationFailure.badSignature,
        'unreadable signed manifest: $e',
      );
    }
    if (manifestJson['releaseTag'] != releaseTag) {
      throw ReleaseVerificationException(
        ReleaseVerificationFailure.wrongRelease,
        'the signed manifest is for ${manifestJson['releaseTag']}, not $releaseTag',
      );
    }
    return _VerifiedRelease(parsedSums, manifestAssets);
  }
}

class _VerifiedRelease {
  _VerifiedRelease(this.sums, this.manifestAssets);
  final Map<String, String> sums;
  final Map<String, Map<String, dynamic>> manifestAssets;
}

final RegExp _sumsLine = RegExp(r'^([0-9a-f]{64})  ([A-Za-z0-9._+-]+)$');

/// Parses `sha256sum` text. Malformed lines, unsafe names and duplicates are errors.
@visibleForTesting
Map<String, String> parseSums(String text) {
  final result = <String, String>{};
  for (final line in const LineSplitter().convert(text)) {
    final match = _sumsLine.firstMatch(line);
    if (match == null) {
      throw ReleaseVerificationException(
        ReleaseVerificationFailure.badSignature,
        'malformed SHA256SUMS line',
      );
    }
    final name = match.group(2)!;
    if (name == '.' || name == '..' || result.containsKey(name)) {
      throw ReleaseVerificationException(
        ReleaseVerificationFailure.badSignature,
        'unsafe or duplicate name "$name"',
      );
    }
    result[name] = match.group(1)!;
  }
  return result;
}

/// SHA-256 of a file, streamed (release packages are hundreds of megabytes).
Future<String> sha256OfFile(File file) => compute(sha256OfFileFast, file.path);

/// Default fetcher: GET with a hard size limit and a timeout, redirects followed by dart:io.
Future<Uint8List> fetchSmallFile(Uri url, {required int maxBytes}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
  try {
    final request = await client
        .getUrl(url)
        .timeout(const Duration(seconds: 30));
    final response = await request.close().timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw ReleaseVerificationException(
        ReleaseVerificationFailure.network,
        'HTTP ${response.statusCode} for $url',
      );
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(const Duration(seconds: 30))) {
      builder.add(chunk);
      if (builder.length > maxBytes) {
        throw ReleaseVerificationException(
          ReleaseVerificationFailure.badSignature,
          '$url is larger than $maxBytes bytes',
        );
      }
    }
    return builder.takeBytes();
  } finally {
    client.close(force: true);
  }
}
