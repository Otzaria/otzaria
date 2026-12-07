import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/identity/generate_identity.dart';

/// הזהות של קבצי Windows ושל מטא-דאטה של אריזות היא מקור אחד:
/// tool/identity/product_identity.json. הקבצים הנגזרים נוצרים ממנו
/// (tool/identity/generate_identity.dart) והטסט מונע סטייה בכל מקום אחר.

String _read(String path) =>
    File(path).readAsStringSync(encoding: utf8).replaceAll('\r\n', '\n');

final _identity = jsonDecode(
  _read('tool/identity/product_identity.json'),
) as Map<String, dynamic>;
final _components = _identity['components'] as Map<String, dynamic>;
final _installers = _identity['installers'] as Map<String, dynamic>;

String _define(String text, String name) {
  final match = RegExp(
    '^#define\\s+$name\\s+"(.*)"\\s*\$',
    multiLine: true,
  ).firstMatch(text);
  expect(match, isNotNull, reason: '$name חסר');
  return match!.group(1)!;
}

String _rcValue(String rc, String key) {
  final match = RegExp(
    '^\\s*VALUE "$key",\\s*(.+?)\\s*"[\\\\]0"\\s*\$',
    multiLine: true,
  ).firstMatch(rc);
  expect(match, isNotNull, reason: '$key חסר ב-VERSIONINFO');
  return match!.group(1)!;
}

String _issSetting(String iss, String key) {
  final match = RegExp('^$key=(.+)\$', multiLine: true).firstMatch(iss);
  expect(match, isNotNull, reason: '$key חסר');
  return match!.group(1)!.trim();
}

String _yamlValue(String yaml, String key) {
  final match = RegExp(
    '^\\s*$key:\\s*(.+?)\\s*\$',
    multiLine: true,
  ).firstMatch(yaml);
  expect(match, isNotNull, reason: '$key חסר');
  return match!.group(1)!;
}

bool _gitIgnored(String path) {
  final result = Process.runSync('git', ['check-ignore', '-q', path]);
  return result.exitCode == 0;
}

List<String> _gitTracked() {
  final result = Process.runSync('git', ['ls-files']);
  return (result.stdout as String).split('\n');
}

void main() {
  group('מקור הזהות', () {
    test('הערכים הרשמיים', () {
      expect(_identity['company'], 'Otzaria Project');
      expect(_identity['productName'], 'Otzaria / אוצריא');
      expect(_identity['website'], 'https://otzaria.org');
      expect(_identity['contactEmail'], 'otzaria.1@gmail.com');
      expect(_identity['licenseSpdx'], 'LicenseRef-Otzaria-Personal-Use');
    });

    test('זכויות היוצרים זהות לשורה ב-LICENSE', () {
      final line = RegExp(
        r'^Copyright \(c\) \d{4} .+$',
        multiLine: true,
      ).firstMatch(_read('LICENSE'))!.group(0)!.trim();
      expect(_identity['legalCopyright'], line);
      expect(line, startsWith('Copyright (c) 2026 ${_identity['company']}'));
    });

    test(
      'הקבצים הנגזרים עדכניים (dart tool/identity/generate_identity.dart)',
      () {
        expect(staleFiles('.'), isEmpty);
      },
    );

    test('הכותרת של Windows ו-include של Inno נגזרים מה-JSON', () {
      final header = _read('windows/product_identity.h');
      expect(_define(header, 'OTZ_COMPANY_NAME'), _identity['company']);
      expect(_define(header, 'OTZ_PRODUCT_NAME'), _identity['productName']);
      expect(
        _define(header, 'OTZ_LEGAL_COPYRIGHT'),
        _identity['legalCopyright'],
      );
      final inc = _read('installer/product_identity.iss');
      expect(_define(inc, 'OtzariaPublisher'), _identity['company']);
      expect(_define(inc, 'OtzariaProductName'), _identity['productName']);
      expect(_define(inc, 'OtzariaWebsite'), _identity['website']);
      expect(_define(inc, 'OtzariaCopyright'), _identity['legalCopyright']);
    });
  });

  group('קבצי המקור נכנסים ל-git', () {
    const sources = [
      'windows/product_identity.h',
      'windows/product_identity.cmake',
      'windows/crash_wer/crash_wer.rc',
      'windows/crash_wer/CMakeLists.txt',
      'windows/launcher/launcher.rc',
      'windows/runner/Runner.rc',
      'installer/product_identity.iss',
      'tool/identity/product_identity.json',
      'tool/identity/generate_identity.dart',
      'tool/windows/OtzariaVersion.ps1',
      'tool/windows/Set-OtzariaVersionInfo.ps1',
      'tool/windows/Get-OtzariaFileProperties.ps1',
      'tool/identity/check_linux_package.sh',
      '.github/workflows/windows_identity_qa.yml',
    ];

    test('אף קובץ זהות אינו מסונן ב-.gitignore', () {
      // windows/* מסונן; בלי חריגה מפורשת קובץ חדש נבלע ב-git add וב-clone חסר.
      final ignored = sources.where(_gitIgnored).toList();
      expect(ignored, isEmpty);
    });

    test('וכולם tracked (נבדק על האינדקס)', () {
      final tracked = _gitTracked();
      expect(
        sources.where((path) => !tracked.contains(path)).toList(),
        isEmpty,
      );
    });
  });

  group('VERSIONINFO של קבצי ה-rc', () {
    const rcFiles = {
      'windows/runner/Runner.rc': 'otzaria.exe',
      'windows/launcher/launcher.rc': 'otzaria_launcher.exe',
      'windows/crash_wer/crash_wer.rc': 'otzaria_crash_wer.dll',
    };

    for (final entry in rcFiles.entries) {
      test('${entry.key} משתמש בזהות המשותפת', () {
        final rc = _read(entry.key);
        final component = _components[entry.value] as Map<String, dynamic>;
        final prefix = componentMacroPrefix(component['internalName']);
        final header = _read('windows/product_identity.h');

        expect(rc, contains('#include "../product_identity.h"'));
        expect(_rcValue(rc, 'CompanyName'), 'OTZ_COMPANY_NAME');
        expect(_rcValue(rc, 'ProductName'), 'OTZ_PRODUCT_NAME');
        expect(_rcValue(rc, 'LegalCopyright'), 'OTZ_LEGAL_COPYRIGHT');
        expect(_rcValue(rc, 'FileVersion'), 'OTZ_VERSION_TEXT');
        expect(_rcValue(rc, 'ProductVersion'), 'OTZ_VERSION_TEXT');
        expect(_rcValue(rc, 'FileDescription'), '${prefix}_DESCRIPTION');
        expect(_rcValue(rc, 'InternalName'), '${prefix}_INTERNAL_NAME');
        expect(
          _rcValue(rc, 'OriginalFilename'),
          '${prefix}_ORIGINAL_FILENAME',
        );
        expect(
          _define(header, '${prefix}_DESCRIPTION'),
          component['description'],
        );
        expect(
          _define(header, '${prefix}_INTERNAL_NAME'),
          component['internalName'],
        );
        expect(_define(header, '${prefix}_ORIGINAL_FILENAME'), entry.value);
        expect(rc, contains('FILEVERSION OTZ_VERSION_NUMERIC'));
        expect(rc, contains('PRODUCTVERSION OTZ_VERSION_NUMERIC'));
        // Unicode ולא 1252: אחרת העברית ב-Details מושחתת.
        expect(rc, contains('BLOCK "040904B0"'));
        expect(rc, contains('0x409, 1200'));
        expect(rc, isNot(contains('1252')));
      });
    }

    test('כל rc נכלל בקובץ ה-CMake שלו והגרסה מוחלת על היעד', () {
      expect(_read('windows/runner/CMakeLists.txt'), contains('"Runner.rc"'));
      expect(
        _read('windows/launcher/CMakeLists.txt'),
        contains('"launcher.rc"'),
      );
      expect(
        _read('windows/crash_wer/CMakeLists.txt'),
        contains('"crash_wer.rc"'),
      );
      expect(
        _read('windows/runner/CMakeLists.txt'),
        contains(r'otzaria_apply_version_info(${BINARY_NAME})'),
      );
      expect(
        _read('windows/launcher/CMakeLists.txt'),
        contains('otzaria_apply_version_info(otzaria_launcher)'),
      );
      expect(
        _read('windows/crash_wer/CMakeLists.txt'),
        contains('otzaria_apply_version_info(otzaria_crash_wer)'),
      );
      expect(
        _read('windows/CMakeLists.txt'),
        contains('product_identity.cmake'),
      );
    });
  });

  group('Inno Setup', () {
    const installers = {
      'installer/otzaria.iss': 'setup',
      'installer/otzaria_full.iss': 'setupFull',
      'installer/download_assistant.iss': 'downloadAssistant',
    };

    for (final entry in installers.entries) {
      test('${entry.key}: מפרסם וזכויות יוצרים מהזהות המשותפת', () {
        final iss = _read(entry.key);
        final spec = _installers[entry.value] as Map<String, dynamic>;
        expect(iss, contains('#include "product_identity.iss"'));
        expect(iss, contains('AppCopyright={#OtzariaCopyright}'));
        expect(iss, contains('VersionInfoCompany={#OtzariaPublisher}'));
        expect(iss, contains('VersionInfoCopyright={#OtzariaCopyright}'));
        expect(iss, contains('VersionInfoVersion={#OtzariaVersionNumeric}'));
        expect(_issSetting(iss, 'VersionInfoDescription'), spec['description']);
        if (entry.value == 'downloadAssistant') {
          expect(
            _issSetting(iss, 'VersionInfoProductName'),
            spec['productName'],
          );
        } else {
          expect(
            iss,
            contains('VersionInfoProductName={#OtzariaProductName}'),
          );
        }
      });
    }

    test('המתקינים הרגילים: מפרסם, אתר וגרסת טקסט מלאה', () {
      for (final path in installers.keys.take(2)) {
        final iss = _read(path);
        expect(iss, contains('#define MyAppPublisher OtzariaPublisher'));
        expect(iss, contains('#define MyAppURL OtzariaWebsite'));
        expect(
          iss,
          contains('VersionInfoProductTextVersion={#OtzariaVersionText}'),
        );
        expect(iss, contains('AppVersion={#MyAppVersion}'));
        // ללא משתני הסביבה: נופלים לגרסה בת שלושה חלקים, לא לערך שרירותי.
        expect(
          iss,
          contains('#define OtzariaVersionNumeric MyAppVersion + ".0"'),
        );
        expect(iss, contains('GetEnv("OTZARIA_VERSION_TEXT")'));
        expect(iss, contains('GetEnv("OTZARIA_VERSION_NUMERIC")'));
      }
    });

    test('מסייע ההורדה: הגרסה מהתג ולא קבועה', () {
      final iss = _read('installer/download_assistant.iss');
      expect(iss, isNot(contains('AppVersion=1.0')));
      expect(iss, contains('AppVersion={#TagVersionPart}'));
      expect(iss, contains('AppPublisher={#OtzariaPublisher}'));
      expect(iss, contains('AppPublisherURL={#OtzariaWebsite}'));
      expect(
        iss,
        contains('VersionInfoProductTextVersion={#AssistantReleaseTag}'),
      );
      expect(iss, isNot(contains('{#TagVersionPart}.0')));
    });

    test('AppId לא השתנה (עדכון משתמשים קיימים)', () {
      for (final path in installers.keys.take(2)) {
        expect(
          _read(path),
          contains('AppId={{EEC4F712-CD05-4D15-A753-509E840A51A5}'),
        );
      }
      expect(
        _read('installer/download_assistant.iss'),
        contains('AppId={{9A6B5F2E-7C31-4E18-9D44-1F0B8C3A5D72}'),
      );
    });
  });

  group('אריזות macOS ו-Linux', () {
    final copyright = _identity['legalCopyright'] as String;

    test('macOS: זכויות יוצרים מהזהות; Bundle ID לא משתנה', () {
      final xc = _read('macos/Runner/Configs/AppInfo.xcconfig');
      final expected = copyright.replaceFirst('(c)', '©');
      expect(
        xc,
        contains('PRODUCT_COPYRIGHT = $expected. All rights reserved.'),
      );
      expect(xc, contains('PRODUCT_BUNDLE_IDENTIFIER = com.example.otzaria'));
    });

    test('deb: Maintainer הוא הפרויקט והאימייל מהזהות', () {
      final deb = _read('linux/packaging/deb/make_config.yaml');
      expect(_yamlValue(deb, 'name'), _identity['company']);
      expect(_yamlValue(deb, 'email'), _identity['contactEmail']);
      expect(deb, contains('package_name: otzaria'));
    });

    test('rpm: ספק, אורז, אתר ורישיון מהזהות', () {
      final rpm = _read('linux/packaging/rpm/make_config.yaml');
      expect(_yamlValue(rpm, 'vendor'), _identity['company']);
      expect(_yamlValue(rpm, 'packager'), _identity['company']);
      expect(_yamlValue(rpm, 'packagerEmail'), _identity['contactEmail']);
      expect(_yamlValue(rpm, 'url'), _identity['website']);
      expect(_yamlValue(rpm, 'license'), _identity['licenseSpdx']);
      expect(rpm, isNot(contains('UNLICENSE')));
    });

    test('metainfo: אתר מהזהות', () {
      expect(
        _read('linux/packaging/otzaria.metainfo.xml'),
        contains('<url type="homepage">${_identity['website']}</url>'),
      );
    });

    test('ה-workflow מוסיף Homepage ל-deb ו-Comment ל-desktop', () {
      final wf = _read('.github/workflows/build-and-announce.yml');
      expect(wf, contains("echo 'Homepage: ${_identity['website']}'"));
      expect(
        RegExp('Comment\\[he\\]=ספריית ספרי קודש').allMatches(wf).length,
        2,
      );
      // StartupWMClass רק אחרי אימות WM_CLASS בפועל.
      expect(wf, isNot(contains('StartupWMClass')));
    });
  });

  group('מעדכן Dart והדוח', () {
    test('מאפייני המעדכן מוטמעים אחרי הבנייה ולפני כל חתימה', () {
      final wf = _read('.github/workflows/build-and-announce.yml');
      for (final arch in const ['x64', 'arm64']) {
        final build = wf.indexOf(
          'build\\windows\\$arch\\runner\\Release\\otzaria_updater.exe"\n'
          '          if (\$LASTEXITCODE',
        );
        expect(build, isNonNegative, reason: arch);
        final embed = wf.indexOf(
          'Set-OtzariaVersionInfo.ps1 -File '
          '"build\\windows\\$arch\\runner\\Release\\otzaria_updater.exe"',
          build,
        );
        expect(embed, greaterThan(build), reason: arch);
        expect(embed - build, lessThan(400), reason: arch);
      }
    });

    test('מאפייני המאמת מוטמעים אחרי הקומפילציה', () {
      final wf = _read('.github/workflows/build-and-announce.yml');
      final compile = wf.indexOf('dart compile exe otzaria_verify.dart');
      final embed = wf.indexOf(
        'Set-OtzariaVersionInfo.ps1 -File otzaria_verify.exe',
      );
      expect(compile, isNonNegative);
      expect(embed, greaterThan(compile));
      expect(embed - compile, lessThan(400));
    });

    test('הסקריפט מסרב לקובץ חתום ולקובץ שאינו רכיב של אוצריא', () {
      final script = _read('tool/windows/Set-OtzariaVersionInfo.ps1');
      expect(script, contains("-ne 'NotSigned'"));
      expect(script, contains('is not an Otzaria component'));
    });

    test('דוח המאפיינים בודק את השדות הנדרשים', () {
      final script = _read('tool/windows/Get-OtzariaFileProperties.ps1');
      for (final field in const [
        'ProductName',
        'CompanyName',
        'FileDescription',
        'FileVersion',
        'ProductVersion',
        'OriginalFilename',
        'LegalCopyright',
        'Get-AuthenticodeSignature',
        'ExpectedVersion',
      ]) {
        expect(script, contains(field));
      }
    });
  });

  group('בדיקת איכות אמיתית ב-CI', () {
    test('workflow בונה Windows x64 ו-ARM64 ומריץ את הדוח על התוצרים', () {
      final wf = _read('.github/workflows/windows_identity_qa.yml');
      expect(wf, contains('windows-2025'));
      expect(wf, contains('windows-11-arm'));
      expect(wf, contains('flutter build windows --release'));
      expect(wf, contains('installer\\download_assistant.iss'));
      expect(wf, contains('otzaria_full.iss'));
      expect(wf, contains('otzaria.iss'));
      expect(wf, contains('Get-OtzariaFileProperties.ps1'));
      expect(wf, contains('-Strict'));
      expect(wf, contains('-ExpectedVersion'));
      expect(wf, contains('ExpectedAssistantVersion'));
      expect(wf, contains('generate_identity.dart --check'));
      for (final required in const [
        'otzaria.exe',
        'otzaria_launcher.exe',
        'otzaria_crash_wer.dll',
        'otzaria_updater.exe',
        'otzaria_verify.exe',
        'unins000.exe',
        'Otzaria-Download-Assistant-windows.exe',
      ]) {
        expect(wf, contains("'$required'"), reason: required);
      }
      for (final format in const ['csv', 'json', 'md']) {
        expect(wf, contains("'$format'"), reason: format);
      }
      expect(wf, contains('actions/upload-artifact@'));
      expect(wf, contains('name: Windows identity QA result'));
    });

    test('חבילות DEB ו-RPM אמיתיות נבדקות עם dpkg-deb ו-rpm בשחרור', () {
      final wf = _read('.github/workflows/build-and-announce.yml');
      expect(wf, contains('tool/identity/check_linux_package.sh'));
      final script = _read('tool/identity/check_linux_package.sh');
      expect(script, contains('dpkg-deb -f'));
      expect(script, contains('rpm -qp'));
      expect(script, contains('StartupWMClass'));
    });
  });

  group('שרידי תבנית ומפרסם ישן', () {
    final ownMetadataFiles = <String>[
      'windows/runner/Runner.rc',
      'windows/launcher/launcher.rc',
      'windows/crash_wer/crash_wer.rc',
      'windows/product_identity.h',
      'macos/Runner/Configs/AppInfo.xcconfig',
      'linux/packaging/deb/make_config.yaml',
      'linux/packaging/rpm/make_config.yaml',
      'linux/packaging/otzaria.metainfo.xml',
      'tool/identity/product_identity.json',
      ...Directory('installer')
          .listSync()
          .whereType<File>()
          .map((f) => f.path.replaceAll('\\', '/'))
          .where((p) => p.endsWith('.iss')),
    ];

    // תיקיית הנתונים הקיימת של משתמשים וה-Bundle ID נשארים בכוונה.
    final allowedLine = RegExp(
      'com\\.example[\\\\/]otzaria|PRODUCT_BUNDLE_IDENTIFIER|'
      'com\\.example הוא מזהה ברירת המחדל|מחיקת כל com\\.example',
    );
    final stalePattern = RegExp(
      r'com\.example|sivan22|sivan\.ratson',
      caseSensitive: false,
    );

    for (final path in ownMetadataFiles) {
      test('$path ללא com.example ו-sivan22', () {
        final offenders = <String>[];
        final lines = _read(path).split('\n');
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i];
          if (stalePattern.hasMatch(line) && !allowedLine.hasMatch(line)) {
            offenders.add('${i + 1}: ${line.trim()}');
          }
        }
        expect(offenders, isEmpty);
      });
    }
  });
}
