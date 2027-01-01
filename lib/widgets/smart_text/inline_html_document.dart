/// ייצוג ביניים (IR) של שורת HTML שכל ה-markup שבה inline, לרינדור ב-Text.rich.
///
/// הבנייה מחקה את flutter_widget_from_html_core (fwfh) צעד אחר צעד: אותו פרסר
/// HTML, אותו פרסר CSS, אותו סדר החלת הצהרות ואותם כללי רווחים — כך שהספאנים
/// זהים לאלה ש-HtmlWidget היה בונה. markup שאינו מומר במדויק מחזיר null.
///
/// ה-IR אינו תלוי בהקשר: צבעי ערכת הנושא נשמרים כ-[InlineColorRole], ו-recognizers
/// נבנים רק בזמן הבנייה ([InlineHtmlText]) — ולכן שינוי ערכת נושא אינו מפרסר שוב.
library;

import 'dart:collection';
import 'dart:math' as math;

import 'package:csslib/parser.dart' as css_parser;
import 'package:csslib/visitor.dart' as css;
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart'
    show
        CssDeclarationExtension,
        CssFunctionTermExtension,
        CssLiteralTermExtension,
        CssNumberTermExtension,
        CssPercentageTermExtension,
        CssStyleSheetExtension,
        DomElementExtension;
import 'package:html/dom.dart' as dom;
import 'package:otzaria/core/diagnostics/smart_text_render_stats.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/widgets/smart_text/exact_line_height.dart';
import 'package:otzaria/widgets/smart_text/inline_html_tokenizer.dart';
import 'package:otzaria/widgets/smart_text/line_direction.dart';
import 'package:otzaria/widgets/smart_text/simple_inline_html.dart';
import 'package:otzaria/widgets/smart_text/smart_text_css.dart';

part 'inline_html_builder.dart';

/// צבע שנקבע בזמן הבנייה מערכת הנושא.
enum InlineColorRole {
  /// צבע הטקסט של השורה לפני צבעי ה-HTML.
  root,

  /// צבע קישורי הספר (`AppSurfaces.readerLink`), אטום כמו ב-CSS.
  readerLink,

  /// ברירת המחדל של fwfh ל-`<a href>` (`colorScheme.primary`).
  primary,
}

/// רצף טקסט בסגנון אחד. [style] הוא ההפרש מסגנון השורה; צבע שתלוי בערכת
/// הנושא חסר בו ומסומן ב-[colorRole]/[decorationColorRole].
@immutable
class InlineRun {
  const InlineRun(
    this.text,
    this.style, {
    this.link = -1,
    this.colorRole,
    this.decorationColorRole,
  });

  final String text;
  final TextStyle? style;

  /// אינדקס ב-[InlineHtmlDocument.links], או -1.
  final int link;
  final InlineColorRole? colorRole;
  final InlineColorRole? decorationColorRole;
}

/// קישור `<a href>`: [href] כפי שנכתב, [url] כפי ש-fwfh מעביר ללחיצה.
@immutable
class InlineLink {
  const InlineLink(this.href, this.url);

  final String href;
  final String url;
}

/// תוכן שורה מוכן לרינדור: [style] הוא סגנון השורה (סגנון כותרת בשורת כותרת).
class InlineHtmlLine {
  InlineHtmlLine(
    this.style,
    this.document, {
    this.headingTag,
    this.isLtr = false,
  });

  final TextStyle style;
  final InlineHtmlDocument document;

  /// `h1`–`h6` כשכל השורה היא כותרת אחת.
  final String? headingTag;
  final bool isLtr;

  bool get isHeading => headingTag != null;

  /// קיבוע גובה השורה; נקבע לפי גדלי הגופן בלבד, ולא לפי צבעים וקישורים.
  late final StrutStyle? strutStyle = exactLineHeightStrut(
    style,
    document.staticSpan ??
        TextSpan(
          children: [
            for (final run in document.runs)
              TextSpan(text: run.text, style: run.style),
          ],
        ),
  );
}

class InlineHtmlDocument {
  InlineHtmlDocument._(this.runs, this.links)
    : plainText = runs.map((run) => run.text).join(),
      hasThemeColors = runs.any(
        (run) => run.colorRole != null || run.decorationColorRole != null,
      );

  final List<InlineRun> runs;
  final List<InlineLink> links;

  /// הטקסט כפי שיוצג ויועתק.
  final String plainText;

  /// יש צבע שתלוי בערכת הנושא, ולכן אין [staticSpan].
  final bool hasThemeColors;

  /// ספאן שטוח שאינו תלוי בהקשר, כשאין קישורים ואין צבעי ערכת נושא.
  late final TextSpan? staticSpan = links.isNotEmpty || hasThemeColors
      ? null
      : TextSpan(
          children: [
            for (final run in runs) TextSpan(text: run.text, style: run.style),
          ],
        );

  /// מנסה להמיר את [html] (אחרי processText) לשורה. null — נדרש HtmlWidget.
  ///
  /// התוצאה (גם null) נשמרת ב-LRU לפי (html, סגנון, גופן משתנה).
  static InlineHtmlLine? parseLine(String html, TextStyle baseStyle) {
    if (html.isEmpty || html.length > _cacheMaxChars) {
      return _parseLineUncached(html, baseStyle);
    }
    // גופן מערכת משתנה מזוהה ברקע ומשנה את fontVariations של הבולד.
    final key = (
      html,
      baseStyle,
      AppFonts.boldFontVariations(baseStyle.fontFamily) != null,
    );
    final cached = _cache.remove(key);
    if (cached != null) {
      _cache[key] = cached;
      return cached.$1;
    }
    final result = _parseLineUncached(html, baseStyle);
    if (result == null) SmartTextRenderStats.fullPathHtml(html);
    // אומדן: כל רצף הוא ספאן וסגנון.
    final nodes = 1 + 2 * (result?.document.runs.length ?? 0);
    if (nodes > _cacheMaxNodes) return result;
    _cache[key] = (result, nodes);
    _cacheChars += html.length;
    _cacheNodes += nodes;
    while (_cacheChars > _cacheMaxChars ||
        _cacheNodes > _cacheMaxNodes ||
        _cache.length > _cacheMaxEntries) {
      final oldestKey = _cache.keys.first;
      final removed = _cache.remove(oldestKey)!;
      _cacheChars -= oldestKey.$1.length;
      _cacheNodes -= removed.$2;
    }
    return result;
  }

  static final LinkedHashMap<(String, TextStyle, bool), (InlineHtmlLine?, int)>
  _cache = LinkedHashMap();
  static int _cacheChars = 0;
  static int _cacheNodes = 0;
  static const int _cacheMaxChars = 2 * 1024 * 1024;
  static const int _cacheMaxEntries = 4096;
  static const int _cacheMaxNodes = 32 * 1024;

  @visibleForTesting
  static void clearCacheForTesting() {
    _cache.clear();
    _cacheChars = 0;
    _cacheNodes = 0;
  }

  static InlineHtmlLine? _parseLineUncached(String html, TextStyle baseStyle) {
    final nodes = parseInlineHtmlNodes(html);
    if (nodes == null) return null;
    final heading = _wholeLineHeading(nodes);
    if (heading != null) {
      final style = SimpleInlineHtml.headingStyleForTag(
        heading.localName!,
        baseStyle,
      );
      if (style == null) return null;
      final document = _InlineBuilder(
        style,
        inheritedVariations: baseStyle.fontVariations,
        rootFontSize: baseStyle.fontSize,
      ).build(heading.nodes);
      if (document == null || document.plainText.isEmpty) return null;
      return InlineHtmlLine(style, document, headingTag: heading.localName);
    }
    final document = _InlineBuilder(baseStyle).build(nodes);
    if (document == null) return null;
    return InlineHtmlLine(
      baseStyle,
      document,
      isLtr: isLtrDominantLine(html, nodes: nodes),
    );
  }

  /// כותרת שהיא כל השורה (`<hN>` בלי attributes): fwfh מציג אותה כבלוק יחיד
  /// שהשוליים שלו נחתכים בקצות הגוף.
  static dom.Element? _wholeLineHeading(List<dom.Node> nodes) {
    dom.Element? heading;
    for (final node in nodes) {
      if (node is dom.Text) {
        if (!_isAllWhitespace(node.data)) return null;
        continue;
      }
      if (node is! dom.Element) continue;
      if (heading != null ||
          !_headingTags.contains(node.localName) ||
          node.attributes.isNotEmpty) {
        return null;
      }
      heading = node;
    }
    return heading;
  }

  static const Set<String> _headingTags = {'h1', 'h2', 'h3', 'h4', 'h5', 'h6'};
}

/// צבע קבוע מערך CSS (`red`, `#rgb[a]`, `#rrggbb[aa]`, `rgb()`/`rgba()`,
/// `hsl()`/`hsla()`, `transparent`), כפי שה-IR מפרש `color` ו-`background-color`.
/// null לערך לא חוקי, ל-`currentcolor` ולסימני צבע של ערכת הנושא.
Color? parseCssColor(String value) {
  final cached = _cssColorCache[value];
  if (cached != null || _cssColorCache.containsKey(value)) return cached;
  Color? color;
  try {
    final declarations = css_parser
        .parse('*{color: $value}')
        .collectDeclarations();
    if (declarations.isNotEmpty) {
      color = _InlineBuilder._parseColor(declarations.first.value)?.color;
    }
  } on _Unsupported {
    color = null;
  }
  if (_cssColorCache.length >= 256) _cssColorCache.clear();
  return _cssColorCache[value] = color;
}

final Map<String, Color?> _cssColorCache = {};

bool _isAsciiSpace(int c) =>
    c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0C || c == 0x0D;

bool _isAllWhitespace(String text) {
  for (var i = 0; i < text.length; i++) {
    if (!_isAsciiSpace(text.codeUnitAt(i))) return false;
  }
  return true;
}

/// ערך הצבע כפי ש-fwfh מחזיק אותו: קבוע, currentcolor, או צבע ערכת נושא.
@immutable
class _CssColor {
  const _CssColor.value(Color this.color) : role = null, isCurrent = false;
  const _CssColor.role(InlineColorRole this.role)
    : color = null,
      isCurrent = false;
  const _CssColor.current() : color = null, role = null, isCurrent = true;

  final Color? color;
  final InlineColorRole? role;
  final bool isCurrent;
}
