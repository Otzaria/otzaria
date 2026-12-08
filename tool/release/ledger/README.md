# Library metadata ledger

Files for the dedicated ledger repository (proposed name `Otzaria/otzaria-library-metadata`). Design and
decision: `docs/security/library-sync-immutable.md`, sections 3 and 6.

The ledger publishes one release per issuance, `meta-<sequence>`, each carrying exactly three assets:

| Asset | Content |
|---|---|
| `otzaria-library-metadata.json` | the signed document (canonical JSON, schema in `tool/release/library_metadata.py`) |
| `otzaria-library-metadata.json.asc` | detached OpenPGP signature by the existing release key |
| `otzaria-release-signing-key.asc` | the current public key bundle (a stale bundle may hold an expired subkey) |

Clients read `https://github.com/<ledger>/releases/latest/download/<asset>` (a redirect, no API quota) and verify
the document against the permanent release it is bound to. No new trust anchor and no new role: the keyring's
`release-manifest` key, its revoked subkeys and the pins compiled into the application are the only roots.

## Files

* `ledger_publish.py` — `plan` (no key, read-only) and `publish` (allocates the sequence, signs, verifies, publishes).
* `ledger-publish.yml` — the workflow; copy it to `.github/workflows/` of the ledger repository.
* `test_ledger_publish.py` — tests with an in-memory GitHub and throw-away test keys.

## Repository setup (owner)

1. Create the repository in the same organization, with `CODEOWNERS` covering `.github/`.
2. Settings: Immutable releases ON (`gh api -X PUT repos/<ledger>/immutable-releases`), default branch protected,
   Actions allowed only from the organization, no deploy keys.
3. Environment `ledger-signing`: required reviewers, deployment branch policy limited to the default branch, and the
   secrets `RELEASE_GPG_PRIVATE_SUBKEY` / `RELEASE_GPG_PASSPHRASE` (the same release subkey; test repositories use
   a TEST key and the variables `SIGNING_ENVIRONMENT=test`, `SIGNING_TEST_FINGERPRINTS_RELEASE_MANIFEST=<fingerprint>`).
4. Repository variable `OTZARIA_TOOLS_SHA`: the full commit of `Otzaria/otzaria` whose `tool/release` and
   `tool/signing` the workflow runs. Update it by a reviewed change; never track a branch.
5. The default branch needs one commit (the tags point at it).

Nothing here enables Immutable on `Otzaria/otzaria`; that stays an owner decision (section 4 of the design).

## How an issuance happens

1. `plan` verifies the ledger's latest issuance (signature, binding to its permanent release, `meta-<N>` equals the
   signed sequence). An unverifiable latest stops the run loudly; the next sequence is never guessed.
2. New content, a new application release, or less than 5 days of validity left means an issuance. Otherwise the
   run ends without touching the key or the environment.
3. `publish` creates the tag `meta-<N>` (`N` = highest of the latest sequence and any existing `meta-*` tag, plus
   one). Creation fails if the tag exists, so two runs can never sign the same sequence; a burnt tag is a gap.
4. It builds and signs the document, verifies it as a client would, creates a draft release with the three
   assets and publishes it as Latest. After publication nothing can be added, replaced or deleted.
5. Renewal is an ordinary issuance: a higher sequence, the same `contentDigest`, new `issuedAt`/`notAfter`.

## Client rules in one place

* sequence lower than the stored one: rollback, rejected. Same sequence, other bytes: equivocation, rejected.
* `notAfter - issuedAt` at most 30 days; `issuedAt` more than 24 hours ahead of the clock is rejected; the clock is
  `max(system clock, highest issuedAt ever accepted)`.
* Expired and online: ignored; the permanent manifest stays in charge and the stored state is not lowered.
* Offline: authenticity only. The result is never reported as fresh (`unverified-offline`); an expired copy is
  shown as `stale-offline` with a warning and is never used for automatic updates.
* Releases and clients without any document keep working from the permanent manifest.

## Offline package

The permanent release folder (`SHA256SUMS` + `.asc`, `otzaria-release-manifest.json`, key bundle) plus the three
ledger assets of the latest issuance. Verify with no network:

    otzaria_verify library-metadata --offline --fingerprint <pin> --app-tag <tag> \
        --document otzaria-library-metadata.json --document-key ledger-key.asc \
        --sums SHA256SUMS --sums-key otzaria-release-signing-key.asc --manifest otzaria-release-manifest.json

or `python3 tool/release/library_metadata.py verify --offline ...` (same rules, same fixtures).

## Tests

    cd tool/release/ledger && py -3 -m unittest test_ledger_publish
