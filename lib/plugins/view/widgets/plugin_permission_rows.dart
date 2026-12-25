import 'package:flutter/material.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/models/plugin_permission_groups.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/text/app_section_label.dart';

/// שורות ההרשאות לכרטיס הגדרות, עם כותרת לפני כל נושא. הרשאה שתלויה בהרשאה
/// אחרת מאותו נושא מוזחת תחתיה. [permissions] כבר מסודרות.
List<Widget> pluginPermissionRows(
  List<String> permissions,
  PluginManifest manifest,
  Widget Function(String permission) buildTile,
) {
  final rows = <Widget>[];
  PluginPermissionGroup? current;
  for (final permission in permissions) {
    final group = PluginPermissionGroup.of(permission);
    if (group != current) {
      current = group;
      rows.add(_PermissionGroupHeader(group));
    }
    final parent = pluginPermissionParent(permission, manifest);
    final isNested =
        permissions.contains(parent) &&
        PluginPermissionGroup.of(parent!) == group;
    final tile = buildTile(permission);
    rows.add(
      isNested
          ? Padding(
              padding: const EdgeInsetsDirectional.only(
                start: AppTokens.spaceMD,
              ),
              child: tile,
            )
          : tile,
    );
  }
  return rows;
}

class _PermissionGroupHeader extends StatelessWidget {
  final PluginPermissionGroup group;

  const _PermissionGroupHeader(this.group);

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(
      horizontal: AppTokens.spaceMD,
      vertical: AppTokens.spaceXS,
    ),
    child: AppSectionLabel(group.title),
  );
}
