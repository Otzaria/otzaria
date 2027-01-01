import 'package:otzaria/text_book/utils/view_mode_preferences.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_dispatcher.dart';

import 'package:otzaria/tzurat_hadaf/models/talmud_daf_ref.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_availability.dart';

import 'dart:async';

import 'package:otzaria/app_report/services/page_shape_sync_diagnostics.dart';

import 'package:otzaria/plugins/services/plugin_correction_session_service.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/utils/text/text_highlight_range.dart';
import 'package:otzaria/tabs/models/reading_tab_search_state.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tab_page_shape_layout.dart';
import 'package:otzaria/text_book/view/commentary_pane/commentary_pane_controller.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_plugin_api.dart';
import 'package:flutter/foundation.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/utils/text/ref_helper.dart';
import 'package:otzaria/text_book/companion/tur_shulchan_aruch.dart';
import 'package:otzaria/utils/ui/reading_left_pane_policy.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/text_book/utils/reading_segment_navigation.dart'
    show initialReadingAlignment;
import 'package:otzaria/text_book/utils/section_search_utils.dart'
    show bracketMarkerFractionForReference;

/// כרטיסיית קורא טקסט; ה-BLoC שלה נוצר רק בגישה הראשונה אליו.
class TextBookTab extends OpenedTab {
  /// The text book.
  final TextBook book;

  /// שורת המקור הנוכחית. נכתבת רק מ-[LineScrollController.position].
  int get index => _index;
  int _index;

  /// The initial search text for this tab.
  final String searchText;
  final InBookSearchOrigin searchOrigin;
  final InBookSearchTemplate? searchTemplate;

  /// טקסט להדגשה בלבד — לא מפעיל חלונית חיפוש.
  final String highlightText;
  final TextHighlightRange? highlightRange;

  /// שורה להדגשת רקע קבועה — מ-?mark deep link.
  final int? permanentHighlightLine;
  final Map<String, Map<String, bool>> searchOptions;
  final Map<int, List<String>> alternativeWords;
  final Map<String, String> spacingValues;
  final SearchMode searchMode;

  /// מרחק העריכה לחיפוש מקורב. בלעדיו fuzzy במרחק 0 מתנהג כחיפוש מדויק,
  /// ותוצאה שנפתחה מהחיפוש הגלובלי לא תימצא שוב בסרגל החיפוש שבתוך הספר.
  final int searchDistance;

  /// טווח הקרבה ומצב התאמת המילים שבהם נמצאה התוצאה — ראו [SearchMatchPolicy].
  final SearchMatchPolicy matchPolicy;

  /// שורות תוצאה ידועות בעת פתיחת הטאב מהחיפוש הגלובלי.
  final Set<int>? initialSearchResultLines;

  /// תת-מחרוזת להדגשה ממוקדת **רק** בסעיף שצוין. נטענת מקישור עומק
  /// (`otzaria://open/book/<id>?index=<n>&highlight=<text>`) ואינה פותחת חלונית
  /// חיפוש. אם null — אין הדגשה ממוקדת.
  final String? pinpointHighlight;

  /// הסעיף המודגש, שנשאר קבוע גם כשהמיקום הנוכחי משתנה; null משתמש ב-[index].
  final int? pinpointHighlightSectionIndex;

  /// הפניה שסמן הכותרת שבסופה (`[סעיף ו]`) נמצא בתוך שורת היעד; הפתיחה גוללת אליו.
  final String? markerReference;

  /// שורה שקישור ביקש לבחור בפתיחה הזאת. הערך אינו נשמר בשולחן העבודה.
  int? get linkSelectedLine => _linkSelectedLine;
  int? _linkSelectedLine;

  /// מחליף בחירה ממתינה, גם לפני שנוצר הקורא של הכרטיסייה.
  void updateLinkSelection(int? line) {
    final currentBloc = _bloc;
    if (currentBloc == null) {
      _linkSelectedLine = line;
    } else {
      currentBloc.add(SelectLineWhenVisible(line));
    }
  }

  /// שורה שתודגש כשתוצג בפועל (פתיחה מסימניה). הערך אינו נשמר בשולחן העבודה.
  int? get highlightWhenVisibleLine => _initialBookmarkHighlight?.line;
  HighlightLineWhenVisible? _initialBookmarkHighlight;

  /// מדגיש לרגע את [line] כשהיא גלויה בטאב הפעיל, גם לפני שנוצר הקורא.
  void highlightLineWhenVisible(int line) {
    final request = HighlightLineWhenVisible(
      line,
      navigationEpoch: lines.navigationEpoch.value,
    );
    final currentBloc = _bloc;
    if (currentBloc == null) {
      _initialBookmarkHighlight = request;
    } else {
      currentBloc.add(request);
    }
  }

  /// נבנה בגישה הראשונה בלבד: פענוח ושמירת שולחן עבודה אינם צריכים BLoC חי.
  TextBookBloc get bloc => _bloc ??= _createBloc();
  TextBookBloc? _bloc;
  late final TextBookInitial _initialState;

  /// ה-state הנוכחי, בלי לבנות bloc לטאב שטרם הוצג.
  TextBookState get blocState => _bloc?.state ?? _initialState;

  /// גלילת הקורא ומיקומו, בשורות מקור.
  late final LineScrollController lines;

  /// העמוד האחרון שצורת הדף הציגה; היא חוזרת אליו כל עוד הוא מכיל את שורת היעד.
  TalmudDafRef? lastFixedPage;

  /// מעבר לצורת הדף וממנה: הקורא החדש נפתח בשורה שהייתה על המסך, וביציאה
  /// נשמר [pageShape] (ברירת מחדל: הנוכחי) כמצב החלופי.
  void switchFixedPageView(
    TextBookLoaded state, {
    required bool fixed,
    bool? pageShape,
    int? anchorLine,
    double intraLineFraction = 0,
    String? viewHint,
    bool remember = true,
  }) {
    if (fixed != state.showFixedPageView) {
      final anchor =
          anchorLine ?? state.visibleIndices.firstOrNull ?? state.selectedIndex;
      if (anchor != null) {
        lines.scrollToLineOnNextAttach(
          anchor,
          intraLineFraction: intraLineFraction,
          viewHint: viewHint,
        );
      }
      bloc.add(ToggleFixedPageView(fixed, remember: fixed && remember));
    }
    final page = pageShape ?? state.showPageShapeView;
    if (!fixed &&
        ((remember && state.showFixedPageView) ||
            page != state.showPageShapeView)) {
      bloc.add(TogglePageShapeView(page, remember: remember));
    }
  }

  /// הטורים נרשמים בעת יצירתם; מצבם נקרא רק בהכנת דוח.
  late final pageShapeSyncDiagnostics = PageShapeSyncDiagnostics();

  ReadingAnchor get readingAnchor =>
      lines.captureAnchor() ??
      ReadingAnchor(line: index, alignment: initialReadingAlignment(index));

  /// עוגן הפתיחה של תוצאת איתור עם סמן בשורה.
  ReadingAnchor openingReadingAnchor(TextBookLoaded state) {
    final current = lines.captureAnchor();
    if (current != null) return current;
    if (state.content.isEmpty) {
      return const ReadingAnchor(line: 0, alignment: 0);
    }
    final line = index.clamp(0, state.content.length - 1);
    final marker = markerReference;
    final anchor = ReadingAnchor(
      line: line,
      alignment: initialReadingAlignment(line),
      intraLineFraction: marker != null
          ? bracketMarkerFractionForReference(state.content[line], marker)
          : 0,
    );
    lines.openedAt(anchor);
    return anchor;
  }

  /// הכותרת הנוכחית של המיקום בספר (למשל "בראשית פרק ד")
  final currentTitle = ValueNotifier<String>("");

  /// שולף את כתובת השורה [index] ב-[book] בלי לטעון את תוכן הספר.
  @visibleForTesting
  static Future<String?> Function(TextBook book, int index)
  locationTitleResolver = refFromDbLine;

  Future<void>? _locationTitleResolution;
  bool _isDisposed = false;

  /// ממלא את [currentTitle] לטאב שטרם נבנה על המסך (למשל אחרי שחזור בעלייה),
  /// בשאילתת DB יחידה. הטאב הפעיל מקבל את הכותרת מה-BLoC, ולכן רק ערך ריק מתמלא.
  Future<void> ensureLocationTitle() =>
      _locationTitleResolution ??= _resolveLocationTitle();

  Future<void> _resolveLocationTitle() async {
    if (currentTitle.value.isNotEmpty) return;
    final title = (await locationTitleResolver(book, index))?.trim();
    if (_isDisposed || currentTitle.value.isNotEmpty) return;
    if (title == null || title.isEmpty) {
      // ה-DB אולי עוד לא נפתח — הקריאה הבאה תנסה שוב.
      _locationTitleResolution = null;
      return;
    }
    currentTitle.value = title;
  }

  /// counter שמתגלגל עם כל בקשה לטוגל חלונית המפרשים מקיצור מקלדת גלובלי.
  /// המאזין הוא [CommentaryPaneController] של התצוגה; כל הגדלה = toggle יחיד.
  final ValueNotifier<int> toggleCommentatorsPaneNotifier = ValueNotifier<int>(
    0,
  );

  /// counter שמתגלגל כשיש לפתוח את פאנל ההערות האישיות.
  /// המאזין הוא [CommentaryPaneController] של התצוגה.
  final ValueNotifier<int> openNotesTabNotifier = ValueNotifier<int>(0);
  int _handledNotesTabRequests = 0;

  /// האם יש בקשה שעוד לא טופלה; ממתינה גם כשהתצוגה טרם נבנתה.
  bool takeNotesTabRequest() {
    final pending = openNotesTabNotifier.value != _handledNotesTabRequests;
    _handledNotesTabRequests = openNotesTabNotifier.value;
    return pending;
  }

  final ValueNotifier<bool> _personalNotesPaneRequest = ValueNotifier(false);

  /// בקשה חד־פעמית ממנהל ההערות, שממתינה גם אם הקורא טרם נבנה.
  ValueListenable<bool> get personalNotesPaneRequest =>
      _personalNotesPaneRequest;

  void requestPersonalNotesPane() => _personalNotesPaneRequest.value = true;

  bool takePersonalNotesPaneRequest() {
    final pending = _personalNotesPaneRequest.value;
    _personalNotesPaneRequest.value = false;
    return pending;
  }

  /// כל הגדלה מפעילה בקשת ניווט אחת במסך הספר.
  final ValueNotifier<int> navPreviousSegmentNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> navNextSegmentNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> navPreviousTocNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> navNextTocNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> navPreviousTopTocNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> navNextTopTocNotifier = ValueNotifier<int>(0);

  /// בקשת העתקה מקיצור דינמי; המסך שמחזיק את הבחירה מבצע ומאפס ל-null.
  final ValueNotifier<DynamicCopyRequest?> dynamicCopyRequestNotifier =
      ValueNotifier<DynamicCopyRequest?>(null);

  final PageShapePluginController pageShapePluginController =
      PageShapePluginController();

  final pageShapeLayout = TabPageShapeLayout();

  List<String>? commentators;

  /// בקשת פתיחה שנצרכת כשהקורא מציג את חלונית המפרשים.
  final ValueNotifier<bool> commentaryPaneRequest;
  bool get openCommentaryPane => commentaryPaneRequest.value;

  /// מחיל בחירה מפורשת מפתיחת קישור על הכרטיסייה שמוחזרה.
  void applyCommentaryOpening(List<String> selection) {
    commentators = selection;
    bloc.add(UpdateCommentators.forOpening(selection));
    commentaryPaneRequest.value = true;
  }

  /// חלונית המפרשים של התצוגה הפעילה; null כשאין תצוגה פתוחה.
  CommentaryPaneController? commentaryPane;

  /// מצב חלונית המפרשים בכרטיסייה. null שומר את ברירת המחדל.
  bool? commentaryPaneOpen;

  /// מזהה ניווט החיפוש שטופל בקורא, גם אם התצוגה נבנתה מחדש.
  int? handledSearchResultRequestId;

  bool _lastSplitView = false;
  bool _lastShowPageShapeView = false;
  bool _lastShowFixedPageView = false;

  // StreamSubscription לניהול ה-listener
  StreamSubscription<TextBookState>? _stateSubscription;

  /// [book] שנשמר בכותרת ישנה מקבל את הכותרת שבקטלוג, כדי שהטאב, ההערות
  /// והשמירה יחלקו אותה כותרת.
  TextBookTab({
    required TextBook book,
    required int index,
    ReadingAnchor? initialReadingAnchor,
    this.searchText = '',
    this.searchOrigin = InBookSearchOrigin.inBook,
    this.searchTemplate,
    this.highlightText = '',
    this.highlightRange,
    this.permanentHighlightLine,
    this.searchOptions = const {},
    this.alternativeWords = const {},
    this.spacingValues = const {},
    this.searchMode = SearchMode.exact,
    this.searchDistance = 0,
    this.matchPolicy = SearchMatchPolicy.standard,
    this.initialSearchResultLines,
    this.commentators,
    this.commentaryPaneOpen,
    bool openCommentaryPane = false,
    bool openLeftPane = false,
    bool restoredLeftPane = false,
    bool? splitedView,
    bool? showPageShapeView,
    bool? showFixedPageView,
    super.isPinned,
    super.dedupeKey,
    this.pinpointHighlight,
    this.pinpointHighlightSectionIndex,
    this._linkSelectedLine,
    this.markerReference,
    @visibleForTesting TextBookBloc? blocOverride,
    // מהדורה חלופית מקבלת כותרת טאב עם שם המהדורה, להבחנה מהנוסח הממוזג.
  }) : book = book.withCatalogTitle(),
       _index = initialReadingAnchor?.line ?? index,
       commentaryPaneRequest = ValueNotifier(openCommentaryPane),
       super('') {
    title = _tabTitle(this.book);
    lines = LineScrollController(
      initialAnchor: initialReadingAnchor,
      historyEntryOf: (anchor) => switch (blocState) {
        // בטור אין לאחד שני מיקומים אם תוכן הסימן הדרוש לזיהוי הסעיף חסר.
        final TextBookLoaded state
            when !isOfficialTur(this.book) ||
                _loadedLineAt(state, anchor.line) != null =>
          switch (headingEntryFromTocList(
            anchor.line,
            state.tableOfContents,
          )) {
            null => null,
            final heading => (heading, _turSeifAt(state, anchor)),
          },
        _ => null,
      },
    );
    // קביעת ברירת המחדל של splitedView מההגדרות אם לא סופק
    final bool effectiveSplitedView =
        splitedView ?? ViewModePreferences.splitViewOf(this.book);

    // כשאין בחירה מפורשת, גם פתיחה מהיסטוריה ומקישורים מכבדת את העדפת הספר.
    final savedLegacyView =
        showPageShapeView ?? ViewModePreferences.columnsOf(this.book);
    final savedFixedView =
        showFixedPageView ??
        (showPageShapeView == null
            ? ViewModePreferences.fixedPageOf(this.book)
            : null);
    final effectiveShowPageShapeView = savedLegacyView ?? false;
    final effectiveShowFixedPageView =
        TalmudDafAvailability.isCandidate(this.book) &&
        (savedFixedView ?? false);
    final resolveFixedPageDefault =
        showFixedPageView == null &&
        savedFixedView == null &&
        savedLegacyView == null &&
        TalmudDafAvailability.isCandidate(this.book);

    _lastShowFixedPageView = effectiveShowFixedPageView;
    _lastSplitView = effectiveSplitedView;
    _lastShowPageShapeView = effectiveShowPageShapeView;

    _initialState = TextBookInitial.named(
      this.book,
      _index,
      openLeftPane,
      commentators ?? [],
      hasExplicitCommentators: commentators != null,
      searchText: searchText,
      searchOrigin: searchOrigin,
      searchTemplate: searchTemplate,
      searchOptions: searchOptions,
      alternativeWords: alternativeWords,
      spacingValues: spacingValues,
      searchMode: searchMode,
      searchDistance: searchDistance,
      matchPolicy: matchPolicy,
      initialSearchResultLines: initialSearchResultLines,
      splitedView: effectiveSplitedView,
      showPageShapeView: effectiveShowPageShapeView,
      showFixedPageView: effectiveShowFixedPageView,
      resolveFixedPageDefault: resolveFixedPageDefault,
      resolveReaderViewKind:
          showFixedPageView == null && showPageShapeView == null,
      resolveCommentaryPosition: splitedView == null,
      restoredLeftPane: restoredLeftPane,
      highlightText: highlightText,
      highlightRange: highlightRange,
      permanentHighlightLine: permanentHighlightLine,
      pinpointHighlightIndex:
          pinpointHighlight != null && pinpointHighlight!.isNotEmpty
          ? (pinpointHighlightSectionIndex ?? index)
          : null,
      pinpointHighlightText:
          pinpointHighlight != null && pinpointHighlight!.isNotEmpty
          ? pinpointHighlight
          : null,
    );
    lines.position.addListener(_onReadingPosition);
    // ה‑blocOverride קיים רק לטסטים שצריכים להזריק bloc עם repository מזויף.
    if (blocOverride != null) _bloc = _attachBloc(blocOverride);
  }

  /// כתובת המקום [anchor] בתפריט המיקומים הקודמים: הכותרת שלו, ובטור גם
  /// הסעיף שבתוך הסימן (#7848).
  String describeReadingAnchor(TextBookLoaded state, ReadingAnchor anchor) {
    final ref = refFromTocList(anchor.line, state.tableOfContents);
    final seif = ref.isEmpty ? null : _turSeifAt(state, anchor);
    return seif == null ? ref : '$ref, סעיף $seif';
  }

  String? _turSeifAt(TextBookLoaded state, ReadingAnchor anchor) =>
      turSeifAtAnchor(book, anchor, (line) => _loadedLineAt(state, line));

  static String? _loadedLineAt(TextBookLoaded state, int line) =>
      line >= 0 &&
          line < state.content.length &&
          state.isContentLineLoaded(line)
      ? state.content[line]
      : null;

  static String _tabTitle(TextBook book) => book.versionDisplayTitle == null
      ? book.title
      : '${book.title} (${book.versionDisplayTitle})';

  TextBookBloc _createBloc() {
    final created = _attachBloc(
      TextBookBloc(
        repository: TextBookRepository(fileSystem: FileSystemData.instance),
        initialState: _initialState,
        readingPosition: lines.position,
        linkSelectedLine: linkSelectedLine,
        readingNavigationEpoch: lines.navigationEpoch,
        initialBookmarkHighlight: _initialBookmarkHighlight,
        pageShapeLayout: pageShapeLayout,
      ),
    );
    if (_isDisposed) created.close();
    return created;
  }

  void _onReadingPosition() {
    final position = lines.position.value;
    if (position != null) _index = position.topLine;
  }

  TextBookBloc _attachBloc(TextBookBloc bloc) {
    _stateSubscription = bloc.stream.listen((state) {
      if (state is TextBookLoaded) {
        _lastSplitView = state.showSplitView;
        if (!state.showFixedPageView) {
          _lastShowPageShapeView = state.showPageShapeView;
        }
        _lastShowFixedPageView = state.showFixedPageView;
        // עדכון הכותרת הנוכחית
        if (state.currentTitle != null && state.currentTitle!.isNotEmpty) {
          currentTitle.value = state.currentTitle!;
        }
      }
    });
    return bloc;
  }

  @override
  OpenedTab clone() => TextReadingSnapshot._capture(this).createTab();

  /// לשונית משוכפלת בצורת הדף שומרת לעצמה את המפרשים שהוצגו במקור.
  void detachPageShapeLayout() {
    if (_lastShowPageShapeView) pageShapeLayout.detachFromShared();
  }

  /// Cleanup when the tab is disposed
  @override
  void dispose() {
    _isDisposed = true;
    final correctionTabId = PluginCorrectionSessionService.knownTabIdFor(this);
    if (correctionTabId != null) {
      PluginCorrectionSessionService.instance.removeTab(correctionTabId);
    }
    _stateSubscription?.cancel();
    currentTitle.dispose();
    toggleCommentatorsPaneNotifier.dispose();
    commentaryPaneRequest.dispose();
    openNotesTabNotifier.dispose();
    _personalNotesPaneRequest.dispose();
    navPreviousSegmentNotifier.dispose();
    navNextSegmentNotifier.dispose();
    navPreviousTocNotifier.dispose();
    navNextTocNotifier.dispose();
    navPreviousTopTocNotifier.dispose();
    navNextTopTocNotifier.dispose();
    dynamicCopyRequestNotifier.dispose();
    pageShapePluginController.detach();
    pageShapeLayout.dispose();
    lines.position.removeListener(_onReadingPosition);
    _bloc?.close();
    lines.dispose();
    super.dispose();
  }

  /// משחזר כרטיסייה בפורמט הקיים, כולל שמירות ללא נתוני ספר מקוננים.
  factory TextBookTab.fromJson(Map<String, dynamic> json) {
    final bool shouldOpenLeftPane = resolveRestoredReadingLeftPaneState(json);

    final splitedView = json['splitedView'] as bool?;

    final TextBook restoredBook = json['book'] != null
        ? Book.fromJson(Map<String, dynamic>.from(json['book'])) as TextBook
        : TextBook(title: json['title']);
    // קונפיגורציית החיפוש נטענת מהדיסק: בלעדיה הספר נפתח מחדש עם מסלול
    // המחרוזת הרצופה, וחלונית החיפוש הציגה "אין תוצאות" על חיפוש מורכב.
    final searchState = ReadingTabSearchState.fromJson(json);

    // חמשת שדות ההדגשה. קובץ קיים מגרסה שלא שמרה אותם, או ערך פגום, חייבים
    // ליפול לברירת מחדל ולא לזרוק — כישלון כאן מפיל טאב שלם מהשחזור.
    final rawResultLines = json['initialSearchResultLines'];
    final Set<int>? restoredResultLines = rawResultLines is List
        // רשימה ריקה נשמרת כריקה: "רץ חיפוש ולא נמצאו תוצאות" אינו זהה
        // ל-null שמשמעותו "לא רץ חיפוש מנוע".
        ? rawResultLines.whereType<int>().toSet()
        : null;

    final rawCommentators = json['commentators'];
    // שמירות ישנות כללו מערך ריק גם כשהטאב טרם טען בחירה.
    final commentators =
        rawCommentators is List &&
            rawCommentators.every((value) => value is String) &&
            (rawCommentators.isNotEmpty ||
                json['hasExplicitCommentators'] == true)
        ? List<String>.from(rawCommentators)
        : null;

    final tab = TextBookTab(
      index: json['initalIndex'],
      // `fixedPage` נשמר בגרסאות קודמות לצד העוגן.
      initialReadingAnchor: _anchorWithPage(
        ReadingAnchor.tryFromJson(json['readingAnchor']),
        TalmudDafRef.tryFromJson(json['fixedPage']),
      ),
      book: restoredBook,
      highlightText: json['highlightText'] is String
          ? json['highlightText'] as String
          : '',
      permanentHighlightLine: json['permanentHighlightLine'] is int
          ? json['permanentHighlightLine'] as int
          : null,
      highlightRange: TextHighlightRange.tryFromJson(json['highlightRange']),
      initialSearchResultLines: restoredResultLines,
      pinpointHighlight: json['pinpointHighlight'] is String
          ? json['pinpointHighlight'] as String
          : null,
      pinpointHighlightSectionIndex:
          json['pinpointHighlightSectionIndex'] is int
          ? json['pinpointHighlightSectionIndex'] as int
          : null,
      commentators: commentators,
      commentaryPaneOpen: json['commentaryPaneOpen'] is bool
          ? json['commentaryPaneOpen'] as bool
          : null,
      splitedView: splitedView,
      showPageShapeView: json['showPageShapeView'] ?? false,
      showFixedPageView: json['showFixedPageView'] == true,
      openLeftPane: shouldOpenLeftPane,
      restoredLeftPane: true,
      isPinned: json['isPinned'] ?? false,
      searchText: searchState.searchText,
      searchOrigin: searchState.searchOrigin,
      searchTemplate: searchState.searchTemplate,
      searchOptions: searchState.searchOptions,
      alternativeWords: searchState.alternativeWords,
      spacingValues: searchState.spacingValues,
      searchMode: searchState.searchMode,
      searchDistance: searchState.searchDistance,
      matchPolicy: searchState.matchPolicy,
      markerReference: json['markerReference'] is String
          ? json['markerReference'] as String
          : null,
    )..historySlot = json['historySlot'] as String?;
    tab.lines.restoreHistory(json['navigationHistory']);
    tab.pageShapeLayout.setOverride(
      PageShapeTabLayout.tryFromJson(json['pageShapeLayout']),
    );
    return tab;
  }

  @override
  Map<String, dynamic> toJson() => TextReadingSnapshot._capture(this).toJson();
}

/// מצב הקריאה שמשותף לשכפול ולשמירה, ללא יצירת BLoC.
class TextReadingSnapshot {
  TextReadingSnapshot._capture(TextBookTab tab) {
    final state = tab.blocState;
    _book = tab.book;
    _persistedBook = state is TextBookLoaded ? state.book : tab.book;
    _title = tab.title;
    // גם בתצוגת טקסט נשמר העמוד האחרון; צורת הדף בודקת שהוא עדיין מכיל את השורה.
    _readingAnchor = _anchorWithPage(
      tab.lines.captureAnchor(),
      tab.lines.position.value?.isTarget == true ? null : tab.lastFixedPage,
    );
    _navigationHistory = tab.lines.historyToJson();
    _index = _readingAnchor?.line ?? tab.index;
    // טאב שטרם הוצג (למשל תוצאה נוספת מאיתור) עדיין לא חישב עוגן מהסמן.
    _markerReference = _readingAnchor == null ? tab.markerReference : null;
    _isPinned = tab.isPinned;
    _dedupeKey = tab.dedupeKey;
    _historySlot = tab.historySlot;
    _pageShapeLayout = tab.pageShapeLayout.localLayout;
    _pageShapeShown = tab.pageShapeLayout.shown;
    _showLeftPane = state.showLeftPane;
    _openCommentaryPane = tab.openCommentaryPane;
    _commentators = tab.commentators;
    _commentaryPaneOpen = tab.commentaryPaneOpen;
    _persistedSplitView = tab._lastSplitView;
    _persistedPageShapeView = tab._lastShowPageShapeView;
    _persistedFixedPageView = tab._lastShowFixedPageView;
    _highlightText = tab.highlightText;
    _highlightRange = tab.highlightRange;
    _permanentHighlightLine = tab.permanentHighlightLine;
    _searchResultLines = tab.initialSearchResultLines;
    _pinpointHighlight = tab.pinpointHighlight;
    _pinpointHighlightSectionIndex = tab.pinpointHighlightSectionIndex;

    final (
      text,
      options,
      alternatives,
      spacing,
      mode,
      distance,
      policy,
      origin,
      template,
    ) = switch (state) {
      TextBookLoaded s => (
        s.searchText,
        s.searchOptions,
        s.alternativeWords,
        s.spacingValues,
        s.searchMode,
        s.searchDistance,
        s.matchPolicy,
        s.searchOrigin,
        s.searchTemplate,
      ),
      TextBookInitial s => (
        s.searchText,
        s.searchOptions,
        s.alternativeWords,
        s.spacingValues,
        s.searchMode,
        s.searchDistance,
        s.matchPolicy,
        s.searchOrigin,
        s.searchTemplate,
      ),
      _ => (
        tab.searchText,
        tab.searchOptions,
        tab.alternativeWords,
        tab.spacingValues,
        tab.searchMode,
        tab.searchDistance,
        tab.matchPolicy,
        tab.searchOrigin,
        tab.searchTemplate,
      ),
    };
    _search = ReadingTabSearchState(
      searchText: text,
      searchOrigin: origin,
      searchTemplate: template,
      searchOptions: options,
      alternativeWords: alternatives,
      spacingValues: spacing,
      searchMode: mode,
      searchDistance: distance,
      matchPolicy: policy,
    ).copy();

    if (state is TextBookLoaded) {
      _splitView = state.showSplitView;
      _pageShapeView = state.showPageShapeView;
      _fixedPageView = state.showFixedPageView;
      _commentators =
          state.activeCommentators.isNotEmpty || state.hasExplicitCommentators
          ? state.activeCommentators
          : null;
      _highlightText = state.highlightText;
      _highlightRange = state.highlightRange;
      _permanentHighlightLine = state.permanentHighlightLine;
      _searchResultLines = state.searchResultLines;
      _pinpointHighlight = state.pinpointHighlightText;
      _pinpointHighlightSectionIndex = state.pinpointHighlightIndex;
      _persistedSplitView = state.showSplitView;
      if (!state.showFixedPageView) {
        _persistedPageShapeView = state.showPageShapeView;
      }
      _persistedFixedPageView = state.showFixedPageView;
    } else if (state is TextBookInitial) {
      _splitView = state.splitedView;
      _pageShapeView = state.showPageShapeView;
      _fixedPageView = state.showFixedPageView;
    }
    _commentators = _commentators == null ? null : List.of(_commentators!);
    _searchResultLines = _searchResultLines == null
        ? null
        : Set.of(_searchResultLines!);
  }

  late final TextBook _book;
  late final TextBook _persistedBook;
  late final String _title;
  late final int _index;
  late final ReadingAnchor? _readingAnchor;
  late final String? _markerReference;
  late final Map<String, Object>? _navigationHistory;
  late final bool _isPinned;
  late final String? _dedupeKey;
  late final String? _historySlot;
  late final PageShapeTabLayout? _pageShapeLayout;
  late final PageShapeTabLayout? _pageShapeShown;
  late final bool _showLeftPane;
  late final bool _openCommentaryPane;
  late final ReadingTabSearchState _search;
  List<String>? _commentators;
  late final bool? _commentaryPaneOpen;
  bool? _splitView;
  bool? _pageShapeView;
  bool? _fixedPageView;
  late bool _persistedSplitView;
  late bool _persistedPageShapeView;
  late bool _persistedFixedPageView;
  late String _highlightText;
  TextHighlightRange? _highlightRange;
  int? _permanentHighlightLine;
  Set<int>? _searchResultLines;
  String? _pinpointHighlight;
  int? _pinpointHighlightSectionIndex;

  /// בונה טאב עצמאי ושומר את זהותו הזמנית, שאינה נשמרת לדיסק.
  TextBookTab createTab() {
    final search = _search.copy();
    final tab = TextBookTab(
      book: _book,
      index: _index,
      initialReadingAnchor: _readingAnchor,
      searchText: search.searchText,
      searchOrigin: search.searchOrigin,
      searchTemplate: search.searchTemplate,
      searchOptions: search.searchOptions,
      alternativeWords: search.alternativeWords,
      spacingValues: search.spacingValues,
      searchMode: search.searchMode,
      searchDistance: search.searchDistance,
      matchPolicy: search.matchPolicy,
      highlightText: _highlightText,
      highlightRange: _highlightRange,
      permanentHighlightLine: _permanentHighlightLine,
      initialSearchResultLines: _searchResultLines == null
          ? null
          : Set.of(_searchResultLines!),
      pinpointHighlight: _pinpointHighlight,
      pinpointHighlightSectionIndex: _pinpointHighlightSectionIndex,
      commentators: _commentators == null ? null : List.of(_commentators!),
      commentaryPaneOpen: _commentaryPaneOpen,
      openLeftPane: _showLeftPane,
      restoredLeftPane: true,
      openCommentaryPane: _openCommentaryPane,
      splitedView: _splitView,
      showPageShapeView: (_fixedPageView ?? _persistedFixedPageView)
          ? _persistedPageShapeView
          : _pageShapeView,
      showFixedPageView: _fixedPageView ?? _persistedFixedPageView,
      isPinned: _isPinned,
      dedupeKey: _dedupeKey,
      markerReference: _markerReference,
    )..historySlot = _historySlot;
    tab.lines.restoreHistory(_navigationHistory);
    tab.pageShapeLayout
      ..setOverride(_pageShapeLayout)
      ..noteShown(_pageShapeShown);
    return tab;
  }

  /// שומר את פורמט הטאב הקיים ואת נתוני הספר שהועשרו בזמן הקריאה.
  Map<String, dynamic> toJson() => {
    'title': _title,
    'book': _persistedBook.toJson(),
    'initalIndex': _index,
    if (_readingAnchor != null) 'readingAnchor': _readingAnchor.toJson(),
    'markerReference': ?_markerReference,
    'commentators': _commentators ?? <String>[],
    if (_commentators?.isEmpty ?? false) 'hasExplicitCommentators': true,
    'commentaryPaneOpen': ?_commentaryPaneOpen,
    'splitedView': _persistedSplitView,
    'showPageShapeView': _persistedPageShapeView,
    'showFixedPageView': _persistedFixedPageView,
    'showLeftPane': _showLeftPane,
    'isPinned': _isPinned,
    'type': 'TextBookTab',
    'historySlot': ?_historySlot,
    'pageShapeLayout': ?_pageShapeLayout?.toJson(),
    'navigationHistory': ?_navigationHistory,
    if (_highlightText.isNotEmpty) 'highlightText': _highlightText,
    if (_highlightRange != null) 'highlightRange': _highlightRange!.toJson(),
    'permanentHighlightLine': ?_permanentHighlightLine,
    // null = חיפוש שלא רץ; סט ריק = חיפוש שלא מצא תוצאות.
    if (_searchResultLines != null)
      'initialSearchResultLines': _searchResultLines!.toList(),
    if (_pinpointHighlight != null && _pinpointHighlight!.isNotEmpty)
      'pinpointHighlight': _pinpointHighlight,
    'pinpointHighlightSectionIndex': ?_pinpointHighlightSectionIndex,
    ..._search.toJson(),
  };
}

/// [anchor] עם [page] כ-viewHint, כשאין לו כבר עמוד.
ReadingAnchor? _anchorWithPage(ReadingAnchor? anchor, TalmudDafRef? page) =>
    anchor == null || anchor.viewHint != null || page == null
    ? anchor
    : ReadingAnchor(
        line: anchor.line,
        intraLineFraction: anchor.intraLineFraction,
        alignment: anchor.alignment,
        viewHint: page.viewHint,
      );
