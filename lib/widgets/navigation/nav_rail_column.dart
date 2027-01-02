import 'package:flutter/material.dart';
import 'package:otzaria/widgets/feedback/edge_scrollbar_behavior.dart';
import 'package:otzaria/widgets/misc/reveal_focus_on_resize.dart';

/// עמודת סרגל הניווט הצדי: [items] למעלה, [bottomItem] צמוד לתחתית.
///
/// כשהפריטים לא נכנסים בגובה החלון הם גוללים, ו-[bottomItem] נשאר במקומו
/// ונראה שלם. כשהגובה קטן מדי גם לזה (מקלדת וירטואלית פתוחה) העמודה כולה
/// גוללת במקום לחרוג — אין להחליף בחישוב גובה משוער לפריט, שאינו מדויק
/// ומחזיר את החריגה.
class NavRailColumn extends StatefulWidget {
  const NavRailColumn({
    super.key,
    required this.items,
    required this.bottomItem,
  });

  /// פריטי הניווט העליונים, לפי סדרם.
  final List<Widget> items;

  /// הפריט הצמוד לתחתית הסרגל (הגדרות).
  final Widget bottomItem;

  @override
  State<NavRailColumn> createState() => _NavRailColumnState();
}

class _NavRailColumnState extends State<NavRailColumn> {
  /// מתחת לגובה הזה הפריט התחתון גולל עם השאר: מקובע, הוא היה תופס את רוב
  /// העמודה (בהגדלת טקסט 2 הוא כ-80).
  static const double _minHeightForPinnedBottom = 200;

  // הפריט התחתון עובר בין שני מקומות, והמפתח שומר עליו את המיקוד במקלדת.
  // שאר הפריטים נשארים באותו מקום בעץ בכל גובה.
  final _bottomKey = GlobalKey(debugLabel: 'nav rail bottom item');

  @override
  Widget build(BuildContext context) {
    final bottomItem = KeyedSubtree(key: _bottomKey, child: widget.bottomItem);
    return LayoutBuilder(
      builder: (context, constraints) {
        final bounded = constraints.maxHeight.isFinite;
        final pinned =
            bounded && constraints.maxHeight >= _minHeightForPinnedBottom;
        return Column(
          mainAxisSize: bounded ? MainAxisSize.max : MainAxisSize.min,
          children: [
            Flexible(
              flex: bounded ? 1 : 0,
              fit: bounded ? FlexFit.tight : FlexFit.loose,
              // פס הגלילה מצויר בשוליים שלצד האייקונים ולא ברצועה משלו,
              // שהייתה מזיזה אותם מאמצע הסרגל אל הקצה שלו.
              child: ScrollConfiguration(
                behavior: const EdgeScrollbarBehavior.right(
                  reserveGutter: false,
                ),
                child: RevealFocusOnResize(
                  child: SingleChildScrollView(
                    child: Column(
                      children: [...widget.items, if (!pinned) bottomItem],
                    ),
                  ),
                ),
              ),
            ),
            if (pinned) bottomItem,
          ],
        );
      },
    );
  }
}
