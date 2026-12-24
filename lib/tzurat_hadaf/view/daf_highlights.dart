/// הדגשות על עמודי צורת הדף: חיפוש, סימון, הדגשת קישור, תוספים, הערות אישיות
/// והקשר בין קטע למפרשיו — באותם מקורות ובאותם צבעים כמו בתצוגה הרגילה.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart' show StateStreamable;
import 'package:otzaria/book_common/highlights/reader_highlights.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/divine_names/models/divine_name_forms.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_event.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/utils/note_anchor_utils.dart';
import 'package:otzaria/personal_notes/utils/note_collection_utils.dart';
import 'package:otzaria/personal_notes/utils/personal_notes_book_key.dart';
import 'package:otzaria/plugins/models/plugin_book_identity.dart';
import 'package:otzaria/plugins/models/plugin_highlight.dart';
import 'package:otzaria/plugins/services/plugin_highlight_registry.dart';
import 'package:otzaria/plugins/services/plugin_highlight_renderer.dart';
import 'package:otzaria/plugins/services/plugin_highlight_reveal_service.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/text_book/view/reader_line/reader_line_spec.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/search_highlight_css.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_lines.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/widgets/smart_text/inline_html_document.dart'
    show parseCssColor;
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

/// צבעי ההדגשות: תפקידי הסימון של התצוגה הרגילה, והדגשת החיפוש של עמוד PDF
/// (העמוד מצויר, ולכן המילים אינן נצבעות כטקסט).
@immutable
class DafHighlightPalette extends Equatable {
  DafHighlightPalette.of(ColorScheme cs)
    : searchHit = AppSurfaces.pdfSearchHit(cs),
      searchCurrent = AppSurfaces.pdfSearchHitCurrent(cs),
      mark = AppSurfaces.permanentMark(cs),
      line = AppSurfaces.highlightedLineBackground(cs),
      related = AppSurfaces.selectedReaderLine(cs),
      note = cs.primary,
      brightness = cs.brightness;

  final Color searchHit, searchCurrent, mark, line, related, note;

  /// לצבעי שכבות ההדגשה (המרקר), שנבחרים לפי ערכת הנושא.
  final Brightness brightness;

  @override
  List<Object?> get props => [
    searchHit,
    searchCurrent,
    mark,
    line,
    related,
    note,
    brightness,
  ];
}

/// קיצוץ המילה הראשונה והאחרונה של סימון: טקסט המילה בשורה השמורה וההיסט בתוכה.
@immutable
class DafWordTrim extends Equatable {
  const DafWordTrim(this.firstWord, this.start, this.lastWord, this.end);
  final String firstWord, lastWord;
  final int start, end;

  @override
  List<Object?> get props => [firstWord, start, lastWord, end];
}

/// שורת מקור (או מילים בה) לסימון. [title] ריק — הספר הראשי.
@immutable
class DafSourceMark extends Equatable {
  const DafSourceMark({
    required this.line,
    required this.color,
    this.title,
    this.ref,
    this.wordStart,
    this.wordEnd,
    this.trim,
    this.style = DafDecorationStyle.fill,
    this.aboveText = false,
    this.isNote = false,
  });

  final int? line;
  final String? title, ref;
  final int? wordStart, wordEnd;
  final DafWordTrim? trim;
  final Color color;
  final DafDecorationStyle style;
  final bool aboveText, isNote;

  List<DafTextRange> rangesIn(
    DafTextIndex index,
    String bookTitle, {
    DafCoverageFallback? fallback,
  }) {
    final line = this.line;
    final title = this.title ?? bookTitle;
    final direct = index.rangesForSource(
      ref: ref,
      title: title,
      lineIndex: line,
      wordStart: wordStart,
      wordEnd: wordEnd,
    );
    if (direct.isNotEmpty) return _trimmed(index, direct, title);
    if (fallback == null || line == null) return direct;
    return fallback.ranges(title, line, wordStart, wordEnd, trim: trim);
  }

  List<DafTextRange> _trimmed(
    DafTextIndex index,
    List<DafTextRange> ranges,
    String title,
  ) {
    final trim = this.trim, first = wordStart, last = wordEnd;
    if (trim == null || first == null || last == null) return ranges;
    DafTextRange? word(int w) => index
        .rangesForSource(
          ref: ref,
          title: title,
          lineIndex: line,
          wordStart: w,
          wordEnd: w + 1,
        )
        .firstOrNull;
    String text(DafTextRange r) =>
        index.fragments[r.element]!.text.substring(r.start, r.end);
    final out = [...ranges];
    final head = word(first);
    if (head != null &&
        out.first.element == head.element &&
        out.first.start == head.start) {
      final at = _inWordOffset(trim.firstWord, trim.start, text(head));
      if (at != null) {
        out[0] = DafTextRange(head.element, head.start + at, out[0].end);
      }
    }
    final tail = word(last - 1);
    if (tail != null &&
        out.last.element == tail.element &&
        out.last.end == tail.end) {
      final at = _inWordOffset(trim.lastWord, trim.end, text(tail));
      if (at != null) {
        final r = out.last;
        out[out.length - 1] = DafTextRange(r.element, r.start, tail.start + at);
      }
    }
    return [
      for (final r in out)
        if (r.start < r.end) r,
    ];
  }

  @override
  List<Object?> get props => [
    line,
    title,
    ref,
    wordStart,
    wordEnd,
    trim,
    color,
    style,
    aboveText,
    isNote,
  ];
}

/// היסט [offset] של [stored] באותה מילה בעמוד, לפי האותיות בלי ניקוד וטעמים;
/// null כשהאותיות שונות (כתיב אחר), ואז המילה מסומנת כולה.
int? _inWordOffset(String stored, int offset, String page) {
  if (_unmarked(stored) != _unmarked(page)) return null;
  final before = _unmarked(stored.substring(0, offset)).length;
  var seen = 0;
  for (var i = 0; i < page.length; i++) {
    if (!isDivineNameMark(page.codeUnitAt(i)) && seen++ == before) return i;
  }
  return page.length;
}

/// כל קלט ההדגשות של הקורא. שוויון ערכי: מפרט זהה אינו מחשב עמודים מחדש.
@immutable
class DafHighlightSpec extends Equatable {
  const DafHighlightSpec({
    required this.bookTitle,
    required this.palette,
    this.marks = const [],
    this.search = const [],
    this.overlays = const [],
    this.lines = const {},
    this.sourceRows = const {},
  });

  final String bookTitle;
  final DafHighlightPalette palette;

  /// רקעים שמתחת להדגשת החיפוש.
  final List<DafSourceMark> marks;

  /// התאמות החיפוש (או טקסט הקישור), כפי שהקורא הרגיל מדגיש אותן.
  final List<DafSourceMark> search;

  /// הערות ותוספים, מעל הכול.
  final List<DafSourceMark> overlays;

  /// השורות השמורות של הספר שבעמוד, למיקום ריצות בלי firstWord בעמוד בלי כתובות.
  final Map<int, String> lines;

  /// כמו [lines], לשורות מפרשים שיש עליהן סימון, לפי כותרת ושורה.
  final Map<(String, int), String> sourceRows;

  bool get isEmpty => marks.isEmpty && search.isEmpty && overlays.isEmpty;

  @override
  List<Object?> get props => [
    bookTitle,
    palette,
    marks,
    search,
    overlays,
    lines,
    sourceRows,
  ];
}

/// מיפוי שורות לעמוד שמקורותיו (`srcs`) בלי title/lineIndex: ריצות שמפת הכיסוי
/// מייחסת לשורה אחת בדיוק. ריצה בלי [DafRunSource.firstWord] ממוקמת לפי טקסט השורה
/// השמורה ב-[stored]; כשאין מיקום יחיד היא מסומנת כולה.
class DafCoverageFallback {
  DafCoverageFallback(this.page, this.index, this.runs, {this.stored});
  final DafPage page;
  final DafTextIndex index;
  final List<DafCoveredRun> runs;
  final String? Function(String title, int line)? stored;

  /// האם לעמוד אין כתובות שורה ל-[title], כך שהכיסוי הוא המקור היחיד.
  bool unaddressed(String title) => !index.fragments.values.any(
    (f) => f.sources.any(
      (s) => s.source.title == title && s.source.lineIndex != null,
    ),
  );

  List<DafTextRange> ranges(
    String title,
    int line,
    int? wordStart,
    int? wordEnd, {
    DafWordTrim? trim,
  }) {
    if (!unaddressed(title)) return const [];
    final out = <DafTextRange>[];
    for (final run in runs) {
      final source = run.source;
      if (source == null ||
          source.title != title ||
          source.firstLine != line ||
          source.lastLine != line ||
          run.element < 0 ||
          run.element >= page.elements.length) {
        continue;
      }
      final pageRuns = page.elements[run.element].runs;
      if (run.run < 0 || run.run >= pageRuns.length) continue;
      var offset = 0;
      for (var i = 0; i < run.run; i++) {
        offset += pageRuns[i].text.length;
      }
      final text = pageRuns[run.run].text;
      final words = wordRanges(text);
      final byWord = wordStart != null || wordEnd != null;
      final anchor = pageRuns[run.run].source;
      // אות ציון אינה מילה של השורה.
      if (byWord && _isMark(pageRuns[run.run])) continue;
      if (anchor != null && anchor.differs) {
        if (words.isNotEmpty && _coversDiffering(anchor, wordStart, wordEnd)) {
          out.add(
            DafTextRange(
              run.element,
              offset + words.first.$1,
              offset + words.last.$2,
            ),
          );
        }
        continue;
      }
      final first =
          anchor?.firstWord ??
          _firstWordIn(
            text,
            words,
            stored?.call(title, line),
            continues: _continuesWord(pageRuns, run.run),
          );
      if (first == null && byWord) continue;
      int? a, b;
      for (var k = 0; k < words.length; k++) {
        final w = (first ?? 0) + k;
        if ((wordStart != null && w < wordStart) ||
            (wordEnd != null && w >= wordEnd)) {
          continue;
        }
        final (start, end) = words[k];
        final word = trim == null ? '' : text.substring(start, end);
        final head = trim != null && w == wordStart
            ? _inWordOffset(trim.firstWord, trim.start, word)
            : null;
        final tail = trim != null && w + 1 == wordEnd
            ? _inWordOffset(trim.lastWord, trim.end, word)
            : null;
        a ??= start + (head ?? 0);
        b = tail == null ? end : start + tail;
      }
      if (a != null && b != null && a < b) {
        out.add(DafTextRange(run.element, offset + a, offset + b));
      }
    }
    return out;
  }
}

bool _isMark(DafRun run) => run.flags.contains('mk');

/// האם מילות המקור [wordStart, wordEnd) נוגעות בריצה שהדפוס בה שונה, כמו
/// ב-[DafTextIndex.rangesForSource]: כל חלק ממנה מסמן את כולה, ותוספת רק בטווח
/// שמקיף אותה משני צדדיה.
bool _coversDiffering(DafRunSource source, int? wordStart, int? wordEnd) {
  final first = source.firstWord;
  return (wordStart == null || wordStart < first + source.sourceWords!) &&
      (wordEnd == null || first < wordEnd);
}

/// האם המילה האחרונה של ריצה [r] נמשכת בריצה שאחריה, גם מעבר לאות ציון.
bool _continuesWord(List<DafRun> runs, int r) {
  final text = runs[r].text;
  if (text.isEmpty || isSpaceUnit(text.codeUnitAt(text.length - 1))) {
    return false;
  }
  final next = runs
      .skip(r + 1)
      .where((run) => run.text.isNotEmpty && !_isMark(run))
      .firstOrNull;
  return next != null && !isSpaceUnit(next.text.codeUnitAt(0));
}

String _unmarked(String text) =>
    String.fromCharCodes(text.codeUnits.where((c) => !isDivineNameMark(c)));

final RegExp _nonLetter = RegExp(r'\P{L}', unicode: true);

/// אותיות בלבד: פיסוק שונה בעמוד ובשורה השמורה אינו שובר את המיקום.
String _bare(String word) => word.replaceAll(_nonLetter, '');

/// מילת השורה [stored] שבה מתחילה ריצה ([words] של [text]), לפי האותיות בלבד;
/// מילה ראשונה ואחרונה של הריצה יכולות להיות חלק ממילה; [continues] — האחרונה
/// נמשכת בריצה הבאה. null כשאין מיקום יחיד.
int? _firstWordIn(
  String text,
  List<(int, int)> words,
  String? stored, {
  bool continues = false,
}) {
  if (stored == null || words.isEmpty) return null;
  final run = [for (final w in words) _bare(text.substring(w.$1, w.$2))];
  final line = DafLineWords.of(stored).words.map(_bare).toList();
  int? found;
  for (var i = 0; i + run.length <= line.length; i++) {
    var k = 0;
    while (k < run.length &&
        (k == 0
            ? (continues && run.length == 1
                  ? line[i].contains(run[k])
                  : line[i].endsWith(run[k]))
            : k == run.length - 1
            ? line[i + k].startsWith(run[k])
            : line[i + k] == run[k])) {
      k++;
    }
    if (k < run.length) continue;
    if (found != null) return null;
    found = i;
  }
  return found;
}

final RegExp _contractBreakTag = RegExp(
  r'<\/?(?:br|p|div|li|h[1-6])\b',
  caseSensitive: false,
);

/// מילות שורה שמורה לפי "Counting source words" ב-DAF-FORMAT של החבילה: תג אינו
/// נספר, br/p/div/li/h1-h6 מפרידים, ישות נספרת כתו אחד ו-nbsp כרווח.
class DafLineWords {
  DafLineWords._(this.raw, this.wordAt, this.charAt, this.words);

  factory DafLineWords.of(String raw) {
    final wordAt = List<int>.filled(raw.length, -1);
    final charAt = List<int>.filled(raw.length, 0);
    final words = <String>[];
    StringBuffer? word;
    void close() {
      final current = word;
      if (current != null) words.add(current.toString());
      word = null;
    }

    void visible(int from, int to, String text) {
      if (text.codeUnits.every(isSpaceUnit)) {
        close();
        return;
      }
      final current = word ??= StringBuffer();
      for (var i = from; i < to; i++) {
        wordAt[i] = words.length;
        charAt[i] = current.length;
      }
      current.write(text);
    }

    for (var i = 0; i < raw.length;) {
      final c = raw.codeUnitAt(i);
      if (c == 0x3C) {
        final gt = raw.indexOf('>', i);
        if (gt > i) {
          if (_contractBreakTag.matchAsPrefix(raw, i) != null) close();
          i = gt + 1;
          continue;
        }
      } else if (c == 0x26) {
        final semi = raw.indexOf(';', i + 1);
        if (semi > i + 1 && semi < i + 10) {
          final entity = raw.substring(i, semi + 1);
          final decoded = utils.decodeHtmlEntities(entity);
          visible(i, semi + 1, decoded.isEmpty ? entity : decoded);
          i = semi + 1;
          continue;
        }
      }
      visible(i, i + 1, raw[i]);
      i++;
    }
    close();
    return DafLineWords._(raw, wordAt, charAt, words);
  }

  final String raw;

  /// לכל יחידת UTF-16 בשורה: המילה שלה, או -1 לרווח ולתג.
  final List<int> wordAt;

  /// לכל יחידה במילה: ההיסט בטקסט הגלוי של המילה.
  final List<int> charAt;

  /// הטקסט הגלוי של כל מילה.
  final List<String> words;

  /// המילים [start, end) שהיסטי השורה [from, to) נוגעים בהן.
  (int, int)? spanOfRaw(int from, int to) {
    int? first, last;
    for (var i = math.max(0, from); i < to && i < raw.length; i++) {
      final w = wordAt[i];
      if (w < 0) continue;
      first ??= w;
      last = w;
    }
    return first == null ? null : (first, last! + 1);
  }
}

/// המילים [start, end) (היסטי UTF-16) של טקסט גלוי, רצפים בלי רווח. null כשהטווח
/// אינו נוגע במילה.
(int, int)? dafWordSpan(String plain, int start, int end) {
  final words = wordRanges(plain);
  final first = words.indexWhere((w) => w.$2 > start && w.$1 < end);
  if (end <= start || first < 0) return null;
  final last = words.lastIndexWhere((w) => w.$2 > start && w.$1 < end);
  return (first, last + 1);
}

/// מילות החוזה של [raw] שהיסטי האשכולות [start, end) בטקסט הגלוי שלה נוגעים בהן
/// (שכבת `source` של תוספים וטווחי סימון). null כשספירת המילים של הטקסט הגלוי
/// שונה מהחוזה, למשל בתג טבלה, ואז אין מיפוי בטוח.
(int, int)? dafWordSpanForGraphemes(String raw, int start, int? end) {
  final plain = utils.stripHtmlIfNeeded(raw);
  if (wordRanges(plain).length != DafLineWords.of(raw).words.length) {
    return null;
  }
  final chars = plain.characters;
  final from = chars.take(math.max(0, start)).string.length;
  final to = end == null
      ? plain.length
      : chars.take(math.max(0, end)).string.length;
  return dafWordSpan(plain, from, to);
}

/// הדגשה של הקורא הרגיל בשורה: המילים, הקיצוץ, הסגנון שהקורא נותן לה וההיסט
/// הגולמי שבו היא מתחילה.
typedef DafSearchHit = ({
  int wordStart,
  int wordEnd,
  DafWordTrim trim,
  String style,
  int start,
  int matchIndex,
});

/// הגדרות החיפוש של הקורא הרגיל לשורה [line], כמו בתצוגת הטקסט; null בלי חיפוש.
/// [current] — ההתאמה הנבחרת בשורה, כ-currentSearchIndex של הקורא.
RenderSettings? dafReaderSearchSettings(
  TextBookLoaded state,
  int line, {
  int current = -1,
}) {
  if (line < 0 ||
      line >= state.content.length ||
      !state.isContentLineLoaded(line)) {
    return null;
  }
  final spec = buildReaderLineSpec(
    line,
    ReaderLineContext(
      state: state,
      lines: state.content,
      profile: state.bodyDisplayProfile,
      lineHtml: (i) => state.content[i],
      fontSize: 0,
      lineHeight: 0,
    ),
  );
  if (spec.settings.searchText.isEmpty) return null;
  return TextRendererService.searchHighlightSettings(
    spec.settings,
  ).copyWith(currentSearchIndex: current);
}

/// ההדגשות שהקורא הרגיל מצייר בשורה [raw], לפי מילות החוזה.
List<DafSearchHit> dafReaderSearchHits(String raw, RenderSettings settings) {
  if (raw.isEmpty || settings.searchText.isEmpty) return const [];
  final words = DafLineWords.of(raw);
  final out = <DafSearchHit>[];
  TextRendererService.visitSearchHighlightMatches(raw, settings, (
    offsets,
    style,
    matchIndex,
  ) {
    int? first, last;
    for (final o in offsets) {
      if (o < 0 || o >= raw.length || words.wordAt[o] < 0) continue;
      first ??= o;
      last = o;
    }
    if (first == null) return;
    var w0 = words.wordAt[first], from = words.charAt[first];
    var start = first;
    final w1 = words.wordAt[last!];
    // מילה שתג מפצל מגיעה בשני חלקים צמודים: הדגשה אחת.
    final prev = out.lastOrNull;
    if (prev != null &&
        prev.matchIndex == matchIndex &&
        prev.wordEnd - 1 == w0) {
      out.removeLast();
      (w0, from, start) = (prev.wordStart, prev.trim.start, prev.start);
    }
    out.add((
      wordStart: w0,
      wordEnd: w1 + 1,
      trim: DafWordTrim(
        words.words[w0],
        from,
        words.words[w1],
        words.charAt[last] + 1,
      ),
      style: style,
      start: start,
      matchIndex: matchIndex,
    ));
  });
  return out;
}

/// ההתאמות של הקורא בשורה, כל אחת כהדגשות שלה, לפי currentSearchIndex של הקורא.
List<List<DafSearchHit>> dafReaderSearchMatches(
  String raw,
  RenderSettings settings,
) {
  // כמו בחירת התאמה בקורא, לא כוללים כאן התאמות שגולשות לשורה שכנה.
  final hits = dafReaderSearchHits(
    raw,
    settings.copyWith(currentSearchIndex: 0),
  );
  final matches = <int, List<DafSearchHit>>{};
  for (final hit in hits) {
    matches.putIfAbsent(hit.matchIndex, () => []).add(hit);
  }
  return matches.values.toList();
}

/// יעד הנחיתה בשורה [line]: ההתאמה שמתחילה במיקום [fraction] (ניווט מתוצאת חיפוש,
/// באותה מידה כמו matchFractionInLine), או הראשונה עם [firstMatch]; אחרת המילה
/// במיקום הזה. [match] — מספר ההתאמה בשורה, כשהיעד הוא התאמה.
({List<(int, int)> words, int? match})? dafLandingFor(
  TextBookLoaded state,
  int line,
  double fraction, {
  bool firstMatch = false,
}) {
  final settings = dafReaderSearchSettings(state, line);
  if (settings == null && fraction <= 0) return null;
  final raw = state.content[line];
  if (settings != null &&
      !settings.highlightYellowBackground &&
      (fraction > 0 || firstMatch)) {
    final matches = dafReaderSearchMatches(raw, settings);
    final match = firstMatch
        ? matches.firstOrNull
        : _nearestSearchMatch(raw, matches, fraction);
    if (match != null) {
      return (
        words: [for (final hit in match) (hit.wordStart, hit.wordEnd)],
        match: match.first.matchIndex,
      );
    }
  }
  if (fraction <= 0) return null;
  final word = dafWordAtFraction(raw, fraction);
  return word == null ? null : (words: [(word, word + 1)], match: null);
}

List<DafSearchHit>? _nearestSearchMatch(
  String raw,
  List<List<DafSearchHit>> matches,
  double fraction,
) {
  if (matches.isEmpty) return null;
  final target = fraction * cleanLineForSearch(raw).length;
  int offset(int index) {
    final start = matches[index].first.start;
    // תו בסוף הקידומת משמר את הרווח שלפני ההתאמה בזמן הניקוי.
    return cleanLineForSearch('${raw.substring(0, start)}א').length - 1;
  }

  var low = 0, high = matches.length;
  while (low < high) {
    final middle = (low + high) ~/ 2;
    if (offset(middle) < target) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  final before = low == 0 ? double.infinity : (target - offset(low - 1)).abs();
  final after = low == matches.length
      ? double.infinity
      : (offset(low) - target).abs();
  if (math.min(before, after) > 3) return null;
  return matches[before < after ? low - 1 : low];
}

/// מילת החוזה של [raw] במיקום היחסי [fraction] בשורה הנקייה (הערה, כותרת חלופית).
int? dafWordAtFraction(String raw, double fraction) {
  final clean = cleanLineForSearch(raw);
  final cleanWords = wordRanges(clean);
  final words = DafLineWords.of(raw).words.length;
  if (cleanWords.isEmpty || words == 0) return null;
  final offset = (fraction.clamp(0.0, 1.0) * clean.length).round();
  final k = math.max(0, cleanWords.lastIndexWhere((w) => w.$1 <= offset));
  return cleanWords.length == words ? k : k * words ~/ cleanWords.length;
}

/// האם ב-[page] יש אחד מטווחי המילים [words] של שורה [line]; עמוד בלי כתובות
/// שורה נבדק דרך [coverage] בלבד.
bool dafPageHasSearchHit(
  DafPage page,
  String bookTitle,
  int line,
  List<(int, int)> words, {
  List<DafCoveredRun>? coverage,
  String? stored,
}) {
  final index = DafHighlightController._index(page);
  final fallback = coverage == null
      ? null
      : DafCoverageFallback(
          page,
          index,
          coverage,
          stored: (title, l) => title == bookTitle && l == line ? stored : null,
        );
  return words.any(
    (span) => DafSourceMark(
      line: line,
      wordStart: span.$1,
      wordEnd: span.$2,
      color: Colors.transparent,
    ).rangesIn(index, bookTitle, fallback: fallback).isNotEmpty,
  );
}

/// הקישוטים של עמוד אחד לפי [spec]; רשימה ריקה כשאין מה להראות.
List<DafDecoration> buildDafDecorations(
  DafTextIndex index,
  DafHighlightSpec spec, {
  DafCoverageFallback? fallback,
}) {
  if (spec.isEmpty) return const [];
  final out = <DafDecoration>[];
  for (final mark in [...spec.marks, ...spec.search, ...spec.overlays]) {
    for (final r in mark.rangesIn(index, spec.bookTitle, fallback: fallback)) {
      out.add(
        DafDecoration(
          range: r,
          color: mark.color,
          style: mark.style,
          aboveText: mark.aboveText,
        ),
      );
    }
  }
  return out;
}

/// חסם לקישור-טווח פגום, כדי שקישור אחד לא ייצר אלפי סימונים.
const _maxLinkedLines = 64;

String _linkTitle(Link link) =>
    link.path2.contains('/') || link.path2.contains('\\')
    ? utils.getTitleFromPath(link.path2)
    : link.path2;

DafSourceMark? _pluginMark(
  PluginHighlight highlight,
  int line,
  String raw, {
  required bool revealed,
  String? title,
}) {
  final range = highlight.range;
  final graphemes = utils.stripHtmlIfNeeded(raw).characters.toList();
  if (!PluginHighlightRenderer.anchorsInSource(highlight, graphemes)) {
    return null;
  }
  final span = dafWordSpanForGraphemes(
    raw,
    range.start.grapheme,
    range.end.grapheme,
  );
  final style = highlight.style;
  final base = parseCssColor(style.backgroundColor);
  if (span == null || base == null) return null;
  final underline = style.underline || style.markerMode == 'underline';
  final DafDecorationStyle kind;
  final Color color;
  if (revealed) {
    (kind, color) = (DafDecorationStyle.fill, base);
  } else if (underline || style.markerMode == 'line-marker') {
    kind = DafDecorationStyle.underline;
    color = parseCssColor(style.underlineColor ?? '') ?? base;
  } else if (style.markerMode == 'box') {
    (kind, color) = (DafDecorationStyle.outline, base);
  } else {
    kind = DafDecorationStyle.fill;
    // צבע של תוסף, כמו ב-PluginHighlightFrameOverlay: השקיפות שלו חלק מהתוכן.
    final alpha = (base.a * 255 * style.opacity.clamp(0, 1)).round();
    color = Color((alpha << 24) | (base.toARGB32() & 0xFFFFFF));
  }
  return DafSourceMark(
    line: line,
    title: title,
    wordStart: span.$1,
    wordEnd: span.$2,
    color: color,
    style: kind,
  );
}

/// שורה של ספר אחר שבעמוד (מפרש), לפי זהותו במסד הספרייה.
typedef DafPageSourceLine = ({DafCoveredSource source, int line});

/// המפרש כספר, באותה זהות שחלונית המפרשים של הקורא נותנת לו (id וכותרת).
TextBook dafSourceBook(DafCoveredSource source) =>
    TextBook(id: source.bookId, title: source.title);

/// מפרש בעמוד כיעד לשכבות ההדגשה, כמו שורת מפרש בחלונית של הקורא.
ReaderHighlightTarget dafSourceTarget(DafCoveredSource source) => (
  bookTitle: source.title,
  bookUid: BookIdentity.keyOf(dafSourceBook(source)),
  bookVersion: null,
);

/// שורות המפרשים שבעמודים, בלי [book]. כותרת של יותר מספר אחד נשמטת: העמוד
/// מאתר ריצות לפי כותרת, וסימון של ספר אחד היה נצבע גם בשני.
List<DafPageSourceLine> dafPageSourceLines(
  Iterable<DafCoveredSource> sources,
  TextBook book,
) {
  final books = <String, Set<int>>{};
  for (final source in sources) {
    (books[source.title] ??= {}).add(source.bookId);
  }
  final seen = <(int, int)>{};
  return [
    for (final source in sources)
      if (source.title != book.title &&
          books[source.title]!.length == 1 &&
          source.lastLine - source.firstLine < _maxLinkedLines)
        for (var line = source.firstLine; line <= source.lastLine; line++)
          if (seen.add((source.bookId, line))) (source: source, line: line),
  ];
}

/// בונה את מפרט ההדגשות ממצב הספר. [pageLines] — שורות הספר שבעמודים הגלויים;
/// [notesByLine] לפי שורה 1-based; [focus] — המקורות של הקטע שנלחץ או נבחר.
DafHighlightSpec dafHighlightSpecFor({
  required TextBookLoaded state,
  required DafHighlightPalette palette,
  required List<int> pageLines,
  Map<int, List<PersonalNote>> notesByLine = const {},
  List<PluginHighlight> Function(int line)? pluginHighlightsAt,
  List<DafSearchHit> Function(int line)? searchHitsAt,
  String? revealedHighlightId,
  List<DafTextSource> focus = const [],
  List<Link> pageLinks = const [],
  List<DafPageSourceLine> sourceLines = const [],
  List<PluginHighlight> Function(DafPageSourceLine line)? sourceHighlightsAt,
  String? Function(DafPageSourceLine line)? sourceText,
}) {
  final title = state.book.title;
  final content = state.content;
  String raw(int line) =>
      line >= 0 && line < content.length && state.isContentLineLoaded(line)
      ? content[line]
      : '';
  final marks = <DafSourceMark>[];
  for (final source in focus) {
    marks.add(
      DafSourceMark(
        line: source.lineIndex,
        title: source.title ?? title,
        ref: source.ref,
        color: palette.related,
      ),
    );
    final line = source.lineIndex;
    if (line == null) continue;
    for (final link in pageLinks) {
      if ((source.title ?? title) == title) {
        if (!link.overlapsSourceLines(line + 1, line + 1)) continue;
        final last = math.min(
          link.index2End ?? link.index2,
          link.index2 + _maxLinkedLines - 1,
        );
        for (var t = link.index2; t <= last; t++) {
          marks.add(
            DafSourceMark(
              line: t - 1,
              title: _linkTitle(link),
              color: palette.related,
            ),
          );
        }
      } else if (_linkTitle(link) == source.title &&
          link.index2 <= line + 1 &&
          line + 1 <= (link.index2End ?? link.index2)) {
        final last = math.min(
          link.index1End ?? link.index1,
          link.index1 + _maxLinkedLines - 1,
        );
        for (var m = link.index1; m <= last; m++) {
          marks.add(DafSourceMark(line: m - 1, color: palette.related));
        }
      }
    }
  }
  final onPage = pageLines.toSet();
  for (final line in state.selectedIndices) {
    if (onPage.contains(line)) {
      marks.add(DafSourceMark(line: line, color: palette.related));
    }
  }
  final highlighted = state.highlightedLine;
  if (highlighted != null) {
    marks.add(DafSourceMark(line: highlighted, color: palette.line));
  }
  final permanent = state.permanentHighlightLine;
  if (permanent != null && state.isPermanentHighlight(permanent)) {
    marks.add(DafSourceMark(line: permanent, color: palette.mark));
  }
  final range = state.highlightRange;
  if (state.highlightText.isNotEmpty && range != null && range.isValid) {
    for (final line in pageLines) {
      if (!range.containsLine(line)) continue;
      final text = raw(line);
      if (text.isEmpty) continue;
      final span = dafWordSpanForGraphemes(
        text,
        line == range.startLine ? range.startOffset : 0,
        line == range.endLine ? range.endOffset : null,
      );
      if (span == null) continue;
      marks.add(
        DafSourceMark(
          line: line,
          wordStart: span.$1,
          wordEnd: span.$2,
          color: palette.mark,
        ),
      );
    }
  }
  final search = <DafSourceMark>[
    if (searchHitsAt != null)
      for (final line in pageLines)
        for (final hit in searchHitsAt(line))
          DafSourceMark(
            line: line,
            wordStart: hit.wordStart,
            wordEnd: hit.wordEnd,
            trim: hit.trim,
            color: hit.style.contains(SearchHighlightCss.mark)
                ? palette.mark
                : hit.style.contains(SearchHighlightCss.current)
                ? palette.searchCurrent
                : palette.searchHit,
          ),
  ];
  final overlays = <DafSourceMark>[];
  for (final line in pageLines) {
    final notes = notesByLine[line + 1];
    if (notes != null) {
      final text = raw(line);
      for (final note in notes) {
        if (note.pdfAnchor != null) continue;
        (int, int)? span;
        if (note.isWordAnchored && text.isNotEmpty) {
          final found = locateAnchor(
            rawLine: text,
            anchorText: note.anchorText!,
            prefix: note.anchorPrefix,
            suffix: note.anchorSuffix,
            hintStart: note.anchorStart,
            hintSourceLine: text,
            requirePunctuationContext:
                (note.anchorPrefix?.isNotEmpty ?? false) ||
                (note.anchorSuffix?.isNotEmpty ?? false),
          );
          if (found == null && isPunctuationOnlyAnchor(note.anchorText!)) {
            continue;
          }
          if (found != null) {
            span = DafLineWords.of(text).spanOfRaw(found.start, found.end);
          }
        }
        overlays.add(
          DafSourceMark(
            line: line,
            wordStart: span?.$1,
            wordEnd: span?.$2,
            color: palette.note,
            style: DafDecorationStyle.underline,
            isNote: true,
          ),
        );
      }
    }
    final plugins = pluginHighlightsAt?.call(line) ?? const [];
    if (plugins.isNotEmpty) {
      final text = raw(line);
      final ordered = [...plugins]
        ..sort((a, b) {
          final p = a.style.priority.compareTo(b.style.priority);
          return p != 0 ? p : b.createdAt.compareTo(a.createdAt);
        });
      for (final highlight in ordered) {
        final mark = _pluginMark(
          highlight,
          line,
          text,
          revealed: highlight.highlightId == revealedHighlightId,
        );
        if (mark != null) overlays.add(mark);
      }
    }
  }
  final sourceRows = <(String, int), String>{};
  for (final entry in sourceLines) {
    final highlights = sourceHighlightsAt?.call(entry) ?? const [];
    if (highlights.isEmpty) continue;
    final text = sourceText?.call(entry);
    if (text == null || text.isEmpty) continue;
    final source = entry.source.title;
    sourceRows[(source, entry.line)] = text;
    for (final highlight in highlights) {
      final mark = _pluginMark(
        highlight,
        entry.line,
        text,
        revealed: highlight.highlightId == revealedHighlightId,
        title: source,
      );
      if (mark != null) overlays.add(mark);
    }
  }
  return DafHighlightSpec(
    bookTitle: title,
    palette: palette,
    marks: marks,
    search: search,
    overlays: overlays,
    lines: {
      for (final line in pageLines)
        if (raw(line).isNotEmpty) line: raw(line),
    },
    sourceRows: sourceRows,
  );
}

/// מחזיק את מפרט ההדגשות ומחשב את קישוטי העמוד בעצלות, פעם אחת לכל עמוד ומפרט.
class DafHighlightController extends ChangeNotifier {
  DafHighlightSpec? _spec;
  // לפי העמוד עצמו: עמוד שיצא ממטמון העמודים משתחרר יחד עם קישוטיו.
  var _cache = Expando<List<DafDecoration>>();
  static final _indices = Expando<DafTextIndex>();
  bool _reportedUnaddressed = false;

  /// רשומות הכיסוי של עמוד, לעמודים שמקורותיהם בלי title/lineIndex.
  List<DafCoveredRun>? Function(DafPage page)? coverageFor;

  /// לחיצה על טקסט של הערה אישית; מקבל את שורת ההערה.
  void Function(int line)? onNoteTap;

  DafHighlightSpec? get spec => _spec;
  set spec(DafHighlightSpec? value) {
    if (value == _spec) return;
    _spec = value;
    _cache = Expando();
    notifyListeners();
  }

  static DafTextIndex _index(DafPage page) =>
      _indices[page] ??= DafTextIndex(page);

  /// האם בעמוד [page] יש אחד מטווחי המילים [words] של שורה [line].
  bool landsOn(
    DafPage page,
    String bookTitle,
    int line,
    List<(int, int)> words, {
    String? stored,
  }) {
    return dafPageHasSearchHit(
      page,
      bookTitle,
      line,
      words,
      coverage: coverageFor?.call(page),
      stored: stored,
    );
  }

  DafCoverageFallback? _fallback(DafPage page, DafHighlightSpec spec) {
    final index = _index(page);
    final runs = coverageFor?.call(page);
    final fallback = runs == null
        ? null
        : DafCoverageFallback(
            page,
            index,
            runs,
            stored: (title, line) => title == spec.bookTitle
                ? spec.lines[line]
                : spec.sourceRows[(title, line)],
          );
    if (!_reportedUnaddressed &&
        (fallback ?? DafCoverageFallback(page, index, const [])).unaddressed(
          spec.bookTitle,
        ) &&
        (runs == null ||
            !runs.any(
              (r) =>
                  r.source?.title == spec.bookTitle &&
                  r.source!.firstLine == r.source!.lastLine,
            ))) {
      _reportedUnaddressed = true;
      debugPrint(
        'DafHighlights: ${page.tract} ${page.page} has no line addresses '
        'for ${spec.bookTitle}; line highlights are not shown',
      );
    }
    return fallback;
  }

  List<DafDecoration> decorationsFor(DafPage data) {
    final spec = _spec;
    if (spec == null || spec.isEmpty) return const [];
    final cached = _cache[data];
    if (cached != null) return cached;
    final built = buildDafDecorations(
      _index(data),
      spec,
      fallback: _fallback(data, spec),
    );
    return _cache[data] = built.isEmpty
        ? const <DafDecoration>[]
        : List<DafDecoration>.unmodifiable(built);
  }

  /// לחיצה בעמוד: פותחת הערה אישית שהטקסט שלה נלחץ. true כשנפתחה.
  bool tapped(DafPage data, DafHit hit) {
    final spec = _spec;
    final open = onNoteTap;
    if (spec == null || open == null) return false;
    final index = _index(data);
    final fallback = _fallback(data, spec);
    for (final mark in spec.overlays) {
      if (!mark.isNote || mark.line == null) continue;
      final hitsNote = mark
          .rangesIn(index, spec.bookTitle, fallback: fallback)
          .any(
            (r) =>
                r.element == hit.element &&
                r.start <= hit.offset &&
                hit.offset < r.end,
          );
      if (hitsNote) {
        open(mark.line!);
        return true;
      }
    }
    return false;
  }

  @override
  void dispose() {
    _spec = null;
    _cache = Expando();
    onNoteTap = null;
    coverageFor = null;
    super.dispose();
  }
}

/// הספר הראשי של העמוד כיעד לשכבות ההדגשה; המפרשים לפי [dafSourceTarget].
ReaderHighlightTarget dafHighlightTarget(TextBookLoaded state) => (
  bookTitle: state.book.title,
  bookUid: PluginBookIdentity.uidOf(state.book),
  bookVersion: state.book.versionTitle,
);

/// מחבר את מקורות ההדגשה של לשונית ספר ל-[DafHighlightController]: מצב הספר,
/// ההערות האישיות, הדגשות התוספים ושכבות ההדגשה, השורות שבעמוד והקטע שנלחץ.
class DafHighlightBinding {
  DafHighlightBinding({
    required this.bloc,
    this.notes,
    this.loadPageLinks,
    this.sourceLines,
  }) {
    _blocSub = bloc.stream.listen(_blocChanged);
    _notesSub = notes?.stream.listen((_) => _refresh());
    sourceLines?.addListener(_refresh);
    PluginHighlightRegistry.instance.addListener(_refresh);
    PluginHighlightRevealService.instance.addListener(_refresh);
    utils.highlightPatternRevision.addListener(_patternChanged);
    final state = bloc.state;
    final notesBloc = notes;
    if (state is TextBookLoaded &&
        notesBloc != null &&
        notesBloc.state.bookId != personalNotesBookKey(state.book)) {
      notesBloc.add(LoadPersonalNotes(personalNotesBookKey(state.book)));
    }
  }

  final StateStreamable<TextBookState> bloc;
  final PersonalNotesBloc? notes;
  final Future<List<Link>> Function(List<int> lines)? loadPageLinks;

  /// שורות המפרשים שבעמוד, לסימוני המרקר שעליהם; בלעדיהן רק הספר הראשי נצבע.
  final DafSourceLines? sourceLines;
  final controller = DafHighlightController();
  final _notesIndex = PersonalNotesLineIndex();
  StreamSubscription<Object?>? _blocSub, _notesSub;
  DafHighlightPalette? _palette;
  List<int> _lines = const [];
  List<Listenable> _layerListenables = const [];
  List<Listenable> _sourceListenables = const [];
  List<DafPageSourceLine> _sources = const [];
  ReaderHighlightTarget? _layerTarget;
  List<DafTextSource> _focus = const [];
  List<Link> _links = const [];
  String? _linksKey;
  int _linksRequest = 0;
  bool _disposed = false;
  // התאמות לפי שורה, כל עוד השורה והגדרות החיפוש שלה לא השתנו.
  final _hits = <int, (String, RenderSettings, List<DafSearchHit>)>{};
  static const _maxCachedLines = 512;
  ({int line, int match, String query})? _current;

  /// ההתאמה שנבחרה בניווט מתוצאת חיפוש, בגוון "נוכחי" כל עוד החיפוש לא השתנה.
  set currentSearch(({int line, int match})? value) {
    final state = bloc.state;
    _current = value == null || state is! TextBookLoaded
        ? null
        : (line: value.line, match: value.match, query: state.searchText);
    _refresh();
  }

  set palette(DafHighlightPalette value) {
    if (value == _palette) return;
    _palette = value;
    _refresh();
  }

  set pageLines(List<int> lines) {
    _lines = lines;
    _listenLayers();
    _loadLinks();
    _refresh();
  }

  /// נרשמים מחדש רק כשהספר או המהדורה מתחלפים, לא בכל שינוי מצב.
  void _blocChanged(TextBookState state) {
    final target = state is TextBookLoaded ? dafHighlightTarget(state) : null;
    if (target != _layerTarget) _listenLayers();
    _refresh();
  }

  /// שכבות ההדגשה (המרקר) מודיעות רק על קטע שהשתנה; מאזינים לשורות העמוד.
  void _listenLayers() {
    for (final listenable in _layerListenables) {
      listenable.removeListener(_refresh);
    }
    final state = bloc.state;
    final target = state is TextBookLoaded ? dafHighlightTarget(state) : null;
    _layerTarget = target;
    _layerListenables = target == null
        ? const []
        : [
            for (final line in _lines)
              ReaderHighlights.sectionListenable(target, line, plugins: false),
          ];
    for (final listenable in _layerListenables) {
      listenable.addListener(_refresh);
    }
  }

  /// שורות המפרשים שבעמודים; מאזינים לשכבות רק בשורות האלה.
  set pageSources(List<DafPageSourceLine> lines) {
    if (_disposed || listEquals(lines, _sources)) return;
    _sources = lines;
    sourceLines?.retry();
    for (final listenable in _sourceListenables) {
      listenable.removeListener(_refresh);
    }
    _sourceListenables = [
      for (final entry in lines)
        ReaderHighlights.sectionListenable(
          dafSourceTarget(entry.source),
          entry.line,
          plugins: false,
        ),
    ];
    for (final listenable in _sourceListenables) {
      listenable.addListener(_refresh);
    }
    _refresh();
  }

  /// הטקסט השמור של שורת מפרש, או null עד שייטען (ואז הציור מתעדכן).
  String? _sourceText(DafPageSourceLine entry) {
    final lines = sourceLines;
    if (lines == null) return null;
    final text = lines.lineOf(entry.source.bookId, entry.line);
    if (text == null) unawaited(lines.load(entry.source, entry.line));
    return text;
  }

  set focus(List<DafTextSource> sources) {
    _focus = sources;
    _loadLinks();
    _refresh();
  }

  /// התאמות הקורא הרגיל בשורה [line], מהמטמון של השורות.
  List<DafSearchHit> searchHitsAt(TextBookLoaded state, int line) {
    final current = _current;
    final settings = dafReaderSearchSettings(
      state,
      line,
      current:
          current != null &&
              current.line == line &&
              current.query == state.searchText
          ? current.match
          : -1,
    );
    if (settings == null) return const [];
    final raw = state.content[line];
    final cached = _hits[line];
    if (cached != null && cached.$1 == raw && cached.$2 == settings) {
      return cached.$3;
    }
    if (_hits.length >= _maxCachedLines) _hits.clear();
    final hits = dafReaderSearchHits(raw, settings);
    _hits[line] = (raw, settings, hits);
    return hits;
  }

  void _patternChanged() {
    _hits.clear();
    _refresh();
  }

  void _loadLinks() {
    final load = loadPageLinks;
    final key = _lines.join(',');
    if (load == null || _focus.isEmpty || _lines.isEmpty || key == _linksKey) {
      return;
    }
    _linksKey = key;
    _links = const [];
    final request = ++_linksRequest;
    load(_lines).then(
      (links) {
        if (_disposed || request != _linksRequest) return;
        _links = links;
        _refresh();
      },
      // בלי קישורים ההקשר מסמן רק את הקטע; השינוי הבא מנסה שוב.
      onError: (Object _) {
        if (request == _linksRequest) _linksKey = null;
      },
    );
  }

  void _refresh() {
    if (_disposed) return;
    final state = bloc.state;
    final palette = _palette;
    if (state is! TextBookLoaded || palette == null) {
      controller.spec = null;
      return;
    }
    final notesState = notes?.state;
    final key = personalNotesBookKey(state.book);
    final noteList = notesState != null && notesState.bookId == key
        ? notesState.locatedNotes
        : const <PersonalNote>[];
    final target = dafHighlightTarget(state);
    controller.spec = dafHighlightSpecFor(
      state: state,
      palette: palette,
      pageLines: _lines,
      notesByLine: _notesIndex.forSnapshot(noteList),
      pluginHighlightsAt: (line) => ReaderHighlights.forSection(
        target,
        line,
        palette.brightness,
        sourceText: () =>
            line < state.content.length && state.isContentLineLoaded(line)
            ? TextRendererService.stripHtml(state.content[line])
            : '',
      ),
      searchHitsAt: (line) => searchHitsAt(state, line),
      revealedHighlightId: PluginHighlightRevealService.instance.highlightId,
      focus: _focus,
      pageLinks: _focus.isEmpty ? const [] : _links,
      sourceLines: _sources,
      sourceHighlightsAt: (entry) => ReaderHighlights.forSection(
        dafSourceTarget(entry.source),
        entry.line,
        palette.brightness,
        plugins: false,
        sourceText: () => switch (_sourceText(entry)) {
          final raw? => TextRendererService.stripHtml(raw),
          null => '',
        },
      ),
      sourceText: _sourceText,
    );
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _blocSub?.cancel();
    _notesSub?.cancel();
    PluginHighlightRegistry.instance.removeListener(_refresh);
    PluginHighlightRevealService.instance.removeListener(_refresh);
    utils.highlightPatternRevision.removeListener(_patternChanged);
    for (final listenable in [..._layerListenables, ..._sourceListenables]) {
      listenable.removeListener(_refresh);
    }
    _layerListenables = const [];
    _sourceListenables = const [];
    _sources = const [];
    sourceLines?.removeListener(_refresh);
    _layerTarget = null;
    ++_linksRequest;
    _hits.clear();
    controller.dispose();
  }
}
