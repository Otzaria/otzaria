import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/shortcuts/shortcut_change.dart';

/// שומר שינויים בקיצורים, וזוכר את האחרונים כדי שאפשר יהיה לבטל אותם גם אחרי
/// שההודעה נעלמה. כל החלונות חולקים אותו, כמו את ההגדרות.
abstract final class ShortcutUndoHistory {
  static const int _maxChanges = 20;
  static final List<_Saved> _changes = [];

  /// השמירות שעוד לא הסתיימו.
  static final Set<Object> _saving = {};

  /// false גם כשהשינוי הראשון עוד נשמר: ביטול שלו ימתין לסוף השמירה.
  static bool get isEmpty => _changes.isEmpty && _saving.isEmpty;

  /// שומר את מה ש-[resolve] מחזיר כשמגיע תורו, ומחזיר את מה שנשמר. [label] הוא
  /// שם הפעולה, להודעת הביטול.
  static Future<ShortcutChange?> save(
    SettingsBloc settings,
    ShortcutChange? Function() resolve, {
    String? label,
  }) async {
    final save = Object();
    _saving.add(save);
    try {
      return await _run(
        settings,
        resolve,
        onSaved: (change) {
          _changes.add((change: change, label: label));
          if (_changes.length > _maxChanges) _changes.removeAt(0);
        },
      );
    } finally {
      _saving.remove(save);
    }
  }

  /// מבטל את [change] עצמו.
  static Future<ShortcutUndo> undo(
    SettingsBloc settings,
    ShortcutChange change,
  ) => _undoFirst(
    settings,
    () => _changes.where((saved) => identical(saved.change, change)).toList(),
  );

  /// מבטל את השינוי האחרון שאפשר לבטל. שינוי שכבר אי אפשר לבטל נשכח.
  static Future<ShortcutUndo> undoLast(SettingsBloc settings) =>
      _undoFirst(settings, () => _changes.reversed.toList());

  static Future<ShortcutUndo> _undoFirst(
    SettingsBloc settings,
    List<_Saved> Function() candidates,
  ) async {
    var result = const ShortcutUndo(ShortcutUndoStatus.nothing);
    late _Saved undone;
    await _run(
      settings,
      () {
        for (final saved in candidates()) {
          final reverted = saved.change.reverted();
          if (reverted != null) {
            undone = saved;
            return reverted;
          }
          _changes.remove(saved);
          result = const ShortcutUndo(ShortcutUndoStatus.stale);
        }
        return null;
      },
      onSaved: (_) {
        _changes.remove(undone);
        result = ShortcutUndo(ShortcutUndoStatus.undone, label: undone.label);
      },
    );
    return result;
  }

  static Future<ShortcutChange?> _run(
    SettingsBloc settings,
    ShortcutChange? Function() resolve, {
    required void Function(ShortcutChange change) onSaved,
  }) {
    final event = ChangeShortcuts(resolve, onSaved: onSaved);
    settings.add(event);
    return event.saved;
  }

  static void clear() {
    _changes.clear();
    _saving.clear();
  }
}

typedef _Saved = ({ShortcutChange change, String? label});

enum ShortcutUndoStatus {
  undone,

  /// לא היה מה לבטל, או שהשינוי כבר בוטל.
  nothing,

  /// הקיצורים השתנו מאז, ולכן אי אפשר להחזיר.
  stale,
}

class ShortcutUndo {
  const ShortcutUndo(this.status, {this.label});

  final ShortcutUndoStatus status;

  /// שם הפעולה שהשינוי שלה בוטל, אם נשמר איתו.
  final String? label;
}
