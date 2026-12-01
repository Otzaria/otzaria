import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Ownership of a configured shortcut after its initial key-down was handled.
/// Commands run once; reader navigation may keep its existing repeat behavior.
class ConfiguredShortcutClaim {
  const ConfiguredShortcutClaim({this.onHeldEvent});

  final ValueChanged<KeyEvent>? onHeldEvent;
}

/// Lets a focused reader offer a key to its existing screen command handler
/// before a SelectionArea or caret consumes the same physical arrow.
class ConfiguredShortcutScope extends InheritedWidget {
  const ConfiguredShortcutScope({
    super.key,
    required this.onKeyDown,
    required super.child,
  });

  /// Handles a matching configured command once and returns its ownership.
  /// A known but unavailable command also claims the key without performing it.
  /// Fixed navigation keys are outside this scope.
  final ConfiguredShortcutClaim? Function(KeyDownEvent event) onKeyDown;

  static ConfiguredShortcutClaim? claim(
    BuildContext context,
    KeyDownEvent event,
  ) {
    ConfiguredShortcutClaim? result;
    context.visitAncestorElements((element) {
      final widget = element.widget;
      if (widget is ConfiguredShortcutScope) {
        result = widget.onKeyDown(event);
      }
      return result == null;
    });
    return result;
  }

  @override
  bool updateShouldNotify(ConfiguredShortcutScope oldWidget) => false;
}
