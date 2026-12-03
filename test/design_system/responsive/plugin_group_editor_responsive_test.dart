// Responsive: עורך קבוצת התוספים ורשת הקוביות שלו. "שמור" נשאר גלוי, הקובייה
// האחרונה נגישה בגלילה, והדיאלוג בתוך החלון גם בשמות ארוכים ובהגדלת טקסט.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_group.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/view/plugin_group_dialog.dart';
import 'package:otzaria/widgets/dialogs/dialogs_exports.dart';

import 'responsive_harness.dart';

InstalledPlugin _plugin(int i, String title) => InstalledPlugin(
  pluginId: 'p$i',
  name: title,
  version: '1.0.0',
  installPath: '/plugins/p$i',
  entrypointPath: 'index.html',
  enabled: i != 3,
  pinned: false,
  showInTools: i != 5,
  installedAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  manifest: PluginManifest(
    schemaVersion: 1,
    id: 'p$i',
    name: title,
    version: '1.0.0',
    description: '',
    author: '',
    homepage: '',
    entrypoint: 'index.html',
    minAppVersion: '1.0.0',
    sdkVersion: '1.0.0',
    permissions: const [],
    networkEnabled: false,
    networkAllowlist: const [],
    toolTabTitle: title,
    toolTabOrder: 900,
    defaultPinned: false,
    publishedDataTypes: const [],
  ),
);

final _plugins = [
  for (var i = 0; i < 12; i++)
    _plugin(
      i,
      i.isEven ? 'חזרות $i' : 'תוסף ללימוד וחזרה עם שם ארוך במיוחד מספר $i',
    ),
];

void main() {
  testResponsive(
    'עורך קבוצת תוספים, 12 קוביות',
    build: (context) => Center(
      child: TextButton(
        onPressed: () => showDialogUntilTornDown<void>(
          context: context,
          builder: (_) => PluginGroupEditor(
            plugins: _plugins,
            groups: [
              PluginGroup(id: 'g', name: 'עיון', pluginIds: const ['p7']),
            ],
            initialPluginIds: const ['p0', 'p1'],
            onSave: (_, _) async {},
          ),
        ),
        child: const Text('פתח'),
      ),
    ),
    act: (tester, run) async {
      await tester.tap(find.text('פתח'));
      await tester.pumpAndSettle();
    },
    verify: (tester, run) async {
      expectInsideViewport(tester, run, find.byType(Dialog), name: 'הדיאלוג');
      expectVisible(tester, run, find.text('שמור'), name: 'כפתור "שמור"');
      expectVisible(tester, run, find.text('ביטול'), name: 'כפתור "ביטול"');
      final lastTile = find.byKey(const ValueKey('group-member-p11'));
      await expectReachable(
        tester,
        run,
        lastTile,
        name: 'הקובייה האחרונה',
        scrollable: find
            .descendant(
              of: find.byType(GridView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      if (run.viewport.touch) {
        expectTapTarget(tester, run, lastTile, name: 'קובייה');
      }
    },
  );
}
