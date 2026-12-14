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
import 'package:otzaria/text_book/utils/numbered_note_markers.dart';
import 'package:otzaria/utils/file/page_map_builder.dart';
import 'package:otzaria/utils/text/copy_utils.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/utils/book_link_builder.dart';
import 'package:otzaria/utils/text/html_slice.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show stripHtmlIfNeeded;

final _bidiIsolates = RegExp(r'[\u2066-\u2069]');

/// בוחר את תוכן ה-HTML המתאים ביותר לטקסט שנבחר: השורה המקורית כשהיא
/// נבחרה במלואה, אחרת חיתוך שלה לטווח הבחירה — כדי שגם בחירה חלקית
/// תישמר מעוצבת. נופל לטקסט פשוט רק כשהבחירה אינה נמצאת בשורה.
/// [selectionLineStart] ו־[selectionLineEnd] הם גבולות המקור שזוהו בקורא,
/// כולל שורות הקצה. בהיעדרם החיתוך מוגבל לשורה [selectedIndex].
/// [divineNames] — מופעי השמות של [sourceContent] כשהם מוצגים מוחלפים, כדי
/// שהשורה תושווה לבחירה כפי שהיא על המסך.
/// [linksByLine] — קישורי הספר לפי שורה (1-based): ציטוט מעוגן (למשל של
/// הלינקר) נכתב ב-HTML כקישור ישיר ליעדו, כמו שהוא לחיץ בקורא (issue #5290).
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
  Set<int> omittedLines = const {},
}) {
  String normalize(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

  String slice(
    String text, {
    bool keepNoteMarkers = false,
    bool preferLiteral = false,
  }) {
    String sourceLine(int index) {
      final rawLine = sourceContent[index];
      var line = rawLine;
      if (divineNames != null && !divineNames.isEmpty) {
        line = resolveDivineNameMarkers(
          injectDivineNameMarkers(line, divineNames, index),
          substituteOtherNames: true,
        );
      }
      final anchored = linksByLine?[index + 1]
          ?.where((link) => link.anchorStart != null)
          .toList();
      if (anchored != null && anchored.isNotEmpty) {
        line = injectLinkAnchorMarkers(
          rawLine: line,
          sourceRawLine: rawLine,
          anchorLinks: anchored,
          styleIndexByCommentator: const {},
          rangesOnly: true,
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
  final handler = debugSelectedTextCopyHandler;
  if (handler != null) return handler(copyContent);

  await CopyUtils.copyStyledToClipboard(
    plainText: copyContent.plainText,
    htmlText: copyContent.htmlText,
    fontFamily: fontFamily,
    fontSize: fontSize,
    plainTextOnly: plainTextOnly,
  );
}

final RegExp _headingLine = RegExp(
  r'^\s*<h[1-6]\b[^>]*>.*</h[1-6]>\s*$',
  caseSensitive: false,
);
final RegExp _htmlTags = RegExp(r'<[^>]*>');

String _visibleLineText(String html) =>
    html.replaceAll(_htmlTags, '').replaceAll(RegExp(r'\s+'), ' ').trim();

/// שורות כותרת דף ("דף פח.") שבין שורות הקצה של הבחירה. הבחירה רק עברה
/// דרכן, ולכן אינן מועתקות; כותרת בשורת קצה נבחרה בכוונה ונשארת.
Set<int> _middleDafHeadingLines(List<String> lines, int? start, int? end) {
  final omitted = <int>{};
  if (start == null || end == null || start < 0 || end >= lines.length) {
    return omitted;
  }
  for (var i = start + 1; i < end; i++) {
    if (_headingLine.hasMatch(lines[i]) &&
        canonicalDafKey(normalizeRef(_visibleLineText(lines[i]))) != null) {
      omitted.add(i);
    }
  }
  return omitted;
}

/// מסיר מ-[text] כל כותרת (לפי הסדר) כשורה שלמה. אם אחת אינה נמצאת מוחזר
/// null — עדיף להעתיק כמו שהיה מאשר טקסט שאינו תואם ל-HTML.
String? _withoutHeadingTexts(String text, List<String> headings) {
  var result = text;
  var from = 0;
  bool isGap(int index) => result[index].trim().isEmpty;
  for (final heading in headings) {
    var at = result.indexOf(heading, from);
    while (at >= 0) {
      final end = at + heading.length;
      if (at > 0 && end < result.length && isGap(at - 1) && isGap(end)) break;
      at = result.indexOf(heading, at + 1);
    }
    if (at < 0) return null;
    var start = at;
    while (start > 0 && isGap(start - 1)) {
      start--;
    }
    result = result.substring(0, start) + result.substring(at + heading.length);
    from = start;
  }
  return result;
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
  final textWithNoteMarkers = hideNoteMarkers
      ? SourceSelection.withNotesForCopy(source, plainText)
      : null;
  if (hideNoteMarkers) {
    plainText = SourceSelection.forCopy(source, plainText);
    if (plainText.trim().isEmpty) return null;
  }

  final omittedLines = _middleDafHeadingLines(
    sourceContent,
    selectionLineStart,
    selectionLineEnd,
  );
  if (omittedLines.isNotEmpty) {
    final withoutHeadings = _withoutHeadingTexts(plainText, [
      for (final index in omittedLines) _visibleLineText(sourceContent[index]),
    ]);
    if (withoutHeadings == null) {
      omittedLines.clear();
    } else {
      plainText = withoutHeadings;
    }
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
  var htmlContentToUse = resolveHtmlTextForSelection(
    plainText: plainText,
    selectedIndex: selectedIndex,
    sourceContent: sourceContent,
    selectionLineStart: selectionLineStart,
    selectionLineEnd: selectionLineEnd,
    divineNames: showsSubstitutedNames ? textBookState.divineNames : null,
    bookNotes:
        sourceBookNotes ??
        (isBookContent ? textBookState?.bookNotes : null) ??
        BookNotes.empty,
    sourceBook: isBookContent ? textBookState?.book : headerBookOverride,
    hideNoteMarkers:
        hideNoteMarkers || displayProfile?.showAnchorMarkers == false,
    textWithNoteMarkers: textWithNoteMarkers,
    linksByLine: isBookContent && textBookState?.book.versionTitle == null
        ? textBookState?.linksByLine
        : null,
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
