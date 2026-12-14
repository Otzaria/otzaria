/* Picking the release and loading its manifest ("מקור ההורדה והתג"). */
#pragma once

#include <gio/gio.h>

#include "manifest.h"
#include "verify.h"

/* 1 if a > b, -1 if a < b, 0 if equal — on the X.Y.Z part only ("+build" and a
 * leading "v" are ignored: run numbers are not a version order). */
int otz_compare_versions(const char *a, const char *b);

/* The latest release wins only when it is a higher version than the embedded
 * tag; with no embedded tag (a local build) it is always the latest. */
char *otz_pick_release_tag(const char *embedded, const char *latest);

/* What fetches the signed assets of a release into a verification directory;
 * NULL means otz_verification_fetch (the network). A seam for the tests. */
typedef gboolean (*OtzSignedAssetsFetch)(OtzVerification *verification,
                                         GCancellable *cancellable, GError **error);

/* Turns the downloaded release-manifest bytes of release `tag` into a manifest.
 *
 * fingerprints empty: exactly the unauthenticated parse of before (no signed
 * asset is downloaded, no verifier is run, no directory is created).
 *
 * fingerprints non-empty: the five signed assets are downloaded into a private
 * temporary directory, the very bytes given here are copied there, the bundled
 * verifier must exit 0 on them (signature, pinned key, tag, and the manifest
 * against SHA256SUMS), and the manifest is parsed from that copy. Any other
 * outcome returns NULL with an OTZ_ERROR_VERIFY error and *user_message set to
 * the Hebrew sentence for the verifier status; there is no fallback. The result
 * owns the verification (its directory and the data for the later file check).
 * verifier NULL: bundled next to the executable (or $OTZARIA_VERIFY_BIN). */
OtzManifest *otz_release_parse_manifest(const char *fingerprints,
                                        const char *verifier, const char *tag,
                                        const char *asset_name, const char *data,
                                        gsize length, OtzSignedAssetsFetch fetch,
                                        const char **user_message,
                                        GCancellable *cancellable, GError **error);

OtzManifest *otz_release_parse_manifest_with_metadata(
    const char *fingerprints, const char *verifier, const char *tag,
    const char *asset_name, const char *data, gsize length,
    OtzSignedAssetsFetch fetch, const OtzLibraryMetadataOptions *metadata,
    const char **user_message, GCancellable *cancellable, GError **error);

/* Resolves the tag once, finds the *release-manifest.json asset in it and loads
 * the manifest. On failure *user_message is the Hebrew text to show. */
OtzManifest *otz_load_release_manifest(char **pinned_tag,
                                       const char **user_message,
                                       GCancellable *cancellable,
                                       GError **error);

#define OTZ_DIRECT_MANIFEST_NAME "otzaria-release-manifest.json"

/* The manifest's download URL for a tag, "+" percent-encoded. */
char *otz_direct_manifest_url(const char *tag);
/* TRUE when an API failure (403/429) should fall back to that URL: only with
 * an embedded tag, and then the "is latest higher" check is skipped. */
gboolean otz_api_failure_uses_direct_manifest(const GError *api_error,
                                              const char *embedded_tag);

/* Dev only (--dev-manifest): a local manifest file instead of the network. */
OtzManifest *otz_load_manifest_file(const char *path, GError **error);
