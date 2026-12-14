#include <glib/gstdio.h>
#include <string.h>
#include "otz_common.h"
#include "paths.h"
#include "release.h"
#include "verify.h"

#define TEST_PIN "8CD32ACD090888A803301F6239B67ADB368D2C4C"
#define TEST_TAG "1.0.0+5"
#define MANIFEST_NAME "otzaria-release-manifest.json"
#define MANIFEST_FORMAT "{\"schemaVersion\":1,\"releaseTag\":\"1.0.0+5\",\"releaseVersion\":\"1.0.0\",\"libraryReleaseTag\":\"v42\",\"components\":[" \
  "{\"id\":\"app\",\"name\":\"app\",\"type\":\"application\",\"assets\":[{\"kind\":\"single\",\"repository\":\"Otzaria/otzaria\",\"releaseTag\":\"1.0.0+5\",\"name\":\"app.bin\",\"size\":5,\"sha256\":\"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\"}]}," \
  "{\"id\":\"%s\",\"name\":\"model\",\"type\":\"semantic-model\",\"assets\":[{\"kind\":\"single\",\"repository\":\"Otzaria/SeforimLibrary\",\"releaseTag\":\"v42\",\"name\":\"model.bin\",\"size\":5,\"sha256\":\"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\"}]}]}"

static char *compiled_verifier, *assistant_fixtures;

static char *new_directory(void) {
  GError *error = NULL;
  char *dir = g_dir_make_tmp("otz-metadata-XXXXXX", &error);
  g_assert_no_error(error);
  return dir;
}

static void remove_directory(const char *dir) {
  const char *argv[] = {"/bin/rm", "-rf", "--", dir, NULL};
  GError *error = NULL;
  gint status;
  g_assert_true(g_spawn_sync(NULL, (char **)argv, NULL, G_SPAWN_DEFAULT, NULL, NULL, NULL, NULL, &status, &error));
  g_assert_no_error(error);
  g_assert_true(g_spawn_check_wait_status(status, &error));
  g_assert_no_error(error);
}

static char *read_text(const char *path) {
  char *data = NULL;
  GError *error = NULL;
  g_assert_true(g_file_get_contents(path, &data, NULL, &error));
  g_assert_no_error(error);
  return data;
}

static gboolean no_assets(OtzVerification *verification, GCancellable *cancellable, GError **error) {
  return TRUE;
}

static void test_selection_and_fallback(void) {
  g_autofree char *root = new_directory();
  g_autofree char *script = g_build_filename(root, "fake verifier", NULL);
  g_autofree char *args = g_build_filename(root, "args", NULL);
  g_autofree char *source = g_build_filename(root, "selected-source.json", NULL);
  g_autofree char *state = g_build_filename(root, "מצב קבוע [1]", "state.json", NULL);
  g_autofree char *permanent = g_strdup_printf(MANIFEST_FORMAT, "old-model");
  g_autofree char *selected = g_strdup_printf(MANIFEST_FORMAT, "new-model");
  g_assert_true(g_file_set_contents(source, selected, -1, NULL));
  g_autofree char *quoted_args = g_shell_quote(args);
  g_autofree char *quoted_source = g_shell_quote(source);
  for (int code = 0; code <= 20; code += 20) {
    g_autofree char *body = g_strdup_printf(
        "#!/bin/sh\n[ \"$1\" = verify ] && exit 0\nprintf '%%s\\n' \"$@\" > %s\n"
        "previous=; for value in \"$@\"; do if [ \"$previous\" = --output-manifest ]; then cp %s \"$value\"; fi; previous=\"$value\"; done\nexit %d\n",
        quoted_args, quoted_source, code);
    g_assert_true(g_file_set_contents(script, body, -1, NULL));
    g_assert_cmpint(g_chmod(script, 0700), ==, 0);
    const OtzLibraryMetadataOptions options = {.minimum_sequence = 5, .state_path = state};
    const char *message = NULL;
    g_autoptr(GError) error = NULL;
    g_autoptr(OtzManifest) manifest = otz_release_parse_manifest_with_metadata(
        TEST_PIN, script, TEST_TAG, MANIFEST_NAME, permanent, strlen(permanent),
        no_assets, &options, &message, NULL, &error);
    g_assert_no_error(error);
    g_assert_nonnull(manifest);
    g_assert_nonnull(otz_manifest_find(manifest, "app"));
    g_assert_null(otz_manifest_find(manifest, "old-model"));
    g_assert_cmpint(otz_manifest_find(manifest, "new-model") != NULL, ==, code == 0);
    g_autofree char *seen = read_text(args);
    g_assert_nonnull(strstr(seen, "--discover\n"));
    g_assert_nonnull(strstr(seen, "--app-tag\n1.0.0+5\n--library-tag\nv42\n"));
    g_assert_nonnull(strstr(seen, state));
    g_autofree char *copy = otz_verification_read_manifest(manifest->verification, NULL, &error);
    g_assert_no_error(error);
    g_assert_cmpstr(copy, ==, permanent);
    g_autofree char *output = g_build_filename(otz_verification_dir(manifest->verification), "ledger-selected-manifest.json", NULL);
    g_assert_false(g_file_test(output, G_FILE_TEST_EXISTS));
  }
  remove_directory(root);
}

static void test_disabled_no_selection_or_state(void) {
  g_autofree char *root = new_directory();
  g_autofree char *state = g_build_filename(root, "state.json", NULL);
  g_autofree char *permanent = g_strdup_printf(MANIFEST_FORMAT, "old-model");
  const OtzLibraryMetadataOptions options = {.minimum_sequence = 0, .state_path = state};
  const char *message = NULL;
  g_autoptr(GError) error = NULL;
  g_autoptr(OtzManifest) manifest = otz_release_parse_manifest_with_metadata(
      "", "/no/verifier", TEST_TAG, MANIFEST_NAME, permanent, strlen(permanent),
      no_assets, &options, &message, NULL, &error);
  g_assert_no_error(error);
  g_assert_nonnull(otz_manifest_find(manifest, "old-model"));
  g_assert_false(g_file_test(state, G_FILE_TEST_EXISTS));
  remove_directory(root);
}

static void test_shared_state_path(void) {
  g_autofree char *before = g_strdup(g_getenv("XDG_DATA_HOME"));
  g_setenv("XDG_DATA_HOME", "/tmp/native-data-root", TRUE);
  g_autofree char *absolute = otz_library_metadata_state_path();
  g_assert_cmpstr(absolute, ==, "/tmp/native-data-root/otzaria/library_metadata_state.json");
  g_setenv("XDG_DATA_HOME", "relative", TRUE);
  g_autofree char *fallback = otz_library_metadata_state_path();
  g_autofree char *expected = g_build_filename(g_get_home_dir(), ".local", "share", "otzaria", "library_metadata_state.json", NULL);
  g_assert_cmpstr(fallback, ==, expected);
  if (before != NULL) g_setenv("XDG_DATA_HOME", before, TRUE);
  else g_unsetenv("XDG_DATA_HOME");
}

static gboolean fetch_fixtures(OtzVerification *v, GCancellable *cancellable, GError **error) {
  for (guint i = 0; i < OTZ_SIGNED_ASSET_COUNT; i++) {
    g_autofree char *from = g_build_filename(assistant_fixtures, otz_signed_assets[i], NULL);
    g_autofree char *to = g_build_filename(otz_verification_dir(v), otz_signed_assets[i], NULL);
    g_autoptr(GFile) source = g_file_new_for_path(from);
    g_autoptr(GFile) dest = g_file_new_for_path(to);
    if (!g_file_copy(source, dest, G_FILE_COPY_NONE, cancellable, NULL, NULL, error)) return FALSE;
  }
  return TRUE;
}

static void test_real_verifier_sequence_and_fallback(void) {
  if (compiled_verifier == NULL || assistant_fixtures == NULL) {
    if (g_strcmp0(g_getenv("OTZARIA_REQUIRE_E2E"), "1") == 0)
      g_error("metadata tests require OTZARIA_VERIFY_BIN and OTZARIA_ASSISTANT_FIXTURES");
    g_test_skip("set OTZARIA_VERIFY_BIN and OTZARIA_ASSISTANT_FIXTURES for real metadata verification");
    return;
  }
  g_autofree char *root = new_directory();
  g_autofree char *state = g_build_filename(root, "trust", "library_metadata_state.json", NULL);
  g_autofree char *manifest_path = g_build_filename(assistant_fixtures, MANIFEST_NAME, NULL);
  g_autofree char *permanent = read_text(manifest_path);
  g_autofree char *pin_path = g_build_filename(assistant_fixtures, "key.fingerprint", NULL);
  g_autofree char *pin = read_text(pin_path);
  const int sequences[] = {5, 6, 5, 7, 8, 4};
  for (guint i = 0; i < G_N_ELEMENTS(sequences); i++) {
    g_autofree char *name = g_strdup_printf("meta-%d", sequences[i]);
    g_autofree char *documents = g_build_filename(assistant_fixtures, "ledger", name, NULL);
    g_autofree char *tag_path = g_build_filename(documents, "issuance-tag.txt", NULL);
    g_autofree char *tag = read_text(tag_path);
    g_strstrip(tag);
    g_autofree char *before = g_file_test(state, G_FILE_TEST_EXISTS) ? read_text(state) : NULL;
    const OtzLibraryMetadataOptions options = {
        .minimum_sequence = 5, .state_path = state, .document_directory = documents, .ledger_tag = tag};
    const char *message = NULL;
    g_autoptr(GError) error = NULL;
    g_autoptr(OtzManifest) selected = otz_release_parse_manifest_with_metadata(
        pin, compiled_verifier, TEST_TAG, MANIFEST_NAME, permanent, strlen(permanent),
        fetch_fixtures, &options, &message, NULL, &error);
    g_assert_no_error(error);
    g_assert_nonnull(selected);
    gboolean accepted = i < 2;
    g_assert_nonnull(otz_manifest_find(selected, "otzaria-windows"));
    g_assert_nonnull(otz_manifest_find(selected, "otzaria-library"));
    g_assert_null(otz_manifest_find(selected, "semantic-model-old"));
    g_assert_cmpint(otz_manifest_find(selected, "semantic-model") != NULL, ==, accepted);
    g_assert_true(g_file_test(state, G_FILE_TEST_EXISTS));
    g_autofree char *after = read_text(state);
    if (!accepted) g_assert_cmpstr(after, ==, before);
    else if (before != NULL) g_assert_cmpstr(after, !=, before);
    g_autofree char *unchanged = otz_verification_read_manifest(selected->verification, NULL, &error);
    g_assert_no_error(error);
    g_assert_cmpstr(unchanged, ==, permanent);
  }
  remove_directory(root);
}

void otz_register_metadata_tests(void) {
  compiled_verifier = g_strdup(g_getenv("OTZARIA_VERIFY_BIN"));
  assistant_fixtures = g_strdup(g_getenv("OTZARIA_ASSISTANT_FIXTURES"));
  g_test_add_func("/metadata/selection-and-fallback", test_selection_and_fallback);
  g_test_add_func("/metadata/disabled-no-selection-or-state", test_disabled_no_selection_or_state);
  g_test_add_func("/metadata/shared-state-path", test_shared_state_path);
  g_test_add_func("/metadata-e2e/sequence-and-fallback", test_real_verifier_sequence_and_fallback);
}
