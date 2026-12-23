import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/view/pane_drop_geometry.dart';
import 'package:otzaria/theme/theme_exports.dart';

/// סוג המצביע שלחץ אחרון על כרטיסייה ברצועה, כלומר של הגרירה הנוכחית.
///
/// `DragTarget` אינו יודע איזה מצביע גורר. גרירה במגע נשארת פיצול לפי
/// חצאים ואינה פותחת חלון חדש (#7119).
abstract final class TabDragPointer {
  static PointerDeviceKind? kind;

  /// האם הגרירה הנוכחית היא במגע.
  static bool get isTouch =>
      kind == PointerDeviceKind.touch || kind == PointerDeviceKind.stylus;
}

/// האם שחרור [dragged] באמצע אזור הקריאה של חלון שכרטיסיותיו [tabs] פותח
/// אותה בחלון חדש (#7119).
///
/// רק כרטיסייה מהרצועה, בגרירת עכבר, כשאפשר לפתוח חלונות, ובחלון שיש בו
/// עוד כרטיסיות: חלון חדש לכרטיסייה היחידה היה רק מחליף את החלון שהיא בו
/// (#7715), וחלונית של טאב מפוצל אינה כרטיסייה ברצועה.
bool tabDropOpensNewWindow(List<OpenedTab> tabs, OpenedTab dragged) {
  if (!RunnerWindowChannel.canOpenWindows || TabDragPointer.isTouch) {
    return false;
  }
  return tabs.length > 1 && tabs.any((t) => identical(t, dragged));
}

/// אזור קריאה המקבל כרטיסייה נגררת ומציג את צד הפיצול.
class PaneDropTarget extends StatefulWidget {
  /// הטאב המוצג — היעד שהכרטיסייה הנגררת תפצל.
  final OpenedTab tab;

  /// תוכן הטאב.
  final Widget child;

  /// נקרא כשהמשתמש משחרר כרטיסייה מעל אזור הקריאה.
  final void Function(OpenedTab dragged, PaneDropSide side) onDrop;

  /// האם שחרור של [OpenedTab] נגררת כאן יכול לפתוח אותה בחלון חדש (#7119).
  /// כשכן, רק הקצוות מפצלים ([kSplitDropEdgeFraction]), ושאר השטח קורא
  /// ל-[onDropToNewWindow]. בלעדיו — פיצול לפי חצאים, כמו קודם.
  final bool Function(OpenedTab dragged)? canDropToNewWindow;

  /// נקרא כששוחררה כרטיסייה מחוץ לקצוות, כש-[canDropToNewWindow] מתיר.
  final void Function(OpenedTab dragged)? onDropToNewWindow;

  const PaneDropTarget({
    super.key,
    required this.tab,
    required this.child,
    required this.onDrop,
    this.canDropToNewWindow,
    this.onDropToNewWindow,
  });

  @override
  State<PaneDropTarget> createState() => _PaneDropTargetState();
}

class _PaneDropTargetState extends State<PaneDropTarget> {
  /// הצד שיתפצל, או `null` כשהשחרור לא יפצל.
  PaneDropSide? _side;

  /// השחרור יפתח את הכרטיסייה בחלון חדש.
  bool _toNewWindow = false;

  bool _acceptsSplit(OpenedTab dragged) =>
      widget.tab is! CombinedTab &&
      dragged is! CombinedTab &&
      !identical(dragged, widget.tab);

  bool _acceptsNewWindow(OpenedTab dragged) =>
      widget.onDropToNewWindow != null &&
      (widget.canDropToNewWindow?.call(dragged) ?? false);

  void _update(OpenedTab dragged, Offset globalOffset) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;

    final newWindow = _acceptsNewWindow(dragged);
    // אין מקום לשתי חלוניות קריאות — אין פיצול.
    final canSplit =
        _acceptsSplit(dragged) &&
        canSplitPane(box.size, platform: Theme.of(context).platform);
    final local = box.globalToLocal(globalOffset);
    final textDirection = Directionality.of(context);
    final PaneDropSide? side;
    if (!canSplit) {
      side = null;
    } else if (newWindow) {
      side = edgeDropSideFor(
        localPosition: local,
        size: box.size,
        textDirection: textDirection,
      );
    } else {
      side = dropSideFor(
        localPosition: local,
        size: box.size,
        textDirection: textDirection,
      );
    }
    final toNewWindow = newWindow && side == null;
    if (side != _side || toNewWindow != _toNewWindow) {
      setState(() {
        _side = side;
        _toNewWindow = toNewWindow;
      });
    }
  }

  void _clear() {
    if (_side != null || _toNewWindow) {
      setState(() {
        _side = null;
        _toNewWindow = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return DragTarget<OpenedTab>(
      onWillAcceptWithDetails: (details) {
        _update(details.data, details.offset);
        // אין לקבל גרירה בלי פעולה: לא פיצול ולא חלון חדש.
        return _side != null || _toNewWindow;
      },
      onMove: (details) => _update(details.data, details.offset),
      onLeave: (_) => _clear(),
      onAcceptWithDetails: (details) {
        final side = _side;
        final toNewWindow = _toNewWindow;
        _clear();
        if (side != null) {
          widget.onDrop(details.data, side);
        } else if (toNewWindow) {
          widget.onDropToNewWindow?.call(details.data);
        }
      },
      builder: (context, candidate, rejected) {
        final side = _side;
        return Stack(
          fit: StackFit.expand,
          children: [
            widget.child,
            if (side != null)
              Positioned.fill(
                child: IgnorePointer(child: _DropPreview(side: side)),
              ),
          ],
        );
      },
    );
  }
}

/// המלבן המונפש שמסמן את החצי שהספר הנגרר יתפוס.
class _DropPreview extends StatelessWidget {
  final PaneDropSide side;

  const _DropPreview({required this.side});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        final rect = previewRectFor(
          side: side,
          size: constraints.biggest,
          textDirection: Directionality.of(context),
        );

        return Stack(
          children: [
            AnimatedPositioned(
              duration: AppMotion.duration(
                context,
                const Duration(milliseconds: 140),
              ),
              curve: Curves.easeOutCubic,
              left: rect.left,
              top: rect.top,
              width: rect.width,
              height: rect.height,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: AppSurfaces.paneDropPreview(colorScheme),
                  border: Border.all(
                    color: AppSurfaces.paneDropPreviewBorder(colorScheme),
                    width: 2,
                  ),
                  borderRadius: AppTokens.borderRadiusAll,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
