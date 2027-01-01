import 'dart:async';

import 'package:flutter/foundation.dart';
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
/// נשמר מיד, ואחרי השמירה מוצגת הודעה עם "בטל".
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
  /// false = פעולה נוספת תפסה בינתיים את הצירוף, ויש לשאול עליו שוב.
  Future<bool> save(String key, String label, ShortcutChoice choice) async {
    switch (choice) {
      case ShortcutCleared():
        await _save(
          label: label,
          () => ShortcutChange.clear(key),
          () => _text(SettingsMessages.shortcutRemoved, {
            'action': _quoted(label),
          }),
        );
        return true;
      case ShortcutChosen(:final combo, :final takenFrom):
        List<String>? taken = const [];
        await _save(
          label: label,
          () {
            taken = ShortcutChange.takenNow(key, combo, approved: takenFrom);
            return switch (taken) {
              null => null,
              final taken => ShortcutChange.assign(
                key,
                combo,
                takenFrom: taken,
              ),
            };
          },
          () => _savedMessage(label, combo, taken!),
          unchanged: () => _text(SettingsMessages.shortcutUnchanged, {
            'keys': isolatedShortcut(combo),
            'action': _quoted(label),
          }),
        );
        return taken != null;
    }
  }

  /// מחזיר לברירת המחדל. כשהיא תפוסה לא משנה כלום ומחזיר אותה, כדי שהשורה
  /// תשאל עליה כמו על צירוף שהוקלט.
  Future<String?> resetToDefault(String key, String label) async {
    final combo = ShortcutTable.defaultOf(key);
    var isTaken = false;
    await _save(
      label: label,
      () {
        isTaken =
            combo.isNotEmpty &&
            !assessShortcut(
              combo,
              key: key,
              table: ShortcutTable.read(),
            ).isFree;
        return isTaken ? null : ShortcutChange.toDefault(key);
      },
      () => _text(SettingsMessages.shortcutBackToDefault, {
        'action': _quoted(label),
        'keys': combo.isEmpty ? _text('בלי קיצור') : isolatedShortcut(combo),
      }),
    );
    return isTaken ? combo : null;
  }

  Future<void> resetAll(int changedCount) async {
    final shown = ShortcutChange.resetAll();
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
    var isStale = false;
    await _save(
      label: _text('איפוס כל הקיצורים'),
      () {
        final reset = ShortcutChange.resetAll();
        isStale = !mapEquals(reset.before, shown.before);
        return isStale ? null : reset;
      },
      () {
        final table = ShortcutTable.read();
        final conflicts = [
          for (final key in table.keys)
            if (table.conflictsOf(key).isNotEmpty)
              _quoted(_text(table.nameOf(key))),
        ];
        return conflicts.isEmpty
            ? _text(SettingsMessages.shortcutsReset)
            : _text(SettingsMessages.shortcutsResetWithConflicts, {
                'actions': conflicts.join(', '),
              });
      },
    );
    if (isStale) _reportError(SettingsMessages.shortcutsChangedMeanwhile);
  }

  /// הבחירה לא נשמרה, והמשתמש כבר אינו בשורה כדי לענות על השאלה.
  void reportNotSaved(String label) => _reportError(
    SettingsMessages.shortcutTakenMeanwhile,
    {'action': _quoted(label)},
  );

  /// מבטל את השינוי האחרון שאפשר עוד לבטל, גם אחרי שההודעה שלו נעלמה.
  Future<void> undoLast() =>
      _undo(() => ShortcutUndoHistory.undoLast(_settings));

  /// יוצר קיצור דינמי, או עורך את [existing].
  Future<void> editDynamic([DynamicShortcut? existing]) async {
    if (existing == null && _hasMaxDynamic) {
      _reportError(SettingsMessages.dynamicShortcutsLimit);
      return;
    }
    await showDynamicShortcutDialog(
      _context,
      initial: existing,
      onSave: _saveDynamic,
    );
  }

  /// [base] הוא מה שהיה שמור כשהעריכה התחילה. אם הוא השתנה או נמחק בינתיים
  /// דבר לא נשמר, כדי שהטיוטה לא תדרוס את השינוי ההוא בלי ידיעת המשתמש.
  Future<DynamicSaveResult> _saveDynamic(
    DynamicShortcut shortcut, {
    required DynamicShortcut? base,
    required List<String> takenFrom,
  }) async {
    var result = DynamicSaveResult.failed;
    var taken = const <String>[];
    await _save(
      label: shortcut.describe(),
      () {
        final current = DynamicShortcutRegistry.instance.byId(shortcut.id);
        if (current != base) {
          result = DynamicSaveResult.changedMeanwhile;
          return null;
        }
        if (current == null && _hasMaxDynamic) {
          result = DynamicSaveResult.limitReached;
          return null;
        }
        // עריכת התצוגה בלבד אינה צריכה אישור על התנגשות שהייתה שם קודם.
        final holders = shortcut.key == base?.key && takenFrom.isEmpty
            ? const <String>[]
            : ShortcutChange.takenNow(
                shortcut.settingKey,
                shortcut.key,
                approved: takenFrom,
              );
        if (holders == null) {
          result = DynamicSaveResult.keysTaken;
          return null;
        }
        result = DynamicSaveResult.saved;
        taken = holders;
        return ShortcutChange.putDynamic(shortcut, takenFrom: holders);
      },
      () => taken.isEmpty
          ? _text(SettingsMessages.dynamicShortcutSaved, {
              'keys': isolatedShortcut(shortcut.key),
            })
          : _movedMessage(shortcut.describe(), shortcut.key, taken),
      onFailed: () => result = DynamicSaveResult.failed,
    );
    return result;
  }

  static bool get _hasMaxDynamic =>
      DynamicShortcutRegistry.instance.shortcuts.length >=
      DynamicShortcutRegistry.maxShortcuts;

  Future<void> removeDynamic(DynamicShortcut shortcut) => _save(
    label: shortcut.describe(),
    () => ShortcutChange.removeDynamic(shortcut),
    () => _text(SettingsMessages.dynamicShortcutRemoved, {
      'action': _quoted(shortcut.describe()),
    }),
  );

  /// שומר, ורק אחרי שהשמירה הצליחה מודיע [message] עם "בטל". [label] הוא שם
  /// הפעולה, ו-[unchanged] מוצג כשהכול כבר היה שמור כך.
  Future<void> _save(
    ShortcutChange? Function() resolve,
    String Function() message, {
    String? label,
    String Function()? unchanged,
    void Function()? onFailed,
  }) async {
    final ShortcutChange? change;
    try {
      change = await ShortcutUndoHistory.save(
        _settings,
        resolve,
        label: label,
      );
    } catch (_) {
      // הפרטים נרשמים ב-SettingsBloc.
      _reportError(SettingsMessages.shortcutSaveFailed);
      onFailed?.call();
      return;
    }
    if (change == null) return;
    if (change.isEmpty) {
      UiSnack.show((unchanged ?? message)(), window: _window);
      return;
    }
    final saved = change;
    UiSnack.showWithAction(
      message: message(),
      actionLabel: _text(SettingsMessages.shortcutUndo),
      window: _window,
      duration: const Duration(seconds: 6),
      onAction: () {
        if (_settings.isClosed) return;
        unawaited(_undo(() => ShortcutUndoHistory.undo(_settings, saved)));
      },
    );
  }

  Future<void> _undo(Future<ShortcutUndo> Function() undo) async {
    final ShortcutUndo result;
    try {
      result = await undo();
    } catch (_) {
      // הפרטים נרשמים ב-SettingsBloc.
      _reportError(SettingsMessages.shortcutSaveFailed);
      return;
    }
    switch (result.status) {
      case ShortcutUndoStatus.undone:
        final label = result.label;
        UiSnack.show(
          label == null
              ? _text(SettingsMessages.shortcutUndone)
              : _text(SettingsMessages.shortcutUndoneFor, {
                  'action': _quoted(label),
                }),
          window: _window,
        );
      case ShortcutUndoStatus.stale:
        _reportError(SettingsMessages.shortcutUndoStale);
      case ShortcutUndoStatus.nothing:
        break;
    }
  }

  void _reportError(String message, [Map<String, Object?>? args]) =>
      UiSnack.showError(_text(message, args), window: _window);

  String _savedMessage(String label, String combo, List<String> takenFrom) =>
      takenFrom.isNotEmpty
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
