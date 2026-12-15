import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/models/plugin_permission_labels.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';
import 'package:otzaria/plugins/view/plugin_runtime_permission_prompt.dart';

final _plugin = InstalledPlugin(
  pluginId: 'p1',
  name: 'מחשבון',
  version: '1.0.0',
  installPath: '/tmp/p1',
  entrypointPath: 'index.html',
  enabled: true,
  pinned: false,
  manifest: PluginManifest.fromJson({
    'id': 'p1',
    'name': 'מחשבון',
    'version': '1.0.0',
    'entrypoint': 'index.html',
    'permissions': [pluginClipboardReadPermission],
  }),
  installedAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

void main() {
  Future<BuildContext> host(WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(body: Text('מקור')),
        ),
      ),
    );
    return tester.element(find.text('מקור'));
  }

  group('דיאלוג בקשת הרשאה בזמן השימוש (issue #6988)', () {
    testWidgets('בלי הקשר — אין דיאלוג, והבקשה נדחית', (tester) async {
      expect(
        await askPluginRuntimePermission(
          null,
          _plugin,
          pluginClipboardReadPermission,
        ),
        isFalse,
      );
    });

    for (final (answer, expected) in [('אשר', true), ('לא עכשיו', false)]) {
      testWidgets('"$answer" מחזיר $expected', (tester) async {
        final context = await host(tester);
        bool? result;
        final pending = askPluginRuntimePermission(
          context,
          _plugin,
          pluginClipboardReadPermission,
        ).then((value) => result = value);
        await tester.pumpAndSettle();

        expect(find.text('התוסף מחשבון מבקש הרשאה'), findsOneWidget);
        final label = getPermissionInfo(
          pluginClipboardReadPermission,
          manifest: _plugin.manifest,
        ).label;
        expect(find.textContaining('"$label"'), findsOneWidget);

        await tester.tap(find.text(answer));
        await tester.pumpAndSettle();
        await pending;
        expect(result, expected);
      });
    }

    testWidgets('סגירה בלי תשובה נחשבת "לא"', (tester) async {
      final context = await host(tester);
      bool? result;
      final pending = askPluginRuntimePermission(
        context,
        _plugin,
        pluginClipboardReadPermission,
      ).then((value) => result = value);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      await pending;
      expect(result, isFalse);
    });
  });
}
