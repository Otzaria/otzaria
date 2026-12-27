part of 'plugin_extended_validator_startup_test.dart';

void _sectionTests() {
  group('externalEditions', () {
    Map<String, dynamic> editionsManifest({
      List<String> permissions = const [
        'app.startup_contributions',
        'database.read',
        'library.books.read',
      ],
      String minAppVersion = '0.9.97',
      String sourceId = 'mapping_source',
      List<Map<String, dynamic>>? items,
    }) {
      final json = _manifest(
        permissions: permissions,
        minAppVersion: minAppVersion,
        startup: {
          'externalEditions':
              items ??
              [
                {
                  'id': 'editions-1',
                  'provider': 'extlib',
                  'sourceId': sourceId,
                  'table': 'mapping',
                  'externalIdColumn': 'ext_id',
                  'otzariaIdColumn': 'otzaria_id',
                },
              ],
        },
      );
      json['contributes'] = <String, dynamic>{
        ...(json['contributes'] as Map),
        'databaseSources': [
          {'id': 'mapping_source', 'label': 'מיפוי', 'required': true},
        ],
      };
      return json;
    }

    test('תרומה תקינה עוברת ללא שגיאות', () {
      final report = _run(tempDir, editionsManifest());
      expect(report.errors, isEmpty);
    });

    test('חסרה הרשאת database.read — שגיאה חוסמת', () {
      final report = _run(
        tempDir,
        editionsManifest(
          permissions: const [
            'app.startup_contributions',
            'library.books.read',
          ],
        ),
      );
      expect(report.errors, contains(contains('database.read')));
    });

    test('minAppVersion ישן מדי — שגיאה חוסמת', () {
      final report = _run(tempDir, editionsManifest(minAppVersion: '0.9.96'));
      expect(
        report.errors,
        contains(contains('externalEditions נתמך החל מגרסה')),
      );
    });

    test('sourceId שלא הוכרז — שגיאה חוסמת', () {
      final report = _run(tempDir, editionsManifest(sourceId: 'other_source'));
      expect(report.errors, contains(contains('other_source')));
    });

    test('מזהה כפול — שגיאה חוסמת', () {
      final item = {
        'id': 'editions-1',
        'provider': 'extlib',
        'sourceId': 'mapping_source',
        'table': 'mapping',
        'externalIdColumn': 'ext_id',
        'otzariaIdColumn': 'otzaria_id',
      };
      final report = _run(
        tempDir,
        editionsManifest(items: [item, Map.of(item)]),
      );
      expect(report.errors, contains(contains('מזהה כפול')));
    });
  });

  group('searchFieldActions', () {
    Map<String, dynamic> actionsManifest({
      List<String> permissions = const [
        'app.startup_contributions',
        'app.run_on_startup',
        'search.field_actions',
      ],
      String minAppVersion = '0.9.98.1',
      List<Map<String, dynamic>>? items,
    }) => _manifest(
      permissions: permissions,
      minAppVersion: minAppVersion,
      startup: {
        'searchFieldActions':
            items ??
            [
              {
                'id': 'dictate',
                'title': 'חיפוש בדיבור',
                'icon': 'mic_24_regular',
                'activeIcon': 'mic_24_filled',
                'fields': ['library', 'inBook'],
              },
            ],
      },
    );

    test('תרומה תקינה עוברת ללא שגיאות ואזהרות', () {
      final report = _run(tempDir, actionsManifest());
      expect(report.errors, isEmpty);
      expect(
        report.warnings.where((w) => w.contains('searchFieldActions')),
        isEmpty,
      );
    });

    test('חסרה הרשאת search.field_actions — שגיאה חוסמת', () {
      final report = _run(
        tempDir,
        actionsManifest(
          permissions: const [
            'app.startup_contributions',
            'app.run_on_startup',
          ],
        ),
      );
      expect(report.errors, contains(contains('"search.field_actions"')));
    });

    test('minAppVersion ישן מדי — שגיאה חוסמת', () {
      final report = _run(tempDir, actionsManifest(minAppVersion: '0.9.98'));
      expect(
        report.errors,
        contains(contains('searchFieldActions נתמך החל מגרסה 0.9.98.1')),
      );
    });

    test('יותר מ-2 כפתורים, מזהה כפול ופריט פגום — שגיאות', () {
      final report = _run(
        tempDir,
        actionsManifest(
          items: [
            {'id': 'a', 'title': 'א'},
            {'id': 'a', 'title': 'ב'},
            {'id': 'c'},
          ],
        ),
      );
      expect(report.errors, contains(contains('מוגבל ל-2')));
      expect(report.errors, contains(contains('מזהה כפול')));
      expect(report.errors, contains(contains('לא תקין')));
    });

    test('שדה ואייקון לא מוכרים — אזהרה בלבד', () {
      final report = _run(
        tempDir,
        actionsManifest(
          items: [
            {
              'id': 'a',
              'title': 'א',
              'icon': 'no_such_icon',
              'fields': ['library', 'someFutureField'],
            },
          ],
        ),
      );
      expect(report.errors, isEmpty);
      expect(report.warnings, contains(contains('someFutureField')));
      expect(report.warnings, contains(contains('no_such_icon')));
    });

    test('visibleWhen תקף מ-0.9.98.3 ושגוי על גרסה ישנה', () {
      final items = [
        {'id': 'a', 'title': 'א', 'visibleWhen': 'nonEmptyText'},
      ];
      expect(
        _run(
          tempDir,
          actionsManifest(minAppVersion: '0.9.98.3', items: items),
        ).errors,
        isEmpty,
      );
      final old = _run(
        tempDir,
        actionsManifest(minAppVersion: '0.9.98.2', items: items),
      );
      expect(old.errors, contains(contains('0.9.98.3')));
    });

    test('visibleWhen לא מוכר — שגיאה', () {
      final report = _run(
        tempDir,
        actionsManifest(
          minAppVersion: '0.9.98.3',
          items: [
            {'id': 'a', 'title': 'א', 'visibleWhen': 'sometimes'},
          ],
        ),
      );
      expect(report.errors, contains(contains('visibleWhen')));
    });

    group('when', () {
      const storageWhen = {
        'storage': {'key': 'showDictate', 'equals': true},
      };

      test('תנאי תקף עובר מ-0.9.99 ושגוי על גרסה ישנה', () {
        final items = [
          {'id': 'a', 'title': 'א', 'when': storageWhen},
        ];
        expect(
          _run(
            tempDir,
            actionsManifest(minAppVersion: '0.9.99', items: items),
          ).errors,
          isEmpty,
        );
        final old = _run(
          tempDir,
          actionsManifest(minAppVersion: '0.9.98.3', items: items),
        );
        expect(old.errors, contains(contains('searchFieldActions: when')));
        expect(old.errors, contains(contains('0.9.99')));
      });

      test('כפתור סינון ספרי תוסף עם when תקף', () {
        final report = _run(
          tempDir,
          _manifest(
            permissions: const [
              'app.startup_contributions',
              'search.field_actions',
              'library.books.provide',
            ],
            minAppVersion: '0.9.99',
            startup: {
              'libraryBooks': [
                {'id': 'books', 'provider': 'mylib', 'title': 'הספרייה שלי'},
              ],
              'searchFieldActions': [
                {
                  'id': 'source',
                  'title': 'מקור',
                  'mode': 'providerBooksFilter',
                  'when': storageWhen,
                },
              ],
            },
          ),
        );
        expect(report.errors, isEmpty);
      });

      test('תנאי פגום נדחה פעם אחת באותה הודעה כמו תרומות אחרות', () {
        final report = _run(
          tempDir,
          actionsManifest(
            minAppVersion: '0.9.99',
            items: [
              {
                'id': 'a',
                'title': 'א',
                'when': {'maybe': true},
              },
            ],
          ),
        );
        expect(
          report.errors.where((e) => e.contains('when is invalid')),
          hasLength(1),
        );
      });

      test('הגדרת תוכנה חסומה לתוספים — שגיאה', () {
        final report = _run(
          tempDir,
          actionsManifest(
            minAppVersion: '0.9.99',
            items: [
              {
                'id': 'a',
                'title': 'א',
                'when': {
                  'setting': {'key': 'key-bookmarks', 'exists': true},
                },
              },
            ],
          ),
        );
        expect(report.errors, contains(contains('key-bookmarks')));
      });
    });

    test('mode בלבד דורש minAppVersion 0.9.98.3', () {
      final items = [
        {'id': 'a', 'title': 'א', 'mode': 'session'},
      ];
      expect(
        _run(
          tempDir,
          actionsManifest(minAppVersion: '0.9.98.3', items: items),
        ).errors,
        isEmpty,
      );
      expect(
        _run(
          tempDir,
          actionsManifest(minAppVersion: '0.9.98.2', items: items),
        ).errors,
        contains(contains('0.9.98.3')),
      );
    });

    test('pluginOnlyLabel ו-libraryOnlyLabel דורשים minAppVersion 0.9.99', () {
      Map<String, dynamic> manifest(String minAppVersion) {
        final json = actionsManifest(
          permissions: const [
            'app.startup_contributions',
            'search.field_actions',
            'library.books.provide',
          ],
          minAppVersion: minAppVersion,
          items: [
            {
              'id': 'source',
              'title': 'מקור הספרים',
              'mode': 'providerBooksFilter',
              'pluginOnlyLabel': 'רק בר אילן',
              'libraryOnlyLabel': 'רק אוצריא',
            },
          ],
        );
        ((json['contributes'] as Map)['startup'] as Map)['libraryBooks'] = [
          {'id': 'books', 'provider': 'mylib', 'title': 'הספרייה שלי'},
        ];
        return json;
      }

      expect(_run(tempDir, manifest('0.9.99')).errors, isEmpty);
      final old = _run(tempDir, manifest('0.9.98.3'));
      expect(old.errors, contains(contains('pluginOnlyLabel')));
      expect(old.errors, contains(contains('0.9.99')));
    });

    test('תווית ריקה — שגיאה', () {
      final report = _run(
        tempDir,
        actionsManifest(
          minAppVersion: '0.9.99',
          items: [
            {
              'id': 'a',
              'title': 'א',
              'mode': 'providerBooksFilter',
              'libraryOnlyLabel': ' ',
            },
          ],
        ),
      );
      expect(report.errors, contains(contains('libraryOnlyLabel')));
    });

    test('libraryOnlyIcon בלי mode providerBooksFilter — שגיאה', () {
      final report = _run(
        tempDir,
        actionsManifest(
          minAppVersion: '0.9.98.3',
          items: [
            {'id': 'a', 'title': 'א', 'libraryOnlyIcon': 'book_24_regular'},
          ],
        ),
      );
      expect(report.errors, contains(contains('libraryOnlyIcon')));
    });

    test('כפתור סשן בלי app.run_on_startup — אזהרה', () {
      final report = _run(
        tempDir,
        actionsManifest(
          permissions: const [
            'app.startup_contributions',
            'search.field_actions',
          ],
        ),
      );
      expect(report.warnings, contains(contains('app.run_on_startup')));
    });

    group('providerBooksFilter', () {
      Map<String, dynamic> filterManifest({
        List<String> permissions = const [
          'app.startup_contributions',
          'app.run_on_startup',
          'search.field_actions',
          'library.books.provide',
        ],
        bool withProvider = true,
        Map<String, dynamic> extra = const {},
      }) {
        final json = actionsManifest(
          permissions: permissions,
          minAppVersion: '0.9.98.3',
          items: [
            {
              'id': 'source',
              'title': 'מקור הספרים',
              'mode': 'providerBooksFilter',
              ...extra,
            },
          ],
        );
        if (withProvider) {
          ((json['contributes'] as Map)['startup'] as Map)['libraryBooks'] = [
            {'id': 'books', 'provider': 'mylib', 'title': 'הספרייה שלי'},
          ];
        }
        return json;
      }

      test('תרומה תקינה עוברת', () {
        expect(_run(tempDir, filterManifest()).errors, isEmpty);
      });

      test('בלי library.books.provide או בלי libraryBooks — שגיאה', () {
        expect(
          _run(
            tempDir,
            filterManifest(
              permissions: const [
                'app.startup_contributions',
                'app.run_on_startup',
                'search.field_actions',
              ],
            ),
          ).errors,
          contains(contains('library.books.provide')),
        );
        expect(
          _run(tempDir, filterManifest(withProvider: false)).errors,
          contains(contains('contributes.startup.libraryBooks')),
        );
      });

      test('תוסף של כפתור סינון בלבד לא מקבל אזהרת הפעלה', () {
        final report = _run(
          tempDir,
          filterManifest(
            permissions: const [
              'app.startup_contributions',
              'search.field_actions',
              'library.books.provide',
            ],
          ),
        );
        expect(report.errors, isEmpty);
        expect(
          report.warnings.where((w) => w.contains('app.run_on_startup')),
          isEmpty,
        );
      });

      test('בשדה שאינו library — שגיאה', () {
        expect(
          _run(
            tempDir,
            filterManifest(
              extra: {
                'fields': ['inBook'],
              },
            ),
          ).errors,
          contains(contains('library')),
        );
      });
    });

    test('קריאה ל-search.setFieldText מחייבת minAppVersion 0.9.98.1', () {
      final dir = Directory(p.join(tempDir.path, 'plugin'))..createSync();
      final json = actionsManifest(minAppVersion: '0.9.98', items: const []);
      (json['contributes'] as Map).remove('startup');
      File(p.join(dir.path, 'manifest.json'))
          .writeAsStringSync(jsonEncode(json));
      File(p.join(dir.path, 'index.html')).writeAsStringSync(
        '<!doctype html><html lang="he" dir="rtl"><script>'
        "Otzaria.call('search.setFieldText', {sessionId: 's', text: 'x'});"
        '</script><style>body { color: var(--color-text); }</style></html>',
      );
      final report = PluginExtendedValidator.validate(
        manifest: PluginManifest.fromJson(json),
        manifestJson: json,
        directoryPath: dir.path,
      );
      expect(report.errors, contains(contains('search.setFieldText')));
    });
  });

  group('libraryBooks', () {
    Map<String, dynamic> booksManifest({
      List<String> permissions = const [
        'app.startup_contributions',
        'library.books.provide',
      ],
      String minAppVersion = '0.9.98',
      List<Map<String, dynamic>>? items,
    }) => _manifest(
      permissions: permissions,
      minAppVersion: minAppVersion,
      startup: {
        'libraryBooks':
            items ??
            [
              {
                'id': 'books',
                'provider': 'mylib',
                'title': 'הספרייה שלי',
                'icon': 'library_24_regular',
                'when': {
                  'storage': {'key': 'show', 'notEquals': false},
                },
              },
            ],
      },
    );

    test('תרומה תקינה עוברת ללא שגיאות', () {
      expect(_run(tempDir, booksManifest()).errors, isEmpty);
    });

    test('חסרה הרשאת library.books.provide — שגיאה חוסמת', () {
      final report = _run(
        tempDir,
        booksManifest(permissions: const ['app.startup_contributions']),
      );
      expect(report.errors, contains(contains('library.books.provide')));
    });

    test('minAppVersion ישן מדי — שגיאה חוסמת', () {
      final report = _run(tempDir, booksManifest(minAppVersion: '0.9.97'));
      expect(report.errors, contains(contains('libraryBooks נתמך החל מגרסה')));
    });

    test('openAction: הרשאת הפעולה חייבת להיות מוצהרת', () {
      List<Map<String, dynamic>> items() => [
        {
          'id': 'books',
          'provider': 'mylib',
          'title': 'הספרייה שלי',
          'openAction': {
            'type': 'localService.post',
            'args': {
              'port': {r'$storage': 'servicePort'},
              'path': '/book/open',
              'body': {
                'id': {r'$book': 'id'},
              },
            },
          },
        },
      ];

      final missing = _run(tempDir, booksManifest(items: items()));
      expect(missing.errors, contains(contains('network.localhost')));

      final missingStorage = _run(
        tempDir,
        booksManifest(
          permissions: const [
            'app.startup_contributions',
            'library.books.provide',
            'network.localhost',
          ],
          items: items(),
        ),
      );
      expect(missingStorage.errors, contains(contains('plugin.storage.read')));

      final valid = _run(
        tempDir,
        booksManifest(
          permissions: const [
            'app.startup_contributions',
            'library.books.provide',
            'network.localhost',
            'plugin.storage.read',
          ],
          items: items(),
        ),
      );
      expect(valid.errors, isEmpty);
    });

    test(r'openAction עם $selection — שגיאה חוסמת', () {
      final report = _run(
        tempDir,
        booksManifest(
          items: [
            {
              'id': 'books',
              'provider': 'mylib',
              'title': 'הספרייה שלי',
              'openAction': {
                'type': 'ui.showSnack',
                'args': {
                  'message': {r'$selection': 'selectedText'},
                },
              },
            },
          ],
        ),
      );
      expect(report.errors, contains(contains('openAction')));
    });

    test('שם ספק מובנה, ספק כפול ושלושה ספקים — שגיאות חוסמות', () {
      Map<String, dynamic> item(String id, String provider) => {
        'id': id,
        'provider': provider,
        'title': 'ספק',
      };
      expect(
        _run(tempDir, booksManifest(items: [item('a', 'otzar')])).errors,
        contains(contains('libraryBooks לא תקין')),
      );
      expect(
        _run(
          tempDir,
          booksManifest(items: [item('a', 'books'), item('b', 'books')]),
        ).errors,
        contains(contains('ספק כפול')),
      );
      expect(
        _run(
          tempDir,
          booksManifest(
            items: [item('a', 'one'), item('b', 'two'), item('c', 'three')],
          ),
        ).errors,
        contains(contains('מוגבל ל-2')),
      );
    });

    test('תנאי when שקורא הגדרה חסומה — שגיאה חוסמת', () {
      final report = _run(
        tempDir,
        booksManifest(
          items: [
            {
              'id': 'books',
              'provider': 'mylib',
              'title': 'הספרייה שלי',
              'when': {
                'setting': {'key': 'key-bookmarks', 'exists': true},
              },
            },
          ],
        ),
      );
      expect(report.errors, contains(contains('libraryBooks: when')));
    });
  });

  test('missing app.startup_contributions permission is a blocking error', () {
    final report = _run(
      tempDir,
      _manifest(
        permissions: const ['reader.toolbar'],
        startup: {
          'toolbarItems': [
            {'id': 'b1', 'title': 'כפתור', 'icon': 'apps_24_regular'},
          ],
        },
      ),
    );
    expect(report.errors, contains(contains('app.startup_contributions')));
  });

  test('minAppVersion below 0.9.96 is a blocking error', () {
    final report = _run(
      tempDir,
      _manifest(minAppVersion: '0.9.95', startup: validStartup()),
    );
    expect(report.errors, contains(contains('minAppVersion')));
  });

  test('openPluginOnSubmit דורש minAppVersion 0.9.97', () {
    final startup = validStartup();
    (startup['searchDialogItems'] as List).single['openPluginOnSubmit'] = true;

    final oldVersion = _run(
      tempDir,
      _manifest(minAppVersion: '0.9.96', startup: startup),
    );
    expect(oldVersion.errors, contains(contains('0.9.97')));

    final supportedVersion = _run(
      tempDir,
      _manifest(minAppVersion: '0.9.97', startup: startup),
    );
    expect(supportedVersion.errors, isEmpty);
  });

  test('resultsAction דורש minAppVersion 0.9.98.3', () {
    final startup = validStartup();
    (startup['searchDialogItems'] as List).single
      ..['openPluginOnSubmit'] = true
      ..['resultsAction'] = 'המשך בתוסף';

    final oldVersion = _run(
      tempDir,
      _manifest(minAppVersion: '0.9.98', startup: startup),
    );
    expect(oldVersion.errors, contains(contains('0.9.98.3')));
    final hotfixOlder = _run(
      tempDir,
      _manifest(minAppVersion: '0.9.98.2', startup: startup),
    );
    expect(hotfixOlder.errors, contains(contains('resultsAction')));

    final supportedVersion = _run(
      tempDir,
      _manifest(minAppVersion: '0.9.98.3', startup: startup),
    );
    expect(supportedVersion.errors, isEmpty);
  });

  test('resultsActionIcon דורש minAppVersion 0.9.99 ואייקון לא מוכר מזהיר', () {
    final startup = validStartup();
    (startup['searchDialogItems'] as List).single
      ..['openPluginOnSubmit'] = true
      ..['resultsAction'] = 'המשך בתוסף'
      ..['resultsActionIcon'] = 'search_in_library_24_regular';

    final oldVersion = _run(
      tempDir,
      _manifest(minAppVersion: '0.9.98.3', startup: startup),
    );
    expect(oldVersion.errors, contains(contains('resultsActionIcon')));
    expect(oldVersion.errors, contains(contains('0.9.99')));

    final supportedVersion = _run(
      tempDir,
      _manifest(minAppVersion: '0.9.99', startup: startup),
    );
    expect(supportedVersion.errors, isEmpty);
    expect(
      supportedVersion.warnings.where((w) => w.contains('searchDialogItems')),
      isEmpty,
    );

    (startup['searchDialogItems'] as List).single['resultsActionIcon'] =
        'no_such_icon';
    final unknownIcon = _run(
      tempDir,
      _manifest(minAppVersion: '0.9.99', startup: startup),
    );
    expect(unknownIcon.errors, isEmpty);
    expect(unknownIcon.warnings, contains(contains('no_such_icon')));
  });

  group('search.completed', () {
    Map<String, dynamic> completedManifest(String minAppVersion) => _manifest(
      minAppVersion: minAppVersion,
      permissions: const [
        'app.startup_contributions',
        'reader.toolbar',
        'events.subscribe:search.completed',
      ],
      startup: {
        'toolbarItems': [
          {'id': 'b1', 'title': 'כפתור', 'icon': 'apps_24_regular'},
        ],
        'activationEvents': ['search.completed'],
      },
    );

    test('דורש minAppVersion 0.9.99, ומארח שמכיר אותו עובר', () {
      final oldVersion = _run(tempDir, completedManifest('0.9.98.3'));
      expect(oldVersion.errors, contains(contains('search.completed')));
      expect(oldVersion.errors, contains(contains('0.9.99')));

      final supported = _run(tempDir, completedManifest('0.9.99'));
      expect(supported.errors, isEmpty);
      expect(
        supported.warnings,
        isNot(contains(contains('נושא לא מוכר'))),
        reason: 'האירוע מוכר ל-activationEvents',
      );
    });

    test('activationEvents בלי ההרשאה — אזהרה, כמו שאר האירועים', () {
      final json = completedManifest('0.9.99');
      json['permissions'] = const [
        'app.startup_contributions',
        'reader.toolbar',
      ];
      final report = _run(tempDir, json);

      expect(report.errors, isEmpty);
      expect(
        report.warnings,
        contains(contains('events.subscribe:search.completed')),
      );
    });
  });
}
