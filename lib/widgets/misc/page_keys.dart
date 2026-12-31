import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/theme/app_motion.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/misc/progressive_scrolling.dart';

final _edgeKeys = {LogicalKeyboardKey.home, LogicalKeyboardKey.end};
final _pageKeys = {
  ..._edgeKeys,
  LogicalKeyboardKey.pageUp,
  LogicalKeyboardKey.pageDown,
};

/// לחיצה או החזקה של PageUp/PageDown/Home/End בלי מקש צירוף. צירופים (Ctrl+Home,
/// Alt+PageDown) שייכים לקיצורים.
bool isPageKey(KeyEvent event) =>
    event is! KeyUpEvent &&
    _pageKeys.contains(event.logicalKey) &&
    ShortcutHelper.hasNoModifiers;

/// PageUp/PageDown ו-Home/End של אזור: גוללים את הרשימה שבה הפוקוס, וכשהוא
/// מחוץ לרשימה (שדה חיפוש, כותרת, שום רכיב) את הרשימה הגדולה באזור. Flutter
/// מחפש רשימה רק מעל הפוקוס, ולא ממפה Home/End לגלילה כלל.
///
/// בשדה חד־שורתי Home/End נשארים לסמן, ושדה רב־שורתי מקבל את כל המקשים.
KeyEventResult handlePageKeys(BuildContext region, KeyEvent event) =>
    _handlePageKey(event, () => findScrollPosition(region));

/// כמו [handlePageKeys], לרשימה ידועה.
KeyEventResult handlePageKeysOf(ScrollController controller, KeyEvent event) =>
    _handlePageKey(
      event,
      () => controller.hasClients ? controller.position : null,
    );

KeyEventResult _handlePageKey(
  KeyEvent event,
  ScrollPosition? Function() findPosition,
) {
  if (!isPageKey(event)) return KeyEventResult.ignored;
  final key = event.logicalKey;
  final isEdge = _edgeKeys.contains(key);
  if (ShortcutHelper.isEditingText && (isEdge || !_isSingleLineField)) {
    return KeyEventResult.ignored;
  }
  final position = findPosition();
  if (position == null) return KeyEventResult.ignored;
  if (isEdge) {
    unawaited(scrollToEdge(position, start: key == LogicalKeyboardKey.home));
  } else {
    animatePageScroll(position, forward: key == LogicalKeyboardKey.pageDown);
  }
  return KeyEventResult.handled;
}

/// [handlePageKeys] ו-[handleLineKeys] יחד, לצומת [node] שעוטף מסך שלם.
KeyEventResult handleScreenScrollKeys(FocusNode node, KeyEvent event) {
  final region = node.context;
  return region != null && isPageKey(event)
      ? handlePageKeys(region, event)
      : handleLineKeys(node, event);
}

/// חץ למעלה או למטה כשהפוקוס על [node] עצמו, כמו אחרי כניסה למסך: גולל שורה.
/// בלי זה החץ נבלע בהעברת פוקוס שאין לה יעד.
KeyEventResult handleLineKeys(FocusNode node, KeyEvent event) {
  final region = node.context;
  final isUp = event.logicalKey == LogicalKeyboardKey.arrowUp;
  if (region == null ||
      event is KeyUpEvent ||
      !isUp && event.logicalKey != LogicalKeyboardKey.arrowDown ||
      !node.hasPrimaryFocus ||
      !ShortcutHelper.hasNoModifiers) {
    return KeyEventResult.ignored;
  }
  return scrollByLine(region, up: isUp)
      ? KeyEventResult.handled
      : KeyEventResult.ignored;
}

/// 50 פיקסלים, כמו `ScrollAction` של Flutter. false כשאין מה לגלול.
bool scrollByLine(BuildContext region, {required bool up}) {
  final position = findScrollPosition(region);
  if (position == null) return false;
  unawaited(
    // משך אפס (הפחתת אנימציות) = moveTo קופץ.
    position.moveTo(
      (position.pixels + (up ? -50 : 50)).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
      duration: AppMotion.duration(
        region,
        const Duration(milliseconds: 100),
      ),
      curve: Curves.easeInOut,
    ),
  );
  return true;
}

bool get _isSingleLineField =>
    primaryFocus?.context
        ?.findAncestorStateOfType<EditableTextState>()
        ?.widget
        .maxLines ==
    1;

/// הגלילה האנכית שמקשי הדפדוף של [region] שייכים לה: הקרובה ביותר מעל הפוקוס,
/// ואם אין כזו באזור, הגבוהה ביותר בו. null כשאין מה לגלול.
ScrollPosition? findScrollPosition(BuildContext region) {
  if (!region.mounted) return null;
  final focused = primaryFocus?.context;
  if (focused != null && focused.mounted) {
    ScrollPosition? found;
    var inRegion = false;
    focused.visitAncestorElements((element) {
      if (identical(element, region)) {
        inRegion = true;
        return false;
      }
      found ??= _scrollablePosition(element);
      return true;
    });
    if (inRegion && found != null) return found;
  }
  ScrollPosition? tallest;
  void visit(Element element) {
    final widget = element.widget;
    // לשונית מוסתרת או חלונית סגורה.
    if (widget is Offstage && widget.offstage ||
        widget is Focus && !widget.descendantsAreFocusable) {
      return;
    }
    final position = _scrollablePosition(element);
    if (position == null) {
      element.visitChildren(visit);
    } else if (tallest == null ||
        position.viewportDimension > tallest!.viewportDimension) {
      tallest = position;
    }
  }

  region.visitChildElements(visit);
  return tallest;
}

ScrollPosition? _scrollablePosition(Element element) {
  if (element is! StatefulElement) return null;
  final state = element.state;
  if (state is! ScrollableState ||
      axisDirectionToAxis(state.axisDirection) != Axis.vertical) {
    return null;
  }
  final position = state.position;
  return position.hasContentDimensions &&
          position.maxScrollExtent > position.minScrollExtent &&
          position.physics.shouldAcceptUserOffset(position)
      ? position
      : null;
}

/// גולל אל תחילת [position] או אל סופו. ברשימה עצלה הקצה משוער ומתעדכן כשהשורות
/// נבנות, ולכן ממשיכים אליו עד שהוא יציב או שהמשתמש גלל.
Future<void> scrollToEdge(
  ScrollPosition position, {
  required bool start,
}) async {
  final reversed = axisDirectionIsReversed(position.axisDirection);
  double edge() =>
      start != reversed ? position.minScrollExtent : position.maxScrollExtent;
  var target = edge();
  await AppMotion.scrollPosition(
    position,
    target,
    AppTokens.animPanelOpacity,
    curve: Curves.easeOut,
  );
  for (var i = 0; i < 20; i++) {
    if (position.context.notificationContext?.mounted != true ||
        (position.pixels - target).abs() > 0.5) {
      return;
    }
    await WidgetsBinding.instance.endOfFrame;
    if (position.context.notificationContext?.mounted != true ||
        (edge() - target).abs() <= 0.5) {
      return;
    }
    target = edge();
    position.jumpTo(target);
  }
}

/// מאזין בלבד: נותן ל-[child] את [handlePageKeys] גם כשהפוקוס בשדה חיפוש או
/// בפקד שאינו בתוך הרשימה. רכיב פנימי שמטפל במקש קודם לו.
class PageKeysRegion extends StatelessWidget {
  const PageKeysRegion({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    includeSemantics: false,
    onKeyEvent: (_, event) => handlePageKeys(context, event),
    child: child,
  );
}
