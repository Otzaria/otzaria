import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/shortcuts/shortcut_change.dart';
import 'package:otzaria/shortcuts/stored_shortcut.dart';

/// שומר את [combo] ל-[key] כמו שהתוכנה שומרת, בלי לעבור דרך ה-bloc: שינוי
/// שהגיע ממקום אחר.
Future<void> storeShortcut(String key, String combo) => Settings.setAll({
  for (final storageKey in StoredShortcut.storageKeysOf(key)) storageKey: null,
  key: combo,
  StoredShortcut.centralKey: {
    ...?Settings.getValue<Map<dynamic, dynamic>>(StoredShortcut.centralKey),
    key: combo,
  }.cast<String, String>(),
});

/// [SettingsBloc] אמיתי שזוכר מה נשלח אליו ומה נשמר.
class RecordingSettingsBloc extends SettingsBloc {
  RecordingSettingsBloc({String? languageCode})
    : super(repository: SettingsRepository()) {
    if (languageCode != null) {
      // ignore: invalid_use_of_visible_for_testing_member
      emit(state.copyWith(settingsLanguageCode: languageCode));
    }
  }

  final dispatched = <SettingsEvent>[];
  final saved = <ShortcutChange>[];

  /// מה שנשמר, לפי הסדר: הצירוף החדש של כל פעולה.
  List<Map<String, StoredShortcut>> get savedValues => [
    for (final change in saved) change.after,
  ];

  @override
  void add(SettingsEvent event) {
    dispatched.add(event);
    if (event is ChangeShortcuts) {
      event.saved.then((change) {
        if (change != null) saved.add(change);
      }, onError: (_) {});
    }
    super.add(event);
  }
}
