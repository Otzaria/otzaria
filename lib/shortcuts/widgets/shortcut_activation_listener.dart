import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/shortcuts/shortcut_invocation_source.dart';

/// מסווג הפעלה מוצלחת של כפתור בלי להחליף את זיהוי המחוות, הפוקוס או
/// הסמנטיקה שלו. יש לקרוא ל-[takeSource] רק מתוך onPressed/onTap של הילד.
///
/// לחיצת עכבר זמינה לצריכה אחת במהלך ניתוב PointerUp, שבו Flutter מפעיל
/// onTap. ה-microtask מנקה גם שחרור שלא הפעיל כפתור (גרירה/כפתור מושבת).
/// לא נשמר "סוג הקלט האחרון", שהיה מייחס Enter או הפעלה תוכנתית לעכבר.
class ShortcutActivationListener extends StatefulWidget {
  const ShortcutActivationListener({super.key, required this.builder});

  final Widget Function(
    BuildContext context,
    ShortcutInvocationSource Function() takeSource,
  )
  builder;

  @override
  State<ShortcutActivationListener> createState() =>
      _ShortcutActivationListenerState();
}

class _ShortcutActivationListenerState
    extends State<ShortcutActivationListener> {
  int? _mousePointer;
  int _generation = 0;
  ShortcutInvocationSource _source = ShortcutInvocationSource.other;

  ShortcutInvocationSource _takeSource() {
    final source = _source;
    _source = ShortcutInvocationSource.other;
    return source;
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (event) {
      _mousePointer =
          event.kind == PointerDeviceKind.mouse &&
              event.buttons == kPrimaryMouseButton
          ? event.pointer
          : null;
      _source = ShortcutInvocationSource.other;
    },
    onPointerCancel: (event) {
      if (event.pointer == _mousePointer) _mousePointer = null;
      _source = ShortcutInvocationSource.other;
    },
    onPointerUp: (event) {
      if (event.pointer != _mousePointer) return;
      _mousePointer = null;
      _source = ShortcutInvocationSource.mouse;
      final generation = ++_generation;
      scheduleMicrotask(() {
        if (mounted && generation == _generation) {
          _source = ShortcutInvocationSource.other;
        }
      });
    },
    child: widget.builder(context, _takeSource),
  );
}
