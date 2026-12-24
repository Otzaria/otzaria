import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/plugin_permission_groups.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';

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
}
