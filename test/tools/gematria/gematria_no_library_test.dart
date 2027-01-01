import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tools/gematria/gematria_search_screen.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../test_helpers/stub_settings_bloc.dart';

/// גימטריה בהתקנה חדשה, לפני שיש ספרייה: תיקיית הספרייה ריקה.
void main() {
  late Directory emptyLibrary;
  late StubSettingsBloc bloc;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    emptyLibrary = Directory.systemTemp.createTempSync('gematria-no-library');
    await Settings.setValue(
      SettingsRepository.keyLibraryPath,
      emptyLibrary.path,
    );
    await Settings.setValue(SettingsRepository.keyLibraryFolderName, '');
    await Settings.setValue(SettingsRepository.keyDbEffectivePath, '');
    await SqliteDataProvider.instance.dispose();
    bloc = StubSettingsBloc();
  });

  tearDown(() async {
    await bloc.close();
    await SqliteDataProvider.instance.dispose();
    emptyLibrary.deleteSync(recursive: true);
  });

  testWidgets(
    'בלי ספרייה גימטריה אומרת שאין ספרייה, ולא "לא נמצאו תוצאות" (firstrun0101)',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider<SettingsBloc>.value(
            value: bloc,
            child: const Scaffold(body: GematriaSearchScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '26');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      for (var frame = 0; frame < 10; frame++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }

      expect(
        find.textContaining('לא נמצאו תוצאות'),
        findsNothing,
        reason: 'בלי ספרייה אין במה לחפש; "לא נמצאו תוצאות" אומר שאין פסוק כזה',
      );
      expect(find.textContaining('ספרייה'), findsWidgets);
    },
  );
}
