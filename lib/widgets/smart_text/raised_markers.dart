/// הגליפים השקופים בשורה שומרים סדר RTL ובחירה; השכבה מציירת אותם מורמים.
/// סימונים לחיצים מפנים hit-test מהציור אל העוגן המקורי בשורה.
library;

import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:otzaria/book_common/utils/link_anchor_variants.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';
import 'package:otzaria/widgets/smart_text/simple_inline_html.dart';

export 'package:otzaria/widgets/smart_text/raised_marker_overlay.dart';

/// מרקר הערה מסומן (`<sup class="footnote-marker">`) — מוקטן ונטוי.
const String kFootnoteMarkerClass = 'footnote-marker-number';

/// sup חשוף — אות הפניה מקובץ משתמש או superscript תוכני. מוקטן בלי נטייה,
/// באותו יחס שבו `<sup>` הוצג קודם בשלושת מסלולי הרינדור.
const String kRaisedSupClass = 'raised-sup';

/// style פשוט של sup (צבע/משקל/נטייה) שעוטף את הסימון, והציור המורם נושא אותו.
const String kRaisedSupStylePattern =
    r'(?:\s*(?:color|font-weight|font-style)\s*:[^;"]*(?:;|(?=")))+';

/// יחס גודל של מרקר הערה לגופן הטקסט.
const double kFootnoteMarkerScale = 0.75;

/// הרמת קו הבסיס של הסימון מעל קו הבסיס של הטקסט, כיחס מגודל גופן *הסימון*.
const double kRaisedMarkerRaiseFactor = 0.40;

/// סימון מורם אחד: הטקסט הגלוי שלו (כולל תווי בידוד הכיווניות), המופע שלו
/// בטקסט הקטע (בספירת indexOf לא-חופפת — אותה ספירה שמבצעת שכבת הציור),
/// והמטריקות שבהן הוא מוצג.
@immutable
class RaisedMarker {
  final String text;
  final int occurrence;

  /// יחס גודל הגופן ביחס לגופן הטקסט.
  final double scale;

  final bool italic;

  /// סימון לחיץ (עוגן) — hit-test על הציור המורם מופנה לעוגן שבשורה.
  final bool clickable;

  /// מצויר בצבע קישורי הספר.
  final bool useLinkColor;

  /// אינדקס הווריאנט הטיפוגרפי של אות מפרש (link-anchor-N), אם יש.
  final int? variantIndex;

  /// אות המפרש שחלונית התצוגה שלה פתוחה — מצוירת מודגשת עם רקע.
  final bool active;

  final String? inlineHtml;

  const RaisedMarker({
    required this.text,
    required this.occurrence,
    required this.scale,
    required this.italic,
    this.clickable = false,
    this.useLinkColor = false,
    this.variantIndex,
    this.active = false,
    this.inlineHtml,
  });

  @override
  bool operator ==(Object other) =>
      other is RaisedMarker &&
      text == other.text &&
      occurrence == other.occurrence &&
      scale == other.scale &&
      italic == other.italic &&
      clickable == other.clickable &&
      useLinkColor == other.useLinkColor &&
      variantIndex == other.variantIndex &&
      active == other.active &&
      inlineHtml == other.inlineHtml;

  @override
  int get hashCode => Object.hash(
    text,
    occurrence,
    scale,
    italic,
    clickable,
    useLinkColor,
    variantIndex,
    active,
    inlineHtml,
  );

  TextSpan textSpan(TextStyle style) {
    final parsed = inlineHtml == null
        ? null
        : SimpleInlineHtml.tryParse(inlineHtml!, style);
    return parsed == null
        ? TextSpan(text: text, style: style)
        : TextSpan(style: style, children: [parsed]);
  }

  @override
  String toString() =>
      'RaisedMarker("$text"#$occurrence scale:$scale italic:$italic'
      '${clickable ? ' clickable' : ''}'
      '${variantIndex != null ? ' variant:$variantIndex' : ''}'
      '${active ? ' active' : ''})';
}

class RaisedMarkers {
  RaisedMarkers._();

  // בסימוני processText תווי הבידוד תוחמים את כל התוכן, גם כשהחיפוש מוסיף span.
  // תגי טווח-ציטוט נסרקים בנפרד, כדי שטקסט הגוף לא ייבלע בין שני סימונים.
  static final RegExp _markerSpanRegex = RegExp(
    '(?:<span style="($kRaisedSupStylePattern)">)?'
    '<span class="($kFootnoteMarkerClass|$kRaisedSupClass)">'
    '([\u2066-\u2068].*?\u2069|.*?)</span>'
    '|<a class="book-note-marker"[^>]*>(.*?)</a>'
    '|<(a|span) class="link-anchor( [^"]*)?"[^>]*>(.*?)</\\5>'
    '|<a class="numbered-note-marker"[^>]*>'
    '<span class="$kRaisedSupClass">(.*?)</span></a>'
    '|(<a class="link-anchor-range"[^>]*>)|</a>',
    caseSensitive: false,
    dotAll: true,
  );
  static final RegExp _variantIndexRegex = RegExp(r'\blink-anchor-(\d+)\b');
  // עיצוב הסוגריים של processText עוטף תוכן כמו "(א)" ב-<small>; הגליף
  // בשורה מוקטן בהתאם, והציור המורם חייב להתלבש עליו באותו גודל בדיוק.
  static final RegExp _smallTagRegex = RegExp(
    r'<small\b',
    caseSensitive: false,
  );
  static final RegExp _bigTagRegex = RegExp(r'<big\b', caseSensitive: false);
  static final RegExp _sizeTagRegex = RegExp(
    r'<\s*(/?)\s*(small|big)\b[^>]*>',
    caseSensitive: false,
  );
  static final RegExp _htmlTagRegex = RegExp(r'<[^>]+>');

  /// מחלץ את רשימת הסימונים המורמים מ-HTML מעובד של קטע.
  ///
  /// ה-HTML עצמו אינו משתנה — הסימונים נשארים בשורה (שקופים) כדי לשמור מקום,
  /// סדר, בחירה והעתקה; הרשימה משמשת את שכבת הציור לאיתור ולציור.
  ///
  /// התוצאה נשמרת ב-LRU: הפונקציה נקראת לכל קטע נראה בכל build (גלילה =
  /// עשרות קריאות לפריים), בדיוק כמו המטמון של processText.
  static List<RaisedMarker> extract(String html) {
    if (!html.contains(kFootnoteMarkerClass) &&
        !html.contains(kRaisedSupClass) &&
        !html.contains('book-note-marker') &&
        !html.contains('class="link-anchor')) {
      return const [];
    }

    final cached = _cache.remove(html);
    if (cached != null) {
      _cache[html] = cached;
      return cached;
    }

    final result = _extractUncached(html);

    _cache[html] = result;
    _cacheChars += html.length;
    while (_cacheChars > _cacheMaxChars && _cache.length > 1) {
      final oldestKey = _cache.keys.first;
      _cache.remove(oldestKey);
      _cacheChars -= oldestKey.length;
    }

    return result;
  }

  static List<RaisedMarker> _extractUncached(String html) {
    // בונים אחרי הלולאה: מספרי המופע נספרים בסריקה אחת של הטקסט הגלוי המלא.
    final pending = <(String, int, RaisedMarker Function(int))>[];
    // הטקסט הגלוי שנצבר עד כה — לספירת מופעים של כל סימון.
    final visibleSoFar = StringBuffer();
    var index = 0;
    var outerSmalls = 0;
    var outerBigs = 0;
    var inRangeAnchor = false;

    for (final match in _markerSpanRegex.allMatches(html)) {
      final before = html.substring(index, match.start);
      visibleSoFar.write(_visibleText(before));
      for (final tag in _sizeTagRegex.allMatches(before)) {
        final closing = tag[1] == '/';
        if (tag[2]!.toLowerCase() == 'small') {
          outerSmalls = math.max(0, outerSmalls + (closing ? -1 : 1));
        } else {
          outerBigs = math.max(0, outerBigs + (closing ? -1 : 1));
        }
      }
      index = match.end;

      if (match[9] != null || match[0]!.toLowerCase() == '</a>') {
        inRangeAnchor = match[9] != null;
        continue;
      }

      final String rawContent;
      double scale;
      var italic = false;
      var clickable = false;
      var useLinkColor = false;
      int? variantIndex;
      var active = false;

      if (match[2] != null) {
        // תג סימון של processText — sup שהומר ל-span, עם ה-style שעוטף אותו.
        final isFootnote = match[2]!.toLowerCase() == kFootnoteMarkerClass;
        rawContent = match[1] == null
            ? match[3] ?? ''
            : '<span style="${match[1]}">${match[3]}</span>';
        scale = isFootnote ? kFootnoteMarkerScale : kHtmlSmallerFontScale;
        italic = isFootnote;
        clickable = inRangeAnchor;
        useLinkColor = inRangeAnchor;
      } else if (match[4] != null) {
        // סימון הערה מוטמעת לחיץ — אותן מטריקות של מרקר הערה, עם הפניית
        // לחיצה/ריחוף לציור המורם.
        rawContent = match[4]!;
        scale = kFootnoteMarkerScale;
        italic = true;
        clickable = true;
        useLinkColor = true;
      } else if (match[8] != null) {
        // סמן-אות מועמד; קיום הערה תואמת מתברר רק בריחוף.
        rawContent = match[8]!;
        scale = kHtmlSmallerFontScale;
        clickable = true;
      } else {
        // אות מפרש — צבע קישור, וריאנט טיפוגרפי קבוע למפרש, רקע כשפעילה.
        rawContent = match[7] ?? '';
        clickable = true;
        useLinkColor = true;
        final extraClasses = match[6] ?? '';
        final variantMatch = _variantIndexRegex.firstMatch(extraClasses);
        final parsedVariant = variantMatch == null
            ? null
            : int.tryParse(variantMatch[1]!);
        if (parsedVariant != null &&
            parsedVariant < kLinkAnchorVariants.length) {
          variantIndex = parsedVariant;
        }
        scale = linkAnchorVariantScale(variantIndex);
        active = extraClasses.contains('link-anchor-active');
      }

      // תגי small/big בתוך הסימון ובאבותיו משנים את גודל הגליף שבשורה.
      final smalls = outerSmalls + _smallTagRegex.allMatches(rawContent).length;
      final bigs = outerBigs + _bigTagRegex.allMatches(rawContent).length;
      if (smalls > 0 || bigs > 0) {
        scale *=
            math.pow(kHtmlSmallerFontScale, smalls) *
            math.pow(kHtmlLargerFontScale, bigs);
      }

      // תווי הבידוד (LRI/RLI/PDI) הם חלק מהטקסט הגלוי — נשארים בתבנית, וגם
      // הופכים אותה לייחודית יותר מול טקסט הגוף.
      final visibleContent = _visibleText(rawContent);
      // רווחי ציון נספרים כמו בפסקה, גם כשהגליף מצויר בלעדיהם.
      final isPointMarker = match[5] != null;
      final markerText = isPointMarker ? visibleContent.trim() : visibleContent;
      final visibleBeforeLength =
          visibleSoFar.length + visibleContent.indexOf(markerText);
      visibleSoFar.write(visibleContent);

      if (markerText.trim().isEmpty) continue;

      pending.add((
        markerText,
        visibleBeforeLength,
        (occurrence) => RaisedMarker(
          text: markerText,
          occurrence: occurrence,
          scale: scale,
          italic: italic,
          clickable: clickable,
          useLinkColor: useLinkColor,
          variantIndex: variantIndex,
          active: active,
          inlineHtml: rawContent.contains('<span style="')
              ? (isPointMarker ? rawContent.trim() : rawContent).replaceAll(
                  _sizeTagRegex,
                  '',
                )
              : null,
        ),
      ));
    }

    if (pending.isEmpty) return const [];
    final visible = visibleSoFar.toString();
    // לכל טקסט סימון: (מופעים עד כה, ההתאמה הבאה).
    final scans = <String, (int, int)>{};
    final markers = <RaisedMarker>[];
    for (final (text, limit, build) in pending) {
      var (count, next) = scans[text] ?? (0, visible.indexOf(text));
      while (next >= 0 && next + text.length <= limit) {
        count++;
        next = visible.indexOf(text, next + text.length);
      }
      scans[text] = (count, next);
      markers.add(build(count + 1));
    }
    return List.unmodifiable(markers);
  }

  /// טקסט גלוי: בלי תגים ועם רצפי רווחים מכווצים — אותם כללי נרמול שחלים על
  /// הטקסט בפריסה, כך שספירת המופעים תואמת את מה שמוצג.
  static String _visibleText(String html) {
    final withoutTags = html.replaceAll(_htmlTagRegex, '');
    final decoded = withoutTags.contains('&')
        ? html_parser.parseFragment(withoutTags).text ?? withoutTags
        : withoutTags;
    return collapseWhitespace(decoded);
  }

  static final LinkedHashMap<String, List<RaisedMarker>> _cache =
      LinkedHashMap<String, List<RaisedMarker>>();
  static int _cacheChars = 0;
  static const int _cacheMaxChars = 1024 * 1024;

  @visibleForTesting
  static void clearCacheForTesting() {
    _cache.clear();
    _cacheChars = 0;
  }
}
