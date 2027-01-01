import 'package:otzaria/shortcuts/shortcut_preferences.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';

import '../../helpers/memory_settings_cache.dart';

/// ניקוי קיצורים שהמקש שלהם אינו מוכר. קיצור שהוקלט בפריסה לא-לטינית לפני
/// שההקלטה נורמלה נשמר עם התו המקומי (`ctrl+shift+כ`) ולעולם לא נתפס —
/// מחיקתו מחזירה את הפעולה לקיצור ברירת המחדל שעובד.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const newSearchKey = 'key-shortcut-open-new-search';
  const closeTabKey = 'key-shortcut-close-tab';

  late MemorySettingsCache cache;
  late SettingsRepository repository;

  setUp(() async {
    // ברירות המחדל תלויות פלטפורמה — מקבעים כדי שהבדיקה לא תשתנה לפי המארח.
    ShortcutHelper.isMacForTesting = false;
    addTearDown(() => ShortcutHelper.isMacForTesting = null);
    cache = MemorySettingsCache();
    await Settings.init(cacheProvider: cache);
    repository = SettingsRepository();
  });

  Future<void> storeShortcut(String key, String value) async {
    await cache.setString(key, value);
    final stored = Map<String, String>.from(
      (cache.getValue<Map<dynamic, dynamic>>('shortcuts') ??
              <dynamic, dynamic>{})
          .cast<String, String>(),
    );
    stored[key] = value;
    await cache.setObject('shortcuts', stored);
  }

  Map<String, String> storedMap() => Map<String, String>.from(
    ShortcutPreferences.value('shortcuts') as Map? ?? {},
  );

  group('removeUnrecognizedShortcuts', () {
    test('מוחק קיצור עם תו עברי ומחזיר את ברירת המחדל', () async {
      await storeShortcut(newSearchKey, 'ctrl+shift+כ');

      await repository.removeUnrecognizedShortcuts();

      expect(ShortcutPreferences.value(newSearchKey), isNull);
      expect(storedMap(), isNot(contains(newSearchKey)));

      final shortcuts = repository.readShortcuts();
      expect(shortcuts[newSearchKey], 'ctrl+shift+f');
      expect(ShortcutValidator.getShortcutValue(newSearchKey), 'ctrl+shift+f');
    });

    test('מוחק קיצור שנשמר בלי מקש ראשי כלל', () async {
      await storeShortcut(newSearchKey, 'ctrl+shift+');

      await repository.removeUnrecognizedShortcuts();

      expect(ShortcutPreferences.value(newSearchKey), isNull);
      expect(repository.readShortcuts()[newSearchKey], 'ctrl+shift+f');
    });

    test('אינו נוגע בקיצור מותאם אישית תקין', () async {
      await storeShortcut(newSearchKey, 'ctrl+shift+d');

      await repository.removeUnrecognizedShortcuts();

      expect(ShortcutPreferences.value(newSearchKey), 'ctrl+shift+d');
      expect(storedMap()[newSearchKey], 'ctrl+shift+d');
      expect(repository.readShortcuts()[newSearchKey], 'ctrl+shift+d');
    });

    test('אינו נוגע בקיצורים שאינם אות (F11, Alt+חץ, Ctrl+פסיק)', () async {
      await storeShortcut(newSearchKey, 'f11');
      await storeShortcut(closeTabKey, 'alt+arrowup');
      await storeShortcut('key-shortcut-open-settings', 'ctrl+comma');

      await repository.removeUnrecognizedShortcuts();

      final shortcuts = repository.readShortcuts();
      expect(shortcuts[newSearchKey], 'f11');
      expect(shortcuts[closeTabKey], 'alt+arrowup');
      expect(shortcuts['key-shortcut-open-settings'], 'ctrl+comma');
    });

    test('אינו מוחק קיצור ריק (פעולה שהמשתמש השאיר בלי קיצור)', () async {
      await storeShortcut(ShortcutValidator.openAdvancedSearchKey, '');

      await repository.removeUnrecognizedShortcuts();

      expect(
        repository.readShortcuts()[ShortcutValidator.openAdvancedSearchKey],
        '',
      );
    });

    test('מוחק את השבורים בלבד כששמורים גם תקינים וגם שבורים', () async {
      await storeShortcut(newSearchKey, 'ctrl+shift+כ');
      await storeShortcut(closeTabKey, 'ctrl+shift+d');
      await storeShortcut('key-shortcut-open-history', 'alt+ש');

      await repository.removeUnrecognizedShortcuts();

      expect(storedMap().keys, contains(closeTabKey));
      expect(storedMap().keys, isNot(contains(newSearchKey)));
      expect(storedMap().keys, isNot(contains('key-shortcut-open-history')));

      final shortcuts = repository.readShortcuts();
      expect(shortcuts[closeTabKey], 'ctrl+shift+d');
      expect(shortcuts[newSearchKey], 'ctrl+shift+f');
      expect(shortcuts['key-shortcut-open-history'], 'ctrl+h');
    });

    test('מוחק קיצור שבור גם ממפתח legacy', () async {
      await storeShortcut(ShortcutValidator.legacySearchInBookKey, 'ctrl+כ');

      await repository.removeUnrecognizedShortcuts();

      expect(
        ShortcutPreferences.value(ShortcutValidator.legacySearchInBookKey),
        isNull,
      );
      expect(
        repository.readShortcuts()[ShortcutValidator.currentWindowSearchKey],
        'ctrl+f',
      );
    });

    test('מוחק קיצור שבור של תוסף שאינו רשום כרגע', () async {
      final pluginKey = ShortcutValidator.openPluginShortcutKey('some.plugin');
      await storeShortcut(pluginKey, 'ctrl+shift+ע');

      await repository.removeUnrecognizedShortcuts();

      expect(ShortcutPreferences.value(pluginKey), isNull);
      expect(storedMap(), isNot(contains(pluginKey)));
    });

    test('פעולה חוזרת אינה משנה דבר (idempotent)', () async {
      await storeShortcut(newSearchKey, 'ctrl+shift+כ');
      await storeShortcut(closeTabKey, 'ctrl+shift+d');

      await repository.removeUnrecognizedShortcuts();
      final afterFirst = repository.readShortcuts();

      await repository.removeUnrecognizedShortcuts();
      final afterSecond = repository.readShortcuts();

      expect(afterSecond, afterFirst);
      expect(afterSecond[closeTabKey], 'ctrl+shift+d');
    });

    test('ללא קיצורים שמורים כלל אינו זורק ואינו משנה ברירות מחדל', () async {
      await repository.removeUnrecognizedShortcuts();

      final shortcuts = repository.readShortcuts();
      expect(shortcuts[newSearchKey], 'ctrl+shift+f');
      expect(shortcuts[closeTabKey], 'ctrl+w');
    });

    test('loadSettings מריץ את הניקוי אוטומטית בעליית האפליקציה', () async {
      await storeShortcut(newSearchKey, 'ctrl+shift+כ');

      final settings = await repository.loadSettings();

      final shortcuts = settings['shortcuts'] as Map<String, String>;
      expect(shortcuts[newSearchKey], 'ctrl+shift+f');
      expect(ShortcutPreferences.value(newSearchKey), isNull);
    });

    test('הקיצורים שנותרו לאחר הניקוי כולם ניתנים לזיהוי', () async {
      await storeShortcut(newSearchKey, 'ctrl+shift+כ');
      await storeShortcut(closeTabKey, 'ctrl+ד');
      await storeShortcut('key-shortcut-open-more', 'ctrl+shift+d');

      await repository.removeUnrecognizedShortcuts();

      final shortcuts = repository.readShortcuts();
      for (final entry in shortcuts.entries) {
        expect(
          ShortcutValidator.getShortcutValue(entry.key),
          isNotNull,
          reason: '${entry.key} נותר ללא ערך תקין',
        );
      }
    });
  });
}
