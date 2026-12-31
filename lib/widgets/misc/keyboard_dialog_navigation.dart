import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/widgets/misc/escape_layers.dart';
import 'package:otzaria/widgets/misc/page_keys.dart';

/// חוזה המקלדת של דיאלוג (DESIGN_SYSTEM §3.1):
/// - Escape סוגר דרך [Navigator.maybePop], ולכן עובר בשומר שינויים שלא נשמרו
///   ([DialogDismissGuard]) גם כשהלחיצה בחוץ חסומה.
/// - Enter בשדה טקסט חד־שורתי מפעיל את [onConfirm]. על כפתור או פריט ממוקד
///   Enter מפעיל אותו, ובשדה רב־שורתי מוסיף שורה.
/// - Enter כשאין רכיב ממוקד שמגיב לו מפעיל את [onConfirm], כמו כפתור ברירת מחדל.
/// - Enter עם מקש צירוף, או באמצע הרכבת טקסט ב-IME, אינו מאשר.
/// - Escape ו-Enter פועלים גם כשאין בדיאלוג שום רכיב ממוקד.
/// - החזקת Enter, רווח או Escape מהשכבה הקודמת אינה מפעילה דבר בדיאלוג.
/// - PageUp/PageDown ו-Home/End גוללים את הגוף ([handlePageKeys]), גם משדה
///   חד־שורתי ובלי רכיב ממוקד. חיצים לא נבלעים.
class DialogKeyboardNavigator extends StatefulWidget {
  final Widget child;
  final VoidCallback? onConfirm;

  /// האם Enter מפעיל את [onConfirm]. false משאיר את Enter לרכיב הממוקד בלבד.
  final bool handleEnterKey;

  /// התוצאה שהדיאלוג מחזיר כשנסגר ב-Escape.
  final Object? dismissResult;

  const DialogKeyboardNavigator({
    super.key,
    required this.child,
    this.onConfirm,
    this.handleEnterKey = true,
    this.dismissResult,
  });

  static bool _isEnter(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter;

  /// האם [event] הוא לחיצת Enter שמאשרת: בלי מקש צירוף ולא בזמן הרכבת טקסט
  /// ב-IME, שבה Enter בוחר את ההצעה.
  static bool isConfirmKey(KeyEvent event) =>
      event is KeyDownEvent &&
      _isEnter(event.logicalKey) &&
      ShortcutHelper.hasNoModifiers &&
      !_isComposing;

  static EditableTextState? get _focusedField =>
      primaryFocus?.context?.findAncestorStateOfType<EditableTextState>();

  static bool get _isComposing {
    final composing = _focusedField?.textEditingValue.composing;
    return composing != null && composing.isValid && !composing.isCollapsed;
  }

  /// האם Enter שייך לרכיב הממוקד ב-[focused]: שדה רב־שורתי (שורה חדשה) או רכיב
  /// שמגיב ל-[ActivateIntent] (כפתור, פריט, מתג). שדה חד־שורתי ומיקוד בלי רכיב
  /// כזה אינם בעלי Enter, והוא מאשר את הדיאלוג.
  static bool focusedControlOwnsEnter(BuildContext focused) {
    final editable = focused.findAncestorWidgetOfExactType<EditableText>();
    if (editable != null) return editable.maxLines != 1;
    return Actions.maybeFind<ActivateIntent>(
          focused,
        )?.isEnabled(const ActivateIntent()) ??
        false;
  }

  @override
  State<DialogKeyboardNavigator> createState() =>
      _DialogKeyboardNavigatorState();
}

class _DialogKeyboardNavigatorState extends State<DialogKeyboardNavigator> {
  final FocusNode _node = FocusNode(
    debugLabel: 'DialogKeyboardNavigator',
    canRequestFocus: false,
    skipTraversal: true,
  );
  ModalRoute<dynamic>? _route;

  @override
  void initState() {
    super.initState();
    EscapeLayers.add(_onUnfocusedKeyEvent);
    FocusManager.instance.addLateKeyEventHandler(_onUnhandledKeyEvent);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void dispose() {
    EscapeLayers.remove(_onUnfocusedKeyEvent);
    FocusManager.instance.removeLateKeyEventHandler(_onUnhandledKeyEvent);
    _node.dispose();
    super.dispose();
  }

  /// ב-Windows ובלינוקס Enter עם מקש צירוף שלא נבלע מגיע לשדה חד־שורתי
  /// כ-onSubmitted, ומאשר את הדיאלוג. כאן כבר ידוע שאיש לא השתמש בצירוף.
  KeyEventResult _onUnhandledKeyEvent(KeyEvent event) =>
      event is! KeyUpEvent &&
          DialogKeyboardNavigator._isEnter(event.logicalKey) &&
          _node.hasFocus &&
          !ShortcutHelper.hasNoModifiers &&
          !DialogKeyboardNavigator._isComposing &&
          DialogKeyboardNavigator._focusedField?.widget.maxLines == 1
      ? KeyEventResult.handled
      : KeyEventResult.ignored;

  /// בלי רכיב ממוקד, המיקוד על ה-scope של ה-route, מעל הדיאלוג, והמקשים אינם
  /// עוברים דרכו. הטיפול כאן ולא בהזזת המיקוד, שהייתה מבטלת autofocus מאוחר.
  KeyEventResult _onUnfocusedKeyEvent(KeyEvent event) {
    if (event is KeyUpEvent ||
        !mounted ||
        !AppWindowKeys.isActiveWindow(context) ||
        !(_route?.isCurrent ?? true)) {
      return KeyEventResult.ignored;
    }
    final scope = FocusScope.of(context, createDependency: false);
    if (!scope.hasPrimaryFocus) return KeyEventResult.ignored;
    if (const SingleActivator(
      LogicalKeyboardKey.escape,
    ).accepts(event, HardwareKeyboard.instance)) {
      if (event is KeyDownEvent) _dismiss();
      return KeyEventResult.handled;
    }
    return _onKeyEvent(scope, event);
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (event is KeyRepeatEvent) {
      final isEnter = DialogKeyboardNavigator._isEnter(key);
      final swallow =
          key == LogicalKeyboardKey.escape ||
          (ShortcutHelper.isEditingText
              // בשדה חד־שורתי החזקת Enter מגיעה מהמערכת כ-onSubmitted.
              ? isEnter &&
                    !DialogKeyboardNavigator._isComposing &&
                    DialogKeyboardNavigator._focusedField?.widget.maxLines == 1
              : isEnter || key == LogicalKeyboardKey.space);
      return swallow ? KeyEventResult.handled : handlePageKeys(context, event);
    }
    return DialogKeyboardNavigator.isConfirmKey(event)
        ? _handleEnter()
        : handlePageKeys(context, event);
  }

  KeyEventResult _handleEnter() {
    final focused = primaryFocus?.context;
    if (focused == null ||
        DialogKeyboardNavigator.focusedControlOwnsEnter(focused)) {
      return KeyEventResult.ignored;
    }
    if (!widget.handleEnterKey || widget.onConfirm == null) {
      return KeyEventResult.ignored;
    }
    widget.onConfirm!();
    return KeyEventResult.handled;
  }

  void _dismiss() => Navigator.of(context).maybePop(widget.dismissResult);

  @override
  Widget build(BuildContext context) {
    return Actions(
      actions: {
        DismissIntent: CallbackAction<DismissIntent>(
          onInvoke: (_) => _dismiss(),
        ),
      },
      child: Focus(
        focusNode: _node,
        onKeyEvent: _onKeyEvent,
        child: widget.child,
      ),
    );
  }
}

/// גוף לקריאה בלבד של דיאלוג (יומן שינויים, הודעה ארוכה): חץ למעלה/למטה,
/// PageUp/PageDown ו-Home/End גוללים את הגוף, גם כשהמיקוד על כפתורי הדיאלוג
/// וגם כשאין רכיב ממוקד (issue #7878). הגלילה כמו [ScrollAction] של Flutter.
/// חיצים לצדדים, Tab, Enter ו-Escape לא משתנים. לא לדיאלוג עם טופס, רשימה לבחירה
/// או אפשרויות בגוף: שם החיצים שייכים להם. שדה חיפוש מעל טקסט לקריאה מותר.
class DialogBodyKeyboardScroll extends StatefulWidget {
  const DialogBodyKeyboardScroll({super.key, required this.child});

  final Widget child;

  @override
  State<DialogBodyKeyboardScroll> createState() =>
      _DialogBodyKeyboardScrollState();
}

class _DialogBodyKeyboardScrollState extends State<DialogBodyKeyboardScroll> {
  final FocusNode _node = FocusNode(
    debugLabel: 'DialogBodyKeyboardScroll',
    skipTraversal: true,
  );
  late final _focusRepository = FocusRepository.of(context);
  late final FocusRestorer _focusRestorer;
  ModalRoute<dynamic>? _route;

  @override
  void initState() {
    super.initState();
    _focusRestorer = _focusRepository.registerActiveRestorer(
      canRestore: _canRestore,
      restore: _restore,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    if (_route?.isCurrent == false) return;
    // מחכים ל-autofocus של הכפתורים לפני שממקדים את העוטף.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      scheduleMicrotask(() {
        if (_canRestore()) _restore();
      });
    });
  }

  bool _canRestore() =>
      mounted &&
      AppWindowKeys.isActiveWindow(context) &&
      _node.canRequestFocus &&
      (_route?.isCurrent ?? true) &&
      (_route?.requestFocus ?? true);

  void _restore() {
    if (_node.hasFocus) return;
    final scope = _node.enclosingScope;
    if (scope != null && (scope.focusedChild?.canRequestFocus ?? false)) {
      scope.requestFocus();
    } else {
      _node.requestFocus();
    }
  }

  @override
  void dispose() {
    _focusRepository.unregisterActiveRestorer(_focusRestorer);
    _node.dispose();
    super.dispose();
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    final context = node.context;
    if (context == null) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final isUp = key == LogicalKeyboardKey.arrowUp;
    if (!isUp && key != LogicalKeyboardKey.arrowDown) {
      return handlePageKeys(context, event);
    }
    if (event is KeyUpEvent || !ShortcutHelper.hasNoModifiers) {
      return KeyEventResult.ignored;
    }
    return scrollByLine(context, up: isUp)
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _node,
    includeSemantics: false,
    onKeyEvent: _onKeyEvent,
    child: widget.child,
  );
}
