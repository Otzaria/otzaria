/// עיצוב נוח לקריאה לגוף הספר (תצוגה בלבד; קבצי הספרים אינם משתנים).
///
/// - כתב נטוי: אין עוד נטוי גורף. ביטול ההטייה לבדו מוחק את ההבחנה בספרים
///   שהנטוי בהם אינו מודגש, ולכן כל קטע נטוי מסומן במחלקה לפי תפקידו בשורה,
///   וה-CSS ב-`smart_text_css.dart` נותן לכל תפקיד עיצוב משלו:
///   - [kItalicBoldClass] — רובו מודגש: אות ישרה בלבד (ההדגשה מבחינה ממילא).
///   - [kItalicParClass] — השורה כולה נטויה: פסקה נפרדת (הערה, הוספה), אות קטנה.
///   - [kItalicTermClass] — בראש השורה, עד ארבע מילים: מונח או כותרת ערך.
///   - [kItalicQuoteClass] — כל השאר (מובאה, מילה מובלטת): צבע מעומעם.
/// - ירוק בוהק (למשל שמות בניינים ב'מכלול') — חום־בהיר שקט.
///
/// הסימון נעשה בווידג'ט התצוגה ולא ב-`processText`: הפלט של `processText`
/// משמש גם העתקה, הערות אישיות ותוספים, ושם ה-HTML צריך להישאר כמו שהוא.
library;

import 'dart:collection';

const String kItalicBoldClass = 'it-b';
const String kItalicParClass = 'it-par';
const String kItalicTermClass = 'it-term';
const String kItalicQuoteClass = 'it-q';

/// הצבע שבו מוחלף ירוק בוהק בגוף הספר.
const String kSoftBrownCss = '#8a6d3b';

const int _termMaxWords = 4;
const double _boldShare = 0.95;
const double _wholeLineShare = 0.9;

final RegExp _token = RegExp(
  r'<(/?)([a-zA-Z][a-zA-Z0-9]*)([^>]*)>|[^<]+|<',
  dotAll: true,
);
final RegExp _space = RegExp(r'\s+');
final RegExp _tags = RegExp(r'<[^>]*>');
final RegExp _classAttr = RegExp(
  r'''\sclass\s*=\s*(["'])(.*?)\1''',
  dotAll: true,
);
final RegExp _footnoteClass = RegExp(r'''class\s*=\s*["'][^"']*footnote''');
final RegExp _greenStyle = RegExp(r'color\s*:\s*green\b', caseSensitive: false);
final RegExp _greenAttr = RegExp(
  r'''color\s*=\s*(["'])green\1''',
  caseSensitive: false,
);

/// כל ההתאמות של גוף הספר לתצוגה, בשורה אחת.
///
/// נקרא בכל build של שורה נראית, ולכן התוצאה נשמרת במטמון חסום.
String applyBodyDisplay(String html) {
  final cached = _displayCache.remove(html);
  if (cached != null) return _displayCache[html] = cached;
  final result = softenGreen(markItalicRoles(html));
  if (identical(result, html)) return html;
  _displayCache[html] = result;
  if (_displayCache.length > _displayCacheMaxLines) {
    _displayCache.remove(_displayCache.keys.first);
  }
  return result;
}

final LinkedHashMap<String, String> _displayCache =
    LinkedHashMap<String, String>();
const int _displayCacheMaxLines = 256;

/// מחליף ירוק בוהק (`color: green`, `color="green"`) בחום־בהיר.
String softenGreen(String html) {
  if (!html.contains(_greenStyle) && !html.contains(_greenAttr)) return html;
  return html
      .replaceAll(_greenStyle, 'color: $kSoftBrownCss')
      .replaceAllMapped(
        _greenAttr,
        (m) => 'color=${m[1]}$kSoftBrownCss${m[1]}',
      );
}

bool _isItalic(String t) => t == 'i' || t == 'em' || t == 'cite';
bool _isBold(String t) => t == 'b' || t == 'strong';
bool _isVoid(String t) => t == 'br' || t == 'img' || t == 'hr' || t == 'wbr';

String _collapse(String s) => s.replaceAll(_space, ' ').trim();

int _letters(String s) => s.replaceAll(_space, '').length;

class _Open {
  _Open(this.name, this.italic, this.bold);
  final String name;
  final bool italic;
  final bool bold;
}

class _Span {
  _Span(this.tokenIndex);
  final int tokenIndex;
  final StringBuffer text = StringBuffer();
  int letters = 0;
  int boldLetters = 0;
}

String _withClass(String attrs, String cls) {
  final match = _classAttr.firstMatch(attrs);
  if (match == null) return '$attrs class="$cls"';
  final quote = match.group(1)!;
  return attrs.replaceRange(
    match.start,
    match.end,
    ' class=$quote${match.group(2)} $cls$quote',
  );
}

/// מחזיר את ה-HTML כשכל תג נטוי חיצוני נושא את מחלקת תפקידו; שאר הטקסט אינו
/// משתנה. תג נטוי שהוא גוף הערה (`class="footnote"`) אינו מסומן.
String markItalicRoles(String html) {
  if (!html.contains('<i') &&
      !html.contains('<em') &&
      !html.contains('<cite')) {
    return html;
  }
  final tokens = _token.allMatches(html).toList();
  final stack = <_Open>[];
  final roles = <int, String>{};
  _Span? cur;
  String? line;

  String role(_Span s) {
    if (s.letters == 0) return kItalicBoldClass;
    if (s.boldLetters >= s.letters * _boldShare) return kItalicBoldClass;
    final span = _collapse(s.text.toString());
    final whole = line ??= _collapse(html.replaceAll(_tags, ' '));
    if (span.length >= whole.length * _wholeLineShare) return kItalicParClass;
    if (whole.startsWith(span) && span.split(' ').length <= _termMaxWords) {
      return kItalicTermClass;
    }
    return kItalicQuoteClass;
  }

  for (var k = 0; k < tokens.length; k++) {
    final m = tokens[k];
    final name = m.group(2)?.toLowerCase();
    if (name == null) {
      if (cur != null) {
        final text = m.group(0)!;
        final n = _letters(text);
        cur.text.write(text);
        cur.letters += n;
        if (stack.any((o) => o.bold)) cur.boldLetters += n;
      }
      continue;
    }
    if (_isVoid(name)) continue;
    final closing = m.group(1) == '/';
    if (!closing) {
      final italic =
          _isItalic(name) && !_footnoteClass.hasMatch(m.group(3) ?? '');
      if (italic && cur == null) cur = _Span(k);
      stack.add(_Open(name, italic, _isBold(name)));
      continue;
    }
    for (var j = stack.length - 1; j >= 0; j--) {
      if (stack[j].name != name) continue;
      stack.removeRange(j, stack.length);
      if (cur != null && !stack.any((o) => o.italic)) {
        roles[cur.tokenIndex] = role(cur);
        cur = null;
      }
      break;
    }
  }
  if (roles.isEmpty) return html;

  final out = StringBuffer();
  for (var k = 0; k < tokens.length; k++) {
    final m = tokens[k];
    final cls = roles[k];
    if (cls == null) {
      out.write(m.group(0));
    } else {
      out.write('<${m.group(2)}${_withClass(m.group(3) ?? '', cls)}>');
    }
  }
  return out.toString();
}
