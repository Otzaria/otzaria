import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

import '../../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  test('copy header preferences survive reopening the settings', () async {
    final bloc = SettingsBloc(repository: SettingsRepository());
    addTearDown(bloc.close);

    final modeChanged = bloc.stream.firstWhere(
      (state) => state.copyWithHeaders == 'path_only',
    );
    bloc.add(const UpdateCopyWithHeaders('path_only'));
    await modeChanged;

    for (final format in [
      'same_line_before_path_brackets',
      'same_line_after_path_brackets',
    ]) {
      final formatChanged = bloc.stream.firstWhere(
        (state) => state.copyHeaderFormat == format,
      );
      bloc.add(UpdateCopyHeaderFormat(format));
      await formatChanged;

      final restored = SettingsRepository().readSettings();
      expect(restored['copyWithHeaders'], 'path_only');
      expect(restored['copyHeaderFormat'], format);
    }
  });
}
