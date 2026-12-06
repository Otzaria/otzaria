import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

/// האינדקס והווקטורים שמתפרסמים למשתמשים נבנים לגרסה שפורסמה כ-Latest:
/// ריצת השחרור משגרת את build-library-index.yml אחרי הפרסום.
void main() {
  final workflow = loadYaml(
    File(
      '.github/workflows/build-and-announce.yml',
    ).readAsStringSync(),
  ) as YamlMap;
  final jobs = workflow['jobs'] as YamlMap;
  final job = jobs['dispatch_library_index'] as YamlMap;
  final condition = job['if'] as String;
  final steps = job['steps'] as YamlList;
  final step = steps.last as YamlMap;
  final run = step['run'] as String;
  final env = step['env'] as YamlMap;

  test('השיגור רץ אחרי הפרסום, עם השער של הפריסה לחנויות', () {
    expect(job['needs'], containsAll(['bump_version', 'create_release']));
    expect(condition, contains("needs.create_release.result == 'success'"));
    expect(
      condition,
      contains("needs.create_release.outputs.is_latest == 'true'"),
    );
    expect(condition, contains("github.event_name == 'workflow_dispatch'"));
    // פרסום ידני: הסקריפט בודק בעצמו שה-release הוא Latest.
    expect(condition, contains("github.event_name == 'release'"));
    expect(condition, contains('!cancelled()'));
    expect(job['permissions'], {'contents': 'read'});
  });

  test('קומיט הבנייה עובר ל-SeforimLibrary בלי מזהה ריצה או תג מסד', () {
    expect(env['BUILD_SHA'], r'${{ needs.bump_version.outputs.sha }}');
    expect(
      env['SEFORIM_LIBRARY_DISPATCH_TOKEN'],
      r'${{ secrets.SEFORIM_LIBRARY_DISPATCH_TOKEN }}',
    );
    expect(env['PUBLISHED_TAG'], r'${{ github.event.release.tag_name }}');
    expect(
      run,
      contains(r'dispatch_library_index.py --otzaria-sha "$BUILD_SHA"'),
    );
    expect(run, isNot(contains('GITHUB_RUN_ID')));
    expect(
      run,
      contains('dispatch_library_index.py --published-tag "\$PUBLISHED_TAG"'),
    );
    expect(run, isNot(contains('release_tag')));
    final checkout = steps.first as YamlMap;
    expect(
      checkout['with']['sparse-checkout'],
      'tool/release/dispatch_library_index.py',
    );
    expect(
      File('tool/release/dispatch_library_index.py').existsSync(),
      isTrue,
    );
  });

  test('יציאה 3 משגרת את קומיט הבנייה ואת תג המסד שנארז', () {
    final packaging = (jobs['build_library_assets']['steps'] as YamlList)
        .cast<YamlMap>()
        .firstWhere(
          (step) => step['name'] == 'Pack library and search index assets',
        );
    final script = packaging['run'] as String;
    final packagingEnv = packaging['env'] as YamlMap;
    expect(packagingEnv['BUILD_SHA'], r'${{ needs.bump_version.outputs.sha }}');
    expect(
      packagingEnv['SEFORIM_LIBRARY_TAG'],
      r'${{ needs.bump_version.outputs.library_tag }}',
    );
    expect(script, contains('if [ "\$fetch_status" = 3 ]; then'));
    expect(
      script,
      contains(
        "'{ref: \"otzaria\", inputs: {release_tag: \$tag, otzaria_ref: \$ref}}'",
      ),
    );
    expect(script, contains(r'--arg ref "$BUILD_SHA"'));
    expect(script, isNot(contains('otzaria_run_id')));
  });
}
