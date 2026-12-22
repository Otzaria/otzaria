import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_ui_area.dart';
import 'package:otzaria/plugins/services/context_menu_registry.dart';
import 'package:otzaria/plugins/services/plugin_installer_service.dart';
import 'package:otzaria/plugins/services/plugin_ui_area_access.dart';
import 'package:otzaria/plugins/view/widgets/plugin_ui_areas_section.dart';
import 'package:otzaria/settings/widgets/settings_card.dart';

import '../../ui_area_test_support.dart';

void main() {
  late MemoryUiAreaRepository repo;
  final access = PluginUiAreaAccess.instance;
  final full = uiAreaPlugin(
    permissions: allAreasPermissions,
    startup: allAreasStartup,
  );

  setUp(() => repo = MemoryUiAreaRepository());
  tearDown(() => access.load(MemoryUiAreaRepository()));

  Future<void> pump(
    WidgetTester tester, {
    InstalledPlugin? plugin,
    Set<String>? granted,
    double width = 600,
    int windows = 1,
  }) async {
    final bloc = PluginSystemBloc(
      repository: repo,
      installerService: PluginInstallerService(repository: repo),
    );
    addTearDown(bloc.close);
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<PluginSystemBloc>.value(
          value: bloc,
          child: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  for (var i = 0; i < windows; i++)
                    SizedBox(
                      width: width,
                      child: SettingsCard(
                        title: 'הרשאות',
                        children: [
                          PluginUiAreasSection(
                            plugin: plugin ?? full,
                            isGranted:
                                (granted ?? {...allAreasPermissions}).contains,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Finder tile(PluginUiArea area) =>
      find.byKey(ValueKey('plugin-ui-area-${area.name}'));
  SettingsSwitchTile switchOf(WidgetTester tester, PluginUiArea area) =>
      tester.widget<SettingsSwitchTile>(tile(area));

  Future<void> expand(WidgetTester tester) async {
    await tester.tap(find.text('התאמה לפי אזורים').first);
    await tester.pumpAndSettle();
  }

  testWidgets('מקופל כברירת מחדל, ונפתח לשבעה מתגים דלוקים', (tester) async {
    await pump(tester);
    expect(find.text('התאמה לפי אזורים'), findsOneWidget);
    expect(find.byType(Switch), findsNothing);

    await expand(tester);
    expect(find.byType(Switch), findsNWidgets(7));
    for (final area in PluginUiArea.values) {
      expect(switchOf(tester, area).value, isTrue);
      expect(switchOf(tester, area).enabled, isTrue);
    }
    await expand(tester);
    expect(find.byType(Switch), findsNothing);
  });

  testWidgets('מוצגים רק האזורים שרלוונטיים לתוסף', (tester) async {
    await pump(
      tester,
      plugin: uiAreaPlugin(permissions: ['reader.context_menu']),
    );
    await expand(tester);
    expect(find.byType(Switch), findsOneWidget);
    expect(tile(PluginUiArea.contextMenus), findsOneWidget);
  });

  testWidgets('תוסף בלי רכיבים אינו מציג את הסעיף', (tester) async {
    await pump(tester, plugin: uiAreaPlugin(permissions: ['app.open_url']));
    expect(find.text('התאמה לפי אזורים'), findsNothing);
  });

  testWidgets('אזור שנחסם נשאר גלוי גם אם גרסה חדשה כבר לא מצהירה עליו', (
    tester,
  ) async {
    final plugin = uiAreaPlugin(permissions: ['app.open_url']);
    await access.setAllowed(
      repo,
      plugin.pluginId,
      PluginUiArea.searchDialog,
      allowed: false,
    );
    expect(relevantPluginUiAreas(plugin), [PluginUiArea.searchDialog]);
  });

  test('רישום בזמן ריצה מוסיף את האזור', () {
    final plugin = uiAreaPlugin(id: 'runtime.only');
    expect(relevantPluginUiAreas(plugin), isEmpty);
    ContextMenuRegistry.instance.registerPayload(plugin.pluginId, {
      'id': 'm',
      'title': 'מ',
    }, instanceId: 'live');
    addTearDown(() => ContextMenuRegistry.instance.removeAll(plugin.pluginId));
    expect(relevantPluginUiAreas(plugin), [PluginUiArea.contextMenus]);
  });

  testWidgets('כיבוי נשמר, מתעדכן בכל החלונות ומופיע בכותרת', (tester) async {
    await pump(tester, windows: 2);
    await expand(tester);
    await tester.tap(tile(PluginUiArea.searchDialog));
    await tester.pumpAndSettle();

    expect(repo.blocked['test.areas'], {'searchDialog'});
    expect(
      access.allows('test.areas', PluginUiArea.searchDialog),
      isFalse,
    );
    expect(switchOf(tester, PluginUiArea.searchDialog).value, isFalse);
    expect(switchOf(tester, PluginUiArea.externalSearch).value, isTrue);
    // הכרטיס השני, שלא נגעו בו, מציג את אותו מצב.
    expect(find.text('1 מתוך 7 אזורים כבויים'), findsNWidgets(2));

    await tester.tap(tile(PluginUiArea.searchDialog));
    await tester.pumpAndSettle();
    expect(repo.blocked['test.areas'], isEmpty);
    expect(find.text('1 מתוך 7 אזורים כבויים'), findsNothing);
  });

  testWidgets('כשההגדרה הראשית כבויה הבחירות מוצגות ולא נמחקות', (
    tester,
  ) async {
    await access.setAllowed(
      repo,
      'test.areas',
      PluginUiArea.searchFields,
      allowed: false,
    );
    await pump(
      tester,
      granted: {...allAreasPermissions}..remove('app.startup_contributions'),
    );
    await expand(tester);

    expect(switchOf(tester, PluginUiArea.searchFields).enabled, isFalse);
    expect(switchOf(tester, PluginUiArea.searchFields).value, isFalse);
    expect(switchOf(tester, PluginUiArea.libraryLookup).enabled, isFalse);
    expect(switchOf(tester, PluginUiArea.libraryLookup).value, isTrue);
    expect(find.text('ההרשאה "הוספת רכיבים לתוכנה" כבויה'), findsNWidgets(4));
    // פקדים שהתוסף רושם בזמן ריצה אינם תלויים בה, ולכן נשארים בשליטה.
    expect(switchOf(tester, PluginUiArea.contextMenus).enabled, isTrue);

    await tester.tap(tile(PluginUiArea.searchFields));
    await tester.pumpAndSettle();
    expect(repo.blocked['test.areas'], {'searchFields'});
  });

  for (final width in [260.0, 360.0]) {
    testWidgets('תצוגה מצומצמת ברוחב $width בלי גלישה', (tester) async {
      await pump(tester, width: width);
      await expand(tester);
      expect(tester.takeException(), isNull);
      expect(find.byType(Switch), findsNWidgets(7));
    });
  }
}
