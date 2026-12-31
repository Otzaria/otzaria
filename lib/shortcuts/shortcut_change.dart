import 'package:flutter/foundation.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_registry.dart';
import 'package:otzaria/shortcuts/shortcut_table.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/shortcuts/stored_shortcut.dart';

/// שינוי אחד של קיצורים, עם כל מה שצריך כדי לבטל אותו. מצלם את המצב שיש לחזור
/// אליו, ולכן נבנה רק בתוך `ChangeShortcuts.resolve`, רגע לפני השמירה.
class ShortcutChange {
  ShortcutChange._({required this.after, this.dynamicAfter})
    : before = {for (final key in after.keys) key: StoredShortcut.read(key)},
      dynamicBefore = dynamicAfter == null
          ? null
          : DynamicShortcutRegistry.instance.shortcuts {
    final table = ShortcutTable.read();
    for (final key in _changedKeys) {
      final combo = table.valueOf(key);
      if (combo.isEmpty) continue;
      _comboBefore[key] = combo;
      _holdersBefore[key] = table.holdersOf(combo, forKey: key).toSet();
    }
  }

  /// נותן את [combo] לפעולה [key], ולוקח אותו מ-[takenFrom].
  factory ShortcutChange.assign(
    String key,
    String combo, {
    Iterable<String> takenFrom = const [],
  }) => ShortcutChange._of({
    key: combo,
    for (final holder in takenFrom) holder: '',
  });

  /// מחזיר את [key] לברירת המחדל שלו. ברירת מחדל של תוסף עלולה להידחות, ולכן
  /// היא נשמרת כבחירה.
  factory ShortcutChange.toDefault(String key) =>
      ShortcutValidator.pluginShortcuts.containsKey(key)
      ? ShortcutChange.assign(key, ShortcutTable.defaultOf(key))
      : ShortcutChange._(after: {key: StoredShortcut.unset});

  factory ShortcutChange.clear(String key) => ShortcutChange._of({key: ''});

  /// מחזיר לברירת המחדל את כל מה שנשמר, גם של תוספים. הדינמיים לא משתנים.
  factory ShortcutChange.resetAll() => ShortcutChange._(
    after: {
      for (final key in ShortcutValidator.shortcutKeys)
        if (!ShortcutTable.isDynamic(key) &&
            StoredShortcut.read(key) != StoredShortcut.unset)
          key: StoredShortcut.unset,
    },
  );

  /// שומר את [shortcut] הדינמי (חדש או קיים), ולוקח את הצירוף מ-[takenFrom].
  factory ShortcutChange.putDynamic(
    DynamicShortcut shortcut, {
    Iterable<String> takenFrom = const [],
  }) {
    final current = DynamicShortcutRegistry.instance.shortcuts;
    return ShortcutChange._of(
      {for (final holder in takenFrom) holder: ''},
      dynamicShortcuts: current.any((item) => item.id == shortcut.id)
          ? [
              for (final item in current)
                item.id == shortcut.id ? shortcut : item,
            ]
          : [...current, shortcut],
    );
  }

  factory ShortcutChange.removeDynamic(DynamicShortcut shortcut) =>
      ShortcutChange._of(
        const {},
        dynamicShortcuts: [
          for (final item in DynamicShortcutRegistry.instance.shortcuts)
            if (item.id != shortcut.id) item,
        ],
      );

  factory ShortcutChange._of(
    Map<String, String> combos, {
    List<DynamicShortcut>? dynamicShortcuts,
  }) {
    final dynamicCombos = {
      for (final MapEntry(:key, :value) in combos.entries)
        if (ShortcutTable.isDynamic(key)) key: value,
    };
    if (dynamicCombos.isNotEmpty) {
      dynamicShortcuts = [
        for (final item
            in dynamicShortcuts ?? DynamicShortcutRegistry.instance.shortcuts)
          item.copyWith(key: dynamicCombos[item.settingKey]),
      ];
    }
    return ShortcutChange._(
      after: {
        for (final MapEntry(:key, :value) in combos.entries)
          if (!ShortcutTable.isDynamic(key)) key: _storedFor(key, value),
      },
      dynamicAfter: dynamicShortcuts,
    );
  }

  /// ערך ששווה לברירת המחדל לא נשמר, כדי שהפעולה תמשיך לעקוב אחריה, חוץ
  /// ממקום שבו ברירת מחדל שלא נבחרה במפורש עלולה להידחות.
  static StoredShortcut _storedFor(String key, String combo) =>
      combo == ShortcutTable.defaultOf(key) &&
          !ShortcutValidator.pluginShortcuts.containsKey(key) &&
          !ShortcutValidator.yieldsDefaultToPlugins(key)
      ? StoredShortcut.unset
      : StoredShortcut.value(key, combo);

  /// הפעולות שמחזיקות עכשיו ב-[combo] ויישארו בלעדיו כש-[key] יקבל אותו. `null`
  /// כשאחת מהן אינה ב-[approved]: היא תפסה אותו אחרי שהמשתמש אישר.
  static List<String>? takenNow(
    String key,
    String combo, {
    required List<String> approved,
  }) {
    final holders = ShortcutTable.read().holdersOf(combo, forKey: key);
    return holders.every(approved.contains) ? holders : null;
  }

  /// אין מה לשמור: הכול כבר במצב המבוקש.
  bool get isEmpty =>
      after.entries.every((entry) => before[entry.key] == entry.value) &&
      (dynamicAfter == null || listEquals(dynamicBefore, dynamicAfter));

  final Map<String, StoredShortcut> before;
  final Map<String, StoredShortcut> after;

  /// הרשימה כולה, כדי שביטול מחיקה יחזיר את הקיצור למקומו. null = לא השתנתה.
  final List<DynamicShortcut>? dynamicBefore;
  final List<DynamicShortcut>? dynamicAfter;

  final Map<String, String> _comboBefore = {};
  final Map<String, Set<String>> _holdersBefore = {};

  Set<String> get _changedKeys => {
    ...after.keys,
    for (final shortcut in {...?dynamicBefore, ...?dynamicAfter})
      shortcut.settingKey,
  };

  /// השינוי שמחזיר את המצב הקודם. `null` אם משהו מזה השתנה בינתיים (למשל בחלון
  /// אחר) או שהצירוף הקודם כבר ניתן לפעולה אחרת.
  ShortcutChange? reverted() => _canUndo
      ? ShortcutChange._(after: before, dynamicAfter: dynamicBefore)
      : null;

  /// ברירת מחדל של תוסף שלא נשמר לה ערך מפנה את הצירוף לכל קיצור אחר.
  static bool _yieldsByItself(String key) =>
      ShortcutValidator.pluginShortcuts.containsKey(key) &&
      StoredShortcut.read(key) == StoredShortcut.unset;

  bool get _canUndo {
    final changedElsewhere =
        after.entries.any(
          (entry) => StoredShortcut.read(entry.key) != entry.value,
        ) ||
        (dynamicAfter != null &&
            !listEquals(
              DynamicShortcutRegistry.instance.shortcuts,
              dynamicAfter,
            ));
    if (changedElsewhere) return false;
    final table = ShortcutTable.read();
    final changed = _changedKeys;
    return _comboBefore.entries.every(
      (entry) => table
          .holdersOf(entry.value, forKey: entry.key)
          .every(
            (holder) =>
                changed.contains(holder) ||
                _holdersBefore[entry.key]!.contains(holder) ||
                _yieldsByItself(holder),
          ),
    );
  }
}
