import 'package:otzaria/tzurat_hadaf/repository/fixed_page_preferences.dart';
import 'package:collection/collection.dart';
import 'package:otzaria/utils/navigation/book_opening_policy.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/utils/text/text_highlight_range.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/external_book_matches.dart';
import 'package:otzaria/tabs/models/reading_tab_history.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';
import 'package:otzaria/widgets/layout/side_pane_specs.dart';
import 'package:otzaria/utils/ui/reading_left_pane_policy.dart';

class BookOpenCoordinator {
  final TabsBloc tabsBloc;
  final HistoryBloc historyBloc;
  final NavigationBloc navigationBloc;

  /// מקור שהמתקשר מכיר לפני פתרון אסינכרוני של הספר.
  final bool fromLibrary;

  /// רוחב החלון שהטאבים נפתחים בו, נקרא בכל פתיחה (ראה
  /// [readingLayoutWidthResolverOf]); null — ברירת המחדל של המדיניות.
  final double? Function()? layoutWidth;

  const BookOpenCoordinator({
    required this.tabsBloc,
    required this.historyBloc,
    required this.navigationBloc,
    this.layoutWidth,
    this.fromLibrary = false,
  });

  /// מיקום חסר משאיר את הטאב הפתוח במקומו, או פותח עם מיקום ברירת המחדל.
  void openBook(
    Book book,
    int? index,
    String searchQuery, {
    bool ignoreHistory = false,
    bool explicitIndex = false,
    int? fallbackIndex,
    bool requiresStableLayout = false,
    String? pinpointHighlight,
    bool markSection = false,
    String? markText,
    TextHighlightRange? markRange,
    bool selectLine = false,
    bool insertAdjacent = false,
    List<String>? initialCommentators,
    bool navigateToPositionIfReused = false,
    bool reuseOnlyAtSameLocation = false,
    bool inSidePane = false,
    ExternalBookMatches? externalMatches,
    bool navigate = true,
    bool captureHistory = true,
    String? markerReference,
  }) {
    final tab = buildTab(
      book,
      index ?? (book is PdfBook ? 1 : 0),
      searchQuery,
      ignoreHistory: ignoreHistory,
      explicitIndex: explicitIndex,
      fallbackIndex: fallbackIndex,
      requiresStableLayout: requiresStableLayout,
      pinpointHighlight: pinpointHighlight,
      markSection: markSection,
      markText: markText,
      markRange: markRange,
      selectLine: selectLine,
      initialCommentators: initialCommentators,
      externalMatches: externalMatches,
      markerReference: markerReference,
    );
    openTab(
      tab,
      insertAdjacent: insertAdjacent,
      navigateToPositionIfReused: index != null && navigateToPositionIfReused,
      reuseOnlyAtSameLocation: reuseOnlyAtSameLocation,
      matchBookOnly: index == null,
      inSidePane: inSidePane,
      navigate: navigate,
      captureHistory: captureHistory,
    );
  }

  /// פותח טאב מוכן עם סמנטיקת [openBook]: לכידת מצב להיסטוריה, פתיחה/מיקוד
  /// של הטאב וניווט למסך הקריאה — למסלולים שבונים את הטאב בעצמם.
  ///
  /// בפתיחת כמה ספרים ברצף כל פתיחה מקבלת [navigate] ו-[captureHistory] כבויים
  /// (ואחרי הסיום [showReadingScreen]): ההיסטוריה נשמרת פעם אחת, לטאב שהמשתמש
  /// עוזב ולא לטאבים שנפתחו זה עתה, והמעבר למסך הקריאה קורה פעם אחת.
  void openTab(
    OpenedTab tab, {
    bool insertAdjacent = false,
    bool navigateToPositionIfReused = false,
    bool reuseOnlyAtSameLocation = false,
    bool matchBookOnly = false,
    bool inSidePane = false,
    bool navigate = true,
    bool captureHistory = true,
    OpenedTab? targetPane,
  }) {
    final tabsState = tabsBloc.state;
    tab.openedFromLibrary =
        fromLibrary || navigationBloc.state.currentScreen == Screen.library;
    if (captureHistory && tabsState.hasOpenTabs) {
      historyBloc.add(CaptureStateForHistory(tabsState.currentTab!));
    }
    // בטאב שכבר מפוצל (או כשאין טאב פתוח) אין לאן להוסיף חלונית שלישית,
    // ולכן הבקשה יורדת לפתיחה ככרטיסייה רגילה.
    final canSplit =
        tabsState.currentTab != null &&
        tabsState.currentTab is! CombinedTab &&
        tab is! CombinedTab;
    final request = OpenOrFocusTab(
      tab,
      targetPane: targetPane,
      insertAdjacent: insertAdjacent,
      navigateToPositionIfReused: navigateToPositionIfReused,
      reuseOnlyAtSameLocation: reuseOnlyAtSameLocation,
      matchBookOnly: matchBookOnly,
    );
    tabsBloc.add(
      targetPane != null
          ? request
          : inSidePane
          ? (canSplit ? OpenTabInSidePane(tab) : request)
          : bookOpeningEvent(request),
    );
    if (navigate) showReadingScreen();
  }

  void showReadingScreen() =>
      navigationBloc.add(const NavigateToScreen(Screen.reading));

  /// בונה את הטאב עם אותה סמנטיקת פתיחה של [openBook] (שחזור מיקום ומפרשים
  /// מההיסטוריה, צורת-דף שמורה) — למסלולים שמוסיפים את הטאב בעצמם.
  ///
  /// [explicitIndex] מכבד את [index] גם כשהוא ברירת המחדל, ובניגוד ל-
  /// [ignoreHistory] עדיין משחזר מההיסטוריה את המפרשים.
  OpenedTab buildTab(
    Book book,
    int index,
    String searchQuery, {
    bool ignoreHistory = false,
    bool explicitIndex = false,
    int? fallbackIndex,
    bool requiresStableLayout = false,
    String? pinpointHighlight,
    bool markSection = false,
    String? markText,
    TextHighlightRange? markRange,
    bool selectLine = false,
    List<String>? initialCommentators,
    String? dedupeKey,
    ExternalBookMatches? externalMatches,
    String? markerReference,
  }) {
    // deep link עם הדגשה ממוקדת מציין במפורש סעיף יעד; חייבים לכבד אותו במדויק
    // (גם כש‑index=0) ולא ליפול חזרה להיסטוריית קריאה — אחרת ההדגשה תופיע במקום
    // הלא נכון ביחס לסעיף שהמשתמש ביקש.
    final hasPinpoint =
        pinpointHighlight != null && pinpointHighlight.isNotEmpty;
    final hasMarkText = markText != null && markText.isNotEmpty;
    final hasAnyHighlight = hasPinpoint || hasMarkText || markSection;

    final historyState = historyBloc.state;
    // התאמה לפי זהות יציבה ([bookIdentity]) ולא לפי כותרת בלבד: שני קובצי PDF
    // שונים עם אותה כותרת (id/נתיב שונה) מקבלים זהויות נפרדות, כך שפתיחת אחד
    // לא תקפוץ למיקום שנשמר עבור השני.
    final bookKey = bookIdentity(book);
    final bookEntries = historyState.history.where(
      (b) => bookIdentity(b.book) == bookKey,
    );
    // ממשיכים רק ממקום שנשמר בשולחן הנוכחי (issue #2818); רשומה ישנה בלי מזהה
    // מותאמת לפי שם, ורשומה או חלון בלי שולחן מתאימים לכל שולחן.
    bool sameWorkspace(Bookmark entry) {
      if (entry.workspaceId case final id?) {
        final current = historyBloc.currentWorkspaceId;
        return current == null || id == current;
      }
      final name = entry.workspaceName;
      final current = historyBloc.currentWorkspaceName;
      return name == null || current == null || name == current;
    }

    final latestEntry = bookEntries.firstWhereOrNull(sameWorkspace);
    final lastOpened = (ignoreHistory || hasAnyHighlight) ? null : latestEntry;
    // ערך המיקום ההתחלתי ה"דיפולטי" תלוי בסוג הספר: בטקסט האינדקס מבוסס-0
    // (0 = "ללא מיקום ספציפי"), אבל ב-PDF העמודים מבוססי-1 (1 = העמוד הראשון).
    // הספרייה מעבירה את הדיפולט הזה. רק כשהמתקשר מעביר ערך שונה מהדיפולט מדובר
    // במיקום מפורש שיש לכבד; אחרת נופלים לשחזור המיקום מההיסטוריה.
    final int defaultIndex = book is PdfBook ? 1 : 0;
    final useHistoryPosition =
        !(ignoreHistory ||
            hasAnyHighlight ||
            explicitIndex ||
            index != defaultIndex);
    final initialIndex = useHistoryPosition
        ? (lastOpened?.index ?? fallbackIndex ?? defaultIndex)
        : index;
    // סמנטיקה של [initialCommentators]:
    //   null   → ברירת מחדל: נופלים להיסטוריה (commentatorsToShow).
    //   []     → bypass מפורש: פתיחה בלי מפרשים, גם אם בעבר נשמרו ב-history.
    //   [...]  → רשימה מפורשת מהקורא (למשל FindRef → "פתח עם רש"י").
    final historyCommentators = lastOpened?.commentatorsToShow;
    final resolvedCommentators =
        initialCommentators ??
        (historyCommentators?.isNotEmpty == true ||
                lastOpened?.hasExplicitCommentators == true
            ? historyCommentators
            : null);

    final shouldOpenLeftPane = shouldAutoOpenReadingLeftPane(
      screenWidth: layoutWidth?.call(),
      hasSearchText: searchQuery.isNotEmpty,
      minMainContentWidth: book is PdfBook
          ? SidePaneSpecs.pdfReaderNav.minMainContentWidth
          : SidePaneSpecs.textReaderNav.minMainContentWidth,
    );
    final savedViewMode = PageShapeSettingsManager.getViewModePreference(
      book.title,
    );

    // חישוב highlightText ו-permanentHighlightLine לפי סדר עדיפות:
    // markText > markSection > pinpointHighlight
    final String effectiveHighlightText;
    if (hasMarkText) {
      effectiveHighlightText = markText;
    } else if (hasPinpoint) {
      effectiveHighlightText = pinpointHighlight;
    } else {
      effectiveHighlightText = '';
    }
    final int? effectivePermanentHighlightLine =
        (hasMarkText || markSection || hasPinpoint) ? initialIndex : null;
    final String? effectivePinpoint =
        hasPinpoint && !hasMarkText && !markSection ? pinpointHighlight : null;

    // ממשיך את המקום האחרון בספר; ספר שכבר פתוח מקבל מקום חדש ב-TabsBloc.
    final tab = OpenedTab.fromBook(
      book,
      initialIndex,
      initialReadingAnchor: useHistoryPosition
          ? lastOpened?.readingAnchor
          : null,
      initialFixedPage: useHistoryPosition ? lastOpened?.fixedPage : null,
      searchText: searchQuery,
      highlightText: effectiveHighlightText,
      highlightRange: hasMarkText ? markRange : null,
      permanentHighlightLine: effectivePermanentHighlightLine,
      commentators: resolvedCommentators,
      openLeftPane: shouldOpenLeftPane,
      showPageShapeView: savedViewMode,
      showFixedPageView: FixedPagePreferences.get(book),
      requiresStableLayout: requiresStableLayout,
      pinpointHighlight: effectivePinpoint,
      pinpointHighlightSectionIndex: effectivePinpoint != null
          ? initialIndex
          : null,
      dedupeKey: dedupeKey,
      externalMatches: externalMatches,
      linkSelectedLine: selectLine ? initialIndex : null,
      markerReference: useHistoryPosition
          ? lastOpened?.markerReference
          : markerReference,
    )..historySlot = latestEntry?.historySlot;
    // ספר שנקרא רק בשולחנות אחרים מקבל slot חדש, כדי שלא ידרוס את רשומתם.
    if (latestEntry == null && bookEntries.isNotEmpty) {
      tab.historySlot = OpenedTab.newHistorySlot();
    }
    restoreReadingTabNavigationHistory(
      tab,
      latestEntry?.navigationHistory,
      asNewJump: !useHistoryPosition,
    );
    return tab;
  }
}
