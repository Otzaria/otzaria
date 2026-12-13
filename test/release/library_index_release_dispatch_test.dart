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
    expect(job['needs'], containsAll(['prepare_release', 'create_release']));
    expect(condition, contains("needs.create_release.result == 'success'"));
    expect(
      condition,
      contains("needs.create_release.outputs.is_latest == 'true'"),
    );
    expect(condition, contains("github.event_name == 'workflow_dispatch'"));
    expect(condition, isNot(contains("github.event_name == 'release'")));
    expect(condition, contains('!cancelled()'));
    expect(job['permissions'], {'contents': 'read'});
  });

  test('תג האפליקציה שפורסם עובר ל-SeforimLibrary בלי מזהה ריצה', () {
    expect(env['RELEASE_TAG'], r'${{ needs.prepare_release.outputs.tag }}');
    expect(env.containsKey('BUILD_SHA'), isFalse);
    expect(
      env['SEFORIM_LIBRARY_DISPATCH_TOKEN'],
      r'${{ secrets.SEFORIM_LIBRARY_DISPATCH_TOKEN }}',
    );
    expect(
      run,
      contains(r'dispatch_library_index.py --published-tag "$RELEASE_TAG"'),
    );
    expect(run, isNot(contains('GITHUB_RUN_ID')));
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

  test('אריזת הספרייה אינה משגרת בנייה טרם פרסום ומאפשרת אינדקס חסר', () {
    final packaging = (jobs['build_library_assets']['steps'] as YamlList)
        .cast<YamlMap>()
        .firstWhere(
          (step) => step['name'] == 'Pack library and search index assets',
        );
    final script = packaging['run'] as String;
    final packagingEnv = packaging['env'] as YamlMap;
    expect(packagingEnv.containsKey('BUILD_SHA'), isFalse);
    expect(packagingEnv.containsKey('SEFORIM_LIBRARY_DISPATCH_TOKEN'), isFalse);
    expect(
      packagingEnv['SEFORIM_LIBRARY_TAG'],
      r'${{ needs.bump_version.outputs.library_tag }}',
    );
    expect(script, contains('case "\$fetch_status" in'));
    expect(
      script,
      contains('Publishing the library without an optional prebuilt index'),
    );
    expect(script, contains('*) exit "\$fetch_status"'));
    expect(script, isNot(contains('/dispatches')));
    expect(script, isNot(contains('otzaria_run_id')));
    expect(script, isNot(contains('PLACEHOLDER')));
    expect(
      File('.github/workflows/library_index_schema_trigger.yml').existsSync(),
      isFalse,
    );
  });

  test('המניפסט הקנוני והזיקה למסד הם חובה לפני פרסום', () {
    final releaseSteps = (jobs['create_release']['steps'] as YamlList)
        .cast<YamlMap>();
    final manifest = releaseSteps.firstWhere(
      (step) => step['name'] == 'Generate release manifest',
    );
    expect(manifest.containsKey('continue-on-error'), isFalse);
    expect(manifest['run'], contains('--deferred-library-index'));
    expect(manifest['run'], contains('libraryDbSha256'));
    expect(
      manifest['env']['LIBRARY_DB_SHA256'],
      r'${{ needs.build_library_assets.outputs.db_sha256 }}',
    );
  });

  test('הוספת אינדקס אחרי הפרסום משתמשת בתכנית חתומה לפני העלאה', () {
    final sync = loadYaml(
      File('.github/workflows/library-release-sync.yml').readAsStringSync(),
    ) as YamlMap;
    final refresh = sync['jobs']['refresh_assistant'] as YamlMap;
    final refreshSteps = (refresh['steps'] as YamlList)
        .cast<YamlMap>()
        .toList();
    final prepare = refreshSteps.firstWhere(
      (step) => step['id'] == 'index_append',
    );
    final publish = refreshSteps.firstWhere(
      (step) => step['id'] == 'publish_index',
    );
    expect(
      prepare['run'],
      contains('publish_deferred_library_index.py prepare'),
    );
    expect(
      publish['run'],
      contains('publish_deferred_library_index.py publish'),
    );
    expect(
      refreshSteps.indexOf(prepare),
      lessThan(refreshSteps.indexOf(publish)),
    );
    expect(prepare['env']['SIGNING_ENVIRONMENT'], 'production');
    expect(publish.containsKey('env'), isFalse);
    expect(refresh['concurrency']['group'], 'publish-release');
  });
}
