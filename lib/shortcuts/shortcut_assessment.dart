import 'package:otzaria/shortcuts/catalog/shortcut_action.dart';
import 'package:otzaria/shortcuts/catalog/shortcut_catalog.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_table.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';

/// למה כדאי לשאול לפני ששומרים צירוף שאף פעולה אינה משתמשת בו.
enum ShortcutRisk {
  /// Ctrl+C וכדומה: משמש לעריכת טקסט.
  editing,

  /// מקש בלי Ctrl או Alt: לא פועל בזמן הקלדה, וקל להקיש אותו בטעות.
  typing,

  /// מערכת ההפעלה משתמשת בו, וייתכן שלא יגיע לתוכנה.
  system,
}

/// מה יקרה אם [combo] יינתן לפעולה מסוימת.
class ShortcutAssessment {
  const ShortcutAssessment({
    required this.combo,
    this.supported = true,
    this.systemReserved = false,
    this.fixed,
    this.holders = const [],
    this.risk,
    this.suggestions = const [],
  });

  final String combo;

  /// false: מקש שהתוכנה אינה מזהה, ולכן קיצור כזה לא יפעל לעולם.
  final bool supported;

  /// true: צירוף של מערכת ההפעלה (סגירת חלון, מעבר בין חלונות).
  final bool systemReserved;
  final FixedShortcut? fixed;

  /// הפעולות שיישארו בלי קיצור אם הצירוף יעבור לכאן.
  final List<String> holders;
  final ShortcutRisk? risk;

  /// עד שני צירופים קרובים שאפשר לשמור מיד.
  final List<String> suggestions;

  bool get isBlocked =>
      !supported || systemReserved || fixed?.rule == FixedShortcutRule.blocked;

  /// אפשר לשמור בלי לשאול.
  bool get isFree =>
      !isBlocked && fixed == null && holders.isEmpty && risk == null;
}

/// בודק את [combo] (מנורמל) עבור הפעולה [key]. בלי [key] — האם הוא פנוי בכלל.
ShortcutAssessment assessShortcut(
  String combo, {
  String key = '',
  required ShortcutTable table,
}) {
  final base = _assess(combo, key, table);
  return base.isFree || !base.supported
      ? base
      : ShortcutAssessment(
          combo: combo,
          systemReserved: base.systemReserved,
          fixed: base.fixed,
          holders: base.holders,
          risk: base.risk,
          suggestions: _similarTo(combo, key, table).take(2).toList(),
        );
}

ShortcutAssessment _assess(String combo, String key, ShortcutTable table) {
  if (combo.isEmpty || !ShortcutHelper.isRecognized(combo)) {
    return ShortcutAssessment(combo: combo, supported: false);
  }
  return ShortcutAssessment(
    combo: combo,
    systemReserved: isSystemReserved(combo),
    fixed: ShortcutCatalog.fixedFor(combo),
    holders: table.holdersOf(combo, forKey: key),
    risk: _riskOf(combo, key),
  );
}

// ── מערכת ההפעלה ────────────────────────────────────────────────────────────

/// סגירת החלון, תפריט החלון ומעבר בין חלונות, ב-Windows ובלינוקס.
const _windowCombos = {'alt+f4', 'alt+space', 'alt+tab', 'shift+alt+tab'};

const _systemCombos = {
  'ctrl+space',
  'ctrl+escape',
  'ctrl+shift+escape',
  'ctrl+alt+tab',
  'ctrl+alt+delete',
  'alt+escape',
  'shift+alt+escape',
};

/// ⌘Q סוגר את התוכנה, ו-⌘רווח פותח את Spotlight.
const _macSystemCombos = {'ctrl+q', 'ctrl+space'};

/// צירוף ששייך למערכת ההפעלה ואין לתת אותו לפעולה.
bool isSystemReserved(String combo) => ShortcutHelper.usesMacModifiers
    ? ShortcutValidator.macReservedShortcuts.contains(combo)
    : _windowCombos.contains(combo);

// ── סיכונים ─────────────────────────────────────────────────────────────────

const _editingCombos = {
  'ctrl+a',
  'ctrl+c',
  'ctrl+v',
  'ctrl+x',
  'ctrl+y',
  'ctrl+z',
};

ShortcutRisk? _riskOf(String combo, String key) {
  if (combo == ShortcutTable.defaultOf(key)) return null;
  if (_editingCombos.contains(combo)) return ShortcutRisk.editing;
  final systemCombos = ShortcutHelper.usesMacModifiers
      ? _macSystemCombos
      : _systemCombos;
  if (systemCombos.contains(combo)) return ShortcutRisk.system;
  if (!ShortcutHelper.isBlockedWhileEditing(combo)) return null;
  // חצים הם המקשים הרגילים של אזור הקריאה, שפועל רק כשהספר בפוקוס.
  final readerArrow =
      ShortcutValidator.readerShortcutKeys.contains(key) &&
      combo.startsWith('arrow');
  return readerArrow ? null : ShortcutRisk.typing;
}

// ── הצעות ───────────────────────────────────────────────────────────────────

/// Alt+Shift אחרון: ב-Windows הוא גם מחליף את שפת המקלדת.
const _suggestedModifiers = [
  'ctrl',
  'ctrl+shift',
  'alt',
  'ctrl+alt',
  'shift+alt',
];

/// מקשים ש-Ctrl ו-Shift איתם מזיזים את הסמן ומסמנים טקסט בכל שדה.
const _textNavigationKeys = {
  'arrowup',
  'arrowdown',
  'arrowleft',
  'arrowright',
  'home',
  'end',
  'backspace',
  'delete',
  'insert',
};

/// צירופים פנויים עם אותו מקש ראשי.
Iterable<String> _similarTo(
  String combo,
  String key,
  ShortcutTable table,
) sync* {
  final mainKey = combo.split('+').last;
  for (final modifiers in _suggestedModifiers) {
    if (modifiers != 'alt' &&
        modifiers != 'ctrl+alt' &&
        _textNavigationKeys.contains(mainKey)) {
      continue;
    }
    final candidate = '$modifiers+$mainKey';
    if (candidate != combo && _assess(candidate, key, table).isFree) {
      yield candidate;
    }
  }
}

/// צירופים פנויים לפעולה בלי קיצור, מהקצר לארוך.
Iterable<String> freeShortcutsFor(String key, ShortcutTable table) sync* {
  for (final modifiers in const ['ctrl', 'ctrl+shift', 'alt']) {
    for (final letter in 'abcdefghijklmnopqrstuvwxyz'.split('')) {
      final candidate = '$modifiers+$letter';
      if (_assess(candidate, key, table).isFree) yield candidate;
    }
  }
}
