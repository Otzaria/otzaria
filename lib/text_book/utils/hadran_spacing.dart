final _hadranMarkup = RegExp(
  r'^\s*(?:<br\s*/?>\s*)*'
  r'(?=<big>\s*<(?:strong|b)>|<(?:strong|b)>\s*<big>)'
  r'<(big|strong|b)>\s*<(big|strong|b)>([^<]+)'
  r'(?:<br\s*/?>\s*)*(?:</\2>\s*</\1>|</\1>\s*</\2>)'
  r'(?:\s*<br\s*/?>)*\s*$',
  caseSensitive: false,
);
final _hebrewMarks = RegExp(
  r'[\u0591-\u05BD\u05BF\u05C1\u05C2\u05C4\u05C5\u05C7]',
);
final _hadranText = RegExp(
  r'^הדרן\s+עלך\s+[א-ת][א-ת\s־׳״]*'
  r'(?:,\s+וסליקא\s+לה\s+[א-ת][א-ת\s־׳״]*)?[.:׃]?$',
);
final _breaks = RegExp(r'<br\s*/?>', caseSensitive: false);

/// שורת סיום עצמאית ומודגשת במבנה הספרייה; ציטוט בתוך פירוש אינו סיום פרק.
bool isStandaloneHadran(String html) {
  if (!html.trimLeft().startsWith('<')) return false;
  final match = _hadranMarkup.firstMatch(html);
  return match != null &&
      _hadranText.hasMatch(match.group(3)!.replaceAll(_hebrewMarks, '').trim());
}

/// מסיר את רווחי ה-HTML רק בתצוגה; המקור קובע גם כשנוספו סמני חיפוש וקישורים.
/// תבנית המקור מתירה BR רק בקצוות הטקסט, גם בתוך תגי העיצוב.
String? hadranDisplayHtml(String html, {required String source}) =>
    isStandaloneHadran(source) ? html.replaceAll(_breaks, '') : null;
