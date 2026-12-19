/// כתב נטוי בגוף הספר מוצג בלי נטייה, ובעיצוב שמחליף את תפקידו
/// (תצוגה בלבד; קבצי הספרים אינם משתנים).
///
/// נטייה של אות עברית אינה נוחה לקריאה, ובטלה לבדה מחזירה את הקטע לעיצוב
/// רגיל ומוחקת את ההבחנה. לכן כל קטע נטוי מסומן במחלקה לפי היקפו בשורה,
/// ולכל היקף עיצוב משלו:
/// - [kBodyItalicWordClass] — מילה או מושג (עד [_wordMaxWords] מילים): הגדלה
///   מועטת וגוון דיו מעט שונה.
/// - [kBodyItalicSentenceClass] — משפט או מובאה: קו דק ובהיר מתחת.
/// - [kBodyItalicParagraphClass] — פסקה (הקטע הוא כמעט כל השורה, או שהוא
///   חוצה מעבר שורה): גופן מוקטן ודיו בהיר יותר.
/// - [kBodyItalicPlainClass] — קטע שכבר מודגש או מוגדל (למשל ב'מכלול'),
///   וציון קצר (אות או מספר): אות ישרה בלבד; ההדגשה הקיימת מבחינה אותו,
///   וציון שהוגדל היה נראה כמילה.
///
/// הסימון נעשה בווידג'ט התצוגה ולא ב-`processText`: הפלט של `processText`
/// משמש גם העתקה, הערות אישיות ותוספים, ושם ה-HTML נשאר כמו שהוא.
library;

import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:otzaria/theme/app_surfaces.dart';

const String kBodyItalicWordClass = 'body-it-word';
const String kBodyItalicSentenceClass = 'body-it-sentence';
const String kBodyItalicParagraphClass = 'body-it-par';
const String kBodyItalicPlainClass = 'body-it-plain';

/// הגדלת מילה נטויה, ביחס לגופן הסובב.
const double kBodyItalicWordScale = 1.08;

/// הקטנת פסקה נטויה, ביחס לגופן הסובב.
const double kBodyItalicParagraphScale = 0.9;

/// עובי הקו שמתחת למשפט נטוי, ביחס לעובי שהגופן מגדיר.
const double kBodyItalicRuleThickness = 0.6;

const int _wordMaxWords = 3;
const double _paragraphShare = 0.85;
const double _emphasisShare = 0.95;

/// גווני העיצוב, נגזרים מצבע הטקסט ולכן מתאימים למצב בהיר ולמצב כהה.
@immutable
class BodyItalicPalette {
  const BodyItalicPalette._(this.word, this.paragraph, this.rule);

  factory BodyItalicPalette.fromInk(Color ink) => BodyItalicPalette._(
    AppSurfaces.readerItalicWord(ink),
    AppSurfaces.readerItalicParagraph(ink),
    AppSurfaces.readerItalicRule(ink),
  );

  /// צבע מילה נטויה.
  final Color word;

  /// צבע פסקה נטויה.
  final Color paragraph;

  /// צבע הקו שמתחת למשפט נטוי.
  final Color rule;

  @override
  bool operator ==(Object other) =>
      other is BodyItalicPalette &&
      other.word == word &&
      other.paragraph == paragraph &&
      other.rule == rule;

  @override
  int get hashCode => Object.hash(word, paragraph, rule);
}

/// ה-CSS של קטע נטוי מסומן, או null לקטע שאינו מסומן. [wordColorCss],
/// [paragraphColorCss] ו-[ruleColorCss] — ערכי `color` (או סימני צבע של
/// מסלול הספאנים).
Map<String, String>? bodyItalicCss(
  Set<String> classes, {
  required String wordColorCss,
  required String paragraphColorCss,
  required String ruleColorCss,
}) {
  if (classes.contains(kBodyItalicWordClass)) {
    return {
      'font-style': 'normal',
      'font-size': '${kBodyItalicWordScale}em',
      'color': wordColorCss,
    };
  }
  if (classes.contains(kBodyItalicSentenceClass)) {
    return {
      'font-style': 'normal',
      'text-decoration-line': 'underline',
      'text-decoration-color': ruleColorCss,
      'text-decoration-thickness':
          '${(kBodyItalicRuleThickness * 100).round()}%',
    };
  }
  if (classes.contains(kBodyItalicParagraphClass)) {
    return {
      'font-style': 'normal',
      'font-size': '${kBodyItalicParagraphScale}em',
      'color': paragraphColorCss,
    };
  }
  if (classes.contains(kBodyItalicPlainClass)) {
    return const {'font-style': 'normal'};
  }
  return null;
}

/// אותו עיצוב כ-[bodyItalicCss], ישירות על TextStyle (קריאה רציפה). צבע
/// הטקסט נלקח מ-[parent]; בלעדיו הגוונים אינם משתנים.
TextStyle? bodyItalicTextStyle(Set<String> classes, TextStyle parent) {
  final ink = parent.color;
  final palette = ink == null ? null : BodyItalicPalette.fromInk(ink);
  final size = parent.fontSize ?? 18;
  if (classes.contains(kBodyItalicWordClass)) {
    return parent.copyWith(
      fontStyle: FontStyle.normal,
      fontSize: size * kBodyItalicWordScale,
      color: palette?.word,
    );
  }
  if (classes.contains(kBodyItalicSentenceClass)) {
    return parent.copyWith(
      fontStyle: FontStyle.normal,
      decoration: TextDecoration.combine([
        if (parent.decoration != null) parent.decoration!,
        TextDecoration.underline,
      ]),
      decorationColor: palette?.rule,
      decorationThickness: kBodyItalicRuleThickness,
    );
  }
  if (classes.contains(kBodyItalicParagraphClass)) {
    return parent.copyWith(
      fontStyle: FontStyle.normal,
      fontSize: size * kBodyItalicParagraphScale,
      color: palette?.paragraph,
    );
  }
  if (classes.contains(kBodyItalicPlainClass)) {
    return parent.copyWith(fontStyle: FontStyle.normal);
  }
  return null;
}

final RegExp _token = RegExp(
  r'<(/?)([a-zA-Z][a-zA-Z0-9]*)([^>]*)>|[^<]+|<',
  dotAll: true,
);
final RegExp _space = RegExp(r'\s+');
// ציון: אות, מספר או כוכבית, אולי בסוגריים — מוצג באות ישרה בלבד.
final RegExp _markLike = RegExp(
  r'''^[(\[]?[0-9\u05D0-\u05EA*'"\u05F3\u05F4]{1,3}[)\].]?$''',
);
final RegExp _tags = RegExp(r'<[^>]*>');
final RegExp _entity = RegExp(r'&[a-zA-Z0-9#]+;');
final RegExp _nbsp = RegExp(r'&(nbsp|#160|#xa0);', caseSensitive: false);
final RegExp _classAttr = RegExp(
  r'''\sclass\s*=\s*(["'])(.*?)\1''',
  dotAll: true,
);
final RegExp _styleAttr = RegExp(
  r'''\sstyle\s*=\s*(["'])(.*?)\1''',
  dotAll: true,
);
final RegExp _italicStyle = RegExp(
  r'font-style\s*:\s*italic',
  caseSensitive: false,
);
final RegExp _boldStyle = RegExp(
  r'font-weight\s*:\s*(bold|[6-9]00)',
  caseSensitive: false,
);
final RegExp _largeStyle = RegExp(
  r'font-size\s*:\s*(larger|x+-large|large|1\.[1-9]|[2-9]|1[0-9]{2,}%)',
  caseSensitive: false,
);

bool _isItalicTag(String t) => t == 'i' || t == 'em' || t == 'cite';
bool _isEmphasisTag(String t) =>
    t == 'b' || t == 'strong' || t == 'big' || t.length == 2 && t[0] == 'h';
bool _isVoid(String t) => t == 'br' || t == 'img' || t == 'hr' || t == 'wbr';

// ישות היא תו אחד (`בר&quot;ה` מילה אחת), ורק רווח קשיח הוא רווח.
String _visible(String html) => html
    .replaceAll(_tags, ' ')
    .replaceAll(_nbsp, ' ')
    .replaceAll(_entity, '\'')
    .replaceAll(_space, ' ')
    .trim();

int _letters(String s) => s.replaceAll(_space, '').length;

class _Open {
  _Open(this.name, {required this.italic, required this.emphasis});
  final String name;
  final bool italic;
  final bool emphasis;
}

class _Span {
  _Span(this.tokenIndex, {required this.emphasized});
  final int tokenIndex;
  final bool emphasized;
  final StringBuffer text = StringBuffer();
  bool crossesBreak = false;
  int letters = 0;
  int emphasisLetters = 0;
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

/// מחזיר את ה-HTML כשכל קטע נטוי חיצוני נושא את מחלקת היקפו; שאר הטקסט אינו
/// משתנה. נטוי הוא `<i>`, `<em>`, `<cite>` ותג שה-style שלו `font-style:
/// italic`.
String markBodyItalic(String html) {
  final cached = _cache.remove(html);
  if (cached != null) return _cache[html] = cached;
  final result = _mark(html);
  _cache[html] = result;
  if (_cache.length > _cacheMaxLines) _cache.remove(_cache.keys.first);
  return result;
}

final LinkedHashMap<String, String> _cache = LinkedHashMap<String, String>();
const int _cacheMaxLines = 256;

/// המחלקה של קטע נטוי לפי היקפו, או null לקטע ריק (למשל עוגן מפרש
/// `<i data-commentator>`), שאינו מסומן. [lineLetters] — מניין האותיות בשורה.
String? bodyItalicClassFor({
  required String spanText,
  required int lineLetters,
  bool emphasized = false,
  bool crossesBreak = false,
}) {
  final text = _visible(spanText);
  final letters = _letters(text);
  if (letters == 0) return null;
  if (emphasized || _markLike.hasMatch(text)) return kBodyItalicPlainClass;
  if (crossesBreak ||
      lineLetters > 0 && letters >= lineLetters * _paragraphShare) {
    return kBodyItalicParagraphClass;
  }
  if (text.split(' ').length <= _wordMaxWords) return kBodyItalicWordClass;
  return kBodyItalicSentenceClass;
}

String _mark(String html) {
  final lower = html.toLowerCase();
  if (!lower.contains('<i') &&
      !lower.contains('<em') &&
      !lower.contains('<cite') &&
      !lower.contains('italic')) {
    return html;
  }
  final tokens = _token.allMatches(html).toList();
  final stack = <_Open>[];
  final roles = <int, String>{};
  _Span? cur;
  int? lineLetters;

  for (var k = 0; k < tokens.length; k++) {
    final m = tokens[k];
    final name = m.group(2)?.toLowerCase();
    if (name == null) {
      if (cur != null) {
        final text = m.group(0)!;
        final n = _letters(_visible(text));
        cur.text.write(text);
        cur.letters += n;
        if (stack.any((o) => o.emphasis)) cur.emphasisLetters += n;
      }
      continue;
    }
    if (_isVoid(name)) {
      if (name == 'br' && cur != null) cur.crossesBreak = true;
      continue;
    }
    final closing = m.group(1) == '/';
    if (!closing) {
      final attrs = m.group(3) ?? '';
      final style = _styleAttr.firstMatch(attrs)?.group(2) ?? '';
      final italic = _isItalicTag(name) || _italicStyle.hasMatch(style);
      final emphasis =
          _isEmphasisTag(name) ||
          _boldStyle.hasMatch(style) ||
          _largeStyle.hasMatch(style);
      if (italic && cur == null) {
        // קטע נטוי שעוטף אותו מודגש או מוגדל — או שהוא עצמו כזה.
        cur = _Span(
          k,
          emphasized:
              stack.any((o) => o.emphasis) ||
              _boldStyle.hasMatch(style) ||
              _largeStyle.hasMatch(style),
        );
      }
      stack.add(_Open(name, italic: italic, emphasis: emphasis));
      continue;
    }
    for (var j = stack.length - 1; j >= 0; j--) {
      if (stack[j].name != name) continue;
      stack.removeRange(j, stack.length);
      if (cur != null && !stack.any((o) => o.italic)) {
        final span = cur;
        lineLetters ??= _letters(_visible(html));
        final cls = bodyItalicClassFor(
          spanText: span.text.toString(),
          lineLetters: lineLetters,
          crossesBreak: span.crossesBreak,
          emphasized:
              span.emphasized ||
              span.letters > 0 &&
                  span.emphasisLetters >= span.letters * _emphasisShare,
        );
        if (cls != null) roles[span.tokenIndex] = cls;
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
