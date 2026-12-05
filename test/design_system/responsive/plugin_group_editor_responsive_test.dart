// Responsive: עורך קבוצת התוספים ורשת הקוביות שלו. "שמור" נשאר גלוי, הקובייה
// האחרונה נגישה בגלילה ושמה מוצג במלואו, גם בחלון נמוך, בהגדלת טקסט ועם מקלדת.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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

Widget _build(BuildContext context) => Center(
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
);

Future<void> _open(WidgetTester tester, ResponsiveRun run) async {
  await tester.tap(find.text('פתח'));
  await tester.pumpAndSettle();
}

/// שם הקובייה מוצג בגובה מלא ובלי חיתוך, ולא רק שהקובייה עצמה נגישה.
void _expectFullTitle(WidgetTester tester, ResponsiveRun run, Finder tile) {
  final title = find.descendant(of: tile, matching: find.byType(RichText));
  final paragraph = tester.renderObject<RenderParagraph>(title.first);
  final lineHeight = paragraph.getFullHeightForCaret(
    const TextPosition(offset: 0),
  );
  if (paragraph.didExceedMaxLines || paragraph.size.height < lineHeight) {
    run.add(
      ResponsiveIssue(
        'clipped-text',
        'שם הקובייה לא מוצג במלואו (גובה ${paragraph.size.height})',
      ),
    );
  }
}

Future<void> _verify(WidgetTester tester, ResponsiveRun run) async {
  // עם מקלדת משטח הדיאלוג המשותף נמשך מתחתיה; כאן נבדק התוכן שמעליה.
  if (tester.view.viewInsets.bottom == 0) {
    expectInsideViewport(tester, run, find.byType(Dialog), name: 'הדיאלוג');
  }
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
          of: find.byType(CustomScrollView),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
  _expectFullTitle(tester, run, lastTile);
  if (run.viewport.touch) {
    expectTapTarget(tester, run, lastTile, name: 'קובייה');
  }
}

void main() {
  testResponsive(
    'עורך קבוצת תוספים, 12 קוביות',
    build: _build,
    act: _open,
    verify: _verify,
  );

  // החלון הנמוך הנתמך בשולחן העבודה, עם הגדלת טקסט.
  testResponsive(
    'עורך קבוצת תוספים, חלון נמוך',
    build: _build,
    act: _open,
    verify: _verify,
    viewports: const [
      ResponsiveViewport(420, 400, textScale: 1.3),
      ResponsiveViewport(420, 400, textScale: 2.0),
      ResponsiveViewport(1280, 400, textScale: 1.3),
    ],
  );

  // טלפון עם מקלדת פתוחה והחיפוש ממוקד.
  testResponsive(
    'עורך קבוצת תוספים, מקלדת פתוחה',
    build: _build,
    act: (tester, run) async {
      await _open(tester, run);
      await tester.tap(find.byKey(const ValueKey('plugin-group-search')));
      await tester.pumpAndSettle();
    },
    verify: _verify,
    keyboardHeight: 320,
    viewports: const [
      ResponsiveViewport(360, 720, touch: true),
      ResponsiveViewport(360, 720, touch: true, textScale: 1.3),
    ],
  );
}
