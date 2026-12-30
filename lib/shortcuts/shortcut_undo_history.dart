import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/shortcuts/shortcut_change.dart';

/// השינויים האחרונים בקיצורים שאפשר עוד לבטל, גם אחרי שההודעה נעלמה.
abstract final class ShortcutUndoHistory {
  static const int _maxChanges = 20;
  static final List<ShortcutChange> _changes = [];

  static bool get isEmpty => _changes.isEmpty;

  static void add(ShortcutChange change) {
    _changes.add(change);
    if (_changes.length > _maxChanges) _changes.removeAt(0);
  }

  /// מבטל את [change] עצמו.
  static bool undo(
    ShortcutChange change,
    void Function(SettingsEvent event) dispatch,
  ) {
    _changes.remove(change);
    return change.undo(dispatch);
  }

  /// מבטל את השינוי האחרון שאפשר לבטל. שינוי שכבר אי אפשר לבטל נשכח.
  static bool undoLast(void Function(SettingsEvent event) dispatch) {
    while (_changes.isNotEmpty) {
      if (_changes.removeLast().undo(dispatch)) return true;
    }
    return false;
  }

  static void clear() => _changes.clear();
}
