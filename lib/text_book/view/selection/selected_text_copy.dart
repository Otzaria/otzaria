import 'package:flutter/foundation.dart';
import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/book_common/utils/link_anchor_markers.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/book_protection/utils/copy_guard.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/divine_names/utils/divine_name_markers.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/utils/inline_notes_utils.dart';
import 'package:otzaria/text_book/utils/inline_section_markers.dart'
    show withTurSeifSpaces;
import 'package:otzaria/text_book/utils/numbered_note_markers.dart';
import 'package:otzaria/text_book/utils/reader_paragraph_copy.dart'
    show withCopiedAnchorMarkerSpaces;
import 'package:otzaria/utils/file/page_map_builder.dart';
import 'package:otzaria/utils/text/copy_utils.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/utils/book_link_builder.dart';
import 'package:otzaria/utils/text/html_slice.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show stripHtmlIfNeeded;
import 'package:otzaria/widgets/smart_text/render_settings.dart';

final _bidiIsolates = RegExp(r'[\u2066-\u2069]');

String _selectionSourceLine(
  String rawLine,
  int index, {
  DivineNameSpans? divineNames,
  required BookNotes bookNotes,
  TextBook? sourceBook,
  List<Link>? links,
  Set<String>? shownCommentators,
  bool anchorRangesOnly = false,
  required bool hideNoteMarkers,
  required bool keepNoteMarkers,
}) {
  var line = divineNames == null
      ? rawLine
      : injectDivineNameMarkers(rawLine, divineNames, index);
  final rangesOnly = anchorRangesOnly || hideNoteMarkers;
  // שורת המקור חייבת לכלול את אותם ציונים שהופיעו בבחירה.
  final anchored = links
      ?.where(
        (link) => rangesOnly
            ? link.anchorStart != null
            : isBodyAnchorLink(link, shownCommentators),
      )
      .toList();
  if (anchored != null && anchored.isNotEmpty) {
    line = injectLinkAnchorMarkers(
      rawLine: line,
      sourceRawLine: rawLine,
      anchorLinks: anchored,
      styleIndexByCommentator: rangesOnly
          ? const {}
          : anchorStyleIndexByCommentator(anchored),
      rangesOnly: rangesOnly,
      baseTitle: sourceBook?.title,
      notes: bookNotes.notesAt(index),
      rangeHref: (link) => switch (link.targetBookId) {
        final id? => buildSectionLink(
          id,
          link.index2 - 1,
          source: link.targetSource,
        ),
        null => null,
      },
    );
    if (!rangesOnly) line = withCopiedAnchorMarkerSpaces(line);
  }
  // החלפת שם עשויה לשנות את אורך הטקסט שעליו מבוססים אופסטי העוגנים.
  if (divineNames != null && !divineNames.isEmpty) {
    line = resolveDivineNameMarkers(line, substituteOtherNames: true);
  }
  if (!hideNoteMarkers) return line;
  final withoutNoteBodies = stripInlineNotes(
    decorateNoteMarkers(
      line,
      lineIndex: index,
      dbNotes: bookNotes,
      chavrutaBerakhot: hasChavrutaPlainNoteMarkers(sourceBook),
      sourceLine: rawLine,
    ),
  );
  return keepNoteMarkers
      ? withoutNoteBodies
      : removeFootnoteMarkers(withoutNoteBodies);
}

/// בוחר את תוכן ה-HTML המתאים ביותר לטקסט שנבחר: השורה המקורית כשהיא
/// נבחרה במלואה, אחרת חיתוך שלה לטווח הבחירה — כדי שגם בחירה חלקית
/// תישמר מעוצבת. נופל לטקסט פשוט רק כשהבחירה אינה נמצאת בשורה.
/// [selectionLineStart] ו־[selectionLineEnd] הם גבולות המקור שזוהו בקורא,
/// כולל שורות הקצה. בהיעדרם החיתוך מוגבל לשורה [selectedIndex].
/// [divineNames] — מופעי השמות של [sourceContent] כשהם מוצגים מוחלפים, כדי
/// שהשורה תושווה לבחירה כפי שהיא על המסך.
/// [linksByLine] — קישורי הספר לפי שורה (1-based): ציטוט מעוגן (למשל של
/// הלינקר) נכתב ב-HTML כקישור ישיר ליעדו, כמו שהוא לחיץ בקורא (issue #5290).
/// [shownCommentators] — המפרשים שאותיותיהם מוצגות בגוף (ראו
/// [isBodyAnchorLink]).
/// [anchorRangesOnly] — בחירה ממקור שאינו כולל את ציוני הגוף, כמו צורת הדף הקבועה.
String resolveHtmlTextForSelection({
  required String plainText,
  required int? selectedIndex,
  required List<String> sourceContent,
  int? selectionLineStart,
  int? selectionLineEnd,
  DivineNameSpans? divineNames,
  BookNotes bookNotes = BookNotes.empty,
  TextBook? sourceBook,
  bool hideNoteMarkers = false,
  String? textWithNoteMarkers,
  Map<int, List<Link>>? linksByLine,
  Set<String>? shownCommentators,
  bool anchorRangesOnly = false,
  Set<int> omittedLines = const {},
}) {
  String normalize(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

  String slice(
    String text, {
    bool keepNoteMarkers = false,
    bool preferLiteral = false,
  }) {
    String sourceLine(int index) => _selectionSourceLine(
      sourceContent[index],
      index,
      divineNames: divineNames,
      bookNotes: bookNotes,
      sourceBook: sourceBook,
      links: linksByLine?[index + 1],
      shownCommentators: shownCommentators,
      anchorRangesOnly: anchorRangesOnly,
      hideNoteMarkers: hideNoteMarkers,
      keepNoteMarkers: keepNoteMarkers,
    );

    var index = selectedIndex;
    if (selectionLineStart != null || selectionLineEnd != null) {
      if (selectionLineStart == null ||
          selectionLineEnd == null ||
          selectionLineStart < 0 ||
          selectionLineEnd < selectionLineStart ||
          selectionLineEnd >= sourceContent.length) {
        return text;
      }
      if (selectionLineStart < selectionLineEnd) {
        return sliceHtmlLinesBySelection(
              lines: [
                for (var i = selectionLineStart; i <= selectionLineEnd; i++)
                  if (!omittedLines.contains(i)) sourceLine(i),
              ],
              selectedText: text,
            ) ??
            text;
      }
      index = selectionLineStart;
    }
    if (index == null || index < 0 || index >= sourceContent.length) {
      return text;
    }
    final originalData = sourceLine(index);
    if (normalize(text) ==
        normalize(originalData.replaceAll(RegExp(r'<[^>]*>'), ''))) {
      return originalData;
    }
    return sliceHtmlBySelection(
          html: originalData,
          selectedText: text,
          preferLiteral: preferLiteral,
        ) ??
        text;
  }

  if (hideNoteMarkers && textWithNoteMarkers != null) {
    // הבידוד הכיווני נוסף לציוני העילית ברינדור ואינו חלק משורת המקור.
    final matchText = textWithNoteMarkers.replaceAll(_bidiIsolates, '');
    // שומרים על שיוך הפיסוק הרגיל. התאמה מילולית היא גיבוי לשורה יחידה.
    for (final preferLiteral in [
      false,
      if (selectionLineStart == selectionLineEnd) true,
    ]) {
      final marked = slice(
        matchText,
        keepNoteMarkers: true,
        preferLiteral: preferLiteral,
      );
      if (marked == matchText) continue;
      final filtered = removeFootnoteMarkers(marked);
      if (filtered != marked &&
          normalize(stripHtmlIfNeeded(filtered)) == normalize(plainText)) {
        return filtered;
      }
    }
  }
  return slice(plainText);
}

/// מעתיק טקסט נבחר מספר טקסט תוך שמירה על כותרות ועיצוב.
/// [headerIndexOverride] ממפה מראה מקום בלבד; ה־HTML נחתך לפי טווח המקור.
///
/// [textBookState] הוא null בהעתקה ממשטח ללא `TextBookBloc` (חלונית ה-PDF);
/// אז [headerBookOverride] הוא מקור ספר הכותרת היחיד.
/// [removeNikud] — פעולת "העתק בלי ניקוד" (issue #851): ניקוד וטעמים
/// מוסרים מהעותק בלבד (כולל הכותרות וה-HTML), התצוגה לא משתנה.
/// [copyProfile] — פרופיל מלא ("העתק כ..." / קיצור דינמי) שמחליף את הדגלים.
/// [copyTarget] — בלי [copyProfile], ערוץ ההעתקה של היעד הזה חל על העותק.
/// [source] — הבחירה בלי ציוני המפרשים, לפרופיל שמסתיר אותם.
/// [plainTextOnly] — טקסט פשוט בלבד, בלי HTML מעוצב.
/// [protection] — הגבלת המו"ל של מקור הטקסט; ברירת המחדל היא של
/// [textBookState]. [segmentCount] — מספר שורות המקור שבבחירה, כשידוע.
Future<void> copySelectedTextForBook({
  required String plainText,
  required int? selectedIndex,
  required List<String> sourceContent,
  int? selectionLineStart,
  int? selectionLineEnd,
  required TextBookLoaded? textBookState,
  required SettingsState settingsState,
  required String fontFamily,
  required double fontSize,
  TextBook? headerBookOverride,
  List<String>? headerContentOverride,
  int? headerIndexOverride,
  bool removeNikud = false,
  TextDisplayProfile? copyProfile,
  TextTarget? copyTarget,
  SourceSelection? source,
  BookNotes? sourceBookNotes,
  bool plainTextOnly = false,
  BookProtection? protection,
  int? segmentCount,
}) async {
  if (!ensureCopyAllowed(
    protection ?? textBookState?.protection ?? BookProtection.none,
    segmentCount ?? countTextSegments(plainText),
  )) {
    return;
  }
  final copyContent = await buildSelectedTextCopy(
    plainText: plainText,
    selectedIndex: selectedIndex,
    sourceContent: sourceContent,
    selectionLineStart: selectionLineStart,
    selectionLineEnd: selectionLineEnd,
    textBookState: textBookState,
    settingsState: settingsState,
    headerBookOverride: headerBookOverride,
    headerContentOverride: headerContentOverride,
    headerIndexOverride: headerIndexOverride,
    removeNikud: removeNikud,
    copyProfile: copyProfile,
    copyTarget: copyTarget,
    source: source,
    sourceBookNotes: sourceBookNotes,
  );
  if (copyContent == null) return;
  await writeSelectedTextCopy(
    copyContent,
    fontFamily: fontFamily,
    fontSize: fontSize,
    plainTextOnly: plainTextOnly,
  );
}

/// כותב ללוח תוכן מ-[buildSelectedTextCopy].
Future<void> writeSelectedTextCopy(
  ({String plainText, String htmlText}) content, {
  required String fontFamily,
  required double fontSize,
  bool plainTextOnly = false,
}) async {
  final handler = debugSelectedTextCopyHandler;
  if (handler != null) return handler(content);
  await CopyUtils.copyStyledToClipboard(
    plainText: content.plainText,
    htmlText: content.htmlText,
    fontFamily: fontFamily,
    fontSize: fontSize,
    plainTextOnly: plainTextOnly,
  );
}

final _headingLine = RegExp(
  r'^\s*<h([1-6])(?:\s[^>]*)?>.*?</h\1\s*>',
  caseSensitive: false,
  dotAll: true,
);
final _whitespace = RegExp(r'\s+');
final _nonWhitespace = RegExp(r'\S');

/// שורות כותרת דף ("דף פח.") שבין שורות הקצה של הבחירה. הבחירה רק עברה
/// דרכן, ולכן אינן מועתקות; כותרת בשורת קצה נבחרה בכוונה ונשארת.
Set<int> _middleDafHeadingLines(List<String> lines, int? start, int? end) {
  final omitted = <int>{};
  if (start == null || end == null || start < 0 || end >= lines.length) {
    return omitted;
  }
  for (var i = start + 1; i < end; i++) {
    final line = lines[i];
    final heading = _headingLine.firstMatch(line);
    if (heading != null &&
        line.substring(heading.end).trim().isEmpty &&
        canonicalDafKey(normalizeRef(stripHtmlIfNeeded(line))) != null) {
      omitted.add(i);
    }
  }
  return omitted;
}

/// ממפה את הבחירה לשורות לפני הסרתן, כי טקסט הכותרת עשוי להופיע גם בגוף.
String? _withoutHeadingLines(
  String text,
  List<String> visibleLines,
  int firstLine,
  Set<int> omittedLines,
) {
  final ranges = locateSelectionRangesPerLine(
    selectedText: text,
    visibleLines: visibleLines,
  );
  if (ranges == null ||
      ranges.first.line != 0 ||
      ranges.last.line != visibleLines.length - 1) {
    return null;
  }
  // התאמה נוספת יכולה להתחיל בשורה הראשונה רק אם נשאר טקסט בשורת הסיום.
  if (ranges.last.end < visibleLines.last.length) {
    final first = visibleLines.first;
    final start = first
        .substring(0, ranges.first.start)
        .replaceAll(_whitespace, '')
        .length;
    final nextMatch = visibleLines
        .join()
        .replaceAll(_whitespace, '')
        .indexOf(text.replaceAll(_whitespace, ''), start + 1);
    if (nextMatch >= 0 &&
        nextMatch < first.replaceAll(_whitespace, '').length) {
      return null;
    }
  }

  final characters = _nonWhitespace.allMatches(text).toList();
  final result = StringBuffer();
  var character = 0;
  var copiedThrough = 0;
  var omittedCount = 0;
  for (final range in ranges) {
    final row = visibleLines[range.line].substring(range.start, range.end);
    final next = character + row.replaceAll(_whitespace, '').length;
    if (omittedLines.contains(firstLine + range.line)) {
      result.write(
        text.substring(copiedThrough, characters[character - 1].end),
      );
      copiedThrough = characters[next - 1].end;
      omittedCount++;
    }
    character = next;
  }
  return omittedCount == omittedLines.length
      ? (result..write(text.substring(copiedThrough))).toString()
      : null;
}

/// בבדיקות: מקבל את מה ש-[copySelectedTextForBook] היה כותב ללוח.
@visibleForTesting
void Function(({String plainText, String htmlText}) content)?
debugSelectedTextCopyHandler;

/// התוכן ש-[copySelectedTextForBook] כותב ללוח; null כשלא נשאר מה להעתיק
/// (בחירה של ציון בלבד בערוץ שמסתיר ציונים) — כדי לא לדרוס את הלוח בריק.
Future<({String plainText, String htmlText})?> buildSelectedTextCopy({
  required String plainText,
  required int? selectedIndex,
  required List<String> sourceContent,
  int? selectionLineStart,
  int? selectionLineEnd,
  required TextBookLoaded? textBookState,
  required SettingsState settingsState,
  TextBook? headerBookOverride,
  List<String>? headerContentOverride,
  int? headerIndexOverride,
  bool removeNikud = false,
  TextDisplayProfile? copyProfile,
  TextTarget? copyTarget,
  SourceSelection? source,
  BookNotes? sourceBookNotes,
}) async {
  var profile = copyProfile;
  if (profile == null && copyTarget != null && textBookState != null) {
    profile = textBookState.displayProfile(
      target: copyTarget,
      channel: TextChannel.copy,
    );
    if (removeNikud) {
      profile = profile.copyWith(
        nikud: MarkVisibility.hide,
        teamim: TeamimVisibility.hide,
      );
    }
  }
  final hideNoteMarkers = profile?.showAnchorMarkers == false;
  // רווחי תג הסעיף של הטור חוזרים לרווח רגיל רק אחרי שחזור הבחירה מהמקור:
  // SourceSelection מזהה את הבחירה לפי הטקסט המוצג, שבו הם U+00A0.
  var textWithNoteMarkers = hideNoteMarkers
      ? SourceSelection.withNotesForCopy(source, plainText)
      : null;
  if (textWithNoteMarkers != null) {
    textWithNoteMarkers = withTurSeifSpaces(textWithNoteMarkers);
  }
  if (hideNoteMarkers) {
    plainText = withTurSeifSpaces(SourceSelection.forCopy(source, plainText));
    if (plainText.trim().isEmpty) return null;
  } else {
    plainText = withTurSeifSpaces(
      SourceSelection.forCopyKeepingMarkers(source, plainText),
    );
  }

  final showsSubstitutedNames =
      textBookState != null &&
      identical(sourceContent, textBookState.content) &&
      textBookState.bodyDisplayProfile.substituteDivineNames;
  final displayProfile = copyTarget == null || hideNoteMarkers
      ? null
      : textBookState?.displayProfile(target: copyTarget);
  final isBookContent =
      copyTarget == TextTarget.body ||
      identical(sourceContent, textBookState?.content);
  final divineNames = showsSubstitutedNames ? textBookState.divineNames : null;
  final bookNotes =
      sourceBookNotes ??
      (isBookContent ? textBookState?.bookNotes : null) ??
      BookNotes.empty;
  final sourceBook = isBookContent ? textBookState?.book : headerBookOverride;
  final hideSourceNotes =
      hideNoteMarkers || displayProfile?.showAnchorMarkers == false;
  final omittedLines = _middleDafHeadingLines(
    sourceContent,
    selectionLineStart,
    selectionLineEnd,
  );
  if (omittedLines.isNotEmpty) {
    final firstLine = selectionLineStart!;
    final selectionProfile =
        displayProfile ??
        textBookState?.displayProfile(target: copyTarget ?? TextTarget.body);
    final renderSettings = selectionProfile == null
        ? const RenderSettings()
        : RenderSettings.fromProfile(selectionProfile);
    String? withoutHeadings(String text, {bool keepNoteMarkers = false}) {
      final settings = renderSettings.copyWith(
        hideNoteMarkers: hideSourceNotes && !keepNoteMarkers,
      );
      return _withoutHeadingLines(
        text,
        [
          for (var i = firstLine; i <= selectionLineEnd!; i++)
            renderSelectionLine(
              rawText: _selectionSourceLine(
                sourceContent[i],
                i,
                divineNames: divineNames,
                bookNotes: bookNotes,
                sourceBook: sourceBook,
                hideNoteMarkers: hideSourceNotes,
                keepNoteMarkers: keepNoteMarkers,
              ),
              settings: settings,
            ),
        ],
        firstLine,
        omittedLines,
      );
    }

    final filtered = withoutHeadings(plainText);
    if (filtered == null) {
      omittedLines.clear();
    } else {
      plainText = filtered;
      if (textWithNoteMarkers != null) {
        textWithNoteMarkers = withoutHeadings(
          textWithNoteMarkers.replaceAll(_bidiIsolates, ''),
          keepNoteMarkers: true,
        );
      }
    }
  }
  var htmlContentToUse = resolveHtmlTextForSelection(
    plainText: plainText,
    selectedIndex: selectedIndex,
    sourceContent: sourceContent,
    selectionLineStart: selectionLineStart,
    selectionLineEnd: selectionLineEnd,
    divineNames: divineNames,
    bookNotes: bookNotes,
    sourceBook: sourceBook,
    hideNoteMarkers: hideSourceNotes,
    textWithNoteMarkers: textWithNoteMarkers,
    linksByLine: isBookContent && textBookState?.book.versionTitle == null
        ? textBookState?.linksByLine
        : null,
    shownCommentators: textBookState?.shownCommentators,
    anchorRangesOnly:
        copyTarget == TextTarget.body &&
        textBookState?.showFixedPageView == true,
    omittedLines: omittedLines,
  );
  ({String plainText, String htmlText}) applyPreferences(
    String plain,
    String html,
  ) => CopyUtils.applyCopyPreferencesForClipboard(
    plainText: plain,
    htmlText: html,
    replaceHolyNames: settingsState.replaceHolyNames,
    holyNameStyle: settingsState.holyNameStyle,
    removeNikud: removeNikud,
    profile: profile,
  );

  var finalPlainText = plainText;
  final headerBook = headerBookOverride ?? textBookState?.book;
  var processedSeparately = false;
  if (settingsState.copyWithHeaders != 'none' && headerBook != null) {
    var bookName = CopyUtils.extractBookName(headerBook);
    final currentIndex = headerIndexOverride ?? selectedIndex ?? 0;
    final headerContent = headerContentOverride ?? sourceContent;
    var currentPath = await CopyUtils.extractCurrentPath(
      headerBook,
      currentIndex,
      bookContent: headerContent,
      isLineLoaded:
          identical(headerBook, textBookState?.book) &&
              identical(headerContent, textBookState?.content)
          ? textBookState?.isContentLineLoaded
          : null,
      tableOfContents: identical(headerBook, textBookState?.book)
          ? textBookState?.tableOfContents
          : null,
    );

    // מסננים לפני הצירוף כדי שהסרת פיסוק לא תחבר את הכותרת לגוף.
    final format = settingsState.copyHeaderFormat;
    if (profile != null &&
        profile.removePunctuation &&
        (format == 'separate_line_before' || format == 'separate_line_after')) {
      final copy = applyPreferences(plainText, htmlContentToUse);
      plainText = copy.plainText;
      htmlContentToUse = copy.htmlText;
      bookName = applyTextDisplayProfile(bookName, profile);
      currentPath = applyTextDisplayProfile(currentPath, profile);
      processedSeparately = true;
    }

    finalPlainText = CopyUtils.formatTextWithHeaders(
      originalText: plainText,
      copyWithHeaders: settingsState.copyWithHeaders,
      copyHeaderFormat: settingsState.copyHeaderFormat,
      bookName: bookName,
      currentPath: currentPath,
    );

    htmlContentToUse = CopyUtils.formatTextWithHeaders(
      originalText: htmlContentToUse,
      copyWithHeaders: settingsState.copyWithHeaders,
      copyHeaderFormat: settingsState.copyHeaderFormat,
      bookName: bookName,
      currentPath: currentPath,
    );
  }

  return processedSeparately
      ? (plainText: finalPlainText, htmlText: htmlContentToUse)
      : applyPreferences(finalPlainText, htmlContentToUse);
}
