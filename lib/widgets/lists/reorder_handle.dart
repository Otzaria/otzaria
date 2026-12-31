import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/theme_exports.dart';

/// החזקה על הידית לפני שהגרירה מתחילה, בעכבר ובמגע.
const reorderHandleHold = Duration(milliseconds: 50);

/// שורה עם ידית סידור צמודה לקצה ההתחלה שלה, בתוך הריווח של השורה, כך
/// שהאייקון והשם נשארים במקומם. לחיצה על הידית מגיעה גם לשורה (פתיחה,
/// ריחוף, תפריט), והגרירה זוכה רק כשזזים.
class ReorderHandleRow extends Stack {
  ReorderHandleRow({
    super.key,
    required Widget row,
    required Widget handle,
    required double width,
  }) : super(
         children: [
           row,
           PositionedDirectional(
             start: 0,
             top: 0,
             bottom: 0,
             width: width,
             child: handle,
           ),
         ],
       );

  @override
  RenderStack createRenderObject(BuildContext context) =>
      _RenderHandleRow(textDirection: Directionality.of(context));
}

class _RenderHandleRow extends RenderStack {
  _RenderHandleRow({super.textDirection});

  /// כל השכבות מקבלות את הלחיצה, ולא רק העליונה.
  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    var hit = false;
    var child = lastChild;
    while (child != null) {
      final current = child;
      final parentData = current.parentData! as StackParentData;
      hit =
          result.addWithPaintOffset(
            offset: parentData.offset,
            position: position,
            hitTest: (result, transformed) =>
                current.hitTest(result, position: transformed),
          ) ||
          hit;
      child = parentData.previousSibling;
    }
    return hit;
  }
}

/// שש נקודות לגרירת שורה למקום אחר. בהיר מהטקסט, ומתחזק בריחוף.
class ReorderHandle<T extends Object> extends StatefulWidget {
  const ReorderHandle({
    super.key,
    required this.data,
    required this.feedback,
    required this.isSelected,
  });

  final T data;
  final Widget feedback;
  final bool isSelected;

  @override
  State<ReorderHandle<T>> createState() => _ReorderHandleState<T>();
}

class _ReorderHandleState<T extends Object> extends State<ReorderHandle<T>> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = widget.isSelected
        ? (_hovered ? AppSurfaces.onSelectedRow(cs) : cs.outline)
        : (_hovered ? cs.outline : cs.outlineVariant);
    return _HeldDraggable<T>(
      data: widget.data,
      feedback: widget.feedback,
      child: Tooltip(
        message: context.settingsText('גרור ושחרר לשינוי סדר'),
        child: MouseRegion(
          cursor: SystemMouseCursors.grab,
          hitTestBehavior: HitTestBehavior.opaque,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: Center(
            child: OverflowBox(
              maxWidth: AppTokens.iconSM,
              child: Icon(
                FluentIcons.re_order_dots_vertical_24_regular,
                size: AppTokens.iconSM,
                color: color,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// גרירה שמתחילה אחרי [reorderHandleHold]. תזוזה שקדמה לזמן הזה לא הולכת
/// לאיבוד: הגרירה מתחילה כשהזמן עובר, עם כל המרחק שכבר עבר. לחיצה בלי
/// תזוזה אינה גוררת, ונשארת לשורה.
class _HeldDraggable<T extends Object> extends Draggable<T> {
  const _HeldDraggable({
    required super.data,
    required super.feedback,
    required super.child,
  }) : super(
         dragAnchorStrategy: pointerDragAnchorStrategy,
         maxSimultaneousDrags: 1,
         hitTestBehavior: HitTestBehavior.opaque,
       );

  @override
  MultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) => _HeldDragRecognizer()..onStart = onStart;
}

class _HeldDragRecognizer extends MultiDragGestureRecognizer {
  _HeldDragRecognizer() : super(debugOwner: null);

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) =>
      _HeldPointerState(event.position, event.kind, gestureSettings);

  @override
  String get debugDescription => 'held multidrag';
}

class _HeldPointerState extends MultiDragPointerState {
  _HeldPointerState(super.initialPosition, super.kind, super.gestureSettings) {
    _timer = Timer(reorderHandleHold, () {
      _timer = null;
      _maybeStart();
    });
  }

  Timer? _timer;
  GestureMultiDragStartCallback? _starter;

  void _maybeStart() {
    final delta = pendingDelta;
    if (_timer != null ||
        delta == null ||
        delta.distance <= computeHitSlop(kind, gestureSettings)) {
      return;
    }
    final starter = _starter;
    if (starter == null) {
      resolve(GestureDisposition.accepted);
    } else {
      _starter = null;
      starter(initialPosition);
    }
  }

  @override
  void accepted(GestureMultiDragStartCallback starter) {
    _starter = starter;
    _maybeStart();
  }

  @override
  void checkForResolutionAfterMove() => _maybeStart();

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}
