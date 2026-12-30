import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:otzaria/book_common/selection/commentary_passage.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/marker/services/marker_actions.dart';
import 'package:otzaria/marker/services/marker_settings.dart';
import 'package:otzaria/marker/view/reader/marker_reader_menu.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/services/plugin_highlight_renderer.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_selection_sources.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_lines.dart';
import 'package:otzaria/tzurat_hadaf/utils/fixed_page_source_index.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_highlights.dart'
    show DafLineWords, dafWordSpanForGraphemes;
import 'package:otzaria/tzurat_hadaf/view/daf_selection_actions.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

/// מה שהמרקר מסמן בבחירה: שורות של ספר אחד (הראשי או מפרש) במקום ידוע, או
/// הסיבה שאי אפשר לסמן, שמוצגת בצבעים המושבתים.
typedef DafMark = ({_DafMarkTarget? target, String? blocked});

typedef _DafMarkTarget = ({
  TextBook book,
  bool commentary,
  List<String> lines,
  DafBookSelection at,
  BookProtection protection,
  String? ref,
});

abstract final class DafMarkerUnavailable {
  static const String limit = 'הבחירה חורגת ממגבלת ההעתקה של הספר';
  static const String unverified = 'לא ניתן לאמת את מקור הבחירה';
  static const String mixed = 'אפשר לסמן טקסט של ספר אחד בכל פעם';
  static const String inexact = 'לא ניתן לאתר את הבחירה במדויק בטקסט הספר';
}

/// המרקר בעמוד הקבוע של צורת הדף: היעד של הבחירה, ופריטי התפריט שלה או של
/// סימון שנלחץ.
class DafMarkerSelection {
  DafMarkerSelection({this.sourceLines, this.actions, this.openNotes});

  /// שורות המפרשים שבעמוד, לסימון בהם; בלעדיהן מסמנים רק את הספר הראשי.
  final DafSourceLines? sourceLines;
  final MarkerActions? actions;
  final VoidCallback? openNotes;

  /// היעד של הבחירה שדווחה; null כשאין בחירה או שעוד לא נבדקה.
  DafMark? mark;

  /// הבחירה לא עברה את מגבלות הספרים שלה.
  static DafMark refused(Object error) => (
    target: null,
    blocked: error is DafCopyLimitError
        ? DafMarkerUnavailable.limit
        : DafMarkerUnavailable.unverified,
  );

  /// היעד של [selection], שמקורותיה [sources] וטקסט שאומת [covered]. [exact] —
  /// המקום המדויק בספר הראשי כשהוא ידוע; [rendered] — שורות כפי שהקורא מציג
  /// אותן, של הספר הראשי או מהטקסט שנמסר.
  Future<DafMark?> locate({
    required DafSelectionController selection,
    required List<DafTextSource> sources,
    required TextBookLoaded? state,
    required DafCoveredText covered,
    required DafBookSelection? exact,
    required String? Function(int line) Function([
      String? Function(int line)? rawOf,
    ])
    rendered,
  }) async {
    if (state == null || covered.text.trim().isEmpty) {
      return (target: null, blocked: DafMarkerUnavailable.inexact);
    }
    if (exact != null && _spans(covered.exclusiveBookLines, exact)) {
      return (target: _inBook(state, exact), blocked: null);
    }
    try {
      return await _target(selection, sources, state, covered, rendered);
    } catch (_) {
      // כשל באיתור אינו מפיל את התפריט; הצבעים פשוט מושבתים.
      return (target: null, blocked: DafMarkerUnavailable.unverified);
    }
  }

  static _DafMarkTarget _inBook(TextBookLoaded state, DafBookSelection at) => (
    book: state.book,
    commentary: false,
    lines: state.content,
    at: at,
    protection: state.protection,
    ref: state.currentTitle,
  );

  static String? _storedLine(TextBookLoaded state, int line) =>
      line >= 0 &&
          line < state.content.length &&
          state.isContentLineLoaded(line)
      ? state.content[line]
      : null;

  /// פריטי המרקר לבחירה, או לסימון שתחת המילה שנלחצה.
  List<AppContextMenuEntry> entries(
    BuildContext context,
    TextBookLoaded state,
    DafMenuTarget target,
    Offset position,
    RenderSettings settings, {
    required List<DafTextSource> sources,
  }) => !target.selection.hasSelection
      ? _clickedMarkerEntries(context, state, target, position, settings)
      : _selectedMarkerEntries(
          context,
          state,
          position,
          settings,
          inCommentary: sources.any((s) => !_isBookSource(s, state.book)),
        );

  /// יעד המרקר כשהבחירה אינה ממופה במדויק לספר הראשי: המילים שהיא מכסה בו,
  /// או מפרש אחד שבעמוד. בלי ודאות — הסיבה, לצבעים המושבתים.
  Future<DafMark> _target(
    DafSelectionController selection,
    List<DafTextSource> sources,
    TextBookLoaded state,
    DafCoveredText covered,
    String? Function(int line) Function([String? Function(int line)? rawOf])
    rendered,
  ) async {
    const inexact = (target: null, blocked: DafMarkerUnavailable.inexact);
    final book = state.book;
    final foreign = [
      for (final source in sources)
        if (!_isBookSource(source, book)) source,
    ];
    if (foreign.isEmpty) {
      final at = dafSnappedBookSelection(
        selection: selection,
        book: book,
        renderedLine: rendered(),
        storedLine: (line) => _storedLine(state, line),
      );
      if (at == null || !_spans(covered.exclusiveBookLines, at)) return inexact;
      return (target: _inBook(state, at), blocked: null);
    }
    if (foreign.length != sources.length) {
      return (target: null, blocked: DafMarkerUnavailable.mixed);
    }
    final covers = foreign.whereType<DafCoveredTextSource>().toList();
    final lines = sourceLines;
    if (lines == null || covers.length != foreign.length) {
      return (target: null, blocked: DafMarkerUnavailable.unverified);
    }
    final source = covers.first.covered;
    if (covers.any(
      (s) => s.bookId != source.bookId || s.covered.title != source.title,
    )) {
      return (target: null, blocked: DafMarkerUnavailable.mixed);
    }
    final rows = <int, String>{};
    for (final cover in covers) {
      final line = cover.lineIndex!;
      final row = await lines.load(cover.covered, line);
      if (row == null) {
        return (target: null, blocked: DafMarkerUnavailable.unverified);
      }
      rows[line] = row;
    }
    final commentary = _sourceBook(source);
    final row = rendered((line) => rows[line]);
    final at =
        dafExactBookSelection(
          sources: dafSelectionSourceTexts(selection),
          book: commentary,
          renderedLine: row,
        ) ??
        dafSnappedBookSelection(
          selection: selection,
          book: commentary,
          renderedLine: row,
          storedLine: (line) => rows[line],
        );
    if (at == null || !_spans(rows.keys.toSet(), at)) return inexact;
    return (
      target: (
        book: commentary,
        commentary: true,
        lines: knownBookLines(rows),
        at: at,
        protection: covered.protection,
        ref: covers.first.ref,
      ),
      blocked: null,
    );
  }

  /// האם [lines] הן בדיוק שורות [at].
  static bool _spans(Set<int> lines, DafBookSelection at) =>
      lines.length == at.lineEnd - at.line + 1 &&
      Iterable<int>.generate(
        lines.length,
        (offset) => at.line + offset,
      ).every(lines.contains);

  /// צבעי המרקר לבחירה: בספר ובמקום שנמצאו לה, או מושבתים עם הסיבה. ההגדרות
  /// מסתירות אותם כמו בקורא הרגיל, ו"גם במפרשים" — בבחירה שנוגעת במפרש.
  List<AppContextMenuEntry> _selectedMarkerEntries(
    BuildContext context,
    TextBookLoaded state,
    Offset position,
    RenderSettings settings, {
    required bool inCommentary,
  }) {
    final mark = this.mark?.target;
    if (mark == null) {
      final marker = MarkerSettings.instance;
      final shown = inCommentary
          ? marker.showInCommentaryMenu
          : marker.showInContextMenu;
      return shown
          ? markerUnavailableEntries(
              this.mark?.blocked ?? DafMarkerUnavailable.unverified,
            )
          : const [];
    }
    final at = mark.at;
    final anchor = (
      lineStart: at.line,
      lineEnd: at.lineEnd,
      startColumn: at.column,
      pointerColumn: null,
    );
    if (!mark.commentary) {
      return buildMarkerMenuEntries(
        context: context,
        root: null,
        state: state,
        lines: mark.lines,
        paragraphIndex: at.line,
        selectedText: at.text,
        anchor: anchor,
        settings: () => settings,
        tapPosition: position,
        openNotes: openNotes,
        actions: actions,
      );
    }
    return buildCommentaryMarkerEntries(
      context: context,
      root: null,
      book: mark.book,
      ref: mark.ref,
      protection: () async => mark.protection,
      lines: mark.lines,
      paragraphIndex: at.line,
      selectedText: at.text,
      anchor: anchor,
      settings: () => settings,
      tapPosition: position,
      actions: actions,
    );
  }

  /// פעולות על סימוני המרקר שתחת המילה שנלחצה: בספר הראשי, או במפרש שבעמוד
  /// כשהשורה שלו כבר נטענה לציור.
  List<AppContextMenuEntry> _clickedMarkerEntries(
    BuildContext context,
    TextBookLoaded state,
    DafMenuTarget target,
    Offset position,
    RenderSettings settings,
  ) {
    final source = target.sources.singleOrNull;
    final word = target.sourceWord;
    final line = source?.lineIndex;
    if (source == null || word == null || line == null || line < 0) {
      return const [];
    }
    final anchor = (
      lineStart: line,
      lineEnd: line,
      startColumn: null,
      pointerColumn: null,
    );
    if (!_isBookSource(source, state.book)) {
      final raw = source is DafCoveredTextSource
          ? sourceLines?.lineOf(source.bookId, line)
          : null;
      if (raw == null) return const [];
      return buildCommentaryMarkerEntries(
        context: context,
        root: null,
        book: _sourceBook((source as DafCoveredTextSource).covered),
        ref: source.ref,
        protection: () async => state.protection,
        lines: knownBookLines({line: raw}),
        paragraphIndex: line,
        selectedText: null,
        anchor: anchor,
        settings: () => settings,
        tapPosition: position,
        clickedMarks: _marksAtWord(raw, word),
        actions: actions,
      );
    }
    final raw = _storedLine(state, line);
    if (raw == null) return const [];
    return buildMarkerMenuEntries(
      context: context,
      root: null,
      state: state,
      lines: state.content,
      paragraphIndex: line,
      selectedText: null,
      anchor: anchor,
      settings: () => settings,
      tapPosition: position,
      openNotes: openNotes,
      clickedMarks: _marksAtWord(raw, word),
      actions: actions,
    );
  }

  /// הסימונים שמכסים את מילת המקור [word] בשורה [raw]. כמו בציור: סימון שאינו
  /// מעוגן בשורה, או שמילותיו אינן ממופות, אינו נלחץ.
  static Set<String> Function(List<PluginHighlight> pieces) _marksAtWord(
    String raw,
    int word,
  ) {
    final graphemes = utils.stripHtmlIfNeeded(raw).characters.toList();
    return (pieces) => {
      for (final piece in pieces)
        if (PluginHighlightRenderer.anchorsInSource(piece, graphemes))
          if (dafWordSpanForGraphemes(
                raw,
                piece.range.start.grapheme,
                piece.range.end.grapheme,
              )
              case (final first, final end) when first <= word && word < end)
            piece.highlightId,
    };
  }
}

TextBook _sourceBook(DafCoveredSource source) =>
    TextBook(id: source.bookId, title: source.title);

/// האם [source] הוא מ-[book], כמו בפעולות הבחירה של העמוד.
bool _isBookSource(DafTextSource source, TextBook book) =>
    source is DafCoveredTextSource
    ? matchesFixedPageSource(book, source.covered)
    : source.title == book.title;

final RegExp _nonLetter = RegExp(r'\P{L}', unicode: true);

/// אותיות בלבד: ניקוד, טעמים ופיסוק שונים בעמוד ובשורה אינם מבדילים.
String _letters(String word) => word.replaceAll(_nonLetter, '');

/// הבחירה מורחבת למילות [book] שהיא נוגעת בהן, כשכל מילה בעמוד היא מילת מקור
/// אחת (לא דפוס שונה) ואותיותיה כמו בשורה המוצגת; אות ציון אינה מפריעה.
@visibleForTesting
DafBookSelection? dafSnappedBookSelection({
  required DafSelectionController selection,
  required TextBook book,
  required String? Function(int line) renderedLine,
  required String? Function(int line) storedLine,
}) {
  final start = selection.start, end = selection.end;
  if (start == null || end == null) return null;
  final chosen = <int, Set<int>>{};
  final fragments = <DafTextFragment>[];
  for (var page = start.page; page <= end.page; page++) {
    final index = selection.indexOf(page);
    if (index == null) return null;
    for (final MapEntry(key: element, value: (from, to))
        in selection.ranges(page).entries) {
      final fragment = index.fragments[element]!;
      fragments.add(fragment);
      bool known(int i) =>
          isSpaceUnit(fragment.text.codeUnitAt(i)) ||
          fragment.marks.any((m) => m.$1 <= i && i < m.$2) ||
          fragment.sources.any((s) => s.start <= i && i < s.end);
      for (var i = from; i < to; i++) {
        if (!known(i)) return null;
      }
      for (final span in fragment.sources) {
        final line = span.source.lineIndex;
        final text = fragment.text.substring(span.start, span.end);
        final words = wordRanges(text);
        final touched = [
          for (final (k, (a, b)) in words.indexed)
            if (span.start + a < to && from < span.start + b) k,
        ];
        if (touched.isEmpty) continue;
        if (span.wholeWords != null ||
            line == null ||
            !_isBookSource(span.source, book)) {
          return null;
        }
        (chosen[line] ??= {}).addAll([
          for (final k in touched) span.firstWord + k,
        ]);
      }
    }
  }
  if (chosen.isEmpty) return null;
  // מילה שנחצית בין ריצות נאספת מכל חלקיה שבשורות העמוד שנבחרו.
  final printed = <(int, int), StringBuffer>{};
  for (final fragment in fragments) {
    for (final span in fragment.sources) {
      final line = span.source.lineIndex;
      if (line == null ||
          !chosen.containsKey(line) ||
          !_isBookSource(span.source, book)) {
        continue;
      }
      final text = fragment.text.substring(span.start, span.end);
      for (final (k, (a, b)) in wordRanges(text).indexed) {
        (printed[(line, span.firstWord + k)] ??= StringBuffer()).write(
          text.substring(a, b),
        );
      }
    }
  }
  final lines = chosen.keys.toList()..sort();
  final pieces = <String>[];
  int? column;
  for (final (i, line) in lines.indexed) {
    if (i > 0 && line != lines[i - 1] + 1) return null;
    final row = renderedLine(line), stored = storedLine(line);
    if (row == null || stored == null) return null;
    final words = wordRanges(row);
    if (words.length != DafLineWords.of(stored).words.length) return null;
    String at(int w) => _letters(row.substring(words[w].$1, words[w].$2));
    final picked = chosen[line]!;
    final first = picked.reduce(math.min), last = picked.reduce(math.max);
    if (last >= words.length) return null;
    for (var w = first; w <= last; w++) {
      final page = printed[(line, w)];
      // מילת מקור שאינה בבחירה בתוך הטווח מותרת רק כשאין בה אותיות.
      if (!picked.contains(w) ? at(w).isNotEmpty : page == null) return null;
      if (page != null && _letters(page.toString()) != at(w)) return null;
    }
    // בין שורות הבחירה רציפה: השורה הבאה מתחילה בתחילתה, והקודמת עד סופה.
    if (i > 0 && Iterable.generate(first, at).any((w) => w.isNotEmpty)) {
      return null;
    }
    if (i < lines.length - 1 &&
        Iterable.generate(
          words.length - last - 1,
          (k) => at(last + 1 + k),
        ).any((w) => w.isNotEmpty)) {
      return null;
    }
    column ??= words[first].$1;
    pieces.add(row.substring(words[first].$1, words[last].$2));
  }
  return (
    line: lines.first,
    lineEnd: lines.last,
    column: column!,
    text: pieces.join('\n'),
  );
}
