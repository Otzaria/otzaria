# Public signing keys

Only **public** keys, certificates and `keyring.json` (fingerprints, validity,
status) live here. Nothing in this directory is a secret.

Each entry of `keyring.json`:

| field | meaning |
|---|---|
| `id` | stable name, e.g. `release-signing-2026` |
| `purpose` | `windows`, `macos`, `release-manifest`, `linux-rpm`, `android` |
| `fingerprint` | full fingerprint, hex (OpenPGP: 40 chars; X.509 / Android: SHA-256, 64 chars) |
| `notBefore`, `notAfter` | `YYYY-MM-DD` |
| `status` | `active`, `retired` or `revoked` |
| `environment` | `production` or `test` |
| `file` | public key/certificate file in this directory (optional) |

`signing/common/key_expiry.py` warns 90, 60, 30 and 7 days before `notAfter`
of every `active` entry (thresholds: `expiryWarningDays` in `../policy.json`).
