import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

/// אחסון מצב ההסכמה.
abstract interface class SearchFeedbackConsentPersistence {
  String? readState();
  int? readVersion();
  Future<void> write(String state, int version);
}

/// אחסון ההסכמה בהגדרות האפליקציה.
class SettingsSearchFeedbackConsentPersistence
    implements SearchFeedbackConsentPersistence {
  const SettingsSearchFeedbackConsentPersistence();

  @override
  String? readState() =>
      Settings.getValue<String>(SettingsRepository.keySearchFeedbackConsent);

  @override
  int? readVersion() => Settings.getValue<int>(
    SettingsRepository.keySearchFeedbackConsentVersion,
  );

  @override
  Future<void> write(String state, int version) async {
    await Settings.setValue<String>(
      SettingsRepository.keySearchFeedbackConsent,
      state,
    );
    await Settings.setValue<int>(
      SettingsRepository.keySearchFeedbackConsentVersion,
      version,
    );
  }
}
