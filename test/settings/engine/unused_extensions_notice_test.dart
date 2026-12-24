import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/services/plugin_settings_access_policy.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/l10n/settings_language.dart';
import 'package:otzaria/settings/search/settings_search_index.dart';

import '../../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  test('ההודעה פעילה כברירת מחדל, והכיבוי נשמר ונטען', () async {
    await Settings.setValue('settings_initialized', true);
    final repository = SettingsRepository();
    expect(SettingsState.initial().unusedExtensionsNotice, isTrue);
    expect(repository.readSettings()['unusedExtensionsNotice'], isTrue);
    final bloc = SettingsBloc(
      repository: repository,
      initialSettings: await repository.loadSettings(),
      ensureFontLoaded: (_) async {},
    );
    addTearDown(bloc.close);
    final off = bloc.stream.firstWhere((s) => !s.unusedExtensionsNotice);
    bloc.add(const UpdateUnusedExtensionsNotice(false));
    await off;
    expect(repository.readSettings()['unusedExtensionsNotice'], isFalse);
    expect(
      const UpdateUnusedExtensionsNotice(true),
      isNot(const UpdateUnusedExtensionsNotice(false)),
    );
  });

  test('נתוני השימוש אינם זמינים לתוספים', () {
    expect(
      PluginSettingsAccessPolicy.isReadable(SettingsRepository.keyPluginUsage),
      isFalse,
    );
  });

  test('המתג נמצא בחיפוש בעברית ובאנגלית', () {
    expect(
      SettingsSearchIndex.search('לא בשימוש').map((entry) => entry.id),
      contains('tools.management.unused_notice'),
    );
    expect(
      SettingsSearchIndex.search(
        'unused extensions',
        language: SettingsLanguage.english,
      ).map((entry) => entry.id),
      contains('tools.management.unused_notice'),
    );
  });
}
