/// הגדרת שורת מקור אחת לתצוגה, משותפת למסך העיון ולצורת הדף: אותם כללי
/// בחירה, הדגשה וחיפוש לשורה בודדת ולשורה שבתוך פסקה ממוזגת.
library;

import 'package:otzaria/text_book/utils/source_text_highlight.dart';

import 'package:flutter/material.dart';
import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/plugins/models/plugin_book_identity.dart';
import 'package:otzaria/plugins/services/plugin_highlight_registry.dart';
import 'package:otzaria/plugins/services/plugin_highlight_renderer.dart';
import 'package:otzaria/plugins/services/plugin_highlight_reveal_service.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/utils/literal_search_pattern.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/mikra_structure.dart';
import 'package:otzaria/text_book/utils/reading_layout.dart';
import 'package:otzaria/text_book/view/reader_line/reader_line_render.dart';
import 'package:otzaria/text_book/view/widgets/continuous_reading_paragraph.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/utils/file/markdown_to_otzaria.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/widgets/smart_text/long_line_chunks.dart';
import 'package:otzaria/widgets/smart_text/smart_text.dart';

enum ReaderLineBackground { none, permanent, highlighted }

/// סמן צד ורקע של שורה — תלויים במצב הספר בלבד.
@immutable
class ReaderLineMarks {
  const ReaderLineMarks({
    this.isSelected = false,
    this.background = ReaderLineBackground.none,
  });

  final bool isSelected;
  final ReaderLineBackground background;
}

/// [isRelated] — שורת מפרש שמודגשת כקשורה לשורה הנבחרת בטקסט הראשי; היא
/// מסומנת בסמן הצד ללא רקע.
ReaderLineMarks readerLineMarks(
  TextBookLoaded state,
  int lineIndex, {
  bool isMainText = true,
  bool isRelated = false,
}) {
  if (!isMainText) return ReaderLineMarks(isSelected: isRelated);
  return ReaderLineMarks(
    isSelected: state.selectedIndices.contains(lineIndex),
    background: state.isPermanentHighlight(lineIndex)
        ? ReaderLineBackground.permanent
        : state.highlightedLine == lineIndex
        ? ReaderLineBackground.highlighted
        : ReaderLineBackground.none,
  );
}

Color? readerLineBackgroundColor(
  ReaderLineBackground background,
  ThemeData theme,
) => switch (background) {
  ReaderLineBackground.none => null,
  ReaderLineBackground.permanent => AppSurfaces.permanentMark(
    theme.colorScheme,
  ),
  ReaderLineBackground.highlighted => AppSurfaces.highlightedLineBackground(
    theme.colorScheme,
  ),
};

final RegExp _blockMarkup = RegExp(
  r'<(?:details|table|img|ul|ol|pre|blockquote|hr|h[1-6])\b',
  caseSensitive: false,
);

/// מספר ניסיונות ההתאמה של [_blockMarkup]; נספר רק במצב debug.
int debugReaderBlockMarkupChecks = 0;

/// [_blockMarkup] אינו רגיש לרישיות, ולכן סריקתו על שורה שלמה איטית; מנסים
/// אותו רק במיקומי `<` שאחריהם אות פתיחה של אחד התגים.
bool _hasBlockMarkup(String line) {
  for (var i = line.indexOf('<'); i >= 0; i = line.indexOf('<', i + 1)) {
    if (i + 1 >= line.length) break;
    final initial = line.codeUnitAt(i + 1) | 0x20;
    if (!'bdhiotpu'.codeUnits.contains(initial)) continue;
    assert(() {
      debugReaderBlockMarkupChecks++;
      return true;
    }());
    if (_blockMarkup.matchAsPrefix(line, i) != null) return true;
  }
  return false;
}

final RegExp _leadingBlockElement = RegExp(
  r'^\s*<(?:div|p|center|li)\b',
  caseSensitive: false,
);

/// שורה שאינה ניתנת לייצוג כספאנים בתוך פסקה, ולכן מוצגת כבלוק משלה.
/// גם שורה ארוכה מאוד: כבלוק היא מוצגת במקטעים ([LongLineChunks]).
bool isReaderBlockLine(String rawLine) =>
    rawLine.length > kLongLineMinChars ||
    isAlignedBlockLine(rawLine) ||
    rawLine.contains(kMarkdownBlockClass) ||
    (rawLine.contains('<') &&
        (_hasBlockMarkup(rawLine) || _leadingBlockElement.hasMatch(rawLine)));

/// טקסט כותרות הנושא שמוצג בתוך פסקה ממוזגת לפני השורה שהן פותחות.
String? readerInlineHeading(List<String>? headings) =>
    headings == null || headings.isEmpty ? null : headings.join(' · ');

/// האם [line] מוצגת בתוך פסקה ממוזגת ולא כפריט או כבלוק משלה.
bool readerLineInParagraph(
  ReadingLayout layout,
  List<String> lines,
  int line, {
  MikraStructure? mikra,
}) =>
    layout.continuous &&
    line >= 0 &&
    line < lines.length &&
    layout.lineCountOf(layout.itemForLine(line)) > 1 &&
    (mikra?.isHiddenLine(line) == true || !isReaderBlockLine(lines[line]));

/// רוחבי הגליונות של ספר מקרא: פרק ופסוק (שמאל), פרשה ועלייה (ימין).
const double kMikraGutterWidth = 48;

/// השנה לבריאת העולם באותיות זהב: קטנה ומודגשת, בגוון הזהב של ערכת התצוגה.
TextStyle mikraDorotStyle(TextStyle baseStyle, ColorScheme colorScheme) =>
    baseStyle.copyWith(
      fontSize: (baseStyle.fontSize ?? 18) * 0.56,
      fontWeight: FontWeight.w700,
      height: 1.2,
      color: colorScheme.brightness == Brightness.dark
          ? const Color(0xFFD9B45A)
          : const Color(0xFFA8842C),
    );
const double kMikraDivisionWidth = 72;

/// כותרות בלוק נשמרות בהעתקה רגילה; כותרות בתוך פסקה רציפה מטופלות בנפרד.
List<String> readerSelectionBlockHeadings({
  required ReadingLayout layout,
  required List<String> lines,
  required int line,
  required Map<int, List<String>> sectionHeadings,
}) => readerLineInParagraph(layout, lines, line)
    ? const []
    : sectionHeadings[line] ?? const [];

/// מבנה הפסקאות של חלון בחירה שמתחיל בשורה [baseIndex]; null במצב רגיל.
/// [splitsAfter] — שורה שאחריה הפסקה נחתכת (כרטיס מפרשים מתחתיה).
SelectionParagraphs? readerSelectionParagraphs({
  required ReadingLayout layout,
  required List<String> lines,
  required int baseIndex,
  Map<int, List<String>> sectionHeadings = const {},
  bool Function(int line)? splitsAfter,
  MikraStructure? mikra,
}) {
  if (!layout.continuous) return null;
  // השחזור שואל על כל שורה כמה פעמים, ובדיקת הבלוק (RegExp) יקרה.
  final inParagraph = <int, bool>{};
  bool inParagraphAt(int line) =>
      inParagraph[line] ??=
          readerLineInParagraph(layout, lines, line, mikra: mikra);
  return (
    joinsNext: (windowLine) {
      final line = baseIndex + windowLine;
      return inParagraphAt(line) &&
          inParagraphAt(line + 1) &&
          layout.itemForLine(line) == layout.itemForLine(line + 1) &&
          !(splitsAfter?.call(line) ?? false);
    },
    headingAt: (windowLine) {
      final line = baseIndex + windowLine;
      // נקרא לכל שורה בחלון, ולכן בדיקת הבלוק רק לשורה שיש לה כותרת.
      final heading = readerInlineHeading(sectionHeadings[line]);
      return heading != null && inParagraphAt(line) ? heading : null;
    },
  );
}

/// מה שמשתנה בין המסכים: מקור השורות, הזרקות ה-HTML שלהם וגופן הטור.
@immutable
class ReaderLineContext {
  const ReaderLineContext({
    required this.state,
    required this.lines,
    required this.profile,
    required this.lineHtml,
    required this.fontSize,
    required this.lineHeight,
    this.fontFamily,
    this.fontWeight,
    this.isMainText = true,
    this.sectionHeadings = const {},
    this.isRelated,
    this.mikra,
  });

  /// מבנה ספר המקרא (פרקים וגליון) כשהספר מוצג כמקרא; אחרת null.
  final MikraStructure? mikra;

  final TextBookLoaded state;
  final List<String> lines;
  final TextDisplayProfile profile;

  /// השורה עם כל ההזרקות של המסך (קישורים, סמנים, הערות), לפני `processText`.
  final String Function(int lineIndex) lineHtml;
  final double fontSize;
  final double lineHeight;
  final String? fontFamily;
  final FontWeight? fontWeight;
  final bool isMainText;
  final Map<int, List<String>> sectionHeadings;
  final bool Function(int lineIndex)? isRelated;
}

@immutable
class ReaderLineSpec {
  const ReaderLineSpec({
    required this.lineIndex,
    required this.html,
    required this.sourceText,
    required this.settings,
    required this.marks,
    this.sectionHeadings,
    this.forceInline = false,
  });

  /// כותרת פרק במקרא: אינה בלוק ואינה שוברת פסקה (תוכנה עובר לגליון).
  final bool forceInline;

  final int lineIndex;

  /// הקלט של [SmartTextWidget] / `processText`.
  final String html;

  /// שורת המקור הגולמית — בסיס העיגון של הדגשות התוספים.
  final String sourceText;
  final RenderSettings settings;
  final ReaderLineMarks marks;

  /// נבדק רק בפריט של כמה שורות; בשורה בודדת אין לו משמעות.
  bool get isBlock => !forceInline && isReaderBlockLine(sourceText);
  final List<String>? sectionHeadings;
}

ReaderLineSpec buildReaderLineSpec(int lineIndex, ReaderLineContext ctx) {
  final state = ctx.state;
  final main = ctx.isMainText;
  final raw = ctx.lines[lineIndex];
  final yellow = main && state.isHighlightYellowBackground(lineIndex);
  final range = state.highlightRange;
  final sourceHighlight = yellow && range != null
      ? SourceTextHighlight(
          source: raw,
          start: lineIndex == range.startLine ? range.startOffset : 0,
          end: lineIndex == range.endLine ? range.endOffset : null,
        )
      : null;
  final settings = RenderSettings.fromProfile(
    ctx.profile,
    searchText: !main
        ? ''
        : yellow
        ? (sourceHighlight == null ? state.highlightText : '')
        : state.searchText,
    sourceHighlight: sourceHighlight,
    highlightYellowBackground: yellow,
    searchOptions: main ? state.searchOptions : const {},
    alternativeWords: main ? state.alternativeWords : const {},
    spacingValues: main ? state.spacingValues : const {},
    isFuzzySearch: main && state.searchMode == SearchMode.fuzzy,
    searchMode: main ? state.searchMode : SearchMode.exact,
    searchDistance: main ? state.searchDistance : 0,
    matchPolicy: main ? state.matchPolicy : SearchMatchPolicy.standard,
    partialWordHighlight:
        main &&
        literalPartialWordMatch(
          state.searchText,
          wholeWord: state.searchWholeWord,
        ),
    isSearchResultLine:
        main && state.lineParticipatesInSearchHighlight(lineIndex),
    previousLineText: main
        ? state.searchResultNeighbour(lineIndex, next: false)
        : null,
    nextLineText: main
        ? state.searchResultNeighbour(lineIndex, next: true)
        : null,
    fontSize: ctx.fontSize,
    fontFamily: ctx.fontFamily,
    fontWeight: ctx.fontWeight,
    lineHeight: ctx.lineHeight,
  );
  final mikra = ctx.mikra;
  final hidden = mikra?.isHiddenLine(lineIndex) ?? false;
  return ReaderLineSpec(
    lineIndex: lineIndex,
    html: mikra == null
        ? ctx.lineHtml(lineIndex)
        : hidden
        ? ''
        : mikraDisplayHtml(ctx.lineHtml(lineIndex)),
    forceInline: hidden,
    sourceText: raw,
    settings: settings,
    marks: readerLineMarks(
      state,
      lineIndex,
      isMainText: main,
      isRelated: ctx.isRelated?.call(lineIndex) ?? false,
    ),
    sectionHeadings: ctx.sectionHeadings[lineIndex],
  );
}

/// הסגנון הבסיסי של פסקה ממוזגת — כמו של [SmartTextWidget] לשורה בודדת.
TextStyle readerParagraphBaseStyle(
  ReaderLineContext ctx,
  ColorScheme colorScheme,
) => TextStyle(
  fontSize: ctx.fontSize,
  fontFamily: AppFonts.renderFontFamily(ctx.fontFamily),
  fontWeight: ctx.fontWeight,
  fontVariations: AppFonts.boldFontVariations(
    ctx.fontFamily,
    ctx.fontWeight ?? FontWeight.normal,
  ),
  height: ctx.lineHeight,
  color: colorScheme.onSurface,
);

/// שורה בתוך פסקה ממוזגת: עיבוד, הדגשות תוספים וסנכרון התוכן לתוספים —
/// אותו מסלול ש-[SmartTextWidget] מריץ לשורה בודדת.
ContinuousReadingParagraphLine readerParagraphLine(
  ReaderLineSpec spec,
  ReaderLineContext ctx, {
  required TextStyle baseStyle,
  required ThemeData theme,
}) {
  // אותו קלט כמו של SmartTextWidget, כדי שתיעוד התוכן לא ישתנה בהחלפת מצב.
  final processed = TextRendererService.processText(spec.html, spec.settings);
  var html = processed;
  var ranges = const <PluginHighlightRenderedRange>[];
  if (ctx.isMainText) {
    final book = ctx.state.book;
    final uid = PluginBookIdentity.uidOf(book);
    syncReaderSectionForPlugins(
      bookId: book.title,
      bookUid: uid,
      bookDbId: book.id,
      bookType: PluginBookIdentity.typeOf(book),
      bookSource: PluginBookIdentity.sourceOf(book),
      sectionIndex: spec.lineIndex,
      rawSourceHtml: spec.sourceText,
      processedHtml: processed,
      renderingSignature: spec.settings.sectionContentRenderingSignature,
    );
    final highlights = PluginHighlightRegistry.instance.getAllHighlights(
      bookId: book.title,
      sectionIndex: spec.lineIndex,
      bookUid: uid,
    );
    if (highlights.isNotEmpty) {
      final rendering = const PluginHighlightRenderer().renderWithRanges(
        bookId: book.title,
        sectionIndex: spec.lineIndex,
        rawText: spec.sourceText,
        processedHtml: processed,
        highlights: highlights,
        revealedHighlightId: PluginHighlightRevealService.instance.highlightId,
      );
      html = rendering.html;
      ranges = rendering.ranges;
    }
  }
  // רווח בקצוות השורה היה מכפיל את הרווח המחבר בפסקה.
  final leading = html.length - html.trimLeft().length;
  if (leading > 0 && ranges.isNotEmpty) {
    final shift = html.substring(0, leading).characters.length;
    ranges = [
      for (final range in ranges)
        PluginHighlightRenderedRange(
          start: (range.start - shift).clamp(0, range.start).toInt(),
          end: (range.end - shift).clamp(0, range.end).toInt(),
          highlight: range.highlight,
        ),
    ];
  }
  html = html.trim();
  return ContinuousReadingParagraphLine(
    lineIndex: spec.lineIndex,
    htmlText: html,
    style: AppFonts.taamimSafeStyle(baseStyle, html),
    frameRanges: ranges,
    // בפסקה ממוזגת סמן השוליים לבדו אינו מראה איזה פסוק נבחר.
    background:
        readerLineBackgroundColor(spec.marks.background, theme) ??
        (ctx.isMainText && spec.marks.isSelected
            ? AppSurfaces.selectedReaderLine(theme.colorScheme)
            : null),
    selected: spec.marks.isSelected,
    heading: readerInlineHeading(spec.sectionHeadings),
    gutter: ctx.mikra?.gutterLabelAt(spec.lineIndex),
    qere: switch (ctx.mikra?.qereAt(spec.lineIndex)) {
      final List<MikraQere> q when q.isNotEmpty => q,
      _ => null,
    },
    nekudot: switch (ctx.mikra?.nekudotAt(spec.lineIndex)) {
      final List<MikraNekuda> n when n.isNotEmpty => n,
      _ => null,
    },
    division: ctx.mikra?.divisionAt(spec.lineIndex),
    dorot: ctx.mikra?.dorotAt(spec.lineIndex),
  );
}

/// רצף שורות שמוצג כפסקה אחת. מאזין להדגשות התוספים ולתבנית החיפוש כמו
/// [SmartTextWidget].
class ReaderParagraphRun extends StatelessWidget {
  const ReaderParagraphRun({
    super.key,
    required this.specs,
    required this.lineContext,
    required this.onTapUrl,
    this.onMiddleClickUrl,
    this.onAnchorHover,
    this.onAnchorExit,
  });

  final List<ReaderLineSpec> specs;
  final ReaderLineContext lineContext;
  final ContinuousReadingUrlTap onTapUrl;
  final void Function(String url)? onMiddleClickUrl;
  final ContinuousReadingAnchorHover? onAnchorHover;
  final ContinuousReadingAnchorExit? onAnchorExit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final baseStyle = readerParagraphBaseStyle(lineContext, colorScheme);
    final hasSearch = specs.any((spec) => spec.settings.searchText.isNotEmpty);
    final paragraph = ListenableBuilder(
      listenable: Listenable.merge([
        // ערוץ לכל קטע: מאזין לרישום הגלובלי בכל פסקה הופך פירוק לריבועי (#3145).
        if (lineContext.isMainText)
          for (final spec in specs)
            PluginHighlightRegistry.instance.sectionListenable(
              bookId: lineContext.state.book.title,
              sectionIndex: spec.lineIndex,
              bookUid: PluginBookIdentity.uidOf(lineContext.state.book),
            ),
        if (hasSearch) utils.highlightPatternRevision,
      ]),
      builder: (context, _) => ContinuousReadingParagraph(
        lines: [
          for (final spec in specs)
            readerParagraphLine(
              spec,
              lineContext,
              baseStyle: baseStyle,
              theme: theme,
            ),
        ],
        baseStyle: baseStyle,
        // אותו עיצוב קישורים כמו במצב הרגיל (HtmlWidget).
        linkStyle: TextStyle(
          color: AppSurfaces.readerLink(colorScheme),
          decoration: TextDecoration.underline,
        ),
        anchorActiveBackground: colorScheme.primaryContainer,
        headingColor: colorScheme.onSurfaceVariant,
        gutterStyle: lineContext.mikra == null
            ? null
            : baseStyle.copyWith(
                fontSize: (baseStyle.fontSize ?? 18) * 0.62,
                height: 1.2,
                color: colorScheme.onSurface.withValues(alpha: 0.4),
              ),
        // הקרי: מנוקד, כהה מציוני הפרק והפסוק.
        qereStyle: lineContext.mikra == null
            ? null
            : baseStyle.copyWith(
                fontSize: (baseStyle.fontSize ?? 18) * 0.7,
                height: 1.15,
                color: colorScheme.onSurface.withValues(alpha: 0.65),
              ),
        // פרשה ועלייה: גדולים וכהים יותר ממספורי הדפוסים.
        divisionStyle: lineContext.mikra == null
            ? null
            : baseStyle.copyWith(
                fontSize: (baseStyle.fontSize ?? 18) * 0.72,
                height: 1.2,
                color: colorScheme.onSurface.withValues(alpha: 0.75),
              ),
        // השנה לבריאת העולם: באותיות זהב.
        dorotStyle: lineContext.mikra == null
            ? null
            : mikraDorotStyle(baseStyle, colorScheme),
        textAlign: specs.isEmpty || specs.first.settings.justifyText
            ? TextAlign.justify
            : TextAlign.right,
        onTapUrl: onTapUrl,
        onMiddleClickUrl: onMiddleClickUrl,
        onAnchorHover: onAnchorHover,
        onAnchorExit: onAnchorExit,
      ),
    );
    // ספר מקרא: מקום בשני הצדדים לגליונות.
    return lineContext.mikra == null
        ? paragraph
        : Padding(
            // התחלה (ימין): הקרי, ובתורה גם פרשה ועלייה. סוף (שמאל): פרק ופסוק
            // כבדפוסים, ומעבר להם — השנה לבריאת העולם.
            padding: EdgeInsetsDirectional.only(
              start: kMikraQereWidth,
              end: lineContext.mikra!.hasDorot
                  ? kMikraDorotFrom + kMikraDorotWidth
                  : kMikraGutterWidth,
            ),
            child: paragraph,
          );
  }
}

/// חלקי פריט של כמה שורות: רצפי שורות שמוזגו לפסקה, ושורות שמוצגות כבלוק.
/// [splitAfter] — שורה שאחריה הפסקה נחתכת (כרטיס המפרשים, issue #875).
List<({List<int> lines, bool isBlock})> readerItemParts(
  List<int> lineIndices,
  bool Function(int lineIndex) isBlock, {
  int? splitAfter,
}) {
  final parts = <({List<int> lines, bool isBlock})>[];
  var run = <int>[];
  void flush() {
    if (run.isEmpty) return;
    parts.add((lines: run, isBlock: false));
    run = <int>[];
  }

  for (final line in lineIndices) {
    if (isBlock(line)) {
      flush();
      parts.add((lines: [line], isBlock: true));
    } else {
      run.add(line);
    }
    if (line == splitAfter) flush();
  }
  flush();
  return parts;
}
