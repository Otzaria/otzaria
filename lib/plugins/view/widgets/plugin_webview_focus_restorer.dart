import 'package:flutter/widgets.dart';
import 'package:otzaria/core/windowing/dialog_owner.dart';

/// מחזיר מקלדת ל-WebView כשהחלון חוזר לחזית והתוסף עדיין ממוקד.
/// השחזור מוגבל ל-[child] כדי לשמור על הקלדה בחלונית אחרת.
class PluginWebViewFocusRestorer extends StatefulWidget {
  const PluginWebViewFocusRestorer({
    super.key,
    required this.onRestore,
    required this.child,
  });

  final VoidCallback onRestore;
  final Widget child;

  /// האם דף של תוסף מחזיק את הפוקוס. הוא מקבל את המקש בעצמו, ומחזיר למארח
  /// Escape שלא השתמש בו (`otzaria_escape_pressed`).
  static bool get pageHasFocus =>
      primaryFocus?.context
          ?.findAncestorStateOfType<PluginWebViewFocusRestorerState>() !=
      null;

  @override
  State<PluginWebViewFocusRestorer> createState() =>
      PluginWebViewFocusRestorerState();
}

class PluginWebViewFocusRestorerState extends State<PluginWebViewFocusRestorer>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool get _ownsPrimaryFocus =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorStateOfType<PluginWebViewFocusRestorerState>() ==
      this;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed ||
        !_ownsPrimaryFocus ||
        DialogOwner.hasCurrentKeyboardDialog(context)) {
      return;
    }
    widget.onRestore();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
