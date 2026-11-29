final _hadranMarkup = RegExp(
  r'^\s*(?:<br\s*/?>\s*)*<big>\s*<(strong|b)>'
  r'([^<]+)</\1>\s*</big>(?:\s*<br\s*/?>)*\s*$',
  caseSensitive: false,
);
final _hebrewMarks = RegExp(
  r'[\u0591-\u05BD\u05BF\u05C1\u05C2\u05C4\u05C5\u05C7]',
);
final _hadranText = RegExp(r'^הדרן\s+עלך\s+[א-ת][א-ת\s־׳״]*[.:׃]?$');
final _breaks = RegExp(r'<br\s*/?>', caseSensitive: false);

/// שורת סיום עצמאית ומודגשת במבנה הספרייה; ציטוט בתוך פירוש אינו סיום פרק.
bool isStandaloneHadran(String html) {
  if (!html.trimLeft().startsWith('<')) return false;
  final match = _hadranMarkup.firstMatch(html);
  return match != null &&
      _hadranText.hasMatch(match.group(2)!.replaceAll(_hebrewMarks, '').trim());
}

/// מסיר את רווחי ה-HTML רק בתצוגה; המקור קובע גם כשנוספו סמני חיפוש וקישורים.
/// תבנית המקור מתירה BR רק בקצוות. הם מוסרים גם אם הערה עוטפת את כל השורה.
String? hadranDisplayHtml(String html, {required String source}) =>
    isStandaloneHadran(source) ? html.replaceAll(_breaks, '') : null;
