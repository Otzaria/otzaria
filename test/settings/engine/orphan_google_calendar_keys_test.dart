import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

import '../../helpers/memory_settings_cache.dart';

/// מזהה הלקוח והסוד של יומן Google לא נקראו מעולם מקוד (ההזדהות משתמשת
/// במזהה קבוע ובאסימון השמור ב-credentials-json). אסור שההגדרות ימשיכו
/// לכתוב אותם לדיסק בהתקנה חדשה או לטעון אותם למפת ההגדרות.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const orphanKeys = [
    'key-google-calendar-client-id',
    'key-google-calendar-client-secret',
  ];

  late MemorySettingsCache cache;

  setUp(() async {
    cache = MemorySettingsCache();
    await Settings.init(cacheProvider: cache);
  });

  test('התקנה חדשה אינה כותבת את מפתחות היומן היתומים', () async {
    final settings = await SettingsRepository().loadSettings();

    for (final key in orphanKeys) {
      expect(cache.containsKey(key), isFalse, reason: key);
    }
    expect(settings, isNot(contains('googleCalendarClientId')));
    expect(settings, isNot(contains('googleCalendarClientSecret')));
    expect(SettingsRepository.allKeys, isNot(contains(orphanKeys[0])));
    expect(SettingsRepository.allKeys, isNot(contains(orphanKeys[1])));
  });

  test('שאר הגדרות יומן Google נשארות', () async {
    final settings = await SettingsRepository().loadSettings();

    expect(
      cache.containsKey(SettingsRepository.keyGoogleCalendarCredentialsJson),
      isTrue,
    );
    expect(settings['googleCalendarEnabled'], isFalse);
    expect(settings['googleCalendarSelectedIds'], 'primary');
    expect(settings['googleCalendarCredentialsJson'], '');
    expect(settings['googleCalendarSyncPastDays'], 60);
  });
}
