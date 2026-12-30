import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/models/plugin_permission_groups.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';

PluginManifest _manifest(
  List<String> permissions, {
  Map<String, dynamic>? startup,
}) => PluginManifest.fromJson({
  'schemaVersion': 1,
  'id': 'test.groups',
  'name': 'Test',
  'version': '1.0.0',
  'entrypoint': 'index.html',
  'permissions': permissions,
  'contributes': {'startup': ?startup},
});

const _startup = {
  'activationEvents': ['app.startup'],
};

void main() {
  test('כל הרשאה תקפה שייכת לנושא אחד בדיוק', () {
    final grouped = [
      for (final group in PluginPermissionGroup.values) ...group.permissions,
    ];
    expect(grouped.toSet().length, grouped.length);
    expect(grouped.toSet(), {
      ...pluginValidPermissions,
      pluginNewTabPagePermission,
    });
  });

  test('סדר ההצגה אינו תלוי בסדר שבמניפסט (issue #8178)', () {
    final expected = orderedPluginPermissions(pluginValidPermissions);
    expect(orderedPluginPermissions(pluginValidPermissions.reversed), expected);
    expect(
      orderedPluginPermissions([...pluginValidPermissions]..shuffle()),
      expected,
    );
  });

  test('רכיבים ורקע לפני השאר, והרשאות לא מוכרות בסוף', () {
    expect(
      orderedPluginPermissions(const [
        'zzz.unknown',
        'notes.read',
        pluginBackgroundKeepAlivePermission,
        'aaa.unknown',
        'search.dialog',
        pluginRunOnStartupPermission,
        pluginStartupContributionsPermission,
      ]),
      const [
        pluginStartupContributionsPermission,
        'search.dialog',
        pluginRunOnStartupPermission,
        pluginBackgroundKeepAlivePermission,
        'notes.read',
        'aaa.unknown',
        'zzz.unknown',
      ],
    );
  });

  group('תלות בין הרשאות', () {
    test('הרשאות שפועלות רק דרך המניפסט תלויות ברכיבי הפתיחה', () {
      final manifest = _manifest(pluginValidPermissions, startup: _startup);
      for (final permission in [
        'search.dialog',
        pluginSearchFieldActionsPermission,
        pluginLibraryBooksProvidePermission,
        pluginRunOnStartupPermission,
      ]) {
        expect(
          pluginPermissionParent(permission, manifest),
          pluginStartupContributionsPermission,
          reason: permission,
        );
      }
    });

    test('הרשאות שפועלות גם בזמן ריצה אינן תלויות', () {
      final manifest = _manifest(pluginValidPermissions, startup: _startup);
      for (final permission in [
        'reader.toolbar',
        'reader.context_menu',
        'app.shortcuts',
        'published_data.write',
      ]) {
        expect(pluginPermissionParent(permission, manifest), isNull);
      }
    });

    test('הפעלה ברקע של תוסף מדור קודם אינה תלויה בדבר', () {
      final manifest = _manifest(pluginValidPermissions);
      expect(
        pluginPermissionParent(pluginRunOnStartupPermission, manifest),
        isNull,
      );
    });

    test('הרשאה שהתוסף לא ביקש אינה נועלת', () {
      expect(
        pluginPermissionParent('search.dialog', _manifest(['search.dialog'])),
        isNull,
      );
    });

    test('בשרשרת מוחזרת ההרשאה שצריך לאשר ראשונה', () {
      final manifest = _manifest(pluginValidPermissions, startup: _startup);
      String? missing(Set<String> granted) => missingPluginPermissionParent(
        pluginBackgroundKeepAlivePermission,
        manifest,
        granted.contains,
      );
      expect(missing({}), pluginStartupContributionsPermission);
      expect(
        missing({pluginRunOnStartupPermission}),
        pluginStartupContributionsPermission,
      );
      expect(
        missing({pluginStartupContributionsPermission}),
        pluginRunOnStartupPermission,
      );
      expect(
        missing({
          pluginStartupContributionsPermission,
          pluginRunOnStartupPermission,
        }),
        isNull,
      );
    });
  });
}
