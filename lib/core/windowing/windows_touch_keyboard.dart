import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/core/windowing/multiview/view_window_registry.dart';

/// פותח את מקלדת המגע של Windows בנגיעה מפורשת בשדה כתיבה (#6563).
///
/// המנוע של Flutter ל-Windows מתעלם מ-`TextInput.show`, ולכן מקלדת המגע לא
/// עולה כמו בשאר התוכנות. השירות מבחין בין נגיעה מפורשת (אצבע או עט) לבין
/// פוקוס אוטומטי: רק הקשה שנוחתת על שדה ניתן לעריכה ומעבירה אליו את הפוקוס
/// פותחת את המקלדת — גם כשהפוקוס כבר היה בשדה. כשהפוקוס עוזב את שדות הכתיבה
/// המקלדת שנפתחה כך נסגרת. הקריאה בפועל ל-InputPane נעשית ב-runner
/// (windows/runner/touch_keyboard.cpp).
class WindowsTouchKeyboard {
  WindowsTouchKeyboard({MethodChannel? channel, bool? isSupported})
    : _channel = channel ?? const MethodChannel('otzaria/touch_keyboard'),
      _isSupported = isSupported ?? (!kIsWeb && Platform.isWindows);

  static final WindowsTouchKeyboard instance = WindowsTouchKeyboard();

  final MethodChannel _channel;
  final bool _isSupported;
  final Map<int, (Offset, RenderEditable)> _taps = {};
  bool _installed = false;
  int? _shownViewId;

  /// מתחיל להאזין לנגיעות ולפוקוס. אחרי `WidgetsFlutterBinding.ensureInitialized`.
  void install() {
    if (!_isSupported || _installed) return;
    _installed = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute(_handlePointerEvent);
    FocusManager.instance.addListener(_handleFocusChange);
  }

  /// מפסיק להאזין (לבדיקות).
  void uninstall() {
    if (!_installed) return;
    _installed = false;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(
      _handlePointerEvent,
    );
    FocusManager.instance.removeListener(_handleFocusChange);
    _taps.clear();
    _shownViewId = null;
  }

  void _handlePointerEvent(PointerEvent event) {
    if (event.kind != PointerDeviceKind.touch &&
        event.kind != PointerDeviceKind.stylus &&
        event.kind != PointerDeviceKind.invertedStylus) {
      return;
    }
    if (event is PointerDownEvent && event.buttons == kPrimaryButton) {
      final editable = _writableEditableAt(event.position, event.viewId);
      if (editable != null) _taps[event.pointer] = (event.position, editable);
    } else if (event is PointerMoveEvent) {
      final tap = _taps[event.pointer];
      if (tap != null && (event.position - tap.$1).distance > kTouchSlop) {
        _taps.remove(event.pointer);
      }
    } else if (event is PointerUpEvent) {
      final tap = _taps.remove(event.pointer);
      if (tap == null || (event.position - tap.$1).distance > kTouchSlop) {
        return;
      }
      final editable = _writableEditableAt(event.position, event.viewId);
      if (editable != tap.$2) return;
      // הפוקוס מוחל במיקרו-משימה אחרי הכרעת זירת המחוות.
      Timer.run(() {
        if (_installed && _focusedEditable()?.renderEditable == editable) {
          _shownViewId = event.viewId;
          _setVisible(event.viewId, true);
        }
      });
    } else if (event is PointerCancelEvent || event is PointerRemovedEvent) {
      _taps.remove(event.pointer);
    }
  }

  void _handleFocusChange() {
    final shownViewId = _shownViewId;
    if (shownViewId == null) return;
    final focused = _focusedEditable();
    if (focused != null && View.of(focused.context).viewId == shownViewId) {
      return;
    }
    _shownViewId = null;
    _setVisible(shownViewId, false);
  }

  RenderEditable? _writableEditableAt(Offset position, int viewId) {
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, position, viewId);
    for (final entry in result.path) {
      final target = entry.target;
      if (target is RenderEditable) return target.readOnly ? null : target;
    }
    return null;
  }

  EditableTextState? _focusedEditable() {
    final context = FocusManager.instance.primaryFocus?.context;
    final state = context?.findAncestorStateOfType<EditableTextState>();
    if (state == null ||
        !state.mounted ||
        state.widget.readOnly ||
        state.widget.keyboardType == TextInputType.none) {
      return null;
    }
    return state;
  }

  void _setVisible(int viewId, bool visible) {
    Map<String, int>? arguments;
    if (viewId !=
        WidgetsBinding.instance.platformDispatcher.implicitView?.viewId) {
      for (final window in ViewWindowRegistry.instance.windows) {
        final hwnd = window.handle.hwnd;
        if (hwnd == null || window.handle.view.viewId != viewId) continue;
        arguments = {'hwnd': hwnd};
        break;
      }
      if (arguments == null) return;
    }
    _channel
        .invokeMethod<bool>(visible ? 'show' : 'hide', arguments)
        .then<void>(
          (_) {},
          onError: (Object e) => debugPrint('touch keyboard failed: $e'),
        );
  }
}
