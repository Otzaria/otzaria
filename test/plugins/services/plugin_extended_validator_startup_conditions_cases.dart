part of 'plugin_extended_validator_startup_test.dart';

void _conditionTests() {
  group('openPlugin בפקד קשור', () {
    Map<String, dynamic> manifest(bool openPlugin, String minAppVersion) {
      final item = _declarativeToolbarItems().first
        ..['openPlugin'] = openPlugin;
      if (openPlugin) item.remove('action');
      return _manifest(
        minAppVersion: minAppVersion,
        permissions: const [
          'app.startup_contributions',
          'reader.toolbar',
          'reader.open',
        ],
        startup: {
          'programs': [_toolbarProgram()],
          'toolbarItems': [item],
        },
      );
    }

    for (final openPlugin in [true, false]) {
      for (final version in ['0.9.96', '0.9.98', '0.9.98.1']) {
        test('$openPlugin בגרסה $version: ולידציה ואריזה', () async {
          final report = _run(tempDir, manifest(openPlugin, version));
          final output = File(p.join(tempDir.path, 'plugin.otzplugin'));
          final packaging = PluginPackager.packDirectory(
            directoryPath: p.join(tempDir.path, 'plugin'),
            outputPath: output.path,
          );
          if (version == '0.9.98.1') {
            expect(report.errors, isEmpty);
            expect((await packaging).validation.errors, isEmpty);
            expect(output.existsSync(), isTrue);
          } else {
            await expectLater(
              packaging,
              throwsA(
                isA<PluginPackagerException>().having(
                  (error) => error.message,
                  'message',
                  allOf(contains('openPlugin'), contains('0.9.98.1')),
                ),
              ),
            );
            expect(
              report.errors,
              contains(allOf(contains('openPlugin'), contains('0.9.98.1'))),
            );
            expect(output.existsSync(), isFalse);
          }
        });
      }
    }

    test('openPlugin רגיל נשאר תקין בגרסה 0.9.96', () {
      expect(
        _run(
          tempDir,
          _manifest(
            startup: {
              'toolbarItems': [
                {
                  'id': 'open',
                  'title': 'פתח תוסף',
                  'icon': 'apps_24_regular',
                  'openPlugin': true,
                },
              ],
            },
          ),
        ).errors,
        isEmpty,
      );
    });

    test('openPlugin קשור עדיין נחסם בתוסף ללא ממשק', () {
      final json = manifest(true, '0.9.98.1')..['headless'] = true;
      json['permissions'] = [
        ...json['permissions'] as List,
        'app.run_on_startup',
      ];
      (json['contributes'] as Map).remove('toolTab');
      expect(
        _run(tempDir, json).errors,
        contains(allOf(contains('headless'), contains('openPlugin'))),
      );
    });
  });

  test('פקד Host דקלרטיבי ללא reader.toolbar נדחה בהתקנה', () {
    final report = _run(
      tempDir,
      _manifest(
        minAppVersion: '0.9.96',
        permissions: const ['app.startup_contributions', 'reader.open'],
        startup: {
          'programs': [_toolbarProgram()],
          'toolbarItems': _declarativeToolbarItems(),
        },
      ),
    );

    expect(report.errors, contains(contains('reader.toolbar')));
  });

  test('פקד דקלרטיבי שמפנה לפלט חסר נדחה', () {
    final items = _declarativeToolbarItems();
    (items.first['binding'] as Map<String, dynamic>)['visibleOutput'] =
        'missing';
    final report = _run(
      tempDir,
      _manifest(
        minAppVersion: '0.9.96',
        permissions: const [
          'app.startup_contributions',
          'reader.toolbar',
          'reader.open',
        ],
        startup: {
          'programs': [_toolbarProgram()],
          'toolbarItems': items,
        },
      ),
    );

    expect(report.errors, contains(contains('output_not_found')));
  });

  group('when', () {
    Map<String, dynamic> whenManifest(
      Object? when, {
      String minAppVersion = '0.9.97',
    }) => _manifest(
      minAppVersion: minAppVersion,
      startup: {
        'toolbarItems': [
          {
            'id': 'b1',
            'title': 'כפתור',
            'icon': 'apps_24_regular',
            'when': when,
          },
        ],
      },
    );

    test('תנאי תקין עובר ללא שגיאות', () {
      final report = _run(
        tempDir,
        whenManifest({
          'all': [
            {
              'setting': {'key': 'key-dark-mode', 'equals': true},
            },
            {
              'storage': {'key': 'showButton', 'exists': true},
            },
          ],
        }),
      );

      expect(report.errors, isEmpty);
    });

    test('מפתח הגדרה שאינו זמין לתוספים — שגיאה', () {
      final report = _run(
        tempDir,
        whenManifest({
          'setting': {'key': 'key-library-path', 'equals': 'C:/books'},
        }),
      );

      expect(report.errors, contains(contains('key-library-path')));
    });

    test('סכימה לא תקינה — שגיאה', () {
      final report = _run(
        tempDir,
        whenManifest({
          'setting': {'key': 'key-dark-mode'},
        }),
      );

      expect(report.errors, contains(contains('when')));
    });

    test('minAppVersion נמוך מדי — שגיאה', () {
      final report = _run(
        tempDir,
        whenManifest({
          'setting': {'key': 'key-dark-mode', 'equals': true},
        }, minAppVersion: '0.9.96'),
      );

      expect(report.errors, contains(contains('when')));
    });

    Map<String, dynamic> eventManifest(
      Object? event, {
      String minAppVersion = '0.9.97',
    }) => _manifest(
      permissions: const [
        'app.startup_contributions',
        'reader.toolbar',
        'app.run_on_startup',
      ],
      minAppVersion: minAppVersion,
      startup: {
        'toolbarItems': [
          {'id': 'b1', 'title': 'כפתור', 'icon': 'apps_24_regular'},
        ],
        'activationEvents': [event],
      },
    );

    test('activationEvents בפורמט אובייקט עם תנאי תקין עובר', () {
      final report = _run(
        tempDir,
        eventManifest({
          'topic': 'app.startup',
          'when': {
            'setting': {'key': 'key-dark-mode', 'equals': true},
          },
        }),
      );

      expect(report.errors, isEmpty);
    });

    test('activationEvents — תנאי לא תקין הוא שגיאה', () {
      final report = _run(
        tempDir,
        eventManifest({
          'topic': 'app.startup',
          'when': {
            'setting': {'key': 'key-dark-mode'},
          },
        }),
      );

      expect(
        report.errors,
        contains(contains('contributes.startup.activationEvents: when')),
      );
    });

    test('activationEvents — מפתח הגדרה חסום הוא שגיאה', () {
      final report = _run(
        tempDir,
        eventManifest({
          'topic': 'app.startup',
          'when': {
            'setting': {'key': 'key-library-path', 'equals': 'C:/books'},
          },
        }),
      );

      expect(report.errors, contains(contains('key-library-path')));
    });

    test('activationEvents — תנאי דורש את רף הגרסה', () {
      final report = _run(
        tempDir,
        eventManifest({
          'topic': 'app.startup',
          'when': {
            'setting': {'key': 'key-dark-mode', 'equals': true},
          },
        }, minAppVersion: '0.9.96'),
      );

      expect(report.errors, contains(contains('when')));
    });

    test('activationEvents — מפתח לא מוכר באובייקט הוא שגיאה', () {
      final report = _run(
        tempDir,
        eventManifest({
          'topic': 'app.startup',
          'wen': {
            'setting': {'key': 'key-dark-mode', 'equals': true},
          },
        }),
      );

      expect(report.errors, contains(contains('"wen"')));
    });

    test('activationEvents — אובייקט בלי topic הוא שגיאת טיפוס', () {
      final report = _run(tempDir, eventManifest({'when': true}));

      expect(report.errors, contains(contains('activationEvents')));
    });
  });

  group('bookUids ו-bookCategories', () {
    const search = [
      'app.startup_contributions',
      'app.run_on_startup',
      'search.dialog',
      'search.field_actions',
      'reader.toolbar',
      'reader.context_menu',
    ];
    final items = {
      'toolbarItems': {'icon': 'book_24_regular'},
      'contextMenuItems': <String, dynamic>{},
      'searchDialogItems': {'type': 'checkbox'},
      'searchFieldActions': {
        'fields': ['fullText'],
      },
    };

    PluginValidationReport run(
      String category,
      Map<String, dynamic> filter, {
      String minAppVersion = '0.9.99',
    }) => _run(
      tempDir,
      _manifest(
        permissions: search,
        minAppVersion: minAppVersion,
        startup: {
          category: [
            {'id': 'item', 'title': 'פריט', ...?items[category], ...filter},
          ],
        },
      ),
    );

    for (final category in items.keys) {
      test('$category: תקין מ-0.9.99, ונדחה בגרסה ישנה או בערך פגום', () {
        for (final (filter, broken) in [
          (
            {
              'bookCategories': ['/תנ"ך/תורה'],
            },
            {
              'bookCategories': ['/'],
            },
          ),
          (
            {
              'bookUids': ['id:5'],
            },
            {
              'bookUids': [5],
            },
          ),
        ]) {
          final valid = run(category, filter);
          expect(valid.errors, isEmpty);
          expect(valid.warnings.where((w) => w.contains('bookUids')), isEmpty);
          expect(
            run(category, filter, minAppVersion: '0.9.98.3').errors,
            contains(contains('bookCategories נתמך החל מגרסה 0.9.99')),
          );
          expect(run(category, broken).errors, isNotEmpty);
        }
      });
    }

    test('מפתחות מסנן ריקים עדיין דורשים גרסה שמכירה אותם בחיפוש', () {
      for (final value in [const <String>[], null]) {
        final filter = {'bookUids': value};
        for (final category in ['searchDialogItems', 'searchFieldActions']) {
          expect(run(category, filter).errors, isEmpty);
          expect(
            run(category, filter, minAppVersion: '0.9.98.3').errors,
            contains(contains('bookCategories נתמך החל מגרסה 0.9.99')),
            reason: '$category on 0.9.98.3 with $filter',
          );
          expect(run(category, {}, minAppVersion: '0.9.98.3').errors, isEmpty);
        }
        for (final category in ['toolbarItems', 'contextMenuItems']) {
          expect(
            run(category, filter, minAppVersion: '0.9.98.3').errors,
            isEmpty,
          );
        }
      }
    });

    test('מזהה של ספר אישי — אזהרה, כי הוא שייך למחשב אחד', () {
      final report = run('toolbarItems', {
        'bookUids': ['id:5', 'uid:5'],
      });
      expect(report.errors, isEmpty);
      expect(
        report.warnings.where((w) => w.contains('bookUids')).single,
        contains('uid:5'),
      );
    });

    test('שדה חיפוש שהמסנן אינו מתקיים בו — אזהרה', () {
      final report = run('searchFieldActions', {
        'fields': ['inBook', 'findRef'],
        'bookTypes': ['pdf'],
      });
      expect(report.errors, isEmpty);
      expect(
        report.warnings,
        contains(allOf(contains('"findRef"'), contains('לא יוצג'))),
      );
    });
  });

  group('toolbarItems — bookTypes', () {
    Map<String, dynamic> withBookTypes(
      Object? bookTypes, {
      String minAppVersion = '0.9.99',
    }) => _manifest(
      minAppVersion: minAppVersion,
      startup: {
        'toolbarItems': [
          {
            'id': 'edit-in-word',
            'title': 'ערוך ב-Word',
            'icon': 'document_edit_24_regular',
            'contexts': ['reader-text'],
            'bookTypes': bookTypes,
          },
        ],
      },
    );

    test('הצהרה תקינה עוברת', () {
      final report = _run(tempDir, withBookTypes(['docx', 'docm']));
      expect(report.errors, isEmpty);
    });

    test('minAppVersion ישן מדי — שגיאה חוסמת', () {
      final report = _run(
        tempDir,
        withBookTypes(['docx'], minAppVersion: '0.9.98.3'),
      );
      expect(
        report.errors,
        contains(contains('bookCategories נתמך החל מגרסה 0.9.99')),
      );
    });

    test('bookSources לבדו — אותה דרישת גרסה', () {
      Map<String, dynamic> withSources(String minAppVersion) => _manifest(
        minAppVersion: minAppVersion,
        startup: {
          'toolbarItems': [
            {
              'id': 'official-only',
              'title': 'רק בספרייה',
              'icon': 'book_24_regular',
              'bookSources': ['library'],
            },
          ],
        },
      );
      expect(_run(tempDir, withSources('0.9.99')).errors, isEmpty);
      expect(
        _run(tempDir, withSources('0.9.98.3')).errors,
        contains(contains('bookCategories נתמך החל מגרסה 0.9.99')),
      );
    });

    test('גם בפריטי תפריט ההקשר — אותה דרישת גרסה ואותה בדיקת ערכים', () {
      Map<String, dynamic> menu(Object? bookTypes, String minAppVersion) =>
          _manifest(
            minAppVersion: minAppVersion,
            startup: {
              'contextMenuItems': [
                {
                  'id': 'send',
                  'title': 'שלח',
                  'contexts': ['reader-selection'],
                  'bookTypes': bookTypes,
                },
              ],
            },
          );
      expect(_run(tempDir, menu(['text'], '0.9.99')).errors, isEmpty);
      expect(
        _run(tempDir, menu(['text'], '0.9.98.3')).errors,
        contains(
          contains(
            'contextMenuItems: המסנן '
            'bookTypes/bookSources/bookUids/bookCategories נתמך החל מגרסה',
          ),
        ),
      );
      expect(_run(tempDir, menu(['word'], '0.9.99')).errors, isNotEmpty);
      // null או [] אינם מסננים, ולכן אינם מחייבים גרסה.
      for (final noFilter in [null, <String>[]]) {
        expect(
          _run(tempDir, menu(noFilter, '0.9.98.3')).errors,
          isNot(contains(contains('bookTypes'))),
        );
      }
    });

    test('סוג לא מוכר — שגיאה חוסמת', () {
      final report = _run(tempDir, withBookTypes(['word']));
      expect(
        report.errors,
        contains(contains('unknown value "word" in bookTypes')),
      );
    });

    test('בפקד קשור לתכנית — אותה דרישת גרסה ואותה בדיקת ערכים', () {
      Map<String, dynamic> bound(Object? bookTypes, String minAppVersion) =>
          _manifest(
            permissions: const ['app.startup_contributions', 'reader.toolbar'],
            minAppVersion: minAppVersion,
            startup: {
              'programs': [
                {
                  'id': 'word-book',
                  'version': 1,
                  'triggers': ['reader.activeBookChanged'],
                  'commands': [
                    {
                      'id': 'isWord',
                      'type': 'data.choose',
                      'args': {
                        'condition': {
                          'op': 'equals',
                          'left': {r'$context': 'reader.book.type'},
                          'right': 'docx',
                        },
                        'whenTrue': true,
                        'whenFalse': null,
                      },
                    },
                  ],
                  'outputs': {
                    'isWord': {r'$result': 'isWord'},
                  },
                },
              ],
              'toolbarItems': [
                {
                  'id': 'edit-in-word',
                  'title': 'ערוך ב-Word',
                  'icon': 'document_edit_24_regular',
                  'bookTypes': bookTypes,
                  'binding': {
                    'program': 'word-book',
                    'visibleOutput': 'isWord',
                  },
                  'openPlugin': true,
                },
              ],
            },
          );

      expect(_run(tempDir, bound(['docx'], '0.9.99')).errors, isEmpty);
      expect(
        _run(tempDir, bound(['docx'], '0.9.98.3')).errors,
        contains(contains('bookCategories נתמך החל מגרסה 0.9.99')),
      );
      expect(_run(tempDir, bound(['word'], '0.9.99')).errors, isNotEmpty);
    });
  });
}
