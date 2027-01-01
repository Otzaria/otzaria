import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/shortcuts/shortcut_row_tile.dart';
import 'package:otzaria/settings/tabs/shortcuts_settings_tab.dart';
import 'package:otzaria/settings/widgets/expandable_settings_tile.dart';
import 'package:otzaria/shortcuts/catalog/shortcut_catalog.dart';
import 'package:otzaria/shortcuts/view/shortcut_label.dart';
import 'package:otzaria/shortcuts/view/shortcut_recorder.dart';

class FakePluginSystemBloc
    extends MockBloc<PluginSystemEvent, PluginSystemState>
    implements PluginSystemBloc {}

InstalledPlugin testPlugin(String id, {String? name}) => InstalledPlugin(
  pluginId: id,
  name: name ?? 'תוסף $id',
  version: '1.0.0',
  installPath: '/plugins/$id',
  entrypointPath: 'index.html',
  enabled: true,
  pinned: false,
  showInTools: true,
  networkAccessGranted: false,
  manifest: PluginManifest.fromJson({
    'schemaVersion': 1,
    'id': id,
    'name': name ?? 'תוסף $id',
    'description': '',
    'version': '1.0.0',
    'author': 'tester',
    'entrypoint': 'index.html',
    'permissions': const <String>[],
    'network': {'enabled': false},
    'contributes': {
      'toolTab': {'title': id},
    },
  }),
  installedAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

/// לשונית הקיצורים לבדה, עם [settings] ומערכת תוספים מדומה.
Widget buildShortcutsTab(
  SettingsBloc settings, {
  PluginSystemState? plugins,
  SettingsLanguage language = SettingsLanguage.hebrew,
  ThemeData? theme,
}) {
  final pluginBloc = FakePluginSystemBloc();
  whenListen(
    pluginBloc,
    const Stream<PluginSystemState>.empty(),
    initialState: plugins ?? PluginSystemInitial(),
  );
  return MaterialApp(
    navigatorKey: navigatorKey,
    theme: theme,
    builder: (_, child) => Directionality(
      textDirection: language.textDirection,
      child: SettingsTextScope(language: language, child: child!),
    ),
    home: Scaffold(
      body: MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<PluginSystemBloc>.value(value: pluginBloc),
        ],
        child: const ShortcutsSettingsTab(),
      ),
    ),
  );
}

Finder shortcutRow(String id) => find.byWidgetPredicate(
  (widget) => widget is ShortcutRowTile && widget.row.id == id,
);

Finder shortcutSectionHeader(String title) => find.ancestor(
  of: find.text(title),
  matching: find.byType(ExpandableSettingsTile),
);

/// פותח או סוגר קטע לפי הכותרת שלו.
Future<void> toggleShortcutSection(WidgetTester tester, String title) async {
  final header = shortcutSectionHeader(title);
  await tester.ensureVisible(header);
  await tester.pumpAndSettle();
  await tester.tap(header);
  await tester.pumpAndSettle();
}

/// פותח את הנושא של הפעולה (אם אינו פתוח) ומביא את השורה למסך.
Future<void> showShortcutRow(WidgetTester tester, String id) async {
  if (shortcutRow(id).evaluate().isEmpty) {
    await toggleShortcutSection(tester, ShortcutCatalog.topicOf(id)!.title);
  }
  await tester.ensureVisible(shortcutRow(id));
  await tester.pumpAndSettle();
}

/// לוחץ על השורה ומתחיל להקליט בה.
Future<void> openShortcutRecorder(WidgetTester tester, String id) async {
  await showShortcutRow(tester, id);
  await tester.tap(
    find.descendant(of: shortcutRow(id), matching: find.byType(ListTile)),
  );
  await tester.pumpAndSettle();
  expect(find.byType(ShortcutRecorder), findsOneWidget);
}

/// מקיש [key] כשה-[modifiers] מוחזקים, ומשחרר את כולם.
Future<void> pressShortcut(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  List<LogicalKeyboardKey> modifiers = const [],
}) async {
  for (final modifier in modifiers) {
    await tester.sendKeyDownEvent(modifier);
  }
  await tester.sendKeyEvent(key);
  for (final modifier in modifiers.reversed) {
    await tester.sendKeyUpEvent(modifier);
  }
  await tester.pumpAndSettle();
}

/// הצירוף שמוצג בשורה, או null כשכתוב "הוסף קיצור".
String? shownShortcut(WidgetTester tester, String id) =>
    tester.widget<ShortcutRowTile>(shortcutRow(id)).row.combo;

Finder shownKeys(String id, String combo) => find.descendant(
  of: shortcutRow(id),
  matching: find.text(shortcutLabel(combo)),
);

Future<void> drainSnack(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 8));
  await tester.pumpAndSettle();
}
