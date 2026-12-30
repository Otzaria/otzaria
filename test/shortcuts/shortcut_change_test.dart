import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_registry.dart';
import 'package:otzaria/shortcuts/shortcut_change.dart';
import 'package:otzaria/shortcuts/shortcut_table.dart';
import 'package:otzaria/shortcuts/shortcut_undo_history.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/shortcuts/stored_shortcut.dart';

import '../helpers/memory_settings_cache.dart';

const _history = 'key-shortcut-open-history';
const _workspace = 'key-shortcut-switch-workspace';
const _commentators = 'key-shortcut-open-commentators-tab';

const _dynamicA = DynamicShortcut(
  id: 'a',
  key: 'ctrl+j',
  kind: DynamicShortcutKind.setTextDisplay,
  change: DynamicDisplayChange(nikud: DynamicMarkChange.hide),
);
const _dynamicB = DynamicShortcut(
  id: 'b',
  key: 'ctrl+q',
  kind: DynamicShortcutKind.setTextDisplay,
  change: DynamicDisplayChange(nikud: DynamicMarkChange.show),
);

void main() {
  late SettingsBloc settings;
  late MemorySettingsCache cache;

  setUp(() async {
    await Settings.init(cacheProvider: cache = MemorySettingsCache());
    DynamicShortcutRegistry.instance.replaceAll(const []);
    ShortcutValidator.registerPluginShortcuts(const {});
    settings = SettingsBloc(repository: SettingsRepository());
  });
  tearDown(() async {
    await settings.close();
    ShortcutValidator.registerPluginShortcuts(const {});
    DynamicShortcutRegistry.instance.replaceAll(const []);
  });

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<ShortcutChange> apply(ShortcutChange change) async {
    change.apply(settings.add);
    await settle();
    return change;
  }

  Future<bool> undo(ShortcutChange change) async {
    final undone = change.undo(settings.add);
    await settle();
    return undone;
  }

  String value(String key) => ShortcutTable.read().valueOf(key);

  /// כל מה ששמור, לבדיקה שהביטול החזיר בדיוק את המצב.
  Map<String, Object?> storage() => {
    for (final key in cache.getKeys())
      '$key': key == StoredShortcut.centralKey
          ? Map<Object?, Object?>.of(cache.getValue<Map>('$key')!)
          : cache.getValue<Object>('$key'),
  };

  test('שמירה וביטול: המפתח חוזר להיות לא שמור, ולא ריק', () async {
    final change = await apply(ShortcutChange.assign(_history, 'ctrl+j'));
    expect(value(_history), 'ctrl+j');
    expect(settings.state.shortcuts[_history], 'ctrl+j');

    expect(await undo(change), isTrue);
    expect(value(_history), 'ctrl+h');
    expect(settings.state.shortcuts[_history], 'ctrl+h');
    expect(Settings.containsKey(_history), isFalse);
    expect(StoredShortcut.read(_history), StoredShortcut.unset);
  });

  test('העברה מחזירה בביטול את שתי הפעולות', () async {
    await Settings.setValue<String>(_history, '');
    final before = storage();
    final change = await apply(
      ShortcutChange.assign(_history, 'ctrl+k', takenFrom: [_workspace]),
    );
    expect(value(_history), 'ctrl+k');
    expect(value(_workspace), isEmpty);
    expect(settings.state.shortcuts[_workspace], '');

    expect(await undo(change), isTrue);
    expect(value(_history), isEmpty);
    expect(value(_workspace), 'ctrl+k');
    // "בוטל במפורש" נשאר כזה, ו"לא נשמר" אינו הופך לערך.
    expect(storage()..remove(StoredShortcut.centralKey), before);
  });

  test('הסרה נשמרת כביטול מפורש, ולפעולה בלי ברירת מחדל כ"לא נשמר"', () async {
    await apply(ShortcutChange.clear(_history));
    expect(Settings.getValue<String>(_history), '');

    await Settings.setValue<String>(_commentators, 'ctrl+j');
    await apply(ShortcutChange.clear(_commentators));
    expect(Settings.containsKey(_commentators), isFalse);
    expect(value(_commentators), isEmpty);
  });

  test('חזרה לברירת המחדל מוחקת את הערך השמור, וביטול מחזיר אותו', () async {
    await apply(ShortcutChange.assign(_history, 'ctrl+j'));
    final change = await apply(ShortcutChange.assign(_history, 'ctrl+h'));
    expect(Settings.containsKey(_history), isFalse);
    expect(settings.state.shortcuts[_history], 'ctrl+h');

    expect(await undo(change), isTrue);
    expect(value(_history), 'ctrl+j');
  });

  test('ברירת מחדל שלא נשמרה ממשיכה לפנות מקום לתוסף', () async {
    final plugin = ShortcutValidator.pluginShortcutKey('p', 's');
    ShortcutValidator.registerPluginShortcuts({
      plugin: (
        pluginId: 'p',
        shortcutId: 's',
        label: 'פקודה',
        defaultKey: 'f5',
        command: 'run',
        contextMenuItemId: null,
      ),
    });
    const refresh = ShortcutValidator.refreshBookKey;
    expect(value(plugin), 'f5');

    final change = await apply(ShortcutChange.assign(refresh, 'ctrl+j'));
    expect(
      await undo(change),
      isTrue,
      reason: 'התוסף מפנה את המקום לבד, ולכן אינו מתנגש בביטול',
    );
    expect(value(refresh), 'f5');
    expect(value(plugin), 'f5', reason: 'ערך שמור של F5 היה דוחה את התוסף');
  });

  test('צירוף של תוסף שעובר לפעולה אחרת חוזר אליו בביטול', () async {
    final plugin = ShortcutValidator.pluginShortcutKey('p', 's');
    ShortcutValidator.registerPluginShortcuts({
      plugin: (
        pluginId: 'p',
        shortcutId: 's',
        label: 'פקודה',
        defaultKey: 'ctrl+j',
        command: 'run',
        contextMenuItemId: null,
      ),
    });
    final change = await apply(
      ShortcutChange.assign(_history, 'ctrl+j', takenFrom: [plugin]),
    );
    expect(value(plugin), isEmpty);
    expect(Settings.getValue<String>(plugin), '');
    expect(await undo(change), isTrue);
    expect(Settings.containsKey(plugin), isFalse);
    expect(value(plugin), 'ctrl+j');
  });

  test('מפתח ישן של חיפוש בספר חוזר בביטול', () async {
    const key = ShortcutValidator.currentWindowSearchKey;
    const legacy = ShortcutValidator.legacySearchInBookKey;
    await Settings.setValue<String>(legacy, 'ctrl+alt+f');
    final change = await apply(ShortcutChange.assign(key, 'ctrl+j'));
    expect(Settings.containsKey(legacy), isFalse);
    expect(await undo(change), isTrue);
    expect(Settings.getValue<String>(legacy), 'ctrl+alt+f');
    expect(value(key), 'ctrl+alt+f');
  });

  test('שינויים רצופים: ביטול של הישן נדחה, של החדש מחזיר צעד אחד', () async {
    final first = await apply(ShortcutChange.assign(_history, 'ctrl+j'));
    final second = await apply(ShortcutChange.assign(_history, 'ctrl+q'));
    expect(await undo(first), isFalse);
    expect(value(_history), 'ctrl+q');
    expect(await undo(second), isTrue);
    expect(value(_history), 'ctrl+j');
  });

  test('שינוי מחלון אחר אינו נדרס', () async {
    final change = await apply(
      ShortcutChange.assign(_history, 'ctrl+k', takenFrom: [_workspace]),
    );
    await SettingsRepository().updateShortcut(_workspace, 'ctrl+q');
    expect(await undo(change), isFalse);
    expect(value(_history), 'ctrl+k');
    expect(value(_workspace), 'ctrl+q');
  });

  test('ביטול שהיה יוצר התנגשות חדשה נדחה', () async {
    final change = await apply(ShortcutChange.assign(_history, 'ctrl+j'));
    await SettingsRepository().updateShortcut(_workspace, 'ctrl+h');
    expect(await undo(change), isFalse);
    expect(value(_history), 'ctrl+j');
  });

  test('ביטול מותר גם כשההתנגשות הייתה שם מלפני השינוי', () async {
    await Settings.setValue<String>(_history, 'ctrl+k');
    final change = await apply(ShortcutChange.assign(_history, 'ctrl+j'));
    expect(await undo(change), isTrue);
    expect(value(_history), 'ctrl+k');
    expect(value(_workspace), 'ctrl+k');
  });

  group('קיצורים דינמיים', () {
    DynamicShortcutRegistry registry() => DynamicShortcutRegistry.instance;

    test('ביטול מחיקה מחזיר את הקיצור למקומו', () async {
      registry().replaceAll(const [_dynamicA, _dynamicB]);
      final change = await apply(ShortcutChange.removeDynamic(_dynamicA));
      expect(registry().shortcuts, [_dynamicB]);
      expect(await undo(change), isTrue);
      expect(registry().shortcuts, [_dynamicA, _dynamicB]);
    });

    test('ביטול מחיקה נדחה אם הצירוף כבר ניתן לפעולה', () async {
      registry().replaceAll(const [_dynamicA]);
      final change = await apply(ShortcutChange.removeDynamic(_dynamicA));
      await SettingsRepository().updateShortcut(_history, 'ctrl+j');
      expect(await undo(change), isFalse);
      expect(registry().shortcuts, isEmpty);
    });

    test('צירוף עובר מקיצור דינמי לפעולה ובחזרה', () async {
      registry().replaceAll(const [_dynamicA, _dynamicB]);
      final change = await apply(
        ShortcutChange.assign(
          _history,
          'ctrl+j',
          takenFrom: [_dynamicA.settingKey],
        ),
      );
      expect(registry().shortcuts, [_dynamicA.copyWith(key: ''), _dynamicB]);
      expect(value(_history), 'ctrl+j');
      expect(await undo(change), isTrue);
      expect(registry().shortcuts, [_dynamicA, _dynamicB]);
      expect(value(_history), 'ctrl+h');
    });

    test('קיצור דינמי חדש לוקח צירוף מפעולה, והביטול מחזיר לה', () async {
      final change = await apply(
        ShortcutChange.putDynamic(
          _dynamicA.copyWith(key: 'ctrl+k'),
          takenFrom: [_workspace],
        ),
      );
      expect(value(_workspace), isEmpty);
      expect(registry().shortcuts.single.key, 'ctrl+k');
      expect(await undo(change), isTrue);
      expect(value(_workspace), 'ctrl+k');
      expect(registry().shortcuts, isEmpty);
    });
  });

  test('איפוס כללי אינו נוגע בקיצורים הדינמיים ומאפס תוספים', () async {
    final plugin = ShortcutValidator.openPluginShortcutKey('demo');
    ShortcutValidator.registerPluginShortcutKeys({plugin: 'פתיחת demo'});
    addTearDown(() => ShortcutValidator.registerPluginShortcutKeys(const {}));
    DynamicShortcutRegistry.instance.replaceAll(const [_dynamicA]);
    await apply(ShortcutChange.assign(_history, 'ctrl+q'));
    await apply(ShortcutChange.assign(plugin, 'ctrl+u'));

    final reset = await apply(ShortcutChange.resetAll());

    expect(value(_history), 'ctrl+h');
    expect(value(plugin), isEmpty);
    expect(DynamicShortcutRegistry.instance.shortcuts, [_dynamicA]);

    expect(await undo(reset), isTrue);
    expect(value(_history), 'ctrl+q');
    expect(value(plugin), 'ctrl+u');
  });

  test('ביטול האיפוס מחזיר בדיוק את מה שהיה שמור, כולל מפתח ישן', () async {
    const legacy = ShortcutValidator.legacySearchInBookKey;
    await Settings.setValue<String>(legacy, 'ctrl+alt+f');
    await apply(ShortcutChange.assign(_history, 'ctrl+q'));
    await apply(ShortcutChange.clear(_workspace));
    final before = storage();
    final reset = await apply(ShortcutChange.resetAll());
    for (final key in [_history, _workspace, legacy]) {
      expect(Settings.containsKey(key), isFalse, reason: key);
    }
    expect(await undo(reset), isTrue);
    expect(storage(), before);
  });

  test('ברירת מחדל של תוסף שנכנסה למקום שהתפנה אינה מונעת ביטול', () async {
    final plugin = ShortcutValidator.pluginShortcutKey('p', 's');
    ShortcutValidator.registerPluginShortcuts({
      plugin: (
        pluginId: 'p',
        shortcutId: 's',
        label: 'פקודה',
        defaultKey: 'ctrl+h',
        command: 'run',
        contextMenuItemId: null,
      ),
    });
    final change = await apply(ShortcutChange.assign(_history, 'ctrl+j'));
    expect(value(plugin), 'ctrl+h');
    expect(await undo(change), isTrue);
    expect(value(_history), 'ctrl+h');
    expect(value(plugin), isEmpty);
  });

  test('ההיסטוריה מבטלת כמה שלבים, ומדלגת על שינוי שכבר נדרס', () async {
    addTearDown(ShortcutUndoHistory.clear);
    ShortcutUndoHistory.clear();
    final first = await apply(ShortcutChange.assign(_history, 'ctrl+j'));
    final second = await apply(ShortcutChange.assign(_history, 'ctrl+q'));
    final third = await apply(ShortcutChange.assign(_workspace, 'ctrl+u'));
    for (final change in [first, second, third]) {
      ShortcutUndoHistory.add(change);
    }
    await SettingsRepository().updateShortcut(_workspace, 'ctrl+i');

    Future<bool> undoLast() async {
      final undone = ShortcutUndoHistory.undoLast(settings.add);
      await settle();
      return undone;
    }

    expect(await undoLast(), isTrue);
    expect(value(_workspace), 'ctrl+i');
    expect(value(_history), 'ctrl+j');
    expect(await undoLast(), isTrue);
    expect(value(_history), 'ctrl+h');
    expect(await undoLast(), isFalse);
  });

  test('איפוס שיוצר התנגשות עם קיצור דינמי ידוע מראש', () async {
    DynamicShortcutRegistry.instance.replaceAll([
      _dynamicA.copyWith(key: 'ctrl+h'),
    ]);
    await apply(ShortcutChange.assign(_history, 'ctrl+q'));
    expect(ShortcutTable.read().conflictsOf(_history), isEmpty);
    expect(ShortcutTable.afterReset().conflictsOf(_history), [
      _dynamicA.settingKey,
    ]);
  });
}
