import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

import '../../helpers/memory_settings_cache.dart';

/// #5853: ההגדרה "שחזר את כל החלונות בהפעלה" הוסרה — כל החלונות משוחזרים
/// תמיד. ההגדרות לא כותבות עוד את המפתח ולא טוענות אותו, וערך שנשמר אצל
/// משתמש מגרסה קודמת פשוט אינו נקרא.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const removedKey = 'key-restore-all-windows';

  late MemorySettingsCache cache;

  setUp(() async {
    cache = MemorySettingsCache();
    await Settings.init(cacheProvider: cache);
  });

  test('התקנה חדשה אינה כותבת את מפתח ההגדרה שהוסרה', () async {
    final settings = await SettingsRepository().loadSettings();

    expect(cache.containsKey(removedKey), isFalse);
    expect(settings, isNot(contains('restoreAllWindows')));
    expect(SettingsRepository.allKeys, isNot(contains(removedKey)));
  });

  test('ערך ישן שנשמר אינו נטען למפת ההגדרות', () async {
    await Settings.setValue<bool>(removedKey, false);

    final settings = await SettingsRepository().loadSettings();

    expect(settings, isNot(contains('restoreAllWindows')));
  });
}
