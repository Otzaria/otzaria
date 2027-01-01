import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/services/plugin_extended_validator.dart';
import 'package:otzaria/plugins/services/plugin_packager.dart';
import 'package:path/path.dart' as p;

part 'plugin_extended_validator_startup_conditions_cases.dart';
part 'plugin_extended_validator_startup_dialog_items_cases.dart';
part 'plugin_extended_validator_startup_sections_cases.dart';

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

late Directory tempDir;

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

void main() {
  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('otzaria_startup_val_');
  });

  tearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('a valid startup section passes without errors', () {
    final report = _run(tempDir, _manifest(startup: validStartup()));
    expect(report.errors, isEmpty);
  });

  _sectionTests();

  _searchDialogItemTests();

  _conditionTests();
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
    'binding': {'program': 'book-links', 'visibleOutput': 'defaultEdition'},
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
    'binding': {'program': 'book-links', 'visibleOutput': 'editions'},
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
