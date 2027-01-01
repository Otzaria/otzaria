part of 'plugin_extended_validator_test.dart';

void _manifestTests() {
  group('ui.fullscreenChanged', () {
    test('האירוע מוכר ואינו דורש הצהרת הרשאה', () {
      final report = _runOn(
        tempDir,
        files: {
          'index.html': '<!doctype html><html lang="he" dir="rtl"></html>',
          'app.js': "Otzaria.on('ui.fullscreenChanged', (e) => e.fullscreen);",
        },
      );
      expect(
        report.warnings.where((w) => w.contains('fullscreenChanged')),
        isEmpty,
      );
    });
  });

  group('design compliance', () {
    test('HTML root must declare dir="rtl" lang="he"', () {
      final report = _runOn(
        tempDir,
        files: {'index.html': '<!doctype html><html><body></body></html>'},
      );
      expect(report.design.compliant, isFalse);
      expect(
        report.design.violations.any((v) => v.contains('dir="rtl"')),
        isTrue,
      );
      expect(
        report.design.violations.any((v) => v.contains('lang="he"')),
        isTrue,
      );
    });

    test(':root CSS variable defaults with hex/rgba/px do NOT trigger false positives', () {
      // רגרסיה: DESIGN_GUIDE עצמו ממליץ על #6750A4, rgba(...) ו-18px כברירות
      // מחדל ב-:root. הוולידטור חייב להחריג הגדרות --variable.
      final report = _runOn(
        tempDir,
        files: {
          'index.html': '<html lang="he" dir="rtl"></html>',
          'styles.css': '''
            :root {
              --color-primary: #6750A4;
              --color-on-primary: #FFFFFF;
              --color-primary-subtle: rgba(103, 80, 164, 0.12);
              --font-size-base: 18px;
              --radius-sm: 8px;
            }
            body { color: var(--color-on-primary); background: var(--color-primary); font-size: var(--font-size-base); }
          ''',
        },
      );
      expect(report.design.violations, isEmpty);
      expect(report.design.compliant, isTrue);
    });

    test('font-size ב-px מותר בסלקטור פס הכותרת בלבד', () {
      // DESIGN_GUIDE מחייב גדלים קשיחים ב-px בפס הכותרת (שלא יתנפח עם גופן
      // הקריאה של המשתמש) — ולכן שם px מותר, ובכל שאר הכללים אסור.
      final ok = _runOn(
        tempDir,
        files: {
          'index.html': '<html lang="he" dir="rtl"></html>',
          'styles.css': '''
            header.topbar { height: 56px; }
            header.topbar .brand { font-size: 16px; }
          ''',
        },
      );
      expect(
        ok.design.violations.any((v) => v.contains('font-size')),
        isFalse,
        reason: ok.design.violations.join(' | '),
      );

      final flagged = _runOn(
        tempDir,
        files: {
          'index.html': '<html lang="he" dir="rtl"></html>',
          'styles.css': '''
            .topbar { font-size: 16px; }
            .card { font-size: 18px; }
          ''',
        },
      );
      expect(
        flagged.design.violations.any((v) => v.contains('font-size')),
        isTrue,
        reason: 'כלל שאינו פס הכותרת חייב להיפסל',
      );
    });

    test('flags hex colors that are NOT inside CSS variable declarations', () {
      final report = _runOn(
        tempDir,
        files: {
          'index.html': '<html lang="he" dir="rtl"></html>',
          'styles.css': '''
            body { color: #ff0000; background: var(--color-primary); }
          ''',
        },
      );
      expect(report.design.violations.any((v) => v.contains('hex')), isTrue);
    });

    test('flags named colors in property values', () {
      final report = _runOn(
        tempDir,
        files: {
          'index.html': '<html lang="he" dir="rtl"></html>',
          'styles.css': '''
            body { color: red; background: var(--color-primary); }
          ''',
        },
      );
      expect(report.design.violations.any((v) => v.contains('שם צבע')), isTrue);
    });

    test('requires at least one var(--color-*) usage', () {
      final report = _runOn(
        tempDir,
        files: {
          'index.html': '<html lang="he" dir="rtl"></html>',
          'styles.css': 'body { font-family: serif; }',
        },
      );
      expect(
        report.design.violations.any((v) => v.contains('var(--color-')),
        isTrue,
      );
    });

    test('marks plugins without any HTML/CSS as non-compliant by default', () {
      // אין מה להוכיח לגבי תאימות עיצוב אם אין HTML/CSS.
      final report = _runOn(
        tempDir,
        files: const {'app.js': '/* logic only */'},
      );
      expect(report.design.compliant, isFalse);
    });
  });

  group('minAppVersion vs גרסת ה-API (שגיאה חוסמת)', () {
    test('network.fetchStream דורש minAppVersion 0.9.97', () {
      PluginValidationReport run(String minAppVersion) => _runOn(
        tempDir,
        manifestOverride: _baseManifest(
          permissions: const ['network.access'],
          minAppVersion: minAppVersion,
          network: const {
            'enabled': true,
            'allowlist': ['https://example.com'],
          },
        ),
        files: const {
          'index.html': '<!doctype html><html lang="he" dir="rtl"></html>',
          'app.js': "Otzaria.call('network.fetchStream', {url: 'x'});",
        },
      );

      expect(run('0.9.96').errors, contains(contains('0.9.97')));
      expect(run('0.9.97').errors, isEmpty);
    });

    test('שגיאה כשמשתמשים ב-API חדש מ-minAppVersion שהוצהר', () {
      final report = _runOn(
        tempDir,
        manifestOverride: _baseManifest(
          permissions: const ['ui.create_shortcut'],
          minAppVersion: '0.9.90',
        ),
        files: const {
          'index.html': '<!doctype html><html lang="he" dir="rtl"></html>',
          'app.js': "Otzaria.call('shortcut.create', {});",
        },
      );
      expect(
        report.errors.any(
          (e) =>
              e.contains('shortcut.create') &&
              e.contains('0.9.94') &&
              e.contains('0.9.90'),
        ),
        isTrue,
        reason: 'shortcut.create (0.9.94) עם minAppVersion=0.9.90 חייב error',
      );
    });

    test('אין שגיאה כש-minAppVersion מספיק גבוה', () {
      final report = _runOn(
        tempDir,
        manifestOverride: _baseManifest(
          permissions: const ['ui.create_shortcut'],
          minAppVersion: '0.9.94',
        ),
        files: const {
          'index.html': '<!doctype html><html lang="he" dir="rtl"></html>',
          'app.js': "Otzaria.call('shortcut.create', {});",
        },
      );
      expect(report.errors, isEmpty);
    });

    test('מדווח על ה-API הגבוה ביותר כשיש כמה גרסאות', () {
      final report = _runOn(
        tempDir,
        manifestOverride: _baseManifest(
          permissions: const ['library.books.read', 'fs.user_files.read'],
          minAppVersion: '0.9.90',
        ),
        files: const {
          'index.html': '<!doctype html><html lang="he" dir="rtl"></html>',
          'app.js':
              "Otzaria.call('library.findBooks', {});"
              "Otzaria.call('fs.readTextFile', {});",
        },
      );
      // library.findBooks (0.9.90) תקין; fs.readTextFile (0.9.94) חוסם.
      expect(report.errors.any((e) => e.contains('fs.readTextFile')), isTrue);
      expect(
        report.errors.any((e) => e.contains('library.findBooks')),
        isFalse,
      );
    });

    test('API לא מוכר אינו מפעיל בדיקת גרסה (רק אזהרה)', () {
      final report = _runOn(
        tempDir,
        manifestOverride: _baseManifest(minAppVersion: '0.9.90'),
        files: const {
          'index.html': '<!doctype html><html lang="he" dir="rtl"></html>',
          'app.js': "Otzaria.call('totally.fake_method', {});",
        },
      );
      expect(report.errors, isEmpty);
      expect(
        report.warnings.any((w) => w.contains('totally.fake_method')),
        isTrue,
      );
    });
  });

  group('contributes.toolTab.allowMultipleInstances', () {
    Map<String, dynamic> withFlag(
      Object? value, {
      String minAppVersion = '0.9.99',
    }) {
      final json = _baseManifest(minAppVersion: minAppVersion);
      ((json['contributes'] as Map<String, dynamic>)['toolTab']
              as Map<String, dynamic>)['allowMultipleInstances'] =
          value;
      return json;
    }

    bool mentionsFlag(PluginValidationReport report) =>
        report.errors.any((e) => e.contains('allowMultipleInstances'));

    void check(Object? value, String minAppVersion, {required bool rejected}) {
      final report = _runOn(
        tempDir,
        manifestOverride: withFlag(value, minAppVersion: minAppVersion),
      );
      expect(
        mentionsFlag(report),
        rejected,
        reason: '$value / $minAppVersion: ${report.errors}',
      );
      Directory(p.join(tempDir.path, 'plugin')).deleteSync(recursive: true);
    }

    test('ערך שאינו בוליאני נדחה בהודעה ברורה', () {
      for (final value in <Object>['true', 1, <String>[]]) {
        check(value, '0.9.99', rejected: true);
      }
    });

    test('true עם minAppVersion מספיק, ו-false בכל גרסה, תקינים', () {
      check(true, '0.9.99', rejected: false);
      check(false, '0.9.94', rejected: false);
    });

    test('true עם minAppVersion ישן נדחה', () {
      check(true, '0.9.94', rejected: true);
    });
  });

  group('newTab בלחצנים ובתפריט הקשר', () {
    Map<String, dynamic> manifest({
      required bool allowMultiple,
      String field = 'toolbarItems',
      Map<String, dynamic>? item,
    }) {
      final json = _baseManifest(
        minAppVersion: '0.9.99',
        permissions: const [
          'app.startup_contributions',
          'reader.toolbar',
          'reader.context_menu',
        ],
      );
      final contributes = json['contributes'] as Map<String, dynamic>;
      if (allowMultiple) {
        (contributes['toolTab']
                as Map<String, dynamic>)['allowMultipleInstances'] =
            true;
      }
      contributes['startup'] = {
        field: [
          item ??
              {
                'id': 'open-new',
                'title': 'פתח',
                'icon': 'bookmark_24_regular',
                'openPlugin': true,
                'newTab': true,
              },
        ],
      };
      return json;
    }

    bool mentionsNewTab(PluginValidationReport report) =>
        report.errors.any((e) => e.contains('newTab'));

    for (final field in ['toolbarItems', 'contextMenuItems']) {
      test('$field: newTab בלי allowMultipleInstances נדחה', () {
        final report = _runOn(
          tempDir,
          manifestOverride: manifest(allowMultiple: false, field: field),
        );
        expect(mentionsNewTab(report), isTrue, reason: '${report.errors}');
      });

      test('$field: newTab עם allowMultipleInstances תקין', () {
        final report = _runOn(
          tempDir,
          manifestOverride: manifest(allowMultiple: true, field: field),
        );
        expect(mentionsNewTab(report), isFalse, reason: '${report.errors}');
      });
    }

    test('newTab בלי openPlugin נדחה גם כשהתוסף מצהיר על מופעים', () {
      final report = _runOn(
        tempDir,
        manifestOverride: manifest(
          allowMultiple: true,
          item: {
            'id': 'open-new',
            'title': 'פתח',
            'icon': 'bookmark_24_regular',
            'newTab': true,
          },
        ),
      );
      expect(mentionsNewTab(report), isTrue, reason: '${report.errors}');
    });
  });
}
