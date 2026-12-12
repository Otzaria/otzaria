import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/book_common/view/reading_history_tooltip.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/models/library_navigation_history.dart';
import 'package:otzaria/widgets/misc/touch_pinch_scale_recognizer.dart';
import 'package:otzaria/widgets/navigation/responsive_action_bar.dart';

/// מרחק אופקי מצטבר של החלקת שתי אצבעות שנחשב לבקשת חזרה/קדימה.
const double kLibrarySwipeDistance = 80;

/// מבקש מעבר בהיסטוריה; היעד נבחר כשה־Bloc מעבד את האירוע.
void travelLibraryHistory(
  BuildContext context, {
  required bool forward,
  required VoidCallback onNavigate,
}) {
  context.read<LibraryBloc>().add(TravelLibraryHistory(forward: forward));
  onNavigate();
}

String _placeOf(String? key) {
  if (key == null) return '';
  final place = parseLibraryPlaceKey(key);
  final author = place.author;
  if (author != null) return author;
  final path = place.path;
  return path == '/' ? '' : path.substring(path.lastIndexOf('/') + 1);
}

ActionButtonData libraryBackAction(
  BuildContext context,
  LibraryNavigationHistory history, {
  required bool compact,
  required VoidCallback onNavigate,
}) => ActionButtonData.simple(
  key: const ValueKey('library-history-back'),
  compact: compact,
  tooltip: historyTooltip(
    context,
    _placeOf(history.previous),
    'חזרה אחורה',
    'חזרה אל {place}',
  ),
  icon: FluentIcons.arrow_left_24_regular,
  actionId: ToolbarActionId.libraryBack,
  onPressed: history.canGoBack
      ? () => travelLibraryHistory(
          context,
          forward: false,
          onNavigate: onNavigate,
        )
      : null,
);

ActionButtonData libraryForwardAction(
  BuildContext context,
  LibraryNavigationHistory history, {
  required bool compact,
  required VoidCallback onNavigate,
}) => ActionButtonData.simple(
  key: const ValueKey('library-history-forward'),
  compact: compact,
  tooltip: historyTooltip(
    context,
    _placeOf(history.next),
    'מעבר קדימה',
    'מעבר קדימה אל {place}',
  ),
  icon: FluentIcons.arrow_right_24_regular,
  actionId: ToolbarActionId.libraryForward,
  onPressed: history.canGoForward
      ? () => travelLibraryHistory(
          context,
          forward: true,
          onNavigate: onNavigate,
        )
      : null,
);

/// מבקש ניווט בלחצני הצד של העכבר ובהחלקה אופקית במשטח המגע.
class LibraryHistoryNavigator extends StatefulWidget {
  const LibraryHistoryNavigator({
    super.key,
    required this.onNavigate,
    required this.child,
  });

  final VoidCallback onNavigate;
  final Widget child;

  @override
  State<LibraryHistoryNavigator> createState() =>
      _LibraryHistoryNavigatorState();
}

class _LibraryHistoryNavigatorState extends State<LibraryHistoryNavigator> {
  int? _swipePointer;
  bool _swipeBlocked = false;
  Offset _swipePan = Offset.zero;

  void _travel({required bool forward}) => travelLibraryHistory(
    context,
    forward: forward,
    onNavigate: widget.onNavigate,
  );

  void _onPointerDown(PointerDownEvent event) {
    if (event.buttons & kBackMouseButton != 0) {
      _travel(forward: false);
    } else if (event.buttons & kForwardMouseButton != 0) {
      _travel(forward: true);
    }
  }

  void _beginSwipe(int pointer) {
    if (_swipePointer == pointer) return;
    _resetSwipe();
    _swipePointer = pointer;
  }

  void _excludeSwipe(int pointer) {
    // הילד מקבל Start לפני המאזין העוטף; ה-Start של האב משמר את הפסילה.
    _beginSwipe(pointer);
    _swipeBlocked = true;
  }

  void _resetSwipe() {
    _swipePointer = null;
    _swipePan = Offset.zero;
    _swipeBlocked = false;
  }

  // כמו בדפדפן: אצבעות שזזות ימינה חוזרות אחורה, בלי תלות בכיוון הממשק.
  void _onPanZoomUpdate(PointerPanZoomUpdateEvent event) {
    if (_swipePointer != event.pointer || _swipeBlocked) return;
    if ((event.scale - 1).abs() > TouchPinchScaleRecognizer.trackpadScaleSlop ||
        event.rotation != 0) {
      _swipeBlocked = true;
      return;
    }
    _swipePan = event.pan;
  }

  void _onPanZoomEnd(PointerPanZoomEndEvent event) {
    if (_swipePointer != event.pointer) return;
    final pan = _swipePan;
    final blocked = _swipeBlocked;
    _resetSwipe();
    // גם אחרי חציית סף התנועה, אותה מחווה יכולה להפוך לצביטה או לסיבוב.
    // מנווטים רק בסיום מחווה שלא כללה צביטה או סיבוב.
    if (blocked ||
        pan.dx.abs() < kLibrarySwipeDistance ||
        pan.dx.abs() < pan.dy.abs() * 2) {
      return;
    }
    _travel(forward: pan.dx < 0);
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _onPointerDown,
    onPointerPanZoomStart: (event) => _beginSwipe(event.pointer),
    onPointerPanZoomUpdate: _onPanZoomUpdate,
    onPointerPanZoomEnd: _onPanZoomEnd,
    child: widget.child,
  );
}

/// מחווה שמתחילה באזור שנגלל אופקית בעצמו לא מנווטת בהיסטוריה.
class LibrarySwipeExclusion extends StatelessWidget {
  const LibrarySwipeExclusion({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerPanZoomStart: (event) => context
        .findAncestorStateOfType<_LibraryHistoryNavigatorState>()
        ?._excludeSwipe(event.pointer),
    child: child,
  );
}
