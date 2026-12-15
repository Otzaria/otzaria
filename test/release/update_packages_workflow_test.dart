import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/release/generate_app_file_manifest.dart';
import '../../tool/release/generate_update_package.dart';

const _bashReleaseTag =
    r'tag=$(bash tool/version/release_tag.sh "$version" "$GITHUB_REF" "$GITHUB_RUN_NUMBER")';
const _pwshReleaseTag =
    r'$tag = & ./tool/version/release_tag.ps1 $version $env:GITHUB_REF $env:GITHUB_RUN_NUMBER';

void main() {
  final workflow = File(
    '.github/workflows/build-and-announce.yml',
  ).readAsStringSync();
  final script = File(
    'tool/release/build_update_packages.sh',
  ).readAsStringSync();

  int indexOfStep(String name) {
    final at = workflow.indexOf('- name: $name');
    expect(at, greaterThan(-1), reason: 'השלב "$name" אינו ב-workflow');
    return at;
  }

  String workflowStep(String name) {
    final start = indexOfStep(name);
    final end = workflow.indexOf('\n      - name: ', start + 1);
    return workflow.substring(start, end < 0 ? workflow.length : end);
  }

  group('zstd לעדכון המצומצם', () {
    // zstd.exe נארז לעץ ההפצה לפני החתימה, מהמקור המקובע (exact version ו-SHA-256) שב-
    // tool/signing/windows/components.json, באמצעות הסקריפט המשותף. כך אותו בינארי נכנס למתקין,
    // ל-ZIP ולמניפסט, בלי הורדת "latest" ובלי הורדה שנייה.
    test('מאורגן מהמקור המקובע, בסקריפט משותף ולפני החתימה', () {
      final stage = indexOfStep('Stage pinned third-party tools (x64)');
      expect(
        workflowStep('Stage pinned third-party tools (x64)'),
        contains(
          r'./tool/signing/windows/stage_third_party.ps1 '
          r'-Destination "build\windows\x64\runner\Release" -Tool zstd.exe',
        ),
      );
      expect(
        workflowStep('Stage pinned third-party tools (x64)'),
        isNot(contains('continue-on-error')),
      );
      expect(stage, greaterThan(-1));
      // אין הורדה של zstd ב-workflow או בסקריפט המשותף של המתקין: רק הקיבוע ב-components.json.
      final x64Job = workflow.substring(
        0,
        workflow.indexOf('\n  build_windows_arm64:'),
      );
      expect('zstd-*-win64.zip'.allMatches(x64Job), isEmpty);
      expect(x64Job, contains('download_full_installer_assets.ps1'));
      expect(
        File('installer/download_full_installer_assets.ps1').readAsStringSync(),
        isNot(contains('zstd-*-win64.zip')),
        reason: 'מקור ההורדה היחיד הוא הקיבוע ב-components.json',
      );
      final policy = File('tool/signing/windows/components.json')
          .readAsStringSync();
      expect(policy, contains('zstd-v1.5.7-win64.zip'));
      expect(policy, isNot(contains('/releases/latest')));
    });

    test('נכנס גם למתקין וגם ל-ZIP, ולכן גם למניפסט', () {
      final stage = indexOfStep('Stage pinned third-party tools (x64)');
      final sign = indexOfStep('Sign the Windows binaries (x64)');
      final zip = indexOfStep('Zip Windows build');
      expect(sign, greaterThan(stage));
      expect(zip, greaterThan(sign));
      expect(
        workflowStep('Zip Windows build'),
        contains(
          r'Compress-Archive -Path "build\windows\x64\runner\Release\*" '
          '-DestinationPath otzaria-windows.zip',
        ),
      );
      // What is signed and what is left alone is decided per file by the component policy
      // (tool/signing/windows/components.json): the patched flutter_windows.dll is the "engine" class,
      // pinned by hash and never signed, so no -Exclude is needed; the verifier enforces the pin.
      final signStep = workflowStep('Sign the Windows binaries (x64)');
      expect(
        signStep,
        contains(
          r'./tool/signing/windows/sign_tree.ps1 '
          r'-Root "build\windows\x64\runner\Release"',
        ),
      );
      expect(
        signStep,
        contains(
          r'./tool/signing/windows/verify_signatures.ps1 -Root "build\windows\x64\runner\Release"',
        ),
      );
      expect(
        signStep,
        contains(r'-EngineSha256 $env:PATCHED_FLUTTER_DLL_SHA256'),
      );
      // המתקין נבנה אחרי ההעתקה ואורז את אותה תיקייה.
      expect(stage, lessThan(indexOfStep('Build Inno Setup installer')));
      expect(
        stage,
        lessThan(indexOfStep('Generate application file manifest (x64)')),
      );
    });

    test('ARM64 מקבל את אותו בינארי x64, לפני האריזה', () {
      // אין zstd ל-Windows ARM64 בשחרורי facebook/zstd, ו-Windows on ARM
      // מריץ x64 באמולציה — כמה מגה-בתים לעדכון, האטה חסרת משמעות. הקיבוע ב-components.json
      // הוא של הבינארי הזה, ולכן ARM64 מקבל אותו בייט-לבייט.
      // הגדרת ה-job, לא הקלט שנושא את אותו שם ב-workflow_dispatch.
      final arm64Job = workflow.substring(
        workflow.indexOf('\n  build_windows_arm64:'),
        workflow.indexOf('\n  build_linux:'),
      );
      expect('zstd-*-win64.zip'.allMatches(arm64Job), isEmpty);
      expect(
        workflowStep('Stage pinned third-party tools (ARM64)'),
        contains(
          r'./tool/signing/windows/stage_third_party.ps1 '
          r'-Destination "build\windows\arm64\runner\Release" -Tool zstd.exe',
        ),
      );

      final stage = indexOfStep('Stage pinned third-party tools (ARM64)');
      expect(stage, lessThan(indexOfStep('Sign the Windows binaries (ARM64)')));
      expect(stage, lessThan(indexOfStep('Zip Windows ARM64 build')));
      expect(
        stage,
        lessThan(indexOfStep('Build regular installer (ARM64)')),
      );
      expect(
        stage,
        lessThan(indexOfStep('Generate application file manifest (ARM64)')),
      );
    });
  });

  group('חותם השחרור בתיקיית ההתקנה', () {
    test('נכתב לתיקיית הבנייה לפני האריזה, בשתי הארכיטקטורות', () {
      for (final (step, dir, arch) in [
        ('Stamp installed release (x64)', r'build\windows\x64', 'x64'),
        ('Stamp installed release (ARM64)', r'build\windows\arm64', 'arm64'),
      ]) {
        final at = indexOfStep(step);
        final body = workflow.substring(at, at + 900);
        expect(body, contains('generate_app_file_manifest.dart --stamp'));
        expect(body, contains('$dir\\runner\\Release'));
        expect(body, contains('--architecture $arch'));
        // התג בא מהסקריפט המשותף — בדיוק מה שהלקוח מחפש.
        expect(body, contains(_pwshReleaseTag));
        expect(body, contains('continue-on-error: true'), reason: step);
      }
    });

    test('קודם לאריזה, למתקין ולמניפסט — ולכן נכנס לשלושתם', () {
      final x64 = indexOfStep('Stamp installed release (x64)');
      expect(x64, greaterThan(indexOfStep('Build Flutter Windows app')));
      expect(x64, lessThan(indexOfStep('Zip Windows build')));
      expect(x64, lessThan(indexOfStep('Build Inno Setup installer')));
      expect(
        x64,
        lessThan(indexOfStep('Generate application file manifest (x64)')),
      );

      final arm = indexOfStep('Stamp installed release (ARM64)');
      expect(arm, lessThan(indexOfStep('Zip Windows ARM64 build')));
      expect(arm, lessThan(indexOfStep('Build regular installer (ARM64)')));
      expect(
        arm,
        lessThan(indexOfStep('Generate application file manifest (ARM64)')),
      );
    });

    test('התג בחותם הוא בדיוק התג שהשחרור מקבל', () {
      // החותם הוא הבסיס שחבילת העדכון נבנית ממנו; תג אחר = אין חבילה בשם.
      expect(
        workflow,
        contains(
          r'TAG=$(bash tool/version/release_tag.sh "$VERSION" "$GITHUB_REF" "$GITHUB_RUN_NUMBER")',
        ),
      );
      for (final (name, resolveTag) in [
        ('Stamp installed release (x64)', _pwshReleaseTag),
        ('Generate application file manifest (x64)', _pwshReleaseTag),
        ('Stamp installed release (ARM64)', _pwshReleaseTag),
        ('Generate application file manifest (ARM64)', _pwshReleaseTag),
        ('Stamp installed release (Linux FULL)', _bashReleaseTag),
        ('Generate application file manifest (Linux)', _bashReleaseTag),
        ('Stamp installed release (macOS)', _bashReleaseTag),
        ('Generate application file manifest (macOS)', _bashReleaseTag),
      ]) {
        final body = workflowStep(name);
        expect(body, contains(resolveTag), reason: name);
        expect(body, contains(r'--tag "$tag"'), reason: name);
      }
      for (final name in [
        'Build Download Assistant (non-fatal helper tool)',
        'Build Linux Download Assistant (non-fatal helper tool)',
        'Build macOS Download Assistant (non-fatal helper tool)',
      ]) {
        expect(
          workflowStep(name),
          contains(
            r'ASSISTANT_RELEASE_TAG: ${{ needs.prepare_release.outputs.tag }}',
          ),
          reason: name,
        );
      }
    });

    test('שם החותם זהה לשם שהכלי כותב', () {
      expect(workflow, isNot(contains('otzaria-release-stamp')));
      expect(kInstalledReleaseFileName, 'otzaria-release.json');
    });
  });

  group('חיווט העדכון הדיפרנציאלי ל-CI', () {
    test('מניפסט קובצי ההתקנה נבנה בשני ה-jobs של ווינדוס', () {
      expect(
        workflow,
        contains('tool/release/generate_app_file_manifest.dart'),
      );
      expect(workflow, contains(r'build\windows\x64\runner\Release'));
      expect(workflow, contains(r'build\windows\arm64\runner\Release'));
      expect(workflow, contains('--architecture x64'));
      expect(workflow, contains('--architecture arm64'));
    });

    test('שם הנכס בעבודה זהה לשם שהגנרטור מפיק', () {
      for (final arch in ['x64', 'arm64']) {
        final name = appFileManifestAssetName(
          platform: 'windows',
          architecture: arch,
        );
        expect(workflow, contains(name), reason: arch);
      }
      // הסקריפט מרכיב את השם מהפלטפורמה ומהארכיטקטורה, כמו הגנרטור.
      expect(
        script,
        contains(
          r'manifest_asset="otzaria-app-files-${platform}-${arch}.json"',
        ),
      );
      // ב-Linux השם נבנה מהארכיטקטורה של המטריצה ($ARCH / $arch).
      for (final (platform, arch) in [
        ('macos', 'universal'),
        ('linux', r'$ARCH'),
        ('linux', r'$arch'),
      ]) {
        final name = appFileManifestAssetName(
          platform: platform,
          architecture: arch,
        );
        expect(workflow, contains(name), reason: name);
      }
    });

    test('המניפסטים עולים לטיוטה מה-job שבנה אותם, רק כשנוצרו', () {
      for (final (manifest, outcome) in [
        ('otzaria-app-files-windows-x64.json', 'app_file_manifest'),
        ('otzaria-app-files-windows-arm64.json', 'app_file_manifest_arm64'),
        ('otzaria-app-files-macos-universal.json', 'app_file_manifest_macos'),
      ]) {
        expect(
          workflow,
          contains(
            '[ "\$APP_FILE_MANIFEST" != success ] || optional+=($manifest)',
          ),
        );
        expect(
          workflow,
          contains('APP_FILE_MANIFEST: \${{ steps.$outcome.outcome }}'),
        );
      }
      expect(
        workflow,
        contains(
          r'[ "$APP_FILE_MANIFEST" != success ] || '
          r'optional+=("otzaria-app-files-linux-$ARCH.json")',
        ),
      );
    });

    test('חבילות העדכון נבנות בנפרד וכשל בפרסום חוסם שחרור חתום', () {
      final publish = indexOfStep('Publish differential update packages');
      expect(
        workflowStep('Publish differential update packages'),
        contains(
          r"continue-on-error: ${{ needs.prepare_release.outputs.sign_release != 'true' }}",
        ),
      );
      final job = workflow.substring(
        workflow.indexOf('\n  update_packages_windows:\n'),
        publish,
      );
      expect(
        job,
        contains(
          'needs: [bump_version, prepare_release, build_windows, '
          'build_windows_arm64]',
        ),
      );
      final createStart = workflow.indexOf('\n  create_release:\n');
      final create = workflow
          .substring(
            createStart,
            workflow.indexOf('    steps:', createStart),
          )
          .replaceAll(RegExp(r'\s+'), ' ');
      expect(
        create,
        contains(
          "(needs.prepare_release.outputs.sign_release != 'true' || "
          "(needs.update_packages_windows.result == 'success' && "
          "needs.update_packages_linux.result == 'success' && "
          "needs.update_packages_macos.result == 'success'))",
        ),
        reason: 'שחרור חתום מחייב הצלחת כל שלוש עבודות הפרסום',
      );
    });

    test('יצירת מניפסטים נשארת אופטימיזציה שאינה פטאלית', () {
      for (final name in [
        'Generate application file manifest (x64)',
        'Generate application file manifest (ARM64)',
      ]) {
        final at = indexOfStep(name);
        expect(
          workflow.substring(at, at + 300),
          contains('continue-on-error: true'),
          reason: name,
        );
      }
    });

    test('שלבי ההעלאה של היום לא נגעו', () {
      for (final asset in [
        'otzaria-windows-zip',
        'otzaria-windows_arm64.zip',
        'otzaria-windows-installer',
        'otzaria-windows-arm64-installer',
        'otzaria-download-assistant',
        'otzaria-release-manifest.json',
      ]) {
        expect(workflow, contains(asset), reason: asset);
      }
    });

    test('מאגר היעד ומדיניות זוגות הגרסאות מוצהרים במפורש', () {
      // נכסים באותו release, עם GITHUB_TOKEN בלבד — בלי סוד נוסף.
      expect(workflow, isNot(contains('UPDATE_PACKAGES_TOKEN')));
      expect(workflow, isNot(contains('otzaria-updates')));
      // הארגומנט האחרון לסקריפט הוא מספר הבסיסים.
      expect(
        workflow,
        contains(
          '"\$arch" "\$RELEASE_TAG" "\$manifest" "\$zip" update-packages '
          '$kUpdateBaseReleaseCount',
        ),
      );
      expect(script, contains('base_count=\${6:-2}'));
    });

    test('הסקריפט מאמת כל חבילה לפני ההעלאה', () {
      expect(script, contains('--verify'));
      expect(script, contains('tool/release/generate_update_package.dart'));
    });

    test('הסקריפט מושך רק ממאגר בארגון Otzaria', () {
      expect(script, contains('UPDATE_PACKAGES_SOURCE_REPO:-Otzaria/otzaria'));
      expect(script, isNot(contains('http://')));
    });
  });

  group('בחירת שחרורי הבסיס', () {
    // createdAt נגזר מהקומיט וחוזר בין שחרורים; נצפה בפועל שבחר את הישן
    // מבין שלושה שחרורים בעלי תאריך זהה, במקום את הקודם המיידי.
    test('ממוינים לפי גרסה ולא לפי createdAt', () {
      expect(script, isNot(contains('sort_by(.createdAt)')));
      expect(script, isNot(contains('tagName,isDraft,createdAt')));
      expect(script, contains('sort_by(.key) | reverse'));
    });

    test('ההשוואה מספרית, כך ש-0.10.0 גובר על 0.9.99', () {
      expect(script, contains('map(try tonumber catch 0)'));
    });

    test('מספר הבנייה שובר שוויון בין אותה גרסה', () {
      expect(script, contains(r'split("+") as $p'));
      expect(script, contains(r'($p[1] // "0") | try tonumber catch 0'));
    });

    test('Latest תמיד בין הבסיסים גם אחרי ריליסים אחרים', () {
      expect(script, contains('tagName,isDraft'));
      expect(script, contains(r'gh api "repos/$source_repo/releases/latest"'));
      expect(script, contains(r'candidates+=("$latest_tag")'));
      expect(
        script,
        contains(
          r'[ "$latest_covered" = false ] && [ "$tag" = "$latest_tag" ] || continue',
        ),
      );
      expect(
        script,
        contains(r'[ "$tag" = "$latest_tag" ] && latest_covered=true'),
      );
    });
  });

  group('עדכון עץ: macOS ו-Linux נייד', () {
    String step(String name, [int length = 1400]) {
      final at = indexOfStep(name);
      return workflow.substring(at, at + length);
    }

    test('macOS: zstd וחותם נכנסים ל-bundle לפני החתימה, והמניפסט אחריה', () {
      final zstd = indexOfStep('Build bundled zstd (macOS)');
      final stamp = indexOfStep('Stamp installed release (macOS)');
      final sign = indexOfStep('Re-sign and verify the app bundle');
      final manifest = indexOfStep(
        'Generate application file manifest (macOS)',
      );
      expect(indexOfStep('Bundle plugins into the app bundle'), lessThan(zstd));
      expect(zstd, lessThan(sign));
      expect(stamp, lessThan(sign));
      expect(manifest, greaterThan(sign));
      // ה-DMG, ה-zip וה-FULL נבנים מה-bundle החתום, ולכן כולם נושאים אותם.
      expect(sign, lessThan(indexOfStep('Create DMG installer')));
      expect(sign, lessThan(indexOfStep('Create macOS update zip')));

      expect(
        step('Build bundled zstd (macOS)'),
        contains('Contents/MacOS/zstd" universal'),
      );
      // נתונים בשורש ה-bundle או ב-Contents/MacOS שוברים את החתימה.
      expect(
        step('Stamp installed release (macOS)'),
        contains(
          r'--dir "$APP_PATH/Contents/Resources" --platform macos --architecture universal',
        ),
      );
      expect(
        step('Generate application file manifest (macOS)'),
        contains(
          r'--dir "$APP_PATH" --platform macos --architecture universal',
        ),
      );
    });

    test('macOS: zstd נחתם לפני ה-bundle', () {
      final body = workflowStep('Re-sign and verify the app bundle');
      expect(
        body,
        contains(
          r'bash tool/signing/macos/sign_app.sh "$APP_PATH" '
          r'"${MACOS_SIGNING_IDENTITY:--}" macos/Runner/Release.entitlements',
        ),
      );
      final signer = File('tool/signing/macos/sign_app.sh').readAsStringSync();
      expect(signer, contains(r'find "$app/Contents" -type f'));
      expect(signer, contains(r'description=$(file -b "$file")'));
      expect(signer, contains(r'if [[ $description == *Mach-O* ]]; then'));
      final nested = signer.indexOf(
        r'codesign "${sign_args[@]}" "${preserve[@]}" "$file"',
      );
      final app = signer.indexOf(
        r'codesign "${sign_args[@]}" --entitlements "$entitlements" "$app"',
      );
      expect(nested, greaterThanOrEqualTo(0));
      expect(app, greaterThan(nested));
    });

    test('Linux: zstd וחותם ב-app של חבילת ה-FULL, המניפסט מה-app שנארז', () {
      final zstd = indexOfStep('Build bundled zstd (Linux FULL)');
      final stamp = indexOfStep('Stamp installed release (Linux FULL)');
      final bundle = indexOfStep('Create Linux FULL portable bundle');
      final manifest = indexOfStep(
        'Generate application file manifest (Linux)',
      );
      expect(zstd, lessThan(bundle));
      expect(stamp, lessThan(bundle));
      expect(manifest, greaterThan(bundle));
      expect(manifest, lessThan(indexOfStep('Upload Linux FULL bundle')));
      expect(
        step('Build bundled zstd (Linux FULL)'),
        contains("if: matrix.target == 'full'"),
      );
      expect(
        step('Stamp installed release (Linux FULL)'),
        contains('--dir linux-build --platform linux'),
      );
      expect(
        step('Generate application file manifest (Linux)'),
        contains(
          '--dir full_installer/otzaria-linux-full/app --platform linux',
        ),
      );
    });

    test('הכנת חבילות עץ אינה פטאלית; פרסום חתום מחייב הצלחה', () {
      for (final name in [
        'Build bundled zstd (macOS)',
        'Stamp installed release (macOS)',
        'Generate application file manifest (macOS)',
        'Upload application file manifest (macOS)',
        'Build bundled zstd (Linux FULL)',
        'Stamp installed release (Linux FULL)',
        'Generate application file manifest (Linux)',
        'Upload application file manifest (Linux)',
      ]) {
        expect(
          step(name, 400),
          contains('continue-on-error: true'),
          reason: name,
        );
      }
      for (final platform in ['macOS', 'Linux']) {
        expect(
          workflowStep('Publish differential update packages ($platform)'),
          contains(
            r"continue-on-error: ${{ needs.prepare_release.outputs.sign_release != 'true' }}",
          ),
          reason: platform,
        );
      }
    });

    test(
      'חבילות העץ נבנות ב-job לכל פלטפורמה, עם מגבלת זמן, ועולות לטיוטה',
      () {
        final macos = step(
          'Publish differential update packages (macOS)',
          2400,
        );
        final linux = step(
          'Publish differential update packages (Linux)',
          2400,
        );
        for (final body in [macos, linux]) {
          expect(body, contains('timeout-minutes:'));
          expect(body, contains('$kUpdateBaseReleaseCount || true'));
          expect(
            body,
            contains(
              r'bash tool/release/upload_release_assets.sh "$RELEASE_ID" '
              'release-record tree-update-packages/*',
            ),
          );
        }
        expect(macos, contains('UPDATE_PACKAGES_PLATFORM=macos'));
        expect(macos, contains('release-files/otzaria-macos.zip'));
        expect(linux, contains('UPDATE_PACKAGES_PLATFORM=linux'));
        expect(linux, contains('otzaria-linux-full-\$arch.tar.zst'));
        // Linux אינו מחכה ל-macOS, שמסיים אחרון.
        final linuxJob = workflow.indexOf('\n  update_packages_linux:\n');
        expect(
          workflow.substring(linuxJob, linuxJob + 400),
          contains('needs: [bump_version, prepare_release, build_linux]\n'),
        );
      },
    );

    test('המניפסטים של macOS ו-Linux מגיעים ל-jobs של חבילות העץ', () {
      expect(workflow, contains('name: otzaria-app-file-manifest-macos\n'));
      expect(
        workflow,
        contains('pattern: otzaria-app-file-manifest-linux-*\n'),
      );
      for (final name in [
        'release-files/otzaria-app-files-macos-universal.json',
        r'"release-files/otzaria-app-files-linux-$arch.json"',
      ]) {
        expect(workflow, contains(name));
      }
    });

    test('הסקריפט פורס לכל פלטפורמה את העץ הנכון', () {
      expect(
        script,
        contains(r'platform=${UPDATE_PACKAGES_PLATFORM:-windows}'),
      );
      expect(script, contains('base_asset="otzaria-macos.zip"'));
      expect(script, contains('base_asset="otzaria-linux-full.tar.zst"'));
      // bsdtar משחזר symlinks; ב-Linux נפרס app/ בלבד, בזרם.
      expect(script, contains('bsdtar -xf'));
      expect(script, contains('tar -x -C "\$dest" otzaria-linux-full/app'));
      expect(script, contains('--output -'));
    });

    test('zstd נבנה מקוד המקור של facebook/zstd בגרסה נעולה ב-hash', () {
      final build = File('tool/release/build_zstd.sh').readAsStringSync();
      expect(
        build,
        contains(
          'https://github.com/facebook/zstd/releases/download/v\$version/',
        ),
      );
      expect(build, contains(RegExp(r'sha256=[0-9a-f]{64}')));
      expect(build, contains('HAVE_ZLIB=0 HAVE_LZMA=0 HAVE_LZ4=0'));
      expect(build, contains('-arch x86_64 -arch arm64'));
      expect(build, isNot(contains('http://')));
    });

    test('כלי ההחלפה האטומית נארז ונחתם לפני מניפסט העץ', () {
      final workflow = File(
        '.github/workflows/build-and-announce.yml',
      ).readAsStringSync();
      expect(workflow, contains('Build atomic updater (Linux FULL)'));
      expect(workflow, contains('Build atomic updater (macOS)'));
      expect(
        workflowStep('Build atomic updater (macOS)'),
        contains(
          r'tool/updater/atomic_tree_swap.c '
          r'-o "$APP_PATH/Contents/MacOS/otzaria-atomic-swap"',
        ),
      );
      final sign = indexOfStep('Re-sign and verify the app bundle');
      expect(sign, greaterThan(indexOfStep('Build atomic updater (macOS)')));
      expect(
        sign,
        lessThan(indexOfStep('Generate application file manifest (macOS)')),
      );
      expect(
        workflow.indexOf('Build atomic updater (macOS)'),
        lessThan(
          workflow.indexOf('Generate application file manifest (macOS)'),
        ),
      );
    });
  });
}
