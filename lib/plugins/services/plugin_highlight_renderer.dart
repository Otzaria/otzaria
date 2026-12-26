import 'package:characters/characters.dart';
import 'package:flutter/painting.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/models/text_source_map.dart';
import 'package:otzaria/plugins/services/text_source_map_service.dart';
import 'package:otzaria/theme/app_colors.dart';
import 'package:otzaria/theme/readable_ink.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';

class PluginHighlightRenderer {
  final TextSourceMapService _sourceMapService;

  /// ההחלפה של שם הוי"ה שהתצוגה תעשה ב-[text], לפרמטר holyNames של הציור.
  static HolyNameProjection? holyNamesFor(
    String text,
    RenderSettings settings,
  ) => TextSourceMapService.holyNamesFor(text, settings);

  const PluginHighlightRenderer({
    this._sourceMapService = const TextSourceMapService(),
  });

  String apply({
    required String bookId,
    required int sectionIndex,
    required String rawText,
    required String processedHtml,
    required List<PluginHighlight> highlights,
    String? revealedHighlightId,
    HolyNameProjection? holyNames,
  }) => renderWithRanges(
    bookId: bookId,
    sectionIndex: sectionIndex,
    rawText: rawText,
    processedHtml: processedHtml,
    highlights: highlights,
    revealedHighlightId: revealedHighlightId,
    holyNames: holyNames,
  ).html;

  /// מחיל הדגשות ומחזיר את טווחי הציור, תוך בניית מפת מקור פעם אחת. הטווחים
  /// ב-graphemes של צמתי הטקסט ([text]): `<br>` אינו נספר ורווחים לא מכווצים.
  /// [holyNames]: החלפת שם הוי"ה שיצרה את [processedHtml], למיפוי מדויק שלה.
  ({String html, List<PluginHighlightRenderedRange> ranges, String text})
  renderWithRanges({
    required String bookId,
    required int sectionIndex,
    required String rawText,
    required String processedHtml,
    required List<PluginHighlight> highlights,
    String? revealedHighlightId,
    HolyNameProjection? holyNames,
  }) {
    if (highlights.isEmpty) {
      return (html: processedHtml, ranges: const [], text: '');
    }
    final map = _sourceMapService.cachedFromProcessedHtml(
      bookId: bookId,
      sectionIndex: sectionIndex,
      rawText: rawText,
      processedHtml: processedHtml,
      holyNames: holyNames,
    );
    final intervals = _resolveIntervals(map, highlights);
    if (intervals.isEmpty) {
      return (html: processedHtml, ranges: const [], text: '');
    }

    final fragment = html_parser.parseFragment(processedHtml);
    final textNodes = fragment.nodes
        .expand(_descendantsAndSelf)
        .whereType<dom.Text>()
        .toList();
    final nodeText = textNodes.map((node) => node.data).join();
    final toNode = _renderedToNodeBoundaries(map.renderedText, nodeText);
    final nodeIntervals = [
      for (final range in intervals)
        PluginHighlightRenderedRange(
          start: toNode[range.start],
          end: toNode[range.end],
          highlight: range.highlight,
        ),
    ];
    _applyIntervals(
      textNodes,
      nodeIntervals,
      revealedHighlightId: revealedHighlightId,
    );
    return (html: fragment.outerHtml, ranges: nodeIntervals, text: nodeText);
  }

  /// לכל גבול grapheme בטקסט של `stripHtml` הגבול המקביל בצמתי הטקסט. רק
  /// רווחים עודפים בצד אחד, כי `stripHtml` מוסיף רווח במקום תגיות.
  static List<int> _renderedToNodeBoundaries(String rendered, String nodes) {
    final r = rendered.characters.toList(growable: false);
    final n = nodes.characters.toList(growable: false);
    final result = List<int>.filled(r.length + 1, 0);
    var j = 0;
    for (var i = 0; i < r.length; i++) {
      while (j < n.length && r[i] != n[j] && _isSpace(n[j])) {
        j++;
      }
      result[i] = j;
      if (j < n.length && (r[i] == n[j] || !_isSpace(r[i]))) j++;
    }
    result[r.length] = j;
    return result;
  }

  static bool _isSpace(String grapheme) => grapheme.trim().isEmpty;

  void _applyIntervals(
    List<dom.Text> textNodes,
    List<PluginHighlightRenderedRange> intervals, {
    String? revealedHighlightId,
  }) {
    var renderedCursor = 0;
    for (final textNode in textNodes) {
      final graphemes = textNode.data.characters.toList(growable: false);
      final nodeStart = renderedCursor;
      final nodeEnd = nodeStart + graphemes.length;
      renderedCursor = nodeEnd;
      final localIntervals = intervals
          .where((range) => range.start < nodeEnd && range.end > nodeStart)
          .map(
            (range) => PluginHighlightRenderedRange(
              start: (range.start - nodeStart)
                  .clamp(0, graphemes.length)
                  .toInt(),
              end: (range.end - nodeStart).clamp(0, graphemes.length).toInt(),
              highlight: range.highlight,
            ),
          )
          .where((range) => range.start < range.end)
          .toList();
      if (localIntervals.isNotEmpty) {
        _replaceTextNode(
          textNode,
          graphemes,
          localIntervals,
          revealedHighlightId: revealedHighlightId,
        );
      }
    }
  }

  List<PluginHighlightRenderedRange> resolveRenderedRanges({
    required String bookId,
    required int sectionIndex,
    required String rawText,
    required String processedHtml,
    required List<PluginHighlight> highlights,
    HolyNameProjection? holyNames,
  }) {
    if (highlights.isEmpty) return const [];
    final map = _sourceMapService.cachedFromProcessedHtml(
      bookId: bookId,
      sectionIndex: sectionIndex,
      rawText: rawText,
      processedHtml: processedHtml,
      holyNames: holyNames,
    );
    return _resolveIntervals(map, highlights)
        .map(
          (range) => PluginHighlightRenderedRange(
            start: range.start,
            end: range.end,
            highlight: range.highlight,
          ),
        )
        .toList(growable: false);
  }

  /// הדגשה פעילה בשכבת המקור, שהטקסט שלה עדיין נמצא ב-[graphemes] בטווח שלה.
  static bool anchorsInSource(
    PluginHighlight highlight,
    List<String> graphemes,
  ) {
    final range = highlight.range;
    final start = range.start.grapheme, end = range.end.grapheme;
    return highlight.status == 'active' &&
        range.layer == 'source' &&
        range.exactText.isNotEmpty &&
        start >= 0 &&
        start <= end &&
        end <= graphemes.length &&
        graphemes.sublist(start, end).join() == range.exactText;
  }

  List<PluginHighlightRenderedRange> _resolveIntervals(
    PluginTextSourceMap map,
    List<PluginHighlight> highlights,
  ) {
    final ranges = <PluginHighlightRenderedRange>[];
    final sourceGraphemes = map.sourceText.characters.toList(growable: false);
    for (final highlight in highlights) {
      if (!anchorsInSource(highlight, sourceGraphemes)) continue;
      final sourceStart = highlight.range.start.grapheme;
      final sourceEnd = highlight.range.end.grapheme;
      final start = _sourceMapService.sourceBoundaryToRendered(
        map,
        sourceStart,
      );
      final end = _sourceMapService.sourceBoundaryToRendered(
        map,
        sourceEnd,
      );
      if (start < end) {
        ranges.add(
          PluginHighlightRenderedRange(
            start: start,
            end: end,
            highlight: highlight,
          ),
        );
      }
    }
    return ranges;
  }

  void _replaceTextNode(
    dom.Text textNode,
    List<String> graphemes,
    List<PluginHighlightRenderedRange> intervals, {
    String? revealedHighlightId,
  }) {
    final boundaries = <int>{0, graphemes.length};
    for (final interval in intervals) {
      boundaries.add(interval.start);
      boundaries.add(interval.end);
    }
    final sorted = boundaries.toList()..sort();
    final replacements = <dom.Node>[];
    for (var index = 0; index < sorted.length - 1; index++) {
      final start = sorted[index];
      final end = sorted[index + 1];
      if (start == end) continue;
      final text = graphemes.sublist(start, end).join();
      final active =
          intervals
              .where((range) => range.start <= start && range.end >= end)
              .toList()
            // tie-break לפי createdAt — List.sort אינו יציב, ובלעדיו המנצח בין
            // הדגשות חופפות שוות-עדיפות מתחלף אקראית בין rebuild-ים.
            ..sort((a, b) {
              final priority = b.highlight.style.priority.compareTo(
                a.highlight.style.priority,
              );
              return priority != 0
                  ? priority
                  : a.highlight.createdAt.compareTo(b.highlight.createdAt);
            });
      if (active.isEmpty) {
        replacements.add(dom.Text(text));
        continue;
      }
      final winner = active.first.highlight;
      final span = dom.Element.tag('span')
        ..classes.add('otzaria-plugin-highlight')
        ..attributes['data-highlight-id'] = winner.highlightId
        ..attributes['style'] = _css(
          winner.style,
          revealed: winner.highlightId == revealedHighlightId,
        )
        ..append(dom.Text(text));
      replacements.add(span);
    }
    final fragment = dom.DocumentFragment();
    for (final replacement in replacements) {
      fragment.append(replacement);
    }
    textNode.replaceWith(fragment);
  }

  String _css(PluginHighlightStyle style, {bool revealed = false}) {
    final solid = _rgba(style.backgroundColor, 1);
    final declarations = <String>[
      'unicode-bidi: normal',
      'direction: inherit',
      // Background fills are painted by the overlay so rounded corners never
      // turn RTL text into separately laid-out widgets.
      if (style.markerMode == 'line-marker') 'color: $solid',
      // Four-sided boxes are painted by PluginHighlightFrameOverlay. Box CSS
      // can turn inline RTL text into independently positioned widgets.
      if (style.foregroundColor != null)
        'color: ${_rgba(style.foregroundColor!, 1)}'
      else if (_inkOn(style, revealed: revealed) case final ink?)
        'color: ${_rgba(ink, 1)}',
      if (style.underline || style.markerMode == 'underline')
        'text-decoration: underline',
      if (style.underline || style.markerMode == 'underline')
        'text-decoration-thickness: 2px',
      if (style.underline || style.markerMode == 'underline')
        'text-decoration-color: ${_rgba(style.underlineColor ?? style.backgroundColor, 1)}',
      if (revealed) ...[
        'background-color: $solid',
        'text-decoration-line: underline overline',
        'text-decoration-color: $solid',
        'text-decoration-thickness: 3px',
      ],
    ];
    return declarations.join('; ');
  }

  /// צבע האותיות כשהתוסף לא קבע `foregroundColor`: בלעדיו האותיות בצבע
  /// הערכה, ובכהה זה טקסט בהיר על צהוב בהיר (ברירת המחדל של התוסף). הצבע
  /// נגזר מבהירות הרקע של ההדגשה ([readableInkOn]), ולכן מתאים לכל צבע שתוסף
  /// בוחר ולא תלוי בערכה. מחזיר null כשהרקע אינו מצויר מתחת לאותיות (מסגרת,
  /// קו תחתון, סימן שורה) או כשהוא שקוף כל כך שהקריאות תלויה בערכה.
  ///
  /// רקע שקוף (`opacity` או אלפא בצבע) נמזג על שני רקעי הקריאה הקיצוניים,
  /// הלבן והכהה ([AppColors.darkScaffold]); צבע אותיות נקבע רק אם הוא קריא
  /// (4.5:1) על שניהם. רקע אטום מקבל תמיד את הצבע הטוב ביותר.
  String? _inkOn(PluginHighlightStyle style, {required bool revealed}) {
    // הדגשה חשופה מצוירת ברקע אטום, בכל מצב.
    if (!revealed && style.markerMode != 'text-background') return null;
    final background = _color(style.backgroundColor);
    final alpha = revealed ? 1.0 : background.a * style.opacity;
    final opaque = alpha >= 0.99;
    final solid = Color(background.toARGB32() | 0xFF000000);
    final fills = [
      for (final reader in _readerBackgrounds)
        Color.lerp(reader, solid, alpha)!,
    ];
    Color? best;
    var bestWorst = 0.0;
    for (final ink in [inkOnLightBackground, inkOnDarkBackground]) {
      final worst = fills
          .map((fill) => _contrast(ink, fill))
          .reduce((a, b) => a < b ? a : b);
      if (worst > bestWorst) {
        bestWorst = worst;
        best = ink;
      }
    }
    return opaque || bestWorst >= 4.5 ? _hex(best!) : null;
  }

  static const _readerBackgrounds = [
    AppColors.pageWhite,
    AppColors.darkScaffold,
  ];

  static double _contrast(Color a, Color b) {
    final la = a.computeLuminance() + 0.05;
    final lb = b.computeLuminance() + 0.05;
    return la > lb ? la / lb : lb / la;
  }

  /// `#rrggbb` או `#rrggbbaa` (האלפא בסוף, כמו ב-[_rgba]).
  static Color _color(String hex) {
    final value = hex.substring(1);
    return Color.fromARGB(
      value.length == 8 ? int.parse(value.substring(6, 8), radix: 16) : 255,
      int.parse(value.substring(0, 2), radix: 16),
      int.parse(value.substring(2, 4), radix: 16),
      int.parse(value.substring(4, 6), radix: 16),
    );
  }

  static String _hex(Color c) =>
      '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

  String _rgba(String hex, double opacity) {
    final value = hex.substring(1);
    final red = int.parse(value.substring(0, 2), radix: 16);
    final green = int.parse(value.substring(2, 4), radix: 16);
    final blue = int.parse(value.substring(4, 6), radix: 16);
    final embeddedAlpha = value.length == 8
        ? int.parse(value.substring(6, 8), radix: 16) / 255
        : 1.0;
    final alpha = (embeddedAlpha * opacity).clamp(0, 1);
    return 'rgba($red, $green, $blue, ${alpha.toStringAsFixed(3)})';
  }
}

class PluginHighlightRenderedRange {
  final int start;
  final int end;
  final PluginHighlight highlight;

  const PluginHighlightRenderedRange({
    required this.start,
    required this.end,
    required this.highlight,
  });
}

Iterable<dom.Node> _descendantsAndSelf(dom.Node node) sync* {
  yield node;
  for (final child in node.nodes) {
    yield* _descendantsAndSelf(child);
  }
}
