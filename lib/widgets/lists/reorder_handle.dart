import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/theme_exports.dart';

/// החזקה על הידית לפני שהגרירה מתחילה, בעכבר ובמגע.
const reorderHandleHold = Duration(milliseconds: 50);

/// שורה שהידית שלה עומדת ברווח [gutter] שלפני השורה, בצד ההתחלה, מחוץ
/// לרקע של השורה, כך שהאייקון, השם והרקע נשארים במקומם. אזור הלחיצה של
/// הידית ([handleWidth]) מתחיל בקצה הרשימה ונכנס מעט לתוך השורה. לחיצה,
/// ריחוף ותפריט על הידית מגיעים גם לשורה, והגרירה זוכה רק כשזזים.
class ReorderHandleRow extends Stack {
  ReorderHandleRow({
    super.key,
    required Widget row,
    required Widget handle,
    required this.gutter,
    required double handleWidth,
  }) : super(
         children: [
           Padding(
             padding: EdgeInsetsDirectional.only(start: gutter),
             child: row,
           ),
           PositionedDirectional(
             start: 0,
             top: 0,
             bottom: 0,
             width: handleWidth,
             child: handle,
           ),
         ],
       );

  final double gutter;

  @override
  RenderStack createRenderObject(BuildContext context) => _RenderHandleRow(
    textDirection: Directionality.of(context),
    gutter: gutter,
  );

  @override
  void updateRenderObject(BuildContext context, RenderStack renderObject) {
    super.updateRenderObject(context, renderObject);
    (renderObject as _RenderHandleRow).gutter = gutter;
  }
}

class _RenderHandleRow extends RenderStack {
  _RenderHandleRow({super.textDirection, required this.gutter});

  double gutter;

  /// כל השכבות מקבלות את הלחיצה, ולא רק העליונה. לחיצה ברווח שלפני השורה
  /// נמסרת לשורה בקצה שלה, כדי שגם שם היא תהיה בריחוף ותקבל לחיצות.
  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    var hit = false;
    var child = lastChild;
    while (child != null) {
      final current = child;
      final parentData = current.parentData! as StackParentData;
      final at = parentData.previousSibling == null
          ? _intoRow(position)
          : position;
      hit =
          result.addWithPaintOffset(
            offset: parentData.offset,
            position: at,
            hitTest: (result, transformed) =>
                current.hitTest(result, position: transformed),
          ) ||
          hit;
      child = parentData.previousSibling;
    }
    return hit;
  }

  Offset _intoRow(Offset position) => switch (textDirection!) {
    TextDirection.rtl when position.dx >= size.width - gutter => Offset(
      size.width - gutter - 1,
      position.dy,
    ),
    TextDirection.ltr when position.dx < gutter => Offset(
      gutter,
      position.dy,
    ),
    _ => position,
  };
}

/// שש נקודות לגרירת שורה למקום אחר. בהיר מהטקסט, ומתחזק בריחוף.
class ReorderHandle<T extends Object> extends StatefulWidget {
  const ReorderHandle({
    super.key,
    required this.data,
    required this.feedback,
    required this.isSelected,
    required this.dotsWidth,
  });

  final T data;
  final Widget feedback;
  final bool isSelected;

  /// רוחב הרצועה בצד ההתחלה שבמרכזה עומדות הנקודות.
  final double dotsWidth;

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
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: SizedBox(
              width: widget.dotsWidth,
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
