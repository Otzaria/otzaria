/// Pure-Dart (no Flutter, no network) core of the release verification: the strict parsers of
/// `SHA256SUMS` and `otzaria-release-assets.json`, and the check that ties a detached OpenPGP
/// signature, a pinned key, the release identity and the two lists together.
///
/// Shared by the in-app updater (`release_verification.dart`) and the standalone command-line
/// verifier that ships with the download assistants (`tool/verify/otzaria_verify.dart`), so
/// both accept and refuse exactly the same files. Keep this file free of Flutter imports: the
/// command-line verifier is compiled with the plain Dart SDK.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'openpgp.dart';

/// The only project and repository a manifest may describe. A signed manifest of another
/// project (or a fork) is a valid signature over the wrong thing and is refused.
const String kReleaseProject = 'Otzaria';
const String kReleaseRepository = 'Otzaria/otzaria';

/// Hard limits: a signed list is small; anything larger is an attack or a bug.
const int kMaxSignedListBytes = 8 * 1024 * 1024;
const int kMaxSignatureBytes = 64 * 1024;
const int kMaxKeyBlockBytes = 256 * 1024;
const int kMaxReleaseAssets = 20000;
const int kMaxAssetNameLength = 255;

/// Why a downloaded update was refused. Messages are stable, diagnostic and never contain
/// secrets; [userMessageHe] / [userMessageEn] are what the UI shows.
class ReleaseVerificationException implements Exception {
  ReleaseVerificationException(this.code, this.detail);

  /// Machine readable reason (also used by tests and the command-line verifier).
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
      'החתימה שייכת לגרסה או למוצר אחר, ולכן העדכון נעצר.',
    ReleaseVerificationFailure.network =>
      'לא ניתן היה לאמת את חתימת הגרסה (בעיית רשת). נסו שוב מאוחר יותר.',
    ReleaseVerificationFailure.malformed => 'רשימת הקבצים החתומה של הגרסה פגומה או אינה בפורמט המוכר, ולכן העדכון נעצר.',
    ReleaseVerificationFailure.rollback =>
      'הגרסה המוצעת אינה חדשה מהגרסה המותקנת, ולכן העדכון נעצר.',
  };

  String get userMessageEn => switch (code) {
    ReleaseVerificationFailure.unsigned => 'The new release is not signed as required. The update was stopped; download it manually from otzaria.org.',
    ReleaseVerificationFailure.badSignature => 'The release signature is invalid. The update was stopped; do not install the downloaded file.',
    ReleaseVerificationFailure.untrustedKey => 'The release was signed with a key Otzaria does not know. The update was stopped.',
    ReleaseVerificationFailure.mismatch => 'The downloaded file does not match the signed list of the release. The update was stopped.',
    ReleaseVerificationFailure.wrongRelease => 'The signature belongs to a different release or product. The update was stopped.',
    ReleaseVerificationFailure.network => 'The release signature could not be checked (network problem). Please try again later.',
    ReleaseVerificationFailure.malformed => 'The signed file list of the release is damaged or in an unknown format. The update was stopped.',
    ReleaseVerificationFailure.rollback => 'The offered release is not newer than the installed one. The update was stopped.',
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
  malformed,
  rollback,
}

Never _fail(ReleaseVerificationFailure code, String detail) =>
    throw ReleaseVerificationException(code, detail);

// --- names and digests -----------------------------------------------------------------

/// Release asset names are plain ASCII: no separators, no spaces, no Unicode look-alikes,
/// so there is nothing to normalise and nothing that can escape a directory.
final RegExp _safeName = RegExp(r'^[A-Za-z0-9._+-]+$');
final RegExp _sha256Hex = RegExp(r'^[0-9a-f]{64}$');
final RegExp _safeTag = RegExp(r'^[A-Za-z0-9._+-]{1,128}$');

/// Whether [name] may be used as a release asset name at all.
bool isSafeAssetName(String name) =>
    name.isNotEmpty &&
    name.length <= kMaxAssetNameLength &&
    name != '.' &&
    name != '..' &&
    _safeName.hasMatch(name);

bool isSha256Hex(String value) => _sha256Hex.hasMatch(value);

// --- SHA256SUMS ------------------------------------------------------------------------

final RegExp _sumsLine = RegExp(r'^([0-9a-f]{64})  ([A-Za-z0-9._+-]+)$');

/// Parses `sha256sum` text. Malformed lines, unsafe names, duplicates (also differing only in
/// letter case: two files that collide on Windows and macOS), CR characters, a missing final
/// newline and oversized input are all errors.
@visibleForTesting
Map<String, String> parseSums(String text) {
  if (text.length > kMaxSignedListBytes) {
    _fail(ReleaseVerificationFailure.malformed, 'SHA256SUMS is too large');
  }
  if (text.contains('\r') || text.contains('\u0000')) {
    _fail(
      ReleaseVerificationFailure.malformed,
      'SHA256SUMS must use LF line endings and no NUL',
    );
  }
  if (text.isNotEmpty && !text.endsWith('\n')) {
    _fail(
      ReleaseVerificationFailure.malformed,
      'SHA256SUMS does not end with a newline',
    );
  }
  final result = <String, String>{};
  final lowered = <String>{};
  for (final line in const LineSplitter().convert(text)) {
    final match = _sumsLine.firstMatch(line);
    if (match == null) {
      _fail(ReleaseVerificationFailure.malformed, 'malformed SHA256SUMS line');
    }
    final name = match.group(2)!;
    if (!isSafeAssetName(name)) {
      _fail(ReleaseVerificationFailure.malformed, 'unsafe name "$name"');
    }
    if (result.containsKey(name) || !lowered.add(name.toLowerCase())) {
      _fail(
        ReleaseVerificationFailure.malformed,
        'duplicate name "$name" in SHA256SUMS',
      );
    }
    if (result.length >= kMaxReleaseAssets) {
      _fail(
        ReleaseVerificationFailure.malformed,
        'SHA256SUMS has too many lines',
      );
    }
    result[name] = match.group(1)!;
  }
  if (result.isEmpty) {
    _fail(ReleaseVerificationFailure.malformed, 'SHA256SUMS is empty');
  }
  return result;
}

// --- otzaria-release-assets.json ---------------------------------------------------------

/// One file of the signed assets manifest.
class SignedAsset {
  const SignedAsset({
    required this.name,
    required this.sha256,
    required this.size,
    this.platform,
    this.architecture,
    this.kind,
  });

  final String name;
  final String sha256;
  final int size;

  /// `windows` / `linux` / `macos` / `android` / `shared`, as classified when signing.
  final String? platform;

  /// `x64` / `arm64` / `universal` / `any`.
  final String? architecture;
  final String? kind;
}

/// The signed assets manifest after schema validation.
class SignedReleaseManifest {
  const SignedReleaseManifest({
    required this.releaseTag,
    required this.repository,
    required this.assets,
  });

  final String releaseTag;
  final String repository;
  final Map<String, SignedAsset> assets;

  /// Strict parser. Required: schemaVersion 1, project "Otzaria", [expectedRepository], a safe
  /// releaseTag, and a non-empty list of assets, each with a safe unique name, a lowercase
  /// SHA-256 and a non-negative integer size. Wrong types, duplicates (also case-insensitive),
  /// unsafe names and oversized input are [ReleaseVerificationFailure.malformed]; a manifest of
  /// another product or repository is [ReleaseVerificationFailure.wrongRelease].
  factory SignedReleaseManifest.parse(
    Uint8List bytes, {
    String expectedRepository = kReleaseRepository,
  }) {
    if (bytes.length > kMaxSignedListBytes) {
      _fail(ReleaseVerificationFailure.malformed, 'the manifest is too large');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } on Object catch (e) {
      _fail(ReleaseVerificationFailure.malformed, 'unreadable manifest: $e');
    }
    if (decoded is! Map<String, dynamic>) {
      _fail(
        ReleaseVerificationFailure.malformed,
        'the manifest is not an object',
      );
    }
    if (decoded['schemaVersion'] != 1) {
      _fail(
        ReleaseVerificationFailure.malformed,
        'unsupported manifest schemaVersion ${decoded['schemaVersion']}',
      );
    }
    final project = decoded['project'];
    if (project is! String) {
      _fail(
        ReleaseVerificationFailure.malformed,
        'the manifest has no project',
      );
    }
    if (project != kReleaseProject) {
      _fail(
        ReleaseVerificationFailure.wrongRelease,
        'the manifest belongs to project "$project", not "$kReleaseProject"',
      );
    }
    final repository = decoded['repository'];
    if (repository is! String) {
      _fail(
        ReleaseVerificationFailure.malformed,
        'the manifest has no repository',
      );
    }
    if (repository != expectedRepository) {
      _fail(
        ReleaseVerificationFailure.wrongRelease,
        'the manifest belongs to repository "$repository", not "$expectedRepository"',
      );
    }
    final tag = decoded['releaseTag'];
    if (tag is! String || !_safeTag.hasMatch(tag)) {
      _fail(
        ReleaseVerificationFailure.malformed,
        'the manifest has no valid releaseTag',
      );
    }
    final list = decoded['assets'];
    if (list is! List || list.isEmpty || list.length > kMaxReleaseAssets) {
      _fail(
        ReleaseVerificationFailure.malformed,
        'the manifest has no valid assets list',
      );
    }
    String? optional(Map<String, dynamic> entry, String key) {
      final value = entry[key];
      if (value == null) return null;
      if (value is! String || value.length > 64) {
        _fail(
          ReleaseVerificationFailure.malformed,
          'asset "${entry['name']}": $key must be a short string',
        );
      }
      return value;
    }

    final assets = <String, SignedAsset>{};
    final lowered = <String>{};
    for (final entry in list) {
      if (entry is! Map<String, dynamic>) {
        _fail(
          ReleaseVerificationFailure.malformed,
          'an asset is not an object',
        );
      }
      final name = entry['name'];
      if (name is! String || !isSafeAssetName(name)) {
        _fail(
          ReleaseVerificationFailure.malformed,
          'unsafe asset name "$name"',
        );
      }
      if (assets.containsKey(name) || !lowered.add(name.toLowerCase())) {
        _fail(
          ReleaseVerificationFailure.malformed,
          'duplicate asset name "$name"',
        );
      }
      final sha = entry['sha256'];
      if (sha is! String || !_sha256Hex.hasMatch(sha)) {
        _fail(
          ReleaseVerificationFailure.malformed,
          'asset "$name": sha256 must be 64 lowercase hex digits',
        );
      }
      final size = entry['size'];
      if (size is! int || size < 0) {
        _fail(
          ReleaseVerificationFailure.malformed,
          'asset "$name": size must be a non-negative integer',
        );
      }
      assets[name] = SignedAsset(
        name: name,
        sha256: sha,
        size: size,
        platform: optional(entry, 'platform'),
        architecture: optional(entry, 'architecture'),
        kind: optional(entry, 'kind'),
      );
    }
    return SignedReleaseManifest(
      releaseTag: tag,
      repository: repository,
      assets: assets,
    );
  }
}

// --- release versions (rollback protection) ---------------------------------------------

/// A release tag as numbers: `0.10.3+143` and `v0.9.98.3` are comparable. Anything else is
/// not a version and is never newer than anything.
class ReleaseVersion implements Comparable<ReleaseVersion> {
  const ReleaseVersion._(this.core, this.build);

  final List<int> core; // always 4 numbers
  final int build;

  static final RegExp _pattern = RegExp(
    r'^v?(\d{1,9})\.(\d{1,9})(?:\.(\d{1,9}))?(?:\.(\d{1,9}))?(?:\+(\d{1,9}))?$',
  );

  static ReleaseVersion? tryParse(String tag) {
    final m = _pattern.firstMatch(tag.trim());
    if (m == null) return null;
    int g(int i) => m.group(i) == null ? 0 : int.parse(m.group(i)!);
    return ReleaseVersion._([g(1), g(2), g(3), g(4)], g(5));
  }

  @override
  int compareTo(ReleaseVersion other) {
    for (var i = 0; i < 4; i++) {
      final c = core[i].compareTo(other.core[i]);
      if (c != 0) return c;
    }
    return build.compareTo(other.build);
  }

  @override
  String toString() => '${core.join('.')}+$build';
}

// --- the signed release ---------------------------------------------------------------

/// What a verified release says about a file.
class VerifiedFile {
  const VerifiedFile({
    required this.name,
    required this.sha256,
    required this.size,
  });
  final String name;
  final String sha256;
  final int size;
}

/// SHA256SUMS and the assets manifest of ONE release, signature-checked, identity-checked and
/// cross-checked against each other.
class SignedRelease {
  SignedRelease({
    required this.releaseTag,
    required this.sums,
    required this.manifest,
    required this.signerFingerprint,
  });

  final String releaseTag;
  final Map<String, String> sums;
  final SignedReleaseManifest manifest;

  /// Primary fingerprint of the pinned key that signed both lists.
  final String signerFingerprint;

  /// The expected identity of [name] in this release, or throws: it must be listed in BOTH
  /// signed lists with the same digest, and (when asked) have the expected platform and
  /// architecture. [architectures] accepts `any` (and `universal` for macOS) implicitly.
  VerifiedFile expectedFile(
    String name, {
    Iterable<String>? platforms,
    Iterable<String>? architectures,
  }) {
    final signedHash = sums[name];
    if (signedHash == null) {
      _fail(
        ReleaseVerificationFailure.mismatch,
        '$name is not in the signed SHA256SUMS of $releaseTag',
      );
    }
    final asset = manifest.assets[name];
    if (asset == null || asset.sha256 != signedHash) {
      _fail(
        ReleaseVerificationFailure.mismatch,
        '$name is not in the signed manifest of $releaseTag or disagrees with SHA256SUMS',
      );
    }
    if (platforms != null) {
      final allowed = {for (final p in platforms) p.toLowerCase(), 'shared'};
      if (!allowed.contains((asset.platform ?? '').toLowerCase())) {
        _fail(
          ReleaseVerificationFailure.mismatch,
          '$name is a ${asset.platform} file, expected ${platforms.join('/')}',
        );
      }
    }
    if (architectures != null) {
      final allowed = {
        for (final a in architectures) a.toLowerCase(),
        'any',
        'universal',
      };
      if (!allowed.contains((asset.architecture ?? '').toLowerCase())) {
        _fail(
          ReleaseVerificationFailure.mismatch,
          '$name is for ${asset.architecture}, expected ${architectures.join('/')}',
        );
      }
    }
    return VerifiedFile(name: name, sha256: signedHash, size: asset.size);
  }
}

/// Checks one detached signature of [data] with a signing subkey of a PINNED primary key of
/// [keyring]. Every other key of the file is ignored. Returns the primary fingerprint of the
/// key that signed.
String checkDetachedSignature({
  required OpenPgpKeyring keyring,
  required Set<String> pinned,
  required Uint8List data,
  required Uint8List armoredSignature,
  required DateTime now,
  required String what,
  Set<String>? revokedSubkeys,
  DateTime? minimumKeyUpdate,
}) {
  if (armoredSignature.length > kMaxSignatureBytes) {
    _fail(
      ReleaseVerificationFailure.badSignature,
      '$what: the signature is too large',
    );
  }
  try {
    final info = keyring.verifyDetachedPinned(
      pinnedFingerprints: pinned,
      data: data,
      signature: dearmor(
        utf8.decode(armoredSignature),
        expectedLabel: 'PGP SIGNATURE',
      ),
      now: now,
      revokedSubkeys: revokedSubkeys,
      minimumKeyUpdate: minimumKeyUpdate,
    );
    if (!pinned.contains(info.primaryFingerprint)) {
      throw OpenPgpException('signed by an unpinned key');
    }
    return info.primaryFingerprint;
  } on Object catch (e) {
    _fail(ReleaseVerificationFailure.badSignature, '$what: $e');
  }
}

/// Parses the public key file shipped with a release and requires a PRIMARY key that is
/// pinned. The file itself is never trusted, only compared with the pins: keys that are not
/// pinned are never read, a stand-alone revocation certificate or a repeated copy of the key
/// in a later armor block takes effect, and during a key migration both pinned primary keys
/// may be in the file.
OpenPgpKeyring pinnedKeyringFromBlock(Uint8List keyBlock, Set<String> pinned) {
  if (pinned.isEmpty) {
    _fail(
      ReleaseVerificationFailure.untrustedKey,
      'no pinned fingerprint was given: nothing can be trusted',
    );
  }
  if (keyBlock.length > kMaxKeyBlockBytes) {
    _fail(
      ReleaseVerificationFailure.untrustedKey,
      'the key block is too large',
    );
  }
  final OpenPgpKeyring keyring;
  try {
    keyring = OpenPgpKeyring.parse(
      utf8.decode(keyBlock),
      pinnedFingerprints: pinned,
    );
  } on Object catch (e) {
    _fail(
      ReleaseVerificationFailure.untrustedKey,
      'unreadable release key: $e',
    );
  }
  if (keyring.pinned(pinned).isEmpty) {
    _fail(
      ReleaseVerificationFailure.untrustedKey,
      'the release key file holds no pinned key (pins: ${pinned.join(', ')})',
    );
  }
  return keyring;
}

/// Normalised set of pinned fingerprints.
Set<String> normalizePins(Iterable<String> pins) => {
  for (final f in pins) normalizeFingerprint(f),
};

/// Verifies SHA256SUMS alone: key against the pins, the detached signature, strict parsing.
/// Returns the parsed sums and the signer's primary fingerprint.
({Map<String, String> sums, String signer}) verifySignedSums({
  required Uint8List sums,
  required Uint8List sumsSignature,
  required Uint8List keyBlock,
  required Iterable<String> pinnedFingerprints,
  required DateTime now,
  Iterable<String> revokedSubkeys = const [],
  DateTime? minimumKeyUpdate,
}) {
  final pins = normalizePins(pinnedFingerprints);
  final keyring = pinnedKeyringFromBlock(keyBlock, pins);
  if (sums.length > kMaxSignedListBytes) {
    _fail(ReleaseVerificationFailure.malformed, 'SHA256SUMS is too large');
  }
  final signer = checkDetachedSignature(
    keyring: keyring,
    pinned: pins,
    data: sums,
    armoredSignature: sumsSignature,
    now: now,
    what: 'SHA256SUMS',
    revokedSubkeys: normalizePins(revokedSubkeys),
    minimumKeyUpdate: minimumKeyUpdate,
  );
  final String text;
  try {
    text = utf8.decode(sums);
  } on FormatException {
    _fail(ReleaseVerificationFailure.malformed, 'SHA256SUMS is not UTF-8');
  }
  return (sums: parseSums(text), signer: signer);
}

/// The whole offline check of one release: both lists signed by a pinned key, the manifest
/// describing [kReleaseProject] in [expectedRepository] and (when given) exactly
/// [expectedTag], not older than [installedVersion], and every manifest asset present in
/// SHA256SUMS with the same digest. [revokedSubkeys] and [minimumKeyUpdate] come from the
/// caller's own trusted source (the application): see `trusted_release_keys.dart`.
SignedRelease verifySignedRelease({
  required Uint8List sums,
  required Uint8List sumsSignature,
  required Uint8List keyBlock,
  required Uint8List manifest,
  required Uint8List manifestSignature,
  required Iterable<String> pinnedFingerprints,
  required DateTime now,
  String? expectedTag,
  String? installedVersion,
  String expectedRepository = kReleaseRepository,
  Iterable<String> revokedSubkeys = const [],
  DateTime? minimumKeyUpdate,
}) {
  final pins = normalizePins(pinnedFingerprints);
  final keyring = pinnedKeyringFromBlock(keyBlock, pins);
  if (manifest.length > kMaxSignedListBytes) {
    _fail(ReleaseVerificationFailure.malformed, 'the manifest is too large');
  }
  final signer = checkDetachedSignature(
    keyring: keyring,
    pinned: pins,
    data: sums,
    armoredSignature: sumsSignature,
    now: now,
    what: 'SHA256SUMS',
    revokedSubkeys: normalizePins(revokedSubkeys),
    minimumKeyUpdate: minimumKeyUpdate,
  );
  checkDetachedSignature(
    keyring: keyring,
    pinned: pins,
    data: manifest,
    armoredSignature: manifestSignature,
    now: now,
    what: 'otzaria-release-assets.json',
    revokedSubkeys: normalizePins(revokedSubkeys),
    minimumKeyUpdate: minimumKeyUpdate,
  );

  final parsedManifest = SignedReleaseManifest.parse(
    manifest,
    expectedRepository: expectedRepository,
  );
  if (expectedTag != null && parsedManifest.releaseTag != expectedTag) {
    _fail(
      ReleaseVerificationFailure.wrongRelease,
      'the signed manifest is for ${parsedManifest.releaseTag}, not $expectedTag',
    );
  }
  if (installedVersion != null) {
    final offered = ReleaseVersion.tryParse(parsedManifest.releaseTag);
    final installed = ReleaseVersion.tryParse(installedVersion);
    if (offered == null || installed == null) {
      _fail(
        ReleaseVerificationFailure.malformed,
        'cannot compare "${parsedManifest.releaseTag}" with "$installedVersion"',
      );
    }
    if (offered.compareTo(installed) <= 0) {
      _fail(
        ReleaseVerificationFailure.rollback,
        '${parsedManifest.releaseTag} is not newer than $installedVersion',
      );
    }
  }

  final String sumsText;
  try {
    sumsText = utf8.decode(sums);
  } on FormatException {
    _fail(ReleaseVerificationFailure.malformed, 'SHA256SUMS is not UTF-8');
  }
  final parsedSums = parseSums(sumsText);
  for (final asset in parsedManifest.assets.values) {
    final listed = parsedSums[asset.name];
    if (listed == null) {
      _fail(
        ReleaseVerificationFailure.mismatch,
        '${asset.name} is in the signed manifest but not in SHA256SUMS',
      );
    }
    if (listed != asset.sha256) {
      _fail(
        ReleaseVerificationFailure.mismatch,
        '${asset.name}: the signed manifest and SHA256SUMS disagree',
      );
    }
  }
  return SignedRelease(
    releaseTag: parsedManifest.releaseTag,
    sums: parsedSums,
    manifest: parsedManifest,
    signerFingerprint: signer,
  );
}

// --- the unsigned-by-itself legacy manifest (download assistants) --------------------------

/// Cross-checks `otzaria-release-manifest.json` (the manifest the download assistants read)
/// against the verified SHA256SUMS. The legacy manifest is itself a listed release asset, so
/// verifying the FILE against the sums already authenticates every value inside it; this
/// check additionally refuses a manifest whose digests disagree with the signed sums for files
/// of this very release and repository (a build bug or a tampered upload), and one that names
/// another release. Assets of other repositories or tags (library, zmanenu) are returned in
/// [LegacyManifestReport.external] and are authenticated only through the manifest file.
class LegacyManifestReport {
  LegacyManifestReport({required this.checked, required this.external});
  final int checked;
  final List<String> external;
}

LegacyManifestReport crossCheckLegacyManifest(
  Uint8List manifestBytes,
  Map<String, String> signedSums, {
  required String releaseTag,
  String repository = kReleaseRepository,
}) {
  final components = _legacyManifestComponents(manifestBytes, releaseTag);
  var checked = 0;
  final external = <String>[];
  void expect(String name, Object? sha, String where) {
    if (!isSafeAssetName(name) || sha is! String || !_sha256Hex.hasMatch(sha)) {
      _fail(
        ReleaseVerificationFailure.malformed,
        '$where: invalid name or sha256',
      );
    }
    final signed = signedSums[name];
    if (signed == null) {
      _fail(
        ReleaseVerificationFailure.mismatch,
        '$where: $name is not in the signed SHA256SUMS',
      );
    }
    if (signed != sha) {
      _fail(
        ReleaseVerificationFailure.mismatch,
        '$where: the sha256 of $name disagrees with the signed SHA256SUMS',
      );
    }
    checked++;
  }

  for (final component in components) {
    if (component is! Map<String, dynamic>) {
      _fail(
        ReleaseVerificationFailure.malformed,
        'a component is not an object',
      );
    }
    final assets = component['assets'];
    if (assets is! List) {
      _fail(ReleaseVerificationFailure.malformed, 'a component has no assets');
    }
    for (final asset in assets) {
      if (asset is! Map<String, dynamic>) {
        _fail(
          ReleaseVerificationFailure.malformed,
          'an asset is not an object',
        );
      }
      final name = asset['name'];
      if (name is! String) {
        _fail(ReleaseVerificationFailure.malformed, 'an asset has no name');
      }
      final sameRelease =
          asset['repository'] == repository &&
          asset['releaseTag'] == releaseTag;
      if (!sameRelease) {
        external.add(name);
        continue;
      }
      if (asset['kind'] == 'split') {
        _checkSplitAsset(asset, name, signedSums, expect);
      } else {
        expect(name, asset['sha256'], name);
      }
    }
  }
  return LegacyManifestReport(checked: checked, external: external);
}

List<dynamic> _legacyManifestComponents(
  Uint8List manifestBytes,
  String releaseTag,
) {
  if (manifestBytes.length > kMaxSignedListBytes) {
    _fail(
      ReleaseVerificationFailure.malformed,
      'the release manifest is too large',
    );
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(manifestBytes));
  } on Object catch (e) {
    _fail(
      ReleaseVerificationFailure.malformed,
      'unreadable release manifest: $e',
    );
  }
  if (decoded is! Map<String, dynamic> || decoded['schemaVersion'] != 1) {
    _fail(
      ReleaseVerificationFailure.malformed,
      'the release manifest has an unknown schema',
    );
  }
  if (decoded['releaseTag'] != releaseTag) {
    _fail(
      ReleaseVerificationFailure.wrongRelease,
      'the release manifest is for ${decoded['releaseTag']}, not $releaseTag',
    );
  }
  final components = decoded['components'];
  if (components is! List) {
    _fail(
      ReleaseVerificationFailure.malformed,
      'the release manifest has no components',
    );
  }
  return components;
}

void _checkSplitAsset(
  Map<String, dynamic> asset,
  String name,
  Map<String, String> signedSums,
  void Function(String name, Object? sha, String where) expect,
) {
  final manifestAsset = asset['manifestAsset'];
  if (manifestAsset is! String || !isSafeAssetName(manifestAsset)) {
    _fail(
      ReleaseVerificationFailure.malformed,
      '$name: a split asset needs a valid manifestAsset',
    );
  }
  if (!signedSums.containsKey(manifestAsset)) {
    _fail(
      ReleaseVerificationFailure.mismatch,
      '$name: $manifestAsset is not in the signed SHA256SUMS',
    );
  }
  final parts = asset['parts'];
  if (parts is! List || parts.isEmpty) {
    _fail(
      ReleaseVerificationFailure.malformed,
      '$name: a split asset has no parts',
    );
  }
  for (final part in parts) {
    if (part is! Map<String, dynamic> || part['name'] is! String) {
      _fail(ReleaseVerificationFailure.malformed, '$name: invalid part');
    }
    expect(part['name'] as String, part['sha256'], 'part of $name');
  }
}
