import 'package:flutter/foundation.dart';
import 'package:otzaria/plugins/models/text_source_map.dart';
import 'package:otzaria/plugins/services/text_source_map_service.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show maskInjectedReaderLabels, stripHtmlIfNeeded;
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

/// Source formatting for one content revision. Parsing the complete document
/// preserves bold tags that open on an earlier line, including normal overrides.
class SourceBoldDocument {
  SourceBoldDocument._(this.lines);

  final List<SourceBoldLine> lines;

  static Future<SourceBoldDocument> parse(List<String> content) async {
    final source = List<String>.unmodifiable(content);
    final ranges = await sourceBoldRangesForLines(lines: source);
    return SourceBoldDocument._(
      List.unmodifiable([
        for (var i = 0; i < source.length; i++)
          SourceBoldLine(source[i], List.unmodifiable(ranges[i])),
      ]),
    );
  }

  /// Never reuse metadata after a source edit or for a lazy-loading placeholder.
  SourceBoldLine line(int index, String source) =>
      index >= 0 && index < lines.length && lines[index].source == source
      ? lines[index]
      : SourceBoldLine(source, const []);

  /// A changed opening/closing tag can affect unchanged following lines too.
  /// Loading a range already present in this snapshot needs no new parse.
  bool matchesRange(int startLine, List<String> content) {
    for (var offset = 0; offset < content.length; offset++) {
      final index = startLine + offset;
      if (index < 0) continue;
      if (index >= lines.length || lines[index].source != content[offset]) {
        return false;
      }
    }
    return true;
  }
}

@immutable
class SourceBoldLine {
  const SourceBoldLine(this.source, this.ranges);

  final String source;
  final List<HighlightRange> ranges;

  /// Project through injected reader markup before display transformations.
  /// Inserted note/section labels never acquire the source's formatting.
  List<HighlightRange> projectToHtml(String html) {
    if (ranges.isEmpty || html == source) return ranges;
    // An inserted label may equal a word in the source. Remove it before
    // alignment so equality cannot attribute the source's bold span to it.
    final sourceHtml = maskInjectedReaderLabels(html);
    final original = _HtmlTextOffsets(source);
    final rendered = _HtmlTextOffsets(sourceHtml);
    final map = const TextSourceMapService().buildFromProcessedHtml(
      bookId: '',
      sectionIndex: 0,
      rawText: source,
      processedHtml: sourceHtml,
    );
    if (original.text != map.sourceText || rendered.text != map.renderedText) {
      return const [];
    }
    // Current reader decoration retains source text and may add whitespace.
    // Refuse changed/unknown injected content instead of guessing provenance.
    for (final segment in map.mappings) {
      final sourceText = map.sourceText.substring(
        segment.sourceStart.utf16,
        segment.sourceEnd.utf16,
      );
      final renderedText = map.renderedText.substring(
        segment.renderedStart.utf16,
        segment.renderedEnd.utf16,
      );
      if (segment.kind == PluginTextSourceMapKind.identity) {
        if (sourceText != renderedText) return const [];
      } else if (sourceText.trim().isNotEmpty ||
          renderedText.trim().isNotEmpty) {
        return const [];
      }
    }
    final bold = _coveredOffsets(original.starts, ranges);
    final result = <HighlightRange>[];
    for (final segment in map.mappings) {
      // Only the unchanged source text remaining after label removal is mapped.
      if (segment.kind != PluginTextSourceMapKind.identity) continue;
      for (
        var from = segment.sourceStart.utf16, to = segment.renderedStart.utf16;
        from < segment.sourceEnd.utf16;
        from++, to++
      ) {
        if (bold[from]) {
          _appendRange(result, rendered.starts[to], rendered.ends[to]);
        }
      }
    }
    return result;
  }

  @override
  bool operator ==(Object other) =>
      other is SourceBoldLine &&
      source == other.source &&
      listEquals(ranges, other.ranges);

  @override
  int get hashCode => Object.hash(source, Object.hashAll(ranges));
}

/// The reader already records the original offset of every character retained
/// by note/nikud/punctuation removal. Reuse that map without re-parsing styles.
List<HighlightRange> mapSourceBoldRanges(
  List<HighlightRange> ranges,
  List<int> sourceOffsets,
) {
  if (ranges.isEmpty) return const [];
  final covered = _coveredOffsets(sourceOffsets, ranges);
  final result = <HighlightRange>[];
  for (var i = 0; i < covered.length; i++) {
    if (covered[i]) _appendRange(result, i, i + 1);
  }
  return result;
}

List<bool> _coveredOffsets(List<int> offsets, List<HighlightRange> ranges) {
  var rangeIndex = 0;
  final result = <bool>[];
  for (final offset in offsets) {
    if (offset < 0) {
      result.add(false);
      continue;
    }
    while (rangeIndex < ranges.length && ranges[rangeIndex].end <= offset) {
      rangeIndex++;
    }
    result.add(
      rangeIndex < ranges.length &&
          ranges[rangeIndex].start <= offset &&
          offset < ranges[rangeIndex].end,
    );
  }
  return result;
}

void _appendRange(List<HighlightRange> ranges, int start, int end) {
  if (ranges.isNotEmpty && start <= ranges.last.end) {
    final previous = ranges.removeLast();
    ranges.add(
      HighlightRange(
        start: previous.start,
        end: end > previous.end ? end : previous.end,
      ),
    );
  } else {
    ranges.add(HighlightRange(start: start, end: end));
  }
}

/// Canonical text with raw UTF-16 offsets; the exact same tag/entity conversion
/// as the existing source map. No font or HTML style decisions happen here.
class _HtmlTextOffsets {
  _HtmlTextOffsets(String html) {
    final buffer = StringBuffer();
    for (final token in _tokens.allMatches(html)) {
      final value = token[0]!;
      final plain = stripHtmlIfNeeded(value);
      final unchanged = value == plain;
      buffer.write(plain);
      for (var i = 0; i < plain.length; i++) {
        starts.add(token.start + (unchanged ? i : 0));
        ends.add(unchanged ? token.start + i + 1 : token.end);
      }
    }
    text = buffer.toString();
  }

  static final _tokens = RegExp(
    r'<[^>]*>|&(?:#[xX][0-9a-fA-F]+|#[0-9]+|[a-zA-Z][a-zA-Z0-9]*);|[^<&]+|[<&]',
  );
  late final String text;
  final starts = <int>[];
  final ends = <int>[];
}
