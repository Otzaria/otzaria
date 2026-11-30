import 'package:flutter/widgets.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/plugins/services/plugin_webview_focus.dart';

/// מסנכרן את פוקוס המקלדת הנייטיבי במעבר בין תוסף לממשק המארח.
class PluginWebViewFocusRestorer extends StatefulWidget {
  const PluginWebViewFocusRestorer({
    super.key,
    required this.onRestore,
    this.onReclaim = returnKeyboardToFlutterWhenItOwnsIt,
    required this.child,
  });

  final VoidCallback onRestore;
  final VoidCallback onReclaim;
  final Widget child;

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
    FocusManager.instance.addListener(_onFlutterFocusChanged);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFlutterFocusChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _onFlutterFocusChanged() {
    final focusedContext = FocusManager.instance.primaryFocus?.context;
    if (focusedContext == null ||
        !appIsActiveNow() ||
        !AppWindowKeys.isActiveWindow(context) ||
        !identical(
          AppWindowKeys.of(context),
          AppWindowKeys.of(focusedContext),
        ) ||
        !flutterOwnsKeyboardNow()) {
      return;
    }
    // גם פתיחה בכפתור או אחרי המתנה מעבירה את המקלדת, בלי תלות בקיצור.
    widget.onReclaim();
  }

  bool get _ownsPrimaryFocus =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorStateOfType<PluginWebViewFocusRestorerState>() ==
      this;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !_ownsPrimaryFocus) return;
    widget.onRestore();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
