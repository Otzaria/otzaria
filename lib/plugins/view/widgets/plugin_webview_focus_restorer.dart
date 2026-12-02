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
  static final _restorers = <PluginWebViewFocusRestorerState>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_restorers.isEmpty) {
      FocusManager.instance.addListener(_onFlutterFocusChanged);
    }
    _restorers.add(this);
  }

  @override
  void dispose() {
    _restorers.remove(this);
    if (_restorers.isEmpty) {
      FocusManager.instance.removeListener(_onFlutterFocusChanged);
    }
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  static void _onFlutterFocusChanged() {
    final focusedContext = FocusManager.instance.primaryFocus?.context;
    if (focusedContext == null ||
        !appIsActiveNow() ||
        !AppWindowKeys.isActiveWindow(focusedContext) ||
        !flutterOwnsKeyboardNow()) {
      return;
    }
    // כמה מופעי תוסף בחלון חולקים יעד נייטיבי אחד.
    for (final restorer in _restorers) {
      if (AppWindowKeys.isActiveWindow(restorer.context)) {
        restorer.widget.onReclaim();
        return;
      }
    }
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
