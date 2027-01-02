import 'package:flutter/widgets.dart';
import 'package:otzaria/theme/app_motion.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart'
    show ListController;

/// גלילה מינימלית שמציגה פריט בנוי ברשימה עצלה כולו, וראשו גם כשהוא גבוה
/// מהחלון.
void revealListItem(ListController list, ScrollController scroll, int index) {
  if (!list.isAttached || !scroll.hasClients) return;
  final position = scroll.position;
  final top = list.getOffsetToReveal(index, 0);
  final bottom = list.getOffsetToReveal(index, 1);
  final double target;
  if (bottom > top || position.pixels > top) {
    target = top;
  } else if (position.pixels < bottom) {
    target = bottom;
  } else {
    return;
  }
  AppMotion.scrollPosition(
    position,
    target.clamp(position.minScrollExtent, position.maxScrollExtent),
    AppTokens.animFast,
  );
}
