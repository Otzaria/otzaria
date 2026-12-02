# Preserve an installed Talmud archive when extraction has no direct PDF

Refs #6490. This is an independently reproduced update failure; the original
reporter's precise cause remains unproven.

## Contract

Installation discovery already treats the Talmud directory as installed only
when it contains a direct file with a case-insensitive `.pdf` extension. The
update path now applies that same condition to the extracted staging directory
before preserving user folders, writing the version marker or swapping the
installation.

An empty directory, a directory containing only non-PDF entries, and PDFs located
only in nested directories cannot replace the previous installation. Existing
cleanup removes the rejected archive, sidecars and staging directory. The old
PDF bytes, version marker and user directory remain intact, and no applying
status or cache invalidation is emitted.

This condition checks the same filename/layout contract as installation
discovery. It does not validate PDF contents or guarantee that every tractate is
present. A direct uppercase `.PDF` file remains accepted.

## Validation on 2026-12-01

The three failure layouts were exercised through the real
`CompanionAssetsService.verifyAndUpdate` path with isolated temporary storage and
controlled HTTP/extraction boundaries. Each failed on the baseline at the exact
`changed == false` preservation assertion; the positive control passed. With the
candidate, all four new cases passed.

The complete service and library-update bloc test files produced 152 passing
cases, one existing Windows-only skip and zero failed cases. The skipped test
holds a real file handle while replacing its directory; its entire body and
`Platform.isWindows` condition are byte-identical to `dev@9f63ecaf`.

The strict local wrapper stopped at its zero-skip gate. Its original
`validated=false` manifest was preserved. A separate reviewed disposition accepts
only that exact platform skip and requires the Windows CI job to run the case on
the published head before Ready. No test condition was weakened and no passing
suite was replayed to hide the skip.

Locked dependency resolution, formatting and analyze passed. Source, package,
HEAD/index/status and owned-process cleanup guards passed. No user profile or
installed library was opened by the tests.

Reproduce the service and caller coverage with:

```sh
flutter test --no-pub --concurrency=1 \
  test/library_update/companion_assets_service_test.dart \
  test/library_update/library_update_bloc_test.dart
```
