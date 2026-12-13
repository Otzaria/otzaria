import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/l10n/settings_language.dart';
import 'package:otzaria/settings/search/settings_search_index.dart';
import 'package:otzaria/settings/services/backup_service.dart';

import '../../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  test('ברירת המחדל כבויה במצב, בקריאה ובאתחול אחסון (#6182)', () async {
    final repository = SettingsRepository();
    expect(SettingsState.initial().openBooksInNewTab, isFalse);
    expect(repository.readSettings()['openBooksInNewTab'], isFalse);
    expect((await repository.loadSettings())['openBooksInNewTab'], isFalse);
    expect(
      Settings.getValue<bool>(SettingsRepository.keyOpenBooksInNewTab),
      isFalse,
    );
  });

  test('העדפה נשמרת, נטענת מיד וניתנת לכיבוי דרך הבלוק (#6182)', () async {
    await Settings.setValue('settings_initialized', true);
    final repository = SettingsRepository();
    await repository.updateOpenBooksInNewTab(true);
    final bloc = SettingsBloc(
      repository: repository,
      initialSettings: await repository.loadSettings(),
      ensureFontLoaded: (_) async {},
    );
    addTearDown(bloc.close);
    expect(bloc.state.openBooksInNewTab, isTrue);
    expect(bloc.state.copyWith(openBooksInNewTab: false), isNot(bloc.state));
    final changed = bloc.stream.firstWhere((state) => !state.openBooksInNewTab);
    bloc.add(const UpdateOpenBooksInNewTab(false));
    await changed;
    expect(repository.readSettings()['openBooksInNewTab'], isFalse);
    expect(
      const UpdateOpenBooksInNewTab(true),
      isNot(const UpdateOpenBooksInNewTab(false)),
    );
  });

  test('העדפה שמגיעה מחלון אחר והסרה שלה מסנכרנות את הבלוק (#6182)', () async {
    final repository = SettingsRepository();
    final bloc = SettingsBloc(
      repository: repository,
      initialSettings: repository.readSettings(),
      ensureFontLoaded: (_) async {},
    );
    addTearDown(bloc.close);
    final enabled = bloc.stream.firstWhere((state) => state.openBooksInNewTab);
    await repository.updateOpenBooksInNewTab(true);
    bloc.add(
      const ExternalSettingChanged(SettingsRepository.keyOpenBooksInNewTab),
    );
    await enabled;
    final cleared = bloc.stream.firstWhere((state) => !state.openBooksInNewTab);
    await Settings.setValue<bool?>(
      SettingsRepository.keyOpenBooksInNewTab,
      null,
    );
    bloc.add(
      const ExternalSettingChanged(SettingsRepository.keyOpenBooksInNewTab),
    );
    await cleared;
  });

  test('מסלול הגיבוי ללא Hive כולל את ההעדפה ושומר את ערכה (#6182)', () async {
    final key = SettingsRepository.keyOpenBooksInNewTab;
    await SettingsRepository().updateOpenBooksInNewTab(true);
    final backup = BackupService.backupSettingsFromKeys(
      BackupService.fallbackSettingsKeys,
    );
    expect(backup[key], isTrue);
    final restored = jsonDecode(jsonEncode(backup)) as Map<String, dynamic>;
    await Settings.clearCache();
    await Settings.setValue(key, restored[key]);
    expect(SettingsRepository().readSettings()['openBooksInNewTab'], isTrue);
  });

  test('ההעדפה נמצאת בחיפוש עברי ובאנגלית (#6182)', () {
    for (final query in ['כרטיסייה חדשה', 'עותק', 'מקומות נפרדים']) {
      expect(
        SettingsSearchIndex.search(query).map((entry) => entry.id),
        contains('design.display.open_books_in_new_tab'),
      );
    }
    expect(
      SettingsSearchIndex.search(
        'new tab',
        language: SettingsLanguage.english,
      ).map((entry) => entry.id),
      contains('design.display.open_books_in_new_tab'),
    );
  });
}
