import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/settings/shortcuts/shortcut_editor.dart';
import 'package:otzaria/settings/shortcuts/shortcut_query.dart';
import 'package:otzaria/shortcuts/shortcut_assessment.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_undo_history.dart';

/// עוטף את שדה החיפוש: צירוף שמוקש בו נעצר כאן ונכנס כשאילתה, במקום להגיע
/// לקיצורים של התוכנה.
class ShortcutKeySearch extends StatelessWidget {
  const ShortcutKeySearch({
    super.key,
    required this.enabled,
    required this.onKeys,
    required this.child,
  });

  /// false: השדה מתנהג כרגיל.
  final bool enabled;

  /// השאילתה שמתארת את הצירוף שהוקש.
  final ValueChanged<String> onKeys;
  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: enabled ? _onKeyEvent : null,
    child: child,
  );

  static const _editingLetters = {'a', 'c', 'v', 'x', 'y', 'z'};
  static const _editingLettersWithShift = {'v', 'z'};
  static const _caretKeys = {
    'arrowleft',
    'arrowright',
    'arrowup',
    'arrowdown',
    'home',
    'end',
    'backspace',
    'delete',
    'insert',
  };

  KeyEventResult _onKeyEvent(FocusNode _, KeyEvent event) {
    // כפתור הניקוי שבתוך השדה מקבל את המקשים שלו כרגיל.
    if (!ShortcutHelper.isEditingText) return KeyEventResult.ignored;
    if (event is KeyUpEvent || ShortcutHelper.isModifierKey(event.logicalKey)) {
      return KeyEventResult.ignored;
    }
    // הקלדה רגילה, וגם תו של AltGr או Option.
    if (ShortcutHelper.shouldIgnoreWhileEditing(
      event,
      preserveModifiedText: ShortcutHelper.usesMacModifiers,
    )) {
      return KeyEventResult.ignored;
    }
    final combo = ShortcutHelper.shortcutFromEvent(event);
    if (!ShortcutHelper.isRecognized(combo) || _belongsToField(combo)) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) onKeys(_queryFor(combo));
    return KeyEventResult.handled;
  }

  static bool _belongsToField(String combo) {
    final parts = combo.split('+');
    final main = parts.last;
    if (main == 'escape' || main == 'tab' || isSystemReserved(combo)) {
      return true;
    }
    if (_caretKeys.contains(main)) {
      // Option+חץ מזיז את הסמן במק; ב-Windows Alt+חץ הוא קיצור.
      return parts.contains('ctrl') ||
          !parts.contains('alt') ||
          ShortcutHelper.usesMacModifiers;
    }
    final letters = parts.contains('shift')
        ? _editingLettersWithShift
        : _editingLetters;
    return letters.contains(main) &&
        parts.contains('ctrl') &&
        !parts.contains('alt');
  }

  /// הצירוף כמו שהוא מוצג במסך, אם החיפוש מבין אותו כך.
  static String _queryFor(String combo) {
    final label = ShortcutHelper.formatShortcutForDisplay(
      combo,
    ).replaceAll('\u200E', '');
    return ShortcutQuery(label).combo == combo ? label : combo;
  }
}

/// Ctrl+Z (⌘Z) מבטל את השינוי האחרון בקיצורים, כל עוד לא מקלידים.
class ShortcutUndoKeys extends StatefulWidget {
  const ShortcutUndoKeys({
    super.key,
    required this.isEnabled,
    required this.child,
  });

  /// נבדק בכל הקשה: המסך נשאר חי גם כשמוצג מסך אחר.
  final bool Function() isEnabled;
  final Widget child;

  @override
  State<ShortcutUndoKeys> createState() => _ShortcutUndoKeysState();
}

class _ShortcutUndoKeysState extends State<ShortcutUndoKeys> {
  final _node = FocusNode(
    debugLabel: 'shortcut_undo_keys',
    canRequestFocus: false,
    skipTraversal: true,
  );

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addLateKeyEventHandler(_onLateKeyEvent);
  }

  @override
  void dispose() {
    FocusManager.instance.removeLateKeyEventHandler(_onLateKeyEvent);
    _node.dispose();
    super.dispose();
  }

  KeyEventResult _onKeyEvent(KeyEvent event) {
    if (ShortcutUndoHistory.isEmpty ||
        ShortcutHelper.isEditingText ||
        !widget.isEnabled() ||
        !ShortcutHelper.matchesShortcut(event, 'ctrl+z')) {
      return KeyEventResult.ignored;
    }
    unawaited(ShortcutEditor(context).undoLast());
    return KeyEventResult.handled;
  }

  /// שורה שנמחקה עם הפוקוס שלה משאירה אותו מעל המסך, ושם המקש אינו עובר כאן.
  KeyEventResult _onLateKeyEvent(KeyEvent event) {
    final focus = FocusManager.instance.primaryFocus;
    final isLost = focus is FocusScopeNode && _node.ancestors.contains(focus);
    return isLost && AppWindowKeys.isActiveWindow(context)
        ? _onKeyEvent(event)
        : KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _node,
    onKeyEvent: (_, event) => _onKeyEvent(event),
    child: widget.child,
  );
}
