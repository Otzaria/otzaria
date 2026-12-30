import 'dart:collection';

import 'package:flutter/rendering.dart';
import 'package:otzaria/book_common/highlights/reader_highlights.dart';
import 'package:otzaria/book_common/selection/commentary_copy_guard.dart';
import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/book_common/selection/selection_source_ranges.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/utils/highlight_click_resolver.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

/// קטע מפרש כפי שהוא מוצג ברשימת המפרשים: השורות של ספר המפרש שחוברו לו.
class CommentaryPassage {
  CommentaryPassage._(this.target, this.known, this.joinedRaw, this.settings);

  /// הקטע של [link], או null כשהתוכן או חלוקתו לשורות עוד לא ידועים.
  static CommentaryPassage? ofLink(
    Link link, {
    required ReaderHighlightTarget target,
    required RenderSettings settings,
  }) {
    final content = link.loadedContent;
    if (content == null || content.isEmpty || content.startsWith('שגיאה')) {
      return null;
    }
    if (link.index2End == null) {
      return CommentaryPassage._(
        target,
        {link.index2 - 1: content},
        content,
        settings,
      );
    }
    final lines = link.loadedContentLines;
    if (lines == null || lines.isEmpty) return null;
    return CommentaryPassage._(
      target,
      {for (final line in lines) line.lineIndex: line.content},
      content,
      settings,
    );
  }

  final ReaderHighlightTarget target;

  /// שורות הקטע בספר המפרש (אינדקס ← תוכן).
  final Map<int, String> known;
  final String joinedRaw;
  final RenderSettings settings;

  late final List<int> sections = known.keys.toList()..sort();

  /// שורות הספר כשרק שורות הקטע ידועות; השאר ריקות.
  late final List<String> lines = knownBookLines(known);

  /// מקום הבחירה [tracked] בקטע. היסטי המעקב הם רמז למופע כשמילים חוזרות;
  /// בקטע של כמה שורות הם מתורגמים לשורה ולעמודה בה.
  ReaderSelectionAnchor anchorOf(CommentarySourceSelection? tracked) {
    final from = tracked == null
        ? null
        : (tracked.start < tracked.end ? tracked.start : tracked.end);
    final place = tracked == null || sections.length == 1
        ? null
        : _selectionInLines(tracked);
    return (
      lineStart: place?.lineStart ?? sections.first,
      lineEnd: place?.lineEnd ?? sections.last,
      startColumn: sections.length == 1 ? from : place?.startColumn,
      pointerColumn: null,
    );
  }

  /// טווחי המקור של [selectedText], או null כשאין ודאות במקומו.
  List<SectionTextRange>? rangesOf(
    String selectedText,
    CommentarySourceSelection? tracked,
  ) => selectionSourceRanges(
    bookId: target.bookTitle,
    lines: lines,
    paragraphIndex: sections.first,
    selectedText: selectedText,
    anchor: anchorOf(tracked),
    settings: settings,
  );

  /// ההדגשות שנקודת הלחיצה נופלת עליהן. הן נבדקות בטקסט המחובר שמוצג, כדי
  /// שאותן מילים בשורה אחרת של הקטע לא ייחשבו ללחיצה עליהן. [highlightsAt] —
  /// ההדגשות של שורה, ממוקמות בה; בלעדיו הדגשות התוספים.
  Map<int, List<PluginHighlight>> clickedAt(
    RenderObject root,
    Offset globalPosition, {
    List<PluginHighlight> Function(int section, String source)? highlightsAt,
  }) {
    final spans = readerLineSpans([
      for (final section in sections) (section: section, raw: known[section]!),
    ], joinedRaw);
    if (spans == null) return const {};
    final clicked = <int, List<PluginHighlight>>{};
    for (final (:section, :start, :end) in spans.lines) {
      final source = spans.joined.substring(start, end);
      final highlights =
          highlightsAt?.call(section, source) ??
          ReaderHighlights.pluginsInSection(
            target,
            section,
            sourceText: () => source,
          );
      if (highlights.isEmpty) continue;
      final hits = resolveClickedHighlights(
        root: root,
        globalPosition: globalPosition,
        bookId: target.bookTitle,
        sectionIndex: section,
        rawText: joinedRaw,
        settings: settings,
        highlights: ReaderHighlights.shiftedInto(
          highlights,
          spans.joined,
          start,
        ),
      );
      if (hits.isNotEmpty) clicked[section] = hits;
    }
    return clicked;
  }

  /// null כשהטקסט המוצג אינו בדיוק השורות, ואז אין רמז.
  ({int lineStart, int lineEnd, int startColumn})? _selectionInLines(
    CommentarySourceSelection tracked,
  ) {
    final chars = <({String char, int line, int column})>[];
    for (final line in sections) {
      final rendered = renderSelectionLine(
        rawText: known[line]!,
        settings: settings,
      );
      for (var i = 0; i < rendered.length; i++) {
        if (_isVisible(rendered.codeUnitAt(i))) {
          chars.add((char: rendered[i], line: line, column: i));
        }
      }
    }
    final (:text, start: a, end: b) = tracked;
    final from = a < b ? a : b;
    final to = a < b ? b : a;
    var visible = 0;
    int? first, afterLast;
    for (var i = 0; i <= text.length; i++) {
      if (i == from) first = visible;
      if (i == to) afterLast = visible;
      if (i == text.length) break;
      if (!_isVisible(text.codeUnitAt(i))) continue;
      if (visible >= chars.length || chars[visible].char != text[i]) {
        return null;
      }
      visible++;
    }
    if (visible != chars.length || first == null || afterLast == null) {
      return null;
    }
    if (afterLast <= first) return null;
    return (
      lineStart: chars[first].line,
      lineEnd: chars[afterLast - 1].line,
      startColumn: chars[first].column,
    );
  }

  /// תו שנראה בטקסט: לא רווח ולא סמן של אובייקט מוטמע.
  static bool _isVisible(int c) =>
      c != 0xFFFC && String.fromCharCode(c).trim().isNotEmpty;
}

/// שורות ספר שבהן ידועות רק השורות של [known] (אינדקס ← תוכן); השאר ריקות.
List<String> knownBookLines(Map<int, String> known) => _KnownLines(known);

class _KnownLines extends ListBase<String> {
  _KnownLines(this.known)
    : length = known.isEmpty
          ? 0
          : known.keys.reduce((a, b) => a > b ? a : b) + 1;

  final Map<int, String> known;

  @override
  final int length;

  @override
  set length(int value) => throw UnsupportedError('read-only');

  @override
  String operator [](int i) => known[i] ?? '';

  @override
  void operator []=(int i, String value) => throw UnsupportedError('read-only');
}
