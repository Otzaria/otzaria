import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_registry.dart';
import 'package:otzaria/shortcuts/shortcut_assessment.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_table.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';

import '../helpers/memory_settings_cache.dart';

const _history = 'key-shortcut-open-history';
const _workspace = 'key-shortcut-switch-workspace';

void main() {
  setUp(() async {
    ShortcutHelper.isMacForTesting = false;
    await Settings.init(cacheProvider: MemorySettingsCache());
    DynamicShortcutRegistry.instance.loadFromJson('[]');
    ShortcutValidator.registerPluginShortcuts(const {});
  });
  tearDown(() {
    ShortcutHelper.isMacForTesting = null;
    ShortcutValidator.registerPluginShortcuts(const {});
    DynamicShortcutRegistry.instance.loadFromJson('[]');
  });

  ShortcutAssessment assess(String combo, {String key = _history}) =>
      assessShortcut(combo, key: key, table: ShortcutTable.read());

  test('צירוף שאף אחד לא משתמש בו פנוי, בלי הצעות', () {
    final result = assess('ctrl+j');
    expect(result.isFree, isTrue);
    expect(result.suggestions, isEmpty);
  });

  test('צירוף תפוס: מי מחזיק בו, ועד שתי הצעות פנויות', () {
    final result = assess('ctrl+k');
    expect(result.isFree, isFalse);
    expect(result.isBlocked, isFalse);
    expect(result.holders, [_workspace]);
    expect(result.suggestions, ['ctrl+shift+k', 'alt+k']);
    for (final suggestion in result.suggestions) {
      expect(assess(suggestion).isFree, isTrue, reason: suggestion);
    }
  });

  test('פעולות שרשאיות לחלוק צירוף אינן מתנגשות', () {
    // הערה ואירועי לוח השנה פועלות במסכים שונים.
    expect(
      assess(
        'ctrl+e',
        key: ShortcutValidator.addNoteKey,
      ).isFree,
      isTrue,
    );
    expect(assess('ctrl+e').holders, ['key-shortcut-calendar-toggle-events']);
  });

  test('קיצורים קבועים חסומים, וכל וריאנט שלהם', () {
    for (final combo in [
      'ctrl+tab',
      'ctrl+shift+tab',
      'alt+1',
      'alt+numpad1',
      'shift+alt+1',
      'f11',
    ]) {
      final result = assess(combo);
      expect(result.isBlocked, isTrue, reason: combo);
      expect(result.fixed, isNotNull, reason: combo);
    }
  });

  test('Ctrl+ספרה ו-F9 ניתנים לתפיסה, אחרי שאלה', () {
    // keyboard_shortcuts.dart נותן קדימות לקיצור של המשתמש על הקבוע.
    for (final combo in ['ctrl+1', 'ctrl+9', 'ctrl+numpad3', 'f9']) {
      final result = assess(combo);
      expect(result.isBlocked, isFalse, reason: combo);
      expect(result.isFree, isFalse, reason: combo);
      expect(result.fixed, isNotNull, reason: combo);
    }
  });

  test('צירופי עריכה ומקש בלי Ctrl/Alt דורשים אישור', () {
    for (final letter in 'acvxyz'.split('')) {
      expect(assess('ctrl+$letter').risk, ShortcutRisk.editing);
    }
    for (final combo in ['j', 'shift+j', 'space', 'numpad5', 'pagedown']) {
      expect(assess(combo).risk, ShortcutRisk.typing, reason: combo);
    }
    for (final combo in ['f8', 'shift+f8', 'alt+j', 'ctrl+shift+c', 'meta+j']) {
      expect(assess(combo).risk, isNull, reason: combo);
    }
  });

  test('ברירת המחדל של הפעולה עצמה אינה מסוכנת, וכך גם חץ באזור הקריאה', () {
    const next = ShortcutValidator.nextSegmentReaderKey;
    expect(assess('arrowleft', key: next).isFree, isTrue);
    expect(assess('arrowdown', key: next).isFree, isTrue);
    expect(assess('arrowdown').risk, ShortcutRisk.typing);
    expect(assess('j', key: next).risk, ShortcutRisk.typing);
  });

  test('ב-Mac צירוף שתפריט המערכת בולע חסום, ומחוץ לו לא', () {
    expect(assess('ctrl+j').systemReserved, isFalse);
    ShortcutHelper.isMacForTesting = true;
    expect(assess('ctrl+m').systemReserved, isTrue);
    expect(assess('ctrl+m').isBlocked, isTrue);
    expect(assess('ctrl+y', key: _history).isFree, isTrue);
  });

  test('מקש לא מוכר אינו נתמך', () {
    expect(assess('ctrl+capslock').supported, isFalse);
    expect(assess('ctrl+capslock').isBlocked, isTrue);
  });

  test('צירופי חלונות של המערכת חסומים, ובמק הם רגילים', () {
    const reserved = ['alt+f4', 'alt+space', 'alt+tab', 'shift+alt+tab'];
    for (final combo in reserved) {
      expect(assess(combo).isBlocked, isTrue, reason: combo);
    }
    ShortcutHelper.isMacForTesting = true;
    expect(assess('alt+f4').isBlocked, isFalse);
  });

  test('צירוף שהמערכת עלולה לתפוס דורש אישור', () {
    for (final combo in [
      'ctrl+space',
      'ctrl+escape',
      'ctrl+shift+escape',
      'ctrl+alt+delete',
    ]) {
      final result = assess(combo);
      expect(result.isBlocked, isFalse, reason: combo);
      expect(result.isFree, isFalse, reason: combo);
    }
  });

  test('צירופים קבועים שאינם במסך: כלי הפיתוח והגדרות לוח השנה', () {
    expect(assess('ctrl+shift+i').isBlocked, isTrue);
    expect(assess('ctrl+shift+comma').isBlocked, isFalse);
    expect(assess('ctrl+shift+comma').isFree, isFalse);
  });

  test('צירוף שקול לפי הזיהוי בפועל נחשב תפוס', () {
    // Ctrl+Numpad0 מפעיל את Ctrl+0, ו-Ctrl+Shift+= את Ctrl+=.
    for (final (combo, holder) in [
      ('ctrl+numpad0', ShortcutValidator.zoomResetKey),
      ('ctrl+numpadadd', ShortcutValidator.zoomInKey),
      ('ctrl+shift+equal', ShortcutValidator.zoomInKey),
      ('ctrl+plus', ShortcutValidator.zoomInKey),
      ('ctrl+numpadsubtract', ShortcutValidator.zoomOutKey),
    ]) {
      expect(assess(combo).holders, [holder], reason: combo);
    }
    expect(assess('ctrl+numpad5').fixed?.id, 'fixed:tab-by-position');
  });

  test('ברירות המחדל אינן מתנגשות זו בזו', () {
    for (final mac in [false, true]) {
      ShortcutHelper.isMacForTesting = mac;
      final table = ShortcutTable.read();
      for (final key in table.keys) {
        expect(table.conflictsOf(key), isEmpty, reason: 'mac=$mac $key');
      }
    }
  });

  test('הצעות לפעולה בלי קיצור פנויות באמת, מהקצר לארוך', () {
    final offered = freeShortcutsFor(
      'key-shortcut-open-commentators-tab',
      ShortcutTable.read(),
    ).toList();
    expect(offered.first, matches(RegExp(r'^ctrl\+[a-z]$')));
    for (final combo in offered) {
      expect(assess(combo).isFree, isTrue, reason: combo);
    }
  });

  test('הצעות לחצים אינן מזיזות את הסמן בשדה ואינן שמורות למערכת', () {
    expect(
      assess('alt+arrowup').suggestions,
      everyElement(startsWith('ctrl+alt+')),
    );
    expect(assess('f11').suggestions, isNot(contains('alt+f4')));
    expect(assess('ctrl+tab').suggestions, isEmpty);
  });

  test('קיצור דינמי מחזיק בצירוף כמו כל פעולה', () {
    const dynamicShortcut = DynamicShortcut(
      id: 'd1',
      key: 'ctrl+j',
      kind: DynamicShortcutKind.setTextDisplay,
      change: DynamicDisplayChange(nikud: DynamicMarkChange.hide),
    );
    DynamicShortcutRegistry.instance.persist = false;
    addTearDown(() => DynamicShortcutRegistry.instance.persist = true);
    DynamicShortcutRegistry.instance.replaceAll(const [dynamicShortcut]);
    expect(assess('ctrl+j').holders, [dynamicShortcut.settingKey]);
  });

  group('ShortcutTable', () {
    test('"שונה" הוא רק ערך שהמשתמש נתן ושונה מברירת המחדל', () async {
      expect(ShortcutTable.read().isChanged(_history), isFalse);
      await Settings.setValue<String>(_history, 'ctrl+h');
      expect(ShortcutTable.read().isChanged(_history), isFalse);
      await Settings.setValue<String>(_history, '');
      expect(ShortcutTable.read().isChanged(_history), isTrue);
      await Settings.setValue<String>(_history, 'ctrl+j');
      expect(ShortcutTable.read().isChanged(_history), isTrue);
    });

    test('ברירת מחדל של תוסף שנדחתה אינה נחשבת שינוי של המשתמש', () async {
      final key = ShortcutValidator.pluginShortcutKey('p', 's');
      ShortcutValidator.registerPluginShortcuts({
        key: (
          pluginId: 'p',
          shortcutId: 's',
          label: 'פקודה',
          defaultKey: 'ctrl+k',
          command: 'run',
          contextMenuItemId: null,
        ),
      });
      var table = ShortcutTable.read();
      expect(table.valueOf(key), isEmpty);
      expect(table.isChanged(key), isFalse);

      await Settings.setValue<String>(key, 'ctrl+j');
      table = ShortcutTable.read();
      expect(table.isChanged(key), isTrue);
    });

    test('התנגשות קיימת מדווחת לשני הצדדים', () async {
      await Settings.setValue<String>(_history, 'ctrl+k');
      final table = ShortcutTable.read();
      expect(table.conflictsOf(_history), [_workspace]);
      expect(table.conflictsOf(_workspace), [_history]);
      expect(table.conflictsOf('key-shortcut-open-settings'), isEmpty);
    });
  });
}
