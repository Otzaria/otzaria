/* Signature verification of a release with the bundled otzaria_verify
 * (tool/verify/otzaria_verify.dart), docs/download_assistant.md, "אימות חתימה".
 *
 * Enforced only when the build embedded at least one pinned key fingerprint
 * (OTZ_PINNED_FINGERPRINTS); with none, nothing here is ever called and the
 * assistant behaves exactly as before. */
#pragma once

#include <gio/gio.h>

#include "texts.h"

/* The verifier was not run, or did not finish normally (missing, not
 * executable, killed by a signal, could not be started). */
#define OTZ_VERIFY_NOT_RUN (-1)
/* The exit codes of otzaria_verify (see the header of the Dart file). */
#define OTZ_VERIFY_OK 0
#define OTZ_VERIFY_USAGE 2
#define OTZ_VERIFY_UNREADABLE 3
#define OTZ_VERIFY_UNSIGNED 10
#define OTZ_VERIFY_BAD_SIGNATURE 11
#define OTZ_VERIFY_UNTRUSTED_KEY 12
#define OTZ_VERIFY_MISMATCH 13
#define OTZ_VERIFY_WRONG_RELEASE 14
#define OTZ_VERIFY_MALFORMED 15
#define OTZ_VERIFY_ROLLBACK 16

/* The signed assets downloaded next to the release manifest, in this order. */
#define OTZ_SIGNED_ASSET_COUNT 5
extern const char *const otz_signed_assets[OTZ_SIGNED_ASSET_COUNT];

typedef struct OtzVerification OtzVerification;

typedef struct {
  gint64 minimum_sequence; /* 0: no metadata request or state access */
  const char *state_path; /* NULL: the shared per-user trust state */
  const char *document_directory; /* NULL: discover; otherwise local fixtures */
  const char *ledger_tag;
} OtzLibraryMetadataOptions;

/* TRUE when fingerprints holds at least one token (spaces, tabs, newlines and
 * commas separate them). */
gboolean otz_verify_enforced(const char *fingerprints);

/* The verifier to run: $OTZARIA_VERIFY_BIN when set (tests), else
 * "otzaria_verify" next to the running executable. An absolute, existing,
 * executable regular file or an error. */
char *otz_verify_binary_path(GError **error);

/* The sentence for a verifier status, always in Hebrew like the other
 * messages of the core (otz_tr_message translates it). */
OtzString otz_verify_status_text(int status);

/* A fresh private directory (mkdtemp, mode 0700) inside parent (NULL: the
 * system temporary directory). The fingerprints are checked to be 40 hex
 * digits each and normalised to single spaces; verifier is used as given. */
OtzVerification *otz_verification_new(const char *parent, const char *fingerprints,
                                      const char *verifier, const char *repository,
                                      const char *tag, GError **error);
/* Deletes the directory with everything in it. */
void otz_verification_free(OtzVerification *verification);
G_DEFINE_AUTOPTR_CLEANUP_FUNC(OtzVerification, otz_verification_free)

const char *otz_verification_dir(const OtzVerification *verification);
const char *otz_verification_tag(const OtzVerification *verification);
const char *otz_verification_repository(const OtzVerification *verification);
/* Status of the last verifier run; OTZ_VERIFY_NOT_RUN before the first. */
int otz_verification_status(const OtzVerification *verification);
/* JSON the verifier printed last (NULL when none). */
const char *otz_verification_report(const OtzVerification *verification);

/* Where otz_verification_fetch gets the bytes of one URL; NULL (the default)
 * is otz_http_fetch. Replaced only by the tests, to serve the signed fixtures. */
typedef GBytes *(*OtzAssetGetter)(const char *url, gsize max_size,
                                  GCancellable *cancellable, GError **error);
void otz_verification_set_getter(OtzAssetGetter getter);

/* Downloads the five signed assets of the release into the directory. A
 * missing asset (HTTP error) is OTZ_ERROR_VERIFY with status 10: enforced
 * means signed. A network failure keeps its own error. */
gboolean otz_verification_fetch(OtzVerification *verification,
                                GCancellable *cancellable, GError **error);

/* Stores the exact legacy-manifest bytes that will be parsed, under file_name,
 * next to the signed assets. */
gboolean otz_verification_store_manifest(OtzVerification *verification,
                                         const char *file_name, const char *data,
                                         gsize length, GError **error);
/* Those bytes, read back from the stored copy. */
char *otz_verification_read_manifest(OtzVerification *verification, gsize *length,
                                     GError **error);

/* argv of the two verifier runs ("verify ..."), NULL-terminated, no shell: every
 * value is one element. Free with g_strfreev. */
char **otz_verification_release_argv(const OtzVerification *verification);
char **otz_verification_files_argv(const OtzVerification *verification,
                                   const char *list_path);

char *otz_verification_select_library_metadata(
    OtzVerification *verification, const char *library_tag,
    const OtzLibraryMetadataOptions *options, gsize *length,
    GCancellable *cancellable, GError **error);

/* Release check: the signature over SHA256SUMS and the assets manifest, the
 * pinned key, the tag, and the stored legacy manifest against SHA256SUMS. */
gboolean otz_verification_check_release(OtzVerification *verification,
                                        GCancellable *cancellable, GError **error);
/* Files check: each path (base name looked up in the signed lists) must match
 * the signed SHA-256. Paths go through a list file, never the command line. */
gboolean otz_verification_check_files(OtzVerification *verification,
                                     const GPtrArray *paths,
                                     GCancellable *cancellable, GError **error);
