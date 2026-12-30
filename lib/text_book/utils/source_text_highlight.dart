import 'dart:convert';

import 'package:characters/characters.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:equatable/equatable.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/plugins/services/text_source_map_service.dart';
import 'package:otzaria/theme/search_highlight_css.dart';
import 'package:otzaria/widgets/smart_text/raised_markers.dart';

const _markClass = 'otzaria-text-mark';
const _markStyle =
    'background-color: ${SearchHighlightCss.mark}; '
    'color: ${SearchHighlightCss.onMark}';

/// טווח מקור של פסקה אחת; end חסר כולל את יתרת הפסקה.
class SourceTextHighlight extends Equatable implements TextHighlightTransform {
  const SourceTextHighlight({
    required this.source,
    required this.start,
    this.end,
  });

  final String source;
  final int start;
  final int? end;

  @override
  int get retainedTextLength => source.length;

  @override
  String apply(String processedHtml) =>
      _applySourceTextHighlight(processedHtml, this);

  @override
  List<Object?> get props => [source, start, end];
}

/// מצייר טווח מקור אחרי שינויי התצוגה, בלי לחפש מופעים נוספים של הטקסט.
String _applySourceTextHighlight(String html, SourceTextHighlight range) {
  if (range.start == 0 &&
      range.end == null &&
      range.source == html &&
      !html.contains('<')) {
    return html.isEmpty
        ? html
        : '<span class="$_markClass" style="$_markStyle">$html</span>';
  }
  final fragment = html_parser.parseFragment(html);
  final nodes = fragment.nodes.expand(_textNodes).toList();
  final renderedText = nodes.map((node) => node.data).join();
  const mapper = TextSourceMapService();
  final map = mapper.buildFromProcessedHtml(
    bookId: '',
    sectionIndex: 0,
    rawText: range.source,
    // תגי שבירה מוסיפים רווחים למקור הקנוני, אך אינם צומתי טקסט ב-DOM.
    processedHtml: const HtmlEscape(HtmlEscapeMode.element)
        .convert(renderedText),
  );
  final sourceEnd = range.end ?? map.sourceGraphemeLength;
  if (range.start < 0 ||
      sourceEnd > map.sourceGraphemeLength ||
      range.start >= sourceEnd) {
    return html;
  }
  final characters = renderedText.characters;
  final start = characters
      .take(mapper.sourceBoundaryToRendered(map, range.start, rangeStart: true))
      .string
      .length;
  final end = characters
      .take(mapper.sourceBoundaryToRendered(map, sourceEnd))
      .string
      .length;
  if (start >= end) return html;

  var cursor = 0;
  final wrappedMarkers = <dom.Element>{};
  for (final node in nodes) {
    final text = node.data;
    final from = (start - cursor).clamp(0, text.length);
    final to = (end - cursor).clamp(0, text.length);
    cursor += text.length;
    if (from >= to) continue;
    // ציון מורם נעטף כולו: צבע ההדגשה בתוכו היה גובר על הגליף השקוף (#8131).
    final marker = _raisedMarkerOf(node);
    if (marker != null) {
      if (wrappedMarkers.add(marker)) {
        final mark = _markSpan();
        final parent = marker.parent;
        // החילוץ קורא את סגנון העטיפה רק כשהוא צמוד לציון.
        final styledMarker =
            marker.classes.contains(kRaisedSupClass) ||
            marker.classes.contains(kFootnoteMarkerClass);
        final parentStyle =
            styledMarker &&
                parent?.localName == 'span' &&
                parent!.classes.isEmpty
            ? parent.attributes['style']?.trim()
            : null;
        final style =
            parentStyle != null && _raisedStylePattern.hasMatch('$parentStyle"')
            ? parentStyle
            : null;
        marker.replaceWith(mark);
        if (style == null) {
          mark.append(marker);
        } else {
          mark.append(
            dom.Element.tag('span')
              ..attributes['style'] = style
              ..append(marker),
          );
        }
      }
      continue;
    }
    final replacement = dom.DocumentFragment();
    if (from > 0) replacement.append(dom.Text(text.substring(0, from)));
    replacement.append(_markSpan()..append(dom.Text(text.substring(from, to))));
    if (to < text.length) replacement.append(dom.Text(text.substring(to)));
    node.replaceWith(replacement);
  }
  return fragment.outerHtml;
}

dom.Element _markSpan() => dom.Element.tag('span')
  ..classes.add(_markClass)
  ..attributes['style'] = _markStyle;

final _raisedStylePattern = RegExp('^$kRaisedSupStylePattern"\$');

const _raisedMarkerClasses = {
  kFootnoteMarkerClass,
  kRaisedSupClass,
  'book-note-marker',
  'link-anchor',
};

dom.Element? _raisedMarkerOf(dom.Node node) {
  for (var element = node.parent; element != null; element = element.parent) {
    if (!element.classes.any(_raisedMarkerClasses.contains)) continue;
    // RaisedMarkers קורא את ה-style שעוטף sup צמוד אליו; לא מפרידים ביניהם.
    final parent = element.parent;
    return parent != null &&
            parent.localName == 'span' &&
            parent.classes.isEmpty &&
            parent.nodes.length == 1
        ? parent
        : element;
  }
  return null;
}

Iterable<dom.Text> _textNodes(dom.Node node) sync* {
  if (node is dom.Text) yield node;
  for (final child in node.nodes) {
    yield* _textNodes(child);
  }
}
