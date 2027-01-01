import 'dart:io';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_data_provider.dart';
import 'package:otzaria/tools/shamor_zachor/providers/shamor_zachor_progress_provider.dart';
import 'package:otzaria/tools/shamor_zachor/shamor_zachor_widget.dart';
import 'package:provider/provider.dart';

import '../test_helpers/memory_cache_provider.dart';

/// שמור וזכור בהתקנה חדשה, לפני שיש ספרייה: תיקיית הספרייה ריקה, ואין
/// repository ב-SqliteDataProvider.
void main() {
  late Directory emptyLibrary;

  setUp(() async {
    emptyLibrary = await Directory.systemTemp.createTemp('sz_no_library_');
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryPath,
      emptyLibrary.path,
    );
    await Settings.setValue<String>(
      SettingsRepository.keyLibraryFolderName,
      '',
    );
    await Settings.setValue<String>(SettingsRepository.keyDbEffectivePath, '');
    await SqliteDataProvider.instance.dispose();
  });

  tearDown(() async {
    await SqliteDataProvider.instance.dispose();
    if (await emptyLibrary.exists()) await emptyLibrary.delete(recursive: true);
  });

  testWidgets(
    'בלי ספרייה הכלי אומר שצריך ספרייה, ולא "שגיאה בטעינת הנתונים" (firstrun0101)',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final settingsBloc = SettingsBloc(repository: SettingsRepository())
        ..add(LoadSettings());
      addTearDown(settingsBloc.close);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<ShamorZachorDataProvider>(
              create: (_) => ShamorZachorDataProvider(
                sqliteDataProvider: SqliteDataProvider.instance,
              ),
            ),
            ChangeNotifierProvider<ShamorZachorProgressProvider>(
              create: (_) => ShamorZachorProgressProvider(),
            ),
          ],
          child: MaterialApp(
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(
                body: BlocProvider.value(
                  value: settingsBloc,
                  child: ShamorZachorWidget(onTitleChanged: (_) {}),
                ),
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(
        find.text('שגיאה בטעינת הנתונים'),
        findsNothing,
        reason: 'משתמש חדש בלי ספרייה מקבל שגיאה שאינה אומרת לו מה חסר',
      );
      expect(find.textContaining('ספרייה'), findsWidgets);
      // מצב ולא תקלה, כמו באיתור: בלי סמל השגיאה, לא במסך ולא ברשימה בצד.
      expect(find.byIcon(FluentIcons.error_circle_24_regular), findsNothing);
      expect(find.byIcon(FluentIcons.library_24_regular), findsWidgets);
    },
  );
}
