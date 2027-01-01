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
import '../helpers/stored_shortcuts.dart';

const _history = 'key-shortcut-open-history';
const _workspace = 'key-shortcut-switch-workspace';
const _commentators = 'key-shortcut-open-commentators-tab';

DynamicShortcutRegistry registry() => DynamicShortcutRegistry.instance;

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

/// כתיבה נמשכת, כמו בדיסק, ואפשר להכשיל מפתחות.
class _SlowCache extends MemorySettingsCache {
  final failing = <String>{};

  Future<void> _write(String key, Future<void> Function() write) async {
    if (failing.contains(key)) {
      await Future<void>.delayed(Duration.zero);
      throw StateError('disk full');
    }
    await write();
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }

  @override
  Future<void> setObject<T>(String key, T? value) =>
      _write(key, () => super.setObject<T>(key, value));

  @override
  Future<void> remove(String key) => _write(key, () => super.remove(key));
}

void main() {
  late SettingsBloc settings;
  late _SlowCache cache;

  setUp(() async {
    await Settings.init(cacheProvider: cache = _SlowCache());
    ShortcutUndoHistory.clear();
    DynamicShortcutRegistry.instance.replaceAll(const []);
    ShortcutValidator.registerPluginShortcuts(const {});
    settings = SettingsBloc(repository: SettingsRepository());
  });
  tearDown(() async {
    await settings.close();
    ShortcutValidator.registerPluginShortcuts(const {});
    DynamicShortcutRegistry.instance.replaceAll(const []);
  });

  Future<ShortcutChange> save(ShortcutChange Function() change) async =>
      (await ShortcutUndoHistory.save(settings, change))!;

  Future<bool> undo(ShortcutChange change) async =>
      (await ShortcutUndoHistory.undo(settings, change)).status ==
      ShortcutUndoStatus.undone;

  Future<ShortcutUndoStatus> undoLast() async =>
      (await ShortcutUndoHistory.undoLast(settings)).status;

  String value(String key) => ShortcutTable.read().valueOf(key);

  /// כל מה ששמור, לבדיקה שהביטול החזיר בדיוק את המצב.
  Map<String, Object?> storage() => {
    for (final key in cache.getKeys())
      '$key': key == StoredShortcut.centralKey
          ? Map<Object?, Object?>.of(cache.getValue<Map>('$key')!)
          : cache.getValue<Object>('$key'),
  };

  test('שמירה וביטול: המפתח חוזר להיות לא שמור, ולא ריק', () async {
    final change = await save(() => ShortcutChange.assign(_history, 'ctrl+j'));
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
    final change = await save(
      () => ShortcutChange.assign(_history, 'ctrl+k', takenFrom: [_workspace]),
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

  test('הסרה נשמרת כביטול מפורש', () async {
    await save(() => ShortcutChange.clear(_history));
    expect(Settings.getValue<String>(_history), '');
  });

  test('ברירת מחדל שנבחרה אחרי שינוי נשמרת, ואיפוס מוחק את מה ששמור', () async {
    await save(() => ShortcutChange.assign(_history, 'ctrl+j'));
    // ערך מפורש, כדי שגיבוי שנעשה עכשיו יחזיר אותו גם אחרי שינוי נוסף.
    await save(() => ShortcutChange.assign(_history, 'ctrl+h'));
    expect(Settings.getValue<String>(_history), 'ctrl+h');
    expect(ShortcutTable.read().isChanged(_history), isFalse);

    await save(() => ShortcutChange.assign(_history, 'ctrl+j'));
    final change = await save(() => ShortcutChange.toDefault(_history));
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

    final change = await save(() => ShortcutChange.assign(refresh, 'ctrl+j'));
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
    final change = await save(
      () => ShortcutChange.assign(_history, 'ctrl+j', takenFrom: [plugin]),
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
    final change = await save(() => ShortcutChange.assign(key, 'ctrl+j'));
    expect(Settings.containsKey(legacy), isFalse);
    expect(await undo(change), isTrue);
    expect(Settings.getValue<String>(legacy), 'ctrl+alt+f');
    expect(value(key), 'ctrl+alt+f');
  });

  test('שינויים רצופים: ביטול של הישן נדחה, של החדש מחזיר צעד אחד', () async {
    final first = await save(() => ShortcutChange.assign(_history, 'ctrl+j'));
    final second = await save(() => ShortcutChange.assign(_history, 'ctrl+q'));
    expect(await undo(first), isFalse);
    expect(value(_history), 'ctrl+q');
    expect(await undo(second), isTrue);
    expect(value(_history), 'ctrl+j');
  });

  test('שינוי מחלון אחר אינו נדרס', () async {
    final change = await save(
      () => ShortcutChange.assign(_history, 'ctrl+k', takenFrom: [_workspace]),
    );
    await storeShortcut(_workspace, 'ctrl+q');
    expect(await undo(change), isFalse);
    expect(value(_history), 'ctrl+k');
    expect(value(_workspace), 'ctrl+q');
  });

  test('ביטול שהיה יוצר התנגשות חדשה נדחה', () async {
    final change = await save(() => ShortcutChange.assign(_history, 'ctrl+j'));
    await storeShortcut(_workspace, 'ctrl+h');
    expect(await undo(change), isFalse);
    expect(value(_history), 'ctrl+j');
  });

  test('ביטול מותר גם כשההתנגשות הייתה שם מלפני השינוי', () async {
    await Settings.setValue<String>(_history, 'ctrl+k');
    final change = await save(() => ShortcutChange.assign(_history, 'ctrl+j'));
    expect(await undo(change), isTrue);
    expect(value(_history), 'ctrl+k');
    expect(value(_workspace), 'ctrl+k');
  });

  group('קיצורים דינמיים', () {
    test('ביטול מחיקה מחזיר את הקיצור למקומו', () async {
      registry().replaceAll(const [_dynamicA, _dynamicB]);
      final change = await save(() => ShortcutChange.removeDynamic(_dynamicA));
      expect(registry().shortcuts, [_dynamicB]);
      expect(await undo(change), isTrue);
      expect(registry().shortcuts, [_dynamicA, _dynamicB]);
    });

    test('שינוי של קיצור דינמי אחר בחלון אחר אינו מונע את הביטול', () async {
      await registry().replaceAll(const [_dynamicA, _dynamicB]);
      final change = await save(() => ShortcutChange.removeDynamic(_dynamicA));
      final edited = _dynamicB.copyWith(key: 'ctrl+u');
      await registry().replaceAll([edited]);
      expect(await undo(change), isTrue);
      expect(registry().shortcuts, [_dynamicA, edited]);
    });

    test('אותו קיצור דינמי השתנה מאז: הביטול נדחה', () async {
      await registry().replaceAll(const [_dynamicA, _dynamicB]);
      final change = await save(
        () => ShortcutChange.putDynamic(_dynamicA.copyWith(key: 'ctrl+u')),
      );
      final edited = _dynamicA.copyWith(key: 'ctrl+i');
      await registry().replaceAll([edited, _dynamicB]);
      expect(await undo(change), isFalse);
      expect(registry().shortcuts, [edited, _dynamicB]);
    });

    test('ביטול מחיקה נדחה אם הצירוף כבר ניתן לפעולה', () async {
      registry().replaceAll(const [_dynamicA]);
      final change = await save(() => ShortcutChange.removeDynamic(_dynamicA));
      await storeShortcut(_history, 'ctrl+j');
      expect(await undo(change), isFalse);
      expect(registry().shortcuts, isEmpty);
    });

    test('צירוף עובר מקיצור דינמי לפעולה ובחזרה', () async {
      registry().replaceAll(const [_dynamicA, _dynamicB]);
      final change = await save(
        () => ShortcutChange.assign(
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
      final change = await save(
        () => ShortcutChange.putDynamic(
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
    await save(() => ShortcutChange.assign(_history, 'ctrl+q'));
    await save(() => ShortcutChange.assign(plugin, 'ctrl+u'));

    final reset = await save(() => ShortcutChange.resetAll());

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
    await save(() => ShortcutChange.assign(_history, 'ctrl+q'));
    await save(() => ShortcutChange.clear(_workspace));
    final before = storage();
    final reset = await save(() => ShortcutChange.resetAll());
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
    final change = await save(() => ShortcutChange.assign(_history, 'ctrl+j'));
    expect(value(plugin), 'ctrl+h');
    expect(await undo(change), isTrue);
    expect(value(_history), 'ctrl+h');
    expect(value(plugin), isEmpty);
  });

  test('ההיסטוריה מבטלת כמה שלבים, ומדלגת על שינוי שכבר נדרס', () async {
    await save(() => ShortcutChange.assign(_history, 'ctrl+j'));
    await save(() => ShortcutChange.assign(_history, 'ctrl+q'));
    await save(() => ShortcutChange.assign(_workspace, 'ctrl+u'));
    await storeShortcut(_workspace, 'ctrl+i');

    expect(await undoLast(), ShortcutUndoStatus.undone);
    expect(value(_workspace), 'ctrl+i');
    expect(value(_history), 'ctrl+j');
    expect(await undoLast(), ShortcutUndoStatus.undone);
    expect(value(_history), 'ctrl+h');
    expect(await undoLast(), ShortcutUndoStatus.nothing);
  });

  test('שינוי שכבר בוטל, או שאין מה לבטל, אינו נחשב שגיאה', () async {
    final change = await save(() => ShortcutChange.assign(_history, 'ctrl+j'));
    expect(await undoLast(), ShortcutUndoStatus.undone);
    expect(await undoLast(), ShortcutUndoStatus.nothing);
    expect(
      (await ShortcutUndoHistory.undo(settings, change)).status,
      ShortcutUndoStatus.nothing,
    );

    await save(() => ShortcutChange.assign(_history, 'ctrl+j'));
    await storeShortcut(_history, 'ctrl+q');
    expect(await undoLast(), ShortcutUndoStatus.stale);
  });

  test('הביטול זוכר את שם הפעולה שבוטלה', () async {
    await ShortcutUndoHistory.save(
      settings,
      () => ShortcutChange.assign(_history, 'ctrl+j'),
      label: 'היסטוריה',
    );
    expect((await ShortcutUndoHistory.undoLast(settings)).label, 'היסטוריה');
  });

  test('ברירת מחדל שנבחרה במפורש אינה מפנה מקום לתוסף, ואיפוס כן', () async {
    const refresh = ShortcutValidator.refreshBookKey;
    final plugin = ShortcutValidator.pluginShortcutKey('p', 's');
    await save(() => ShortcutChange.clear(refresh));
    await save(() => ShortcutChange.assign(refresh, 'f5'));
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
    expect(value(refresh), 'f5');
    expect(value(plugin), isEmpty);

    await save(() => ShortcutChange.toDefault(refresh));
    expect(value(plugin), 'f5');
  });

  test('איפוס שמחזיר צירוף שקיצור דינמי משתמש בו יוצר התנגשות', () async {
    await registry().replaceAll([_dynamicA.copyWith(key: 'ctrl+h')]);
    await save(() => ShortcutChange.assign(_history, 'ctrl+q'));
    expect(ShortcutTable.read().conflictsOf(_history), isEmpty);
    await save(ShortcutChange.resetAll);
    expect(ShortcutTable.read().conflictsOf(_history), [_dynamicA.settingKey]);
  });

  group('תור השמירה', () {
    test('ביטול מיד אחרי שמירה ממתין לה ומחזיר את המצב', () async {
      final saving = ShortcutUndoHistory.save(
        settings,
        () =>
            ShortcutChange.assign(_history, 'ctrl+k', takenFrom: [_workspace]),
      );
      expect(ShortcutUndoHistory.isEmpty, isFalse);
      expect(await undoLast(), ShortcutUndoStatus.undone);
      expect(await saving, isNotNull);
      expect(value(_history), 'ctrl+h');
      expect(value(_workspace), 'ctrl+k');
      expect(settings.state.shortcuts[_workspace], 'ctrl+k');
    });

    test('שינוי נוסף מחושב רק אחרי שהקודם נשמר', () async {
      final first = save(() => ShortcutChange.assign(_history, 'ctrl+j'));
      final second = save(() {
        expect(value(_history), 'ctrl+j');
        expect(settings.state.shortcuts[_history], 'ctrl+j');
        return ShortcutChange.assign(_history, 'ctrl+q');
      });
      await first;
      expect(await undo(await second), isTrue);
      expect(value(_history), 'ctrl+j');
    });

    test('באמצע כתיבה רואים את כל השינוי, ולא חלק ממנו', () async {
      final saving = save(
        () => ShortcutChange.assign(
          _history,
          'ctrl+k',
          takenFrom: [_workspace],
        ),
      );
      while (value(_history) == 'ctrl+h') {
        await Future<void>.delayed(Duration.zero);
      }
      expect(value(_workspace), isEmpty);
      expect(SettingsRepository().readShortcuts()[_history], 'ctrl+k');
      expect(SettingsRepository().readShortcuts()[_workspace], '');
      await saving;
    });

    test('שמירה שנכשלה: דבר לא השתנה, ואינה נרשמת לביטול', () async {
      await registry().replaceAll(const [_dynamicA]);
      final before = storage();
      cache.failing.add(Settings.pendingWriteKey);
      await expectLater(
        save(
          () => ShortcutChange.assign(
            _history,
            'ctrl+j',
            takenFrom: [_dynamicA.settingKey],
          ),
        ),
        throwsStateError,
      );
      expect(storage(), before);
      expect(value(_history), 'ctrl+h');
      expect(registry().shortcuts, [_dynamicA]);
      expect(ShortcutUndoHistory.isEmpty, isTrue);

      cache.failing.clear();
      await save(() => ShortcutChange.assign(_history, 'ctrl+q'));
      expect(value(_history), 'ctrl+q', reason: 'התור ממשיך אחרי כישלון');
    });

    for (final failing in [
      _history,
      StoredShortcut.centralKey,
      DynamicShortcutRegistry.settingsKey,
    ]) {
      test('$failing לא התעדכן אחרי הרישום: נשמר, גם להפעלה הבאה', () async {
        await registry().replaceAll(const [_dynamicA]);
        cache.failing.add(failing);
        final change = await save(
          () => ShortcutChange.assign(
            _history,
            'ctrl+j',
            takenFrom: [_dynamicA.settingKey],
          ),
        );
        void expectSaved() {
          expect(value(_history), 'ctrl+j');
          expect(SettingsRepository().readShortcuts()[_history], 'ctrl+j');
          expect(registry().shortcuts, [_dynamicA.copyWith(key: '')]);
        }

        expectSaved();
        cache.failing.clear();
        await Settings.init(cacheProvider: cache);
        registry().reload();
        expectSaved();
        expect(cache.getString(_history), 'ctrl+j');

        expect(await undo(change), isTrue);
        expect(value(_history), 'ctrl+h');
        expect(registry().shortcuts, [_dynamicA]);
      });
    }

    test('ביטול שנכשל בכתיבה נשאר אפשרי', () async {
      await save(() => ShortcutChange.assign(_history, 'ctrl+j'));
      cache.failing.add(Settings.pendingWriteKey);
      await expectLater(
        ShortcutUndoHistory.undoLast(settings),
        throwsStateError,
      );
      expect(value(_history), 'ctrl+j');
      cache.failing.clear();
      expect(await undoLast(), ShortcutUndoStatus.undone);
      expect(value(_history), 'ctrl+h');
    });

    test('שינוי שכבר שמור אינו נכתב ואינו נרשם לביטול', () async {
      final change = await save(
        () => ShortcutChange.assign(_history, 'ctrl+h'),
      );
      expect(change.isEmpty, isTrue);
      expect(ShortcutUndoHistory.isEmpty, isTrue);
    });
  });

  test('takenNow: רק מי שמחזיק עכשיו בצירוף, ו-null כשנוסף מחזיק', () async {
    List<String>? taken() => ShortcutChange.takenNow(
      _commentators,
      'ctrl+k',
      approved: [_workspace],
    );
    expect(taken(), [_workspace]);
    await storeShortcut(_workspace, 'ctrl+q');
    expect(taken(), isEmpty, reason: 'הקיצור החדש שלה אינו נמחק');
    await storeShortcut(_history, 'ctrl+k');
    expect(taken(), isNull, reason: 'המשתמש לא אישר לקחת מ"היסטוריה"');
  });

  group('קיצור ששמור רק במפה', () {
    void expectSame(String key, String combo) {
      expect(value(key), combo);
      expect(SettingsRepository().readShortcuts()[key], combo);
    }

    test('העורך רואה את מה שמופעל, והצירוף תפוס', () async {
      await Settings.setValue(StoredShortcut.centralKey, {
        _history: 'ctrl+j',
        _workspace: '',
      });
      expectSame(_history, 'ctrl+j');
      expectSame(_workspace, '');
      final table = ShortcutTable.read();
      expect(table.holdersOf('ctrl+j'), [_history]);
      expect(table.isChanged(_history), isTrue);
    });

    test('העברה והביטול שלה מחזירים אותו כמו שהיה', () async {
      await Settings.setValue(StoredShortcut.centralKey, {_history: 'ctrl+j'});
      final before = storage();
      final change = await save(
        () => ShortcutChange.assign(
          _commentators,
          'ctrl+j',
          takenFrom: [_history],
        ),
      );
      expectSame(_history, '');
      expect(await undo(change), isTrue);
      expect(storage(), before);
    });
  });
}
