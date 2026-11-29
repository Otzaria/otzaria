/// The ONLY trust anchor of the in-app release verification: primary-key fingerprints
/// (v4, 40 hex digits) of the Otzaria release-signing key.
///
/// Verification is anchored here, not in the key file that ships next to a release: a
/// downloaded key block is accepted only if its PRIMARY key has one of these fingerprints
/// and its signing subkey carries a valid binding signature from that primary key. Rotating
/// the (short-lived) signing subkey therefore needs no app update; replacing the primary key
/// does, so the previous and the next fingerprint are both listed during a migration
/// (docs/security/certificate-migration.md).
///
/// EMPTY until the production key ceremony (docs/security/key-management.md) has produced
/// the real key: with no pinned key the app cannot verify anything, so verification is
/// reported as "not configured" and updates behave as before. Once a fingerprint is listed
/// here, every update download MUST come with a valid signature.
///
/// Fingerprints are also published in tool/signing/keys/keyring.json and on
/// https://otzaria.org/security; cross-check all three before editing this list.
const List<String> kTrustedReleaseKeyFingerprints = <String>[];

/// Where the release signing material lives in a release, by asset name.
const String kReleaseSumsAsset = 'SHA256SUMS';
const String kReleaseSumsSignatureAsset = 'SHA256SUMS.asc';
const String kReleaseKeyAsset = 'otzaria-release-signing-key.asc';
const String kReleaseManifestAsset = 'otzaria-release-assets.json';
const String kReleaseManifestSignatureAsset = 'otzaria-release-assets.json.asc';
