# Report attachment contract

New application reports are built and validated with `schema: 2`. Each image or uncompressed minidump
may contain at most 10 MiB (10 × 1,024 × 1,024 bytes). All attachments together
may contain at most 20 MiB. The total includes the original image bytes, the
uncompressed minidump, UTF-8 bytes of compact JSON diagnostics, and UTF-8 bytes
of the error log. Diagnostics and logs also have a 10 MiB per-file limit. Schema 2 preserves their
complete content and rejects excess bytes before sending; only schema 1 retains
its previous truncation policy. GIF bytes are preserved, including animation.

The 128 MiB JSON request envelope includes base64 expansion, gzip overhead and the text
fields. A request at the attachment limit must not be rejected by a smaller
HTTP body limit. The website deployment must accept schema 1 and 2 and increase
its upload limit before a client that produces schema 2 is released.

Before the first HTTP request, `forCompatibleTransport()` can select schema 1
when its encoder preserves the entire payload. It checks the old 5 MiB image
and 15 MiB image-total limits and compares the complete text encoding, including
the old encoder's stricter 300,000-byte diagnostics, 250,000-byte log and
700,000-byte escaped-JSON limits. It never truncates content to make a new report
fit. A server error cannot trigger a schema downgrade. The canonical report
remains unchanged for retries, identity conflicts and failed submissions.

An explicit queue handoff stores a lossless small report without a minidump as
schema 1 in `app_reports_queue/pending_reports`. Reports that require the new
limits, and all new reports with a minidump, stay schema 2 in the protected
`app_reports_queue/pending_reports_v2` kind. The published v0.28.0 updater can
discard a rejected legacy minidump, so new dump reports must not enter its
collection path even when a direct schema 1 HTTP request would be lossless.
A stored report without `schema` is a legacy schema 1 report and retains its
previous policy. Existing records are not bulk-migrated. An explicit edit
validates against the new limits and updates the payload and queue kind together.

Older offline updaters do not select the protected kind, even if the capability
file is missing or overwritten by an older client. Queue capability version
remains 1 because adding a kind does not change the established queue layout:
old updaters continue collecting books, plugins and compatible application
reports. New databases and layout-1 databases retain `PRAGMA user_version = 1`;
the separate draft tables are additive. A database already marked 2 or a future
version is not silently downgraded, and v0.28.0 will still refuse that database.

For the full 10/20 MiB path and offline collection of new dump reports, deploy
the compatible website first, then publish an updater accepting both kinds and
schemas. An unreleased updater commit does not provide compatibility for users
of v0.28.0. The client keeps unsupported reports intact and explains when the
server or offline updater needs an update. Portable backups and generated send
scripts preserve attachments; backup version 3 protects schema 2 payloads from
older restorers.

Drafts remain in their own local tables. They are not sendable reports and
must not be included by queue exporters or offline collectors.

`test/fixtures/app_report_schema2.json` contains an actual Dart-generated
payload with Hebrew, an animated GIF, a gzip minidump and 200 attachment bytes.
The same fixture is checked by the website and the offline updater so changes
to serialization or byte accounting cannot silently diverge.

## Plugin report images

`PluginReportRecord` may carry up to 5 PNG/JPEG/GIF images, attached by the user
in the confirmation dialog (the plugin itself never sends images). The API body
adds an optional `attachments.images` array of `{fileName, mimeType, data}` (base64),
only when images exist, with the same limits as app reports (10 MiB each, 20 MiB
total). The server answers `success: true` and `images: N`. A report with images
is delivered only when `N` covers every image sent
(`ReportServerResponse.confirmsImages`); after any other 2xx answer the sender
keeps the report and its images. An answer with `duplicate: true` and a lower
`images` count means the id belongs to a stored report that lacks them, so the
report must be sent again under a new id. The stored record keeps an optional
`images` array in the same shape; history records are stored without images.
Reports with images are queued under the separate kind
`plugin_reports_queue/pending_reports_v2`, so offline updaters that only know the
old kind never collect them and mark them sent without the images.

## Link target proposals

Book reports can use `schema_version: 2` and `report_kind: "link_target"`.
`link_context` is a version-1 captured source/target object; `proposed_target`
is an editor-facing description of the intended destination (nonblank, at most
2,000 UTF-16 code units). The proposal is a request for human review. It never
applies a link automatically and must not enter text-correction verification or
publication. The initial editorial handoff is a reviewed entry in the linker's
Git correction registry.

The source retains its real `source_folder`, including Sefaria or Dicta.
`targetBook.sourceFolder` (optional, at most 200 UTF-16 code units) is the text
provider of an official target book, in the same form; it is absent when unknown
and in reports of older clients. The website routes a link of Sefaria to Sefaria
with a copy to Otzaria: not a missing link, both books in namespace `o`, both
providers Sefaria, and a connection type that Sefaria's export writes between
Sefaria books (`COMMENTARY`, `SUPER_COMMENTARY`, `TARGUM`, `REFERENCE`,
`MIDRASH`, `OTHER`, `QUOTATION`, `MESORAT_HASHAS`, `EIN_MISHPAT`,
`MISHNAH_IN_TALMUD`, `SIFREI_MITZVOT`, `ESSAY`, `ALLUSION`, `LITURGY`,
`ELUCIDATION`, `EXPLICATION`, `LAW`, `SUMMARY`). `LINKER`, `RELATED`,
`FOOTNOTES`, `SOURCE` and unknown types, and every other link-target report,
go to Otzaria only. `connectionType` is the stored type of the database; a
mirrored link reads `SOURCE`. `sourceBook.source` and `targetBook.source` are
database namespaces (`o`, `u`, or `d:<slug>`), not the text provider. Book IDs are local to those namespaces and library builds;
source/target titles, locators, versions and the library version accompany them.
`targetBook.path` is an application locator and can be only a title for a
DB-backed book. It is not necessarily a filesystem path.

Source and target line ranges are 1-based and include both endpoints. Anchor
ranges are half-open UTF-16 offsets. `coordinate_space: "raw_text"` addresses
the stored HTML-bearing string. `"visible_text_with_notes"` follows the reader's
logical-line convention: tags have length zero, an HTML entity has length one,
and note bodies are included. The stored `sourceText` may omit those note
bodies, so visible offsets must not be bounded by or sliced out of that string.
No exact evidence is trimmed, normalized or silently truncated. Optional
legacy hints with smaller limits become null; their exact values remain in
`link_context` or the top-level source fields.

A merged link can have several source spans. `selectedAnchorIndex` is null
unless the actual clicked span is known; the current reader always sends null.
`linkedText` is the displayed label, which may be a reference or book title,
and must not be treated as an exact quoted occurrence. No source hash from the
linker is invented by the client. A maintainer must resolve and verify the
report against the generation inputs before creating a durable correction.

The digest includes `link_context` and `proposed_target` only for `link_target`.
Legacy `free_text` and `text_correction` fixtures and digest bytes are unchanged.
`test/fixtures/link_target_report_schema2.json` is shared with the website and
locks the payload and OCJ-1 digest, including Hebrew, HTML, entities and an
astral character. Unknown or malformed report kinds are never downgraded to
free text. Old link drafts containing a JSON-string context are restored as
proposals with an empty required target; their edited explanation is preserved.
Existing already-queued free-text reports are not reinterpreted or migrated.

Deploy the compatible website before releasing this client. Success requires
HTTP 200 and the JSON boolean `link_target_supported: true`. An older or
incompatible server leaves the proposal available for a manual retry; it is not
counted as sent and there is no free-text fallback. Transient failures retain
the exact payload for automatic retry. Unknown queue records remain intact and
are identified in the UI without hiding valid reports or starving later pages.

New proposals use the protected queue kind
`error_reports_queue/pending_link_targets`. Released offline collectors that
know only `error_reports_queue/pending_reports` must not collect them: those
collectors would decode an unknown kind as free text. Backup version 3 stores
them separately under `pendingLinkTargets` and restores them into the protected
kind, including when a legacy backup misplaced them under `pending`. Existing
queue format version 1 and older report kinds stay unchanged. Drafts remain
local and are never exported as sendable reports.

Generated Windows and Unix scripts preserve the JSON request bytes and require
the same explicit acknowledgement. Unix scripts containing link proposals
require Python 3 for strict JSON parsing and stop before HTTP if it is absent;
ordinary report scripts acquire no new dependency. Unsupported acknowledgements
produce a failed summary and nonzero exit status, with the original report
still available locally. Collection by the offline updater requires a separate
compatible updater release; generated send scripts are available in the interim.
