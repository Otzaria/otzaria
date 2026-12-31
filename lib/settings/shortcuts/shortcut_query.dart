import 'package:otzaria/search/utils/hebrew_layout_suggestion.dart';
import 'package:otzaria/settings/search/settings_search_models.dart';
import 'package:otzaria/shortcuts/key_map.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';

/// שאילתת חיפוש בקיצורים: מילים, או צירוף מקשים שנכתב ("ctrl b", "קונטרול").
class ShortcutQuery {
  ShortcutQuery(String raw)
    : _words = _wordsOf(raw).toList(),
      _isGeneric = _allWordsOf(raw).any(_genericWords.contains),
      _keys = _parseKeys(raw.toLowerCase());

  final List<String> _words;

  /// נכתב רק "קיצורים" וכדומה: כל הפעולות מתאימות.
  final bool _isGeneric;
  final ({Set<String> modifiers, String? main})? _keys;

  /// נכתבו מקשים, ולא מילה או אות שהיא גם מקש.
  bool get isKeys {
    final keys = _keys;
    return keys != null &&
        (keys.modifiers.isNotEmpty || _functionKey.hasMatch(keys.main!));
  }

  /// הצירוף השלם שנכתב, מנורמל. null כשנכתבו מילים או רק מקשי צירוף.
  String? get combo {
    final keys = _keys;
    final main = keys?.main;
    if (keys == null || main == null) return null;
    final isFunctionKey = _functionKey.hasMatch(main);
    if (keys.modifiers.isEmpty && !isFunctionKey) return null;
    return ShortcutHelper.normalizeShortcut(
      [...keys.modifiers, main].join('+'),
    );
  }

  bool matchesTexts(Iterable<String> normalizedTexts) =>
      (_words.isNotEmpty || _isGeneric) &&
      _words.every((word) => _containsWord(normalizedTexts, word));

  /// [combos] הם צירופים מנורמלים. צירוף שלם מתאים לכל מי שאותה הקשה מפעילה.
  bool matchesCombos(Iterable<String> combos) {
    final keys = _keys;
    return keys != null && combos.any((combo) => _matches(keys, combo));
  }

  static bool _matches(
    ({Set<String> modifiers, String? main}) typed,
    String combo,
  ) {
    if (combo.isEmpty) return false;
    final typedMain = typed.main;
    if (typedMain != null && typed.modifiers.isNotEmpty) {
      final keystrokes = ShortcutHelper.keystrokesOf(
        [...typed.modifiers, typedMain].join('+'),
      );
      return ShortcutHelper.keystrokesOf(combo).any(keystrokes.contains);
    }
    final parts = combo.split('+');
    final modifiers = parts.take(parts.length - 1).toSet();
    return typedMain == null
        ? modifiers.containsAll(typed.modifiers)
        : parts.last == typedMain;
  }

  // ── מילים ─────────────────────────────────────────────────────────────

  /// מילים שמתארות את המסך כולו ולא פעולה מסוימת.
  static const _genericWords = {
    'קיצור',
    'קיצורי',
    'קיצורים',
    'צירוף',
    'מקש',
    'מקשים',
    'מקלדת',
    'shortcut',
    'shortcuts',
    'keyboard',
  };

  static Iterable<String> _allWordsOf(String raw) =>
      SettingsSearchEntry.normalize(raw)
          .split(_separators)
          .where((word) => word.isNotEmpty);

  static Iterable<String> _wordsOf(String raw) =>
      _allWordsOf(raw).where((word) => !_genericWords.contains(word));

  static final _separators = RegExp(r'[\s,;:/+]+');
  static final _functionKey = RegExp(r'^f\d+$');
  static const _hebrewPrefixes = 'והבלמשכ';

  /// "לספרייה" מוצא גם "ספרייה".
  static bool _containsWord(Iterable<String> texts, String word) {
    if (texts.any((text) => text.contains(word))) return true;
    if (word.length < 4 || !_hebrewPrefixes.contains(word[0])) return false;
    final stem = word.substring(1);
    return texts.any((text) => text.contains(stem));
  }

  // ── צירוף ─────────────────────────────────────────────────────────────

  static const _modifierNames = {
    'ctrl': 'ctrl',
    'control': 'ctrl',
    'קונטרול': 'ctrl',
    'קונטרל': 'ctrl',
    'cmd': 'ctrl',
    'command': 'ctrl',
    'קומנד': 'ctrl',
    '⌘': 'ctrl',
    'shift': 'shift',
    'שיפט': 'shift',
    '⇧': 'shift',
    'alt': 'alt',
    'אלט': 'alt',
    'option': 'alt',
    '⌥': 'alt',
  };

  static const _keyNames = {
    ',': 'comma',
    '.': 'period',
    '/': 'slash',
    '-': 'minus',
    '=': 'equal',
    ';': 'semicolon',
    "'": 'quote',
    '[': 'bracketleft',
    ']': 'bracketright',
    r'\': 'backslash',
    '`': 'backquote',
    'esc': 'escape',
    'del': 'delete',
    'pgup': 'pageup',
    'pgdn': 'pagedown',
    'up': 'arrowup',
    'down': 'arrowdown',
    'left': 'arrowleft',
    'right': 'arrowright',
    '↑': 'arrowup',
    '↓': 'arrowdown',
    '←': 'arrowleft',
    '→': 'arrowright',
    'אנטר': 'enter',
    'רווח': 'space',
  };

  static const _phrases = {
    'page up': 'pageup',
    'page down': 'pagedown',
    'numpad ': 'numpad',
    'חץ למעלה': 'arrowup',
    'חץ למטה': 'arrowdown',
    'חץ שמאלה': 'arrowleft',
    'חץ ימינה': 'arrowright',
  };

  static final _letter = RegExp(r'^[a-z]$');

  /// null אם יש בשאילתה משהו שאינו מקש.
  static ({Set<String> modifiers, String? main})? _parseKeys(String raw) {
    var text = raw.trim();
    for (final MapEntry(:key, :value) in _phrases.entries) {
      text = text.replaceAll(key, value);
    }
    final modifiers = <String>{};
    String? main;
    if (text.endsWith('++')) {
      main = 'plus';
      text = text.substring(0, text.length - 2);
    }
    final others = <String>[];
    for (final token in text.split(RegExp(r'[\s+]+'))) {
      if (token.isEmpty) continue;
      final modifier = _modifierNames[token];
      modifier == null ? others.add(token) : modifiers.add(modifier);
    }
    for (var token in others) {
      // "קונטרול ל": האות העברית היא המקש שבמקומה, K.
      if (modifiers.isNotEmpty) token = qwertyKeyForHebrew(token) ?? token;
      final key = _keyNames[token] ?? token;
      if (main != null ||
          !(_letter.hasMatch(key) || KeyMap.keyFor(key) != null)) {
        return null;
      }
      main = key;
    }
    return modifiers.isEmpty && main == null
        ? null
        : (modifiers: modifiers, main: main);
  }
}
