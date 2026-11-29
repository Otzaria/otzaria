import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

/// אופן התצוגה במשגר; הסדר האישי עצמו נשמר בהגדרות וברישום התוספים.
enum ToolSortMode { personal, alphabetical }

ToolSortMode loadToolSortMode() {
  final saved = Settings.isInitialized
      ? Settings.getValue<String>(SettingsRepository.keyToolsSortMode)
      : null;
  return ToolSortMode.values.firstWhere(
    (mode) => mode.name == saved,
    orElse: () => ToolSortMode.personal,
  );
}

Stream<ToolSortMode> watchToolSortMode() => Settings.changes
    .where((key) => key == SettingsRepository.keyToolsSortMode)
    .map((_) => loadToolSortMode());

Future<void> saveToolSortMode(ToolSortMode mode) =>
    Settings.setValue<String>(SettingsRepository.keyToolsSortMode, mode.name);
