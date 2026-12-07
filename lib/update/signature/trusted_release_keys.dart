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
const List<String> kTrustedReleaseKeyFingerprints = <String>[
  '9C7D57DB621206A60481CEEEF94CEF2388BF47A1',
];

/// Signing SUBKEYS (v4 fingerprints, 40 hex digits) that must never again be accepted for a
/// release, whatever the public key file that came with the release says. Mirror of the
/// `revokedSubkeys` of the release key in tool/signing/keys/keyring.json.
///
/// Why this list exists: the key file is downloaded together with the release, from a channel
/// that an attacker who stole the signing subkey may also control, and a copy of the key that
/// predates the revocation looks perfectly valid. The OpenPGP revocation itself can only be
/// made by the OFFLINE primary key (so it cannot be forged), but delivering it needs a trusted
/// path: this list is compiled into the application (itself signed and installed through the
/// normal channels), so an updated application refuses the stolen subkey even when it is
/// shown a stale key file. Entries are only ever added; a CI test keeps this list equal to
/// keyring.json (docs/security/update-verification.md, "ביטול והחלפת מפתחות").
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
