import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/search/settings_search_index.g.dart';
import 'package:otzaria/settings/services/backup_service.dart';
import 'package:otzaria/settings/tabs/design_settings_tab.dart';
import 'package:otzaria/settings/tabs/system_settings_tab.dart';
import 'package:otzaria/settings/view/settings_screen.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;

class _SettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _LibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

void main() {
  late Directory root;
  late SettingsBloc settings;
  late _LibraryBloc library;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('settings_language_tab_');
    AppPaths.debugOverrideDataRootPath(root.path);
    AppPaths.debugOverrideDocumentsRootPath(root.path);
    UserStateDatabase.instance.overridePath(p.join(root.path, 'user_state.db'));
    PluginSystemDatabase.instance.resetForTests();
    Hive.init(root.path);
    await Settings.init(cacheProvider: HiveCache());
    DataRepository.instance.library = Future.value(Library(categories: []));
    final backup = await BackupService.createBackup(
      includeSettings: true,
      includeBookmarks: true,
      includeHistory: true,
      includeNotes: true,
      includeWorkspaces: true,
      includeShamorZachor: true,
      includePlugins: true,
    );
    await File(backup.path).delete();
    PackageInfo.setMockInitialValues(
      appName: 'Otzaria',
      packageName: 'org.otzaria',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    settings = _SettingsBloc();
    library = _LibraryBloc();
    whenListen(
      settings,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial().copyWith(
        settingsLanguageCode: 'he',
      ),
    );
    whenListen(
      library,
      const Stream<LibraryState>.empty(),
      initialState: const LibraryState(),
    );
  });

  tearDown(() async {
    await settings.close();
    await library.close();
    await AttachedLibraryRegistry.instance.reset();
    PluginSystemDatabase.instance.resetForTests();
    await UserStateDatabase.instance.flushWrites();
    UserStateDatabase.instance.close();
    await Hive.close();
    AppPaths.debugOverrideDataRootPath(null);
    AppPaths.debugOverrideDocumentsRootPath(null);
    await root.delete(recursive: true);
  });

  Future<void> pumpTab(WidgetTester tester, Widget tab) async {
    await tester.binding.setSurfaceSize(const Size(1100, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<LibraryBloc>.value(value: library),
          ],
          child: Scaffold(body: tab),
        ),
      ),
    );
    await tester.pump();
  }

  Finder languageCard(String cardId) => find.byWidgetPredicate(
    (widget) => widget is SettingsCard && widget.cardId == cardId,
  );

  test('חיפוש "שפת ההגדרות" מפנה ללשונית מערכת (issue #7049)', () {
    final entry = kGeneratedSettingsSearchEntries.singleWhere(
      (entry) => entry.title == 'שפת ההגדרות',
    );
    expect(entry.tab, SettingsTab.system);
    expect(entry.cardId, 'system.language');
    expect(entry.matchScore('שפה'), greaterThan(0));
  });

  testWidgets('כרטיס שפת ההגדרות בלשונית מערכת ולא במראה (issue #7049)', (
    tester,
  ) async {
    await pumpTab(tester, const SystemSettingsTab());
    expect(languageCard('system.language'), findsOneWidget);
    expect(
      find.descendant(
        of: languageCard('system.language'),
        matching: find.text('שפת ההגדרות'),
      ),
      findsWidgets,
    );

    await pumpTab(tester, const DesignSettingsTab());
    expect(languageCard('design.language'), findsNothing);
    expect(find.text('שפת ההגדרות'), findsNothing);
  });
}
