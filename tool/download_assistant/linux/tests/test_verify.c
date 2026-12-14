/* Tests of the release signature verification (verify.c and its use by
 * release.c and download.c): enforcement off, the exit-code mapping with fake
 * verifiers, the argument vector, the private directory, and end-to-end runs with
 * the REAL compiled tool/verify/otzaria_verify on the signed test fixtures.
 *
 * The end-to-end tests read OTZARIA_VERIFY_BIN (the compiled verifier) and
 * OTZARIA_SIGNED_FIXTURES (test/update/signature/fixtures/release) and are
 * skipped, with a message, when either is missing. */
#include <glib/gstdio.h>
#include <gio/gio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "download.h"
#include "manifest.h"
#include "otz_common.h"
#include "release.h"
#include "texts.h"
#include "verify.h"

void otz_register_verify_tests(void);

#define FP_A "8CD32ACD090888A803301F6239B67ADB368D2C4C"
#define FP_B "0123456789ABCDEF0123456789ABCDEF01234567"
#define TAG "1.0.0+5"
#define LEGACY_NAME "otzaria-release-manifest.json"
#define HELLO_SHA "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"

/* A manifest the C parser accepts (the signed fixture manifest is the
 * Dart-side one and has no component names). */
static const char *const MINI_MANIFEST =
    "{\"schemaVersion\":1,\"releaseTag\":\"" TAG "\",\"components\":["
    "{\"id\":\"app\",\"name\":\"n\",\"type\":\"application\",\"platform\":\"linux\","
    "\"assets\":[{\"kind\":\"single\",\"repository\":\"Otzaria/otzaria\","
    "\"releaseTag\":\"" TAG "\",\"name\":\"hello.bin\",\"size\":5,\"sha256\":\"" HELLO_SHA
    "\"}]}]}";

/* ------------------------------------------------------------- helpers */

static char *tmp_dir(void) {
  g_autoptr(GError) error = NULL;
  char *dir = g_dir_make_tmp("otz-vtest-XXXXXX", &error);
  g_assert_no_error(error);
  return dir;
}

static void rm_rf(const char *dir) {
  g_autofree char *command = g_strdup_printf("rm -rf '%s'", dir);
  g_assert_cmpint(system(command), ==, 0);
}

static void put(const char *path, const char *data, gssize length) {
  g_autoptr(GError) error = NULL;
  g_assert_true(g_file_set_contents(path, data, length, &error));
  g_assert_no_error(error);
}

static char *slurp(const char *path) {
  char *data = NULL;
  g_autoptr(GError) error = NULL;
  g_assert_true(g_file_get_contents(path, &data, NULL, &error));
  g_assert_no_error(error);
  return data;
}

/* An executable /bin/sh script. */
static char *make_script(const char *dir, const char *name, const char *body) {
  char *path = g_build_filename(dir, name, NULL);
  g_autofree char *text = g_strdup_printf("#!/bin/sh\n%s\n", body);
  put(path, text, -1);
  g_assert_cmpint(g_chmod(path, 0755), ==, 0);
  return path;
}

static int fetch_calls;

/* Stands for the five downloads: dummy signed assets in the directory. */
static gboolean fake_fetch(OtzVerification *verification, GCancellable *cancellable,
                           GError **error) {
  fetch_calls++;
  for (guint i = 0; i < OTZ_SIGNED_ASSET_COUNT; i++) {
    g_autofree char *path =
        g_build_filename(otz_verification_dir(verification), otz_signed_assets[i], NULL);
    put(path, "dummy", -1);
  }
  return TRUE;
}

static gboolean never_fetch(OtzVerification *verification, GCancellable *cancellable,
                            GError **error) {
  g_error("the signed assets must not be downloaded here");
  return FALSE;
}

/* ------------------------------------------------- enforcement off */

static void test_enforced_detection(void) {
  g_assert_false(otz_verify_enforced(NULL));
  g_assert_false(otz_verify_enforced(""));
  g_assert_false(otz_verify_enforced(" \t\n,"));
  g_assert_true(otz_verify_enforced(FP_A));
  g_assert_true(otz_verify_enforced("  " FP_A "  " FP_B));
}

/* No pinned key: the manifest is parsed exactly as before. The verifier is not
 * looked for, no asset is fetched, no directory is created. */
static void test_enforcement_off(void) {
  g_autofree char *root = tmp_dir();
  g_autofree char *marker = g_build_filename(root, "called", NULL);
  g_autofree char *body = g_strdup_printf("echo called > '%s'", marker);
  g_autofree char *fake = make_script(root, "verifier", body);
  g_setenv("OTZARIA_VERIFY_BIN", fake, TRUE);

  g_autoptr(GError) plain_error = NULL;
  g_autoptr(OtzManifest) plain =
      otz_manifest_parse(MINI_MANIFEST, strlen(MINI_MANIFEST), &plain_error);
  g_assert_no_error(plain_error);

  static const char *const off[] = {"", " ", "\n\t", NULL};
  for (gsize i = 0; i < G_N_ELEMENTS(off); i++) {
    const char *message = "unchanged";
    g_autoptr(GError) error = NULL;
    g_autoptr(OtzManifest) manifest = otz_release_parse_manifest(
        off[i], NULL, TAG, LEGACY_NAME, MINI_MANIFEST, strlen(MINI_MANIFEST),
        never_fetch, &message, NULL, &error);
    g_assert_no_error(error);
    g_assert_nonnull(manifest);
    g_assert_null(manifest->verification);
    g_assert_cmpstr(message, ==, "unchanged");
    g_assert_cmpstr(manifest->release_tag, ==, plain->release_tag);
    g_assert_cmpuint(manifest->components->len, ==, plain->components->len);
  }

  /* The same failure as the plain parse, with nothing else added. */
  const char *message = "unchanged";
  g_autoptr(GError) bad = NULL;
  g_assert_null(otz_release_parse_manifest("", NULL, TAG, LEGACY_NAME, "{", 1, never_fetch,
                                           &message, NULL, &bad));
  g_assert_error(bad, OTZ_ERROR, OTZ_ERROR_PARSE);
  g_assert_cmpstr(message, ==, "unchanged");
  g_assert_false(g_file_test(marker, G_FILE_TEST_EXISTS));
  g_unsetenv("OTZARIA_VERIFY_BIN");
  rm_rf(root);
}

/* A job whose manifest carries no verification never calls a verifier. */
static void test_job_without_verification(void) {
  g_autofree char *root = tmp_dir();
  g_autofree char *cache = g_build_filename(root, "cache", NULL);
  g_autofree char *out = g_build_filename(root, "out", NULL);
  g_autofree char *marker = g_build_filename(root, "called", NULL);
  g_mkdir_with_parents(cache, 0755);
  g_autofree char *body = g_strdup_printf("echo called > '%s'; exit 13", marker);
  g_autofree char *fake = make_script(root, "verifier", body);
  g_setenv("OTZARIA_VERIFY_BIN", fake, TRUE);

  g_autoptr(GError) error = NULL;
  g_autoptr(OtzManifest) manifest =
      otz_manifest_parse(MINI_MANIFEST, strlen(MINI_MANIFEST), &error);
  g_assert_no_error(error);
  g_autofree char *cached = g_build_filename(cache, "hello.bin", NULL);
  put(cached, "hello", 5);
  g_assert_true(otz_marker_write(cached, HELLO_SHA, &error));
  g_autoptr(GPtrArray) ids = g_ptr_array_new();
  g_ptr_array_add(ids, (gpointer) "app");
  OtzTarget target = {"linux", "x64", ""};
  g_autoptr(OtzJob) job = otz_job_new(manifest, ids, &target, cache, out, NULL, &error);
  g_assert_no_error(error);
  g_assert_true(otz_job_run(job, NULL, &error));
  g_assert_no_error(error);
  g_autofree char *placed = g_build_filename(out, "hello.bin", NULL);
  g_assert_true(g_file_test(placed, G_FILE_TEST_EXISTS));
  g_assert_false(g_file_test(marker, G_FILE_TEST_EXISTS));
  g_unsetenv("OTZARIA_VERIFY_BIN");
  rm_rf(root);
}

/* ------------------------------------------------ exit-code mapping */

static void test_status_text(void) {
  static const struct {
    int status;
    OtzString text;
  } table[] = {
      {OTZ_VERIFY_UNSIGNED, S_ERR_VERIFY_UNSIGNED},
      {OTZ_VERIFY_BAD_SIGNATURE, S_ERR_VERIFY_SIGNATURE},
      {OTZ_VERIFY_UNTRUSTED_KEY, S_ERR_VERIFY_SIGNATURE},
      {OTZ_VERIFY_MISMATCH, S_ERR_VERIFY_MISMATCH},
      {OTZ_VERIFY_WRONG_RELEASE, S_ERR_VERIFY_RELEASE},
      {OTZ_VERIFY_MALFORMED, S_ERR_VERIFY_RELEASE},
      {OTZ_VERIFY_ROLLBACK, S_ERR_VERIFY_RELEASE},
      {OTZ_VERIFY_USAGE, S_ERR_VERIFY_TOOL},
      {OTZ_VERIFY_UNREADABLE, S_ERR_VERIFY_TOOL},
      {1, S_ERR_VERIFY_TOOL},
      {99, S_ERR_VERIFY_TOOL},
      {OTZ_VERIFY_NOT_RUN, S_ERR_VERIFY_TOOL},
  };
  for (gsize i = 0; i < G_N_ELEMENTS(table); i++)
    g_assert_cmpint(otz_verify_status_text(table[i].status), ==, table[i].text);
}

/* Every exit code of the verifier, from a fake one: only 0 lets the manifest
 * through, and every other code stops with its own sentence. */
static void test_exit_code_to_error(void) {
  static const int codes[] = {0, 2, 3, 10, 11, 12, 13, 14, 15, 16, 1, 99};
  g_autofree char *root = tmp_dir();
  for (gsize i = 0; i < G_N_ELEMENTS(codes); i++) {
    g_autofree char *body = g_strdup_printf(
        "echo '{\"ok\":false}'; echo 'verification failed (x): boom' >&2; exit %d",
        codes[i]);
    g_autofree char *fake = make_script(root, "verifier", body);
    const char *message = NULL;
    g_autoptr(GError) error = NULL;
    OtzManifest *manifest =
        otz_release_parse_manifest(FP_A, fake, TAG, LEGACY_NAME, MINI_MANIFEST,
                                   strlen(MINI_MANIFEST), fake_fetch, &message, NULL, &error);
    if (codes[i] == 0) {
      g_assert_no_error(error);
      g_assert_nonnull(manifest);
      g_assert_nonnull(manifest->verification);
      g_assert_cmpint(otz_verification_status(manifest->verification), ==, 0);
      g_autofree char *dir = g_strdup(otz_verification_dir(manifest->verification));
      g_assert_true(g_file_test(dir, G_FILE_TEST_IS_DIR));
      otz_manifest_free(manifest);
      g_assert_false(g_file_test(dir, G_FILE_TEST_EXISTS));
      continue;
    }
    g_test_message("exit %d", codes[i]);
    g_assert_null(manifest);
    g_assert_error(error, OTZ_ERROR, OTZ_ERROR_VERIFY);
    g_autofree char *expected_code = g_strdup_printf("exit %d", codes[i]);
    g_assert_nonnull(strstr(error->message, expected_code));
    g_assert_nonnull(strstr(error->message, "boom"));
    g_assert_cmpstr(message, ==, otz_tr_hebrew(otz_verify_status_text(codes[i])));
  }
  rm_rf(root);
}

static void test_verifier_killed(void) {
  g_autofree char *root = tmp_dir();
  g_autofree char *fake = make_script(root, "verifier", "kill -9 $$");
  const char *message = NULL;
  g_autoptr(GError) error = NULL;
  g_assert_null(otz_release_parse_manifest(FP_A, fake, TAG, LEGACY_NAME, MINI_MANIFEST,
                                           strlen(MINI_MANIFEST), fake_fetch, &message,
                                           NULL, &error));
  g_assert_error(error, OTZ_ERROR, OTZ_ERROR_VERIFY);
  g_assert_nonnull(strstr(error->message, "signal"));
  g_assert_cmpstr(message, ==, otz_tr_hebrew(S_ERR_VERIFY_TOOL));
  rm_rf(root);
}

/* Enforced and no usable verifier: nothing is downloaded, nothing runs. */
static void test_missing_verifier_refuses(void) {
  g_autofree char *root = tmp_dir();
  g_autofree char *plain = g_build_filename(root, "not-executable", NULL);
  put(plain, "#!/bin/sh\nexit 0\n", -1);
  g_chmod(plain, 0644);
  const char *bad[] = {"/nonexistent/otzaria_verify", plain, "relative/otzaria_verify", root};
  for (gsize i = 0; i < G_N_ELEMENTS(bad); i++) {
    g_setenv("OTZARIA_VERIFY_BIN", bad[i], TRUE);
    const char *message = NULL;
    g_autoptr(GError) error = NULL;
    g_assert_null(otz_release_parse_manifest(FP_A, NULL, TAG, LEGACY_NAME, MINI_MANIFEST,
                                             strlen(MINI_MANIFEST), never_fetch, &message,
                                             NULL, &error));
    g_assert_error(error, OTZ_ERROR, OTZ_ERROR_VERIFY);
    g_assert_cmpstr(message, ==, otz_tr_hebrew(S_ERR_VERIFY_TOOL));
    g_autoptr(GError) direct = NULL;
    g_assert_null(otz_verify_binary_path(&direct));
    g_assert_error(direct, OTZ_ERROR, OTZ_ERROR_VERIFY);
  }
  /* Without the override: next to the running executable; none there. */
  g_unsetenv("OTZARIA_VERIFY_BIN");
  g_autoptr(GError) next_to = NULL;
  g_autofree char *found = otz_verify_binary_path(&next_to);
  if (found == NULL) g_assert_error(next_to, OTZ_ERROR, OTZ_ERROR_VERIFY);

  g_autofree char *good = make_script(root, "otzaria_verify", "exit 0");
  g_setenv("OTZARIA_VERIFY_BIN", good, TRUE);
  g_autoptr(GError) ok = NULL;
  g_autofree char *path = otz_verify_binary_path(&ok);
  g_assert_no_error(ok);
  g_assert_cmpstr(path, ==, good);
  g_unsetenv("OTZARIA_VERIFY_BIN");
  rm_rf(root);
}

/* ------------------------------------------- argv, shell, directory */

static void test_private_directory(void) {
  g_autofree char *root = tmp_dir();
  mode_t old = umask(0);
  g_autoptr(GError) error = NULL;
  g_autofree char *verifier = make_script(root, "verifier", "exit 0");
  OtzVerification *v =
      otz_verification_new(root, FP_A, verifier, "Otzaria/otzaria", TAG, &error);
  umask(old);
  g_assert_no_error(error);
  g_assert_nonnull(v);
  g_autofree char *dir = g_strdup(otz_verification_dir(v));
  g_assert_true(g_str_has_prefix(dir, root));
  struct stat st;
  g_assert_cmpint(stat(dir, &st), ==, 0);
  g_assert_true(S_ISDIR(st.st_mode));
  g_assert_cmpuint(st.st_mode & 07777, ==, 0700);
  g_assert_cmpuint(st.st_uid, ==, getuid());
  g_assert_true(otz_verification_store_manifest(v, LEGACY_NAME, "{}", 2, &error));
  g_assert_no_error(error);
  g_autofree char *copy = g_build_filename(dir, LEGACY_NAME, NULL);
  g_assert_true(g_file_test(copy, G_FILE_TEST_EXISTS));
  otz_verification_free(v);
  g_assert_false(g_file_test(dir, G_FILE_TEST_EXISTS));
  g_assert_true(g_file_test(root, G_FILE_TEST_IS_DIR));

  /* Two verifications never share a directory. */
  OtzVerification *a = otz_verification_new(root, FP_A, verifier, "Otzaria/otzaria", TAG, &error);
  OtzVerification *b = otz_verification_new(root, FP_A, verifier, "Otzaria/otzaria", TAG, &error);
  g_assert_cmpstr(otz_verification_dir(a), !=, otz_verification_dir(b));
  otz_verification_free(a);
  otz_verification_free(b);
  rm_rf(root);
}

static void test_rejects_bad_parameters(void) {
  g_autofree char *root = tmp_dir();
  g_autofree char *verifier = make_script(root, "verifier", "exit 0");
  static const char *const bad_pins[] = {
      "", "ABC", FP_A "00", "8CD32ACD090888A803301F6239B67ADB368D2C4", FP_A " ZZZ",
      "8CD32ACD090888A803301F6239B67ADB368D2C4G", FP_A ";touch-x",
  };
  for (gsize i = 0; i < G_N_ELEMENTS(bad_pins); i++) {
    g_autoptr(GError) error = NULL;
    g_assert_null(
        otz_verification_new(root, bad_pins[i], verifier, "Otzaria/otzaria", TAG, &error));
    g_assert_error(error, OTZ_ERROR, OTZ_ERROR_VERIFY);
  }
  static const char *const bad_tags[] = {"", "a b", "a/b", "..", "x;y", "x\"y"};
  for (gsize i = 0; i < G_N_ELEMENTS(bad_tags); i++) {
    g_autoptr(GError) error = NULL;
    g_assert_null(
        otz_verification_new(root, FP_A, verifier, "Otzaria/otzaria", bad_tags[i], &error));
    g_assert_error(error, OTZ_ERROR, OTZ_ERROR_VERIFY);
  }
  g_autoptr(GError) relative = NULL;
  g_assert_null(
      otz_verification_new(root, FP_A, "verifier", "Otzaria/otzaria", TAG, &relative));
  g_assert_error(relative, OTZ_ERROR, OTZ_ERROR_VERIFY);
  /* Nothing was left behind in the parent. */
  g_autoptr(GDir) listing = g_dir_open(root, 0, NULL);
  const char *entry;
  while ((entry = g_dir_read_name(listing)) != NULL)
    g_assert_cmpstr(entry, ==, "verifier");
  rm_rf(root);
}

static char **lines_of(const char *path) {
  g_autofree char *text = slurp(path);
  g_strchomp(text);
  return g_strsplit(text, "\n", -1);
}

static char **lines_in(const char *dir, const char *name) {
  g_autofree char *path = g_build_filename(dir, name, NULL);
  return lines_of(path);
}

static const char *arg_after(char **argv, const char *flag) {
  for (guint i = 0; argv[i] != NULL; i++)
    if (strcmp(argv[i], flag) == 0) return argv[i + 1];
  return NULL;
}

/* The verifier gets one argument per value: spaces, quotes and shell
 * metacharacters in the directory or in file names are inert. */
static void test_argv_has_no_shell(void) {
  g_autofree char *root = tmp_dir();
  g_autofree char *out = g_build_filename(root, "out", NULL);
  g_mkdir_with_parents(out, 0755);
  g_autofree char *weird =
      g_build_filename(root, "a b'c\"d;$(touch INJECTED)`touch INJECTED`\\y", NULL);
  g_mkdir_with_parents(weird, 0755);
  g_autofree char *body = g_strdup_printf(
      "printf '%%s\\n' \"$@\" > '%s/argv'\n"
      "printf '%%s\\n' \"${OTZARIA_PINNED_FINGERPRINTS-UNSET}\" > '%s/env'\n"
      "prev=\n"
      "for a in \"$@\"; do\n"
      "  if [ \"$prev\" = --list ]; then cp \"$a\" '%s/list'; fi\n"
      "  prev=$a\n"
      "done\n"
      "exit 0",
      out, out, out);
  g_autofree char *verifier = make_script(weird, "ver ifier'.sh", body);

  g_autoptr(GError) error = NULL;
  g_autoptr(OtzVerification) v = otz_verification_new(
      weird, FP_A " 0123456789abcdef0123456789abcdef01234567", verifier,
      "Otzaria/otzaria", TAG, &error);
  g_assert_no_error(error);
  const char *dir = otz_verification_dir(v);
  g_assert_true(otz_verification_store_manifest(v, LEGACY_NAME, "{}", 2, &error));
  /* A pin from the user's environment must not reach the verifier. */
  g_setenv("OTZARIA_PINNED_FINGERPRINTS", "FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF", TRUE);

  g_assert_true(otz_verification_check_release(v, NULL, &error));
  g_assert_no_error(error);

  g_auto(GStrv) seen = lines_in(out, "argv");
  g_auto(GStrv) full = otz_verification_release_argv(v);
  g_assert_cmpstr(full[0], ==, verifier);
  g_assert_cmpuint(g_strv_length(seen), ==, g_strv_length(full) - 1);
  for (guint i = 0; seen[i] != NULL; i++) g_assert_cmpstr(seen[i], ==, full[i + 1]);
  g_assert_cmpstr(seen[0], ==, "verify");

  guint pins = 0;
  for (guint i = 0; seen[i] != NULL; i++) {
    g_assert_false(g_str_has_prefix(seen[i], "--file"));
    if (strcmp(seen[i], "--fingerprint") == 0) {
      pins++;
      /* Normalised to upper case. */
      g_assert_true(strcmp(seen[i + 1], FP_A) == 0 || strcmp(seen[i + 1], FP_B) == 0);
    }
  }
  g_assert_cmpuint(pins, ==, 2);
  g_assert_cmpstr(arg_after(seen, "--tag"), ==, TAG);
  g_assert_cmpstr(arg_after(seen, "--repository"), ==, "Otzaria/otzaria");
  g_autofree char *copy = g_build_filename(dir, LEGACY_NAME, NULL);
  g_assert_cmpstr(arg_after(seen, "--legacy-manifest"), ==, copy);
  static const char *const paths[][2] = {
      {"--sums", "SHA256SUMS"},
      {"--sums-sig", "SHA256SUMS.asc"},
      {"--key", "otzaria-release-signing-key.asc"},
      {"--manifest", "otzaria-release-assets.json"},
      {"--manifest-sig", "otzaria-release-assets.json.asc"},
  };
  for (gsize i = 0; i < G_N_ELEMENTS(paths); i++) {
    g_autofree char *want = g_build_filename(dir, paths[i][1], NULL);
    g_assert_cmpstr(arg_after(seen, paths[i][0]), ==, want);
  }
  g_auto(GStrv) env = lines_in(out, "env");
  g_assert_cmpstr(env[0], ==, "UNSET");

  /* The files check: names with spaces, quotes and metacharacters travel in the
   * list file, never on the command line. */
  g_autofree char *cache = g_build_filename(root, "cache dir 'x'", NULL);
  g_mkdir_with_parents(cache, 0755);
  static const char *const names[] = {
      "we ird'\"$(touch INJECTED).bin", "-rf", "semi;colon&amp|pipe.part-000",
      "back`tick`.bin", "plain.bin",
  };
  g_autoptr(GPtrArray) files = g_ptr_array_new_with_free_func(g_free);
  for (gsize i = 0; i < G_N_ELEMENTS(names); i++) {
    char *path = g_build_filename(cache, names[i], NULL);
    put(path, "x", 1);
    g_ptr_array_add(files, path);
  }
  g_assert_true(otz_verification_check_files(v, files, NULL, &error));
  g_assert_no_error(error);
  g_auto(GStrv) seen_files = lines_in(out, "argv");
  g_autofree char *list_path = g_build_filename(dir, "files.list", NULL);
  g_auto(GStrv) full_files = otz_verification_files_argv(v, list_path);
  g_assert_cmpuint(g_strv_length(seen_files), ==, g_strv_length(full_files) - 1);
  for (guint i = 0; seen_files[i] != NULL; i++)
    g_assert_cmpstr(seen_files[i], ==, full_files[i + 1]);
  g_assert_cmpstr(arg_after(seen_files, "--list"), ==, list_path);
  g_assert_cmpstr(arg_after(seen_files, "--tag"), ==, TAG);
  for (guint i = 0; seen_files[i] != NULL; i++)
    for (guint f = 0; f < files->len; f++)
      g_assert_cmpstr(seen_files[i], !=, g_ptr_array_index(files, f));
  g_auto(GStrv) listed = lines_in(out, "list");
  g_assert_cmpuint(g_strv_length(listed), ==, files->len);
  for (guint i = 0; i < files->len; i++)
    g_assert_cmpstr(listed[i], ==, g_ptr_array_index(files, i));

  /* A path the list cannot hold is refused before anything runs. */
  g_autofree char *argv_file = g_build_filename(out, "argv", NULL);
  g_assert_cmpint(g_unlink(argv_file), ==, 0);
  g_autoptr(GPtrArray) newline = g_ptr_array_new_with_free_func(g_free);
  g_ptr_array_add(newline, g_build_filename(cache, "two\nlines", NULL));
  g_autoptr(GError) refused = NULL;
  g_assert_false(otz_verification_check_files(v, newline, NULL, &refused));
  g_assert_error(refused, OTZ_ERROR, OTZ_ERROR_VERIFY);
  g_autoptr(GPtrArray) relative = g_ptr_array_new_with_free_func(g_free);
  g_ptr_array_add(relative, g_strdup("relative.bin"));
  g_autoptr(GError) refused_relative = NULL;
  g_assert_false(otz_verification_check_files(v, relative, NULL, &refused_relative));
  g_assert_error(refused_relative, OTZ_ERROR, OTZ_ERROR_VERIFY);
  g_assert_false(g_file_test(argv_file, G_FILE_TEST_EXISTS));
  g_autoptr(GPtrArray) none = g_ptr_array_new();
  g_assert_true(otz_verification_check_files(v, none, NULL, &error));
  g_assert_false(g_file_test(argv_file, G_FILE_TEST_EXISTS));

  /* Nothing was executed by a shell. */
  g_autofree char *i1 = g_build_filename(root, "INJECTED", NULL);
  g_autofree char *i2 = g_build_filename(weird, "INJECTED", NULL);
  g_autofree char *i3 = g_build_filename(dir, "INJECTED", NULL);
  g_autofree char *i4 = g_build_filename(cache, "INJECTED", NULL);
  g_assert_false(g_file_test(i1, G_FILE_TEST_EXISTS));
  g_assert_false(g_file_test(i2, G_FILE_TEST_EXISTS));
  g_assert_false(g_file_test(i3, G_FILE_TEST_EXISTS));
  g_assert_false(g_file_test(i4, G_FILE_TEST_EXISTS));
  g_assert_false(g_file_test("INJECTED", G_FILE_TEST_EXISTS));
  g_unsetenv("OTZARIA_PINNED_FINGERPRINTS");
  rm_rf(root);
}

/* ------------------------------------------------- the signed assets */

static GPtrArray *get_urls;
static const char *get_missing;      /* answered with HTTP 404 */
static const char *get_network_fail; /* answered with a network error */
static const char *swap_from, *swap_to;
static const char *fixtures_dir; /* NULL: content is made up */

static GBytes *fake_getter(const char *url, gsize max_size, GCancellable *cancellable,
                           GError **error) {
  g_ptr_array_add(get_urls, g_strdup(url));
  const char *name = strrchr(url, '/') + 1;
  if (get_missing != NULL && strcmp(name, get_missing) == 0) {
    g_set_error(error, OTZ_ERROR, OTZ_ERROR_HTTP, "HTTP 404 from %s", url);
    return NULL;
  }
  if (get_network_fail != NULL && strcmp(name, get_network_fail) == 0) {
    g_set_error_literal(error, OTZ_ERROR, OTZ_ERROR_NETWORK, "connection lost");
    return NULL;
  }
  if (fixtures_dir != NULL) {
    const char *file = swap_from != NULL && strcmp(name, swap_from) == 0 ? swap_to : name;
    g_autofree char *path = g_build_filename(fixtures_dir, file, NULL);
    char *data = NULL;
    gsize length = 0;
    if (!g_file_get_contents(path, &data, &length, error)) return NULL;
    return g_bytes_new_take(data, length);
  }
  g_autofree char *text = g_strdup_printf("content of %s", name);
  return g_bytes_new(text, strlen(text));
}

static void getter_reset(void) {
  g_clear_pointer(&get_urls, g_ptr_array_unref);
  get_urls = g_ptr_array_new_with_free_func(g_free);
  get_missing = get_network_fail = swap_from = swap_to = fixtures_dir = NULL;
  otz_verification_set_getter(fake_getter);
}

static void getter_done(void) {
  otz_verification_set_getter(NULL);
  g_clear_pointer(&get_urls, g_ptr_array_unref);
  get_missing = get_network_fail = swap_from = swap_to = fixtures_dir = NULL;
}

/* The five assets come from the release of the tag, "+" percent-encoded; a
 * missing one is a verification failure (status 10), not a fallback; a network
 * failure keeps its own error. */
static void test_fetch_signed_assets(void) {
  g_autofree char *root = tmp_dir();
  g_autofree char *verifier = make_script(root, "verifier", "exit 0");
  getter_reset();
  g_autoptr(GError) error = NULL;
  g_autoptr(OtzVerification) v =
      otz_verification_new(root, FP_A, verifier, "Otzaria/otzaria", TAG, &error);
  g_assert_no_error(error);
  g_assert_true(otz_verification_fetch(v, NULL, &error));
  g_assert_no_error(error);
  g_assert_cmpuint(get_urls->len, ==, OTZ_SIGNED_ASSET_COUNT);
  for (guint i = 0; i < OTZ_SIGNED_ASSET_COUNT; i++) {
    g_autofree char *want = g_strdup_printf(
        "https://github.com/Otzaria/otzaria/releases/download/1.0.0%%2B5/%s",
        otz_signed_assets[i]);
    g_assert_cmpstr(g_ptr_array_index(get_urls, i), ==, want);
    g_autofree char *path = g_build_filename(otz_verification_dir(v), otz_signed_assets[i], NULL);
    g_autofree char *text = slurp(path);
    g_autofree char *expected = g_strdup_printf("content of %s", otz_signed_assets[i]);
    g_assert_cmpstr(text, ==, expected);
  }

  for (guint i = 0; i < OTZ_SIGNED_ASSET_COUNT; i++) {
    getter_reset();
    get_missing = otz_signed_assets[i];
    g_autoptr(OtzVerification) w =
        otz_verification_new(root, FP_A, verifier, "Otzaria/otzaria", TAG, &error);
    g_autoptr(GError) failure = NULL;
    g_assert_false(otz_verification_fetch(w, NULL, &failure));
    g_assert_error(failure, OTZ_ERROR, OTZ_ERROR_VERIFY);
    g_assert_cmpint(otz_verification_status(w), ==, OTZ_VERIFY_UNSIGNED);
    g_assert_cmpuint(get_urls->len, ==, i + 1); /* stops at the first missing one */
  }

  getter_reset();
  get_network_fail = "SHA256SUMS.asc";
  g_autoptr(OtzVerification) n =
      otz_verification_new(root, FP_A, verifier, "Otzaria/otzaria", TAG, &error);
  g_autoptr(GError) network = NULL;
  g_assert_false(otz_verification_fetch(n, NULL, &network));
  g_assert_error(network, OTZ_ERROR, OTZ_ERROR_NETWORK);
  g_assert_cmpint(otz_verification_status(n), ==, OTZ_VERIFY_NOT_RUN);

  /* Through the manifest entry point: the verifier never runs. */
  g_autofree char *marker = g_build_filename(root, "called", NULL);
  g_autofree char *body = g_strdup_printf("echo called > '%s'", marker);
  g_autofree char *spy = make_script(root, "spy", body);
  getter_reset();
  get_missing = "SHA256SUMS.asc";
  const char *message = NULL;
  g_autoptr(GError) direct = NULL;
  g_assert_null(otz_release_parse_manifest(FP_A, spy, TAG, LEGACY_NAME, MINI_MANIFEST,
                                           strlen(MINI_MANIFEST), NULL, &message, NULL,
                                           &direct));
  g_assert_error(direct, OTZ_ERROR, OTZ_ERROR_VERIFY);
  g_assert_cmpstr(message, ==, otz_tr_hebrew(S_ERR_VERIFY_UNSIGNED));
  g_assert_false(g_file_test(marker, G_FILE_TEST_EXISTS));
  getter_done();
  rm_rf(root);
}

/* The real HTTP code refuses a URL outside the allowed organization before any
 * network access; enforced, that is "not signed", never a way around it. */
static void test_blocked_signed_asset_is_unsigned(void) {
  g_autofree char *root = tmp_dir();
  g_autofree char *verifier = make_script(root, "verifier", "exit 0");
  otz_verification_set_getter(NULL);
  otz_set_allowed_owner("SomeoneElse");
  g_autoptr(GError) error = NULL;
  g_autoptr(OtzVerification) v =
      otz_verification_new(root, FP_A, verifier, "Otzaria/otzaria", TAG, &error);
  g_assert_false(otz_verification_fetch(v, NULL, &error));
  g_assert_error(error, OTZ_ERROR, OTZ_ERROR_VERIFY);
  g_assert_cmpint(otz_verification_status(v), ==, OTZ_VERIFY_UNSIGNED);
  otz_set_allowed_owner("Otzaria");
  rm_rf(root);
}

/* ------------------------------------------------------------ jobs */

typedef struct {
  char *root, *cache, *out;
} JobEnv;

static void job_env_init(JobEnv *e) {
  e->root = tmp_dir();
  e->cache = g_build_filename(e->root, "cache", NULL);
  e->out = g_build_filename(e->root, "out", NULL);
  g_mkdir_with_parents(e->cache, 0755);
}

static void job_env_clear(JobEnv *e) {
  rm_rf(e->root);
  g_free(e->root);
  g_free(e->cache);
  g_free(e->out);
}

/* A file of the cache that counts as downloaded and verified against the manifest. */
static char *seed_cache(const JobEnv *e, const char *name, const char *data, gsize length) {
  char *path = g_build_filename(e->cache, name, NULL);
  put(path, data, (gssize)length);
  g_autofree char *sha = g_compute_checksum_for_data(G_CHECKSUM_SHA256, (const guchar *)data, length);
  g_autoptr(GError) error = NULL;
  g_assert_true(otz_marker_write(path, sha, &error));
  g_assert_no_error(error);
  return path;
}

#define WORLD_SHA "486ea46224d1bb4fb680f34f7c9ad96a8f24ec88be73ea8e5a6c65260e9cb8a7"

static const char *const TWO_REPOS_MANIFEST =
    "{\"schemaVersion\":1,\"components\":["
    "{\"id\":\"app\",\"name\":\"n\",\"type\":\"application\",\"platform\":\"linux\","
    "\"assets\":[{\"kind\":\"single\",\"repository\":\"Otzaria/otzaria\","
    "\"releaseTag\":\"" TAG "\",\"name\":\"hello.bin\",\"size\":5,\"sha256\":\"" HELLO_SHA
    "\"}]},"
    "{\"id\":\"data\",\"name\":\"n\",\"type\":\"semantic-vectors\","
    "\"assets\":[{\"kind\":\"single\",\"repository\":\"Otzaria/SeforimLibrary\","
    "\"releaseTag\":\"vectors-v30\",\"name\":\"world.bin\",\"size\":5,\"sha256\":\"" WORLD_SHA
    "\"}]}]}";

static OtzJob *two_repo_job(const JobEnv *e, OtzManifest **manifest_out,
                            GPtrArray **ids_out) {
  g_autoptr(GError) error = NULL;
  *manifest_out = otz_manifest_parse(TWO_REPOS_MANIFEST, strlen(TWO_REPOS_MANIFEST), &error);
  g_assert_no_error(error);
  *ids_out = g_ptr_array_new();
  g_ptr_array_add(*ids_out, (gpointer) "app");
  g_ptr_array_add(*ids_out, (gpointer) "data");
  OtzTarget target = {"linux", "x64", ""};
  OtzJob *job = otz_job_new(*manifest_out, *ids_out, &target, e->cache, e->out, NULL, &error);
  g_assert_no_error(error);
  return job;
}

/* Only the files of the verified release (repository and tag) go to the
 * verifier; the library's own files are authenticated only through the manifest. */
static void test_job_checks_only_the_verified_release(void) {
  JobEnv e;
  job_env_init(&e);
  g_autofree char *out = g_build_filename(e.root, "seen", NULL);
  g_mkdir_with_parents(out, 0755);
  g_autofree char *body = g_strdup_printf(
      "prev=; for a in \"$@\"; do if [ \"$prev\" = --list ]; then cp \"$a\" '%s/list'; fi; "
      "prev=$a; done; exit 0",
      out);
  g_autofree char *fake = make_script(e.root, "verifier", body);
  g_autofree char *hello = seed_cache(&e, "hello.bin", "hello", 5);
  g_autofree char *world = seed_cache(&e, "world.bin", "world", 5);

  g_autoptr(GError) error = NULL;
  g_autoptr(OtzVerification) v =
      otz_verification_new(NULL, FP_A, fake, "Otzaria/otzaria", TAG, &error);
  g_assert_no_error(error);
  OtzManifest *manifest;
  GPtrArray *ids;
  g_autoptr(OtzJob) job = two_repo_job(&e, &manifest, &ids);
  otz_job_set_verification(job, v);
  g_assert_true(otz_job_run(job, NULL, &error));
  g_assert_no_error(error);
  g_auto(GStrv) listed = lines_in(out, "list");
  g_assert_cmpuint(g_strv_length(listed), ==, 1);
  g_assert_cmpstr(listed[0], ==, hello);
  g_assert_cmpstr(listed[0], !=, world);
  g_autofree char *placed_hello = g_build_filename(otz_job_output_dir(job), "hello.bin", NULL);
  g_autofree char *placed_world = g_build_filename(otz_job_output_dir(job), "world.bin", NULL);
  g_assert_true(g_file_test(placed_hello, G_FILE_TEST_EXISTS));
  g_assert_true(g_file_test(placed_world, G_FILE_TEST_EXISTS));
  otz_manifest_free(manifest);
  g_ptr_array_unref(ids);
  job_env_clear(&e);
}

static void test_external_cache_does_not_trust_marker(void) {
  JobEnv e;
  job_env_init(&e);
  g_autofree char *fake = make_script(e.root, "verifier", "exit 0");
  g_autofree char *hello = seed_cache(&e, "hello.bin", "hello", 5);
  g_autofree char *world = seed_cache(&e, "world.bin", "other", 5);
  g_assert_true(otz_marker_write(world, WORLD_SHA, NULL));
  g_assert_true(otz_marker_matches(world, WORLD_SHA, 5));
  g_autoptr(GError) error = NULL;
  g_autoptr(OtzVerification) verification = otz_verification_new(NULL, FP_A, fake, "Otzaria/otzaria", TAG, &error);
  OtzManifest *manifest;
  GPtrArray *ids;
  g_autoptr(OtzJob) job = two_repo_job(&e, &manifest, &ids);
  otz_job_set_verification(job, verification);
  g_assert_false(otz_job_run(job, NULL, &error));
  g_assert_error(error, OTZ_ERROR, OTZ_ERROR_VERIFY);
  g_assert_cmpint(otz_job_failure(job), ==, OTZ_FAILURE_UNVERIFIED);
  g_assert_false(g_file_test(world, G_FILE_TEST_EXISTS));
  g_autofree char *destination = g_build_filename(otz_job_output_dir(job), "world.bin", NULL);
  g_assert_false(g_file_test(destination, G_FILE_TEST_EXISTS));
  otz_manifest_free(manifest);
  g_ptr_array_unref(ids);
  job_env_clear(&e);
}

/* The verifier's negative verdicts (10..16) delete the checked files and hand
 * nothing over; a verifier that could not run keeps them for a retry. */
static void test_job_verdicts(void) {
  static const int codes[] = {10, 11, 12, 13, 14, 15, 16, 2, 3, 1, 99};
  for (gsize i = 0; i < G_N_ELEMENTS(codes); i++) {
    JobEnv e;
    job_env_init(&e);
    g_autofree char *body = g_strdup_printf("echo 'boom' >&2; exit %d", codes[i]);
    g_autofree char *fake = make_script(e.root, "verifier", body);
    g_autofree char *hello = seed_cache(&e, "hello.bin", "hello", 5);
    g_autofree char *world = seed_cache(&e, "world.bin", "world", 5);
    g_autofree char *hello_marker = g_strconcat(hello, ".sha256", NULL);

    g_autoptr(GError) error = NULL;
    g_autoptr(OtzVerification) v =
        otz_verification_new(NULL, FP_A, fake, "Otzaria/otzaria", TAG, &error);
    OtzManifest *manifest;
    GPtrArray *ids;
    g_autoptr(OtzJob) job = two_repo_job(&e, &manifest, &ids);
    otz_job_set_verification(job, v);
    g_test_message("verifier exit %d", codes[i]);
    g_assert_false(otz_job_run(job, NULL, &error));
    g_assert_error(error, OTZ_ERROR, OTZ_ERROR_VERIFY);
    g_assert_cmpint(otz_job_failure(job), ==, OTZ_FAILURE_UNVERIFIED);
    g_assert_cmpint(otz_job_verify_text(job), ==, otz_verify_status_text(codes[i]));
    gboolean deleted = codes[i] >= 10 && codes[i] <= 16;
    g_assert_cmpint(g_file_test(hello, G_FILE_TEST_EXISTS), ==, !deleted);
    g_assert_cmpint(g_file_test(hello_marker, G_FILE_TEST_EXISTS), ==, !deleted);
    /* The library's file is not covered by the verdict, and nothing is placed. */
    g_assert_true(g_file_test(world, G_FILE_TEST_EXISTS));
    g_autofree char *placed = g_build_filename(otz_job_output_dir(job), "hello.bin", NULL);
    g_assert_false(g_file_test(placed, G_FILE_TEST_EXISTS));
    otz_manifest_free(manifest);
    g_ptr_array_unref(ids);
    job_env_clear(&e);
  }
}

/* ------------------------------------------- real verifier, real fixtures */

static const char *e2e_verifier;
static const char *e2e_fixtures;

/* The other tests set and unset OTZARIA_VERIFY_BIN for themselves, so the values
 * the run started with are kept at registration. */
static char *start_verifier;
static char *start_fixtures;

static gboolean e2e_available(void) {
  e2e_verifier = start_verifier;
  e2e_fixtures = start_fixtures;
  if (e2e_verifier == NULL || *e2e_verifier == '\0' || e2e_fixtures == NULL ||
      *e2e_fixtures == '\0') {
    g_test_skip("OTZARIA_VERIFY_BIN and OTZARIA_SIGNED_FIXTURES are not set: the "
                "end-to-end signature tests need the compiled otzaria_verify and "
                "test/update/signature/fixtures/release");
    return FALSE;
  }
  g_assert_true(g_path_is_absolute(e2e_verifier));
  g_assert_true(g_file_test(e2e_verifier, G_FILE_TEST_IS_EXECUTABLE));
  g_assert_true(g_file_test(e2e_fixtures, G_FILE_TEST_IS_DIR));
  return TRUE;
}

static char *fixture_text(const char *name) {
  g_autofree char *path = g_build_filename(e2e_fixtures, name, NULL);
  return slurp(path);
}

static char *fixture_pin(const char *name) {
  char *text = fixture_text(name);
  return g_strstrip(text);
}

/* The whole release check against the fixtures: the five signed assets through
 * the (fake) network layer, the legacy manifest bytes, the real verifier. Returns
 * the verifier status, OTZ_VERIFY_UNSIGNED when an asset is missing. */
static int e2e_release(const char *tag, const char *pin_file, const char *legacy_fixture,
                       char **report) {
  g_autofree char *pin = fixture_pin(pin_file);
  g_autoptr(GError) error = NULL;
  g_autoptr(OtzVerification) v =
      otz_verification_new(NULL, pin, e2e_verifier, "Otzaria/otzaria", tag, &error);
  g_assert_no_error(error);
  fixtures_dir = e2e_fixtures;
  otz_verification_set_getter(fake_getter);
  gboolean ok = otz_verification_fetch(v, NULL, &error);
  if (ok) {
    g_autofree char *legacy = fixture_text(legacy_fixture);
    g_assert_true(otz_verification_store_manifest(v, LEGACY_NAME, legacy, strlen(legacy), &error));
    ok = otz_verification_check_release(v, NULL, &error);
  }
  int status = otz_verification_status(v);
  g_assert_cmpint(ok, ==, status == OTZ_VERIFY_OK);
  if (report != NULL)
    *report = g_strdup(otz_verification_report(v) != NULL ? otz_verification_report(v) : "");
  if (!ok) g_assert_error(error, OTZ_ERROR, OTZ_ERROR_VERIFY);
  return status;
}

static void test_e2e_release(void) {
  if (!e2e_available()) return;
  getter_reset();
  g_autofree char *report = NULL;

  g_assert_cmpint(e2e_release(TAG, "key.fingerprint", LEGACY_NAME, &report), ==, 0);
  g_assert_nonnull(strstr(report, "\"ok\":true"));
  g_assert_nonnull(strstr(report, "\"tag\":\"1.0.0+5\""));
  g_assert_nonnull(strstr(report, "\"legacyManifest\""));
  g_autofree char *good_pin = fixture_pin("key.fingerprint");
  g_assert_nonnull(strstr(report, good_pin));

  /* Signed by the attacker's key: not the signature of the release key. */
  swap_from = "SHA256SUMS.asc";
  swap_to = "SHA256SUMS.attacker.asc";
  g_assert_cmpint(e2e_release(TAG, "key.fingerprint", LEGACY_NAME, NULL), ==,
                  OTZ_VERIFY_BAD_SIGNATURE);
  swap_from = swap_to = NULL;

  /* The right signature, but the pin is another key. */
  g_assert_cmpint(e2e_release(TAG, "attacker-key.fingerprint", LEGACY_NAME, NULL), ==,
                  OTZ_VERIFY_UNTRUSTED_KEY);

  /* Another tag than the signed one. */
  g_assert_cmpint(e2e_release("9.9.9+1", "key.fingerprint", LEGACY_NAME, NULL), ==,
                  OTZ_VERIFY_WRONG_RELEASE);

  /* The legacy manifest is not the signed one: its digest disagrees. */
  g_assert_cmpint(e2e_release(TAG, "key.fingerprint",
                              "otzaria-release-manifest.tampered.json", NULL),
                  ==, OTZ_VERIFY_MISMATCH);

  /* A missing signature asset, whichever it is: failure, never a fallback. */
  for (guint i = 0; i < OTZ_SIGNED_ASSET_COUNT; i++) {
    get_missing = otz_signed_assets[i];
    g_test_message("missing %s", get_missing);
    g_assert_cmpint(e2e_release(TAG, "key.fingerprint", LEGACY_NAME, NULL), ==,
                    OTZ_VERIFY_UNSIGNED);
    get_missing = NULL;
  }
  getter_done();
}

/* A manifest in the shape the assistant parses, for the fixture files: the
 * single exe and the two parts, with the digests of the given contents. */
static char *fixture_job_manifest(const char *exe, gsize exe_len, const char *p1,
                                  gsize p1_len, const char *p2, gsize p2_len) {
  g_autofree char *exe_sha =
      g_compute_checksum_for_data(G_CHECKSUM_SHA256, (const guchar *)exe, exe_len);
  g_autofree char *p1_sha =
      g_compute_checksum_for_data(G_CHECKSUM_SHA256, (const guchar *)p1, p1_len);
  g_autofree char *p2_sha =
      g_compute_checksum_for_data(G_CHECKSUM_SHA256, (const guchar *)p2, p2_len);
  g_autoptr(GChecksum) whole = g_checksum_new(G_CHECKSUM_SHA256);
  g_checksum_update(whole, (const guchar *)p1, (gssize)p1_len);
  g_checksum_update(whole, (const guchar *)p2, (gssize)p2_len);
  return g_strdup_printf(
      "{\"schemaVersion\":1,\"releaseTag\":\"" TAG "\",\"components\":["
      "{\"id\":\"app\",\"name\":\"n\",\"type\":\"application\",\"platform\":\"linux\","
      "\"assets\":[{\"kind\":\"single\",\"repository\":\"Otzaria/otzaria\","
      "\"releaseTag\":\"" TAG "\",\"name\":\"otzaria-windows.exe\",\"size\":%" G_GSIZE_FORMAT
      ",\"sha256\":\"%s\"}]},"
      "{\"id\":\"lib\",\"name\":\"n\",\"type\":\"library\","
      "\"assets\":[{\"kind\":\"split\",\"repository\":\"Otzaria/otzaria\","
      "\"releaseTag\":\"" TAG "\",\"name\":\"otzaria-library.bin\",\"size\":%" G_GSIZE_FORMAT
      ",\"sha256\":\"%s\",\"parts\":["
      "{\"name\":\"otzaria-library.part-001\",\"size\":%" G_GSIZE_FORMAT ",\"sha256\":\"%s\"},"
      "{\"name\":\"otzaria-library.part-002\",\"size\":%" G_GSIZE_FORMAT ",\"sha256\":\"%s\"}"
      "]}]}]}",
      exe_len, exe_sha, p1_len + p2_len, g_checksum_get_string(whole), p1_len, p1_sha, p2_len,
      p2_sha);
}

/* The whole flow of a job with the real verifier: the parts are checked one by
 * one against the signed SHA256SUMS before they are joined, the joined file
 * against the manifest that was verified. With `tamper`, the first part is not
 * what was signed even though the (unsigned) job manifest agrees with it. */
static void run_e2e_job(gboolean tamper) {
  JobEnv e;
  job_env_init(&e);
  gsize exe_len, p1_len, p2_len;
  g_autofree char *exe_path = g_build_filename(e2e_fixtures, "otzaria-windows.exe", NULL);
  g_autofree char *p1_path = g_build_filename(e2e_fixtures, "otzaria-library.part-001", NULL);
  g_autofree char *p2_path = g_build_filename(e2e_fixtures, "otzaria-library.part-002", NULL);
  g_autoptr(GError) error = NULL;
  g_autofree char *exe = NULL;
  g_autofree char *p1 = NULL;
  g_autofree char *p2 = NULL;
  g_assert_true(g_file_get_contents(exe_path, &exe, &exe_len, &error));
  g_assert_true(g_file_get_contents(p1_path, &p1, &p1_len, &error));
  g_assert_true(g_file_get_contents(p2_path, &p2, &p2_len, &error));
  if (tamper) memset(p1, 'X', p1_len);

  g_autofree char *manifest_json =
      fixture_job_manifest(exe, exe_len, p1, p1_len, p2, p2_len);
  g_autoptr(OtzManifest) manifest =
      otz_manifest_parse(manifest_json, strlen(manifest_json), &error);
  g_assert_no_error(error);
  g_autofree char *c_exe = seed_cache(&e, "otzaria-windows.exe", exe, exe_len);
  g_autofree char *c_p1 = seed_cache(&e, "otzaria-library.part-001", p1, p1_len);
  g_autofree char *c_p2 = seed_cache(&e, "otzaria-library.part-002", p2, p2_len);

  /* The release verification, exactly as the manifest load does it. */
  g_autofree char *pin = fixture_pin("key.fingerprint");
  g_autoptr(OtzVerification) v =
      otz_verification_new(NULL, pin, e2e_verifier, "Otzaria/otzaria", TAG, &error);
  g_assert_no_error(error);
  getter_reset();
  fixtures_dir = e2e_fixtures;
  g_assert_true(otz_verification_fetch(v, NULL, &error));
  g_autofree char *legacy = fixture_text(LEGACY_NAME);
  g_assert_true(otz_verification_store_manifest(v, LEGACY_NAME, legacy, strlen(legacy), &error));
  g_assert_true(otz_verification_check_release(v, NULL, &error));
  g_assert_no_error(error);
  getter_done();

  g_autoptr(GPtrArray) ids = g_ptr_array_new();
  g_ptr_array_add(ids, (gpointer) "app");
  g_ptr_array_add(ids, (gpointer) "lib");
  OtzTarget target = {"linux", "x64", ""};
  g_autoptr(OtzJob) job = otz_job_new(manifest, ids, &target, e.cache, e.out, NULL, &error);
  g_assert_no_error(error);
  otz_job_set_verification(job, v);
  gboolean ok = otz_job_run(job, NULL, &error);

  g_autofree char *out_exe = g_build_filename(otz_job_output_dir(job), "otzaria-windows.exe", NULL);
  g_autofree char *out_lib = g_build_filename(otz_job_output_dir(job), "otzaria-library.bin", NULL);
  if (!tamper) {
    g_assert_no_error(error);
    g_assert_true(ok);
    g_autofree char *joined = slurp(out_lib);
    g_autofree char *want = g_strconcat(p1, p2, NULL);
    g_assert_cmpstr(joined, ==, want);
    g_assert_true(g_file_test(out_exe, G_FILE_TEST_EXISTS));
    const char *report = otz_verification_report(v);
    g_assert_nonnull(report);
    g_assert_nonnull(strstr(report, "\"ok\":true"));
    g_assert_nonnull(strstr(report, "otzaria-library.part-001"));
    g_assert_nonnull(strstr(report, "otzaria-library.part-002"));
    g_assert_nonnull(strstr(report, "otzaria-windows.exe"));
  } else {
    g_assert_false(ok);
    g_assert_error(error, OTZ_ERROR, OTZ_ERROR_VERIFY);
    g_assert_cmpint(otz_verification_status(v), ==, OTZ_VERIFY_MISMATCH);
    g_assert_cmpint(otz_job_failure(job), ==, OTZ_FAILURE_UNVERIFIED);
    g_assert_cmpint(otz_job_verify_text(job), ==, S_ERR_VERIFY_MISMATCH);
    g_assert_false(g_file_test(c_p1, G_FILE_TEST_EXISTS));
    g_assert_false(g_file_test(c_exe, G_FILE_TEST_EXISTS));
    g_assert_false(g_file_test(out_exe, G_FILE_TEST_EXISTS));
    g_assert_false(g_file_test(out_lib, G_FILE_TEST_EXISTS));
  }
  g_assert_nonnull(c_p2);
  job_env_clear(&e);
}

static void test_e2e_job_good(void) {
  if (!e2e_available()) return;
  run_e2e_job(FALSE);
}

static void test_e2e_job_tampered_part(void) {
  if (!e2e_available()) return;
  run_e2e_job(TRUE);
}

void otz_register_verify_tests(void) {
  start_verifier = g_strdup(g_getenv("OTZARIA_VERIFY_BIN"));
  start_fixtures = g_strdup(g_getenv("OTZARIA_SIGNED_FIXTURES"));
  g_test_add_func("/verify/enforced-detection", test_enforced_detection);
  g_test_add_func("/verify/off-no-verifier-call", test_enforcement_off);
  g_test_add_func("/verify/off-job-no-verifier-call", test_job_without_verification);
  g_test_add_func("/verify/status-text", test_status_text);
  g_test_add_func("/verify/exit-code-to-error", test_exit_code_to_error);
  g_test_add_func("/verify/verifier-killed", test_verifier_killed);
  g_test_add_func("/verify/missing-verifier-refuses", test_missing_verifier_refuses);
  g_test_add_func("/verify/private-directory", test_private_directory);
  g_test_add_func("/verify/rejects-bad-parameters", test_rejects_bad_parameters);
  g_test_add_func("/verify/argv-has-no-shell", test_argv_has_no_shell);
  g_test_add_func("/verify/fetch-signed-assets", test_fetch_signed_assets);
  g_test_add_func("/verify/blocked-asset-is-unsigned", test_blocked_signed_asset_is_unsigned);
  g_test_add_func("/verify/job-checks-only-verified-release",
                  test_job_checks_only_the_verified_release);
  g_test_add_func("/verify/job-verdicts", test_job_verdicts);
  g_test_add_func("/verify/external-cache-rehash", test_external_cache_does_not_trust_marker);
  g_test_add_func("/verify-e2e/release", test_e2e_release);
  g_test_add_func("/verify-e2e/job-good", test_e2e_job_good);
  g_test_add_func("/verify-e2e/job-tampered-part", test_e2e_job_tampered_part);
}
