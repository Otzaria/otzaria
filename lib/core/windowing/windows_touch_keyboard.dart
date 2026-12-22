import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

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
  final Map<int, Offset> _downPositions = {};
  bool _installed = false;
  bool _shown = false;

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
    _downPositions.clear();
    _shown = false;
  }

  void _handlePointerEvent(PointerEvent event) {
    if (event.kind != PointerDeviceKind.touch &&
        event.kind != PointerDeviceKind.stylus &&
        event.kind != PointerDeviceKind.invertedStylus) {
      return;
    }
    if (event is PointerDownEvent) {
      _downPositions[event.pointer] = event.position;
    } else if (event is PointerUpEvent) {
      final down = _downPositions.remove(event.pointer);
      if (down == null || (event.position - down).distance > kTouchSlop) {
        return;
      }
      final editable = _writableEditableAt(event.position, event.viewId);
      if (editable == null) return;
      // הפוקוס עובר לשדה רק אחרי שזירת המחוות מכריעה ו-FocusManager מחיל
      // את השינוי ב-microtask — לכן בודקים אותו באירוע הבא של הלולאה.
      Timer.run(() {
        if (_focusedEditable() == editable) _setVisible(true);
      });
    } else if (event is PointerCancelEvent) {
      _downPositions.remove(event.pointer);
    }
  }

  void _handleFocusChange() {
    if (_shown && _focusedEditable() == null) _setVisible(false);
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

  RenderEditable? _focusedEditable() {
    final context = FocusManager.instance.primaryFocus?.context;
    final state = context?.findAncestorStateOfType<EditableTextState>();
    if (state == null || !state.mounted || state.widget.readOnly) return null;
    return state.renderEditable;
  }

  void _setVisible(bool visible) {
    _shown = visible;
    _channel
        .invokeMethod<bool>(visible ? 'show' : 'hide')
        .then<void>(
          (_) {},
          onError: (Object e) => debugPrint('touch keyboard failed: $e'),
        );
  }
}
