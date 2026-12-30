import 'dart:collection';
import 'dart:convert';

import 'package:characters/characters.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:otzaria/plugins/models/text_source_map.dart';
import 'package:otzaria/text_book/utils/inline_notes_utils.dart'
    show inlineNoteBodyRanges;
import 'package:otzaria/utils/text/text_manipulation.dart'
    show HolyNameStyle, replaceHolyNamesMapped;
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';

/// ה-HTML לפני החלפת שם הוי"ה והסגנון שהוחלף בו. התצוגה היא ההחלפה בו, ולכן
/// מקום השמות בה ידוע ואינו משוחזר מיישור הטקסטים.
typedef HolyNameProjection = ({String html, HolyNameStyle style});

/// החלפה גלויה אחת, ב-graphemes של הטקסט שלפני ההחלפה ושל התצוגה.
typedef HolyNameDisplayRange = ({
  int intermediateStart,
  int intermediateEnd,
  int renderedStart,
  int renderedEnd,
});

/// בונה מיפוי דו־כיווני בין טקסט הספר הקנוני לבין הטקסט המוצג.
class TextSourceMapService {
  static const int _resyncWindow = 64;
  static const int _maxResyncRunProbe = 8;

  static const int _mapCacheMaxChars = 2 * 1024 * 1024;

  static final LinkedHashMap<_MapCacheKey, PluginTextSourceMap> _mapCache =
      LinkedHashMap<_MapCacheKey, PluginTextSourceMap>();
  static int _mapCacheChars = 0;

  const TextSourceMapService();

  @visibleForTesting
  static void clearCacheForTesting() {
    _mapCache.clear();
    _mapCacheChars = 0;
  }

  @visibleForTesting
  static int get cachedMapCount => _mapCache.length;

  /// מתרגם גבול grapheme מהטקסט המוצג לגבול המקביל בטקסט המקור.
  /// [selectionStart] — תחילת טווח: טקסט נסתר שצמוד אליה נשאר מחוץ לו.
  int renderedBoundaryToSource(
    PluginTextSourceMap map,
    int renderedGrapheme, {
    bool selectionStart = false,
  }) {
    if (selectionStart) {
      final source = renderedBoundaryToSource(map, renderedGrapheme);
      final next = _firstSegmentEndingAtOrAfter(
        map.mappings,
        source + 1,
        rendered: false,
      );
      if (next >= map.mappings.length) return source;
      final segment = map.mappings[next];
      return segment.kind == PluginTextSourceMapKind.hidden &&
              segment.sourceStart.grapheme == source
          ? segment.sourceEnd.grapheme
          : source;
    }
    final boundary = renderedGrapheme
        .clamp(0, map.renderedGraphemeLength)
        .toInt();
    final index = _firstSegmentEndingAtOrAfter(
      map.mappings,
      boundary,
      rendered: true,
    );
    if (index >= map.mappings.length) return map.sourceGraphemeLength;
    final segment = map.mappings[index];
    final renderedStart = segment.renderedStart.grapheme;
    if (boundary < renderedStart) return map.sourceGraphemeLength;

    final sourceStart = segment.sourceStart.grapheme;
    final sourceEnd = segment.sourceEnd.grapheme;
    final renderedLength = segment.renderedEnd.grapheme - renderedStart;
    final sourceLength = sourceEnd - sourceStart;
    if (renderedLength == 0) return sourceEnd;
    if (segment.kind == PluginTextSourceMapKind.identity) {
      return sourceStart + (boundary - renderedStart);
    }
    final progress = (boundary - renderedStart) / renderedLength;
    return sourceStart + (sourceLength * progress).round();
  }

  /// מתרגם גבול grapheme מהמקור לגבול המקביל בטקסט המוצג.
  /// [rangeStart] — תחילת טווח: סמן שהתצוגה הוסיפה לפניה נשאר מחוץ לו.
  int sourceBoundaryToRendered(
    PluginTextSourceMap map,
    int sourceGrapheme, {
    bool rangeStart = false,
  }) {
    final boundary = sourceGrapheme.clamp(0, map.sourceGraphemeLength).toInt();
    if (rangeStart) {
      final rendered = sourceBoundaryToRendered(map, boundary);
      final next = _firstSegmentEndingAtOrAfter(
        map.mappings,
        rendered + 1,
        rendered: true,
      );
      if (next >= map.mappings.length) return rendered;
      final segment = map.mappings[next];
      return segment.kind == PluginTextSourceMapKind.inserted &&
              segment.renderedStart.grapheme == rendered &&
              segment.sourceStart.grapheme == boundary
          ? segment.renderedEnd.grapheme
          : rendered;
    }
    final index = _firstSegmentEndingAtOrAfter(
      map.mappings,
      boundary,
      rendered: false,
    );
    if (index >= map.mappings.length) return map.renderedGraphemeLength;
    final segment = map.mappings[index];
    final sourceStart = segment.sourceStart.grapheme;
    if (boundary < sourceStart) return map.renderedGraphemeLength;

    final renderedStart = segment.renderedStart.grapheme;
    final renderedEnd = segment.renderedEnd.grapheme;
    final sourceLength = segment.sourceEnd.grapheme - sourceStart;
    final renderedLength = renderedEnd - renderedStart;
    if (sourceLength == 0) return renderedEnd;
    if (segment.kind == PluginTextSourceMapKind.identity) {
      return renderedStart + (boundary - sourceStart);
    }
    final progress = (boundary - sourceStart) / sourceLength;
    return renderedStart + (renderedLength * progress).round();
  }

  /// האינדקס הראשון שסופו ≥ [boundary]. ה-segments רציפים ועולים, ולכן זהו
  /// גם ה-segment הראשון שמכיל את הגבול — התנהגות זהה לסריקה לינארית.
  int _firstSegmentEndingAtOrAfter(
    List<PluginTextSourceMapSegment> segments,
    int boundary, {
    required bool rendered,
  }) {
    var low = 0;
    var high = segments.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      final segment = segments[mid];
      final end = rendered
          ? segment.renderedEnd.grapheme
          : segment.sourceEnd.grapheme;
      if (end < boundary) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }

  PluginTextSourceMap build({
    required String bookId,
    required int sectionIndex,
    required String rawText,
    required RenderSettings settings,
  }) {
    return buildFromProcessedHtml(
      bookId: bookId,
      sectionIndex: sectionIndex,
      rawText: rawText,
      processedHtml: TextRendererService.processText(rawText, settings),
      holyNames: holyNamesFor(rawText, settings),
    );
  }

  /// החלפת שם הוי"ה שהתצוגה של [text] ב-[settings] עושה; null כשאינה מחליפה.
  static HolyNameProjection? holyNamesFor(
    String text,
    RenderSettings settings,
  ) => settings.replaceHolyNames
      ? (
          html: TextRendererService.processText(
            text,
            settings.copyWith(replaceHolyNames: false),
          ),
          style: settings.holyNameStyle,
        )
      : null;

  /// ההחלפות הגלויות של [holyNames] בטקסט המוצג [renderedText], והמפה מהמקור
  /// לטקסט שלפני ההחלפה. null כשההחלפה אינה נותנת את [renderedText].
  ({PluginTextSourceMap intermediate, List<HolyNameDisplayRange> replacements})?
  holyNameMapping({
    required String bookId,
    required int sectionIndex,
    required String rawText,
    required HolyNameProjection holyNames,
    required String renderedText,
  }) {
    final mapping = _holyNameReplacements(holyNames, renderedText);
    if (mapping == null) return null;
    return (
      intermediate: buildFromProcessedHtml(
        bookId: bookId,
        sectionIndex: sectionIndex,
        rawText: rawText,
        processedHtml: holyNames.html,
      ),
      replacements: mapping.replacements,
    );
  }

  /// מקום כל שם שהוחלף, מתוך ההחלפה עצמה; שם בתוך תגית אינו גלוי ומדולג.
  ({String intermediateText, List<HolyNameDisplayRange> replacements})?
  _holyNameReplacements(HolyNameProjection holyNames, String renderedText) {
    final html = holyNames.html;
    final replaced = replaceHolyNamesMapped(html, style: holyNames.style);
    if (TextRendererService.stripHtml(replaced.text) != renderedText) {
      return null;
    }
    final intermediateText = TextRendererService.stripHtml(html);
    final intermediate = _GraphemeText(intermediateText);
    final result = <HolyNameDisplayRange>[];
    var htmlOffset = 0;
    var htmlScanOffset = 0;
    var insideHtmlTag = false;
    var visibleOffset = 0;
    var delta = 0;
    final projectedText = StringBuffer();
    for (final replacement in replaced.replacements) {
      while (htmlScanOffset < replacement.start) {
        final code = html.codeUnitAt(htmlScanOffset++);
        if (code == 0x3C) insideHtmlTag = true;
        if (code == 0x3E) insideHtmlTag = false;
      }
      htmlScanOffset = replacement.end;
      if (insideHtmlTag) continue;

      final precedingText = TextRendererService.stripHtml(
        html.substring(htmlOffset, replacement.start),
      );
      projectedText.write(precedingText);
      visibleOffset += precedingText.length;
      final visibleName = TextRendererService.stripHtml(
        html.substring(replacement.start, replacement.end),
      );
      projectedText.write(visibleName);
      final start = intermediate.graphemeAtUtf16(visibleOffset);
      final end = intermediate.graphemeAtUtf16(
        visibleOffset + visibleName.length,
      );
      if (start == null || end == null) return null;
      final length = replaced.text
          .substring(replacement.outputStart, replacement.outputEnd)
          .characters
          .length;
      result.add((
        intermediateStart: start,
        intermediateEnd: end,
        renderedStart: start - delta,
        renderedEnd: start - delta + length,
      ));
      delta += (end - start) - length;
      visibleOffset += visibleName.length;
      htmlOffset = replacement.end;
    }
    final trailingText = TextRendererService.stripHtml(
      html.substring(htmlOffset),
    );
    projectedText.write(trailingText);
    visibleOffset += trailingText.length;
    if (visibleOffset != intermediateText.length ||
        projectedText.toString() != intermediateText) {
      return null;
    }
    return (intermediateText: intermediateText, replacements: result);
  }

  /// כמו [buildFromProcessedHtml], אך מוגש ממטמון כשהקלט זהה.
  ///
  /// נתיב ההדגשות בונה את המפה בכל פריים גלילה; המפתח נושא את שני הטקסטים,
  /// ולכן כל שינוי תוכן או הגדרת תצוגה מייצר מפתח אחר ואין פסילה ידנית.
  PluginTextSourceMap cachedFromProcessedHtml({
    required String bookId,
    required int sectionIndex,
    required String rawText,
    required String processedHtml,
    HolyNameProjection? holyNames,
  }) {
    final key = _MapCacheKey(
      bookId,
      sectionIndex,
      rawText,
      processedHtml,
      holyNames,
    );
    final cached = _mapCache.remove(key);
    if (cached != null) {
      _mapCache[key] = cached;
      return cached;
    }
    final map = buildFromProcessedHtml(
      bookId: bookId,
      sectionIndex: sectionIndex,
      rawText: rawText,
      processedHtml: processedHtml,
      holyNames: holyNames,
    );
    _mapCache[key] = map;
    _mapCacheChars += key.chars;
    while (_mapCacheChars > _mapCacheMaxChars && _mapCache.length > 1) {
      final oldest = _mapCache.keys.first;
      _mapCache.remove(oldest);
      _mapCacheChars -= oldest.chars;
    }
    return map;
  }

  /// [holyNames]: כש-[processedHtml] הוא החלפת השמות בו, השמות ממופים לפי
  /// ההחלפה עצמה; כשאינו תואם, המיפוי הרגיל.
  PluginTextSourceMap buildFromProcessedHtml({
    required String bookId,
    required int sectionIndex,
    required String rawText,
    required String processedHtml,
    HolyNameProjection? holyNames,
  }) {
    final sourceText = TextRendererService.stripHtml(rawText);
    final renderedText = TextRendererService.stripHtml(
      processedHtml,
    );
    final source = _GraphemeText(sourceText);
    final hidden = _hiddenNotes(rawText, source, sourceText);
    final rendered =
        identical(sourceText, renderedText) || sourceText == renderedText
        ? source
        : _GraphemeText(renderedText);

    return PluginTextSourceMap(
      bookId: bookId,
      sectionIndex: sectionIndex,
      sourceText: sourceText,
      renderedText: renderedText,
      sourceTextHash: _hash(sourceText),
      renderedTextHash: _hash(renderedText),
      sourceGraphemeLength: source.length,
      renderedGraphemeLength: rendered.length,
      // טקסט שהתצוגה אינה משנה (רוב השורות) הוא מקטע זהות אחד.
      mappings: identical(source, rendered)
          ? [
              if (source.length > 0)
                _segment(
                  source,
                  source,
                  0,
                  source.length,
                  0,
                  source.length,
                  PluginTextSourceMapKind.identity,
                ),
            ]
          : (holyNames == null
                    ? null
                    : _holyNameSegments(
                        source,
                        sourceText,
                        rendered,
                        renderedText,
                        holyNames,
                        hidden,
                      )) ??
                _segmentsAround(hidden, source, rendered),
    );
  }

  /// מיפוי המקור לטקסט שלפני החלפת השמות, ומעליו ההחלפות במקומן המדויק.
  /// null כשההחלפה אינה נותנת את התצוגה, ואז נבנה המיפוי הרגיל.
  List<PluginTextSourceMapSegment>? _holyNameSegments(
    _GraphemeText source,
    String sourceText,
    _GraphemeText rendered,
    String renderedText,
    HolyNameProjection holyNames,
    List<({int start, int end})> hidden,
  ) {
    final mapping = _holyNameReplacements(holyNames, renderedText);
    if (mapping == null || mapping.replacements.isEmpty) return null;
    final names = mapping.replacements;
    final inner = mapping.intermediateText == sourceText
        ? [
            if (source.length > 0)
              _segment(
                source,
                source,
                0,
                source.length,
                0,
                source.length,
                PluginTextSourceMapKind.identity,
              ),
          ]
        : _segmentsAround(
            hidden,
            source,
            _GraphemeText(mapping.intermediateText),
          );

    final result = <PluginTextSourceMapSegment>[];
    var next = 0;
    // ההפרש בין הטקסט שלפני ההחלפה לתצוגה, אחרי השמות שכבר עברו.
    var delta = 0;
    int? nameSourceStart;
    var sourceCursor = 0, renderedCursor = 0;
    // מקטע שאינו ממשיך בדיוק את הקודם פוסל את המיפוי, ואז נבנה הרגיל.
    bool add(int s0, int s1, int r0, int r1, PluginTextSourceMapKind kind) {
      if (s0 != sourceCursor || r0 != renderedCursor) return false;
      if (s1 < s0 || r1 < r0 || s1 > source.length || r1 > rendered.length) {
        return false;
      }
      if (s0 == s1 && r0 == r1) return true;
      result.add(_segment(source, rendered, s0, s1, r0, r1, kind));
      sourceCursor = s1;
      renderedCursor = r1;
      return true;
    }

    for (final segment in inner) {
      final s0 = segment.sourceStart.grapheme, s1 = segment.sourceEnd.grapheme;
      final i0 = segment.renderedStart.grapheme;
      final i1 = segment.renderedEnd.grapheme;
      // כמו renderedBoundaryToSource, בתוך המקטע; תחילתו ב-s0 וסופו ב-s1.
      int sourceAt(int boundary, {required bool end}) {
        if (end ? boundary >= i1 : boundary <= i0) return end ? s1 : s0;
        if (s1 - s0 == i1 - i0) return s0 + (boundary - i0);
        return s0 + ((s1 - s0) * (boundary - i0) / (i1 - i0)).round();
      }

      var at = i0;
      var first = true;
      while (first || at < i1) {
        first = false;
        final name = next < names.length ? names[next] : null;
        if (name != null &&
            (nameSourceStart != null ||
                (i1 > i0 &&
                    name.intermediateStart <= at &&
                    at < name.intermediateEnd))) {
          nameSourceStart ??= sourceAt(at, end: false);
          at = i1 < name.intermediateEnd ? i1 : name.intermediateEnd;
          if (at < name.intermediateEnd) continue;
          if (!add(
            nameSourceStart,
            sourceAt(at, end: true),
            name.renderedStart,
            name.renderedEnd,
            PluginTextSourceMapKind.substitution,
          )) {
            return null;
          }
          delta +=
              (name.intermediateEnd - name.intermediateStart) -
              (name.renderedEnd - name.renderedStart);
          nameSourceStart = null;
          next++;
          continue;
        }
        final stop =
            name != null &&
                name.intermediateStart > at &&
                name.intermediateStart < i1
            ? name.intermediateStart
            : i1;
        final from = sourceAt(at, end: false);
        final to = sourceAt(stop, end: true);
        final renderedFrom = at - delta, renderedTo = stop - delta;
        at = stop;
        if (!add(
          from,
          to,
          renderedFrom,
          renderedTo,
          segment.kind == PluginTextSourceMapKind.identity
              ? PluginTextSourceMapKind.identity
              : from == to
              ? PluginTextSourceMapKind.inserted
              : renderedFrom == renderedTo
              ? PluginTextSourceMapKind.hidden
              : PluginTextSourceMapKind.substitution,
        )) {
          return null;
        }
      }
    }
    final complete =
        next == names.length &&
        sourceCursor == source.length &&
        renderedCursor == rendered.length;
    return complete ? result : null;
  }

  /// גופי ההערות המוטמעות שבמקור, ב-graphemes: התצוגה אינה מציגה אותם, ולכן
  /// מקומם ידוע ואינו משוחזר מיישור הטקסטים.
  static List<({int start, int end})> _hiddenNotes(
    String rawText,
    _GraphemeText source,
    String sourceText,
  ) {
    final result = <({int start, int end})>[];
    for (final body in inlineNoteBodyRanges(rawText)) {
      int? boundary(int offset) {
        final before = TextRendererService.stripHtml(
          rawText.substring(0, offset),
        );
        return sourceText.startsWith(before)
            ? source.graphemeAtUtf16(before.length)
            : null;
      }

      final start = boundary(body.start), end = boundary(body.end);
      if (start == null || end == null) return const [];
      if (end > start) result.add((start: start, end: end));
    }
    return result;
  }

  /// [_buildSegments] של המקור בלי [hidden], כשכל טווח כזה מוחזר כמקטע נסתר.
  List<PluginTextSourceMapSegment> _segmentsAround(
    List<({int start, int end})> hidden,
    _GraphemeText source,
    _GraphemeText rendered,
  ) {
    if (hidden.isEmpty) return _buildSegments(source, rendered);
    final visibleText = StringBuffer();
    var copied = 0;
    for (final range in hidden) {
      visibleText.writeAll(source.values.getRange(copied, range.start));
      copied = range.end;
    }
    visibleText.writeAll(source.values.getRange(copied, source.length));
    final visible = _GraphemeText(visibleText.toString());
    final hiddenLength = hidden.fold(0, (sum, r) => sum + r.end - r.start);
    // ניקוד שהצטרף לאות שלפני ההערה משנה את הספירה.
    if (visible.length + hiddenLength != source.length) {
      return _buildSegments(source, rendered);
    }

    final result = <PluginTextSourceMapSegment>[];
    var next = 0;
    // כמה graphemes נסתרים כבר עברו.
    var skipped = 0;
    void addHidden(int renderedAt) {
      final range = hidden[next++];
      result.add(
        _changedSegment(
          source,
          rendered,
          range.start,
          range.end,
          renderedAt,
          renderedAt,
        ),
      );
      skipped += range.end - range.start;
    }

    for (final segment in _buildSegments(visible, rendered)) {
      var from = segment.sourceStart.grapheme;
      final to = segment.sourceEnd.grapheme;
      var renderedFrom = segment.renderedStart.grapheme;
      final renderedTo = segment.renderedEnd.grapheme;
      while (next < hidden.length && hidden[next].start - skipped < to) {
        final cut = hidden[next].start - skipped;
        if (cut > from) {
          final renderedCut =
              renderedFrom +
              ((renderedTo - renderedFrom) * (cut - from) / (to - from))
                  .round();
          result.add(
            _segment(
              source,
              rendered,
              from + skipped,
              cut + skipped,
              renderedFrom,
              renderedCut,
              segment.kind,
            ),
          );
          from = cut;
          renderedFrom = renderedCut;
        }
        addHidden(renderedFrom);
      }
      if (to > from || renderedTo > renderedFrom) {
        result.add(
          _segment(
            source,
            rendered,
            from + skipped,
            to + skipped,
            renderedFrom,
            renderedTo,
            segment.kind,
          ),
        );
      }
    }
    while (next < hidden.length) {
      addHidden(rendered.length);
    }
    return result;
  }

  List<PluginTextSourceMapSegment> _buildSegments(
    _GraphemeText source,
    _GraphemeText rendered,
  ) {
    final result = <PluginTextSourceMapSegment>[];
    var sourceIndex = 0;
    var renderedIndex = 0;

    while (sourceIndex < source.length && renderedIndex < rendered.length) {
      if (source.keys[sourceIndex] == rendered.keys[renderedIndex]) {
        // אות שרק הניקוד או הטעמים שלה שונים מתאימה לאות המוצגת אחד לאחד.
        // ההתאמה לפי האות עצמה, ולא לפי ה-grapheme כולו: אחרת כל מילה מנוקדת
        // היא החלפה, והמיפוי בתוכה יחסי בלבד ומזיז גבולות בין מילים. ריצה
        // כזו היא מקטע אחד באורך שווה בשני הצדדים, ולכן המיפוי בה מדויק.
        final sourceStart = sourceIndex;
        final renderedStart = renderedIndex;
        var exact = true;
        while (sourceIndex < source.length &&
            renderedIndex < rendered.length &&
            source.keys[sourceIndex] == rendered.keys[renderedIndex]) {
          exact =
              exact &&
              source.values[sourceIndex] == rendered.values[renderedIndex];
          sourceIndex++;
          renderedIndex++;
        }
        result.add(
          _segment(
            source,
            rendered,
            sourceStart,
            sourceIndex,
            renderedStart,
            renderedIndex,
            exact
                ? PluginTextSourceMapKind.identity
                : PluginTextSourceMapKind.substitution,
          ),
        );
        continue;
      }

      final resync = _findResync(source, rendered, sourceIndex, renderedIndex);
      if (resync == null) {
        result.add(
          _changedSegment(
            source,
            rendered,
            sourceIndex,
            source.length,
            renderedIndex,
            rendered.length,
          ),
        );
        break;
      }

      var (sourceEnd, renderedEnd) = resync;
      if (sourceEnd == sourceIndex && result.isNotEmpty) {
        // סמן שנוסף לפני מילה ונפתח באות שלה: האות שזוהתה היא של הסמן.
        final back = _lettersOfInsertion(
          source,
          rendered,
          result.last,
          sourceIndex,
          renderedIndex,
          renderedEnd,
        );
        if (back > 0) {
          final before = result.removeLast();
          sourceIndex -= back;
          renderedIndex -= back;
          sourceEnd -= back;
          renderedEnd -= back;
          if (sourceIndex > before.sourceStart.grapheme) {
            result.add(
              _segment(
                source,
                rendered,
                before.sourceStart.grapheme,
                sourceIndex,
                before.renderedStart.grapheme,
                renderedIndex,
                before.kind,
              ),
            );
          }
        }
      }
      result.add(
        _changedSegment(
          source,
          rendered,
          sourceIndex,
          sourceEnd,
          renderedIndex,
          renderedEnd,
        ),
      );
      sourceIndex = sourceEnd;
      renderedIndex = renderedEnd;
    }

    if (sourceIndex < source.length || renderedIndex < rendered.length) {
      result.add(
        _changedSegment(
          source,
          rendered,
          sourceIndex,
          source.length,
          renderedIndex,
          rendered.length,
        ),
      );
    }
    return result;
  }

  /// כמה מהאותיות שלפני התוספת [renderedAt] עד [renderedEnd] הן שלה: אותן
  /// אותיות כתובות גם בסופה, והתוספת אינה מתחילה באמצע מילה.
  int _lettersOfInsertion(
    _GraphemeText source,
    _GraphemeText rendered,
    PluginTextSourceMapSegment run,
    int sourceAt,
    int renderedAt,
    int renderedEnd,
  ) {
    bool startsWord(int back) =>
        sourceAt == back || source.values[sourceAt - back - 1].trim().isEmpty;
    final length = sourceAt - run.sourceStart.grapheme;
    if (run.renderedEnd.grapheme - run.renderedStart.grapheme != length) {
      return 0;
    }
    for (var back = 0; back <= length; back++) {
      if (startsWord(back)) return back;
      if (back == length ||
          rendered.keys[renderedAt - back - 1] !=
              rendered.keys[renderedEnd - back - 1]) {
        return 0;
      }
    }
    return 0;
  }

  /// מאתר את נקודת ההיסנכרון הטובה ביותר: העלות היא המרחק פחות אורך הרצף
  /// הרצוף שנמשך ממנה.
  ///
  /// לפי המרחק בלבד, גרפמה בודדת שמזדמנת קרוב (רווח, אות שכיחה) מנצחת התאמה
  /// אמיתית ורצופה, וההיסנכרון השגוי מזיז את כל המיפוי שאחריו.
  (int, int)? _findResync(
    _GraphemeText source,
    _GraphemeText rendered,
    int sourceStart,
    int renderedStart,
  ) {
    final sourceSpan =
        (sourceStart + _resyncWindow).clamp(0, source.length).toInt() -
        sourceStart;
    final renderedSpan =
        (renderedStart + _resyncWindow).clamp(0, rendered.length).toInt() -
        renderedStart;
    if (sourceSpan <= 0 || renderedSpan <= 0) return null;

    (int, int)? best;
    var bestScore = 1 << 30;
    // איטרציה באלכסונים = מרחק עולה, ולכן אלכסון שאף רצף מלא בו לא יוכל
    // לשפר את התוצאה מסיים את החיפוש.
    for (
      var distance = 0;
      distance <= sourceSpan + renderedSpan - 2;
      distance++
    ) {
      if (distance - _maxResyncRunProbe > bestScore) break;
      final lowest = distance - renderedSpan + 1;
      final from = lowest < 0 ? 0 : lowest;
      final to = distance < sourceSpan - 1 ? distance : sourceSpan - 1;
      for (var sourceOffset = from; sourceOffset <= to; sourceOffset++) {
        final sourceIndex = sourceStart + sourceOffset;
        final renderedIndex = renderedStart + distance - sourceOffset;
        if (source.keys[sourceIndex] != rendered.keys[renderedIndex]) {
          continue;
        }
        final score =
            distance - _runLength(source, rendered, sourceIndex, renderedIndex);
        if (score < bestScore) {
          best = (sourceIndex, renderedIndex);
          bestScore = score;
        }
      }
    }
    // רצף קצר בתוך החלון יכול להיות צירוף מקרים, והתוספת או ההשמטה ארוכה ממנו.
    if (best != null &&
        _runLength(source, rendered, best.$1, best.$2) >= _maxResyncRunProbe) {
      return best;
    }
    return _resyncAfterLongChange(
          source,
          rendered,
          sourceStart,
          renderedStart,
        ) ??
        best;
  }

  /// נקודת ההיסנכרון אחרי תוספת או השמטה ארוכות: המשך הצד האחד כתוב ברצף בצד
  /// השני.
  (int, int)? _resyncAfterLongChange(
    _GraphemeText source,
    _GraphemeText rendered,
    int sourceStart,
    int renderedStart,
  ) {
    final added = rendered.firstLongRun(source, sourceStart, renderedStart);
    if (added != null) return (sourceStart, added);
    final removed = source.firstLongRun(rendered, renderedStart, sourceStart);
    return removed == null ? null : (removed, renderedStart);
  }

  int _runLength(
    _GraphemeText source,
    _GraphemeText rendered,
    int sourceIndex,
    int renderedIndex,
  ) {
    var run = 0;
    while (run < _maxResyncRunProbe &&
        sourceIndex + run < source.length &&
        renderedIndex + run < rendered.length &&
        source.keys[sourceIndex + run] == rendered.keys[renderedIndex + run]) {
      run++;
    }
    return run;
  }

  PluginTextSourceMapSegment _changedSegment(
    _GraphemeText source,
    _GraphemeText rendered,
    int sourceStart,
    int sourceEnd,
    int renderedStart,
    int renderedEnd,
  ) {
    final kind = sourceStart == sourceEnd
        ? PluginTextSourceMapKind.inserted
        : renderedStart == renderedEnd
        ? PluginTextSourceMapKind.hidden
        : PluginTextSourceMapKind.substitution;
    return _segment(
      source,
      rendered,
      sourceStart,
      sourceEnd,
      renderedStart,
      renderedEnd,
      kind,
    );
  }

  PluginTextSourceMapSegment _segment(
    _GraphemeText source,
    _GraphemeText rendered,
    int sourceStart,
    int sourceEnd,
    int renderedStart,
    int renderedEnd,
    PluginTextSourceMapKind kind,
  ) {
    return PluginTextSourceMapSegment(
      sourceStart: source.offsetAt(sourceStart),
      sourceEnd: source.offsetAt(sourceEnd),
      renderedStart: rendered.offsetAt(renderedStart),
      renderedEnd: rendered.offsetAt(renderedEnd),
      kind: kind,
    );
  }

  String _hash(String value) => sha256.convert(utf8.encode(value)).toString();
}

class _MapCacheKey {
  final String bookId;
  final int sectionIndex;
  final String rawText;
  final String processedHtml;
  final HolyNameProjection? holyNames;

  const _MapCacheKey(
    this.bookId,
    this.sectionIndex,
    this.rawText,
    this.processedHtml,
    this.holyNames,
  );

  int get chars =>
      rawText.length + processedHtml.length + (holyNames?.html.length ?? 0);

  @override
  bool operator ==(Object other) =>
      other is _MapCacheKey &&
      other.sectionIndex == sectionIndex &&
      other.bookId == bookId &&
      other.rawText == rawText &&
      other.processedHtml == processedHtml &&
      other.holyNames == holyNames;

  @override
  int get hashCode =>
      Object.hash(bookId, sectionIndex, rawText, processedHtml, holyNames);
}

class _GraphemeText {
  final List<String> values;

  /// כל grapheme בלי ניקוד וטעמים — מפתח היישור בין המקור לתצוגה. מחושב רק
  /// כשהמקור והתצוגה שונים.
  late final List<String> keys = [for (final value in values) _bare(value)];
  final List<PluginTextOffset> boundaries;

  _GraphemeText(String text)
    : values = text.characters.toList(growable: false),
      boundaries = _buildBoundaries(text);

  int get length => values.length;

  /// מספר הגרפמות הרצופות הנדרשות כדי לזהות שינוי ארוך.
  static const int _longChangeProbe = 12;

  // נבנה רק בחיפוש אחר שינוי ארוך. חיפושים נוספים באותה שורה אינם סורקים
  // שוב את כל הטקסט שאחרי ההבדל.
  late final Map<String, List<int>> _longRuns = () {
    final runs = <String, List<int>>{};
    for (var i = 0; i + _longChangeProbe <= length; i++) {
      (runs[_longRunKey(i)] ??= []).add(i);
    }
    return runs;
  }();

  String _longRunKey(int start) {
    final key = StringBuffer();
    for (var i = start; i < start + _longChangeProbe; i++) {
      final grapheme = keys[i];
      key.write(grapheme.length);
      key.write(':');
      key.write(grapheme);
    }
    return key.toString();
  }

  int _longRunSearches = 0;

  int? firstLongRun(_GraphemeText probe, int at, int from) {
    if (at + _longChangeProbe > probe.length ||
        from + _longChangeProbe > length) {
      return null;
    }
    // שינוי בודד לא מצדיק בניית אינדקס. רק החיפוש הראשון בכל טקסט סורק.
    if (_longRunSearches++ == 0) {
      for (var start = from; start + _longChangeProbe <= length; start++) {
        var run = 0;
        while (run < _longChangeProbe &&
            keys[start + run] == probe.keys[at + run]) {
          run++;
        }
        if (run == _longChangeProbe) return start;
      }
      return null;
    }
    final positions = _longRuns[probe._longRunKey(at)];
    if (positions == null) return null;
    var low = 0;
    var high = positions.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (positions[mid] < from) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low < positions.length ? positions[low] : null;
  }

  /// בלי הסימנים שנצמדים לאות (כמו `removeAttachedMarks`); מקף, פסק וסוף
  /// פסוק הם תווים בפני עצמם, ונשארים במפתח. נקרא לכל grapheme בכל בניית
  /// מפה, ולכן בלי RegExp ובלי העתקה כשאין סימן.
  static String _bare(String grapheme) {
    if (grapheme.length < 2) return grapheme;
    var marks = 0;
    for (var i = 0; i < grapheme.length; i++) {
      if (_isAttachedMark(grapheme.codeUnitAt(i))) marks++;
    }
    if (marks == 0 || marks == grapheme.length) return grapheme;
    return String.fromCharCodes([
      for (final unit in grapheme.codeUnits)
        if (!_isAttachedMark(unit)) unit,
    ]);
  }

  static bool _isAttachedMark(int c) =>
      c >= 0x0591 &&
      c <= 0x05C7 &&
      c != 0x05BE &&
      c != 0x05C0 &&
      c != 0x05C3 &&
      c != 0x05C6;

  PluginTextOffset offsetAt(int index) => boundaries[index];

  /// הגרפמה שמתחילה בהיסט UTF-16 [utf16]; null כשההיסט באמצע גרפמה.
  int? graphemeAtUtf16(int utf16) {
    var low = 0;
    var high = boundaries.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (boundaries[mid].utf16 < utf16) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low < boundaries.length && boundaries[low].utf16 == utf16
        ? low
        : null;
  }

  static List<PluginTextOffset> _buildBoundaries(String text) {
    final result = <PluginTextOffset>[
      const PluginTextOffset(grapheme: 0, codePoint: 0, utf16: 0),
    ];
    var grapheme = 0;
    var codePoint = 0;
    var utf16 = 0;
    for (final cluster in text.characters) {
      grapheme++;
      codePoint += cluster.runes.length;
      utf16 += cluster.length;
      result.add(
        PluginTextOffset(
          grapheme: grapheme,
          codePoint: codePoint,
          utf16: utf16,
        ),
      );
    }
    return result;
  }
}
