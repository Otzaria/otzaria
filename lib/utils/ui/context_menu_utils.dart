import 'dart:math' show min;

import 'package:flutter/foundation.dart' show AsyncCallback;
import 'package:flutter/material.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/book_common/selection/selected_text_restore.dart'
    show SourceSelection;
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/book_protection/utils/copy_guard.dart';
import 'package:otzaria/book_common/utils/reader_context_menu.dart';
import 'package:otzaria/book_common/selection/commentary_selection.dart'
    show CommentaryCopyGuard;
import 'package:super_clipboard/super_clipboard.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/window_opener.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/personal_notes_system.dart';
import 'package:otzaria/personal_notes/utils/personal_note_source_selection.dart';
import 'package:otzaria/services/target_line_links_service.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';
import 'package:otzaria/utils/text/html_link_handler.dart';
import 'package:otzaria/widgets/misc/inline_link_targets.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/error_report_dialog.dart';
import 'package:otzaria/models/link_target_report.dart';
import 'package:otzaria/text_book/utils/book_note_report.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/widgets/misc/link_context_menu_entry.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria/widgets/misc/app_selection_area.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria/utils/text/copy_utils.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/text_book/view/selection/selected_text_copy.dart';
import 'package:otzaria/text_book/view/selection/selected_text_drag.dart';
import 'package:otzaria/text_book/utils/reader_menu_entries.dart';
import 'package:otzaria/utils/text/global_search_helper.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';

/// תווית פריט תפריט ההקשר לפתיחה ברקע — משותפת לתוצאות חיפוש ולמפרשים.
const kOpenInNewTabLabel = 'פתח בכרטיסייה חדשה';

/// פונקציות עזר לתפריטי הקשר במפרשים
/// האם להציג את "העתק בלי ניקוד" עבור הבחירה — רק כשיש בה בפועל ניקוד
/// או טעמים (issue #851). טקסט לא-מנוקד (גמרא, פוסקים) לא מקבל פריט סרק.
bool showCopyWithoutNikud(String? selectedText) =>
    selectedText != null &&
    selectedText.trim().isNotEmpty &&
    utils.hasNikud(selectedText);

class ContextMenuUtils {
  static TextBookTab _targetTabFromLink(Link link) => TextBookTab(
    book: _targetBookFromLink(link),
    index: link.index2 - 1,
    openLeftPane:
        (Settings.getValue<bool>('key-default-sidebar-open') ?? false),
  );

  static Future<void> _openLinkTargetInNewWindow(Link link) async {
    final service = WindowOpener.current;
    // ⚠️ נבדק לפני הפעולה: `openWindow` ממתין עד 20 שניות, והמשתמש היה מקבל
    // את הודעת התקרה רק בסופן.
    if (!await service.canOpenAnotherWindow()) {
      await service.reportOpenWindowFailure();
      return;
    }
    // החלון החדש מקבל עותק בשני המודלים, ולכן הכרטיסיה הזו נשארת שלנו.
    final tab = _targetTabFromLink(link);
    try {
      if (!await service.openWindow(tab: tab)) {
        await service.reportOpenWindowFailure();
      }
    } finally {
      tab.dispose();
    }
  }

  static TextBook _targetBookFromLink(Link link) {
    return TextBook(
      id: link.targetBookId,
      title: utils.getTitleFromPath(link.path2),
      categoryId: link.targetCategoryId,
      fileType: link.targetFileType,
      source: link.targetSource,
    );
  }

  /// בניית רשימת פריטי תפריט הקשר למפרש ספציפי.
  ///
  /// מחזיר [List<AppContextMenuEntry>] לשימוש עם [AppContextMenuRegion].
  ///
  /// [onNavigateToLink] — ניווט אל יעד קישור. כשהוא מסופק נוספים תתי-התפריטים
  /// "מפרשים" ו"קישורים" של קטע היעד ([TargetLineLinksService]); בלעדיו התפריט
  /// מכיל רק את פעולות ההעתקה, הפתיחה והדיווח.
  ///
  /// [displayProfile] — פרופיל תצוגת המפרשים; [copyDisplayProfile] — פרופיל
  /// ערוץ ההעתקה (ברירת מחדל: כמו התצוגה). [removeNikud]/[removePunctuation]
  /// הם מסלול תאימות שנפתר מול ההגדרות הגלובליות כשאין פרופיל.
  ///
  /// דוגמה:
  /// ```dart
  /// AppContextMenuRegion(
  ///   menuBuilder: (ctx) => ContextMenuUtils.buildCommentaryContextMenu(
  ///     context: ctx,
  ///     link: link,
  ///     openBookCallback: ...,
  ///     fontSize: fontSize,
  ///     displayProfile: state.commentaryDisplayProfile,
  ///     savedSelectedText: _savedText,
  ///     onCopySelected: _copy,
  ///     onNavigateToLink: _navigateToLink,
  ///   ),
  ///   child: myCommentaryWidget,
  /// )
  /// ```
  static List<AppContextMenuEntry> buildCommentaryContextMenu({
    required BuildContext context,
    required Link link,
    required Function(TextBookTab) openBookCallback,
    required double fontSize,
    TextDisplayProfile? displayProfile,
    TextDisplayProfile? copyDisplayProfile,
    bool? removeNikud,
    bool? removePunctuation,
    String? savedSelectedText,
    required VoidCallback onCopySelected,
    VoidCallback? onCopySelectedWithoutNikud,
    void Function(Link link)? onNavigateToLink,
    LinkTargetReportContext? linkReportContext,
    AsyncCallback? onReportLinkTarget,
  }) {
    final profile =
        displayProfile ??
        commentaryProfileFromLegacyFlags(
          context.read<SettingsBloc>().state,
          removeNikud: removeNikud,
          removePunctuation: removePunctuation,
        );
    final copyProfile = copyDisplayProfile ?? profile;
    final reportTarget =
        onReportLinkTarget ??
        linkTargetReportAction(
          context: context,
          linkContext: linkReportContext,
          fontSize: fontSize,
        );
    final reportEntry = buildReportMenuEntry(
      onReportBookError: link.targetSource.isOfficial
          ? () => _reportCommentaryError(
              context: context,
              link: link,
              fontSize: fontSize,
              savedSelectedText: savedSelectedText,
            )
          : null,
      onReportLinkTarget: reportTarget,
    );
    final linksService = TargetLineLinksService.instance;
    AsyncCallback? hostedReport(Link item) => hostedLinkTargetReportAction(
      context: context,
      host: link,
      link: item,
      fontSize: fontSize,
    );
    final selection = ReaderMenuSelection(savedSelectedText);
    // קישור עומק דורש מזהה מסד; source=user מבחין בספרי משתמש בעלי ID חופף.
    final targetBookId = link.targetBookId;
    return [
      buildReaderActionsRow(
        selection: selection,
        onSearchAllBooks: () => openGlobalSearch(context, selection.cleaned),
        copyEnabled: selection.hasText,
        onCopy: onCopySelected,
        onAddNote: () => _createCommentaryNote(
          context: context,
          link: link,
          savedSelectedText: savedSelectedText,
          displayProfile: profile,
        ),
        linkAction: targetBookId == null
            ? null
            : buildReaderDirectLinkAction(
                bookId: targetBookId,
                source: link.targetSource,
                index: link.index2 - 1,
                selectedText: savedSelectedText,
                protection: () =>
                    BookProtectionRepository.instance.forLink(link),
              ),
      ),
      if (onCopySelectedWithoutNikud != null &&
          showCopyWithoutNikud(savedSelectedText))
        AppContextMenuEntry(
          label: 'העתק בלי ניקוד',
          icon: OtzariaIcons.alef_eraser_24_filled,
          onTap: onCopySelectedWithoutNikud,
        ),
      AppContextMenuEntry(
        label: 'העתק את כל הפסקה',
        icon: FluentIcons.document_copy_24_regular,
        onTap: () => copyCommentaryParagraph(
          context: context,
          link: link,
          fontSize: fontSize,
          displayProfile: copyProfile,
        ),
      ),
      if (onNavigateToLink != null) ...[
        const AppContextMenuEntry.divider(),
        linksService.buildCommentariesEntry(
          link: link,
          onNavigate: onNavigateToLink,
          reportActionForLink: hostedReport,
          removeNikud: profile.removeNikud,
          removePunctuation: profile.removePunctuation,
        ),
        linksService.buildLinksEntry(
          link: link,
          onNavigate: onNavigateToLink,
          reportActionForLink: hostedReport,
          removeNikud: profile.removeNikud,
          removePunctuation: profile.removePunctuation,
        ),
      ],
      const AppContextMenuEntry.divider(),
      AppContextMenuEntry(
        label: 'פתח ועבור לכרטיסייה',
        icon: FluentIcons.open_24_regular,
        onTap: () => openBookCallback(_targetTabFromLink(link)),
      ),
      AppContextMenuEntry(
        label: kOpenInNewTabLabel,
        icon: FluentIcons.tab_add_24_regular,
        onTap: () => openLinkTargetInBackground(context, link),
      ),
      if (RunnerWindowChannel.canOpenWindows)
        AppContextMenuEntry(
          label: 'פתח בחלון חדש',
          icon: FluentIcons.window_new_24_regular,
          onTap: () => _openLinkTargetInNewWindow(link),
        ),
      if (reportEntry != null) ...[
        const AppContextMenuEntry.divider(),
        reportEntry,
      ],
    ];
  }

  /// Freezes feature-owned report data before handing an action to shared UI.
  /// A link in a personal book is not Otzaria's data, so it is not reported.
  static AsyncCallback? linkTargetReportAction({
    required BuildContext context,
    required LinkTargetReportContext? linkContext,
    required double fontSize,
  }) => linkContext == null || linkContext.sourceBook.isUserBook
      ? null
      : () async => debugShowLinkTargetReport != null
            ? debugShowLinkTargetReport!(linkContext)
            : ErrorReportHelper.showLinkTargetReportDialog(
                context: context,
                linkContext: linkContext,
                fontSize: fontSize,
              );

  /// מחליף את דיאלוג הדיווח בבדיקות, כדי לבדוק איזה מקור ויעד נלכדו.
  @visibleForTesting
  static void Function(LinkTargetReportContext linkContext)?
  debugShowLinkTargetReport;

  /// דיווח על [link] שיוצא מקטע היעד של [host] — ספר אחר מהספר הפתוח, כמו
  /// "מפרשים נוספים" על המקור או קישורי קטע של מפרש (#8494).
  static AsyncCallback? hostedLinkTargetReportAction({
    required BuildContext context,
    required Link host,
    required Link link,
    required double fontSize,
  }) => linkTargetReportAction(
    context: context,
    linkContext: link.index1 < 1 || link.index2 < 1
        ? null
        : LinkTargetReportContext(
            sourceBook: bookNoteReportBookForLink(host),
            link: link,
          ),
    fontSize: fontSize,
  );

  /// פותח את יעד [link] בכרטיסייה חדשה ברקע (טקסט או PDF, לפי תבנית הפתיחה).
  static Future<void> openLinkTargetInBackground(
    BuildContext context,
    Link link,
  ) async {
    // ה-bloc נשלף לפני ההמתנה: הקשר התפריט מתפרק עם סגירתו.
    final tabsBloc = context.read<TabsBloc>();
    final tab = await buildLinkTargetTab(link);
    tabsBloc.add(AddTab(tab, insertAdjacent: true, inBackground: true));
  }

  /// פריטי "פתח קישור בכרטיסייה חדשה" לתפריט הקשר של שורת טקסט, כשהלחיצה
  /// הימנית נפלה על קישור לספר אחר; ריק כשאין שם קישור כזה.
  static List<AppContextMenuEntry> buildInlineLinkContextMenuEntries(
    BuildContext context,
    Offset tapPosition,
  ) {
    final url = inlineLinkUrlAt(tapPosition, viewId: View.of(context).viewId);
    if (url == null || !HtmlLinkHandler.opensAnotherBook(url)) return const [];
    return [
      AppContextMenuEntry(
        label: 'פתח קישור בכרטיסייה חדשה',
        icon: FluentIcons.tab_add_24_regular,
        onTap: () => HtmlLinkHandler.openLinkInBackground(context, url),
      ),
      const AppContextMenuEntry.divider(),
    ];
  }

  static Future<void> _createCommentaryNote({
    required BuildContext context,
    required Link link,
    required TextDisplayProfile displayProfile,
    String? savedSelectedText,
  }) async {
    final bookTitle = utils.getTitleFromPath(link.path2);
    final selectedText = savedSelectedText?.trim();
    final rawContent = await link.content;
    if (!context.mounted) return;

    final referenceText = selectedText?.isNotEmpty == true
        ? utils.removeVolwels(selectedText!)
        : utils.stripHtmlIfNeeded(rawContent);
    final notesKey = personalNotesBookKeyFor(bookTitle, link.targetSource);
    final sourceSelection = selectedText?.isNotEmpty == true
        ? mapPersonalNoteSourceSelection(
            bookId: notesKey,
            lineIndex: link.index2 - 1,
            rawLine: rawContent,
            settings: RenderSettings.fromProfile(displayProfile),
            selectedText: selectedText!,
          )
        : null;

    final panel = findPersonalNotesPanel(context);
    await createPersonalNote(
      context,
      isNotesPanelOpen: panel?.isPersonalNotesPanelOpen ?? false,
      title: 'הערה חדשה - $bookTitle',
      bookId: notesKey,
      categoryId: link.targetCategoryId,
      lineNumber: link.index2,
      referenceText: referenceText,
      selectedText: selectedText,
      sourceSelectedText: sourceSelection?.text,
      sourceSelectionOffset: sourceSelection?.offset,
      punctuationHidden: displayProfile.removePunctuation,
      openNotesPanel: panel == null
          ? null
          : () => panel.revealPersonalNotesTarget(
              notesKey,
              link.targetCategoryId,
              link.index2,
            ),
    );
  }

  /// מחזיר את ספר היעד של הערת המפרש, כולל מזהה אם נמסר בקישור.
  static TextBook bookNoteReportBookForLink(Link link) =>
      _targetBookFromLink(link).copyWith(id: link.targetBookId);

  /// פעולה על הערה בחלונית. שם המקור נקרא רק כשנפתח תפריט ההערה.
  static DeferredAppSelectionActionBuilder bookNotePreviewReportAction({
    required TextBook book,
    required BookNoteReportTarget? Function() target,
    double? fontSize,
  }) {
    Future<String?>? sourceName;
    return (context, selectedText) async {
      if (!book.isOfficialLibraryBook || ErrorReportHelper.isOffline) {
        return null;
      }
      final note = target();
      if (note == null) return null;
      final source = await (sourceName ??= ErrorReportHelper.readBookSourceName(
        book,
      ));
      if (!context.mounted || !ErrorReportHelper.offersDictaSelfEdit(source)) {
        return null;
      }
      final noteHtml = note.singleNoteHtml;
      final text = selectedText != null && selectedText.trim().isNotEmpty
          ? selectedText
          : noteHtml == null
          ? note.contextText
          : bookNoteReportText(noteHtml);
      return (
        label: context.settingsText('דווח על טעות בספר'),
        icon: FluentIcons.error_circle_24_regular,
        onPressed: () async {
          if (!context.mounted) return;
          final navigator = Navigator.maybeOf(context, rootNavigator: true);
          if (navigator == null) return;
          final reportFontSize =
              fontSize ??
              context.read<SettingsBloc>().state.commentatorsFontSize;
          LinkPreviewOverlay.dismiss(window: AppWindowKeys.of(context));
          await ErrorReportHelper.showErrorReportDialog(
            context: navigator.context,
            selectedText: text,
            state: null,
            fontSize: reportFontSize,
            bookTitle: book.title,
            savedSelectedIndex: note.lineIndex,
            reportBook: book,
            reportNote: note.contextText,
          );
        },
      );
    };
  }

  /// ממפה מפרש ([link] + תוכנו [rawContent]) לפרמטרי דיווח הטעות: הדיווח מופנה
  /// לספר המפרש עצמו (path2/index2), וללא בחירת טקסט מדווחים על כל פסקת המפרש.
  /// `reportLine` null בקישור-טווח: התוכן הוא כמה שורות מחוברות, לא שורה אחת ב-DB.
  static ({
    TextBook book,
    List<String> content,
    int lineIndex,
    String? reportLine,
    String bookTitle,
    String selectedText,
  })
  commentaryReportArgs({
    required Link link,
    required String rawContent,
    String? savedSelectedText,
  }) {
    final hasSelection =
        savedSelectedText != null && savedSelectedText.trim().isNotEmpty;
    return (
      book: _targetBookFromLink(link),
      content: [rawContent],
      lineIndex: link.index2 - 1,
      reportLine: (link.index2End ?? link.index2) == link.index2
          ? rawContent
          : null,
      bookTitle: utils.getTitleFromPath(link.path2),
      selectedText: hasSelection
          ? savedSelectedText
          : utils.stripHtmlIfNeeded(rawContent),
    );
  }

  /// מצב הטקסט, או null בחלונית ה-PDF שאין בה `TextBookBloc`. הטיפוס
  /// ה-nullable הוא ה-API של provider לתלות אופציונלית — בלעדיו הקריאה זורקת.
  static TextBookLoaded? _maybeTextBookState(BuildContext context) {
    final state = context.read<TextBookBloc?>()?.state;
    return state is TextBookLoaded ? state : null;
  }

  /// קיצור "דווח על טעות בספר" ברשימת מפרשים: הדיווח של תפריט ההקשר, על
  /// המפרש שבו הבחירה. בלי בחירה הקיצור ממשיך לטיפול הרגיל (issue #2678).
  static KeyEventResult reportCommentaryErrorShortcut(
    BuildContext context,
    KeyEvent event, {
    required Link? link,
    required String? selectedText,
    required double fontSize,
  }) {
    final shortcut = ShortcutValidator.getShortcutValue(
      ShortcutValidator.reportErrorKey,
    );
    if (link == null ||
        (selectedText?.trim().isEmpty ?? true) ||
        !ShortcutHelper.matchesShortcut(event, shortcut ?? '')) {
      return KeyEventResult.ignored;
    }
    if (link.targetSource.isOfficial) {
      _reportCommentaryError(
        context: context,
        link: link,
        fontSize: fontSize,
        savedSelectedText: selectedText,
      );
    }
    return KeyEventResult.handled;
  }

  /// פותח את דיאלוג דיווח הטעות עבור מפרש.
  static Future<void> _reportCommentaryError({
    required BuildContext context,
    required Link link,
    required double fontSize,
    String? savedSelectedText,
  }) async {
    final rawContent = await link.content;
    if (!context.mounted) return;
    final args = commentaryReportArgs(
      link: link,
      rawContent: rawContent,
      savedSelectedText: savedSelectedText,
    );
    await ErrorReportHelper.showErrorReportDialog(
      context: context,
      selectedText: args.selectedText,
      // הדיווח מופנה לספר המפרש עצמו דרך reportBook/reportContent, ולכן אינו
      // תלוי במצב הטקסט — שאינו קיים בחלונית ה-PDF.
      state: _maybeTextBookState(context),
      fontSize: fontSize,
      bookTitle: args.bookTitle,
      savedSelectedIndex: args.lineIndex,
      reportContent: args.content,
      reportBook: args.book,
      reportLine: args.reportLine,
    );
  }

  /// העתקת פסקה שלמה של מפרש לפי [displayProfile] של ערוץ ההעתקה.
  static Future<void> copyCommentaryParagraph({
    required BuildContext context,
    required Link link,
    required double fontSize,
    required TextDisplayProfile displayProfile,
  }) async {
    try {
      final settingsState = context.read<SettingsBloc>().state;
      if (!ensureCopyAllowed(
        await BookProtectionRepository.instance.forLink(link),
        linkSegmentCount(link),
      )) {
        return;
      }

      final content = await link.content;
      if (content.trim().isEmpty) {
        UiSnack.show(CommonMessages.noContentToCopy);
        return;
      }

      final processedContent = applyCommentaryDisplayFilters(
        content,
        displayProfile,
      );
      final plainText = utils.stripHtmlIfNeeded(processedContent);

      String finalText = plainText;
      String finalHtmlText = processedContent;

      if (settingsState.copyWithHeaders != 'none') {
        final targetBook = _targetBookFromLink(link);
        final bookName = CopyUtils.extractBookName(targetBook);
        final currentPath = await CopyUtils.extractCurrentPath(
          targetBook,
          link.index2 - 1,
        );

        finalText = CopyUtils.formatTextWithHeaders(
          originalText: plainText,
          copyWithHeaders: settingsState.copyWithHeaders,
          copyHeaderFormat: settingsState.copyHeaderFormat,
          bookName: bookName,
          currentPath: currentPath,
        );

        finalHtmlText = CopyUtils.formatTextWithHeaders(
          originalText: processedContent,
          copyWithHeaders: settingsState.copyWithHeaders,
          copyHeaderFormat: settingsState.copyHeaderFormat,
          bookName: bookName,
          currentPath: currentPath,
        );
      }

      final copyContent = CopyUtils.applyCopyPreferencesForClipboard(
        plainText: finalText,
        htmlText: finalHtmlText,
        replaceHolyNames: displayProfile.replaceHolyNames,
        holyNameStyle: displayProfile.holyNameStyle,
      );

      final htmlText = CopyUtils.buildStyledHtml(
        htmlText: copyContent.htmlText,
        fontFamily: settingsState.commentatorsFontFamily,
        fontSize: fontSize,
      );

      final clipboard = SystemClipboard.instance;
      if (clipboard != null) {
        final item = DataWriterItem();
        item.add(Formats.plainText(copyContent.plainText));
        item.add(Formats.htmlText(htmlText));
        await clipboard.write([item]);
        UiSnack.show(CommonMessages.paragraphCopied);
      }
    } catch (e) {
      debugPrint('Error copying commentary paragraph: $e');
      UiSnack.showError(CommonMessages.paragraphCopyError);
    }
  }

  /// מחיל את פרופיל התצוגה על תוכן מפרש גולמי (ניקוד, טעמים, פיסוק, שם הוי"ה).
  static String applyCommentaryDisplayFilters(
    String content,
    TextDisplayProfile displayProfile,
  ) => applyTextDisplayProfile(content, displayProfile);

  /// התוכן ש-[copyFormattedText] מעתיק, בלי לגעת בלוח — לגרירת הטקסט
  /// הנבחר מחלוניות המפרשים והקישורים אל אפליקציה אחרת (issue #6780).
  /// ההגדרות נלכדות עכשיו, וההגבלה ([guard]) וההמרה רצות רק כשהגרירה
  /// מתחילה.
  static SelectedTextDragPreparation? captureFormattedTextDrag({
    required BuildContext context,
    required String plainText,
    required double fontSize,
    Link? link,
    SourceSelection? source,
    TextDisplayProfile? copyProfile,
    Future<CommentaryCopyGuard?> Function()? guard,
  }) {
    if (plainText.trim().isEmpty) return null;
    final settingsState = context.read<SettingsBloc>().state;
    final textBookState = _maybeTextBookState(context);
    return () async {
      final multiItem = await guard?.call();
      final resolvedProtection =
          multiItem?.protection ??
          (link == null
              ? BookProtection.none
              : await BookProtectionRepository.instance.forLink(link));
      if (!ensureCopyAllowed(
        resolvedProtection,
        multiItem?.segmentCount ??
            (link == null
                ? countTextSegments(plainText)
                : min(linkSegmentCount(link), countTextSegments(plainText))),
      )) {
        return null;
      }
      final content = await buildSelectedTextCopy(
        plainText: plainText,
        selectedIndex: link == null ? null : link.index2 - 1,
        sourceContent: [plainText],
        textBookState: textBookState,
        settingsState: link == null
            ? settingsState.copyWith(copyWithHeaders: 'none')
            : settingsState,
        headerBookOverride: link == null ? null : _targetBookFromLink(link),
        copyProfile: copyProfile,
        copyTarget: TextTarget.commentary,
        source: source,
      );
      if (content == null) return null;
      return (
        plainText: content.plainText,
        htmlText: content.htmlText,
        fontFamily: settingsState.commentatorsFontFamily,
        fontSize: fontSize,
      );
    };
  }

  /// העתקת טקסט מעוצב (HTML) ללוח
  /// [removeNikud] — "העתק בלי ניקוד" (issue #851): מסיר ניקוד וטעמים
  /// מהעותק בלבד, בלי לגעת בתצוגה.
  /// [protection]/[segmentCount] — לבחירה החוצה כמה מפרשים ([link] null);
  /// אחרת נגזרים מ-[link].
  static Future<void> copyFormattedText({
    required BuildContext context,
    required String? savedSelectedText,
    required double fontSize,
    Link? link,
    SourceSelection? source,
    bool removeNikud = false,
    TextDisplayProfile? copyProfile,
    bool plainTextOnly = false,
    BookProtection? protection,
    int? segmentCount,
  }) async {
    final plainText = savedSelectedText;

    if (plainText == null || plainText.trim().isEmpty) {
      UiSnack.show(CommonMessages.noTextSelected);
      return;
    }

    final resolvedProtection =
        protection ??
        (link == null
            ? BookProtection.none
            : await BookProtectionRepository.instance.forLink(link));
    if (!ensureCopyAllowed(
      resolvedProtection,
      segmentCount ??
          (link == null
              ? countTextSegments(plainText)
              // בחירה חלקית בתוך קישור-טווח אינה מכסה את כל שורותיו.
              : min(linkSegmentCount(link), countTextSegments(plainText))),
    )) {
      return;
    }
    if (!context.mounted) return;

    try {
      final settingsState = context.read<SettingsBloc>().state;
      // ערוץ ההעתקה של המפרשים חל כמו בגוף הספר. ספר הכותרת נגזר מה-link,
      // ולכן הכותרות עובדות גם בחלונית ה-PDF; בלי link אין כותרת מקור.
      await copySelectedTextForBook(
        plainText: plainText,
        selectedIndex: link == null ? null : link.index2 - 1,
        sourceContent: [plainText],
        textBookState: _maybeTextBookState(context),
        settingsState: link == null
            ? settingsState.copyWith(copyWithHeaders: 'none')
            : settingsState,
        fontFamily: settingsState.commentatorsFontFamily,
        fontSize: fontSize,
        headerBookOverride: link == null ? null : _targetBookFromLink(link),
        removeNikud: removeNikud,
        copyProfile: copyProfile,
        copyTarget: TextTarget.commentary,
        source: source,
        plainTextOnly: plainTextOnly,
        protection: resolvedProtection,
        segmentCount: 1,
      );
    } catch (e) {
      debugPrint('Error copying text: $e');
      UiSnack.showError(CommonMessages.textCopyError);
    }
  }
}
