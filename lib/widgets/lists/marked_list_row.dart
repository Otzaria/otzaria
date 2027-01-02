import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart'
    show NavTreeFocusGroup;
import 'package:otzaria/widgets/misc/app_context_menu.dart';

/// שורה ברשימה שהחיצים בה מזיזים סימון, והפוקוס נשאר בשדה החיפוש. הסימון
/// אינו פוקוס, ולכן הדרך ממנו לפעולות השורה עוברת כאן:
/// - Tab מהשדה נוחת על השורה המסומנת, כשהרשימה עטופה ב-[MarkedListFocusGroup].
/// - מקש התפריט או Shift+F10 בשדה פותח את התפריט שלה ([openMenu]).
class MarkedListRow extends StatelessWidget {
  const MarkedListRow({super.key, required this.isMarked, required this.child});

  final bool isMarked;
  final Widget child;

  static bool _isMenuKey(KeyEvent event) =>
      event.logicalKey == LogicalKeyboardKey.contextMenu ||
      ShortcutHelper.matchesShortcut(event, 'shift+f10');

  /// פותח את תפריט השורה המסומנת שמתחת ל-[list]; false כשאין שורה או תפריט.
  static bool openMenu(BuildContext list, KeyEvent event) {
    if (event is! KeyDownEvent || !_isMenuKey(event)) return false;
    AppContextMenuRegionState? region;
    void visit(Element element, bool inMarked) {
      if (region != null) return;
      if (inMarked && element is StatefulElement) {
        final state = element.state;
        if (state is AppContextMenuRegionState) {
          region = state;
          return;
        }
      }
      final widget = element.widget;
      final marked = inMarked || widget is MarkedListRow && widget.isMarked;
      element.visitChildren((child) => visit(child, marked));
    }

    list.visitChildElements((child) => visit(child, false));
    final found = region;
    if (found == null) return false;
    unawaited(found.showMenu());
    return true;
  }

  @override
  Widget build(BuildContext context) => child;
}

/// סדר המעבר של רשימה עם שורות [MarkedListRow].
class MarkedListFocusGroup extends StatelessWidget {
  const MarkedListFocusGroup({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => FocusTraversalOrder(
    order: NavTreeFocusGroup.traversalOrder,
    child: FocusTraversalGroup(policy: _MarkedFirstPolicy(), child: child),
  );
}

/// בכניסה לרשימה השורה המסומנת ראשונה; מתוך הרשימה הסדר הוא סדר הקריאה, כדי
/// ש-Tab ימשיך ממנה לשורה שאחריה.
class _MarkedFirstPolicy extends ReadingOrderTraversalPolicy {
  @override
  Iterable<FocusNode> sortDescendants(
    Iterable<FocusNode> descendants,
    FocusNode currentNode,
  ) {
    final sorted = super.sortDescendants(descendants, currentNode).toList();
    if (sorted.contains(currentNode)) return sorted;
    bool isMarked(FocusNode node) =>
        node.context
            ?.findAncestorWidgetOfExactType<MarkedListRow>()
            ?.isMarked ??
        false;
    return [
      ...sorted.where(isMarked),
      ...sorted.where((node) => !isMarked(node)),
    ];
  }
}
