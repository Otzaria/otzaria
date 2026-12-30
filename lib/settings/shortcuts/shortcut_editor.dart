import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/messages/settings_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/settings/engine/settings_engine_exports.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/shortcuts/dynamic_shortcut_dialog.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_registry.dart';
import 'package:otzaria/shortcuts/shortcut_assessment.dart';
import 'package:otzaria/shortcuts/shortcut_change.dart';
import 'package:otzaria/shortcuts/shortcut_table.dart';
import 'package:otzaria/shortcuts/shortcut_undo_history.dart';
import 'package:otzaria/shortcuts/view/shortcut_label.dart';
import 'package:otzaria/shortcuts/view/shortcut_recorder.dart';
import 'package:otzaria/widgets/dialogs/app_dialogs.dart';

/// הפעולות של מסך הקיצורים: הקלטה, העברה, הסרה, ברירת מחדל ואיפוס. כל שינוי
/// נשמר מיד ומודיע עם "בטל".
class ShortcutEditor {
  ShortcutEditor(this._context)
    : _settings = _context.read<SettingsBloc>(),
      _window = AppWindowKeys.of(_context),
      _language = SettingsTextScope.languageOfStatic(_context);

  final BuildContext _context;
  final SettingsBloc _settings;
  final AppWindowKeys _window;
  final SettingsLanguage _language;

  /// שומר את מה שנבחר בהקלטה. [label] הוא שם הפעולה כפי שהוא מוצג בשורה.
  void save(String key, String label, ShortcutChoice choice) {
    final current = ShortcutTable.read().valueOf(key);
    switch (choice) {
      case ShortcutCleared():
        _apply(
          ShortcutChange.clear(key),
          _text(SettingsMessages.shortcutRemoved, {'action': _quoted(label)}),
        );
      case ShortcutChosen(:final combo, :final takenFrom)
          when combo == current && takenFrom.isEmpty:
        UiSnack.show(
          _text(SettingsMessages.shortcutUnchanged, {
            'keys': isolatedShortcut(combo),
            'action': _quoted(label),
          }),
          window: _window,
        );
      case ShortcutChosen(:final combo, :final takenFrom):
        _apply(
          ShortcutChange.assign(key, combo, takenFrom: takenFrom),
          _savedMessage(key, label, combo, takenFrom),
        );
    }
  }

  /// מחזיר לברירת המחדל. כשהיא תפוסה לא משנה כלום ומחזיר אותה, כדי שהשורה
  /// תשאל עליה כמו על צירוף שהוקלט.
  String? resetToDefault(String key, String label) {
    final combo = ShortcutTable.defaultOf(key);
    if (combo.isNotEmpty) {
      final assessment = assessShortcut(
        combo,
        key: key,
        table: ShortcutTable.read(),
      );
      if (!assessment.isFree) return combo;
    }
    _apply(
      ShortcutChange.assign(key, combo),
      _text(SettingsMessages.shortcutBackToDefault, {
        'action': _quoted(label),
        'keys': combo.isEmpty ? _text('בלי קיצור') : isolatedShortcut(combo),
      }),
    );
    return null;
  }

  Future<void> resetAll(int changedCount) async {
    final confirmed = await showWarningDialog(
      context: _context,
      title: _text('איפוס קיצורי מקשים?'),
      content: _text(
        'כל הקיצורים ששינית ({count}) יחזרו לברירת המחדל, גם אלה של תוספים. הקיצורים הדינמיים לא ישתנו.',
        {'count': changedCount},
      ),
      cancelText: _text('ביטול'),
      confirmText: _text('איפוס'),
    );
    if (confirmed != true) return;
    final table = ShortcutTable.afterReset();
    final conflicts = [
      for (final key in table.keys)
        if (table.conflictsOf(key).isNotEmpty)
          _quoted(_text(table.nameOf(key))),
    ];
    _apply(
      ShortcutChange.resetAll(),
      conflicts.isEmpty
          ? _text(SettingsMessages.shortcutsReset)
          : _text(SettingsMessages.shortcutsResetWithConflicts, {
              'actions': conflicts.join(', '),
            }),
    );
  }

  /// מבטל את השינוי האחרון שאפשר עוד לבטל, גם אחרי שההודעה שלו נעלמה.
  void undoLast() => _reportUndo(ShortcutUndoHistory.undoLast(_settings.add));

  /// יוצר קיצור דינמי, או עורך את [existing].
  Future<void> editDynamic([DynamicShortcut? existing]) async {
    if (existing == null &&
        DynamicShortcutRegistry.instance.shortcuts.length >=
            DynamicShortcutRegistry.maxShortcuts) {
      UiSnack.showError(
        _text(SettingsMessages.dynamicShortcutsLimit),
        window: _window,
      );
      return;
    }
    final result = await showDynamicShortcutDialog(_context, initial: existing);
    if (result == null) return;
    final (:shortcut, :takenFrom) = result;
    if (shortcut == existing && takenFrom.isEmpty) return;
    _apply(
      ShortcutChange.putDynamic(shortcut, takenFrom: takenFrom),
      takenFrom.isEmpty
          ? _text(SettingsMessages.dynamicShortcutSaved, {
              'keys': isolatedShortcut(shortcut.key),
            })
          : _movedMessage(shortcut.describe(), shortcut.key, takenFrom),
    );
  }

  void removeDynamic(DynamicShortcut shortcut) => _apply(
    ShortcutChange.removeDynamic(shortcut),
    _text(SettingsMessages.dynamicShortcutRemoved, {
      'action': _quoted(shortcut.describe()),
    }),
  );

  void _apply(ShortcutChange change, String message) {
    change.apply(_settings.add);
    ShortcutUndoHistory.add(change);
    UiSnack.showWithAction(
      message: message,
      actionLabel: _text(SettingsMessages.shortcutUndo),
      window: _window,
      duration: const Duration(seconds: 6),
      onAction: () {
        if (_settings.isClosed) return;
        _reportUndo(ShortcutUndoHistory.undo(change, _settings.add));
      },
    );
  }

  void _reportUndo(bool undone) => undone
      ? UiSnack.show(_text(SettingsMessages.shortcutUndone), window: _window)
      : UiSnack.showError(
          _text(SettingsMessages.shortcutUndoStale),
          window: _window,
        );

  String _savedMessage(
    String key,
    String label,
    String combo,
    List<String> takenFrom,
  ) => takenFrom.isNotEmpty
      ? _movedMessage(label, combo, takenFrom)
      : _text(SettingsMessages.shortcutSaved, {
          'keys': isolatedShortcut(combo),
          'action': _quoted(label),
        });

  String _movedMessage(String label, String combo, List<String> takenFrom) {
    final table = ShortcutTable.read();
    return _text(SettingsMessages.shortcutMoved, {
      'keys': isolatedShortcut(combo),
      'action': _quoted(label),
      'others': takenFrom
          .map((key) => _quoted(_text(table.nameOf(key))))
          .join(', '),
    });
  }

  String _text(String hebrew, [Map<String, Object?>? args]) =>
      resolveSettingsText(hebrew, language: _language, args: args);

  static String _quoted(String name) => '"$name"';
}
