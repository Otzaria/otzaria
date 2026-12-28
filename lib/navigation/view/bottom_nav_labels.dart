import 'package:flutter/material.dart';
import 'package:otzaria/theme/app_density.dart';

/// תוויות סרגל הניווט התחתון בטלפון (review-r3, q-bottom-bar).
///
/// תווית לכל יעד, כל עוד התווית הארוכה נכנסת ברוחב של יעד אחד. רק כשהיא לא
/// נכנסת — במסך צר מאוד, בגודל טקסט גדול או עם כלים מוצמדים — NavigationBar
/// היה שובר אותה לשתי שורות, ואז התווית מוצגת רק ליעד הנבחר.
///
/// ההחלטה נמדדת ולא לפי רוחב קבוע: TextPainter בסגנון התווית של הסרגל ובגודל
/// הטקסט של המשתמש, ולכן היא נכונה בעברית ובאנגלית ובכל גופן.
abstract final class BottomNavLabels {
  /// NavigationBar מגביל את גודל הטקסט בתוויות ל־1.3
  /// (`_kMaxLabelTextScaleFactor` ב־navigation_bar.dart של Flutter). המדידה
  /// מגבילה באותה תקרה.
  static const double maxLabelTextScale = 1.3;

  /// האם כל [labels] נכנסות בשורה אחת ברוחב של יעד, בסרגל ברוחב [barWidth].
  static bool allFit(
    BuildContext context, {
    required double barWidth,
    required List<String> labels,
  }) {
    if (labels.isEmpty) return true;
    // NavigationBar עוטף את היעדים ב־SafeArea, והיעדים מתחלקים ברוחב שווה.
    final padding = MediaQuery.paddingOf(context);
    final perDestination =
        (barWidth - padding.left - padding.right) / labels.length;
    final textScaler = MediaQuery.textScalerOf(
      context,
    ).clamp(maxScaleFactor: maxLabelTextScale);
    final direction = Directionality.of(context);
    final styles = _labelStyles(context);
    for (final label in labels) {
      for (final style in styles) {
        final painter = TextPainter(
          text: TextSpan(text: label, style: style),
          textDirection: direction,
          textScaler: textScaler,
        )..layout();
        final width = painter.maxIntrinsicWidth;
        painter.dispose();
        if (width > perDestination) return false;
      }
    }
    return true;
  }

  /// תווית לכל יעד כשכולן נכנסות; אחרת רק ליעד הנבחר. בצפיפות מצומצמת
  /// בלי תוויות: הסרגל בגובה 48 (#4787), והשם ב-tooltip ובקורא המסך.
  static NavigationDestinationLabelBehavior behaviorFor(
    BuildContext context, {
    required double barWidth,
    required List<String> labels,
  }) => AppDensity.of(context).isCompact
      ? NavigationDestinationLabelBehavior.alwaysHide
      : allFit(context, barWidth: barWidth, labels: labels)
      ? NavigationDestinationLabelBehavior.alwaysShow
      : NavigationDestinationLabelBehavior.onlyShowSelected;

  /// הרווח של הבלון ממרכז היעד, כמו בטולטיפ של [NavigationDestination].
  static const double _tooltipOffset = 42;

  /// יעד בסרגל. כשהתווית גלויה הטולטיפ הוא [shortcut] בלבד, כי השם כבר כתוב;
  /// כשהיא מוסתרת — "שם (קיצור)" על כל היעד, כדי שאפשר יהיה
  /// לגלות את שמו. קורא המסך מקבל תמיד את השם מהתווית ואת הקיצור כטולטיפ, כל
  /// אחד פעם אחת.
  static Widget destination({
    required Widget icon,
    Widget? selectedIcon,
    required String label,
    String shortcut = '',
    required bool labelVisible,
  }) => _BarDestination(
    tooltip: labelVisible
        ? null
        : (child) => Tooltip(
            message: shortcut.isEmpty ? label : '$label ($shortcut)',
            // השם והקיצור נכנסים לסמנטיקה מהיעד עצמו.
            excludeFromSemantics: true,
            preferBelow: false,
            verticalOffset: _tooltipOffset,
            child: child,
          ),
    child: NavigationDestination(
      tooltip: '',
      // פעולה שהמשתמש ביטל את הקיצור שלה — בלי tooltip ריק.
      icon: shortcut.isEmpty
          ? icon
          : labelVisible
          ? Tooltip(preferBelow: false, message: shortcut, child: icon)
          : Semantics(tooltip: shortcut, child: icon),
      selectedIcon: selectedIcon,
      label: label,
    ),
  );

  /// האם התווית של יעד גלויה תחת [behavior].
  static bool isVisible(
    NavigationDestinationLabelBehavior behavior, {
    required bool selected,
  }) => switch (behavior) {
    NavigationDestinationLabelBehavior.alwaysShow => true,
    NavigationDestinationLabelBehavior.onlyShowSelected => selected,
    NavigationDestinationLabelBehavior.alwaysHide => false,
  };

  /// סגנון התווית כמו ש־NavigationBar פותר אותו: מערכת הנושא של הסרגל, ואם
  /// אין — labelMedium (ברירת המחדל של M3). יעד נבחר ויעד שלא נבחר נמדדים
  /// שניהם, למקרה שהמשקל שונה ביניהם.
  static List<TextStyle?> _labelStyles(BuildContext context) {
    final themed = NavigationBarTheme.of(context).labelTextStyle;
    final fallback = Theme.of(context).textTheme.labelMedium;
    return [
      themed?.resolve(const {WidgetState.selected}) ?? fallback,
      themed?.resolve(const {}) ?? fallback,
    ];
  }
}

/// יעד עם העטיפה של [tooltip], או בלעדיה. המפתח שומר על היעד כשהעטיפה מתחלפת:
/// בלעדיו הוא היה נבנה מחדש כשבוחרים אותו, והמיקוד במקלדת הולך לאיבוד.
class _BarDestination extends StatefulWidget {
  const _BarDestination({required this.tooltip, required this.child});

  final Widget Function(Widget child)? tooltip;
  final NavigationDestination child;

  @override
  State<_BarDestination> createState() => _BarDestinationState();
}

class _BarDestinationState extends State<_BarDestination> {
  final _destinationKey = GlobalKey(debugLabel: 'bottom bar destination');

  @override
  Widget build(BuildContext context) {
    final destination = KeyedSubtree(key: _destinationKey, child: widget.child);
    return widget.tooltip?.call(destination) ?? destination;
  }
}
