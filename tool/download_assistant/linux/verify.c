#include "verify.h"

#include <errno.h>
#include <glib/gstdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "http.h"
#include "manifest.h"
#include "otz_common.h"
#include "paths.h"

/* The limits of the verifier itself (lib/update/signature/release_data.dart). */
#define MAX_SIGNED_LIST (8 * 1024 * 1024)
#define MAX_SIGNATURE (64 * 1024)
#define MAX_KEY_BLOCK (256 * 1024)
#define LIST_NAME "files.list"

const char *const otz_signed_assets[OTZ_SIGNED_ASSET_COUNT] = {
    "SHA256SUMS", "SHA256SUMS.asc", "otzaria-release-signing-key.asc",
    "otzaria-release-assets.json", "otzaria-release-assets.json.asc",
};
static const gsize signed_asset_limits[OTZ_SIGNED_ASSET_COUNT] = {
    MAX_SIGNED_LIST, MAX_SIGNATURE, MAX_KEY_BLOCK, MAX_SIGNED_LIST, MAX_SIGNATURE,
};

struct OtzVerification {
  char *verifier;
  GPtrArray *fingerprints; /* char*, upper-case */
  char *repository;
  char *tag;
  char *dir;
  char *manifest_path; /* the stored legacy manifest, NULL before it is stored */
  int status;
  char *report;
};

static gboolean is_separator(char c) {
  return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == ',';
}

/* The tokens of a fingerprint list; NULL entries never appear. */
static GPtrArray *split_tokens(const char *text) {
  GPtrArray *tokens = g_ptr_array_new_with_free_func(g_free);
  const char *p = text != NULL ? text : "";
  while (*p != '\0') {
    while (*p != '\0' && is_separator(*p)) p++;
    const char *start = p;
    while (*p != '\0' && !is_separator(*p)) p++;
    if (p > start) g_ptr_array_add(tokens, g_strndup(start, (gsize)(p - start)));
  }
  return tokens;
}

gboolean otz_verify_enforced(const char *fingerprints) {
  g_autoptr(GPtrArray) tokens = split_tokens(fingerprints);
  return tokens->len > 0;
}

/* ------------------------------------------------------------ the binary */

char *otz_verify_binary_path(GError **error) {
  const char *override = g_getenv("OTZARIA_VERIFY_BIN");
  g_autofree char *path = NULL;
  if (override != NULL && *override != '\0') {
    path = g_strdup(override);
  } else {
    g_autofree char *dir = otz_executable_dir();
    path = g_build_filename(dir, "otzaria_verify", NULL);
  }
  if (!g_path_is_absolute(path)) {
    g_set_error(error, OTZ_ERROR, OTZ_ERROR_VERIFY,
                "the signature verifier path is not absolute: %s", path);
    return NULL;
  }
  struct stat st;
  if (stat(path, &st) != 0 || !S_ISREG(st.st_mode)) {
    g_set_error(error, OTZ_ERROR, OTZ_ERROR_VERIFY,
                "the signature verifier is missing: %s", path);
    return NULL;
  }
  if (access(path, X_OK) != 0) {
    g_set_error(error, OTZ_ERROR, OTZ_ERROR_VERIFY,
                "the signature verifier is not executable: %s", path);
    return NULL;
  }
  return g_steal_pointer(&path);
}

OtzString otz_verify_status_text(int status) {
  switch (status) {
    case OTZ_VERIFY_UNSIGNED: return S_ERR_VERIFY_UNSIGNED;
    case OTZ_VERIFY_BAD_SIGNATURE:
    case OTZ_VERIFY_UNTRUSTED_KEY: return S_ERR_VERIFY_SIGNATURE;
    case OTZ_VERIFY_MISMATCH: return S_ERR_VERIFY_MISMATCH;
    case OTZ_VERIFY_WRONG_RELEASE:
    case OTZ_VERIFY_MALFORMED:
    case OTZ_VERIFY_ROLLBACK: return S_ERR_VERIFY_RELEASE;
    default: return S_ERR_VERIFY_TOOL;
  }
}

/* ---------------------------------------------------------------- object */

OtzVerification *otz_verification_new(const char *parent, const char *fingerprints,
                                      const char *verifier, const char *repository,
                                      const char *tag, GError **error) {
  g_autoptr(GPtrArray) tokens = split_tokens(fingerprints);
  if (tokens->len == 0) {
    g_set_error_literal(error, OTZ_ERROR, OTZ_ERROR_VERIFY,
                        "no pinned fingerprint: verification is not enforced");
    return NULL;
  }
  for (guint i = 0; i < tokens->len; i++) {
    const char *token = g_ptr_array_index(tokens, i);
    gboolean ok = strlen(token) == 40;
    for (const char *c = token; ok && *c != '\0'; c++) ok = g_ascii_isxdigit(*c);
    if (!ok) {
      g_set_error(error, OTZ_ERROR, OTZ_ERROR_VERIFY,
                  "invalid pinned fingerprint (40 hex digits expected): %s", token);
      return NULL;
    }
  }
  if (!otz_is_safe_token(tag) || !g_path_is_absolute(verifier) ||
      strchr(repository, '/') == NULL) {
    g_set_error_literal(error, OTZ_ERROR, OTZ_ERROR_VERIFY,
                        "invalid verification parameters");
    return NULL;
  }

  g_autofree char *base = g_build_filename(
      parent != NULL ? parent : g_get_tmp_dir(), "otzaria-verify-XXXXXX", NULL);
  /* Reachable only by this user: mkdtemp creates 0700, made explicit. */
  char *dir = g_mkdtemp_full(base, 0700);
  if (dir == NULL) {
    g_set_error(error, OTZ_ERROR, OTZ_ERROR_IO,
                "cannot create a private verification directory: %s",
                g_strerror(errno));
    return NULL;
  }
  g_chmod(dir, 0700);

  OtzVerification *v = g_new0(OtzVerification, 1);
  v->verifier = g_strdup(verifier);
  v->fingerprints = g_ptr_array_new_with_free_func(g_free);
  for (guint i = 0; i < tokens->len; i++)
    g_ptr_array_add(v->fingerprints,
                    g_ascii_strup(g_ptr_array_index(tokens, i), -1));
  v->repository = g_strdup(repository);
  v->tag = g_strdup(tag);
  v->dir = g_strdup(dir);
  v->status = OTZ_VERIFY_NOT_RUN;
  return v;
}

void otz_verification_free(OtzVerification *v) {
  if (v == NULL) return;
  if (v->dir != NULL) {
    GDir *listing = g_dir_open(v->dir, 0, NULL);
    if (listing != NULL) {
      const char *entry;
      while ((entry = g_dir_read_name(listing)) != NULL) {
        g_autofree char *path = g_build_filename(v->dir, entry, NULL);
        g_unlink(path);
      }
      g_dir_close(listing);
    }
    g_rmdir(v->dir);
  }
  g_free(v->verifier);
  g_clear_pointer(&v->fingerprints, g_ptr_array_unref);
  g_free(v->repository);
  g_free(v->tag);
  g_free(v->dir);
  g_free(v->manifest_path);
  g_free(v->report);
  g_free(v);
}

const char *otz_verification_dir(const OtzVerification *v) { return v->dir; }
const char *otz_verification_tag(const OtzVerification *v) { return v->tag; }
const char *otz_verification_repository(const OtzVerification *v) {
  return v->repository;
}
int otz_verification_status(const OtzVerification *v) { return v->status; }
const char *otz_verification_report(const OtzVerification *v) { return v->report; }

/* -------------------------------------------------------------- download */

static OtzAssetGetter asset_getter = NULL;

static GBytes *otz_http_get_bytes(const char *url, gsize max_size,
                                  GCancellable *cancellable, GError **error) {
  return otz_http_fetch(url, NULL, max_size, cancellable, error);
}

void otz_verification_set_getter(OtzAssetGetter getter) { asset_getter = getter; }

static char *signed_asset_url(const OtzVerification *v, const char *name) {
  g_autofree char *escaped = g_uri_escape_string(v->tag, NULL, FALSE);
  return g_strdup_printf("https://github.com/%s/releases/download/%s/%s",
                         v->repository, escaped, name);
}

gboolean otz_verification_fetch(OtzVerification *v, GCancellable *cancellable,
                                GError **error) {
  for (guint i = 0; i < OTZ_SIGNED_ASSET_COUNT; i++) {
    const char *name = otz_signed_assets[i];
    g_autofree char *url = signed_asset_url(v, name);
    g_autoptr(GError) local = NULL;
    g_autoptr(GBytes) bytes =
        (asset_getter != NULL ? asset_getter : otz_http_get_bytes)(
            url, signed_asset_limits[i], cancellable, &local);
    if (bytes == NULL) {
      if (g_error_matches(local, OTZ_ERROR, OTZ_ERROR_HTTP) ||
          g_error_matches(local, OTZ_ERROR, OTZ_ERROR_PROTOCOL) ||
          g_error_matches(local, OTZ_ERROR, OTZ_ERROR_BLOCKED)) {
        /* Enforced means signed: a missing or unusable signature asset is a
         * failure, never a reason to fall back to the unverified manifest. */
        v->status = OTZ_VERIFY_UNSIGNED;
        g_set_error(error, OTZ_ERROR, OTZ_ERROR_VERIFY,
                    "the signed release asset %s is not available: %s", name,
                    local->message);
      } else {
        g_propagate_error(error, g_steal_pointer(&local));
      }
      return FALSE;
    }
    gsize size;
    const char *data = g_bytes_get_data(bytes, &size);
    g_autofree char *path = g_build_filename(v->dir, name, NULL);
    if (!g_file_set_contents(path, data, (gssize)size, &local)) {
      g_propagate_error(error, g_steal_pointer(&local));
      return FALSE;
    }
  }
  return TRUE;
}

gboolean otz_verification_store_manifest(OtzVerification *v, const char *file_name,
                                         const char *data, gsize length,
                                         GError **error) {
  if (!otz_is_safe_token(file_name)) {
    g_set_error(error, OTZ_ERROR, OTZ_ERROR_VERIFY, "unsafe manifest name: %s",
                file_name);
    return FALSE;
  }
  g_autofree char *path = g_build_filename(v->dir, file_name, NULL);
  if (!g_file_set_contents(path, data, (gssize)length, error)) return FALSE;
  g_free(v->manifest_path);
  v->manifest_path = g_steal_pointer(&path);
  return TRUE;
}

char *otz_verification_read_manifest(OtzVerification *v, gsize *length,
                                     GError **error) {
  if (v->manifest_path == NULL) {
    g_set_error_literal(error, OTZ_ERROR, OTZ_ERROR_VERIFY,
                        "the release manifest copy was not stored");
    return NULL;
  }
  char *data = NULL;
  if (!g_file_get_contents(v->manifest_path, &data, length, error)) return NULL;
  return data;
}

/* ------------------------------------------------------------------ runs */

static void add_common(const OtzVerification *v, GPtrArray *argv) {
  g_ptr_array_add(argv, g_strdup(v->verifier));
  g_ptr_array_add(argv, g_strdup("verify"));
  for (guint i = 0; i < v->fingerprints->len; i++) {
    g_ptr_array_add(argv, g_strdup("--fingerprint"));
    g_ptr_array_add(argv, g_strdup(g_ptr_array_index(v->fingerprints, i)));
  }
  static const struct {
    const char *flag, *asset;
  } inputs[] = {
      {"--sums", "SHA256SUMS"},
      {"--sums-sig", "SHA256SUMS.asc"},
      {"--key", "otzaria-release-signing-key.asc"},
      {"--manifest", "otzaria-release-assets.json"},
      {"--manifest-sig", "otzaria-release-assets.json.asc"},
  };
  for (gsize i = 0; i < G_N_ELEMENTS(inputs); i++) {
    g_ptr_array_add(argv, g_strdup(inputs[i].flag));
    g_ptr_array_add(argv, g_build_filename(v->dir, inputs[i].asset, NULL));
  }
}

static void add_pair(GPtrArray *argv, const char *flag, const char *value) {
  g_ptr_array_add(argv, g_strdup(flag));
  g_ptr_array_add(argv, g_strdup(value));
}

char **otz_verification_release_argv(const OtzVerification *v) {
  GPtrArray *argv = g_ptr_array_new();
  add_common(v, argv);
  if (v->manifest_path != NULL) add_pair(argv, "--legacy-manifest", v->manifest_path);
  add_pair(argv, "--tag", v->tag);
  add_pair(argv, "--repository", v->repository);
  g_ptr_array_add(argv, NULL);
  return (char **)g_ptr_array_free(argv, FALSE);
}

char **otz_verification_files_argv(const OtzVerification *v, const char *list_path) {
  GPtrArray *argv = g_ptr_array_new();
  add_common(v, argv);
  add_pair(argv, "--tag", v->tag);
  add_pair(argv, "--repository", v->repository);
  add_pair(argv, "--list", list_path);
  g_ptr_array_add(argv, NULL);
  return (char **)g_ptr_array_free(argv, FALSE);
}

/* The first line of the verifier's stderr, which never holds secrets. */
static char *first_line(const char *text, gsize limit) {
  if (text == NULL) return g_strdup("");
  const char *end = strchr(text, '\n');
  gsize length = end != NULL ? (gsize)(end - text) : strlen(text);
  return g_strndup(text, MIN(length, limit));
}

/* Runs argv (argv[0] absolute) without a shell, waits, and stores status and
 * the JSON report. The user's OTZARIA_PINNED_FINGERPRINTS is removed from the
 * environment: only the fingerprints embedded in this build are trusted. */
static gboolean run_verifier(OtzVerification *v, char **argv, const char *what,
                             GCancellable *cancellable, GError **error) {
  v->status = OTZ_VERIFY_NOT_RUN;
  g_clear_pointer(&v->report, g_free);
  g_auto(GStrv) environment = g_get_environ();
  environment = g_environ_unsetenv(environment, "OTZARIA_PINNED_FINGERPRINTS");

  g_autoptr(GSubprocessLauncher) launcher = g_subprocess_launcher_new(
      G_SUBPROCESS_FLAGS_STDOUT_PIPE | G_SUBPROCESS_FLAGS_STDERR_PIPE);
  g_subprocess_launcher_set_environ(launcher, environment);
  g_subprocess_launcher_set_cwd(launcher, v->dir);
  g_autoptr(GError) local = NULL;
  g_autoptr(GSubprocess) process =
      g_subprocess_launcher_spawnv(launcher, (const char *const *)argv, &local);
  if (process == NULL) {
    g_set_error(error, OTZ_ERROR, OTZ_ERROR_VERIFY,
                "cannot start the signature verifier (%s): %s", what, local->message);
    return FALSE;
  }
  g_autofree char *out = NULL;
  g_autofree char *err = NULL;
  if (!g_subprocess_communicate_utf8(process, NULL, cancellable, &out, &err, &local)) {
    g_subprocess_force_exit(process);
    g_subprocess_wait(process, NULL, NULL);
    if (g_error_matches(local, G_IO_ERROR, G_IO_ERROR_CANCELLED))
      g_propagate_error(error, g_steal_pointer(&local));
    else
      g_set_error(error, OTZ_ERROR, OTZ_ERROR_VERIFY,
                  "the signature verifier output could not be read (%s): %s", what,
                  local->message);
    return FALSE;
  }
  v->report = g_steal_pointer(&out);
  if (!g_subprocess_get_if_exited(process)) {
    g_set_error(error, OTZ_ERROR, OTZ_ERROR_VERIFY,
                "the signature verifier was stopped by a signal (%s)", what);
    return FALSE;
  }
  v->status = g_subprocess_get_exit_status(process);
  if (v->status == OTZ_VERIFY_OK) return TRUE;
  g_autofree char *line = first_line(err, 400);
  g_set_error(error, OTZ_ERROR, OTZ_ERROR_VERIFY,
              "signature verification failed (%s): otzaria_verify exit %d%s%s", what,
              v->status, *line != '\0' ? ": " : "", line);
  return FALSE;
}

gboolean otz_verification_check_release(OtzVerification *v, GCancellable *cancellable,
                                        GError **error) {
  g_auto(GStrv) argv = otz_verification_release_argv(v);
  return run_verifier(v, argv, "release", cancellable, error);
}

char *otz_verification_select_library_metadata(
    OtzVerification *v, const char *library_tag,
    const OtzLibraryMetadataOptions *options, gsize *length,
    GCancellable *cancellable, GError **error) {
  if (options == NULL || options->minimum_sequence == 0) return NULL;
  if (options->minimum_sequence < 0 ||
      options->minimum_sequence > G_GINT64_CONSTANT(9007199254740991) ||
      !otz_is_safe_token(library_tag) || v->manifest_path == NULL ||
      (options->document_directory != NULL && !otz_is_safe_token(options->ledger_tag))) {
    g_set_error_literal(error, OTZ_ERROR, OTZ_ERROR_VERIFY,
                        "invalid library metadata configuration");
    return NULL;
  }
  g_autofree char *state = options->state_path != NULL
      ? g_strdup(options->state_path) : otz_library_metadata_state_path();
  g_autofree char *selected = g_build_filename(v->dir, "ledger-selected-manifest.json", NULL);
  if (g_unlink(selected) != 0 && errno != ENOENT) {
    g_set_error_literal(error, OTZ_ERROR, OTZ_ERROR_IO, "cannot discard prior metadata selection");
    return NULL;
  }
  g_autoptr(GPtrArray) args = g_ptr_array_new_with_free_func(g_free);
  g_ptr_array_add(args, g_strdup(v->verifier));
  g_ptr_array_add(args, g_strdup("library-metadata"));
  for (guint i = 0; i < v->fingerprints->len; i++)
    add_pair(args, "--fingerprint", g_ptr_array_index(v->fingerprints, i));
  static const struct { const char *flag, *name; } inputs[] = {
      {"--sums", "SHA256SUMS"}, {"--sums-sig", "SHA256SUMS.asc"},
      {"--sums-key", "otzaria-release-signing-key.asc"}};
  for (gsize i = 0; i < G_N_ELEMENTS(inputs); i++) {
    g_autofree char *path = g_build_filename(v->dir, inputs[i].name, NULL);
    add_pair(args, inputs[i].flag, path);
  }
  add_pair(args, "--manifest", v->manifest_path);
  add_pair(args, "--app-tag", v->tag);
  add_pair(args, "--library-tag", library_tag);
  add_pair(args, "--state", state);
  g_autofree char *minimum = g_strdup_printf("%" G_GINT64_FORMAT, options->minimum_sequence);
  add_pair(args, "--minimum-sequence", minimum);
  add_pair(args, "--output-manifest", selected);
  if (options->document_directory == NULL) {
    g_ptr_array_add(args, g_strdup("--discover"));
  } else {
    static const struct { const char *flag, *name; } documents[] = {
        {"--document", "otzaria-library-metadata.json"},
        {"--document-sig", "otzaria-library-metadata.json.asc"},
        {"--document-key", "otzaria-release-signing-key.asc"}};
    for (gsize i = 0; i < G_N_ELEMENTS(documents); i++) {
      g_autofree char *path = g_build_filename(options->document_directory, documents[i].name, NULL);
      add_pair(args, documents[i].flag, path);
    }
    add_pair(args, "--ledger-tag", options->ledger_tag);
  }
  g_ptr_array_add(args, NULL);
  int release_status = v->status;
  char *release_report = g_steal_pointer(&v->report);
  gboolean accepted = run_verifier(v, (char **)args->pdata, "library metadata", cancellable, error);
  v->status = release_status;
  g_free(v->report);
  v->report = release_report;
  char *data = NULL;
  struct stat st;
  if (accepted) {
    if (g_lstat(selected, &st) != 0 || !S_ISREG(st.st_mode) ||
        st.st_size <= 0 || st.st_size > MAX_SIGNED_LIST)
      g_set_error_literal(error, OTZ_ERROR, OTZ_ERROR_VERIFY, "metadata selection is missing or oversized");
    else
      g_file_get_contents(selected, &data, length, error);
  }
  g_unlink(selected);
  return data;
}

gboolean otz_verification_check_files(OtzVerification *v, const GPtrArray *paths,
                                      GCancellable *cancellable, GError **error) {
  if (paths->len == 0) {
    v->status = OTZ_VERIFY_OK;
    return TRUE;
  }
  GString *list = g_string_new(NULL);
  for (guint i = 0; i < paths->len; i++) {
    const char *path = g_ptr_array_index(paths, i);
    if (strpbrk(path, "\r\n") != NULL || !g_path_is_absolute(path)) {
      g_string_free(list, TRUE);
      v->status = OTZ_VERIFY_NOT_RUN;
      g_set_error(error, OTZ_ERROR, OTZ_ERROR_VERIFY,
                  "a downloaded file has a path the verifier list cannot hold");
      return FALSE;
    }
    g_string_append(list, path);
    g_string_append_c(list, '\n');
  }
  g_autofree char *list_path = g_build_filename(v->dir, LIST_NAME, NULL);
  g_autoptr(GError) local = NULL;
  gboolean written = g_file_set_contents(list_path, list->str, (gssize)list->len, &local);
  g_string_free(list, TRUE);
  if (!written) {
    v->status = OTZ_VERIFY_NOT_RUN;
    g_propagate_error(error, g_steal_pointer(&local));
    return FALSE;
  }
  g_auto(GStrv) argv = otz_verification_files_argv(v, list_path);
  return run_verifier(v, argv, "files", cancellable, error);
}
