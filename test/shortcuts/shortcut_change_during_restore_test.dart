import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/backup_service.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_registry.dart';
import 'package:otzaria/shortcuts/shortcut_change.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_preferences.dart';
import 'package:otzaria/shortcuts/shortcut_table.dart';
import 'package:otzaria/shortcuts/shortcut_undo_history.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:path/path.dart' as p;

const _history = 'key-shortcut-open-history';
const _workspace = 'key-shortcut-switch-workspace';

DynamicShortcut _dynamic(String id, String key) => DynamicShortcut(
  id: id,
  key: key,
  kind: DynamicShortcutKind.setTextDisplay,
  change: const DynamicDisplayChange(nikud: DynamicMarkChange.hide),
);

/// מעכב את כתיבת הקיצורים הבאה, כדי לפעול באמצע שלה.
class _HeldStore extends HiveCache {
  Completer<void>? _started;
  Completer<void>? _release;

  Future<void> holdNextWrite() {
    _release = Completer<void>();
    return (_started = Completer<void>()).future;
  }

  void release() => _release!.complete();

  void fail() => _release!.completeError(StateError('disk full'));

  @override
  Future<void> setConfirmedString(String key, String value) async {
    final started = _started;
    if (started != null) {
      _started = null;
      started.complete();
      await _release!.future;
    }
    await super.setConfirmedString(key, value);
  }
}

/// שינוי קיצור בזמן ששחזור גיבוי כותב את הקיצורים.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late _HeldStore store;
  late SettingsBloc settings;

  DynamicShortcutRegistry registry() => DynamicShortcutRegistry.instance;
  String value(String key) => ShortcutTable.read().valueOf(key);

  /// מה שייטען מהאחסון בהפעלה הבאה.
  List<DynamicShortcut> storedDynamic() {
    registry().reload();
    return registry().shortcuts;
  }

  setUp(() async {
    ShortcutHelper.isMacForTesting = false;
    root = await Directory.systemTemp.createTemp('shortcut_restore_');
    AppPaths.debugOverrideDataRootPath(root.path);
    Hive.init(root.path);
    await Hive.openBox<dynamic>('workspaces');
    await Settings.init(cacheProvider: store = _HeldStore());
    ShortcutValidator.registerPluginShortcuts(const {});
    ShortcutUndoHistory.clear();
    registry().reload();
    settings = SettingsBloc(repository: SettingsRepository());
  });

  tearDown(() async {
    ShortcutHelper.isMacForTesting = null;
    await settings.close();
    ShortcutUndoHistory.clear();
    registry().loadFromJson('');
    await Hive.close();
    AppPaths.debugOverrideDataRootPath(null);
    await root.delete(recursive: true);
  });

  Future<void> restore(Map<String, Object?> backup) async {
    final file = File(p.join(root.path, 'restore.json'));
    await file.writeAsString(
      jsonEncode({
        'version': '1.0',
        'includes': {'settings': true},
        'settings': backup,
      }),
    );
    await BackupService.restoreFromBackup(file.path);
  }

  /// משחזר את [backup], ומתחיל את [change] באמצע כתיבת הקיצורים.
  Future<T> duringRestore<T>(
    Map<String, Object?> backup,
    Future<T> Function() change,
  ) async {
    final writing = store.holdNextWrite();
    final restoring = restore(backup);
    await writing;
    final changing = change();
    // השמירה עוברת דרך ה-bloc, ומגיעה לתור הכתיבה רק אחרי כמה צעדים.
    await pumpEventQueue();
    store.release();
    await restoring;
    return changing;
  }

  Map<String, Object?> dynamicBackup(List<DynamicShortcut> shortcuts) => {
    ShortcutPreferences.dynamicKey: DynamicShortcutRegistry.encode(shortcuts),
  };

  Future<ShortcutChange?> save(ShortcutChange? Function() resolve) =>
      ShortcutUndoHistory.save(settings, resolve);

  Future<void> saveDynamic(DynamicShortcut shortcut) =>
      save(() => ShortcutChange.putDynamic(shortcut));

  test('קיצור דינמי חדש נוסף לרשימה ששוחזרה', () async {
    await saveDynamic(_dynamic('old', 'ctrl+alt+1'));
    final restored = _dynamic('restored', 'ctrl+alt+2');
    final added = _dynamic('added', 'ctrl+alt+3');

    await duringRestore(dynamicBackup([restored]), () => saveDynamic(added));

    expect(registry().shortcuts, [restored, added]);
    expect(storedDynamic(), [restored, added]);
  });

  test('מחיקת קיצור דינמי אינה מוחקת את מה ששוחזר', () async {
    final old = _dynamic('old', 'ctrl+alt+1');
    await saveDynamic(old);
    final restored = _dynamic('restored', 'ctrl+alt+2');

    await duringRestore(
      dynamicBackup([old, restored]),
      () => save(() => ShortcutChange.removeDynamic(old)),
    );

    expect(storedDynamic(), [restored]);
  });

  test('צירוף ששוחזר לפעולה אחרת אינו ניתן גם לפעולה שנייה', () async {
    final saved = await duringRestore(
      {_workspace: 'ctrl+alt+j'},
      () => save(() {
        final taken = ShortcutChange.takenNow(
          _history,
          'ctrl+alt+j',
          approved: const [],
        );
        return taken == null
            ? null
            : ShortcutChange.assign(_history, 'ctrl+alt+j', takenFrom: taken);
      }),
    );

    expect(saved, isNull);
    expect(value(_workspace), 'ctrl+alt+j');
    expect(value(_history), 'ctrl+h');
  });

  test('ביטול אינו מחזיר מצב שלפני השחזור', () async {
    final old = _dynamic('old', 'ctrl+alt+1');
    await saveDynamic(old);
    await save(() => ShortcutChange.removeDynamic(old));
    final restored = _dynamic('restored', 'ctrl+alt+2');

    final undo = await duringRestore(
      dynamicBackup([restored]),
      () => ShortcutUndoHistory.undoLast(settings),
    );

    expect(undo.status, ShortcutUndoStatus.nothing);
    expect(storedDynamic(), [restored]);
  });

  test('שינוי שנשמר אחרי השחזור מתבטל אל מה ששוחזר', () async {
    final restored = _dynamic('restored', 'ctrl+alt+2');
    await duringRestore(
      {
        _history: 'ctrl+alt+h',
        ...dynamicBackup([restored]),
      },
      () => save(
        () => ShortcutChange.assign(
          _history,
          restored.key,
          takenFrom: [restored.settingKey],
        ),
      ),
    );
    expect(value(_history), restored.key);
    expect(storedDynamic(), [restored.copyWith(key: '')]);

    final undo = await ShortcutUndoHistory.undoLast(settings);
    expect(undo.status, ShortcutUndoStatus.undone);
    expect(value(_history), 'ctrl+alt+h');
    expect(storedDynamic(), [restored]);
  });

  test('שמירה שהסתיימה לפני השחזור אינה ניתנת לביטול אחריו', () async {
    final writing = store.holdNextWrite();
    final saving = save(() => ShortcutChange.assign(_history, 'ctrl+alt+j'));
    await writing;
    final restoring = restore({_history: 'ctrl+alt+h'});
    await pumpEventQueue();
    store.release();
    await saving;
    await restoring;

    expect(value(_history), 'ctrl+alt+h');
    expect(ShortcutUndoHistory.isEmpty, isTrue);
  });

  test('שחזור שכתיבת הקיצורים שלו נכשלה אינו עוצר את השמירה', () async {
    final old = _dynamic('old', 'ctrl+alt+1');
    final added = _dynamic('added', 'ctrl+alt+3');
    await saveDynamic(old);

    final writing = store.holdNextWrite();
    final restoring = expectLater(
      restore(dynamicBackup([_dynamic('restored', 'ctrl+alt+2')])),
      throwsA(anything),
    );
    await writing;
    final saving = saveDynamic(added);
    await pumpEventQueue();
    store.fail();
    await restoring;
    await saving;

    expect(storedDynamic(), [old, added]);
  });

  test('שינוי שזרק שגיאה אינו תוקע את השמירות הבאות', () async {
    await expectLater(
      save(() => throw StateError('resolve failed')),
      throwsStateError,
    );
    await save(() => ShortcutChange.assign(_history, 'ctrl+alt+j'));
    await restore({_workspace: 'ctrl+alt+k'});

    expect(value(_history), 'ctrl+alt+j');
    expect(value(_workspace), 'ctrl+alt+k');
  });
}
