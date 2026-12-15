import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _bashReleaseTag =
    r'OTZARIA_ASSISTANT_RELEASE_TAG=$(bash tool/version/release_tag.sh "$version" "$GITHUB_REF" "$GITHUB_RUN_NUMBER")';
const _pwshReleaseTag =
    r'$env:OTZARIA_ASSISTANT_RELEASE_TAG = & ./tool/version/release_tag.ps1 $version $env:GITHUB_REF $env:GITHUB_RUN_NUMBER';

/// מסייע ההורדה ל-Linux ב-workflow: נבנה בסוף `build_linux` רק במטריצה `raw`,
/// אינו חוסם שחרור, ושמות הארטיפקט והנכס תואמים לטבלה ב-docs/download_assistant.md.
void main() {
  final workflow = File(
    '.github/workflows/build-and-announce.yml',
  ).readAsStringSync();
  final makefile = File(
    'tool/download_assistant/linux/Makefile',
  ).readAsStringSync();

  const buildName = 'Build Linux Download Assistant (non-fatal helper tool)';
  const uploadName = 'Upload Linux Download Assistant';

  int indexOfStep(String name) {
    final at = workflow.indexOf('      - name: $name\n');
    expect(at, greaterThan(-1), reason: 'השלב "$name" אינו ב-workflow');
    return at;
  }

  /// גוף השלב עד השלב הבא או עד ה-job הבא.
  String step(String name) {
    final start = indexOfStep(name);
    final ends = [
      workflow.indexOf('\n      - name: ', start + 1),
      workflow.indexOf(RegExp(r'\n  [a-z_]+:\n'), start + 1),
    ].where((i) => i > -1);
    return workflow.substring(start, ends.reduce((a, b) => a < b ? a : b));
  }

  String resolveArch(String text, String arch) => text.replaceAll(
    "\${{ matrix.arch == 'aarch64' && 'arm64' || 'x64' }}",
    arch == 'aarch64' ? 'arm64' : 'x64',
  );

  test('השלבים יושבים בסוף build_linux, אחרי העלאת חבילת ה-FULL', () {
    final job = workflow.indexOf('\n  build_linux:\n');
    final nextJob = workflow.indexOf('\n  build_android:\n');
    final manifestUpload = indexOfStep('Upload Linux FULL bundle');
    final build = indexOfStep(buildName);
    final upload = indexOfStep(uploadName);
    expect(job, greaterThan(-1));
    expect(manifestUpload, greaterThan(job));
    expect(build, greaterThan(manifestUpload));
    expect(upload, greaterThan(build));
    expect(nextJob, greaterThan(upload));
    expect(
      RegExp(
        r'\n      - name: (.+)\n',
      ).allMatches(workflow.substring(upload + 1, nextJob)).map((m) => m[1]),
      [
        // The native signature evidence of the packages is recorded right before they are uploaded.
        'Record the native signature evidence (build_linux)',
        'Upload release assets',
        'Attest the uploaded release assets',
        'Upload release record',
      ],
      reason: 'אחרי ההעלאה באים רק שלבי טיוטת השחרור, האחרונים ב-build_linux',
    );
    final attestStart = workflow.indexOf(
      '- name: Attest the uploaded release assets',
      upload,
    );
    final recordStart = workflow.indexOf(
      '- name: Upload release record',
      attestStart,
    );
    final attest = workflow.substring(attestStart, recordStart);
    expect(
      attest,
      // Provenance does not depend on signing; only a fork may switch it off (never the official
      // repository, never a signing_validation run).
      contains(
        "if: needs.prepare_release.outputs.release_id != '' && "
        "(vars.ATTESTATIONS != 'off' || "
        "github.repository == 'Otzaria/otzaria' || "
        "env.SIGNING_VALIDATION == 'true')",
      ),
    );
    expect(attest, contains('uses: ./.github/actions/attest-release-record'));
    expect(attest, contains('records: release-record'));
    expect(attest, isNot(contains('continue-on-error: true')));
    // x64 ו-ARM64 מגיעים מאותה מטריצה — לא job נוסף.
    expect(workflow, contains("arch: [x86_64, aarch64]"));
  });

  test('הבנייה רק במטריצה raw, ואינה חוסמת שחרור', () {
    final build = step(buildName);
    expect(build, contains("if: matrix.target == 'raw'\n"));
    expect(build, contains('continue-on-error: true'));
    expect(build, contains('id: download_assistant_linux'));
    // continue-on-error אינו מכסה תקיעה, שהייתה מעכבת את create_release.
    expect(build, contains('timeout-minutes: 15'));
    expect(step(uploadName), contains('timeout-minutes: 15'));

    final upload = step(uploadName);
    expect(
      upload,
      contains(
        "if: matrix.target == 'raw' && "
        "steps.download_assistant_linux.outcome == 'success'",
      ),
    );
    expect(upload, contains('continue-on-error: true'));
  });

  test('בדיקות, בנייה, בדיקת NEEDED, הרצת עשן ואריזה — בסדר הזה', () {
    final build = step(buildName);
    final order = [
      'make test',
      '\n          make\n',
      'make check-needed',
      'xvfb-run -a ./build/Otzaria-Download-Assistant --self-test',
      'make dist DIST_ARCH=',
    ].map(build.indexOf).toList();
    expect(order.every((i) => i > -1), isTrue, reason: build);
    for (var i = 1; i < order.length; i++) {
      expect(order[i], greaterThan(order[i - 1]));
    }
    expect(
      build,
      contains('unset LIBRARY_PATH LD_LIBRARY_PATH PKG_CONFIG_PATH'),
    );
  });

  test('התג מוטבע דרך משתנה סביבה, באותו כלל של מסייע Windows', () {
    final build = step(buildName);
    expect(
      build,
      contains(
        r'ASSISTANT_RELEASE_TAG: ${{ needs.prepare_release.outputs.tag }}',
      ),
    );
    expect(
      build,
      contains(
        r'export OTZARIA_ASSISTANT_RELEASE_TAG="$ASSISTANT_RELEASE_TAG"',
      ),
    );
    expect(build, contains(r'elif [ -z "$ASSISTANT_RELEASE_TAG" ]; then'));
    expect(build, contains(_bashReleaseTag));
    expect(build, isNot(contains('make OTZARIA_ASSISTANT_RELEASE_TAG')));

    final windows = step('Build Download Assistant (non-fatal helper tool)');
    expect(
      windows,
      contains(
        r'ASSISTANT_RELEASE_TAG: ${{ needs.prepare_release.outputs.tag }}',
      ),
    );
    expect(windows, contains(_pwshReleaseTag));
  });

  test('שמות הארטיפקט והנכס תואמים לטבלה ולהעלאה לטיוטה', () {
    final upload = step(uploadName);
    final releaseStart = workflow.indexOf(
      '      - name: Upload release assets\n',
      indexOfStep(uploadName),
    );
    final release = workflow.substring(
      releaseStart,
      workflow.indexOf('\n      - name: ', releaseStart + 1),
    );
    for (final arch in ['x86_64', 'aarch64']) {
      final suffix = arch == 'aarch64' ? 'arm64' : 'x64';
      final resolved = resolveArch(upload, arch);
      expect(
        resolved,
        contains('name: otzaria-download-assistant-linux-$suffix\n'),
      );
      expect(
        resolved,
        contains(
          'path: tool/download_assistant/linux/build/'
          'Otzaria-Download-Assistant-linux-$suffix.tar.gz\n',
        ),
      );
    }
    // שם הנכס בטיוטה הוא שם הקובץ, ו-$ARCH הוא x64 או arm64 כמו בארטיפקט.
    expect(
      release,
      contains(
        'tool/download_assistant/linux/build/'
        r'Otzaria-Download-Assistant-linux-$ARCH.tar.gz',
      ),
    );
    expect(
      release,
      contains("ARCH: \${{ matrix.arch == 'aarch64' && 'arm64' || 'x64' }}"),
    );
  });

  test('הארכיון מכיל Otzaria-Download-Assistant/Otzaria-Download-Assistant', () {
    expect(
      makefile,
      contains(
        r'$(BUILD)/dist/Otzaria-Download-Assistant/Otzaria-Download-Assistant',
      ),
    );
    expect(
      makefile,
      contains(r'Otzaria-Download-Assistant-linux-$(DIST_ARCH).tar.gz'),
    );
    // רק GTK3 ומה שהוא מושך: אין libcurl, libsoup או json-glib.
    final allowed = RegExp(r'ALLOWED_NEEDED := (.*)').firstMatch(makefile)!;
    for (final forbidden in ['curl', 'soup', 'json-glib', 'ssl', 'crypto']) {
      expect(allowed.group(1), isNot(contains(forbidden)));
    }
  });

  test('סקריפט התג שומר על "+" ודוחה מרכאות', () async {
    final temp = Directory.systemTemp.createTempSync('otzaria_linux_tag_');
    addTearDown(() async {
      // WSL's bash may release the working directory a moment after exiting.
      for (var attempt = 0; attempt < 20 && temp.existsSync(); attempt++) {
        try {
          temp.deleteSync(recursive: true);
        } on FileSystemException {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      }
    });
    final script = File(
      'tool/download_assistant/linux/gen_build_info.sh',
    ).readAsStringSync();

    // The script reads the pinned fingerprints from a second script; fed through stdin it has no location of
    // its own, so this test passes one that pins nothing (the pins have their own test,
    // tool/download_assistant/linux/tests/test_build_info_pins.sh).
    File(p.join(temp.path, 'no_pins.sh')).writeAsStringSync('exit 0\n');
    // stdin + relative path: on Windows `bash` may be WSL's, which sees neither
    // Windows paths nor the environment unless it is listed in WSLENV.
    Future<int> generate(String tag, String out) async {
      final process = await Process.start(
        'bash',
        ['-s', out, 'no_pins.sh'],
        workingDirectory: temp.path,
        environment: {
          'OTZARIA_ASSISTANT_RELEASE_TAG': tag,
          'WSLENV': 'OTZARIA_ASSISTANT_RELEASE_TAG',
        },
      );
      process.stdin.write(script);
      await process.stdin.close();
      await process.stdout.drain<void>();
      await process.stderr.drain<void>();
      return process.exitCode;
    }

    expect(await generate('0.10.3+143', 'ok.h'), 0);
    expect(
      File(p.join(temp.path, 'ok.h')).readAsStringSync(),
      contains('#define OTZ_EMBEDDED_RELEASE_TAG "0.10.3+143"'),
    );

    for (final bad in ['0.10.3"x', r'0.10\3', '0.10 3', r'$(id)']) {
      expect(await generate(bad, 'bad.h'), isNot(0), reason: 'accepted: $bad');
    }
  });
}
