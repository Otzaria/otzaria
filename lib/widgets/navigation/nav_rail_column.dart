import 'package:flutter/material.dart';
import 'package:otzaria/widgets/feedback/edge_scrollbar_behavior.dart';

/// עמודת סרגל הניווט הצדי: [items] למעלה, [bottomItem] צמוד לתחתית.
///
/// כשגובה החלון קטן מדי (מקלדת וירטואלית פתוחה) העמודה גולשת במקום לחרוג —
/// אין להחליף בחישוב גובה משוער לפריט, שאינו מדויק ומחזיר את החריגה.
class NavRailColumn extends StatelessWidget {
  const NavRailColumn({
    super.key,
    required this.items,
    required this.bottomItem,
    this.iconOnly = false,
  });

  /// פריטי הניווט העליונים, לפי סדרם.
  final List<Widget> items;

  /// הפריט הצמוד לתחתית הסרגל (הגדרות).
  final Widget bottomItem;

  /// הפריטים אייקונים בלבד, ברוחב יעד הלחיצה בדיוק. פס הגלילה מצויר אז
  /// בשוליים שלצד האייקון ולא ברצועה משלו, שהייתה מצרה את הכפתורים.
  final bool iconOnly;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return ScrollConfiguration(
          behavior: EdgeScrollbarBehavior.right(reserveGutter: !iconOnly),
          child: SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: constraints.maxHeight.isFinite
                    ? constraints.maxHeight
                    : 0,
              ),
              child: IntrinsicHeight(
                child: Column(
                  children: [...items, const Spacer(), bottomItem],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
