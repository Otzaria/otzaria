import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/plugin_api_catalog.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/models/plugin_network_permission_mode.dart';
import 'package:otzaria/plugins/models/plugin_when_condition.dart';

import '../../tool/plugins/plugin_spec_generator.dart';

/// שינוי API בלי חידוש המפרט חייב להכשיל את הבנייה, לפני שצרכניו מסתנכרנים.
void main() {
  final root = Directory.current;
  final specFile = File('${root.path}/$specRelativePath');

  group('spec.json', () {
    test('תיקונים מקומיים מפורסמים עם הרשאה וגרסת מינימום נפרדות', () {
      final spec =
          jsonDecode(specFile.readAsStringSync()) as Map<String, dynamic>;
      expect(spec['permissions'], contains('reader.local_edit'));
      for (final method in const [
        'reader.beginCorrectionSession',
        'reader.getCorrectionSession',
        'reader.restoreCorrectionDraft',
        'reader.resetCorrection',
        'reader.endCorrectionSession',
      ]) {
        expect(spec['apiMethods'], contains(method));
        expect((spec['methodPermissions'] as Map)[method], 'reader.local_edit');
        expect((spec['methodMinVersions'] as Map)[method], '0.9.98.1');
      }
      for (final topic in const [
        'reader.correctionSessionChanged',
        'reader.correctionSessionEnded',
      ]) {
        expect(spec['events'], contains(topic));
        expect(spec['permissions'], isNot(contains('events.subscribe:$topic')));
      }
    });

    test('אירוע מצב מסך מלא מפורסם, כהרשאת בסיס', () {
      final spec =
          jsonDecode(specFile.readAsStringSync()) as Map<String, dynamic>;
      expect(spec['events'], contains('ui.fullscreenChanged'));
      expect(
        spec['baselinePermissions'],
        contains('events.subscribe:ui.fullscreenChanged'),
      );
    });

    test('מעודכן מול קבועי האפליקציה', () {
      final result = generatePluginSpec(root, check: true);
      expect(
        result.changed,
        isFalse,
        reason:
            'הקובץ ${result.outputPath} מיושן. הרץ: '
            'dart run tool/plugins/generate_plugin_spec.dart',
      );
    });

    test('סף הפרדת הרשאות הרשת שווה לקבוע שמשמש בזמן ריצה', () {
      final spec =
          jsonDecode(specFile.readAsStringSync()) as Map<String, dynamic>;
      expect(
        (spec['versions'] as Map)['strictNetworkPermissions'],
        pluginStrictNetworkPermissionsVersion,
      );
    });

    test('קיים ומכיל את כל השדות שהצרכנים מסתמכים עליהם', () {
      expect(specFile.existsSync(), isTrue);
      final spec =
          jsonDecode(specFile.readAsStringSync()) as Map<String, dynamic>;

      expect(spec['schemaVersion'], specSchemaVersion);
      for (final key in const [
        'permissions',
        'baselinePermissions',
        'legacyPermissionAliases',
        'permissionMinVersions',
        'apiMethods',
        'undocumentedApiMethods',
        'methodPermissions',
        'methodMinVersions',
        'events',
        'settings',
        'manifest',
        'whenConditions',
        'versions',
        'designRules',
      ]) {
        expect(spec.containsKey(key), isTrue, reason: 'שדה חסר: $key');
      }

      expect((spec['manifest'] as Map)['stability'], contains('stable'));
      expect((spec['versions'] as Map)['whenCondition'], isA<String>());
    });

    test('סכימת when תואמת למגבלות ולאופרטורים שמתקבלים בזמן ריצה', () {
      final spec =
          jsonDecode(specFile.readAsStringSync()) as Map<String, dynamic>;
      final conditions = spec['whenConditions'] as Map;
      expect(
        conditions['kinds'],
        unorderedEquals(
          PluginWhenConditionKind.values.map((kind) => kind.name),
        ),
      );
      expect(
        conditions['leafOperators'],
        unorderedEquals(PluginWhenLeafOperator.values.map((op) => op.name)),
      );
      expect(conditions['maxDepth'], PluginWhenCondition.maxDepth);
      expect(conditions['maxLeaves'], PluginWhenCondition.maxLeaves);
      expect(conditions['maxKeyLength'], PluginWhenCondition.maxKeyLength);
      expect(
        conditions['maxContainsLength'],
        PluginWhenCondition.maxContainsLength,
      );
      for (final op in PluginWhenLeafOperator.values) {
        final Object value = switch (op) {
          PluginWhenLeafOperator.exists => true,
          PluginWhenLeafOperator.greaterThan => 1,
          _ => 'sample',
        };
        final condition = PluginWhenCondition.fromJson({
          'setting': {'key': 'sample', op.name: value},
        });
        expect(condition.operator, op);
      }
    });

    test('תבנית אייקון לשונית הכלים תואמת ל-RegExp של המניפסט', () {
      final spec =
          jsonDecode(specFile.readAsStringSync()) as Map<String, dynamic>;
      final pattern = PluginManifest.toolTabIconNamePattern;
      expect(
        (spec['manifest'] as Map)['toolTabIconNamePattern'],
        pattern.pattern,
      );
      expect(pattern.isCaseSensitive, isTrue);
      expect(pattern.isMultiLine, isFalse);
      expect(pattern.isUnicode, isFalse);
      expect(pattern.isDotAll, isFalse);
    });

    // מקור פגום שנותר בר-שחזור (למשל `}` מוקדם) מקצר רשימה בשקט. `isNotEmpty`
    // לא תופס זאת — רשימה שנחתכה לאיבר אחד עוברת. הרצפות נגזרות מהמצב בפועל
    // עם שוליים כלפי מטה; הורדת רשימה מתחת לרצפה מחייבת עדכון מודע כאן.
    test('לכל רשימה במפרט יש רצפה מספרית — קיצור בשקט נחסם', () {
      final spec =
          jsonDecode(specFile.readAsStringSync()) as Map<String, dynamic>;
      final settings = spec['settings'] as Map;
      expect(settings['policy'], 'blocklist');

      int sizeOf(Object? value) => switch (value) {
        List() => value.length,
        Map() => value.length,
        _ => fail('לא רשימה ולא מפה: $value'),
      };

      // שם השדה -> רצפה. המצב בפועל בעת הכתיבה מופיע בהערה.
      final floors = <String, ({Object? value, int floor, int actual})>{
        'permissions': (value: spec['permissions'], floor: 45, actual: 50),
        'baselinePermissions': (
          value: spec['baselinePermissions'],
          floor: 5,
          actual: 6,
        ),
        'legacyPermissionAliases': (
          value: spec['legacyPermissionAliases'],
          floor: 1,
          actual: 1,
        ),
        'apiMethods': (value: spec['apiMethods'], floor: 110, actual: 121),
        'undocumentedApiMethods': (
          value: spec['undocumentedApiMethods'],
          floor: 1,
          actual: 1,
        ),
        'methodPermissions': (
          value: spec['methodPermissions'],
          floor: 100,
          actual: 112,
        ),
        'methodMinVersions': (
          value: spec['methodMinVersions'],
          floor: 110,
          actual: 121,
        ),
        'events': (value: spec['events'], floor: 22, actual: 24),
        'settings.blockedSubstrings': (
          value: settings['blockedSubstrings'],
          floor: 11,
          actual: 11,
        ),
        'settings.blockedPrefixes': (
          value: settings['blockedPrefixes'],
          floor: 11,
          actual: 11,
        ),
        'settings.blockedKeys': (
          value: settings['blockedKeys'],
          floor: 10,
          actual: 10,
        ),
        'manifest.stability': (
          value: (spec['manifest'] as Map)['stability'],
          floor: 3,
          actual: 3,
        ),
      };

      for (final entry in floors.entries) {
        expect(
          sizeOf(entry.value.value),
          greaterThanOrEqualTo(entry.value.floor),
          reason:
              '${entry.key} התכווץ מתחת לרצפה ${entry.value.floor} '
              '(היה ${entry.value.actual}). אם הצמצום מכוון — עדכן את הרצפה; '
              'אחרת זהו סימן למקור פגום שקיצר את הרשימה.',
        );
      }
    });

    // הרשימות הנחתכות ביותר בסכנה הן ה-blocklist: כלל שנעלם הופך
    // settings.get('…token') למותר בשני הוולידטורים. מוודאים ערכי-עוגן ולא
    // רק ספירה, כדי שגם החלפת תוכן תיתפס.
    test('כללי blocklist קריטיים קיימים בפועל', () {
      final settings =
          (jsonDecode(specFile.readAsStringSync())
                  as Map<String, dynamic>)['settings']
              as Map;
      final substrings = (settings['blockedSubstrings'] as List).cast<String>();
      for (final part in const [
        'token',
        'password',
        'secret',
        'credential',
        'apikey',
        'api-key',
        'email',
        'path',
      ]) {
        expect(
          substrings,
          contains(part),
          reason: 'כלל חסימה קריטי נעלם: $part',
        );
      }
      expect((settings['blockedKeys'] as List), contains('key-bookmarks'));
      expect((settings['blockedPrefixes'] as List), contains('sz:'));
    });

    // המחולל מקודד בשמן את שלוש רשימות המדיניות. רשימה רביעית שתתווסף
    // ל-PluginSettingsAccessPolicy תישמט מהמפרט בשקט — הבדיקה סורקת את הקובץ
    // ומוודאת שהמחולל מכסה בדיוק את הרשימות שקיימות שם.
    test('המחולל מכסה בדיוק את רשימות PluginSettingsAccessPolicy', () {
      final policySource = File(
        '${root.path}/lib/plugins/services/plugin_settings_access_policy.dart',
      ).readAsStringSync();

      final declared = RegExp(
        r'static\s+const\s+Set<String>\s+(\w+)\s*=',
      ).allMatches(policySource).map((m) => m.group(1)!).toSet();

      final covered =
          (jsonDecode(specFile.readAsStringSync())
                  as Map<String, dynamic>)['settings']
              as Map;
      final coveredNames = covered.keys
          .cast<String>()
          .where((k) => k != 'policy')
          .toSet();

      expect(
        declared,
        equals(coveredNames),
        reason:
            'רשימות המדיניות בקוד: $declared, אך המפרט מכסה: $coveredNames. '
            'עדכן את buildPluginSpec ב-tool/plugins/plugin_spec_generator.dart.',
      );
    });

    test('כל method בקטלוג מוכר במפרט, גם ללא הרשאת manifest', () {
      final spec =
          jsonDecode(specFile.readAsStringSync()) as Map<String, dynamic>;
      final known = {
        ...(spec['apiMethods'] as List).cast<String>(),
        ...(spec['undocumentedApiMethods'] as List).cast<String>(),
      };
      expect(known, pluginApiMethods.keys.toSet());
    });

    test('פנימית עקבי: כל method מוכר ובעל גרסה, וכל הרשאה מוכרת', () {
      final spec =
          jsonDecode(specFile.readAsStringSync()) as Map<String, dynamic>;
      final known = {
        ...(spec['apiMethods'] as List).cast<String>(),
        ...(spec['undocumentedApiMethods'] as List).cast<String>(),
      };
      final permissions = (spec['permissions'] as List).cast<String>().toSet();
      final methodPermissions = (spec['methodPermissions'] as Map)
          .cast<String, dynamic>();
      final methodMinVersions = (spec['methodMinVersions'] as Map)
          .cast<String, dynamic>();
      final permissionMinVersions = (spec['permissionMinVersions'] as Map)
          .cast<String, dynamic>();

      expect(permissionMinVersions, containsPair('fs.folder_access', '0.9.97'));
      expect(
        permissionMinVersions.keys.where((p) => !permissions.contains(p)),
        isEmpty,
      );

      expect(
        methodPermissions.keys.where((m) => !known.contains(m)),
        isEmpty,
        reason: 'הרשאה ממופה ל-method שאינו ברשימת ה-methods המוכרים',
      );
      expect(
        methodMinVersions.keys.where((m) => !known.contains(m)),
        isEmpty,
        reason: 'גרסת מינימום ל-method שאינו ברשימת ה-methods המוכרים',
      );
      expect(
        methodPermissions.values.where((p) => !permissions.contains(p)),
        isEmpty,
        reason: 'method דורש הרשאה שאינה ברשימת ההרשאות התקפות',
      );
      expect(
        (spec['apiMethods'] as List).cast<String>().where(
          (m) => !methodMinVersions.containsKey(m),
        ),
        isEmpty,
        reason: 'method מתועד ללא גרסת מינימום',
      );
    });
  });
}
