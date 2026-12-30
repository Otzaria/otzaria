// פתיחת לשונית "מערכת": הנתונים שנטענים אחרי הפריים הראשון (גרסאות, מצב
// הגיבוי, נתיבי הגיבוי) מעדכנים רק את השורות שמציגות אותם, ולא בונים מחדש
// את כל הלשונית.
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/widgets.dart' as widgets show debugOnRebuildDirtyWidget;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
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
import 'package:otzaria/settings/services/backup_service.dart';
import 'package:otzaria/settings/tabs/system_settings_tab.dart';
import 'package:otzaria/settings/widgets/settings_card.dart';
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
    root = await Directory.systemTemp.createTemp('system_tab_late_');
    AppPaths.debugOverrideDataRootPath(root.path);
    AppPaths.debugOverrideDocumentsRootPath(root.path);
    UserStateDatabase.instance.overridePath(p.join(root.path, 'user_state.db'));
    PluginSystemDatabase.instance.resetForTests();
    Hive.init(root.path);
    await Settings.init(cacheProvider: HiveCache());
    DataRepository.instance.library = Future.value(Library(categories: []));
    // חימום מחוץ ל-FakeAsync: האתחול העצל הראשון של הגיבוי נתקע בתוכו.
    final warmup = await BackupService.createBackup(
      includeSettings: true,
      includeBookmarks: true,
      includeHistory: true,
      includeNotes: true,
      includeWorkspaces: true,
      includeShamorZachor: true,
      includePlugins: true,
    );
    await File(warmup.path).delete();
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
    PluginSystemDatabase.instance.resetForTests();
    await UserStateDatabase.instance.flushWrites();
    UserStateDatabase.instance.close();
    await Hive.close();
    AppPaths.debugOverrideDataRootPath(null);
    AppPaths.debugOverrideDocumentsRootPath(null);
    try {
      await root.delete(recursive: true);
    } on FileSystemException {
      // Windows: קובץ מסד נתונים עדיין פתוח; תיקיית temp בלבד.
    }
  });

  testWidgets('הנתונים שנטענים אחרי הפתיחה לא בונים מחדש את כל הלשונית', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1100, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<LibraryBloc>.value(value: library),
          ],
          child: const Scaffold(body: SystemSettingsTab()),
        ),
      ),
    );

    final rebuilt = <String, int>{};
    final previous = widgets.debugOnRebuildDirtyWidget;
    widgets.debugOnRebuildDirtyWidget = (element, builtOnce) {
      final type = element.widget.runtimeType.toString();
      rebuilt[type] = (rebuilt[type] ?? 0) + 1;
    };
    addTearDown(() => widgets.debugOnRebuildDirtyWidget = previous);

    // הטעינות אמיתיות (קבצים, isolate): ממתינים להן מחוץ לזמן המדומה.
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }

    // השורות שתלויות בנתונים מתעדכנות: גרסת התוכנה ומצב הגיבוי.
    expect(find.text('1.0.0'), findsOneWidget);
    expect(
      find.textContaining('לא נמצא קובץ גיבוי במערכת'),
      findsOneWidget,
    );
    // כרטיס "עדכוני מערכת" ו"איפוס" אינם תלויים בנתונים שנטענו.
    expect(
      rebuilt['SystemSettingsTab'] ?? 0,
      0,
      reason: 'rebuilt after the first frame: $rebuilt',
    );
    expect(find.byType(SettingsCard), findsWidgets);
  });
}
