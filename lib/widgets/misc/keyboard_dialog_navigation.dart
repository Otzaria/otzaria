import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/theme/app_motion.dart';

/// חוזה המקלדת של דיאלוג (DESIGN_SYSTEM §3.1):
/// - Escape סוגר דרך [Navigator.maybePop], ולכן עובר בשומר שינויים שלא נשמרו
///   ([DialogDismissGuard]) גם כשהלחיצה בחוץ חסומה.
/// - Enter בשדה טקסט חד־שורתי מפעיל את [onConfirm]. על כפתור או פריט ממוקד
///   Enter מפעיל אותו, ובשדה רב־שורתי מוסיף שורה.
/// - Enter כשאין רכיב ממוקד שמגיב לו מפעיל את [onConfirm], כמו כפתור ברירת מחדל.
/// - חיצים לא נבלעים.
class DialogKeyboardNavigator extends StatelessWidget {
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

  KeyEventResult _handleEnter() {
    final focused = primaryFocus?.context;
    if (focused == null || focusedControlOwnsEnter(focused)) {
      return KeyEventResult.ignored;
    }
    if (!handleEnterKey || onConfirm == null) return KeyEventResult.ignored;
    onConfirm!();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return Actions(
      actions: {
        DismissIntent: CallbackAction<DismissIntent>(
          onInvoke: (_) => Navigator.of(context).maybePop(dismissResult),
        ),
      },
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (node, event) {
          if (event is! KeyDownEvent || !_isEnter(event.logicalKey)) {
            return KeyEventResult.ignored;
          }
          return _handleEnter();
        },
        child: child,
      ),
    );
  }
}

/// גוף לקריאה בלבד של דיאלוג (יומן שינויים, הודעה ארוכה): חץ למעלה/למטה,
/// PageUp/PageDown ו-Home/End גוללים את הגוף, גם כשהמיקוד על כפתורי הדיאלוג
/// וגם כשאין רכיב ממוקד (issue #7878). הגלילה כמו [ScrollAction] של Flutter.
/// חיצים לצדדים, Tab, Enter ו-Escape לא משתנים. לא לדיאלוג עם שדות, רשימות או
/// אפשרויות בגוף: שם החיצים שייכים להם.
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

  /// הגלילה האנכית הראשונה בתוך הדיאלוג — הגוף.
  ScrollableState? _bodyScrollable(BuildContext context) {
    ScrollableState? found;
    void visit(Element element) {
      if (found != null) return;
      if (element is StatefulElement &&
          element.state is ScrollableState &&
          axisDirectionToAxis(
                (element.state as ScrollableState).axisDirection,
              ) ==
              Axis.vertical) {
        found = element.state as ScrollableState;
        return;
      }
      element.visitChildren(visit);
    }

    context.visitChildElements(visit);
    return found;
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isAltPressed ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final intent = switch (key) {
      LogicalKeyboardKey.arrowUp => const ScrollIntent(
        direction: AxisDirection.up,
      ),
      LogicalKeyboardKey.arrowDown => const ScrollIntent(
        direction: AxisDirection.down,
      ),
      LogicalKeyboardKey.pageUp => const ScrollIntent(
        direction: AxisDirection.up,
        type: ScrollIncrementType.page,
      ),
      LogicalKeyboardKey.pageDown => const ScrollIntent(
        direction: AxisDirection.down,
        type: ScrollIncrementType.page,
      ),
      _ => null,
    };
    final edge =
        key == LogicalKeyboardKey.home || key == LogicalKeyboardKey.end;
    if (intent == null && !edge) return KeyEventResult.ignored;
    final context = node.context;
    final state = context == null ? null : _bodyScrollable(context);
    if (state == null || !state.position.hasContentDimensions) {
      return KeyEventResult.ignored;
    }
    final position = state.position;
    if (position.maxScrollExtent <= position.minScrollExtent) {
      return KeyEventResult.ignored;
    }
    final double target;
    if (edge) {
      final toStart = key == LogicalKeyboardKey.home;
      final reversed = axisDirectionIsReversed(state.axisDirection);
      target = toStart != reversed
          ? position.minScrollExtent
          : position.maxScrollExtent;
    } else {
      target =
          (position.pixels +
                  ScrollAction.getDirectionalIncrement(state, intent!))
              .clamp(position.minScrollExtent, position.maxScrollExtent);
    }
    // משך אפס (הפחתת אנימציות) = moveTo קופץ.
    position.moveTo(
      target,
      duration: AppMotion.duration(
        state.context,
        const Duration(milliseconds: 100),
      ),
      curve: Curves.easeInOut,
    );
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _node,
    includeSemantics: false,
    onKeyEvent: _onKeyEvent,
    child: widget.child,
  );
}
