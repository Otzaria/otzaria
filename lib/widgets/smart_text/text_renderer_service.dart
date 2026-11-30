import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:otzaria/core/diagnostics/smart_text_render_stats.dart';
import 'package:otzaria/search/models/source_bold_text.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart'
    show HighlightRange;
import 'package:otzaria/divine_names/utils/divine_name_markers.dart';
import 'package:otzaria/text_book/utils/inline_notes_utils.dart' as notes;
import 'package:otzaria/utils/text/numeral_formats.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/widgets/smart_text/raised_markers.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';

/// שירות מרכזי לעיבוד טקסט
///
/// מחלקה זו מרכזת את כל הלוגיקה של עיבוד טקסט לפני הצגתו,
/// כולל הסרת ניקוד, טעמים, החלפת שמות קדושים, והדגשת חיפוש.
class TextRendererService {
  /// מעבד טקסט לפי הגדרות הרינדור
  ///
  /// [rawText] - הטקסט המקורי
  /// [settings] - הגדרות הרינדור
  ///
  /// מחזיר את הטקסט המעובד כ-HTML מוכן להצגה
  ///
  /// התוצאה ממוזגת ב-LRU לפי (טקסט, הגדרות): שרשרת ה-regex רצה מחדש לכל
  /// קטע נראה בכל build (גלילה = עשרות קריאות לפריים) — המטמון מנטרל את זה.
  static String processText(String rawText, RenderSettings settings) {
    // כשיש חיפוש, מפתח המטמון נושא את גרסת תבנית ההדגשה — כך שכשתבנית
    // מבוססת-אינדקס חדשה מגיעה (אחרי הרינדור עם ה-fallback), הקריאה הבאה
    // מחשבת מחדש במקום להגיש הדגשה ישנה.
    final revision = settings.searchText.isEmpty
        ? 0
        : utils.highlightPatternRevision.value;
    final key = _RenderCacheKey(
      rawText,
      _processingOnlySettings(settings),
      revision,
    );
    final cached = _renderCache.remove(key);
    if (cached != null) {
      _renderCache[key] = cached;
      SmartTextRenderStats.processTextHit();
      return cached;
    }

    final start = SmartTextRenderStats.startMicros();
    final result = _processTextUncached(rawText, settings);
    SmartTextRenderStats.processTextMiss(start);

    _renderCache[key] = result;
    _renderCacheChars +=
        rawText.length + result.length + _retainedSourceLength(settings);
    while (_renderCacheChars > _renderCacheMaxChars &&
        _renderCache.length > 1) {
      final oldestKey = _renderCache.keys.first;
      final oldestValue = _renderCache.remove(oldestKey)!;
      _renderCacheChars -=
          oldestKey.text.length +
          oldestValue.length +
          _retainedSourceLength(oldestKey.settings);
    }

    return result;
  }

  static int _retainedSourceLength(RenderSettings settings) =>
      (settings.sourceHighlight?.retainedTextLength ?? 0) +
      (settings.sourceBoldLine?.source.length ?? 0) +
      (settings.previousSourceBoldLine?.source.length ?? 0) +
      (settings.nextSourceBoldLine?.source.length ?? 0);

  /// שלבי העיבוד שלפני הדגשת החיפוש — גם לשורה סמוכה שהדגשה עוברת אליה.
  static String _beforeHighlight(
    String rawText,
    RenderSettings settings, {
    List<int>? sourceOffsets,
  }) {
    String processed = rawText;

    // 0b. הסרת גוף הערות inline (<i class="footnote">...</i>) - מוצגות כמפרש בצד.
    processed = notes.stripInlineNotes(processed, sourceOffsets: sourceOffsets);

    // 1+2. טעמים וניקוד — בנפרד, כדי ש"בלי ניקוד, עם טעמים" יהיה אפשרי.
    processed = utils.removeMarks(
      processed,
      nikud: settings.removeNikud,
      teamim: settings.removeTeamim,
      sourceOffsets: sourceOffsets,
    );

    // 2b. הסרת סימני פיסוק (אם נדרש)
    if (settings.removePunctuation) {
      processed = utils.removePunctuation(
        processed,
        sourceOffsets: sourceOffsets,
      );
    }

    return processed;
  }

  static String _processTextUncached(String rawText, RenderSettings settings) {
    final prepared = _prepareSearchLine(
      rawText,
      settings,
      settings.sourceBoldLine,
    );
    String processed = prepared.text;
    final unhighlighted = processed;

    // 3. הדגשת טקסט חיפוש (אם יש) — לפני החלפת שם הוי"ה: תבנית ההדגשה
    // מכירה את הכתיב שבשאילתה, ואחרי ההחלפה "יהוה" כבר לא נמצא בטקסט.
    if (settings.searchText.isNotEmpty) {
      processed = _highlight(
        processed,
        settings,
        sourceBoldRanges: prepared.ranges,
      );
    }

    // ההדגשה זקוקה ל-sup/sub המקוריים כדי לזהות גבולות מילים ואות תלויה.
    processed = _fixSubscripts(_fixFootnoteMarkers(processed, unhighlighted));

    // 4. סמני השמות שבמסד — אחרי ההדגשה (כמו שם הוי"ה) ולפני ה-regex, כדי
    // ששם שכבר הוחלף בסמן לא יוחלף שוב.
    if (processed.contains(kDivineNameMarkerPrefix)) {
      processed = resolveDivineNameMarkers(
        processed,
        substituteOtherNames: settings.substituteDivineNames,
        holyNameStyle: settings.replaceHolyNames
            ? settings.holyNameStyle
            : null,
      );
    }

    // 4a. החלפת שם הוי"ה בכל מקום (אם נדרש)
    if (settings.replaceHolyNames) {
      processed = utils.replaceHolyNames(
        processed,
        style: settings.holyNameStyle,
      );
    }

    // 5. עיצוב סוגריים (אם נדרש)
    if (settings.formatParentheses) {
      processed = utils.formatTextWithParentheses(processed);
    }

    return settings.sourceHighlight?.apply(processed) ?? processed;
  }

  static ({String text, List<HighlightRange>? ranges}) _prepareSearchLine(
    String rawText,
    RenderSettings settings,
    SourceBoldLine? source,
  ) {
    final offsets = settings.matchPolicy.boldOnly && source != null
        ? List<int>.generate(rawText.length, (index) => index)
        : null;
    final text = _beforeHighlight(rawText, settings, sourceOffsets: offsets);
    return (
      text: text,
      ranges: offsets == null
          ? null
          : mapSourceBoldRanges(source!.projectToHtml(rawText), offsets),
    );
  }

  static String _highlight(
    String processed,
    RenderSettings settings, {
    List<HighlightRange>? sourceBoldRanges,
    void Function(int start, int end, String style)? visit,
  }) {
    final previous = settings.previousLineText == null
        ? null
        : _prepareSearchLine(
            settings.previousLineText!,
            settings,
            settings.previousSourceBoldLine,
          );
    final next = settings.nextLineText == null
        ? null
        : _prepareSearchLine(
            settings.nextLineText!,
            settings,
            settings.nextSourceBoldLine,
          );
    return utils.highLight(
      processed,
      settings.searchText,
      currentIndex: settings.currentSearchIndex,
      searchOptions: settings.searchOptions,
      alternativeWords: settings.alternativeWords,
      spacingValues: settings.spacingValues,
      isFuzzy: settings.isFuzzySearch,
      searchDistance: settings.searchDistance,
      matchPolicy: settings.matchPolicy,
      sourceBoldRanges: sourceBoldRanges,
      isSearchResultLine: settings.isSearchResultLine,
      yellowBackground: settings.highlightYellowBackground,
      partialWordMatch: settings.partialWordHighlight,
      punctuationHidden: settings.removePunctuation,
      previousLine: previous?.text,
      nextLine: next?.text,
      previousSourceBoldRanges: previous?.ranges,
      nextSourceBoldRanges: next?.ranges,
      visit: visit,
    );
  }

  /// מוסר את טווחי ההדגשה של הקורא בהיסטי ה-HTML המקורי, לפני החלפת שמות.
  static void visitSearchHighlights(
    String rawText,
    RenderSettings settings,
    void Function(Iterable<int> offsets, String style) visit,
  ) {
    if (settings.searchText.isEmpty || rawText.isEmpty) return;
    final offsets = List<int>.generate(rawText.length, (index) => index);
    final processed = _beforeHighlight(
      rawText,
      settings,
      sourceOffsets: offsets,
    );
    _highlight(
      processed,
      settings,
      sourceBoldRanges:
          settings.matchPolicy.boldOnly && settings.sourceBoldLine != null
          ? mapSourceBoldRanges(
              settings.sourceBoldLine!.projectToHtml(rawText),
              offsets,
            )
          : null,
      visit: (start, end, style) {
        visit(offsets.getRange(start, end), style);
      },
    );
  }

  /// מכין סימוני עילית ותחתית לציור המשותף; [unhighlighted] מכיל אותן תגיות
  /// sup באותו סדר, לפני הוספת סימוני הדגשה בלבד.
  static String prepareInlineMarkers(String html, {String? unhighlighted}) {
    final source = unhighlighted ?? html;
    if (!identical(html, source) &&
        _supRegex.allMatches(html).length !=
            _supRegex.allMatches(source).length) {
      throw ArgumentError.value(
        unhighlighted,
        'unhighlighted',
        'Superscript mismatch',
      );
    }
    return _fixSubscripts(_fixFootnoteMarkers(html, source));
  }

  // הקומפילציה משותפת לכל השורות כדי להימנע מהקצאה לכל סימון.
  static final RegExp _supRegex = RegExp(
    r'<sup(\s[^>]*)?>(.*?)</sup>',
    caseSensitive: false,
    dotAll: true,
  );
  static final RegExp _htmlTagRegex = RegExp(r'<[^>]+>');
  static final RegExp _footnoteMarkerClassRegex = RegExp(
    r'\bclass\s*=\s*"[^"]*\bfootnote-marker\b[^"]*"',
    caseSensitive: false,
  );
  // בלי attributes, או style פשוט בלבד — עיצוב שהציור המורם נושא.
  static final RegExp _plainSupAttrsRegex = RegExp(
    '^\\s*(?:style\\s*=\\s*"($kRaisedSupStylePattern)\\s*")?\\s*\$',
    caseSensitive: false,
  );
  static final RegExp _ownColorRegex = RegExp(
    r'(?:^|;)\s*color\s*:\s*(?!(?:currentcolor|inherit|unset|revert(?:-layer)?)\b)\S',
    caseSensitive: false,
  );
  static final RegExp _isolateStartRegex = RegExp(r'[\u2066\u2067\u2068]');
  static final RegExp _rtlCharRegex = RegExp(r'[\u0590-\u08FF]');

  /// sup פשוט מצויר כטקסט מורם כדי למנוע היפוך WidgetSpan ב-RTL.
  /// sup עם עיצוב פנימי נשאר HTML כדי לשמר את העיצוב.
  static String _fixFootnoteMarkers(String text, String unhighlighted) {
    // hasMatch מכבד גם SUP ומונע הקצאה בשורה ללא sup.
    if (!_supRegex.hasMatch(text)) return text;

    final originalTags = identical(text, unhighlighted)
        ? null
        : _supRegex.allMatches(unhighlighted).iterator;
    Set<int?>? rootSupOffsets;
    return text.replaceAllMapped(_supRegex, (match) {
      originalTags?.moveNext();
      final originalInner = originalTags == null
          ? match[2]!
          : originalTags.current[2]!;
      final attrs = match[1] ?? '';
      final innerHtml = match[2] ?? '';
      final innerText = innerHtml.replaceAll(_htmlTagRegex, '');
      if (innerText.trim().isEmpty) {
        return '';
      }

      final wrappedInner = _wrapWithBidiIsolate(innerHtml);
      final isFootnoteMarker = _footnoteMarkerClassRegex.hasMatch(attrs);
      // סמן שם אינו עיצוב — אחרת הוא לבדו מעביר את ה-sup לנתיב ה-HTML.
      final styledInner = originalInner.contains(kDivineNameMarkerPrefix)
          ? resolveDivineNameMarkers(originalInner, substituteOtherNames: false)
          : originalInner;

      // sup סמנטי או עם תוכן מקונן נשאר בנתיב ה-HTML כדי לא לאבד attributes
      // וסגנונות שהציור המורם אינו יכול לשחזר מ-TextStyle הבסיסי בלבד.
      final plainAttrs = _plainSupAttrsRegex.firstMatch(attrs);
      if (!isFootnoteMarker &&
          (plainAttrs == null || _htmlTagRegex.hasMatch(styledInner))) {
        return '<sup$attrs>$wrappedInner</sup>';
      }

      // מרקר הערה מסומן — 0.75em ונטוי.
      if (isFootnoteMarker) {
        return '<span class="$kFootnoteMarkerClass">$wrappedInner</span>';
      }

      final style = plainAttrs?[1];
      if (style != null && !_ownColorRegex.hasMatch(style)) {
        // הציור המורם יורש גודל ומשקל מהגליף אך לא את צבע האבות; בלי צבע משלו
        // sup מקונן נשאר במסלול הקיים.
        final offsets = rootSupOffsets ??= html_parser
            .parseFragment(unhighlighted, generateSpans: true)
            .children
            .where((element) => element.localName == 'sup')
            .map((element) => element.sourceSpan?.start.offset)
            .toSet();
        if (!offsets.contains(
          originalTags?.current.start ?? match.start,
        )) {
          return '<sup$attrs>$wrappedInner</sup>';
        }
      }

      // span טקסט שומר את סדר הסימונים ב-RTL בלי WidgetSpan.
      // העיצוב עוטף את הגליף השקוף כדי לא לדרוס את צבעו.
      final marker = '<span class="$kRaisedSupClass">$wrappedInner</span>';
      return style == null ? marker : '<span style="$style">$marker</span>';
    });
  }

  static final RegExp _subRegex = RegExp(
    r'<sub(\s[^>]*)?>(.*?)</sub>',
    caseSensitive: false,
    dotAll: true,
  );

  /// sub מספרי הופך לגליפים תחתיים נבחרים; תוכן אחר נשאר span מוקטן.
  static String _fixSubscripts(String text) {
    if (!_subRegex.hasMatch(text)) return text;

    return text.replaceAllMapped(_subRegex, (match) {
      final innerHtml = match[2] ?? '';
      final innerText = innerHtml.replaceAll(_htmlTagRegex, '');
      if (innerText.trim().isEmpty) {
        return '';
      }

      final trimmedInner = innerText.trim();
      if (_digitsOnlyRegex.hasMatch(trimmedInner)) {
        final subscript = innerHtml.trim().replaceAllMapped(
          _subscriptTextTokens,
          (m) => subscriptDigits[m[0]] ?? m[0]!,
        );
        return _wrapWithBidiIsolate(subscript);
      }

      return '<span class="subscript-text">${_wrapWithBidiIsolate(innerHtml)}</span>';
    });
  }

  static final RegExp _subscriptTextTokens = RegExp(r'<[^>]*>|[0-9]');

  static final RegExp _digitsOnlyRegex = RegExp(r'^[0-9]+$');

  static String _wrapWithBidiIsolate(String innerHtml) {
    if (innerHtml.isEmpty) return innerHtml;

    // Skip if already wrapped with isolate marks.
    if (_isolateStartRegex.hasMatch(innerHtml) ||
        innerHtml.contains('\u2069')) {
      return innerHtml;
    }

    final stripped = innerHtml.replaceAll(_htmlTagRegex, '');
    if (stripped.isEmpty) return innerHtml;

    final hasRtl = _rtlCharRegex.hasMatch(stripped);
    final isolateStart = hasRtl ? '\u2067' /* RLI */ : '\u2066' /* LRI */;
    const isolateEnd = '\u2069'; // PDI

    return '$isolateStart$innerHtml$isolateEnd';
  }

  /// עוטף טקסט ב-div עם כיווניות RTL ו-justify
  static String wrapWithRtlDiv(String text, {bool justifyText = true}) {
    final textAlign = justifyText ? 'justify' : 'right';
    return '<div style="text-align: $textAlign; direction: rtl;">$text</div>';
  }

  /// הגדרות שמשפיעות על טווחי החיפוש, לשימוש במטמון של [visitSearchHighlights].
  static RenderSettings searchHighlightSettings(RenderSettings settings) =>
      _processingOnlySettings(settings, includePostProcessing: false);

  /// מנרמל את ההגדרות לשדות שבאמת משפיעים על [processText] (שדות עיצוב כמו
  /// גופן/יישור נשארים בברירת מחדל) — אחרת שינוי גודל גופן מרוקן את המטמון.
  /// חובה לעדכן כאן כל שדה חדש ש-processText יתחיל להשתמש בו.
  static RenderSettings _processingOnlySettings(
    RenderSettings settings, {
    bool includePostProcessing = true,
  }) {
    const defaults = RenderSettings();
    final search = settings.searchText.isEmpty ? defaults : settings;
    final replaceHolyNames = includePostProcessing && settings.replaceHolyNames;
    return RenderSettings(
      removeNikud: settings.removeNikud,
      removePunctuation: settings.removePunctuation,
      removeTeamim: settings.removeTeamim,
      replaceHolyNames: replaceHolyNames,
      holyNameStyle: replaceHolyNames
          ? settings.holyNameStyle
          : defaults.holyNameStyle,
      substituteDivineNames:
          includePostProcessing && settings.substituteDivineNames,
      searchText: search.searchText,
      sourceHighlight: includePostProcessing ? settings.sourceHighlight : null,
      currentSearchIndex: search.currentSearchIndex,
      searchOptions: search.searchOptions,
      alternativeWords: search.alternativeWords,
      spacingValues: search.spacingValues,
      isFuzzySearch: search.isFuzzySearch,
      searchDistance: search.searchDistance,
      matchPolicy: search.matchPolicy,
      sourceBoldLine: search.sourceBoldLine,
      previousSourceBoldLine: search.previousSourceBoldLine,
      nextSourceBoldLine: search.nextSourceBoldLine,
      isSearchResultLine: search.isSearchResultLine,
      formatParentheses: includePostProcessing && settings.formatParentheses,
      highlightYellowBackground: search.highlightYellowBackground,
      partialWordHighlight: search.partialWordHighlight,
      previousLineText: search.previousLineText,
      nextLineText: search.nextLineText,
    );
  }

  // המטמון של processText, חסום לפי סך תווים.
  static final LinkedHashMap<_RenderCacheKey, String> _renderCache =
      LinkedHashMap<_RenderCacheKey, String>();
  static int _renderCacheChars = 0;
  static const int _renderCacheMaxChars = 4 * 1024 * 1024;

  /// מעבד ועוטף טקסט בפעולה אחת
  ///
  /// זהו ה-entry point העיקרי לשימוש - מקבל טקסט גולמי והגדרות,
  /// ומחזיר HTML מוכן להצגה ב-HtmlWidget
  static String render(String rawText, RenderSettings settings) {
    final processed = processText(rawText, settings);
    return wrapWithRtlDiv(processed, justifyText: settings.justifyText);
  }

  @visibleForTesting
  static void clearRenderCacheForTesting() {
    _renderCache.clear();
    _renderCacheChars = 0;
  }

  /// ספירת התאמות חיפוש בטקסט
  ///
  /// [text] - הטקסט לחיפוש בו
  /// [searchQuery] - מחרוזת החיפוש
  /// [partialWordMatch] - חייב לשקף את `RenderSettings.partialWordHighlight`
  /// של אותו תוכן, אחרת המונה סוטה ממספר ההדגשות בפועל.
  ///
  /// מחזיר את מספר ההתאמות שנמצאו
  static int countSearchMatches(
    String text,
    String searchQuery, {
    bool partialWordMatch = false,
    bool punctuationHidden = false,
  }) {
    return utils.countMatches(
      text,
      searchQuery,
      partialWordMatch: partialWordMatch,
      punctuationHidden: punctuationHidden,
    );
  }

  /// הסרת תגי HTML מטקסט
  static String stripHtml(String text) {
    return utils.stripHtmlIfNeeded(text);
  }
}

class _RenderCacheKey {
  final String text;
  final RenderSettings settings;
  final int revision;

  @override
  final int hashCode;

  _RenderCacheKey(this.text, this.settings, this.revision)
    : hashCode = Object.hash(text, settings, revision);

  @override
  bool operator ==(Object other) =>
      other is _RenderCacheKey &&
      hashCode == other.hashCode &&
      text == other.text &&
      revision == other.revision &&
      settings == other.settings;
}
