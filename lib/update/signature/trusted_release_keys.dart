/// Primary-key fingerprints pinned independently of downloaded key files.
/// Primary-key rotation requires an app update; verify changes against the owners' offline record.
const List<String> kTrustedReleaseKeyFingerprints = <String>[
  '9C7D57DB621206A60481CEEEF94CEF2388BF47A1',
];

/// Revoked signing subkeys are rejected even when a downloaded key file predates revocation.
/// Keep this append-only list synchronized with tool/signing/keys/keyring.json.
const List<String> kRevokedReleaseSigningSubkeys = <String>[];

/// The oldest key file the application accepts, as seconds since the Unix epoch of the newest
/// self-signature or revocation inside it (`OpenPgpKeyBundle.updated`); 0 means "no minimum".
/// Raised in an emergency release together with a revocation: a stale copy of the key file
/// from before the revocation is then refused even without knowing the revoked subkey.
const int kMinimumReleaseKeyBundleUpdatedSeconds = 0;

/// Where the release signing material lives in a release, by asset name.
const String kReleaseSumsAsset = 'SHA256SUMS';
const String kReleaseSumsSignatureAsset = 'SHA256SUMS.asc';
const String kReleaseKeyAsset = 'otzaria-release-signing-key.asc';
const String kReleaseManifestAsset = 'otzaria-release-assets.json';
const String kReleaseManifestSignatureAsset = 'otzaria-release-assets.json.asc';
