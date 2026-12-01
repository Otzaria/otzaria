import 'package:flutter/foundation.dart';
import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/book_common/utils/link_anchor_markers.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/book_protection/utils/copy_guard.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/divine_names/utils/divine_name_markers.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/utils/text/copy_utils.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/utils/text/html_slice.dart';

/// בוחר את תוכן ה-HTML המתאים ביותר לטקסט שנבחר: השורה המקורית כשהיא
/// נבחרה במלואה, אחרת חיתוך שלה לטווח הבחירה — כדי שגם בחירה חלקית
/// תישמר מעוצבת. נופל לטקסט פשוט רק כשהבחירה אינה נמצאת בשורה.
/// [selectionLineStart] ו־[selectionLineEnd] הם גבולות המקור שזוהו בקורא,
/// כולל שורות הקצה. בהיעדרם החיתוך מוגבל לשורה [selectedIndex].
/// [divineNames] — מופעי השמות של [sourceContent] כשהם מוצגים מוחלפים, כדי
/// שהשורה תושווה לבחירה כפי שהיא על המסך.
String resolveHtmlTextForSelection({
  required String plainText,
  required int? selectedIndex,
  required List<String> sourceContent,
  int? selectionLineStart,
  int? selectionLineEnd,
  DivineNameSpans? divineNames,
}) {
  String sourceLine(int index) {
    final line = sourceContent[index];
    if (divineNames == null || divineNames.isEmpty) return line;
    return resolveDivineNameMarkers(
      injectDivineNameMarkers(line, divineNames, index),
      substituteOtherNames: true,
    );
  }

  if (selectionLineStart != null || selectionLineEnd != null) {
    if (selectionLineStart == null ||
        selectionLineEnd == null ||
        selectionLineStart < 0 ||
        selectionLineEnd < selectionLineStart ||
        selectionLineEnd >= sourceContent.length) {
      return plainText;
    }
    if (selectionLineStart < selectionLineEnd) {
      return sliceHtmlLinesBySelection(
            lines: [
              for (var i = selectionLineStart; i <= selectionLineEnd; i++)
                sourceLine(i),
            ],
            selectedText: plainText,
          ) ??
          plainText;
    }
    selectedIndex = selectionLineStart;
  }
  if (selectedIndex == null ||
      selectedIndex < 0 ||
      selectedIndex >= sourceContent.length) {
    return plainText;
  }
  final originalData = sourceLine(selectedIndex);
  final plainTextCleaned = plainText.replaceAll(RegExp(r'\s+'), ' ').trim();
  final originalCleaned = originalData
      .replaceAll(RegExp(r'<[^>]*>'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  if (plainTextCleaned == originalCleaned) {
    return originalData;
  }

  return sliceHtmlBySelection(
        html: originalData,
        selectedText: plainText,
      ) ??
      plainText;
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
/// [plainTextFilter] — עיבוד אחרון של הטקסט הנבחר (במקרא: הסרת {פ} ו-{ס}).
/// [sourceCitation] — ב«שם וכותרת»: ציון מקור לשורה שמחליף את «ספר, נתיב»
/// (בתורה: פרשה ועלייה); null לשורה — הנתיב הרגיל.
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
  bool plainTextOnly = false,
  BookProtection? protection,
  int? segmentCount,
  String Function(String text)? plainTextFilter,
  String? Function(int index)? sourceCitation,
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
    plainTextFilter: plainTextFilter,
    sourceCitation: sourceCitation,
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
  String Function(String text)? plainTextFilter,
  String? Function(int index)? sourceCitation,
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
  if (profile != null && !profile.showAnchorMarkers) {
    plainText = SourceSelection.forCopy(source, plainText);
    if (plainText.trim().isEmpty) return null;
  }
  if (plainTextFilter != null) {
    plainText = plainTextFilter(plainText);
    if (plainText.trim().isEmpty) return null;
  }

  final showsSubstitutedNames =
      textBookState != null &&
      identical(sourceContent, textBookState.content) &&
      textBookState.bodyDisplayProfile.substituteDivineNames;
  var htmlContentToUse = resolveHtmlTextForSelection(
    plainText: plainText,
    selectedIndex: selectedIndex,
    sourceContent: sourceContent,
    selectionLineStart: selectionLineStart,
    selectionLineEnd: selectionLineEnd,
    divineNames: showsSubstitutedNames ? textBookState.divineNames : null,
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
  final citation =
      settingsState.copyWithHeaders == 'book_and_path' && headerBook != null
      ? sourceCitation?.call(headerIndexOverride ?? selectedIndex ?? 0)
      : null;
  if (citation != null) {
    // ציון מקור אמיתי מחליף את «ספר, נתיב»; עיצוב הכותרת נשאר כבהגדרות.
    String withCitation(String text) => CopyUtils.formatTextWithHeaders(
      originalText: text,
      copyWithHeaders: 'book_name',
      copyHeaderFormat: settingsState.copyHeaderFormat,
      bookName: citation,
      currentPath: '',
    );
    finalPlainText = withCitation(plainText);
    htmlContentToUse = withCitation(htmlContentToUse);
  } else if (settingsState.copyWithHeaders != 'none' && headerBook != null) {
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
