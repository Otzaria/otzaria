part of 'plugin_extended_validator_startup_test.dart';

void _searchDialogItemTests() {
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
        expect(report.errors, contains(contains('0.9.98.3')), reason: '$item');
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
}
