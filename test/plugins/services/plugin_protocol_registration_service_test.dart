import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/services/plugin_protocol_registration_service.dart';
import 'package:win32_registry/win32_registry.dart';

void main() {
  group('PluginProtocolRegistrationService', () {
    test(
      'buildWindowsRegistrationEntries uses executable for icon and open command',
      () {
        final entries =
            PluginProtocolRegistrationService.buildWindowsRegistrationEntries(
              r'C:\Program Files\Otzaria\otzaria.exe',
            );

        expect(entries.length, greaterThanOrEqualTo(4));
        expect(entries[2], (
          subkey: r'otzaria\DefaultIcon',
          name: '',
          value: const StringValue(r'C:\Program Files\Otzaria\otzaria.exe'),
        ));
        expect(entries[3], (
          subkey: r'otzaria\shell\open\command',
          name: '',
          value: const StringValue(
            r'"C:\Program Files\Otzaria\otzaria.exe" "%1"',
          ),
        ));
      },
    );

    test('buildWindowsRegistrationEntries מגדיר את פרוטוקול otzaria://', () {
      final entries =
          PluginProtocolRegistrationService.buildWindowsRegistrationEntries(
            r'C:\Program Files\Otzaria\otzaria.exe',
          );

      // בלי הערך הריק 'URL Protocol' — Windows לא מזהה את המפתח כפרוטוקול.
      expect(
        entries,
        contains((
          subkey: 'otzaria',
          name: 'URL Protocol',
          value: const StringValue(''),
        )),
        reason: 'חסר הסימון שהופך את המפתח ל-URL protocol',
      );
    });

    test('buildWindowsRegistrationEntries כולל שיוך קובץ .otzplugin', () {
      final entries =
          PluginProtocolRegistrationService.buildWindowsRegistrationEntries(
            r'C:\Program Files\Otzaria\otzaria.exe',
          );

      // פקודת open של ה-ProgID — פותחת את אוצריא בלחיצה על קובץ .otzplugin
      expect(
        entries,
        contains((
          subkey: r'OtzariaPluginFile\shell\open\command',
          name: '',
          value: const StringValue(
            r'"C:\Program Files\Otzaria\otzaria.exe" "%1"',
          ),
        )),
        reason: 'חסר הרישום של פקודת open עבור ProgID של ‎.otzplugin',
      );

      // DefaultIcon מצביע על משאב 1 ב-EXE (האייקון הייעודי לתוסף)
      expect(
        entries,
        contains((
          subkey: r'OtzariaPluginFile\DefaultIcon',
          name: '',
          value: const StringValue(r'C:\Program Files\Otzaria\otzaria.exe,1'),
        )),
        reason: 'DefaultIcon חייב להצביע על משאב ‎1 ב-EXE',
      );

      // Extension → ProgID
      expect(
        entries,
        contains((
          subkey: '.otzplugin',
          name: '',
          value: const StringValue('OtzariaPluginFile'),
        )),
        reason: 'חסר הקישור בין סיומת ‎.otzplugin ל-ProgID',
      );

      // EditFlags=FTA_NoRecentDocs — מונע הוספת .otzplugin ל-Jump List
      expect(
        entries,
        contains((
          subkey: 'OtzariaPluginFile',
          name: 'EditFlags',
          value: const DwordValue(0x00100000),
        )),
        reason: 'חסר דגל FTA_NoRecentDocs שמונע כניסה ל"מסמכים אחרונים"',
      );
    });

    test('כל המפתחות יחסיים — בלי קידומת hive', () {
      final entries =
          PluginProtocolRegistrationService.buildWindowsRegistrationEntries(
            r'C:\otzaria.exe',
          );
      for (final entry in entries) {
        expect(entry.subkey, isNot(startsWith('HKCU')));
        expect(entry.subkey, isNot(contains('Software\\Classes')));
      }
    });

    // "פרוטוקול מהימן" באופיס (issue #1167)
    test('buildOfficeTrustedProtocolKeys מכסה את כל גרסאות האופיס', () {
      final keys =
          PluginProtocolRegistrationService.buildOfficeTrustedProtocolKeys();

      expect(keys, hasLength(4));
      for (final version in const ['12.0', '14.0', '15.0', '16.0']) {
        expect(
          keys,
          contains(
            'Software\\Policies\\Microsoft\\Office\\$version\\Common\\Security\\'
            'Trusted Protocols\\All Applications\\otzaria:',
          ),
          reason: 'חסר מפתח פרוטוקול מהימן עבור Office $version',
        );
      }
    });

    test('buildLinuxDesktopEntry does not add leading or empty lines', () {
      final entry = PluginProtocolRegistrationService.buildLinuxDesktopEntry(
        executable: '/opt/otzaria/otzaria',
        scheme: 'otzaria',
      );

      final lines = entry.split('\n');
      expect(lines.first, '[Desktop Entry]');
      expect(
        lines.where((line) => line.trim().isEmpty).length,
        1,
      );
      expect(lines[lines.length - 2], 'StartupNotify=true');
    });

    test('buildLinuxDesktopEntry includes icon only when provided', () {
      final entry = PluginProtocolRegistrationService.buildLinuxDesktopEntry(
        executable: '/opt/otzaria/otzaria',
        scheme: 'otzaria',
        iconPath: '/opt/otzaria/icon.png',
      );

      expect(entry, contains('Icon=/opt/otzaria/icon.png'));
      expect(entry, contains('Name=Otzaria\nName[he]=אוצריא\n'));
      expect(
        entry.split('\n').where((line) => line.trim().isEmpty).length,
        1,
      );
    });

    test('buildLinuxDesktopEntry מוסיף MIME type של תוסף כשמסופק', () {
      final entry = PluginProtocolRegistrationService.buildLinuxDesktopEntry(
        executable: '/opt/otzaria/otzaria',
        scheme: 'otzaria',
        pluginMimeType: 'application/x-otzaria-plugin',
      );

      expect(
        entry,
        contains(
          'MimeType=x-scheme-handler/otzaria;application/x-otzaria-plugin;',
        ),
      );
    });

    group('isGeneratedLinuxDesktopEntry (issue #2777)', () {
      const launcher = '/opt/otzaria/otzaria';
      const binary = '/opt/otzaria/otzaria.bin';
      const icon = '/opt/otzaria/data/flutter_assets/assets/icon/icon.png';

      bool isGenerated(String content) =>
          PluginProtocolRegistrationService.isGeneratedLinuxDesktopEntry(
            content,
            executables: {launcher, binary},
            iconPath: icon,
          );

      String current({String? iconPath = icon}) =>
          PluginProtocolRegistrationService.buildLinuxDesktopEntry(
            executable: launcher,
            scheme: PluginProtocolRegistrationService.scheme,
            pluginMimeType: PluginProtocolRegistrationService.pluginMimeType,
            iconPath: iconPath,
          );

      // מה שגרסה 0.10.4 כתבה, כשהופעלה דרך ה-launcher.
      const releasedEntry =
          '[Desktop Entry]\n'
          'Version=1.0\n'
          'Type=Application\n'
          'Name=אוצריא\n'
          'Exec="$binary" %u\n'
          'Terminal=false\n'
          'MimeType=x-scheme-handler/otzaria;application/x-otzaria-plugin;\n'
          'Categories=Education;Utility;\n'
          'StartupNotify=true\n'
          'Icon=$icon\n';

      test('מזהה את הקובץ שהגרסה הנוכחית כותבת, עם אייקון ובלעדיו', () {
        expect(isGenerated(current()), isTrue);
        expect(isGenerated(current(iconPath: null)), isTrue);
      });

      test('מזהה קובץ שכתבה גרסה משוחררת', () {
        expect(isGenerated(releasedEntry), isTrue);
      });

      test('מזהה קובץ שנכתב עם שם האייקון הישן iconnew.png', () {
        expect(
          isGenerated(
            releasedEntry.replaceFirst(
              'assets/icon/icon.png',
              'assets/icon/iconnew.png',
            ),
          ),
          isTrue,
        );
      });

      test('קובץ שהמשתמש ערך אינו נחשב שלנו', () {
        expect(
          isGenerated(
            releasedEntry.replaceFirst('Name=אוצריא\n', 'Name=Otzaria\n'),
          ),
          isFalse,
        );
        expect(isGenerated('${current()}NoDisplay=true\n'), isFalse);
        expect(
          isGenerated(current().replaceAll(launcher, '/home/u/bin/otzaria')),
          isFalse,
        );
        expect(isGenerated(current().replaceAll('\n', '\r\n')), isFalse);
      });
    });

    group('hasSystemLinuxDesktopEntry (issue #2777)', () {
      late Directory root;

      setUp(() => root = Directory.systemTemp.createTempSync('otz_xdg_'));
      tearDown(() => root.deleteSync(recursive: true));

      String dataDir(String name, {bool withEntry = false}) {
        final dir = Directory('${root.path}/$name/applications')
          ..createSync(recursive: true);
        if (withEntry) {
          File('${dir.path}/otzaria.desktop').writeAsStringSync('');
        }
        return '${root.path}/$name';
      }

      bool hasEntry(String dirs) =>
          PluginProtocolRegistrationService.hasSystemLinuxDesktopEntry(
            dirs,
            userDesktopFile: '${root.path}/home/applications/otzaria.desktop',
          );

      test('מוצא את הקובץ של החבילה באחת התיקיות', () {
        final empty = dataDir('local');
        final system = dataDir('usr', withEntry: true);

        expect(hasEntry('$empty:$system'), isTrue);
        expect(hasEntry(empty), isFalse);
      });

      test('הקובץ של המשתמש עצמו אינו נחשב קובץ מערכת', () {
        expect(hasEntry(dataDir('home', withEntry: true)), isFalse);
      });
    });

    test(
      'רישום חוזר בלינוקס כשדבר לא השתנה אינו מפעיל אף תהליך',
      () async {
        final tools = _FakeLinuxTools();
        addTearDown(tools.dispose);
        final service = tools.service();
        await service.ensureRegistered();
        expect(
          tools.runs,
          contains('xdg-mime default otzaria.desktop x-scheme-handler/otzaria'),
        );

        tools.runs.clear();
        await service.ensureRegistered();
        expect(tools.runs, isEmpty);
      },
      skip: !Platform.isLinux,
    );

    test(
      'שיוך שנכשל בהפעלה אחת נרשם בהפעלה הבאה',
      () async {
        final tools = _FakeLinuxTools()..failing.add('xdg-mime');
        addTearDown(tools.dispose);
        await expectLater(tools.service().ensureRegistered(), throwsException);

        tools
          ..failing.clear()
          ..runs.clear();
        await tools.service().ensureRegistered();
        expect(
          tools.runs,
          containsAll([
            'xdg-mime default otzaria.desktop x-scheme-handler/otzaria',
            'xdg-mime default otzaria.desktop application/x-otzaria-plugin',
          ]),
        );
      },
      skip: !Platform.isLinux,
    );

    test(
      'שיוך ברירת המחדל שנמחק בזמן שהאפליקציה סגורה נרשם שוב',
      () async {
        final tools = _FakeLinuxTools();
        addTearDown(tools.dispose);
        await tools.service().ensureRegistered();
        File('${tools.home.path}/.config/mimeapps.list').deleteSync();

        tools.runs.clear();
        await tools.service().ensureRegistered();
        expect(
          tools.runs,
          contains('xdg-mime default otzaria.desktop x-scheme-handler/otzaria'),
        );
        expect(tools.runs, isNot(contains(startsWith('update-mime'))));
      },
      skip: !Platform.isLinux,
    );

    test('בודק את ברירת המחדל המדויקת עבור שני סוגי MIME', () {
      const scheme = 'x-scheme-handler/otzaria';
      const plugin = 'application/x-otzaria-plugin';
      const handler = 'otzaria.desktop';
      bool hasDefaults(String content) =>
          PluginProtocolRegistrationService.hasLinuxAssociations(
            content,
            defaults: true,
          );

      expect(
        hasDefaults(
          '[Default Applications]\n$scheme=$handler;other.desktop;\n'
          '$plugin=$handler;\n',
        ),
        isTrue,
      );
      expect(
        hasDefaults(
          '[Default Applications]\n$scheme=other.desktop;$handler;\n'
          '$plugin=$handler;\n[Added Associations]\n$scheme=$handler;\n',
        ),
        isFalse,
      );
      expect(
        hasDefaults(
          '[Default Applications]\n$scheme=$handler;\n'
          '[Removed Associations]\n$plugin=$handler;\n',
        ),
        isFalse,
      );
      expect(
        hasDefaults(
          '[Default Applications]\n$scheme=$handler.extra;\n'
          '$plugin=$handler;\n',
        ),
        isFalse,
      );
    });

    test('מטמון שולחן העבודה כולל את אוצריא לשני סוגי MIME', () {
      const scheme = 'x-scheme-handler/otzaria';
      const plugin = 'application/x-otzaria-plugin';
      const handler = 'otzaria.desktop';
      const incomplete = '[MIME Cache]\n$scheme=other.desktop;$handler;\n';
      bool hasBoth(String content) =>
          PluginProtocolRegistrationService.hasLinuxAssociations(
            content,
            defaults: false,
          );

      expect(hasBoth(incomplete), isFalse);
      expect(hasBoth('$incomplete$plugin=$handler;\n'), isTrue);
    });

    test('writeIfChanged כותב רק כשהתוכן שונה', () async {
      final dir = Directory.systemTemp.createTempSync('otz_write_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/otzaria-plugin.xml');

      expect(
        await PluginProtocolRegistrationService.writeIfChanged(file, 'a'),
        isTrue,
      );
      expect(
        await PluginProtocolRegistrationService.writeIfChanged(file, 'a'),
        isFalse,
      );
      expect(
        await PluginProtocolRegistrationService.writeIfChanged(file, 'b'),
        isTrue,
      );
      expect(file.readAsStringSync(), 'b');
    });

    test('buildLinuxMimeXml מייצר תיאור MIME עם glob תקין', () {
      final xml = PluginProtocolRegistrationService.buildLinuxMimeXml(
        mimeType: 'application/x-otzaria-plugin',
        extension: '.otzplugin',
      );

      expect(xml, contains('type="application/x-otzaria-plugin"'));
      expect(xml, contains('<glob pattern="*.otzplugin"/>'));
      expect(xml, isNot(contains('<icon')));
    });

    test('buildLinuxMimeXml משבץ שם אייקון כשמסופק', () {
      final xml = PluginProtocolRegistrationService.buildLinuxMimeXml(
        mimeType: 'application/x-otzaria-plugin',
        extension: '.otzplugin',
        iconName: 'application-x-otzaria-plugin',
      );

      expect(xml, contains('<icon name="application-x-otzaria-plugin"/>'));
    });

    test('markOfficeTrustedProtocols יוצר מפתח לכל גרסת אופיס', () {
      final created = <String>[];
      PluginProtocolRegistrationService.markOfficeTrustedProtocols(created.add);

      expect(
        created,
        PluginProtocolRegistrationService.buildOfficeTrustedProtocolKeys(),
      );
    });

    test(
      'writeWindowsRegistration כותב לרג\'יסטרי האמיתי מתוך Isolate.run',
      () async {
        final root =
            'Software\\OtzariaTest_${DateTime.now().microsecondsSinceEpoch}';
        const exePath = r'C:\Program Files\Otzaria\otzaria.exe';
        try {
          await Isolate.run(
            () => PluginProtocolRegistrationService.writeWindowsRegistration(
              exePath,
              root: '$root\\',
            ),
          );

          final classes = CURRENT_USER.open('$root\\Software\\Classes');
          try {
            for (final entry
                in PluginProtocolRegistrationService.buildWindowsRegistrationEntries(
                  exePath,
                )) {
              expect(
                classes.getValue(entry.name, path: entry.subkey),
                entry.value,
                reason: '${entry.subkey} [${entry.name}]',
              );
            }
          } finally {
            classes.close();
          }
          for (final subkey
              in PluginProtocolRegistrationService.buildOfficeTrustedProtocolKeys()) {
            CURRENT_USER.open('$root\\$subkey').close();
          }

          // הפעלה שנייה אינה כותבת ערכים שכבר נכונים.
          final command =
              '$root\\Software\\Classes\\otzaria\\shell\\open\\command';
          DateTime? lastWrite() {
            final key = CURRENT_USER.open(command);
            try {
              return key.info.lastWriteTime;
            } finally {
              key.close();
            }
          }

          final before = lastWrite();
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await Isolate.run(
            () => PluginProtocolRegistrationService.writeWindowsRegistration(
              exePath,
              root: '$root\\',
            ),
          );
          expect(lastWrite(), before);
        } finally {
          CURRENT_USER.removeSubkey(root);
        }
      },
      skip: !Platform.isWindows,
    );

    test('כשל הרשאה במפתח מדיניות אינו מפיל את הסימון כולו', () {
      final created = <String>[];
      PluginProtocolRegistrationService.markOfficeTrustedProtocols((subkey) {
        if (subkey.contains('12.0')) {
          throw Exception('HRESULT(0x80070005): Access is denied.');
        }
        created.add(subkey);
      });

      expect(created, hasLength(3));
      expect(created.every((key) => !key.contains('12.0')), isTrue);
    });
  });
}

/// כלי הרישום של לינוקס כפי שהם באמת: כל אחד כותב את הקובץ שלו.
class _FakeLinuxTools {
  final Directory home = Directory.systemTemp.createTempSync('otz_home_');
  final List<String> runs = [];
  final Set<String> failing = {};

  void dispose() => home.deleteSync(recursive: true);

  PluginProtocolRegistrationService service() =>
      PluginProtocolRegistrationService(home: home.path, runProcess: _run);

  Future<ProcessResult> _run(
    String executable,
    List<String> arguments, {
    bool runInShell = false,
  }) async {
    runs.add([executable, ...arguments].join(' '));
    if (executable == 'which') return ProcessResult(0, 0, '', '');
    if (failing.contains(executable)) return ProcessResult(0, 1, '', 'failed');
    switch (executable) {
      case 'update-mime-database':
        File(
          '${arguments.single}/application/x-otzaria-plugin.xml',
        ).createSync(recursive: true);
      case 'update-desktop-database':
        File('${arguments.single}/mimeinfo.cache').writeAsStringSync(
          '[MIME Cache]\nx-scheme-handler/otzaria=otzaria.desktop;\n'
          'application/x-otzaria-plugin=otzaria.desktop;\n',
        );
      case 'xdg-mime':
        final list = File('${home.path}/.config/mimeapps.list');
        list.createSync(recursive: true);
        final lines = list.readAsLinesSync();
        if (lines.isEmpty) lines.add('[Default Applications]');
        lines.add('${arguments[2]}=${arguments[1]}');
        list.writeAsStringSync('${lines.join('\n')}\n');
    }
    return ProcessResult(0, 0, '', '');
  }
}
