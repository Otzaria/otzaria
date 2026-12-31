import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/services/plugin_unsaved_changes_registry.dart';
import 'package:otzaria/plugins/view/plugin_actions.dart';
import 'package:otzaria/plugins/view/plugin_settings_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/tabs/utils/confirm_close_tabs.dart';

import '../../test_helpers/memory_cache_provider.dart';

/// #7883 אפשרות א': השבתה או מחיקה של תוסף סוגרות את הכרטיסיות שלו בחלון
/// שבו נעשתה הפעולה. אם יש בהן שינויים שלא נשמרו — הדיאלוג הרגיל לפני שהאירוע
/// נשלח, וביטול משאיר הכול כמו שהיה.

class _RecordingPluginSystemBloc
    extends Bloc<PluginSystemEvent, PluginSystemState>
    implements PluginSystemBloc {
  final recorded = <PluginSystemEvent>[];

  _RecordingPluginSystemBloc() : super(PluginSystemInitial()) {
    on<PluginSystemEvent>((event, _) => recorded.add(event));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeTabsRepository implements TabsRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isMethod) {
      final name = invocation.memberName.toString();
      if (name.contains('save') ||
          name.contains('remap') ||
          name.contains('flush')) {
        return Future<void>.value();
      }
      if (name.contains('loadTabs')) return <OpenedTab>[];
      if (name.contains('loadCurrentTabIndex')) return 0;
    }
    return null;
  }
}

const _pluginId = 'test.plugin';

InstalledPlugin _plugin() => InstalledPlugin(
  pluginId: _pluginId,
  name: 'תוסף בדיקה',
  version: '1.0.0',
  installPath: '/tmp/test.plugin',
  entrypointPath: 'index.html',
  enabled: true,
  pinned: false,
  installedAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  manifest: PluginManifest.fromJson({
    'schemaVersion': 1,
    'id': _pluginId,
    'name': 'תוסף בדיקה',
    'version': '1.0.0',
    'entrypoint': 'index.html',
  }),
);

enum _Action { disable, delete }

enum _Edit { none, cancel, confirm }

enum _Layout { single, split, background }

void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  for (final action in _Action.values) {
    for (final edit in _Edit.values) {
      for (final layout in _Layout.values) {
        testWidgets('${action.name} × ${edit.name} × ${layout.name}', (
          tester,
        ) async {
          final pluginTab = ToolTab(
            toolId: _pluginId,
            title: 'תוסף בדיקה',
            instanceId: 'inst-1',
          );
          final book = TextBookTab(book: TextBook(title: 'ברכות'), index: 0);
          final other = ToolTab(toolId: 'builtin.calendar', title: 'לוח שנה');
          final tabs = switch (layout) {
            _Layout.single => <OpenedTab>[pluginTab],
            _Layout.split => <OpenedTab>[
              CombinedTab(rightTab: book, leftTab: pluginTab),
            ],
            _Layout.background => <OpenedTab>[pluginTab, other],
          };
          final initialTabs = List<OpenedTab>.of(tabs);

          final registry = PluginUnsavedChangesRegistry.instance;
          final key = (pluginId: _pluginId, instanceId: 'inst-1');
          if (edit != _Edit.none) {
            registry.set(key, hasChanges: true, message: 'הטיוטה תאבד');
          }
          addTearDown(() => registry.removeInstance(key));

          final plugins = _RecordingPluginSystemBloc();
          addTearDown(plugins.close);
          final tabsBloc = TabsBloc(
            repository: _FakeTabsRepository(),
            disposeDelay: Duration.zero,
          );
          addTearDown(tabsBloc.close);
          tabsBloc.add(
            ReplaceAllTabs(tabs, layout == _Layout.background ? 1 : 0),
          );

          await tester.pumpWidget(
            MultiBlocProvider(
              providers: [
                BlocProvider<PluginSystemBloc>.value(value: plugins),
                BlocProvider<TabsBloc>.value(value: tabsBloc),
              ],
              child: MaterialApp(
                locale: const Locale('he', 'IL'),
                supportedLocales: const [Locale('he', 'IL')],
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                home: Scaffold(
                  body: Builder(
                    builder: (context) => TextButton(
                      onPressed: () => action == _Action.disable
                          ? togglePluginEnabled(context, _plugin())
                          : showDeletePluginsDialog(context, [_plugin()]),
                      child: const Text('הפעל פעולה'),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();

          await tester.tap(find.text('הפעל פעולה'));
          await tester.pumpAndSettle();
          if (action == _Action.delete) {
            await tester.tap(find.text('מחק'));
            await tester.pumpAndSettle();
          }

          if (edit == _Edit.none) {
            expect(find.text(unsavedChangesDialogTitle), findsNothing);
          } else {
            // הדיאלוג מופיע לפני שהאירוע נשלח.
            expect(find.text(unsavedChangesDialogTitle), findsOneWidget);
            expect(find.textContaining('הטיוטה תאבד'), findsOneWidget);
            expect(plugins.recorded, isEmpty);
            await tester.tap(
              find.text(
                edit == _Edit.cancel ? 'ביטול' : unsavedChangesCloseAnyway,
              ),
            );
            await tester.pumpAndSettle();
          }

          if (edit == _Edit.cancel) {
            // ביטול: תוסף, כרטיסייה ושינויים — כמו שהיו.
            expect(plugins.recorded, isEmpty);
            expect(tabsBloc.state.tabs, initialTabs);
            expect(registry.hasUnsavedChanges(key), isTrue);
            return;
          }

          expect(plugins.recorded, hasLength(1));
          expect(
            plugins.recorded.single,
            action == _Action.disable
                ? isA<DisablePluginRequested>()
                : isA<UninstallPluginsRequested>(),
          );
          final remaining = tabsBloc.state.tabs.expand(leafPanes).toList();
          expect(
            remaining.whereType<ToolTab>().where((t) => t.toolId == _pluginId),
            isEmpty,
          );
          switch (layout) {
            case _Layout.single:
              expect(tabsBloc.state.tabs, isEmpty);
            case _Layout.split:
              expect(tabsBloc.state.tabs, [same(book)]);
            case _Layout.background:
              expect(tabsBloc.state.tabs, [same(other)]);
          }
        });
      }
    }
  }
}
