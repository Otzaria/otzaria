import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/services/plugin_extended_validator.dart';
import 'package:otzaria/plugins/services/plugin_packager.dart';
import 'package:path/path.dart' as p;

Map<String, dynamic> _manifest({
  List<String> permissions = const [
    'app.startup_contributions',
    'reader.toolbar',
    'reader.context_menu',
    'published_data.write',
    'search.dialog',
  ],
  String minAppVersion = '0.9.96',
  Map<String, dynamic>? startup,
}) => {
  'schemaVersion': 1,
  'id': 'test.startup.plugin',
  'name': 'Test Plugin',
  'version': '1.0.0',
  'entrypoint': 'index.html',
  'minAppVersion': minAppVersion,
  'sdkVersion': '1.x',
  'permissions': permissions,
  'contributes': {
    'toolTab': {'title': 'Test Plugin', 'order': 900, 'defaultPinned': true},
    'startup': ?startup,
  },
};

PluginValidationReport _run(Directory tempDir, Map<String, dynamic> json) {
  final dir = Directory(p.join(tempDir.path, 'plugin'))..createSync();
  File(p.join(dir.path, 'manifest.json')).writeAsStringSync(jsonEncode(json));
  File(p.join(dir.path, 'index.html')).writeAsStringSync(
    '<!doctype html><html lang="he" dir="rtl">'
    '<style>body { color: var(--color-text); }</style></html>',
  );
  return PluginExtendedValidator.validate(
    manifest: PluginManifest.fromJson(json),
    manifestJson: json,
    directoryPath: dir.path,
  );
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('otzaria_startup_val_');
  });

  tearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Map<String, dynamic> validStartup() => {
    'toolbarItems': [
      {'id': 'b1', 'title': 'כפתור', 'icon': 'apps_24_regular'},
    ],
    'contextMenuItems': [
      {
        'id': 'm1',
        'title': 'פריט',
        'showWhen': {
          'selectionContainsAny': ['מילה'],
        },
      },
    ],
    'publishedData': [
      {
        'type': 'calendar.event',
        'key': 'k1',
        'payload': {'title': 'אירוע'},
      },
    ],
    'activationEvents': ['app.startup'],
    'searchDialogItems': [
      {
        'id': 'include-external',
        'type': 'checkbox',
        'title': 'חפש גם במקור חיצוני',
        'visibleInModes': ['exact', 'advanced'],
      },
    ],
  };

  test('a valid startup section passes without errors', () {
    final report = _run(tempDir, _manifest(startup: validStartup()));
    expect(report.errors, isEmpty);
  });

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
      expect(
        report.warnings,
        contains(contains('app.run_on_startup')),
      );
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
      File(p.join(dir.path, 'manifest.json')).writeAsStringSync(
        jsonEncode(json),
      );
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
    expect(
      report.errors,
      contains(contains('app.startup_contributions')),
    );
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

  group('searchDialogItems: type switch ו-persist', () {
    Map<String, dynamic> dialogManifest(
      Map<String, dynamic> item, {
      String minAppVersion = '0.9.98.3',
    }) => _manifest(
      minAppVersion: minAppVersion,
      startup: {
        'searchDialogItems': [
          {'id': 'a', 'type': 'checkbox', 'title': 'כותרת', ...item},
        ],
      },
    );

    test('switch ו-persist תקפים מ-0.9.98.3', () {
      for (final item in [
        {'type': 'switch'},
        {'persist': false},
        {'type': 'switch', 'persist': true},
      ]) {
        expect(
          _run(tempDir, dialogManifest(item)).errors,
          isEmpty,
          reason: '$item',
        );
      }
    });

    test('בלי הרחבות checkbox ישן ממשיך לעבוד על minAppVersion ישן', () {
      expect(
        _run(tempDir, dialogManifest({}, minAppVersion: '0.9.96')).errors,
        isEmpty,
      );
    });

    test('switch או persist על minAppVersion ישן — שגיאה חוסמת', () {
      for (final item in [
        {'type': 'switch'},
        {'persist': false},
      ]) {
        final report = _run(
          tempDir,
          dialogManifest(item, minAppVersion: '0.9.98.2'),
        );
        expect(
          report.errors,
          contains(contains('0.9.98.3')),
          reason: '$item',
        );
      }
    });

    test('type לא מוכר ו-persist שאינו בוליאני — שגיאה', () {
      for (final item in [
        {'type': 'radio'},
        {'persist': 'no'},
      ]) {
        expect(
          _run(tempDir, dialogManifest(item)).errors,
          contains(contains('searchDialogItems לא תקין')),
          reason: '$item',
        );
      }
    });
  });

  test('action בתפריט ההקשר: גרסת מינימום והצהרת הרשאה', () {
    Map<String, dynamic> startup() => {
      'contextMenuItems': [
        {
          'id': 'save',
          'title': 'שמור לרשימה',
          'action': {
            'type': 'storage.set',
            'args': {
              'key': 'savedBooks',
              'value': {r'$selection': 'id'},
            },
          },
        },
      ],
    };
    const permissions = [
      'app.startup_contributions',
      'reader.context_menu',
      'plugin.storage.write',
    ];

    final oldVersion = _run(
      tempDir,
      _manifest(
        permissions: permissions,
        minAppVersion: '0.9.96',
        startup: startup(),
      ),
    );
    expect(
      oldVersion.errors,
      contains(contains('action על פריט תפריט הקשר נתמך החל מגרסה')),
    );

    final missingPermission = _run(
      tempDir,
      _manifest(
        permissions: const ['app.startup_contributions', 'reader.context_menu'],
        minAppVersion: '0.9.97',
        startup: startup(),
      ),
    );
    expect(
      missingPermission.errors,
      contains(contains('plugin.storage.write')),
    );

    final valid = _run(
      tempDir,
      _manifest(
        permissions: permissions,
        minAppVersion: '0.9.97',
        startup: startup(),
      ),
    );
    expect(valid.errors, isEmpty);
  });

  test('localService.post בתפריט ההקשר דורש 0.9.98 ו-network.localhost', () {
    Map<String, dynamic> startup() => {
      'contextMenuItems': [
        {
          'id': 'search',
          'title': 'חיפוש בשירות',
          'action': {
            'type': 'localService.post',
            'args': {
              'port': 39700,
              'path': '/text/search',
              'body': {
                'text': {r'$selection': 'selectedText'},
              },
            },
          },
        },
      ],
    };
    const permissions = [
      'app.startup_contributions',
      'reader.context_menu',
      'network.localhost',
    ];

    final oldVersion = _run(
      tempDir,
      _manifest(
        permissions: permissions,
        minAppVersion: '0.9.97',
        startup: startup(),
      ),
    );
    expect(
      oldVersion.errors,
      contains(contains('localService.post נתמכת החל מגרסה 0.9.98')),
    );

    final missingPermission = _run(
      tempDir,
      _manifest(
        permissions: const ['app.startup_contributions', 'reader.context_menu'],
        minAppVersion: '0.9.98',
        startup: startup(),
      ),
    );
    expect(missingPermission.errors, contains(contains('network.localhost')));

    final valid = _run(
      tempDir,
      _manifest(
        permissions: permissions,
        minAppVersion: '0.9.98',
        startup: startup(),
      ),
    );
    expect(valid.errors, isEmpty);
  });

  test('localService.post בתפריט ההקשר: ערך מילולי שגוי נדחה בהתקנה', () {
    final report = _run(
      tempDir,
      _manifest(
        permissions: const [
          'app.startup_contributions',
          'reader.context_menu',
          'network.localhost',
        ],
        minAppVersion: '0.9.98',
        startup: {
          'contextMenuItems': [
            {
              'id': 'search',
              'title': 'חיפוש בשירות',
              'action': {
                'type': 'localService.post',
                'args': {'port': 39700, 'path': '/text/search?q=1'},
              },
            },
          ],
        },
      ),
    );

    expect(report.errors, contains(contains('localService.post.path')));
  });

  test('localService.post בפקד דקלרטיבי דורשת minAppVersion 0.9.98', () {
    final startup = {
      'programs': [
        {
          'id': 'p1',
          'version': 1,
          'triggers': ['reader.activeBookChanged'],
          'commands': [
            {
              'id': 'c1',
              'type': 'data.first',
              'args': {
                'items': {
                  r'$literal': [1],
                },
              },
            },
          ],
          'outputs': {
            'visible': {r'$result': 'c1'},
          },
        },
      ],
      'toolbarItems': [
        {
          'id': 'b1',
          'type': 'button',
          'title': 'שלח לשירות',
          'icon': 'apps_24_regular',
          'binding': {'program': 'p1', 'visibleOutput': 'visible'},
          'action': {
            'type': 'localService.post',
            'args': {'port': 39700, 'path': '/ping'},
          },
        },
      ],
    };
    const permissions = [
      'app.startup_contributions',
      'reader.toolbar',
      'network.localhost',
    ];

    final oldVersion = _run(
      tempDir,
      _manifest(
        permissions: permissions,
        minAppVersion: '0.9.97',
        startup: startup,
      ),
    );
    expect(
      oldVersion.errors,
      contains(contains('localService.post נתמכת החל מגרסה 0.9.98')),
    );

    final supportedVersion = _run(
      tempDir,
      _manifest(
        permissions: permissions,
        minAppVersion: '0.9.98',
        startup: startup,
      ),
    );
    expect(supportedVersion.errors, isEmpty);
  });

  test(r'$storage בתפריט ההקשר דורש minAppVersion 0.9.98', () {
    final startup = {
      'contextMenuItems': [
        {
          'id': 'save',
          'title': 'שמור',
          'action': {
            'type': 'storage.set',
            'args': {
              'key': 'last',
              'value': {r'$storage': 'current'},
            },
          },
        },
      ],
    };
    const permissions = [
      'app.startup_contributions',
      'reader.context_menu',
      'plugin.storage.write',
      'plugin.storage.read',
    ];

    final missingStorage = _run(
      tempDir,
      _manifest(
        permissions: permissions
            .where((p) => p != 'plugin.storage.read')
            .toList(),
        minAppVersion: '0.9.98',
        startup: startup,
      ),
    );
    expect(missingStorage.errors, contains(contains('plugin.storage.read')));

    final oldVersion = _run(
      tempDir,
      _manifest(
        permissions: permissions,
        minAppVersion: '0.9.97',
        startup: startup,
      ),
    );
    expect(
      oldVersion.errors,
      contains(contains(r'ההפניה $storage נתמכת החל מגרסה 0.9.98')),
    );
    // ולא שגיאה נוספת על storage.set, שנתמך כבר ב-0.9.97.
    expect(oldVersion.errors, hasLength(1));

    final valid = _run(
      tempDir,
      _manifest(
        permissions: permissions,
        minAppVersion: '0.9.98',
        startup: startup,
      ),
    );
    expect(valid.errors, isEmpty);
  });

  test('פעולת storage.set בפקד דקלרטיבי דורשת minAppVersion 0.9.97', () {
    final startup = {
      'programs': [
        {
          'id': 'p1',
          'version': 1,
          'triggers': ['reader.activeBookChanged'],
          'commands': [
            {
              'id': 'c1',
              'type': 'data.first',
              'args': {
                'items': {
                  r'$literal': [1],
                },
              },
            },
          ],
          'outputs': {
            'visible': {r'$result': 'c1'},
          },
        },
      ],
      'toolbarItems': [
        {
          'id': 'b1',
          'type': 'button',
          'title': 'שמור',
          'icon': 'apps_24_regular',
          'binding': {'program': 'p1', 'visibleOutput': 'visible'},
          'action': {
            'type': 'storage.set',
            'args': {
              'key': 'saved',
              'value': {r'$output': 'visible'},
            },
          },
        },
      ],
    };
    const permissions = [
      'app.startup_contributions',
      'reader.toolbar',
      'plugin.storage.write',
    ];

    final oldVersion = _run(
      tempDir,
      _manifest(
        permissions: permissions,
        minAppVersion: '0.9.96',
        startup: startup,
      ),
    );
    expect(
      oldVersion.errors,
      contains(contains('storage.set נתמכת החל מגרסה')),
    );

    final supportedVersion = _run(
      tempDir,
      _manifest(
        permissions: permissions,
        minAppVersion: '0.9.97',
        startup: startup,
      ),
    );
    expect(supportedVersion.errors, isEmpty);
  });

  test('data.choose דורש minAppVersion 0.9.97', () {
    final startup = {
      'programs': [
        {
          'id': 'choose-data',
          'version': 1,
          'triggers': ['reader.activeBookChanged'],
          'commands': [
            {
              'id': 'selected',
              'type': 'data.choose',
              'args': {
                'condition': {
                  'op': 'exists',
                  'value': {r'$context': 'reader.book.id'},
                },
                'whenTrue': {r'$literal': 'yes'},
                'whenFalse': {r'$literal': 'no'},
              },
            },
          ],
          'outputs': {
            'selected': {r'$result': 'selected'},
          },
        },
      ],
    };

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

  test('an invalid toolbar item (missing icon) is a blocking error', () {
    final report = _run(
      tempDir,
      _manifest(
        startup: {
          'toolbarItems': [
            {'id': 'b1', 'title': 'כפתור'},
          ],
        },
      ),
    );
    expect(report.errors, contains(contains('toolbarItems')));
  });

  test('publishedData record without a key is a blocking error', () {
    final report = _run(
      tempDir,
      _manifest(
        startup: {
          'publishedData': [
            {'type': 'calendar.event', 'payload': {}},
          ],
        },
      ),
    );
    expect(report.errors, contains(contains('publishedData')));
  });

  test('unknown static search option id is a blocking error', () {
    final report = _run(
      tempDir,
      _manifest(
        startup: {
          'searchDialogItems': [
            {
              'id': 'include-external',
              'type': 'checkbox',
              'title': 'חפש גם במקור חיצוני',
              'disabledSearchOptions': {
                'advanced': ['word.not-a-real-option'],
              },
            },
          ],
        },
      ),
    );

    expect(report.errors, contains(contains('searchDialogItems')));
  });

  test('unknown activation event is a warning, not an error', () {
    final report = _run(
      tempDir,
      _manifest(
        startup: {
          'toolbarItems': [
            {'id': 'b1', 'title': 'כפתור', 'icon': 'apps_24_regular'},
          ],
          'activationEvents': ['no.such.event'],
        },
      ),
    );
    expect(report.errors, isEmpty);
    expect(report.warnings, contains(contains('no.such.event')));
  });

  test('app.startup without app.run_on_startup permission is a warning', () {
    final report = _run(
      tempDir,
      _manifest(
        startup: {
          'toolbarItems': [
            {'id': 'b1', 'title': 'כפתור', 'icon': 'apps_24_regular'},
          ],
          'activationEvents': ['app.startup'],
        },
      ),
    );
    expect(report.errors, isEmpty);
    expect(report.warnings, contains(contains('app.run_on_startup')));
  });

  test('activation event without its subscribe permission is a warning', () {
    final report = _run(
      tempDir,
      _manifest(
        startup: {
          'toolbarItems': [
            {'id': 'b1', 'title': 'כפתור', 'icon': 'apps_24_regular'},
          ],
          'activationEvents': ['reader.sectionContentChanged'],
        },
      ),
    );
    expect(report.errors, isEmpty);
    expect(
      report.warnings,
      contains(contains('events.subscribe:reader.sectionContentChanged')),
    );
  });

  test('missing domain permission for a category is a warning', () {
    final report = _run(
      tempDir,
      _manifest(
        permissions: const ['app.startup_contributions'],
        startup: {
          'toolbarItems': [
            {'id': 'b1', 'title': 'כפתור', 'icon': 'apps_24_regular'},
          ],
        },
      ),
    );
    expect(report.errors, isEmpty);
    expect(report.warnings, contains(contains('reader.toolbar')));
  });

  test('wrong-typed startup fields yield clean errors, not a crash', () {
    final report = _run(
      tempDir,
      _manifest(
        startup: {
          'toolbarItems': 'not-a-list',
          'contextMenuItems': ['not-a-map'],
          'programs': ['not-a-map'],
          'activationEvents': [17],
        },
      ),
    );
    expect(report.errors, contains(contains('toolbarItems')));
    expect(report.errors, contains(contains('contextMenuItems')));
    expect(report.errors, contains(contains('programs')));
    expect(report.errors, contains(contains('activationEvents')));
  });

  test('an empty startup section is only a warning', () {
    final report = _run(tempDir, _manifest(startup: <String, dynamic>{}));
    expect(report.errors, isEmpty);
    expect(report.warnings, contains(contains('contributes.startup ריק')));
  });

  test('keepAlive requires both background permissions', () {
    final report = _run(
      tempDir,
      _manifest(
        startup: {
          'toolbarItems': [
            {'id': 'b1', 'title': 'כפתור', 'icon': 'apps_24_regular'},
          ],
          'keepAlive': true,
        },
      ),
    );

    expect(report.errors, contains(contains('app.run_on_startup')));
    expect(report.errors, contains(contains('app.background_keep_alive')));
  });

  test('keepAlive with both permissions is valid', () {
    final report = _run(
      tempDir,
      _manifest(
        permissions: const [
          'app.startup_contributions',
          'app.run_on_startup',
          'app.background_keep_alive',
          'reader.toolbar',
        ],
        startup: {
          'toolbarItems': [
            {'id': 'b1', 'title': 'כפתור', 'icon': 'apps_24_regular'},
          ],
          'keepAlive': true,
        },
      ),
    );

    expect(report.errors, isEmpty);
  });

  test('keepAlive with a non-boolean value is rejected cleanly', () {
    final report = _run(
      tempDir,
      _manifest(
        startup: {
          'toolbarItems': [
            {'id': 'b1', 'title': 'כפתור', 'icon': 'apps_24_regular'},
          ],
          'keepAlive': 'yes',
        },
      ),
    );

    expect(report.errors, contains(contains('keepAlive חייב להיות bool')));
  });

  test('keepAlive permission without the flag produces a warning', () {
    final report = _run(
      tempDir,
      _manifest(
        permissions: const [
          'app.startup_contributions',
          'app.background_keep_alive',
          'reader.toolbar',
        ],
        startup: {
          'toolbarItems': [
            {'id': 'b1', 'title': 'כפתור', 'icon': 'apps_24_regular'},
          ],
        },
      ),
    );

    expect(report.errors, isEmpty);
    expect(
      report.warnings,
      contains(contains('ללא contributes.startup.keepAlive')),
    );
  });

  test('keepAlive without any contribution or trigger is rejected', () {
    final report = _run(
      tempDir,
      _manifest(
        permissions: const [
          'app.startup_contributions',
          'app.run_on_startup',
          'app.background_keep_alive',
        ],
        startup: {'keepAlive': true},
      ),
    );

    expect(report.errors, contains(contains('מפעיל מנוע רקע')));
  });

  test('keepAlive with static data only is rejected', () {
    final report = _run(
      tempDir,
      _manifest(
        permissions: const [
          'app.startup_contributions',
          'app.run_on_startup',
          'app.background_keep_alive',
          'published_data.write',
        ],
        startup: {
          'publishedData': [
            {
              'type': 'calendar.event',
              'key': 'static',
              'payload': {'title': 'אירוע'},
            },
          ],
          'keepAlive': true,
        },
      ),
    );

    expect(report.errors, contains(contains('מפעיל מנוע רקע')));
  });

  test('תכנית Host תקינה עוברת ולידציה בלי להפעיל מנוע רקע', () {
    final report = _run(
      tempDir,
      _manifest(
        minAppVersion: '0.9.96',
        permissions: const ['app.startup_contributions'],
        startup: {
          'programs': [_validHostProgram()],
        },
      ),
    );

    expect(report.errors, isEmpty);
  });

  test('פקודה דקלרטיבית לא מוכרת היא שגיאה חוסמת', () {
    final program = _validHostProgram();
    (program['commands'] as List<dynamic>)[0] = {
      'id': 'unsafe',
      'type': 'database.rawSql',
      'args': {'sql': 'DELETE FROM books'},
    };
    final report = _run(
      tempDir,
      _manifest(
        minAppVersion: '0.9.96',
        permissions: const ['app.startup_contributions'],
        startup: {
          'programs': [program],
        },
      ),
    );

    expect(report.errors, contains(contains('unknown_command')));
  });

  test('תכנית דקלרטיבית דורשת minAppVersion 0.9.96', () {
    final report = _run(
      tempDir,
      _manifest(
        minAppVersion: '0.9.95',
        permissions: const ['app.startup_contributions'],
        startup: {
          'programs': [_validHostProgram()],
        },
      ),
    );

    expect(report.errors, contains(contains('0.9.96')));
  });

  test('שני פקדי Host דקלרטיביים עוברים ולידציה', () {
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
          'toolbarItems': _declarativeToolbarItems(),
        },
      ),
    );

    expect(report.errors, isEmpty);
  });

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

Map<String, dynamic> _validHostProgram() => {
  'id': 'host-program',
  'version': 1,
  'triggers': ['reader.activeBookChanged'],
  'commands': [
    {
      'id': 'first',
      'type': 'data.first',
      'args': {
        'items': {
          r'$literal': [1],
        },
      },
    },
  ],
  'outputs': {
    'first': {r'$result': 'first'},
  },
};

Map<String, dynamic> _toolbarProgram() => {
  'id': 'book-links',
  'version': 1,
  'triggers': ['reader.activeBookChanged'],
  'commands': [
    {
      'id': 'first',
      'type': 'data.first',
      'args': {
        'items': {
          r'$literal': [
            {'id': 1, 'title': 'מהדורה'},
          ],
        },
      },
    },
  ],
  'outputs': {
    'defaultEdition': {r'$result': 'first'},
    'editions': {
      r'$literal': [
        {'id': 1, 'title': 'מהדורה'},
      ],
    },
  },
};

List<Map<String, dynamic>> _declarativeToolbarItems() => [
  {
    'id': 'default',
    'title': 'פתח מהדורת ברירת מחדל',
    'icon': 'book_24_regular',
    'binding': {
      'program': 'book-links',
      'visibleOutput': 'defaultEdition',
    },
    'action': {
      'type': 'reader.openBook',
      'args': {
        'identity': {r'$output': 'defaultEdition'},
      },
    },
  },
  {
    'id': 'editions',
    'type': 'menu',
    'title': 'פתח מהדורה אחרת',
    'icon': 'book_24_regular',
    'binding': {
      'program': 'book-links',
      'visibleOutput': 'editions',
    },
    'childrenBinding': {
      'itemsOutput': 'editions',
      'itemTemplate': {
        'id': {
          r'$concat': [
            'edition-',
            {r'$item': 'id'},
          ],
        },
        'title': {r'$item': 'title'},
        'action': {
          'type': 'reader.openBook',
          'args': {
            'identity': {
              'id': {r'$item': 'id'},
            },
          },
        },
      },
    },
  },
];
