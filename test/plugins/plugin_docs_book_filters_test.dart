import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/plugin_book_filter.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/models/plugin_search_field_action.dart';
import 'package:otzaria/plugins/services/plugin_extended_validator.dart';
import 'package:otzaria/plugins/services/plugin_toolbar_registry.dart';

/// מפתחים וסוכנים מעתיקים את הדוגמאות כמו שהן, ולכן הן חייבות להתקבל.
void main() {
  Iterable<(String, Map<String, dynamic>)> examples() sync* {
    for (final name in ['README', 'API_REFERENCE', 'COOKBOOK', 'AGENTS']) {
      final text = File('docs/plugin-sdk/$name.md').readAsStringSync();
      for (final block in RegExp(
        r'```json\r?\n([\s\S]*?)```',
      ).allMatches(text)) {
        final source = block[1]!;
        if (!PluginBookFilter.fields.any((f) => source.contains('"$f"'))) {
          continue;
        }
        yield (name, jsonDecode(source) as Map<String, dynamic>);
      }
    }
  }

  test('דוגמאות המניפסט עם מסנני ספר נרשמות בלי שגיאה', () {
    final seen = <String>{};
    for (final (name, json) in examples()) {
      seen.add(name);
      if (json.containsKey('contributes')) {
        final dir = Directory.systemTemp.createTempSync('otzaria_docs_');
        addTearDown(() => dir.deleteSync(recursive: true));
        final manifest = {
          'schemaVersion': 1,
          'id': 'test.docs.example',
          'name': 'דוגמה',
          'version': '1.0.0',
          'entrypoint': 'index.html',
          'sdkVersion': '1.x',
          ...json,
        };
        File('${dir.path}/index.html').writeAsStringSync(
          '<!doctype html><html lang="he" dir="rtl">'
          '<style>body { color: var(--color-text); }</style></html>',
        );
        final report = PluginExtendedValidator.validate(
          manifest: PluginManifest.fromJson(manifest),
          manifestJson: manifest,
          directoryPath: dir.path,
        );
        expect(report.errors, isEmpty, reason: name);
        expect(
          report.warnings.where((w) => w.contains('contributes.startup')),
          isEmpty,
          reason: name,
        );
      } else if (json.containsKey('fields')) {
        final action = PluginSearchFieldAction.fromPayload(json);
        expect(action.fieldsBlockedByBookFilter, isEmpty, reason: name);
      } else {
        PluginToolbarRegistry.detached().registerPayload('test.docs', json);
      }
    }
    expect(seen, {'README', 'API_REFERENCE', 'COOKBOOK', 'AGENTS'});
  });
}
