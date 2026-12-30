import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// כלל הגרסה של מאפייני הקבצים (docs/security/file-properties-map.md):
/// שדות מספריים = major.minor.patch.hotfix (עד 65535 כל אחד), טקסט = הגרסה
/// המלאה עם מספר הבנייה. מספר הבנייה אינו נכנס לשדה מספרי ואינו נחתך.
/// אותו כלל ממומש ב-PowerShell (tool/windows/OtzariaVersion.ps1) וב-CMake
/// (windows/product_identity.cmake) והטסט מריץ את שניהם על אותה טבלה.

String _read(String path) =>
    File(path).readAsStringSync(encoding: utf8).replaceAll('\r\n', '\n');

bool _hasTool(String name, List<String> args) {
  try {
    return Process.runSync(name, args).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

final _hasPwsh = _hasTool('pwsh', ['-NoProfile', '-Command', 'exit 0']);
final _hasCmake = _hasTool('cmake', ['--version']);

/// null = הגרסה נדחית.
String? _powerShell(String version, {bool tag = false}) {
  final result = Process.runSync('pwsh', [
    '-NoProfile',
    '-NonInteractive',
    '-Command',
    '. ./tool/windows/OtzariaVersion.ps1; '
        "(ConvertTo-OtzariaWindowsVersion -Version '$version'"
        '${tag ? ' -ReleaseTag' : ''} 3>\$null).Numeric',
  ], stdoutEncoding: utf8);
  return result.exitCode == 0 ? (result.stdout as String).trim() : null;
}

/// הכלל של CMake לגרסת pubspec (`major.minor.patch+code`).
String? _cmake(int major, int minor, int patch, int build) {
  final dir = Directory.systemTemp.createTempSync('otz_version_');
  try {
    final script = File('${dir.path}/probe.cmake')
      ..writeAsStringSync(
        'include("${Directory.current.path.replaceAll('\\', '/')}/windows/product_identity.cmake")\n'
        'set(FLUTTER_VERSION_MAJOR $major)\n'
        'set(FLUTTER_VERSION_MINOR $minor)\n'
        'set(FLUTTER_VERSION_PATCH $patch)\n'
        'set(FLUTTER_VERSION_BUILD $build)\n'
        'otzaria_resolve_hotfix(hotfix)\n'
        'message(STATUS "numeric=\${FLUTTER_VERSION_MAJOR}.\${FLUTTER_VERSION_MINOR}.\${FLUTTER_VERSION_PATCH}.\${hotfix}")\n',
      );
    final result = Process.runSync('cmake', ['-P', script.path]);
    if (result.exitCode != 0) return null;
    return RegExp(
      r'numeric=(\S+)',
    ).firstMatch('${result.stdout}${result.stderr}')!.group(1);
  } finally {
    dir.deleteSync(recursive: true);
  }
}

List<int> _parts(String numeric) =>
    numeric.split('.').map(int.parse).toList(growable: false);

int _compare(List<int> a, List<int> b) {
  for (var i = 0; i < 4; i++) {
    if (a[i] != b[i]) return a[i].compareTo(b[i]);
  }
  return 0;
}

void main() {
  // גרסת pubspec -> השדה המספרי המצופה (null = נדחית).
  const pubspecCases = <String, String?>{
    '0.9.98+99803': '0.9.98.3', // מספר בנייה מעל 16 סיביות
    '0.9.98+99800': '0.9.98.0',
    '0.9.98+99899': '0.9.98.99', // תיקון חירום מקסימלי
    '0.9.99+99900': '0.9.99.0', // הגרסה העוקבת
    '0.10.0+100000': '0.10.0.0',
    '1.0.0+1000000': '1.0.0.0',
    '1.2.3+1020307': '1.2.3.7',
    '0.9.98': '0.9.98.0', // בלי מספר בנייה
    '0.9.98+7': '0.9.98.0', // לא קוד גרסה: hotfix 0, לא גלישה
    '0.9.98+99900': '0.9.98.0', // hotfix 100 מחוץ לטווח
    '65536.0.0+65536000000': null, // חלק שאינו נכנס ל-16 סיביות
    '0.65536.0+655360000': null,
    '0.9.98.100': null, // hotfix מחוץ ל-0..99
    '0.9': null,
    'abc': null,
  };

  group('כלל הגרסה: PowerShell', () {
    for (final entry in pubspecCases.entries) {
      test('pubspec ${entry.key} -> ${entry.value ?? 'נדחית'}', () {
        expect(_powerShell(entry.key), entry.value);
      });
    }

    test('פורמט תג השחרור <version>[.<hotfix>]+<run>', () {
      expect(_powerShell('0.9.98.3+809', tag: true), '0.9.98.3');
      expect(_powerShell('0.9.98.2+807', tag: true), '0.9.98.2');
      // תג בן שלושה חלקים: מספר הריצה אינו hotfix.
      expect(_powerShell('0.9.98+801', tag: true), '0.9.98.0');
      expect(_powerShell('0.9.98+70000', tag: true), '0.9.98.0');
      expect(_powerShell('0.9.98.100+1', tag: true), isNull);
    });

    test('גרסאות עוקבות ו-hotfix מתקדמים באופן מונוטוני', () {
      final sequence = [
        '0.9.98+99800',
        '0.9.98+99801',
        '0.9.98+99802',
        '0.9.98+99803',
        '0.9.98+99899',
        '0.9.99+99900',
        '0.10.0+100000',
        '1.0.0+1000000',
      ].map((v) => _parts(_powerShell(v)!)).toList();
      for (var i = 1; i < sequence.length; i++) {
        expect(
          _compare(sequence[i - 1], sequence[i]),
          lessThan(0),
          reason: '${sequence[i - 1]} < ${sequence[i]}',
        );
      }
      final tags = [
        '0.9.98.1+801',
        '0.9.98.2+807',
        '0.9.98.3+809',
        '0.9.99+812',
      ].map((t) => _parts(_powerShell(t, tag: true)!)).toList();
      for (var i = 1; i < tags.length; i++) {
        expect(_compare(tags[i - 1], tags[i]), lessThan(0));
      }
    });

    test('שום שדה מספרי אינו גולש מעבר ל-16 סיביות', () {
      for (final entry in pubspecCases.entries) {
        final numeric = _powerShell(entry.key);
        if (numeric == null) continue;
        expect(_parts(numeric).every((p) => p >= 0 && p <= 65535), isTrue);
      }
    });
  }, skip: _hasPwsh ? false : 'pwsh לא מותקן');

  group('כלל הגרסה: CMake זהה ל-PowerShell', () {
    for (final entry in pubspecCases.entries) {
      final match = RegExp(
        r'^(\d+)\.(\d+)\.(\d+)\+(\d+)$',
      ).firstMatch(entry.key);
      if (match == null) continue;
      test('pubspec ${entry.key}', () {
        final cmake = _cmake(
          int.parse(match.group(1)!),
          int.parse(match.group(2)!),
          int.parse(match.group(3)!),
          int.parse(match.group(4)!),
        );
        expect(cmake, entry.value);
      });
    }
  }, skip: _hasCmake ? false : 'cmake לא מותקן');

  group('מקור הגרסה הרשמי', () {
    test('pubspec ו-version.json עקביים ומשחזרים קוד גרסה תקין', () {
      final match = RegExp(
        r'^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)\s*$',
        multiLine: true,
      ).firstMatch(_read('pubspec.yaml'))!;
      final major = int.parse(match.group(1)!);
      final minor = int.parse(match.group(2)!);
      final patch = int.parse(match.group(3)!);
      final build = int.parse(match.group(4)!);
      final file = jsonDecode(
        _read('tool/version/version.json'),
      ) as Map<String, dynamic>;
      expect(file['version'], '$major.$minor.$patch');
      final hotfix = (file['hotfix'] ?? 0) as int;
      expect(build, major * 1000000 + minor * 10000 + patch * 100 + hotfix);
    });

    test('ה-workflow מעביר את הגרסה המלאה, לא את הקטועה', () {
      final wf = _read('.github/workflows/build-and-announce.yml');
      final embeds = wf
          .split('\n')
          .where((line) => line.contains('Set-OtzariaVersionInfo.ps1'))
          .toList();
      expect(embeds, hasLength(3));
      for (final line in embeds) {
        expect(line, isNot(contains(".Split('+')[0]")), reason: line);
        expect(line, contains("^version:').Line.Split(' ')[1]"), reason: line);
      }
    });

    test('קריאות ISCC של המתקינים מקבלות גרסה מלאה ממשתני הסביבה', () {
      final lines = _read(
        '.github/workflows/build-and-announce.yml',
      ).split('\n');
      var installers = 0;
      for (var i = 0; i < lines.length; i++) {
        if (!lines[i].contains(
          r'& "$env:ISCC" @(& ./tool/signing/windows/inno_args.ps1',
        )) {
          continue;
        }
        if (lines[i].contains('download_assistant.iss')) {
          // המסייע גוזר את המספר מהתג בתוך הסקריפט; אין משתנה סביבה נוסף.
          expect(
            lines[i - 1],
            isNot(contains('Set-OtzariaVersionEnvironment')),
          );
          continue;
        }
        installers++;
        expect(lines[i - 1], contains('Set-OtzariaVersionEnvironment'));
        expect(lines[i - 1], contains('Get-OtzariaPubspecVersion'));
      }
      expect(installers, 4);
    });

    test('מסייע ההורדה גוזר מספר גרסה מהתג בתוך הסקריפט', () {
      final iss = _read('installer/download_assistant.iss');
      expect(
        iss,
        contains('#define OtzariaVersionNumeric TagVersionPart + ".0"'),
      );
      expect(iss, contains('#define OtzariaVersionNumeric "0.0.0.0"'));
      expect(iss, isNot(contains('OTZARIA_VERSION_NUMERIC')));
    });
  });
}
