import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// בדיקות מבנה של אימות החתימות במסייע ההורדה ל-Windows (installer/download_assistant_verify.iss).
/// Pascal Script אינו ניתן להרצה כאן; ההתנהגות עצמה נבדקת ב-CI מול מאמת אמיתי
/// (tool/verify/windows_assistant/run_dev_verify.ps1). כאן נבדק מה שאפשר בלי Inno:
/// ש-PinnedFingerprints ריק אינו נוגע ברשת ובמאמת, שהמניפסט מנותח רק אחרי האימות, שהקבצים
/// נבדקים לפני השימוש ואחרי ההנחה ולפני ההפעלה, ושמסלולי הפיתוח אינם בייצור.
String _read(String name) => File('installer/$name').readAsStringSync();

String _expand(String text) => text.replaceAllMapped(
  RegExp(r'^#include "([^"]+)"[ \t]*\r?$', multiLine: true),
  (m) {
    final file = File('installer/${m[1]}');
    return file.existsSync() ? _expand(file.readAsStringSync()) : m[0]!;
  },
);

String _routine(String script, String signature) {
  final start = script.indexOf(signature);
  expect(start, greaterThanOrEqualTo(0), reason: signature);
  final end = script.indexOf('\nend;', start);
  expect(end, greaterThan(start), reason: signature);
  return script.substring(start, end);
}

/// הטקסט של ענף ה-#if (עד #else) וענף ה-#else (עד #endif) של PinnedFingerprints בקובץ האימות.
({String strict, String empty}) _branches(String verify) {
  final start = verify.indexOf('#if PinnedFingerprints != ""');
  final otherwise = verify.indexOf('\n#else', start);
  final end = verify.indexOf('\n#endif', otherwise);
  expect(start, greaterThanOrEqualTo(0));
  expect(otherwise, greaterThan(start));
  expect(end, greaterThan(otherwise));
  return (
    strict: verify.substring(start, otherwise),
    empty: verify.substring(otherwise, end),
  );
}

void main() {
  final verify = _read('download_assistant_verify.iss');
  final script = _expand(_read('download_assistant.iss'));

  test('PinnedFingerprints ריק: אין רשת, אין מאמת ואין חתימות', () {
    final branches = _branches(verify);
    final empty = branches.empty;
    for (final forbidden in const [
      'Exec',
      'FetchToTemp',
      'FetchSignatureAsset',
      'ExtractTemporaryFile',
      'SHA256SUMS',
      'otzaria_verify',
      'CustomMessage',
      'DownloadTemporaryFile',
    ]) {
      expect(empty, isNot(contains(forbidden)), reason: forbidden);
    }
    // ההתנהגות כמו לפני התכונה: קריאת הקובץ כפי שהוא, והבדיקות שמחזירות אמת.
    expect(
      _routine(empty, 'function ReadVerifiedManifest('),
      contains('Result := LoadStringFromFile(SourcePath, Raw);'),
    );
    for (final stub in const [
      'StrictVerifyCache',
      'StrictVerifyOutput',
      'StrictVerifyRunTarget',
    ]) {
      expect(
        _routine(empty, 'function $stub()'),
        contains('Result := True;'),
        reason: stub,
      );
    }
    // ברירת המחדל ריקה, והמאמת נדרש כקובץ רק במצב מחמיר.
    expect(
      script,
      contains(
        '#define PinnedFingerprints GetEnv("OTZARIA_PINNED_FINGERPRINTS")',
      ),
    );
    final filesGate = RegExp(
      r'#if PinnedFingerprints != ""\s*#if !FileExists\(VerifierExe\)[\s\S]*?\[Files\]\s*(?:;[^\n]*\n\s*)*Source: "\{#VerifierExe\}"; DestDir: "\{tmp\}"; Flags: dontcopy\s*#endif',
    );
    expect(script, matches(filesGate));
    expect(
      RegExp(r'\{#VerifierExe\}').allMatches(script).length,
      1,
      reason: 'המאמת מוזכר ב-[Files] בלבד',
    );
  });

  test('מצב מחמיר: Exec ישיר של המאמת, בלי מעטפת, עם כל הארגומנטים', () {
    final branches = _branches(verify);
    final strict = branches.strict;
    expect(strict, contains('ExtractTemporaryFile(VerifierExeName)'));
    final run = _routine(strict, 'function RunVerifier(');
    expect(run, contains('ExecAndLogOutput(VerifierPath(), Args'));
    expect(run, contains('SW_HIDE'));
    expect(run, contains('ewWaitUntilTerminated'));
    for (final shell in const ['ShellExec', 'cmd.exe', 'powershell', 'pwsh']) {
      expect(strict, isNot(contains(shell)), reason: shell);
    }
    final base = _routine(strict, 'function VerifierBaseArgs(');
    expect(base, contains('ReleaseVerifierBundleArgs('));
    expect(base, contains('VerifiedManifestCopy, VerifiedTag, VerifierPins'));
    final args = _routine(
      _read('release_verifier_bundle.iss'),
      'function ReleaseVerifierBundleArgs(',
    );
    for (final flag in const [
      "'verify' + Pins",
      '--repository "Otzaria/otzaria"',
      '--sums "',
      '--sums-sig "',
      '--key "',
      '--manifest "',
      '--manifest-sig "',
      '--legacy-manifest "',
      '--tag "',
    ]) {
      expect(args, contains(flag), reason: flag);
    }
    expect(strict, contains("' --list \"'"));
    expect(strict, contains("' --file \"'"));
    expect(
      _routine(strict, 'function PreparePins('),
      contains("ReleaseVerifierPins('{#PinnedFingerprints}', VerifierPins)"),
    );
    expect(
      _routine(
        _read('release_verifier_bundle.iss'),
        'function ReleaseVerifierPins(',
      ),
      contains("' --fingerprint '"),
    );
    // קובצי החתימה מ-Otzaria/otzaria בלבד, בתג שננעל.
    expect(strict, contains("SignedRepository = 'Otzaria/otzaria';"));
    expect(
      RegExp(r'FetchSignatureAsset\(\w+AssetName\);').allMatches(strict).length,
      5,
    );
  });

  test('המניפסט מנותח רק מהבתים שאומתו, ובכל כישלון לא נטען דבר', () {
    final branches = _branches(verify);
    final load = _routine(script, 'function LoadReleaseManifest(');
    expect(
      load,
      contains('ReadVerifiedManifest(ManifestPath, ManifestRaw)'),
      reason: 'המסלול האמיתי',
    );
    expect(
      load,
      contains("ReadVerifiedManifest('{#DevManifestFile}', ManifestRaw)"),
      reason: 'מסלול הפיתוח הישן אינו עוקף את האימות',
    );
    expect(load, isNot(contains('LoadStringFromFile')));
    // ParseManifest נקרא רק אחרי ReadVerifiedManifest, באותו תנאי.
    final real = load.substring(load.lastIndexOf('ReadVerifiedManifest('));
    expect(real, contains('exit;'));
    expect(
      real.indexOf('exit;'),
      lessThan(real.indexOf('Result := ParseManifest(ManifestRaw);')),
    );
    final parseCalls = RegExp(
      r'[^\w]ParseManifest\(',
    ).allMatches(script).length;
    expect(
      parseCalls,
      4,
      reason:
          'ההגדרה, שני מסלולי LoadReleaseManifest ושגרת הפיתוח DevVerifyRun',
    );
    // ההעתק הפרטי נבדק, נקרא מחדש והבתים מושווים.
    final read = _routine(
      branches.strict,
      'function ReadVerifiedManifest(',
    );
    expect(read, contains('CopyFile(SourcePath, VerifiedManifestCopy, False)'));
    expect(read, contains('(Raw <> Before)'));
    expect(read, contains('if Code <> 0 then'));
    // כל שגיאה של המאמת מכשילה: אין "הצלחה" אלא כשהקוד הוא 0.
    expect(
      read.indexOf('if Code <> 0 then'),
      lessThan(read.lastIndexOf('Result := True;')),
    );
    // המניפסט נבדק מול התג שננעל, וקובץ חתימה חסר הוא כישלון בלי נסיגה.
    expect(read, contains("VerifyFail('VerifyUnsigned')"));
    expect(read, contains('VerifiedTag := PinnedTag;'));
  });

  test('הקבצים נבדקים לפני ההרכבה, אחרי ההנחה ולפני ההפעלה', () {
    final branches = _branches(verify);
    final prepare = _routine(script, 'function PrepareOutput()');
    final cache = prepare.indexOf('StrictVerifyCache()');
    expect(cache, greaterThan(0));
    expect(cache, lessThan(prepare.indexOf('AssembleAsset(')));
    expect(cache, lessThan(prepare.indexOf('CopyToOutput(')));
    final output = prepare.indexOf('StrictVerifyOutput()');
    expect(output, greaterThan(prepare.indexOf('finally')));
    expect(output, lessThan(prepare.indexOf('ResultText :=')));
    expect(output, lessThan(prepare.lastIndexOf('Result := True;')));
    expect(
      prepare.substring(output, output + 120),
      contains("RunAfterExe := '';"),
      reason: 'כישלון אינו משאיר מתקין להפעלה',
    );
    final run = _routine(script, 'function RunInstaller()');
    expect(
      run.indexOf('StrictVerifyRunTarget()'),
      lessThan(run.indexOf('ShellExec(')),
    );
    expect(run, contains('Result := False;'));
    // כל הפעלה של RunAfterExe עוברת ב-RunInstaller.
    expect(
      RegExp(r'ShellExec\([^;]*RunAfterExe').allMatches(script).length,
      1,
    );
    // החותם של המטמון אינו מספיק: המאמת מחשב hash (ולכן אין כאן קיצור לפי חותם).
    final strict = branches.strict;
    expect(strict, isNot(contains('FileMatchesMarker')));
    expect(strict, isNot(contains('CachedFileIsGood')));
    expect(strict, isNot(contains('ReadMarkerHex')));
    // קובץ מורכב מושווה ל-sha256 של המניפסט שאומת, ולא מתקבל לפי חותם.
    final whole = _routine(strict, 'function VerifyWholeFile(');
    expect(
      whole,
      contains(
        'VerifyManifestFile(Path, AssetSha[AssetIndex], AssetSize[AssetIndex])',
      ),
    );
    final manifestFile = _routine(strict, 'function VerifyManifestFile(');
    expect(manifestFile, contains('HashFile(Path) = Lowercase(Sha)'));
    expect(manifestFile, contains('(Actual = Size)'));
    expect(manifestFile, contains('DiscardVerifiedFile(Path);'));
    // רק קבצים של Otzaria/otzaria בתג שאומת מכוסים; האחרים (ספרייה, מחברי זמננו) דרך המניפסט.
    expect(
      _routine(strict, 'function IsSignedAsset('),
      allOf(
        contains('AssetRepo[AssetIndex], SignedRepository'),
        contains('AssetTag[AssetIndex] = VerifiedTag'),
      ),
    );
  });

  test('כל שימוש במסלולי הפיתוח נמצא בתוך #ifdef DevVerifyDump', () {
    for (final entry in {
      'download_assistant_verify.iss': verify,
      'download_assistant.iss': _read('download_assistant.iss'),
    }.entries) {
      final stack = <String>[];
      var line = 0;
      for (final text in entry.value.split('\n')) {
        line++;
        final directive = RegExp(r'^#(ifdef|ifndef|if|else|endif)\b(.*)')
            .firstMatch(text.trim());
        if (directive != null) {
          switch (directive[1]!) {
            case 'ifdef':
              stack.add(directive[2]!.trim());
            case 'ifndef' || 'if':
              stack.add('!${directive[2]!.trim()}');
            case 'else':
              stack.add('else ${stack.removeLast()}');
            case 'endif':
              stack.removeLast();
          }
          continue;
        }
        final code = text.split('{').first;
        final usesDev =
            code.contains('DevParam(') ||
            text.contains('{param:Dev') ||
            code.contains('DevVerifyRun(');
        if (usesDev) {
          expect(
            stack,
            contains('DevVerifyDump'),
            reason: '${entry.key}:$line ${text.trim()}',
          );
        }
      }
      expect(stack, isEmpty, reason: '${entry.key}: #if שלא נסגר');
    }
  });
}
