import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// שומר בחירה כשהחלון מאבד פוקוס או כאשר הקורא מוסתר.
class KeepSelectionOnWindowBlurFocusNode extends FocusNode {
  KeepSelectionOnWindowBlurFocusNode({super.debugLabel});

  bool _preserveSelectionWhileInactive = false;
  bool _preserveSelectionWhilePageHidden = false;

  /// יש לשחרר רק אחרי החלת הפוקוס בכרטיסייה שחזרה לתצוגה.
  set preserveSelectionWhileInactive(bool value) {
    if (_preserveSelectionWhileInactive == value) return;
    _preserveSelectionWhileInactive = value;
    if (!value && parent != null) notifyListeners();
  }

  set preserveSelectionWhilePageHidden(bool value) {
    if (_preserveSelectionWhilePageHidden == value) return;
    _preserveSelectionWhilePageHidden = value;
    if (!value && parent != null) notifyListeners();
  }

  @override
  void notifyListeners() {
    if ((_preserveSelectionWhileInactive ||
            _preserveSelectionWhilePageHidden) &&
        !hasFocus) {
      return;
    }
    if (SchedulerBinding.instance.lifecycleState == AppLifecycleState.resumed &&
        FocusManager.instance.primaryFocus == FocusManager.instance.rootScope) {
      return;
    }
    super.notifyListeners();
  }
}

/// מחזיק [KeepSelectionOnWindowBlurFocusNode] למקומות שבונים אזור בחירה לכל
/// פריט, ואין להם State יחיד שיחזיק צומת לכל אחד.
class KeepSelectionOnWindowBlurFocus extends StatefulWidget {
  const KeepSelectionOnWindowBlurFocus({super.key, required this.builder});

  final Widget Function(FocusNode focusNode) builder;

  @override
  State<KeepSelectionOnWindowBlurFocus> createState() =>
      _KeepSelectionOnWindowBlurFocusState();
}

class _KeepSelectionOnWindowBlurFocusState
    extends State<KeepSelectionOnWindowBlurFocus> {
  final _focusNode = KeepSelectionOnWindowBlurFocusNode();

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_focusNode);
}
