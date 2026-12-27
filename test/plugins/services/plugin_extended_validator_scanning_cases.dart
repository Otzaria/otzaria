part of 'plugin_extended_validator_test.dart';

void _scanningTests() {
  group('API/event scanning (warnings)', () {
    test('flags unknown API call', () {
      final report = _runOn(
        tempDir,
        files: {
          'index.html': '<html lang="he" dir="rtl"></html>',
          'app.js': "Otzaria.call('totally.fake_method', {});",
        },
      );
      expect(report.errors, isEmpty);
      expect(
        report.warnings.any((w) => w.contains('totally.fake_method')),
        isTrue,
      );
    });

    test('does not flag known network APIs as unknown', () {
      final report = _runOn(
        tempDir,
        manifestOverride: _baseManifest(
          permissions: const ['network.access'],
          network: const {
            'enabled': true,
            'allowlist': ['https://example.com'],
          },
        ),
        files: {
          'index.html': '<html lang="he" dir="rtl"></html>',
          'app.js':
              "Otzaria.call('network.fetchStream', {url: 'x'});"
              "Otzaria.call('network.download', {url: 'y'});",
        },
      );
      // לא מסומנים כ-API לא מוכר, ואין אזהרת הרשאה חסרה (היא הוצהרה).
      expect(
        report.warnings.any((w) => w.contains('network.fetchStream')),
        isFalse,
      );
      expect(
        report.warnings.any((w) => w.contains('network.download')),
        isFalse,
      );
    });

    test('network.localhost מספיקה ל-fetchStream', () {
      final report = _runOn(
        tempDir,
        manifestOverride: _baseManifest(
          permissions: const ['network.localhost'],
          network: const {
            'enabled': true,
            'allowlist': ['127.0.0.1'],
          },
        ),
        files: {
          'index.html': '<html lang="he" dir="rtl"></html>',
          'app.js': "Otzaria.call('network.fetchStream', {url: 'http://127.0.0.1:11434/api/tags'});",
        },
      );
      expect(
        report.warnings.any(
          (w) =>
              w.contains('network.fetchStream') && w.contains('network.access'),
        ),
        isFalse,
      );
    });

    test(
      'warns when network.download is used but network.access is missing',
      () {
        final report = _runOn(
          tempDir,
          files: {
            'index.html': '<html lang="he" dir="rtl"></html>',
            'app.js': "Otzaria.call('network.download', {url: 'y'});",
          },
        );
        expect(
          report.warnings.any(
            (w) =>
                w.contains('network.download') && w.contains('network.access'),
          ),
          isTrue,
        );
      },
    );

    test(
      'warns when known API is used but its required permission is missing',
      () {
        final report = _runOn(
          tempDir,
          files: {
            'index.html': '<html lang="he" dir="rtl"></html>',
            'app.js': "Otzaria.call('library.findBooks', {});",
          },
        );
        expect(
          report.warnings.any((w) => w.contains('library.books.read')),
          isTrue,
        );
      },
    );

    test('does not warn when required permission is declared', () {
      final report = _runOn(
        tempDir,
        manifestOverride: _baseManifest(
          permissions: const ['library.books.read'],
        ),
        files: {
          'index.html': '<html lang="he" dir="rtl"></html>',
          'app.js': "Otzaria.call('library.findBooks', {});",
        },
      );
      expect(
        report.warnings.any((w) => w.contains('library.books.read')),
        isFalse,
      );
    });

    test('known APIs without a permission mapping match the SDK contract', () {
      const noManifestPermission = {
        'fs.extractZip',
        'fs.deleteFile',
        'fs.deleteFolder',
        'fs.moveEntry',
        'fs.writeFile',
        'fs.readFile',
        'fs.listDir',
        'fs.makeDir',
        'fs.deleteEntry',
        'fs.stat',
        'plugin.backgroundDone',
        // ביטול הוא ניהול עצמי של פעולה שכבר שייכת למופע, גם אחרי שלילת הרשאה.
        'network.cancelDownload',
        'feedback.report',
        'feedback.hasReporterEmail',
        'ui.print',
        'ui.printFile',
        'ui.exportPdf',
        'ui.setUnsavedChanges',
        'ui.setTabInfo',
        'ui.setFullscreen',
        // בדיקת מצב סייפר פתוחה, ואימות במצב פעיל דורש לחיצה והזנת סיסמה.
        'ui.isSaferModeActive',
        'ui.verifySaferMode',
        'plugin.setRestoreState',
        // הרשאת events.subscribe:<topic> תלויה בנושא ונבדקת באדפטר.
        'events.setOptions',
      };
      final withoutMapping = PluginExtendedValidator.knownApiMethods.difference(
        PluginExtendedValidator.methodRequiredPermissions.keys.toSet(),
      );
      expect(
        withoutMapping,
        unorderedEquals(noManifestPermission),
        reason: 'לכל API מחוץ לרשימה המפורשת נדרש מיפוי הרשאה בוולידטור',
      );
    });

    test('warns when library.getTree is used without library.books.read', () {
      final report = _runOn(
        tempDir,
        files: {
          'index.html': '<html lang="he" dir="rtl"></html>',
          'app.js': "Otzaria.call('library.getTree', {});",
        },
      );
      expect(
        report.warnings.any(
          (w) =>
              w.contains('library.getTree') && w.contains('library.books.read'),
        ),
        isTrue,
      );
    });

    test('warns when ui.pickFolder is used without fs.folder_access', () {
      final report = _runOn(
        tempDir,
        files: {
          'index.html': '<html lang="he" dir="rtl"></html>',
          'app.js': "Otzaria.call('ui.pickFolder', {});",
        },
      );
      expect(
        report.warnings.any(
          (w) => w.contains('ui.pickFolder') && w.contains('fs.folder_access'),
        ),
        isTrue,
      );
    });

    test('legacy ui.feedback declaration covers ui.pickFolder', () {
      final report = _runOn(
        tempDir,
        manifestOverride: _baseManifest(permissions: const ['ui.feedback']),
        files: {
          'index.html': '<html lang="he" dir="rtl"></html>',
          'app.js': "Otzaria.call('ui.pickFolder', {});",
        },
      );
      expect(report.warnings.any((w) => w.contains('ui.pickFolder')), isFalse);
    });

    test('baseline APIs need no declaration; declaring one warns', () {
      final report = _runOn(
        tempDir,
        manifestOverride: _baseManifest(
          permissions: const ['plugin.storage.read'],
        ),
        files: {
          'index.html': '<html lang="he" dir="rtl"></html>',
          'app.js':
              "Otzaria.call('storage.get', {});"
              "Otzaria.call('ui.showMessage', {});"
              "Otzaria.call('app.getInfo', {});",
        },
      );
      // אין אזהרת הרשאה-חסרה על API של הרשאת בסיס.
      expect(report.warnings.any((w) => w.contains('אך לא ביקש')), isFalse);
      // הצהרה על הרשאת בסיס — אזהרת דעיכה.
      expect(
        report.warnings.any(
          (w) =>
              w.contains('plugin.storage.read') &&
              w.contains('ניתנת כיום אוטומטית'),
        ),
        isTrue,
      );
    });

    test('fs.extractZstd requires 0.9.99 and folder access', () {
      for (final version in ['0.9.98', '0.9.99']) {
        final report = _runOn(
          tempDir,
          manifestOverride: _baseManifest(
            permissions: const ['fs.folder_access'],
            minAppVersion: version,
          ),
          files: {
            'index.html': '<html lang="he" dir="rtl"></html>',
            'app.js': "Otzaria.call('fs.extractZstd', {});",
          },
        );
        expect(
          report.errors.any((e) => e.contains('fs.extractZstd')),
          version == '0.9.98',
        );
        expect(
          report.warnings.any((w) => w.contains('fs.extractZstd')),
          isFalse,
        );
      }
    });

    test('fs.folder_access requires minAppVersion 0.9.97', () {
      final report = _runOn(
        tempDir,
        manifestOverride: _baseManifest(
          permissions: const ['fs.folder_access'],
          minAppVersion: '0.9.94',
        ),
        files: {'index.html': '<html lang="he" dir="rtl"></html>'},
      );
      expect(
        report.errors.any(
          (e) => e.contains('fs.folder_access') && e.contains('0.9.97'),
        ),
        isTrue,
      );

      final okReport = _runOn(
        tempDir,
        manifestOverride: _baseManifest(
          permissions: const ['fs.folder_access'],
          minAppVersion: '0.9.97',
        ),
        files: {'index.html': '<html lang="he" dir="rtl"></html>'},
      );
      expect(
        okReport.errors.any((e) => e.contains('fs.folder_access')),
        isFalse,
      );
    });

    test(
      'warns when personal-file APIs are used without fs.user_files.read',
      () {
        final report = _runOn(
          tempDir,
          files: {
            'index.html': '<html lang="he" dir="rtl"></html>',
            'app.js':
                "Otzaria.call('fs.pickUserFile', {});"
                "Otzaria.call('fs.resolveFileUrl', {});"
                "Otzaria.call('fs.readTextFile', {});"
                "Otzaria.call('fs.revokeFile', {});",
          },
        );
        for (final method in const [
          'fs.pickUserFile',
          'fs.resolveFileUrl',
          'fs.readTextFile',
          'fs.revokeFile',
        ]) {
          expect(
            report.warnings.any(
              (w) => w.contains(method) && w.contains('fs.user_files.read'),
            ),
            isTrue,
            reason: '$method חייב לדרוש את fs.user_files.read',
          );
        }
      },
    );

    test(
      'no warning for personal-file APIs when fs.user_files.read declared',
      () {
        final report = _runOn(
          tempDir,
          manifestOverride: _baseManifest(
            permissions: const ['fs.user_files.read'],
          ),
          files: {
            'index.html': '<html lang="he" dir="rtl"></html>',
            'app.js': "Otzaria.call('fs.readTextFile', {});",
          },
        );
        expect(
          report.warnings.any((w) => w.contains('fs.user_files.read')),
          isFalse,
        );
      },
    );

    test(
      'shorthand `Otzaria.library.findBooks()` is detected as API usage',
      () {
        final report = _runOn(
          tempDir,
          files: {
            'index.html': '<html lang="he" dir="rtl"></html>',
            'app.js': 'Otzaria.library.findBooks();',
          },
        );
        // library.findBooks דורש library.books.read; לא הוכרזה -> warning.
        expect(
          report.warnings.any((w) => w.contains('library.books.read')),
          isTrue,
        );
      },
    );

    test(
      'reserved shorthand fields (.call/.on/.off) are NOT treated as API',
      () {
        final report = _runOn(
          tempDir,
          files: {
            'index.html': '<html lang="he" dir="rtl"></html>',
            'app.js': "Otzaria.on('plugin.boot', () => {}); Otzaria.call('app.getInfo', {});",
          },
        );
        // אסור שיופיע "Otzaria.on" כקריאה ל-API לא מוכר.
        expect(
          report.warnings.any((w) => w.startsWith('קריאה ל-API לא מוכר: on')),
          isFalse,
        );
      },
    );

    test('comments are stripped before scanning', () {
      final report = _runOn(
        tempDir,
        files: {
          'index.html': '<html lang="he" dir="rtl"></html>',
          'app.js': '''
            // Otzaria.call('totally.fake_method', {})
            /* Otzaria.call('also.fake', {}) */
          ''',
        },
      );
      expect(
        report.warnings.any((w) => w.contains('totally.fake_method')),
        isFalse,
      );
      expect(report.warnings.any((w) => w.contains('also.fake')), isFalse);
    });

    test('inline // comments (after real code) are stripped', () {
      // רגרסיה: בעבר רק `//` בתחילת שורה הוסר; inline comment גרם
      // ל-warning שווא.
      final report = _runOn(
        tempDir,
        files: {
          'index.html': '<html lang="he" dir="rtl"></html>',
          'app.js': '''
            const x = 1; // Otzaria.call('totally.fake_inline', {});
            doSomething(); // Otzaria.on('fake.event', () => {});
          ''',
        },
      );
      expect(
        report.warnings.any((w) => w.contains('totally.fake_inline')),
        isFalse,
        reason: 'inline // comments must be stripped before scanning',
      );
      expect(report.warnings.any((w) => w.contains('fake.event')), isFalse);
    });

    test(
      'regex literal containing `Otzaria.call` is NOT treated as a real call',
      () {
        // רגרסיה הפוכה: regex literal עם הטקסט "Otzaria.call" בתוכו לא
        // צריך להיחשב כקריאה.
        final report = _runOn(
          tempDir,
          files: {
            'index.html': '<html lang="he" dir="rtl"></html>',
            'app.js': r'''
            const matcher = /(Otzaria.call('inside.regex'))/g;
          ''',
          },
        );
        expect(report.warnings.any((w) => w.contains('inside.regex')), isFalse);
      },
    );

    test('a long regex does not cause a minimum-version error', () {
      final report = _runOn(
        tempDir,
        manifestOverride: _baseManifest(minAppVersion: '0.9.98'),
        files: {
          'index.html': '<html lang="he" dir="rtl"></html>',
          'app.js':
              "const re = /${'a' * 4096}Otzaria.call('library.getBookProtections')/;",
        },
      );
      expect(report.errors, isEmpty);
    });

    test('HTML comments in Vue and Svelte do not cause version errors', () {
      const page =
          '<p>רמב"ם</p><!-- Otzaria.call(\'library.getBookProtections\') --><p>"</p>';
      final report = _runOn(
        tempDir,
        manifestOverride: _baseManifest(minAppVersion: '0.9.98'),
        files: {
          'index.html': '<html lang="he" dir="rtl"></html>',
          'App.vue': '<template>$page</template>',
          'App.svelte': page,
        },
      );
      expect(report.errors, isEmpty);
    });

    test(
      'unterminated regex literal with many `[...]` scans quickly',
      timeout: const Timeout(Duration(seconds: 10)),
      () {
        // Minified libraries (marked.min.js) made the scan take minutes.
        final report = _runOn(
          tempDir,
          files: {
            'index.html': '<html lang="he" dir="rtl"></html>',
            'app.js': 'const r = /${'[a]' * 30}; Otzaria.library.findBooks();',
          },
        );
        expect(
          report.warnings.any((w) => w.contains('library.books.read')),
          isTrue,
        );
      },
    );

    test('division operators are NOT mistaken for regex literals', () {
      // `a / b` הוא חלוקה. אם המסיר חושב שזה תחילת regex, הוא ימשיך
      // עד ה-`/` הבא ויבלע קוד. כאן אין `/` נוסף בשורה, אבל יש בשורה
      // הבאה (כסטרינג). הקריאה ל-getInfo אמורה להישאר.
      final report = _runOn(
        tempDir,
        files: {
          'index.html': '<html lang="he" dir="rtl"></html>',
          'app.js': '''
            const ratio = total / count;
            const url = 'http://example.com/path';
            Otzaria.library.findBooks();
          ''',
        },
      );
      // library.findBooks דורש library.books.read; לא הוכרזה -> warning.
      expect(
        report.warnings.any((w) => w.contains('library.books.read')),
        isTrue,
        reason: 'API call after division/string must still be scanned',
      );
    });

    test(
      'event subscription without events.subscribe permission -> warning',
      () {
        final report = _runOn(
          tempDir,
          files: {
            'index.html': '<html lang="he" dir="rtl"></html>',
            'app.js': "Otzaria.on('navigation.changed', () => {});",
          },
        );
        expect(
          report.warnings.any(
            (w) => w.contains('events.subscribe:navigation.changed'),
          ),
          isTrue,
        );
      },
    );

    for (final version in ['0.9.98', '0.9.99']) {
      test(
        'download progress requires version 0.9.99, without event permission ($version)',
        () {
          final report = _runOn(
            tempDir,
            manifestOverride: _baseManifest(minAppVersion: version),
            files: {
              'index.html': '<html lang="he" dir="rtl"></html>',
              'app.js': "Otzaria.on('network.downloadProgress', () => {});",
            },
          );
          expect(
            report.errors.any(
              (error) => error.contains('network.downloadProgress'),
            ),
            version == '0.9.98',
          );
          expect(
            report.warnings.where(
              (warning) => warning.contains('network.downloadProgress'),
            ),
            isEmpty,
          );
        },
      );
    }
  });
}
