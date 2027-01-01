import 'dart:io';
import 'dart:ui' show ViewFocusEvent, ViewFocusState;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/core/windowing/multiview/view_window_registry.dart';

/// מקום הסמן של שדה הכתיבה, כפי שהוא נמסר ל-runner: פיקסלים פיזיים ביחס
/// ל-view של Flutter (כלומר ביחס לאזור הלקוח של חלון FLUTTERVIEW).
@immutable
class SystemCaretPosition {
  const SystemCaretPosition({
    required this.viewId,
    required this.x,
    required this.y,
    required this.height,
  });

  final int viewId;
  final int x;
  final int y;
  final int height;

  @override
  bool operator ==(Object other) =>
      other is SystemCaretPosition &&
      other.viewId == viewId &&
      other.x == x &&
      other.y == y &&
      other.height == height;

  @override
  int get hashCode => Object.hash(viewId, x, y, height);

  @override
  String toString() => 'SystemCaretPosition($viewId, $x, $y, h$height)';
}

/// סמן המערכת של Windows הולך אחרי הסמן של שדה הכתיבה שבפוקוס.
///
/// המנוע של Flutter ל-Windows יוצר סמן מערכת בגודל 1x1 ב-(0,0) כשה-view
/// מקבל פוקוס, ומזיז אותו (`SetCaretPos`) רק בזמן שחלון IME פעיל
/// (`TextInputManager::MoveImeWindow`). את `TextInput.setCaretRect` שה-framework
/// שולח הוא לא מטפל. לכן הזכוכית המגדלת של Windows ("עקוב אחרי סמן הטקסט")
/// וכלים אחרים שקוראים את סמן המערכת לא ידעו איפה המשתמש כותב.
///
/// אחרי כל פריים השירות קורא את מקום הסמן של ה-[EditableText] שבפוקוס, ושולח
/// אותו ל-runner (windows/runner/system_caret.cpp) כשהוא השתנה או כשהמנוע
/// עשוי להזיז את הסמן. כשהפוקוס עוזב את שדות הכתיבה, הסמן חוזר ל-(0,0).
class WindowsSystemCaret with WidgetsBindingObserver {
  WindowsSystemCaret({MethodChannel? channel, bool? isSupported})
    : _channel = channel ?? const MethodChannel('otzaria/system_caret'),
      _isSupported = isSupported ?? (!kIsWeb && Platform.isWindows);

  static final WindowsSystemCaret instance = WindowsSystemCaret();

  final MethodChannel _channel;
  final bool _isSupported;
  bool _installed = false;
  bool _callbackRegistered = false;

  // זוכרים גם בקשה שנדחתה כדי לא לשלוח אותה בכל פריים. שינוי מיקום,
  // פוקוס או סיום הרכבה מאפשרים לשלוח שוב.
  SystemCaretPosition? _requested;
  Object? _requestedEngineGeometry;
  bool _accepted = false;
  int _requestGeneration = 0;
  bool _needsResendAfterComposition = false;

  @visibleForTesting
  SystemCaretPosition? get lastSent => _accepted ? _requested : null;

  /// מתחיל לעקוב. אחרי `WidgetsFlutterBinding.ensureInitialized`.
  void install() {
    if (!_isSupported || _installed) return;
    _installed = true;
    if (!_callbackRegistered) {
      _callbackRegistered = true;
      // ⚠️ post-frame שנרשם בשלב ה-persistent, ולא _sync ישירות: כך הוא רץ
      // אחרי ה-post-frame של EditableText באותו פריים (שנרשם בפריים הקודם).
      // EditableText שולח שם TextInput.setMarkedTextRect, והמנוע מזיז לפיו
      // את הסמן לתחילת השדה כשה-IME context פעיל (כלומר כמעט תמיד, מ-
      // WM_IME_SETCONTEXT). ההודעה שלנו צריכה להגיע אחריה, אחרת המנוע דורס.
      SchedulerBinding.instance.addPersistentFrameCallback(
        (_) => SchedulerBinding.instance.addPostFrameCallback((_) => _sync()),
      );
    }
    WidgetsBinding.instance.addObserver(this);
  }

  /// מפסיק לעקוב (לבדיקות). את ה-callback הקבוע אי אפשר להסיר; הוא לא עושה כלום.
  void uninstall() {
    if (!_installed) return;
    _installed = false;
    _clearRequest();
    _needsResendAfterComposition = false;
    WidgetsBinding.instance.removeObserver(this);
  }

  /// חזרה לחלון: המנוע יוצר את הסמן מחדש ב-(0,0) כשה-view מקבל פוקוס
  /// (WM_SETFOCUS), ולכן שולחים שוב את המקום גם אם הוא לא השתנה.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshFocusedCaret();
  }

  @override
  void didChangeViewFocus(ViewFocusEvent event) {
    if (event.state == ViewFocusState.focused &&
        event.viewId == _requested?.viewId) {
      _refreshFocusedCaret();
    }
  }

  void _refreshFocusedCaret() {
    if (_requested == null) return;
    _clearRequest();
    SchedulerBinding.instance.scheduleFrame();
  }

  void _clearRequest() {
    _requested = null;
    _requestedEngineGeometry = null;
    _accepted = false;
    _requestGeneration++;
  }

  void _sync() {
    if (!_installed) return;
    final state = _focusedEditable();
    // בזמן הרכבת IME ה-runner לא מזיז את הסמן, ובסיומה המנוע הורס אותו:
    // שולחים מחדש בסיום, גם אם המקום נשאר זהה לזה שנשלח לפני ההרכבה.
    final composing = state?.textEditingValue.composing;
    if (composing != null && composing.isValid && !composing.isCollapsed) {
      _needsResendAfterComposition = true;
      return;
    }
    final caret = state == null ? null : _caretOf(state);
    if (caret?.position == _requested &&
        caret?.engineGeometry == _requestedEngineGeometry &&
        !_needsResendAfterComposition) {
      return;
    }
    if (caret != null) {
      final (:position, :engineGeometry) = caret;
      final arguments = _windowArguments(position.viewId);
      if (arguments == null) return;
      _needsResendAfterComposition = false;
      _requested = position;
      _requestedEngineGeometry = engineGeometry;
      _accepted = false;
      final generation = ++_requestGeneration;
      _invoke(
        'set',
        {
          ...arguments,
          'x': position.x,
          'y': position.y,
          'height': position.height,
        },
        onResult: (accepted) {
          if (generation == _requestGeneration) _accepted = accepted;
        },
      );
      return;
    }

    _needsResendAfterComposition = false;
    final previous = _requested;
    _clearRequest();
    if (previous != null) {
      final arguments = _windowArguments(previous.viewId);
      if (arguments == null) return;
      _invoke('park', arguments);
    }
  }

  EditableTextState? _focusedEditable() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null || !context.mounted) return null;
    final state = context.findAncestorStateOfType<EditableTextState>();
    if (state == null || !state.mounted || state.widget.readOnly) return null;
    return state;
  }

  ({SystemCaretPosition position, Object engineGeometry})? _caretOf(
    EditableTextState state,
  ) {
    final selection = state.textEditingValue.selection;
    if (!selection.isValid) return null;
    final editable = state.renderEditable;
    if (!editable.attached || !editable.hasSize) return null;
    final view = View.maybeOf(state.context);
    if (view == null) return null;
    final caret = editable.getLocalRectForCaret(selection.extent);
    final transform = editable.getTransformTo(null);
    final topLeft = MatrixUtils.transformPoint(transform, caret.topLeft);
    final bottom = MatrixUtils.transformPoint(transform, caret.bottomLeft).dy;
    if (!topLeft.isFinite || !bottom.isFinite) return null;
    final ratio = view.devicePixelRatio;
    final height = ((bottom - topLeft.dy) * ratio).round();
    // המנוע יכול להזיז את הסמן גם כשמתחילים לערוך שדה אחר, או כשגודל
    // השדה, הטרנספורמציה או מלבן ה-IME משתנים בלי שמיקום הסמן השתנה.
    final composing = state.textEditingValue.composing;
    final marked = editable.getLocalRectForCaret(
      TextPosition(offset: composing.isValid ? composing.start : 0),
    );
    return (
      position: SystemCaretPosition(
        viewId: view.viewId,
        x: (topLeft.dx * ratio).round(),
        y: (topLeft.dy * ratio).round(),
        height: height < 1 ? 1 : height,
      ),
      engineGeometry: (editable, editable.size, transform, marked),
    );
  }

  /// הארגומנטים שמזהים את החלון: כלום לחלון הראשי, `hwnd` לחלון נוסף.
  Map<String, int>? _windowArguments(int viewId) {
    if (viewId ==
        WidgetsBinding.instance.platformDispatcher.implicitView?.viewId) {
      return const {};
    }
    for (final window in ViewWindowRegistry.instance.windows) {
      final hwnd = window.handle.hwnd;
      if (hwnd != null && window.handle.view.viewId == viewId) {
        return {'hwnd': hwnd};
      }
    }
    return null;
  }

  void _invoke(
    String method,
    Map<String, int> arguments, {
    void Function(bool)? onResult,
  }) {
    _channel
        .invokeMethod<bool>(method, arguments)
        .then<void>(
          (accepted) => onResult?.call(accepted ?? false),
          onError: (Object e) => debugPrint('system caret failed: $e'),
        );
  }
}
