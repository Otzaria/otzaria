import 'package:otzaria/shortcuts/shortcut_helper.dart';

const _noBreakSpace = '\u00A0';

/// צירוף לתצוגה בפני עצמו (כפתור, תיבת ההקלטה): נשבר רק אחרי סימן ה-`+`.
String shortcutLabel(String combo) => ShortcutHelper.formatShortcutForDisplay(
  combo,
).replaceAll(' +', '$_noBreakSpace+').replaceAll('Page ', 'Page$_noBreakSpace');

/// צירוף בתוך משפט: אינו נשבר, ונקרא משמאל לימין גם בעברית.
String isolatedShortcut(String combo) {
  final label = ShortcutHelper.formatShortcutForDisplay(combo);
  return '\u2066${label.replaceAll(' ', _noBreakSpace)}\u2069';
}

/// [shortcutLabel] לכפתור בין כפתורים אחרים: נקרא משמאל לימין בלי `Directionality`
/// משלו, שהייתה הופכת את סדר המעבר ב-Tab.
String suggestedShortcut(String combo) => '\u2066${shortcutLabel(combo)}\u2069';
