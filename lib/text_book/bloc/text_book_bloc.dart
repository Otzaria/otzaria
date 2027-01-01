import 'package:otzaria/text_book/repository/book_notes_repository.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_default_commentators.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/library/hidden/hidden_titles.dart';

import 'package:otzaria/text_book/utils/view_mode_preferences.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_availability.dart';

import 'dart:async';
import 'dart:math';

import 'package:otzaria/app_report/services/recent_book_opens.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/divine_names/repository/divine_names_repository.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:flutter/scheduler.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/utils/text/text_highlight_range.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/foundation.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/utils/toc_section_range.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/book_common/models/book_sort_order.dart';
import 'package:otzaria/book_common/repository/book_chronology_repository.dart';
import 'package:otzaria/utils/text/ref_helper.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/in_book_search_preferences.dart';
import 'package:otzaria/search/reader_highlight_pattern.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/utils/in_book_search_routing.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/text_book/utils/per_book_display_settings.dart';
import 'package:otzaria/book_common/utils/default_commentators.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_commentary_selection.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';
import 'package:otzaria/tabs/models/tab_page_shape_layout.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/text_book/utils/link_processing.dart';
import 'package:otzaria/text_book/utils/he_categories_enricher.dart';
import 'package:otzaria/book_common/utils/commentator_group_builder.dart';
import 'package:otzaria/text_book/utils/inline_notes_utils.dart' as notes;
import 'package:otzaria/text_book/utils/reading_position.dart';
import 'package:otzaria/text_book/models/content_line_changes.dart';
import 'package:otzaria/text_book/utils/reading_layout.dart';
import 'package:otzaria/utils/file/toc_parser.dart';
import 'package:otzaria/utils/file/markdown_to_otzaria.dart';

class _RetryLinkSelection extends TextBookSelectionEvent {
  const _RetryLinkSelection();
}

class _RetryPendingHighlight extends TextBookSelectionEvent {
  const _RetryPendingHighlight();
}

class _ApplyLinksWindow extends UpdateLinks {
  const _ApplyLinksWindow(
    super.links, {
    required this.window,
    required this.targetBookTitles,
    required this.generation,
    required super.replaceExisting,
    required super.targetBookTitlesSignature,
    super.retainLines,
  });

  final ({int start, int end}) window;
  final List<String>? targetBookTitles;
  final int generation;
}

class TextBookBloc extends Bloc<TextBookEvent, TextBookState> {
  // השאילתה עצמה רצה ב-Isolate, אבל כל טעינה גוררת פענוח התוצאה, מיזוג
  // הקישורים ובנייה מחדש של חלונית המפרשים על ה-thread שמצייר. הסף — ולא
  // גודל החלון — הוא שקובע את התדירות: טעינה כל ~120 שורות במקום כל ~20.
  /// כמה שורות אחורה נטענות סביב הנראה. חייב להיות ≥ [linksReloadThresholdLines].
  /// צורת הדף בודקת לפיו (ולפי הסף) אם יש למפרש פירוש בקטע.
  static const int linkLookBehindLines = 150;

  /// כמה שורות קדימה נטענות סביב הנראה. חייב להיות ≥ [linksReloadThresholdLines],
  /// אחרת שורות בין קצה הכיסוי לנקודת הטעינה יישארו בלי קישורים.
  static const int linkLookAheadLines = 200;

  /// המרחק מקצה החלון הטעון שבו נטענת מנה חדשה. קובע את תדירות הטעינות.
  static const int linksReloadThresholdLines = 120;

  /// כמה שורות מעבר לחלון הטעון נשמרים קישורים שנצברו. חייב להיות
  /// ≥ [linkLookAheadLines], כדי שגלילה חזרה לא תרוקן שורות שכבר נטענו.
  @visibleForTesting
  static const int linksRetainMarginLines = 400;
  static const int _contentLookBehindLines = 120;
  static const int _contentLookAheadLines = 260;
  static const int _contentWarmChunkLines = 640;

  /// תקרת התווים שהחימום משאיר בזיכרון, מעל הספר הטקסטואלי הגדול בספרייה.
  /// ספר עם תמונות מוטמעות נעצר בה, ושאר שורותיו נטענות לפי הגלילה.
  static const int _contentWarmCharBudget = 48 * 1024 * 1024;

  /// תקרה לכל צד של שולי החלון: מעל שוליים טקסטואליים רגילים, אך רק שתיים-שלוש
  /// סריקות עמוד מוטמעות. השורות הגלויות עצמן נטענות תמיד במלואן.
  static const int _contentMarginCharBudget = 8 * 1024 * 1024;
  static const int _warmFlushChunkCount = 8;

  /// ספר קצר מזה לא משוחרר במעבר לרקע — הרווח זניח והשחרור גורר rebuild.
  static const int _releaseContentMinLines = 2000;
  static const int _contentReloadThresholdLines = 60;

  static const Duration _visibleIndicesDebounceDuration = Duration(
    milliseconds: 160,
  );

  /// קצב מרבי לשידור visibleIndices במצב רציף, שבו כמעט כל פריים משנה את
  /// השורה הגלויה בפסקה ממוזגת וגורר rebuild שלה. במצב רגיל אין הגבלה.
  static const Duration _visibleIndicesThrottleInterval = Duration(
    milliseconds: 100,
  );
  static const String _allTargetBookTitlesSignature =
      '__all_target_book_titles__';

  final TextBookRepository repository;
  final BookChronologyRepository _chronologyRepository;
  final Future<String?> Function(
    String title,
    int currentLine, {
    int? categoryId,
    String? fileType,
    BookSource preferSource,
  })
  _quickPreviewLoader;

  /// המיקום הנמדד של הקורא; מקור ה-visibleIndices.
  final ValueListenable<ReadingPosition?>? readingPosition;

  /// מזהה את הניווט הנוכחי כדי לוותר על הדגשה מניווט שהוחלף.
  final ValueListenable<int>? readingNavigationEpoch;

  /// בחירת צורת הדף של הלשונית, שקודמת להגדרות המשותפות בטעינת הקישורים.
  final TabPageShapeLayout? pageShapeLayout;

  /// מזהה הקורא לזיכרון הפריסה ([readingLayoutOf]).
  final Object _readerIdentity = Object();

  final Future<BookProtection> Function(Book book) _protectionLoader;
  final Future<BookNotes> Function(TextBook book) _bookNotesLoader;

  Timer? _debounceTimer;
  Timer? _highlightTimer;

  /// גבול ההמתנה לציוני המפרשים לפני הצגת הטקסט בפתיחה (issue #6610).
  static const _initialLinksWaitLimit = Duration(seconds: 3);

  /// יותר ממסך מלא של השורות הקצרות ביותר (פסוק בגופן קטן).
  static const _initialAnchorLookAheadLines = 60;
  Timer? _initialLinksWaitTimer;

  /// שורות (0-based) סביב נקודת הפתיחה שיש בהן ציוני מפרשים, מכל המפרשים
  /// ומקישורי המשתמש: הקורא ממתין רק כשאחת מהן נראית.
  Set<int> _initialAnchorLines = const {};

  /// בחירת המפרשים של הפתיחה כבר הוחלה, או שהוכרעה כבחירה ריקה.
  bool _openingSelectionResolved = true;
  SearchEngineRequest? _highlightRequest;
  SearchQuerySemantics _highlightSemantics = SearchQuerySemantics.regular;
  VoidCallback? _releaseHighlightPattern;
  int _searchResultRequestId = 0;
  int _linkSelectionRequestId = 0;
  DateTime? _lastVisibleIndicesDispatchAt;
  bool _listeningToReadingPosition = false;
  int? _loadedLinksStart;
  int? _loadedLinksEnd;
  String? _loadedLinksBookTitle;
  String? _loadedLinksTargetBookTitlesSignature;
  ({
    String signature,
    ({int start, int end})? bounds,
    List<String>? targetBookTitles,
  })?
  _appliedLinks;
  String? _loadedContentBookTitle;
  List<({int startLine, int endLine})> _loadedContentRanges = const [];
  List<bool> _loadedContentFlags = const [];
  int? _loadedContentTotalLines;
  ({int startLine, int endLine, bool startTrimmed, bool endTrimmed})?
  _budgetedContentWindow;
  bool _isLoadingContentRange = false;
  bool _pendingContentRangeReload = false;
  bool _isWarmingContentCache = false;
  String? _cachedPageShapeTargetBookTitlesKey;
  List<String>? _cachedPageShapeTargetBookTitles;
  ({TextBook book, List<String> titles})? _pageShapeTargets;
  bool _isLoadingLinks = false;
  String? _linksWorkspaceId;
  ({bool force, Iterable<String>? targetBookTitlesOverride})?
  _pendingLinksReload;
  List<int>? _pendingForceLoadIndices;
  int _linksLoadGeneration = 0;

  /// האם הטאב שמציג את ה-bloc נראה כרגע (ראו [SetTabVisibility]).
  bool _isTabVisible = true;

  /// האם מותר לחמם את מטמון התוכן ברקע (ראו [SetTabVisibility]).
  bool _allowBackgroundWarming = true;

  /// true רק אחרי שטעינת-טווחים הוכחה כעובדת לספר. ספרי מסלול preview/קובץ
  /// אינם ניתנים לשחזור אחרי שחרור — אסור לשחרר את תוכנם.
  bool _supportsContentRangeLoading = false;
  bool _awaitingInitialPageShapeVisibleSync = false;

  /// true אחרי שסרקנו את כל ה-content (ApplyFullBookContent) — מאפשר לדלג
  /// על סריקות עתידיות גם אם 'הערות' לא נוסף ל-availableCommentators.
  bool _inlineNotesFullScanDone = false;
  Set<String> _hiddenCommentatorTitlesCache = const {};
  StreamSubscription<void>? _hiddenSelectionSubscription;
  StreamSubscription<String>? _bookSortOrderSubscription;
  int _commentatorGroupsLoadGeneration = 0;
  int _openingCommentatorsLoadGeneration = 0;
  Completer<void>? _openingCommentatorsReady;
  int _visibilityRefreshGeneration = 0;

  /// טעינה חדשה או איפוס פוסלים את קריאת הציונים הקודמת.
  int _savedAnchorMarkersGeneration = 0;
  Set<TextDisplaySlot>? _anchorSlotsEditedWhileLoading;

  /// הכשל האחרון שנרשם בטעינת המפרשים, כדי שטעינה חוזרת לא תכפיל רשומה.
  String? _loggedCommentatorsFailure;

  BookOpenAttempt? _openAttempt;

  /// בבדיקות ובהרצת פיתוח לא נרשם, כדי לא לכתוב ל-errors.txt של המפתח.
  @visibleForTesting
  static bool logCommentatorsFailuresInDebug = false;

  /// מאפס את סימון סריקת ההערות כשנטען ספר חדש.
  @visibleForTesting
  void resetInlineNotesStateForNewBook() {
    _inlineNotesFullScanDone = false;
  }

  @visibleForTesting
  bool get inlineNotesFullScanDoneForTesting => _inlineNotesFullScanDone;

  /// כל שורות [book] לחיפוש בספר. כשהקורא כבר מחזיק את כולן (נטענו וחוממו)
  /// הן מוחזרות כמות שהן, בלי לקרוא ולפצל שוב את הספר כולו מהמסד.
  Future<List<String>> loadSearchContent(TextBook book) async {
    final current = state;
    if (current is TextBookLoaded &&
        identical(current.book, book) &&
        current.content.isNotEmpty &&
        _loadedContentBookTitle == book.title &&
        _loadedContentTotalLines == current.content.length &&
        _loadedContentFlags.length == current.content.length &&
        !_loadedContentFlags.contains(false)) {
      return current.content;
    }
    return splitContentLines(await repository.getBookContent(book));
  }

  // pinpoint highlight ממתין להחלה כשה-bloc יגיע ל-Loaded
  ({String text, int? sectionIndex, TextHighlightRange? range})?
  _pendingPinpoint;

  // היעד ממתין למדידה של הקורא כדי שלא ייבחר באמצע גלילה.
  int? _pendingLinkSelection;

  @visibleForTesting
  int? get pendingLinkSelectionForTesting => _pendingLinkSelection;

  /// שורה שתודגש כשתוצג בפועל בטאב הפעיל (ראו [HighlightLineWhenVisible]).
  HighlightLineWhenVisible? _pendingHighlight;
  HighlightLineWhenVisible? _activeBookmarkHighlight;

  @visibleForTesting
  int? get pendingHighlightLineForTesting => _pendingHighlight?.line;

  /// עדכוני גופן בזמן טעינה קודמים להעדפות הספר שנקראו מהדיסק.
  final Map<TextTarget, double?> _pendingFontSizes = {};
  List<String>? _pendingOpeningCommentators;

  TextBookBloc({
    required this.repository,
    Future<String?> Function(
      String title,
      int currentLine, {
      int? categoryId,
      String? fileType,
      BookSource preferSource,
    })?
    quickPreviewLoader,
    Future<BookProtection> Function(Book book)? protectionLoader,
    Future<BookNotes> Function(TextBook book)? bookNotesLoader,
    BookChronologyRepository? chronologyRepository,
    required TextBookInitial initialState,
    this.readingPosition,
    int? linkSelectedLine,
    this.readingNavigationEpoch,
    HighlightLineWhenVisible? initialBookmarkHighlight,
    this.pageShapeLayout,
  }) : _pendingLinkSelection = linkSelectedLine,
       _pendingHighlight = initialBookmarkHighlight,
       _quickPreviewLoader =
           quickPreviewLoader ??
           SqliteDataProvider.instance.getBookQuickPreview,
       _protectionLoader =
           protectionLoader ?? BookProtectionRepository.instance.forBook,
       _bookNotesLoader = bookNotesLoader ?? _loadBookNotes,
       _chronologyRepository =
           chronologyRepository ?? BookChronologyRepository.instance,
       super(initialState) {
    on<LoadContent>(_onLoadContent);
    on<UpdateResolvedBookId>(_onUpdateResolvedBookId);
    on<UpdateDivineNames>(_onUpdateDivineNames);
    on<UpdateFontSize>(_onUpdateFontSize);
    on<UpdateBookReadingMetrics>((event, emit) {
      final current = state;
      if (current is! TextBookLoaded) {
        if (event.commentatorsFontSize != null) {
          _pendingFontSizes[TextTarget.commentary] = event.inherit
              ? null
              : event.commentatorsFontSize;
        }
        return;
      }
      emit(
        current.copyWith(
          commentatorsFontSize: event.commentatorsFontSize,
          lineHeight: event.lineHeight,
          clearCommentatorsFontSize:
              event.inherit && event.commentatorsFontSize != null,
          clearLineHeight: event.inherit && event.lineHeight != null,
        ),
      );
    });
    on<ToggleLeftPane>(_onToggleLeftPane);
    on<ToggleSplitView>(_onToggleSplitView);
    on<TogglePageShapeView>(_onTogglePageShapeView);
    on<ToggleFixedPageView>(_onToggleFixedPageView);
    on<UpdateCommentators>(_onUpdateCommentators);
    on<UpdateLinkTypeFilter>(_onUpdateLinkTypeFilter);
    on<ApplyDisplayPatch>(_onApplyDisplayPatch);
    on<ClearDisplayOverrides>(_onClearDisplayOverrides);
    on<ApplySavedAnchorMarkers>(_onApplySavedAnchorMarkers);
    on<ToggleContinuousReadingMode>(_onToggleContinuousReadingMode);
    on<UpdateVisibleIndecies>(_onUpdateVisibleIndecies);
    on<TextBookSelectionEvent>(_onSelectionEvent);
    on<HighlightLine>(_onHighlightLine);
    on<HighlightLineWhenVisible>((event, emit) {
      _pendingHighlight = event;
      _applyPendingHighlight(emit);
    });
    on<ClearHighlightedLine>(_onClearHighlightedLine);
    on<ApplyMarkHighlight>(_onApplyMarkHighlight);
    on<UpdateSearchText>(_onUpdateSearchText);
    on<UpdateSearchResultLines>(_onUpdateSearchResultLines);
    on<ApplyFullBookContent>(_onApplyFullBookContent);
    on<ApplyBookContentRange>(_onApplyBookContentRange);
    on<ApplyBookContentRanges>(_onApplyBookContentRanges);
    on<UpdateSelectedTextForNote>(_onUpdateSelectedTextForNote);
    // המיזוג רץ לעיתים ב-isolate; עיבוד מקבילי מאפשר לאצווה איטית לדרוס
    // אצווה מהירה שהגיעה אחריה, והקישורים שאבדו לא ייטענו שוב (issue #1095).
    on<UpdateLinks>(_onUpdateLinks, transformer: sequential());
    on<SetLinksLoading>(_onSetLinksLoading);
    on<InitialLinksSettled>(_onInitialLinksSettled);
    on<UpdateShownCommentators>(_onUpdateShownCommentators);
    on<UpdateAvailableCommentators>(_onUpdateAvailableCommentators);
    on<RefreshCommentatorVisibility>(_onRefreshCommentatorVisibility);
    on<RefreshLinksForCurrentWindow>(_onRefreshLinksForCurrentWindow);
    on<LoadAllLinksForIndices>(_onLoadAllLinksForIndices);
    on<SetTabVisibility>(_onSetTabVisibility);
    _hiddenSelectionSubscription = const HiddenLibraryStore().visibilityChanges
        .listen((_) => add(const RefreshCommentatorVisibility()));
    _bookSortOrderSubscription = Settings.changes
        .where((key) => key == SettingsRepository.keyBookSortOrder)
        .listen((_) {
          final current = state;
          if (!isClosed && current is TextBookLoaded) {
            // רענון המידע בלבד: הבחירה השמורה אינה נטענת מחדש.
            _loadCommentatorsInBackground(
              current.book,
              restoreSelection: false,
            );
          }
        });
  }

  void _onSetTabVisibility(
    SetTabVisibility event,
    Emitter<TextBookState> emit,
  ) {
    final warmingChanged =
        _allowBackgroundWarming != event.allowBackgroundWarming;
    if (_isTabVisible == event.visible && !warmingChanged) {
      return;
    }
    _isTabVisible = event.visible;
    _allowBackgroundWarming = event.allowBackgroundWarming;
    _syncHighlightPattern();

    final currentState = state;
    if (currentState is! TextBookLoaded) {
      return;
    }

    if (event.visible) {
      _applyPendingHighlight(emit);
      _loadContentRangeInBackground(
        currentState.book,
        currentState.visibleIndices,
      );
      _warmContentCacheInBackground(currentState.book);
    } else {
      final active = _activeBookmarkHighlight;
      if (active != null && (_highlightTimer?.isActive ?? false)) {
        _highlightTimer?.cancel();
        _pendingHighlight ??= active;
        _activeBookmarkHighlight = null;
        emit(currentState.copyWith(clearHighlight: true));
      }
      _releaseContentOutsideWindow(state as TextBookLoaded, emit);
      _releaseLinksOutsideWindow(state as TextBookLoaded, emit);
    }
  }

  void _setHighlightRequest(
    SearchEngineRequest request, {
    SearchQuerySemantics querySemantics = SearchQuerySemantics.regular,
  }) {
    _highlightRequest = request;
    _highlightSemantics = querySemantics;
    _syncHighlightPattern();
  }

  void _syncHighlightPattern() {
    final previousRelease = _releaseHighlightPattern;
    final request = !isClosed && _isTabVisible ? _highlightRequest : null;
    _releaseHighlightPattern = request == null
        ? null
        : retainReaderHighlightPattern(request, _highlightSemantics);
    // Acquire first: reloading the same query must not briefly unpin it.
    previousRelease?.call();
  }

  /// מפנה הפניות מחוץ לחלון; מפרשים וקישורי מקור נשמרים, כי הסנכרון
  /// משתמש גם בקישורים רחוקים מהמיקום הנוכחי.
  void _releaseLinksOutsideWindow(
    TextBookLoaded current,
    Emitter<TextBookState> emit,
  ) {
    final window = _calculateLinksWindow(current.visibleIndices);
    final start = min(window.start, _loadedLinksStart ?? window.start) + 1;
    final end = max(window.end, _loadedLinksEnd ?? window.end) + 1;
    final selected = current.selectedIndices;
    final keptTypes = <String, bool>{};
    bool touchesSelection(Link link) {
      final last = link.index1End ?? link.index1;
      if (last - link.index1 >= selected.length) {
        return selected.any((i) => link.overlapsSourceLines(i + 1, i + 1));
      }
      for (var line = link.index1; line <= last; line++) {
        if (selected.contains(line - 1)) return true;
      }
      return false;
    }

    bool keep(Link link) {
      final type = link.connectionType;
      return (keptTypes[type] ??=
              LinkTypes.isDependentTextLink(type) ||
              LinkTypes.isVirtualSource(type)) ||
          link.overlapsSourceLines(start, end) ||
          (selected.isNotEmpty && touchesSelection(link));
    }

    final kept = [
      for (final link in current.links)
        if (keep(link)) link,
    ];
    if (kept.length == current.links.length) return;
    emit(current.copyWith(links: kept, linksByLine: buildLinksByLineMap(kept)));
  }

  /// משחרר את תוכן הספר של טאב רקע ומשאיר רק חלון סביב המיקום הנוכחי.
  /// אורך הרשימה נשמר (placeholders ריקים) כדי שאינדקסי שורות יישארו תקפים.
  void _releaseContentOutsideWindow(
    TextBookLoaded currentState,
    Emitter<TextBookState> emit,
  ) {
    final content = currentState.content;
    if (!_supportsContentRangeLoading ||
        content.length < _releaseContentMinLines) {
      return;
    }

    final window = _calculateContentWindow(
      currentState,
      currentState.visibleIndices,
    );
    final keepStart = window.startLine.clamp(0, content.length - 1);
    final keepEnd = window.endLine.clamp(0, content.length - 1);

    final flags = _loadedContentFlags;
    var hasLoadedOutsideWindow = false;
    for (var i = 0; i < content.length; i++) {
      if (i >= keepStart && i <= keepEnd) {
        continue;
      }
      if (content[i].isNotEmpty) {
        hasLoadedOutsideWindow = true;
        break;
      }
    }
    if (!hasLoadedOutsideWindow) {
      return;
    }

    final nextContent = List<String>.filled(content.length, '');
    final nextFlags = List<bool>.filled(content.length, false);
    for (var i = keepStart; i <= keepEnd; i++) {
      nextContent[i] = content[i];
      nextFlags[i] = i < flags.length ? flags[i] : content[i].isNotEmpty;
    }

    _loadedContentRanges = [
      for (final range in _loadedContentRanges)
        if (range.startLine <= keepEnd && range.endLine >= keepStart)
          (
            startLine: max(range.startLine, keepStart),
            endLine: min(range.endLine, keepEnd),
          ),
    ];
    _setLoadedContentFlags(currentState.book, nextFlags);

    emit(
      currentState.copyWith(
        content: nextContent,
        contentVersion: currentState.contentVersion + 1,
        loadedLineFlags: _loadedContentFlags,
      ),
    );
  }

  /// מחזירה את הערך האפקטיבי של מצב הרצף לאחר אירוע
  /// [ToggleContinuousReadingMode].
  ///
  /// ספר שלא תומך → תמיד false (גם אם בקשו true ידנית — דרך קיצור מקלדת
  /// או plugin).
  @visibleForTesting
  static bool computeEffectiveContinuousReading({
    required bool requestedEnabled,
    required bool stateSupportsContinuous,
  }) => requestedEnabled && stateSupportsContinuous;

  /// קובעת את הערך של `continuousReadingMode` ב-`emit` של `_onLoadContent`.
  ///
  /// - ספר שלא תומך → תמיד false.
  /// - אם הדגל [preserveFlag] פעיל ו-currentState הוא Loaded → שומרים
  ///   את הערך הקודם של המשתמש.
  /// - אחרת — הגדרת הספר [perBookValue], ובלעדיה ברירת המחדל הגלובלית
  ///   [globalDefault]: כך כבר ה-Loaded הראשון בונה את הפריסה הנכונה.
  @visibleForTesting
  static bool resolvePreservedContinuousReadingMode({
    required bool supportsContinuous,
    required bool preserveFlag,
    required TextBookState? currentState,
    bool globalDefault = false,
    bool? perBookValue,
  }) {
    if (!supportsContinuous) return false;
    if (preserveFlag && currentState is TextBookLoaded) {
      return currentState.continuousReadingMode;
    }
    return perBookValue ?? globalDefault;
  }

  /// האם לשדר עכשיו עדכון `visibleIndices`, או לדלג ולהשאיר את השידור
  /// לטיימר הנגרר. [sinceLastDispatch] הוא `null` כשעוד לא שודר דבר.
  ///
  /// דילוג בטוח: הטיימר הנגרר נדרך מחדש בכל אירוע גלילה, ולכן המיקום הסופי
  /// תמיד משודר אחרי שהגלילה נעצרת.
  ///
  /// משך שלילי נוצר כששעון המערכת הוזז אחורה; בלי המקרה הזה החסימה הייתה
  /// נמשכת עד שהשעון משלים את הפער.
  @visibleForTesting
  static bool shouldDispatchVisibleIndicesNow({
    required Duration? sinceLastDispatch,
    bool continuousReadingMode = true,
    Duration throttleInterval = _visibleIndicesThrottleInterval,
  }) {
    return !continuousReadingMode ||
        sinceLastDispatch == null ||
        sinceLastDispatch.isNegative ||
        sinceLastDispatch >= throttleInterval;
  }

  @visibleForTesting
  static int? expectedInitialPageShapeVisibleIndexForTesting({
    required List<int> visibleIndices,
    required int? selectedIndex,
  }) {
    if (visibleIndices.isNotEmpty) {
      return visibleIndices.first;
    }
    return selectedIndex;
  }

  static const int _initialVisibleSyncTolerance = 2;

  static ({int min, int max}) _visibleBounds(List<int> indices) {
    return (
      min: indices.reduce((a, b) => a < b ? a : b),
      max: indices.reduce((a, b) => a > b ? a : b),
    );
  }

  @visibleForTesting
  static bool isInitialPageShapeVisibleSyncAlignedForTesting({
    required List<int> currentVisibleIndices,
    required int? selectedIndex,
    required List<int> nextVisibleIndices,
  }) {
    final expectedIndex = expectedInitialPageShapeVisibleIndexForTesting(
      visibleIndices: currentVisibleIndices,
      selectedIndex: selectedIndex,
    );
    if (expectedIndex == null || nextVisibleIndices.isEmpty) {
      return true;
    }

    final bounds = _visibleBounds(nextVisibleIndices);
    return expectedIndex >= (bounds.min - _initialVisibleSyncTolerance) &&
        expectedIndex <= (bounds.max + _initialVisibleSyncTolerance);
  }

  static bool _looksLikeStaleInitialStartReport({
    required int? expectedIndex,
    required List<int> nextVisibleIndices,
  }) {
    if (expectedIndex == null || nextVisibleIndices.isEmpty) {
      return false;
    }

    final bounds = _visibleBounds(nextVisibleIndices);
    return expectedIndex > _initialVisibleSyncTolerance &&
        bounds.min <= _initialVisibleSyncTolerance &&
        bounds.max < expectedIndex - _initialVisibleSyncTolerance;
  }

  static List<({int startLine, int endLine})> mergeLoadedContentRanges(
    List<({int startLine, int endLine})> ranges, {
    required int startLine,
    required int endLine,
  }) {
    final normalizedStart = startLine < 0 ? 0 : startLine;
    if (endLine < normalizedStart) {
      return List<({int startLine, int endLine})>.unmodifiable(ranges);
    }

    final sorted = [
      ...ranges,
      (startLine: normalizedStart, endLine: endLine),
    ]..sort((a, b) => a.startLine.compareTo(b.startLine));

    final merged = <({int startLine, int endLine})>[];
    for (final range in sorted) {
      if (merged.isEmpty) {
        merged.add(range);
        continue;
      }

      final last = merged.last;
      if (range.startLine <= last.endLine + 1) {
        merged[merged.length - 1] = (
          startLine: last.startLine,
          endLine: range.endLine > last.endLine ? range.endLine : last.endLine,
        );
        continue;
      }

      merged.add(range);
    }

    return List<({int startLine, int endLine})>.unmodifiable(merged);
  }

  static bool isContentWindowSufficient({
    required List<({int startLine, int endLine})> loadedRanges,
    required int startLine,
    required int endLine,
    required int reloadThresholdLines,
    int? totalLines,
  }) {
    if (loadedRanges.isEmpty) {
      return false;
    }

    for (final range in loadedRanges) {
      // חלון שנטען זה עתה מספיק עד שהגלילה מתקרבת לקצהו; אין מה לטעון לפני
      // תחילת הספר או אחרי סופו.
      final hasStartMargin =
          range.startLine == 0 ||
          range.startLine <= startLine + reloadThresholdLines;
      final hasEndMargin =
          (totalLines != null && range.endLine >= totalLines - 1) ||
          range.endLine >= endLine - reloadThresholdLines;
      if (hasStartMargin && hasEndMargin) return true;
    }

    return false;
  }

  @visibleForTesting
  static int? nextWarmContentStartForTesting({
    required List<({int startLine, int endLine})> loadedRanges,
    required int totalLines,
  }) {
    if (totalLines <= 0) {
      return null;
    }
    if (loadedRanges.isEmpty) {
      return 0;
    }

    var nextStart = 0;
    for (final range in loadedRanges) {
      if (nextStart < range.startLine) {
        return nextStart;
      }
      if (nextStart <= range.endLine) {
        nextStart = range.endLine + 1;
        if (nextStart >= totalLines) {
          return null;
        }
      }
    }

    return nextStart < totalLines ? nextStart : null;
  }

  @visibleForTesting
  static int? nextWarmContentStartNearViewportForTesting({
    required List<({int startLine, int endLine})> loadedRanges,
    required int totalLines,
    required List<int> visibleIndices,
    required int chunkLines,
  }) {
    if (totalLines <= 0) {
      return null;
    }

    if (loadedRanges.isEmpty) {
      return 0;
    }

    final firstVisible = visibleIndices.isEmpty ? 0 : visibleIndices.first;
    final lastVisible = visibleIndices.isEmpty
        ? firstVisible
        : visibleIndices.last;

    ({int startLine, int endLine})? anchorRange;
    for (final range in loadedRanges) {
      final overlapsViewport =
          range.startLine <= lastVisible && range.endLine >= firstVisible;
      if (overlapsViewport) {
        anchorRange = range;
        break;
      }
    }

    if (anchorRange == null) {
      return nextWarmContentStartForTesting(
        loadedRanges: loadedRanges,
        totalLines: totalLines,
      );
    }

    final forwardStart = anchorRange.endLine + 1;
    if (forwardStart < totalLines) {
      return forwardStart;
    }

    if (anchorRange.startLine > 0) {
      final backwardStart = anchorRange.startLine - chunkLines;
      return backwardStart < 0 ? 0 : backwardStart;
    }

    return nextWarmContentStartForTesting(
      loadedRanges: loadedRanges,
      totalLines: totalLines,
    );
  }

  @visibleForTesting
  static ({bool shouldIgnore, bool shouldDispatchImmediately})
  classifyRawPositionsDuringInitialPageShapeVisibleSyncForTesting({
    required bool awaitingInitialPageShapeVisibleSync,
    required bool showPageShapeView,
    required List<int> currentVisibleIndices,
    required int? selectedIndex,
    required List<int> nextVisibleIndices,
  }) => _classifyRawPositionsDuringInitialPageShapeVisibleSync(
    awaitingInitialPageShapeVisibleSync: awaitingInitialPageShapeVisibleSync,
    showPageShapeView: showPageShapeView,
    currentVisibleIndices: currentVisibleIndices,
    selectedIndex: selectedIndex,
    nextVisibleIndices: nextVisibleIndices,
  );

  static ({bool shouldIgnore, bool shouldDispatchImmediately})
  _classifyRawPositionsDuringInitialPageShapeVisibleSync({
    required bool awaitingInitialPageShapeVisibleSync,
    required bool showPageShapeView,
    required List<int> currentVisibleIndices,
    required int? selectedIndex,
    required List<int> nextVisibleIndices,
  }) {
    if (!awaitingInitialPageShapeVisibleSync ||
        !showPageShapeView ||
        nextVisibleIndices.isEmpty) {
      return (
        shouldIgnore: false,
        shouldDispatchImmediately: false,
      );
    }

    final isAligned = isInitialPageShapeVisibleSyncAlignedForTesting(
      currentVisibleIndices: currentVisibleIndices,
      selectedIndex: selectedIndex,
      nextVisibleIndices: nextVisibleIndices,
    );
    final expectedIndex = expectedInitialPageShapeVisibleIndexForTesting(
      visibleIndices: currentVisibleIndices,
      selectedIndex: selectedIndex,
    );
    final shouldIgnore =
        !isAligned &&
        _looksLikeStaleInitialStartReport(
          expectedIndex: expectedIndex,
          nextVisibleIndices: nextVisibleIndices,
        );
    return (
      shouldIgnore: shouldIgnore,
      shouldDispatchImmediately: !shouldIgnore,
    );
  }

  void _setAwaitingInitialPageShapeVisibleSync(bool value) {
    _pageShapeTargets = null;
    _awaitingInitialPageShapeVisibleSync = value;
  }

  @visibleForTesting
  static List<Link> mergeLinksForTesting(
    List<Link> existing,
    List<Link> incoming,
  ) => mergeLinksByIdentity(existing, incoming);

  @visibleForTesting
  static List<String> buildPreviewLinesForTesting(
    String previewContent,
    int previewStartLine,
  ) => buildPreviewLines(previewContent, previewStartLine);

  Future<void> _onLoadContent(
    LoadContent event,
    Emitter<TextBookState> emit,
  ) async {
    TextBook book;
    Future<EnrichedBookData>? enrichment;
    String searchText;
    Object? searchTextSource;
    String highlightText = '';
    TextHighlightRange? highlightRange;
    int? permanentHighlightLine;
    Map<String, Map<String, bool>> searchOptions = {};
    Map<int, List<String>> alternativeWords = {};
    Map<String, String> spacingValues = {};
    SearchMode searchMode = SearchMode.exact;
    int searchDistance = 0;
    SearchMatchPolicy matchPolicy = SearchMatchPolicy.standard;
    var searchOrigin = InBookSearchOrigin.inBook;
    InBookSearchTemplate? searchTemplate;
    Set<int>? searchResultLines;
    ({int line, int requestId, bool isInitial})? searchResultNavigation;
    bool showLeftPane;
    // פתיחה חדשה בלי חיפוש: ספר בלי תוכן עניינים אינו פותח את חלונית הניווט.
    var leftPaneNeedsToc = false;
    List<String> commentators;
    bool hasExplicitCommentators;
    late final List<int> visibleIndices;

    bool initialShowPageShapeView = false;
    bool initialShowFixedPageView = false;
    bool resolveFixedPageDefault = false;
    bool resolveReaderViewKind = false;
    bool resolveCommentaryPosition = false;
    int? pinpointHighlightIndex;
    String? pinpointHighlightText;

    List<String> existingAvailableCommentators = const [];
    Set<String> existingUnresolvedCommentators = const {};
    List<CommentatorGroup> existingCommentatorGroups = const [];
    var existingCommentatorsLoaded = false;
    var existingCommentatorsLoadSucceeded = false;

    if (state is TextBookLoaded && event.preserveState) {
      final currentState = state as TextBookLoaded;
      book = currentState.book;
      searchText = currentState.searchText;
      searchTextSource = currentState.searchTextSource;
      highlightText = currentState.highlightText;
      highlightRange = currentState.highlightRange;
      permanentHighlightLine = currentState.permanentHighlightLine;
      searchOptions = currentState.searchOptions;
      alternativeWords = currentState.alternativeWords;
      spacingValues = currentState.spacingValues;
      searchMode = currentState.searchMode;
      searchDistance = currentState.searchDistance;
      matchPolicy = currentState.matchPolicy;
      searchOrigin = currentState.searchOrigin;
      searchTemplate = currentState.searchTemplate;
      searchResultLines = currentState.searchResultLines;
      showLeftPane = currentState.showLeftPane;
      commentators = currentState.activeCommentators;
      hasExplicitCommentators = currentState.hasExplicitCommentators;
      visibleIndices = currentState.visibleIndices;
      initialShowPageShapeView = currentState.showPageShapeView;
      initialShowFixedPageView = currentState.showFixedPageView;
      existingAvailableCommentators = currentState.availableCommentators;
      existingUnresolvedCommentators = currentState.unresolvedCommentators;
      existingCommentatorGroups = currentState.commentatorGroups;
      existingCommentatorsLoaded = currentState.commentatorsLoaded;
      existingCommentatorsLoadSucceeded =
          currentState.commentatorsLoadSucceeded;
      pinpointHighlightIndex = currentState.pinpointHighlightIndex;
      pinpointHighlightText = currentState.pinpointHighlightText;
    } else if (state is TextBookInitial) {
      resetInlineNotesStateForNewBook();

      final initial = state as TextBookInitial;
      hasExplicitCommentators = initial.hasExplicitCommentators;
      book = initial.book;
      searchText = initial.searchText;
      highlightText = initial.highlightText;
      highlightRange = initial.highlightRange;
      permanentHighlightLine = initial.permanentHighlightLine;
      searchOptions = initial.searchOptions;
      alternativeWords = initial.alternativeWords;
      spacingValues = initial.spacingValues;
      searchMode = initial.searchMode;
      searchDistance = initial.searchDistance;
      matchPolicy = initial.matchPolicy;
      searchOrigin = initial.searchOrigin;
      searchTemplate = initial.searchTemplate;
      searchResultLines = initial.initialSearchResultLines;
      showLeftPane = initial.showLeftPane;
      leftPaneNeedsToc = !initial.restoredLeftPane && searchText.trim().isEmpty;
      commentators = initial.commentators;
      final startIndex = event.startIndex ?? initial.index;
      visibleIndices = [startIndex < 0 ? 0 : startIndex];
      if (searchText.trim().isNotEmpty) {
        searchResultNavigation = (
          line: visibleIndices.first,
          requestId: ++_searchResultRequestId,
          isInitial: true,
        );
      }
      initialShowPageShapeView = initial.showPageShapeView;
      initialShowFixedPageView = initial.showFixedPageView;
      resolveFixedPageDefault = initial.resolveFixedPageDefault;
      resolveReaderViewKind = initial.resolveReaderViewKind;
      resolveCommentaryPosition = initial.resolveCommentaryPosition;
      pinpointHighlightIndex = initial.pinpointHighlightIndex;
      pinpointHighlightText = initial.pinpointHighlightText;

      emit(
        TextBookLoading(
          book,
          visibleIndices.first,
          initial.showLeftPane,
          initial.commentators,
        ),
      );
      _openAttempt = RecentBookOpens.instance.start(book, BookOpenKind.text);
    } else if (!event.preserveState) {
      if (state is TextBookLoaded) {
        emit(state);
      }
      return;
    } else {
      return;
    }

    // במקביל לטעינת התוכן, כדי שה-UI יקבל את ההגבלה כבר במצב ה-Loaded.
    // גם בטעינה-מחדש: הספרייה עשויה להתעדכן בינתיים.
    final protectionFuture = _protectionLoader(book);
    // ציוני המפרשים השמורים לספר (#7663) נקראים במקביל לתוכן. כש"שמירת
    // התאמות לכל ספר" דלוקה הם חלק מקובץ הספר שנטען למטה.
    TextDisplayLayer? savedAnchorMarkers;
    final anchorMarkersGeneration = ++_savedAnchorMarkersGeneration;
    _anchorSlotsEditedWhileLoading = {};
    final perBookSettingsEnabled =
        Settings.getValue<bool>(SettingsRepository.keyEnablePerBookSettings) ??
        false;
    final savedAnchorMarkersFuture = perBookSettingsEnabled
        ? null
        : loadPerBookAnchorMarkers(book).then(
            (layer) => savedAnchorMarkers = layer,
            onError: (Object _) => TextDisplayLayer.empty,
          );
    // ההערות מהמסד קובעות אם 'הערות' זמין כבר ב-emit הראשון. כשל בהן נכשל
    // את הטעינה (TextBookError) כשהן נדרשות למטה, ולא כשגיאה לא-מטופלת.
    final bookNotesFuture = _bookNotesLoader(book);
    bookNotesFuture.then<void>((_) {}, onError: (Object _) {});

    // ספר שנפתח עם חיפוש פעיל (מתוצאות חיפוש או טאב משוחזר): מזינים ברקע את
    // תבנית ההדגשה מבוססת-האינדקס, במקביל לטעינת התוכן — כך הרינדור מדגיש
    // את הווריאנטים שהחיפוש באמת התאים (שגיאות כתיב, קידומות, חלק ממילה).
    // אחרי חיפוש טרי זו פגיעת מטמון; הערך האמיתי הוא טאבים משוחזרים, שבהם
    // אף חיפוש לא רץ דרך ה-gateway בהפעלה הנוכחית.
    _setHighlightRequest(
      SearchEngineRequest(
        query: searchText,
        facets: const [],
        searchMode: searchMode,
        distance: searchDistance,
        customSpacing: spacingValues,
        alternativeWords: alternativeWords,
        searchOptions: searchOptions,
        anyOrder: matchPolicy.anyOrder,
      ),
      querySemantics: matchPolicy.querySemantics,
    );

    try {
      _openAttempt?.phase('content');
      final requiresRenderedToc = _requiresWholeBookContent(book);
      final tocFuture = requiresRenderedToc
          ? null
          : repository.getTableOfContents(book);
      // אם טעינת התוכן נכשלת לפני ההמתנה לו, שגיאתו לא תיזרק כלא-מטופלת.
      tocFuture?.ignore();
      final editionHiddenLinesFuture = book.versionTitle == null
          ? null
          : (repository.getEditionHiddenLines(book)..ignore());

      List<String>? contentLines;
      List<bool>? loadedLineFlags;
      if (state is TextBookLoaded && event.preserveState) {
        contentLines = (state as TextBookLoaded).content;
        loadedLineFlags = _loadedContentFlags;
      } else if (requiresRenderedToc) {
        final content = await repository.getBookContent(book);
        contentLines = await splitContentLines(content);
        loadedLineFlags = List<bool>.filled(contentLines.length, true);
        _setLoadedContentFlags(book, loadedLineFlags);
        _markLoadedContentRange(
          book,
          0,
          contentLines.isEmpty ? 0 : contentLines.length - 1,
          totalLines: contentLines.length,
        );
      } else {
        final initialRange = await _loadContentWindow(
          book,
          startLine: visibleIndices.first - _contentLookBehindLines,
          firstVisible: visibleIndices.first,
          lastVisible: visibleIndices.first,
          endLine: visibleIndices.first + _contentLookAheadLines,
        );

        if (initialRange != null) {
          contentLines = _contentWithAppliedRange(initialRange);
          loadedLineFlags = _loadedContentFlagsWithAppliedRange(initialRange);
          _setLoadedContentFlags(book, loadedLineFlags);
          _markLoadedContentRange(
            book,
            initialRange.startLine,
            initialRange.endLine,
            totalLines: initialRange.totalLines,
          );
          _supportsContentRangeLoading = true;
        } else {
          final preview = await _quickPreviewLoader(
            book.title,
            visibleIndices.first,
            categoryId: book.categoryId,
            fileType: book.fileType,
            preferSource: book.source,
          );

          if (preview != null && preview.isNotEmpty) {
            final previewStartLine = (visibleIndices.first - 10).clamp(
              0,
              visibleIndices.first,
            );
            contentLines = buildPreviewLines(preview, previewStartLine);
            loadedLineFlags = _buildPreviewLoadedLineFlags(
              preview,
              previewStartLine,
            );
            _setLoadedContentFlags(book, loadedLineFlags);
            _markLoadedContentRange(
              book,
              previewStartLine,
              contentLines.isEmpty ? previewStartLine : contentLines.length - 1,
            );
            _loadFullBookInBackground(book);
          }
        }
      }

      if (contentLines == null) {
        final content = await repository.getBookContent(book);
        contentLines = await splitContentLines(content);
        loadedLineFlags = List<bool>.filled(contentLines.length, true);
        _setLoadedContentFlags(book, loadedLineFlags);
        _markLoadedContentRange(
          book,
          0,
          contentLines.isEmpty ? 0 : contentLines.length - 1,
          totalLines: contentLines.length,
        );
      }

      loadedLineFlags ??= _loadedContentFlags;
      _openAttempt?.phase('toc');

      // Markdown מוצג מ-HTML מומר, ולכן ה-TOC שלו נגזר מאותן שורות מוצגות;
      // TOC שמור מתייחס לשורות המקור ולא יוכל לנווט בתוכן הזה.
      final editionHiddenLines =
          await editionHiddenLinesFuture ?? const <int>{};
      // כותרת מוסתרת אינה ממה שבמהדורה, ולכן גם לא ב-TOC שלה.
      final tableOfContents = tocWithoutLines(
        requiresRenderedToc
            ? TocParser.parseEntriesFromContent(contentLines.join('\n'))
            : await tocFuture ?? const <TocEntry>[],
        editionHiddenLines,
      );

      String? currentTitle;
      if (visibleIndices.isNotEmpty) {
        try {
          currentTitle = await refFromIndex(
            visibleIndices.first,
            Future.value(tableOfContents),
          );
        } catch (_) {
          currentTitle = null;
        }
      }

      _openAttempt?.phase('bookInfo');
      final displayPolicy = SettingsRepository().loadTextDisplayPolicy();
      final isTanach = await FileSystemData.instance.isTanachBook(
        book.title,
        categoryId: book.categoryId,
        fileType: book.fileType,
      );
      final perBookSettings = perBookSettingsEnabled
          ? await TextBookPerBookSettings.load(book)
          : null;
      if (resolveReaderViewKind || resolveCommentaryPosition) {
        final groupsLoad = TalmudDafAvailability.loadGroupsForReader(book);
        if (groupsLoad != null) await groupsLoad;
      }
      if (resolveReaderViewKind) {
        final fixed = ViewModePreferences.fixedPageOf(book);
        final columns = ViewModePreferences.columnsOf(book);
        initialShowFixedPageView = fixed == true;
        initialShowPageShapeView = columns == true;
        resolveFixedPageDefault =
            fixed == null &&
            columns == null &&
            TalmudDafAvailability.isCandidate(book);
      }
      final bookDisplayLayer =
          perBookSettings?.effectiveDisplayLayer ?? TextDisplayLayer.empty;
      if (initialShowFixedPageView || resolveFixedPageDefault) {
        // ספר שנפתח מקישור מגיע בלי מזהה, וצורת הדף מזהה מסכת לפיו.
        if (book.id == null && TalmudDafAvailability.isCandidate(book)) {
          enrichment = enrichHeCategories(book);
          final id = (await enrichment).resolvedId;
          if (id != null) book = book.copyWith(id: id);
        }
        initialShowFixedPageView = await TalmudDafAvailability.canOpen(
          book,
          tableOfContents,
        );
        if (!initialShowFixedPageView) {
          initialShowPageShapeView =
              initialShowPageShapeView ||
              ViewModePreferences.fallbackColumnsOf(book) == true;
        }
      }
      final initialLinksWait = Stopwatch();
      final initialAnchorLinesFuture =
          !event.loadCommentators ||
              event.preserveState ||
              readingPosition == null ||
              book.versionTitle != null ||
              visibleIndices.isEmpty ||
              initialShowPageShapeView ||
              initialShowFixedPageView ||
              !TextDisplayResolver.resolve(
                slot: TextDisplaySlot.root,
                layers: [
                  savedAnchorMarkers ?? bookDisplayLayer,
                  ...displayPolicy.layersFor(isTanach: isTanach),
                ],
              ).showAnchorMarkers
          ? null
          : _anchorLinesNear(book, visibleIndices.first);
      if (initialAnchorLinesFuture != null) initialLinksWait.start();

      final supportsContinuousReading = await repository
          .supportsContinuousReadingMode(book);

      // טעינה מחדש בשינוי גופן/ניקוד (preserveFlag) שומרת את בחירת המשתמש;
      // פתיחה ואיפוס הגדרות הספר — הגדרת הספר או ברירת המחדל.
      final defaultContinuousReading =
          Settings.getValue<bool>('key-continuous-reading-mode') ?? false;
      final effectiveContinuousReading = resolvePreservedContinuousReadingMode(
        supportsContinuous: supportsContinuousReading,
        preserveFlag: event.preserveContinuousReadingMode,
        currentState: state,
        globalDefault: defaultContinuousReading,
        perBookValue: perBookSettings?.continuousReadingMode,
      );
      if (effectiveContinuousReading &&
          _supportsContentRangeLoading &&
          !(state is TextBookLoaded && event.preserveState) &&
          visibleIndices.isNotEmpty) {
        _openAttempt?.phase('initialItems');
        await _loadInitialItemRange(
          book,
          contentLines,
          loadedLineFlags,
          tableOfContents,
          editionHiddenLines,
          visibleIndices.first,
        );
      }
      const List<Link> emptyLinks = [];
      const List<Link> emptyVisibleLinks = [];

      _listenToReadingPosition();

      _setAwaitingInitialPageShapeVisibleSync(
        initialShowPageShapeView || initialShowFixedPageView,
      );

      var initialShowLeftPane = !event.forceCloseLeftPane && showLeftPane;
      if (initialShowLeftPane && leftPaneNeedsToc && tableOfContents.isEmpty) {
        try {
          final structures = await DatabaseLibraryProvider.instance
              .getAlternativeStructuresForBook(book);
          initialShowLeftPane = structures.isNotEmpty;
        } catch (error) {
          // כשל בבדיקת כותרות חלופיות משאיר את ברירת המחדל של החלונית.
          debugPrint('בדיקת כותרות חלופיות נכשלה: $error');
        }
      }
      _openAttempt?.phase('hiddenCommentators');
      _hiddenCommentatorTitlesCache = await currentHiddenBookTitles();
      _openAttempt?.phase('protection');
      final protection = await protectionFuture;
      _openAttempt?.phase('bookNotes');
      final bookNotes = await bookNotesFuture;
      _openAttempt?.phase('anchorLines');
      final initialAnchorLines = await initialAnchorLinesFuture;
      if (emit.isDone || isClosed) return;
      _openAttempt?.phase('emit');
      final latest = state;
      final latestLoaded = event.preserveState && latest is TextBookLoaded
          ? latest
          : null;
      if (latestLoaded != null) {
        commentators = latestLoaded.activeCommentators;
        hasExplicitCommentators = latestLoaded.hasExplicitCommentators;
      }
      final savedLayer = perBookSettingsEnabled
          ? bookDisplayLayer
          : savedAnchorMarkers;
      var effectiveBookDisplayLayer =
          latestLoaded?.bookDisplayLayer ?? TextDisplayLayer.empty;
      if (anchorMarkersGeneration == _savedAnchorMarkersGeneration &&
          savedLayer != null) {
        effectiveBookDisplayLayer = _keepEditedAnchorMarkers(
          savedLayer,
          effectiveBookDisplayLayer,
        );
        _anchorSlotsEditedWhileLoading = null;
      }
      // עקיפות שנערכו או אופסו בזמן הטעינה נשמרות מהמצב העדכני.
      final displayOverrides =
          (latestLoaded?.displayOverrides ?? TextDisplayLayer.empty).mapPatches(
            (slot, patch) => slot.target == TextTarget.body
                ? patch.copyWith(
                    clearNikud: !event.preserveRemoveNikud,
                    clearTeamim: !event.preserveRemoveNikud,
                    clearPunctuation: !event.preserveRemovePunctuation,
                  )
                : patch,
          );
      if (_pendingOpeningCommentators case final selection?) {
        commentators = selection;
        hasExplicitCommentators = true;
      }
      commentators = _withoutHiddenCommentators(commentators);
      existingAvailableCommentators = _withoutHiddenCommentators(
        existingAvailableCommentators,
      );
      existingCommentatorGroups = _withoutHiddenGroups(
        existingCommentatorGroups,
      );
      final savedPosition = resolveCommentaryPosition
          ? ViewModePreferences.positionOf(book)
          : null;
      final legacyBelow = perBookSettings?.commentatorsBelow;
      final initialSplitView =
          savedPosition ??
          (!event.preserveState &&
                  legacyBelow != null &&
                  ViewModePreferences.positionOf(book) == null
              ? !legacyBelow
              : event.showSplitView);
      TextBookLoaded loadedState = TextBookLoaded(
        book: book,
        protection: protection,
        bookNotes: bookNotes,
        editionHiddenLines: editionHiddenLines,
        content: contentLines,
        contentVersion: contentLines.isEmpty ? 0 : 1,
        links: emptyLinks,
        linksByLine: const {},
        availableCommentators: existingAvailableCommentators,
        unresolvedCommentators: existingUnresolvedCommentators,
        commentatorsLoaded: existingCommentatorsLoaded,
        commentatorsLoadSucceeded: existingCommentatorsLoadSucceeded,
        tableOfContents: tableOfContents,
        fontSize: _pendingFontSizes[TextTarget.body] ?? event.fontSize,
        commentatorsFontSize:
            _pendingFontSizes.containsKey(TextTarget.commentary)
            ? _pendingFontSizes[TextTarget.commentary]
            : event.preserveCommentatorsFontSize && latest is TextBookLoaded
            ? latest.commentatorsFontSize
            : perBookSettings?.commentatorsFontSize,
        lineHeight: perBookSettings?.lineHeight,
        showLeftPane: initialShowLeftPane,
        showSplitView: initialSplitView,
        showPageShapeView:
            initialShowPageShapeView && !initialShowFixedPageView,
        showFixedPageView: initialShowFixedPageView,
        activeCommentators: commentators,
        hasExplicitCommentators: hasExplicitCommentators,
        commentatorGroups: existingCommentatorGroups,
        isTanach: isTanach,
        displayPolicy: displayPolicy,
        bookDisplayLayer: effectiveBookDisplayLayer,
        displayOverrides: displayOverrides,
        supportsContinuousReadingMode: supportsContinuousReading,
        continuousReadingMode: effectiveContinuousReading,
        loadedLineFlags: loadedLineFlags,
        // בלי בחירת מפרשים הקישורים נטענים רק אחרי שהבחירה נפתרה (ראה למטה),
        // והחלונית מציגה "טוען" עד אז ולא "לא נמצאו" (issue #1130).
        linksLoading: event.loadCommentators && commentators.isEmpty,
        visibleIndices: visibleIndices,
        searchText: searchText,
        searchTextSource: searchTextSource,
        searchOptions: searchOptions,
        alternativeWords: alternativeWords,
        spacingValues: spacingValues,
        searchMode: searchMode,
        searchDistance: searchDistance,
        matchPolicy: matchPolicy,
        searchOrigin: searchOrigin,
        searchTemplate: searchTemplate,
        // נזרע כאן ולא בחלונית: החלונית נבנית רק כשנפתחת, וההדגשה בספר
        // חייבת להיות זהה לפניה ואחריה.
        searchWholeWord: InBookSearchPreferences.resolveWholeWord(
          isSimpleSearch: InBookSearchRouting.canRunAsSimpleSearch(
            searchMode: searchMode,
            distance: searchDistance,
            searchOptions: searchOptions,
            alternativeWords: alternativeWords,
            spacingValues: spacingValues,
            matchPolicy: matchPolicy,
          ),
        ),
        searchResultLines: searchResultLines,
        searchResultNavigation: searchResultNavigation,
        readerIdentity: _readerIdentity,
        currentTitle: currentTitle,
        visibleLinks: emptyVisibleLinks,
        selectedLinkTypes: _loadSelectedLinkTypes(),
        selectedTextForNote: state is TextBookLoaded
            ? (state as TextBookLoaded).selectedTextForNote
            : null,
        selectedTextStart: state is TextBookLoaded
            ? (state as TextBookLoaded).selectedTextStart
            : null,
        selectedTextEnd: state is TextBookLoaded
            ? (state as TextBookLoaded).selectedTextEnd
            : null,
        highlightText: _pendingPinpoint?.text ?? highlightText,
        highlightRange: _pendingPinpoint != null
            ? _pendingPinpoint!.range
            : highlightRange,
        permanentHighlightLine: _pendingPinpoint != null
            ? _pendingPinpoint!.sectionIndex
            : permanentHighlightLine,
        pinpointHighlightIndex: pinpointHighlightIndex,
        pinpointHighlightText: pinpointHighlightText,
      );

      // סריקה סינכרונית של ה-content שכבר בזיכרון לזיהוי הערות inline
      // לפני ה-emit הראשון. מסלולי preview/range מקבלים הרחבה הדרגתית
      // דרך ApplyBookContentRange / ApplyFullBookContent (ראה
      // _withInlineNotesCommentator).
      if (notes.hasInlineNotes(contentLines, dbNotes: bookNotes)) {
        loadedState = _attachInlineNotesCommentator(loadedState);
      }

      _initialLinksWaitTimer?.cancel();
      _openingSelectionResolved =
          !event.loadCommentators || hasExplicitCommentators;
      if (initialAnchorLines != null) {
        _initialAnchorLines = initialAnchorLines;
        final remainingWait = _initialLinksWaitLimit - initialLinksWait.elapsed;
        if (_initialAnchorLines.isNotEmpty && remainingWait > Duration.zero) {
          loadedState = loadedState.copyWith(awaitingInitialLinks: true);
          _initialLinksWaitTimer = Timer(remainingWait, () {
            if (!isClosed) add(const InitialLinksSettled());
          });
        }
      }

      _pendingOpeningCommentators = null;
      emit(loadedState);
      _openAttempt?.finish(BookOpenOutcome.loaded);
      // מיקום שפורסם לפני הטעינה (ניווט לטאב באמצע LoadContent) לא שודר.
      _onReadingPosition();

      _pendingPinpoint = null;
      _pendingFontSizes.clear();

      _resetLoadedLinksWindow(book);

      _loadContentRangeInBackground(book, visibleIndices);
      _warmContentCacheInBackground(book);

      // טעינת קישורים לפני שבחירת המפרשים ידועה יוצאת בלי יעדים, וחלונית
      // המפרשים מציגה לרגע "לא נמצאו מפרשים" עד לטעינה החוזרת (issue #1130).
      if (!event.loadCommentators || commentators.isNotEmpty) {
        _loadLinksInBackground(book, visibleIndices);
      }

      if (event.loadCommentators) {
        _loadCommentatorsInBackground(book);
      }

      _enrichHeCategoriesInBackground(book, enrichment);
      _loadDivineNamesInBackground(book);
      if (savedLayer == null) {
        savedAnchorMarkersFuture?.then((layer) {
          if (!isClosed) {
            add(ApplySavedAnchorMarkers(book, layer, anchorMarkersGeneration));
          }
        });
      }
    } catch (e, st) {
      if (anchorMarkersGeneration == _savedAnchorMarkersGeneration) {
        _anchorSlotsEditedWhileLoading = null;
      }
      debugPrint('Error loading textbook: $e\n$st');
      RecentBookOpens.instance.logLoadError(
        book,
        BookOpenKind.text,
        e,
        stackTrace: st,
        details: {'index': visibleIndices.firstOrNull?.toString()},
      );
      _openAttempt?.finish(BookOpenOutcome.failed);
      if (state is TextBookInitial) {
        final initial = state as TextBookInitial;
        emit(
          TextBookError(
            e.toString(),
            initial.book,
            initial.index,
            initial.showLeftPane,
            initial.commentators,
          ),
        );
      } else if (state is TextBookLoading) {
        final loading = state as TextBookLoading;
        emit(
          TextBookError(
            e.toString(),
            loading.book,
            loading.index,
            loading.showLeftPane,
            loading.commentators,
          ),
        );
      } else if (state is TextBookLoaded && event.preserveState) {
        final current = state as TextBookLoaded;
        emit(
          TextBookError(
            e.toString(),
            current.book,
            current.visibleIndices.isNotEmpty
                ? current.visibleIndices.first
                : 0,
            current.showLeftPane,
            current.activeCommentators,
          ),
        );
      }
    }
  }

  void _onUpdateFontSize(
    UpdateFontSize event,
    Emitter<TextBookState> emit,
  ) {
    if (state is TextBookLoaded) {
      final currentState = state as TextBookLoaded;
      emit(
        currentState.copyWith(
          fontSize: event.fontSize,
          selectedIndex: currentState.selectedIndex,
        ),
      );
    } else {
      _pendingFontSizes[TextTarget.body] = event.fontSize;
    }
  }

  void _onToggleLeftPane(
    ToggleLeftPane event,
    Emitter<TextBookState> emit,
  ) {
    if (state is TextBookLoaded) {
      final currentState = state as TextBookLoaded;
      if (currentState.showLeftPane == event.show) {
        return;
      }
      final updatedState = currentState.copyWith(
        showLeftPane: event.show,
        selectedIndex: currentState.selectedIndex,
        visibleLinks: event.show
            ? computeVisibleLinks(
                links: currentState.links,
                visibleIndices: currentState.visibleIndices,
                selectedIndices: currentState.selectedIndices,
                linksByLine: currentState.linksByLine,
              )
            : currentState.visibleLinks,
      );
      emit(updatedState);

      if (event.show && _shouldLoadLinksForState(updatedState)) {
        _loadLinksInBackground(
          updatedState.book,
          updatedState.visibleIndices,
        );
      }
    }
  }

  void _onToggleSplitView(
    ToggleSplitView event,
    Emitter<TextBookState> emit,
  ) {
    if (state is TextBookLoaded) {
      final currentState = state as TextBookLoaded;
      if (event.remember) {
        ViewModePreferences.rememberPosition(
          currentState.book,
          beside: event.show,
        );
      }
      if (event.show == currentState.showSplitView) return;
      final updatedState = currentState.copyWith(
        showSplitView: event.show,
        selectedIndex: currentState.selectedIndex,
      );
      emit(updatedState);
      _loadLinksInBackground(
        updatedState.book,
        updatedState.visibleIndices,
        force: true,
      );
    }
  }

  void _onTogglePageShapeView(
    TogglePageShapeView event,
    Emitter<TextBookState> emit,
  ) {
    if (state is TextBookLoaded) {
      final currentState = state as TextBookLoaded;

      if (event.remember) {
        ViewModePreferences.rememberKind(
          currentState.book,
          event.show ? ReaderViewKind.columns : ReaderViewKind.text,
        );
      }
      _setAwaitingInitialPageShapeVisibleSync(event.show);
      final updatedState = currentState.copyWith(
        showPageShapeView: event.show,
        selectedIndex: currentState.selectedIndex,
        showLeftPane: event.show ? false : currentState.showLeftPane,
        // בחירה מהתצוגה הקודמת אינה קיימת בתצוגה החדשה.
        clearSelectedText: currentState.showPageShapeView != event.show,
      );
      emit(updatedState);
      _loadLinksInBackground(
        updatedState.book,
        updatedState.visibleIndices,
        force: true,
      );
    }
  }

  void _onToggleFixedPageView(
    ToggleFixedPageView event,
    Emitter<TextBookState> emit,
  ) {
    final current = state;
    if (current is! TextBookLoaded ||
        (event.show && !TalmudDafAvailability.supports(current.book))) {
      return;
    }
    bool? legacyColumns;
    if (event is FallbackFromFixedPageView) {
      if (!current.showFixedPageView ||
          event.navigationEpoch != readingNavigationEpoch?.value) {
        return;
      }
      legacyColumns = ViewModePreferences.fallbackColumnsOf(current.book);
    } else if (event.remember) {
      ViewModePreferences.rememberKind(
        current.book,
        event.show ? ReaderViewKind.fixedPage : ReaderViewKind.text,
      );
    }
    _setAwaitingInitialPageShapeVisibleSync(
      event.show || legacyColumns == true,
    );
    final updated = current.copyWith(
      showFixedPageView: event.show,
      showPageShapeView: legacyColumns,
      showLeftPane: legacyColumns == true ? false : null,
      selectedIndex: current.selectedIndex,
      // בחירה מהתצוגה הקודמת אינה קיימת בתצוגה החדשה.
      clearSelectedText: current.showFixedPageView != event.show,
    );
    emit(updated);
    _loadLinksInBackground(updated.book, updated.visibleIndices, force: true);
  }

  void _onUpdateCommentators(
    UpdateCommentators event,
    Emitter<TextBookState> emit,
  ) {
    if (state is TextBookLoaded) {
      final currentState = state as TextBookLoaded;

      if (event.displayOrderOnly) {
        emit(
          currentState.copyWith(
            activeCommentators: _withoutHiddenCommentators(event.commentators),
            selectedIndex: currentState.selectedIndex,
          ),
        );
        return;
      }

      if (!event.isUserAction &&
          !event.isOpeningSelection &&
          currentState.hasExplicitCommentators) {
        _loadLinksAfterCommentatorsResolved(currentState.book);
        return;
      }
      _openingSelectionResolved = true;
      if (event.isUserAction) {
        unawaited(
          _saveActiveCommentatorsPerBook(
            currentState.book,
            _withoutHiddenCommentators(event.commentators),
          ),
        );
      }

      final updatedState = currentState.copyWith(
        activeCommentators: _withoutHiddenCommentators(event.commentators),
        hasExplicitCommentators:
            event.isUserAction || event.isRestore || event.isOpeningSelection,
        selectedIndex: currentState.selectedIndex,
      );
      emit(updatedState);
      if (_shouldLoadLinksForState(updatedState)) {
        final targetIndices = _targetIndicesForCommentaryRefresh(updatedState);
        // ללא override — היעדים נגזרים מהמצב, כך שבצורת הדף נשמרים גם
        // מפרשי הטורים ולא רק הבחירה מהחלונית (issue #906).
        _loadLinksInBackground(updatedState.book, targetIndices);
      }
    } else if (event.isOpeningSelection) {
      _pendingOpeningCommentators = event.commentators;
    }
  }

  void _onUpdateLinkTypeFilter(
    UpdateLinkTypeFilter event,
    Emitter<TextBookState> emit,
  ) {
    if (state is! TextBookLoaded) return;
    final currentState = state as TextBookLoaded;
    final normalized = event.linkTypes
        .map(LinkTypes.normalize)
        .where((e) => e.isNotEmpty)
        .toSet();

    emit(
      currentState.copyWith(
        selectedLinkTypes: normalized,
        selectedIndex: currentState.selectedIndex,
      ),
    );
    unawaited(_saveSelectedLinkTypes(normalized));
  }

  /// טוען את סינון סוגי הקישורים מההגדרות. ריק = הכל מוצג.
  /// [LinkTypes.onBookKey] מסונן גם בטעינה, כדי לנקות ערך שנשמר בגרסה קודמת.
  static Set<String> _loadSelectedLinkTypes() {
    final raw =
        Settings.getValue<String>(SettingsRepository.keySelectedLinkTypes) ??
        '';
    return raw
        .split(',')
        .map(LinkTypes.normalize)
        .where((e) => e.isNotEmpty && e != LinkTypes.onBookKey)
        .toSet();
  }

  Future<void> _saveSelectedLinkTypes(Set<String> linkTypes) async {
    try {
      // ON_BOOK אינו נשמר: תוויתו נגזרת מהספר הפתוח, ובספר אחר הוא היה מסנן
      // "על <ספר אחר>" בלי שהמשתמש ביקש זאת.
      final persisted =
          linkTypes.where((type) => type != LinkTypes.onBookKey).toList()
            ..sort();
      await Settings.setValue(
        SettingsRepository.keySelectedLinkTypes,
        persisted.join(','),
      );
    } catch (e) {
      debugPrint('⚠️ Failed to save selected link types: $e');
    }
  }

  void _onApplyDisplayPatch(
    ApplyDisplayPatch event,
    Emitter<TextBookState> emit,
  ) {
    final currentState = state;
    if (currentState is! TextBookLoaded || event.patch.isEmpty) return;
    final slot = TextDisplaySlot(
      target: event.target,
      view: currentState.activeView,
      channel: TextChannel.display,
    );
    final pendingAnchorSlots = _anchorSlotsEditedWhileLoading;
    if (event.patch.anchorMarkers != null) pendingAnchorSlots?.add(slot);
    final overrides = currentState.displayOverrides;
    final previous = overrides.patchFor(slot);
    final bookLayers = [
      currentState.bookDisplayLayer,
      ...currentState.displayPolicy.layersFor(isTanach: currentState.isTanach),
    ];
    final inherited = TextDisplayResolver.resolve(
      slot: slot,
      layers: [overrides.without(slot), ...bookLayers],
    );
    final ofBook = TextDisplayResolver.resolve(slot: slot, layers: bookLayers);
    final patch = event.patch;
    final retained = patch
        .pruneAgainst(inherited)
        .merge(patch.pruneAgainst(ofBook));

    // רק ביטול של שינוי קיים מסיר עקיפה; בחירה מפורשת נשמרת.
    bool wasReverted<T>(T? before, T? after, T? keep) =>
        before != null && after != null && before != after && keep == null;

    final next = previous
        .merge(patch)
        .copyWith(
          clearNikud: wasReverted(previous.nikud, patch.nikud, retained.nikud),
          clearTeamim: wasReverted(
            previous.teamim,
            patch.teamim,
            retained.teamim,
          ),
          clearPunctuation: wasReverted(
            previous.punctuation,
            patch.punctuation,
            retained.punctuation,
          ),
          clearHolyName: wasReverted(
            previous.holyName,
            patch.holyName,
            retained.holyName,
          ),
          // הערך שנראה מורש בזמן הקריאה עשוי להשתנות כשיגיעו ציונים שמורים.
          clearAnchorMarkers:
              pendingAnchorSlots == null &&
              wasReverted(
                previous.anchorMarkers,
                patch.anchorMarkers,
                retained.anchorMarkers,
              ),
          clearDivineNames: wasReverted(
            previous.divineNames,
            patch.divineNames,
            retained.divineNames,
          ),
        );
    emit(
      currentState.copyWith(
        displayOverrides: overrides.withSlot(slot, next),
        selectedIndex: currentState.selectedIndex,
      ),
    );
    if (event.persistToBook) {
      unawaited(
        persistPerBookDisplayPatch(
          book: currentState.book,
          isTanach: currentState.isTanach,
          policy: currentState.displayPolicy,
          slot: slot,
          patch: event.patch,
        ),
      );
    }
  }

  TextDisplayLayer _keepEditedAnchorMarkers(
    TextDisplayLayer loaded,
    TextDisplayLayer current,
  ) {
    var layer = loaded;
    for (final slot
        in _anchorSlotsEditedWhileLoading ?? const <TextDisplaySlot>{}) {
      final anchorMarkers = current.patchFor(slot).anchorMarkers;
      layer = layer.withSlot(
        slot,
        loaded
            .patchFor(slot)
            .copyWith(
              anchorMarkers: anchorMarkers,
              clearAnchorMarkers: anchorMarkers == null,
            ),
      );
    }
    return layer;
  }

  void _onApplySavedAnchorMarkers(
    ApplySavedAnchorMarkers event,
    Emitter<TextBookState> emit,
  ) {
    final currentState = state;
    if (currentState is! TextBookLoaded ||
        event.generation != _savedAnchorMarkersGeneration ||
        PerBookSettings.bookKey(currentState.book) !=
            PerBookSettings.bookKey(event.book)) {
      return;
    }
    final layer = _keepEditedAnchorMarkers(
      event.layer,
      currentState.bookDisplayLayer,
    );
    _anchorSlotsEditedWhileLoading = null;
    if (layer == currentState.bookDisplayLayer) return;
    emit(
      currentState.copyWith(
        bookDisplayLayer: layer,
        selectedIndex: currentState.selectedIndex,
      ),
    );
  }

  void _onClearDisplayOverrides(
    ClearDisplayOverrides event,
    Emitter<TextBookState> emit,
  ) {
    final currentState = state;
    if (currentState is! TextBookLoaded) return;
    _savedAnchorMarkersGeneration++;
    _anchorSlotsEditedWhileLoading = null;
    unawaited(clearPerBookAnchorMarkers(currentState.book));
    emit(
      currentState.copyWith(
        displayOverrides: TextDisplayLayer.empty,
        bookDisplayLayer: TextDisplayLayer.empty,
        selectedIndex: currentState.selectedIndex,
      ),
    );
    unawaited(clearPerBookDisplayLayer(currentState.book));
  }

  void _onToggleContinuousReadingMode(
    ToggleContinuousReadingMode event,
    Emitter<TextBookState> emit,
  ) {
    if (state is! TextBookLoaded) {
      return;
    }

    final currentState = state as TextBookLoaded;
    // אם הספר לא תומך — מתעלמים. הכפתור ב-UI ממילא לא מוצג, אבל זה מגן
    // גם מקריאות תוכנתיות (קיצורי מקלדת, plugins).
    final effectiveEnabled = computeEffectiveContinuousReading(
      requestedEnabled: event.enabled,
      stateSupportsContinuous: currentState.supportsContinuousReadingMode,
    );
    if (currentState.continuousReadingMode == effectiveEnabled) {
      return;
    }

    emit(
      currentState.copyWith(
        continuousReadingMode: effectiveEnabled,
      ),
    );
  }

  void _onUpdateVisibleIndecies(
    UpdateVisibleIndecies event,
    Emitter<TextBookState> emit,
  ) {
    if (state is TextBookLoaded) {
      final currentState = state as TextBookLoaded;

      if (_awaitingInitialPageShapeVisibleSync && currentState.isPagedView) {
        final initialSyncClassification =
            _classifyRawPositionsDuringInitialPageShapeVisibleSync(
              awaitingInitialPageShapeVisibleSync:
                  _awaitingInitialPageShapeVisibleSync,
              showPageShapeView: currentState.isPagedView,
              currentVisibleIndices: currentState.visibleIndices,
              selectedIndex: currentState.selectedIndex,
              nextVisibleIndices: event.visibleIndecies,
            );
        if (initialSyncClassification.shouldIgnore) {
          return;
        }

        _setAwaitingInitialPageShapeVisibleSync(false);
      }

      if (_listsEqual(currentState.visibleIndices, event.visibleIndecies) &&
          (event.currentTitle == null ||
              event.currentTitle == currentState.currentTitle)) {
        return;
      }

      String? newTitle = event.currentTitle ?? currentState.currentTitle;

      if (event.currentTitle == null &&
          event.visibleIndecies.isNotEmpty &&
          (currentState.visibleIndices.isEmpty ||
              currentState.visibleIndices.first !=
                  event.visibleIndecies.first)) {
        // סינכרוני בכוונה: `await` כאן היה מאפשר לאירועים אחרים לפלוט מצב
        // חדש, ואז ה-emit שבהמשך היה דורס אותם עם צילום מיושן.
        newTitle = refFromTocList(
          event.visibleIndecies.first,
          currentState.tableOfContents,
        );
      }

      int? index = currentState.selectedIndex;
      final headingEnd = currentState.selectedHeadingSectionEnd;
      if (index != null && event.visibleIndecies.isNotEmpty) {
        // מודדים מהקצה הקרוב של הבחירה. גלילה בתוך קטע כותרת אינה מתרחקת ממנו.
        final distance = index < event.visibleIndecies.first
            ? event.visibleIndecies.first - (headingEnd ?? index)
            : index - event.visibleIndecies.last;
        if (distance > 3) {
          index = null;
        }
      }

      // גלילה רחוקה אִפסה את העוגן הראשי — מנקים גם את ריבוי-הבחירה.
      final newIndices = index == null
          ? const <int>{}
          : currentState.selectedIndices;

      // כשבחירת הכותרת נשמרת, הקישורים שלה אינם תלויים בשורות הגלויות.
      final visibleLinks = index != null && headingEnd != null
          ? currentState.visibleLinks
          : computeVisibleLinks(
              links: currentState.links,
              visibleIndices: event.visibleIndecies,
              selectedIndices: newIndices,
              linksByLine: currentState.linksByLine,
            );

      emit(
        currentState.copyWith(
          visibleIndices: event.visibleIndecies,
          currentTitle: newTitle,
          selectedIndex: index,
          clearSelectedIndex:
              index == null && currentState.selectedIndex != null,
          clearSearchResultNavigation:
              index == null && currentState.selectedIndex != null,
          linkSelectionRequestId: index == null ? 0 : null,
          selectedIndices: newIndices,
          clearSelectedIndices: newIndices.isEmpty,
          visibleLinks: visibleLinks,
          // אין ציון בשורות שנראות בפועל — אין למה להמתין.
          awaitingInitialLinks:
              currentState.awaitingInitialLinks &&
              event.visibleIndecies.any(_initialAnchorLines.contains),
        ),
      );

      _loadContentRangeInBackground(currentState.book, event.visibleIndecies);

      // בלי בחירה מפורשת הקריאה נדחית עד שמפרשי הפתיחה ידועים, כמו
      // ב-_onLoadContent; אחרת החלון נקרא בלי יעדים ושוב איתם.
      if (_openingSelectionResolved &&
          _shouldLoadLinksForVisibleIndicesChange(currentState)) {
        _loadLinksInBackground(
          currentState.book,
          event.visibleIndecies,
        );
      }
    }
  }

  void _resetLoadedLinksWindow(TextBook book) {
    _linksLoadGeneration++;
    _linksWorkspaceId = null;
    _pageShapeTargets = null;
    _loadedLinksBookTitle = book.title;
    _loadedLinksStart = null;
    _loadedLinksEnd = null;
    _loadedLinksTargetBookTitlesSignature = null;
    _appliedLinks = null;
    _isLoadingLinks = false;
    _pendingLinksReload = null;
    _pendingForceLoadIndices = null;
  }

  /// האם חלון הקישורים שהוחל מכסה את השורות ואת המפרש, גם אם לא נמצאו קישורים.
  bool hasLoadedCommentaryRange(String title, int first, int last) {
    final applied = _appliedLinks;
    if (applied == null) return false;
    final bounds = applied.bounds;
    return bounds != null &&
        first >= bounds.start &&
        last <= bounds.end &&
        (applied.targetBookTitles?.contains(title) ?? true);
  }

  ({int start, int end}) _calculateLinksWindow(List<int> visibleIndices) {
    if (visibleIndices.isEmpty) {
      return (start: 0, end: linkLookAheadLines);
    }

    final minVisible = visibleIndices.reduce((a, b) => a < b ? a : b);
    final maxVisible = visibleIndices.reduce((a, b) => a > b ? a : b);

    return (
      start: (minVisible - linkLookBehindLines).clamp(0, minVisible),
      end: maxVisible + linkLookAheadLines,
    );
  }

  /// [window] עם הטווח שכבר נטען לאותם מפרשים, עד שולי השמירה של [window]:
  /// ההחלה משאירה שם את הקישורים, ולכן גלילה חזרה אליהם לא קוראת אותם שוב.
  ({int start, int end}) _withRetainedLinks(
    String bookTitle,
    ({int start, int end}) window,
    String signature,
  ) {
    final start = _loadedLinksStart;
    final end = _loadedLinksEnd;
    if (_loadedLinksBookTitle != bookTitle ||
        _loadedLinksTargetBookTitlesSignature != signature ||
        start == null ||
        end == null ||
        start > window.end + 1 ||
        end < window.start - 1) {
      return window;
    }
    return (
      start: max(
        min(start, window.start),
        window.start - linksRetainMarginLines,
      ),
      end: min(max(end, window.end), window.end + linksRetainMarginLines),
    );
  }

  bool _isLinksWindowSufficient(
    String bookTitle,
    int start,
    int end,
    String targetBookTitlesSignature,
  ) {
    return _loadedLinksBookTitle == bookTitle &&
        _loadedLinksStart != null &&
        _loadedLinksEnd != null &&
        _loadedLinksTargetBookTitlesSignature == targetBookTitlesSignature &&
        // חלון שנחתך בתחילת הספר אינו מכסה את הסף בשורות שלפני המיקום.
        (start > 0 || _loadedLinksStart == 0) &&
        start >= (_loadedLinksStart! - linksReloadThresholdLines) &&
        end <= (_loadedLinksEnd! + linksReloadThresholdLines);
  }

  /// האם הטעינה האחרונה, של כל היעדים, הוחלה וכוללת את כל [window]
  /// (בלי סף), ואין טעינה פעילה או ממתינה שעשויה להחליף אותה.
  bool _holdsAllTargetLinksFor(
    String bookTitle,
    ({int start, int end}) window,
  ) {
    final start = _loadedLinksStart;
    final end = _loadedLinksEnd;
    final applied = _appliedLinks;
    return !_isLoadingLinks &&
        _pendingLinksReload == null &&
        _pendingForceLoadIndices == null &&
        _loadedLinksBookTitle == bookTitle &&
        _loadedLinksTargetBookTitlesSignature ==
            _allTargetBookTitlesSignature &&
        applied?.signature == _allTargetBookTitlesSignature &&
        start != null &&
        end != null &&
        applied?.bounds == (start: start, end: end) &&
        window.start >= start &&
        window.end <= end;
  }

  List<String>? _normalizeTargetBookTitles(Iterable<String>? targetBookTitles) {
    if (targetBookTitles == null) {
      return null;
    }

    return targetBookTitles
        .map((title) => title.trim())
        .where((title) => title.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
  }

  String _targetBookTitlesSignature(Iterable<String>? targetBookTitles) {
    final normalized = _normalizeTargetBookTitles(targetBookTitles);
    if (normalized == null) {
      return _allTargetBookTitlesSignature;
    }

    return normalized.join('||');
  }

  String _serializePageShapeConfiguration(Map<String, String?>? configuration) {
    if (configuration == null) {
      return '__default__';
    }

    return [
      'left=${configuration['left'] ?? 'null'}',
      'right=${configuration['right'] ?? 'null'}',
      'bottom=${configuration['bottom'] ?? 'null'}',
      'bottomRight=${configuration['bottomRight'] ?? 'null'}',
    ].join('|');
  }

  String _serializeColumnVisibility(Map<String, bool> columnVisibility) {
    return [
      'left=${columnVisibility['left'] ?? true}',
      'right=${columnVisibility['right'] ?? true}',
      'bottom=${columnVisibility['bottom'] ?? true}',
      'bottomRight=${columnVisibility['bottomRight'] ?? true}',
    ].join('|');
  }

  Future<List<String>?> _resolvePageShapeTargetBookTitlesForLinks(
    TextBookLoaded state,
    String? workspaceId,
  ) async {
    final shown = _pageShapeTargets;
    if (shown != null && identical(shown.book, state.book)) return shown.titles;

    final candidateCommentators = {
      ...state.availableCommentators,
      ...state.activeCommentators,
    }.where((commentator) => commentator.trim().isNotEmpty).toList()..sort();

    if (candidateCommentators.isEmpty) {
      return null;
    }

    final readerConfiguration =
        PageShapeSettingsManager.loadReaderConfiguration(
          state.book.title,
          heCategories: state.book.heCategories,
          workspaceId: workspaceId,
          tabLayout: pageShapeLayout?.localLayout,
        );
    final storedConfiguration = readerConfiguration.commentators;
    final columnVisibility = readerConfiguration.visibility;
    Map<String, String?> configuration;
    if (storedConfiguration != null) {
      configuration = storedConfiguration;
    } else {
      final defaults = await PageShapeDefaultCommentators.getPageShapeDefaults(
        state.book,
        availableCommentators: candidateCommentators,
      );
      configuration = defaults.commentators;
      for (final entry in defaults.visibility.entries) {
        if (!entry.value) columnVisibility[entry.key] = false;
      }
    }
    final cacheKey = [
      state.book.title,
      state.book.heCategories ?? '',
      workspaceId ?? '',
      readerConfiguration.key ?? '',
      candidateCommentators.join('||'),
      _serializePageShapeConfiguration(storedConfiguration),
      _serializeColumnVisibility(columnVisibility),
    ].join('::');

    if (_cachedPageShapeTargetBookTitlesKey == cacheKey) {
      return _cachedPageShapeTargetBookTitles;
    }

    final selectedCommentators = resolvePageShapeDisplayedCommentators(
      leftSelection: configuration['left'],
      rightSelection: configuration['right'],
      bottomSelection: configuration['bottom'],
      bottomRightSelection: configuration['bottomRight'],
      availableCommentators: candidateCommentators,
      columnVisibility: columnVisibility,
      commentedBookTitle: state.book.title,
    );

    _cachedPageShapeTargetBookTitlesKey = cacheKey;
    _cachedPageShapeTargetBookTitles = selectedCommentators;
    return selectedCommentators;
  }

  List<String> _normalizeCommentaryTargets(Iterable<String> titles) {
    return titles
        .map((title) => title.trim())
        .where((title) => title.isNotEmpty && title != kNotesCommentatorTitle)
        .toSet()
        .toList()
      ..sort();
  }

  Future<List<String>?> _resolveTargetBookTitlesForLinks(
    TextBookLoaded state,
    String? workspaceId,
  ) async {
    if (state.showPageShapeView) {
      final pageShapeTargets = await _resolvePageShapeTargetBookTitlesForLinks(
        state,
        workspaceId,
      );
      // מפרשי חלונית הצד (activeCommentators) מוצגים לצד טורי צורת הדף —
      // בלעדיהם רענון בגלילה מוחק את הקישורים שלהם והם נעלמים (issue #906).
      return _normalizeCommentaryTargets([
        ...?pageShapeTargets,
        ...state.activeCommentators,
      ]);
    }

    if (state.showSplitView || state.activeCommentators.isNotEmpty) {
      return _normalizeCommentaryTargets(state.activeCommentators);
    }

    return const <String>[];
  }

  bool _isCommentariesBelowMode(TextBookLoaded state) {
    return !state.showSplitView && !state.isPagedView;
  }

  bool _shouldLoadLinksForState(TextBookLoaded state) {
    return _isCommentariesBelowMode(state) ||
        state.showSplitView ||
        state.isPagedView ||
        state.activeCommentators.isNotEmpty;
  }

  bool _shouldLoadLinksForVisibleIndicesChange(TextBookLoaded state) {
    return _isCommentariesBelowMode(state) ||
        state.showSplitView ||
        state.isPagedView ||
        state.showLeftPane;
  }

  List<int> _targetIndicesForCommentaryRefresh(TextBookLoaded state) {
    if (state.showSplitView || state.isPagedView) {
      return state.visibleIndices;
    }

    return state.selectedIndex != null
        ? [state.selectedIndex!]
        : state.visibleIndices;
  }

  bool _listsEqual(List<int> list1, List<int> list2) {
    if (list1.length != list2.length) return false;
    for (int i = 0; i < list1.length; i++) {
      if (list1[i] != list2[i]) return false;
    }
    return true;
  }

  void _listenToReadingPosition() {
    final source = readingPosition;
    if (source == null || _listeningToReadingPosition) return;
    _listeningToReadingPosition = true;
    source.addListener(_onReadingPosition);
  }

  List<int> _currentVisibleLines() =>
      readingPosition?.value?.visibleLines ?? const [];

  void _onReadingPosition() {
    final currentState = state;
    if (currentState is! TextBookLoaded) return;
    if (_pendingLinkSelection != null) add(const _RetryLinkSelection());
    if (_pendingHighlight != null) add(const _RetryPendingHighlight());
    final visibleIndicesNow = _currentVisibleLines();
    if (visibleIndicesNow.isEmpty ||
        !_hasMeaningfulVisibleIndicesChange(
          currentState.visibleIndices,
          visibleIndicesNow,
        )) {
      return;
    }

    final initialSyncClassification =
        _classifyRawPositionsDuringInitialPageShapeVisibleSync(
          awaitingInitialPageShapeVisibleSync:
              _awaitingInitialPageShapeVisibleSync,
          showPageShapeView: currentState.isPagedView,
          currentVisibleIndices: currentState.visibleIndices,
          selectedIndex: currentState.selectedIndex,
          nextVisibleIndices: visibleIndicesNow,
        );
    if (initialSyncClassification.shouldIgnore) return;
    if (initialSyncClassification.shouldDispatchImmediately) {
      _debounceTimer?.cancel();
      _dispatchVisibleIndices(visibleIndicesNow);
      return;
    }

    final lastDispatchAt = _lastVisibleIndicesDispatchAt;
    if (shouldDispatchVisibleIndicesNow(
      continuousReadingMode: currentState.continuousReadingMode,
      sinceLastDispatch: lastDispatchAt == null
          ? null
          : DateTime.now().difference(lastDispatchAt),
    )) {
      _dispatchVisibleIndices(visibleIndicesNow);
    }
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_visibleIndicesDebounceDuration, () {
      if (isClosed) return;
      final latestState = state;
      final latest = _currentVisibleLines();
      if (latestState is TextBookLoaded &&
          latest.isNotEmpty &&
          _hasMeaningfulVisibleIndicesChange(
            latestState.visibleIndices,
            latest,
          )) {
        _dispatchVisibleIndices(latest);
      }
    });
  }

  /// שידור עדכון `visibleIndices` תוך רישום מועד השידור, שעליו נשענת
  /// הגבלת הקצב ב-[shouldDispatchVisibleIndicesNow].
  void _dispatchVisibleIndices(List<int> visibleIndices) {
    _lastVisibleIndicesDispatchAt = DateTime.now();
    add(UpdateVisibleIndecies(visibleIndices));
  }

  bool _hasMeaningfulVisibleIndicesChange(
    List<int> currentIndices,
    List<int> nextIndices,
  ) {
    if (_listsEqual(currentIndices, nextIndices)) {
      return false;
    }

    if (currentIndices.isEmpty || nextIndices.isEmpty) {
      return true;
    }

    return currentIndices.first != nextIndices.first ||
        currentIndices.last != nextIndices.last;
  }

  void _onSelectionEvent(
    TextBookSelectionEvent event,
    Emitter<TextBookState> emit,
  ) {
    // כל הבחירות מעובדות באותו תור, בלי ששידור חוזר יעקוף פעולה מאוחרת.
    if (event is _RetryPendingHighlight) return _applyPendingHighlight(emit);
    if (event is UpdateSelectedIndex) {
      _pendingLinkSelection = null;
      _updateSelectedIndex(event, emit);
      return;
    }
    if (event is SelectLineWhenVisible) _pendingLinkSelection = event.line;

    final line = _pendingLinkSelection;
    final current = state;
    if (line == null || current is! TextBookLoaded) return;
    if (line < 0 || line >= current.content.length) {
      _pendingLinkSelection = null;
      return;
    }
    final position = readingPosition?.value;
    if (position == null ||
        position.isTarget ||
        !position.visibleLines.contains(line)) {
      return;
    }
    _pendingLinkSelection = null;
    _updateSelectedIndex(
      UpdateSelectedIndex(line),
      emit,
      linkSelectionRequestId: ++_linkSelectionRequestId,
    );
  }

  void _updateSelectedIndex(
    UpdateSelectedIndex event,
    Emitter<TextBookState> emit, {
    int linkSelectionRequestId = 0,
  }) {
    final currentState = state;
    if (currentState is! TextBookLoaded) return;

    final section = event is SelectHeadingSection
        ? headingSectionRange(
            tableOfContents: currentState.tableOfContents,
            content: currentState.content,
            index: event.index!,
          )
        : null;
    if (event is SelectHeadingSection && section == null) return;
    final Set<int> newIndices;
    final int? newPrimary;
    if (event.index == null) {
      newIndices = const {};
      newPrimary = null;
    } else if (event.additive) {
      final updated = Set<int>.from(currentState.selectedIndices);
      if (updated.remove(event.index)) {
        newPrimary = updated.isEmpty ? null : updated.last;
      } else {
        updated.add(event.index!);
        newPrimary = event.index;
      }
      newIndices = updated;
    } else if (section != null) {
      newIndices = {
        for (var line = section.start; line <= section.end; line++) line,
      };
      newPrimary = event.index;
    } else {
      newIndices = {event.index!};
      newPrimary = event.index;
    }

    final visibleLinks = computeVisibleLinks(
      links: currentState.links,
      visibleIndices: currentState.visibleIndices,
      selectedIndices: newIndices,
      linksByLine: currentState.linksByLine,
    );
    emit(
      currentState.copyWith(
        searchResultNavigation: event is SelectSearchResult
            ? (
                line: event.index!,
                requestId: ++_searchResultRequestId,
                isInitial: false,
              )
            : null,
        clearSearchResultNavigation: event is! SelectSearchResult,
        linkSelectionRequestId: linkSelectionRequestId,
        selectedIndex: newPrimary,
        clearSelectedIndex: newPrimary == null,
        selectedIndices: newIndices,
        clearSelectedIndices: newIndices.isEmpty,
        selectedHeadingSectionEnd: section?.end,
        clearSelectedHeadingSection: section == null,
        visibleLinks: visibleLinks,
      ),
    );
    if (section != null) {
      _loadLinksInBackground(
        currentState.book,
        newIndices.toList(),
        force: true,
        forceLoadAll: true,
      );
    } else if (_isCommentariesBelowMode(currentState) &&
        !currentState.showPageShapeView &&
        event.index != null &&
        newIndices.contains(event.index)) {
      _loadLinksInBackground(currentState.book, [event.index!]);
    }
  }

  void _onHighlightLine(
    HighlightLine event,
    Emitter<TextBookState> emit,
  ) {
    _pendingHighlight = null;
    _activeBookmarkHighlight = null;
    _startHighlight(event.lineIndex, emit);
  }

  void _startHighlight(int line, Emitter<TextBookState> emit) {
    if (isClosed || state is! TextBookLoaded) return;
    final currentState = state as TextBookLoaded;
    emit(currentState.copyWith(highlightedLine: line));

    _highlightTimer?.cancel();

    _highlightTimer = Timer(const Duration(seconds: 2), () {
      if (!isClosed) {
        add(ClearHighlightedLine(line));
      }
    });
  }

  /// מדגיש את השורה הממתינה כשהטאב פעיל והקורא מדד אותה על המסך. מיקום
  /// שנמדד בלעדיה (המשתמש גלל למקום אחר) מבטל אותה, כדי שלא תודגש מאוחר.
  void _applyPendingHighlight(Emitter<TextBookState> emit) {
    final request = _pendingHighlight;
    if (request == null) return;
    final epoch = request.navigationEpoch;
    if (epoch != null && epoch != readingNavigationEpoch?.value) {
      _pendingHighlight = null;
      return;
    }
    final position = readingPosition?.value;
    final currentState = state;
    if (currentState is! TextBookLoaded ||
        !_isTabVisible ||
        position == null ||
        position.isTarget) {
      return;
    }
    if (!position.visibleLines.contains(request.line)) {
      _pendingHighlight = null;
      return;
    }
    final line = request.line;
    if (line < 0 ||
        line >= currentState.content.length ||
        !currentState.isContentLineLoaded(line)) {
      return;
    }
    final loadedLines = currentState.loadedLineFlags;
    if (currentState.continuousReadingMode && loadedLines != null) {
      // פסקה חלקית מוצגת כמציין מקום גם כשהשורה המבוקשת כבר טעונה.
      final layout = readingLayoutOf(currentState);
      final item = layout.itemForLine(line);
      final lastLine = layout.lastLineOf(item);
      for (var i = layout.firstLineOf(item); i <= lastLine; i++) {
        if (i >= loadedLines.length || !loadedLines[i]) return;
      }
    }

    _pendingHighlight = null;
    _activeBookmarkHighlight = request;
    _startHighlight(request.line, emit);
  }

  void _onClearHighlightedLine(
    ClearHighlightedLine event,
    Emitter<TextBookState> emit,
  ) {
    if (state is! TextBookLoaded) return;
    final currentState = state as TextBookLoaded;
    if (currentState.highlightedLine == null) return;
    if (event.lineIndex != null &&
        currentState.highlightedLine != event.lineIndex) {
      return;
    }
    _activeBookmarkHighlight = null;
    emit(currentState.copyWith(clearHighlight: true));
  }

  /// מחיל highlight מ-deep link על לוגיקת קיימת.
  /// אם ה-bloc עדיין ב-Initial/Loading, שומר כ-pending ומחיל כשמגיע ל-Loaded.
  void _onApplyMarkHighlight(
    ApplyMarkHighlight event,
    Emitter<TextBookState> emit,
  ) {
    if (state is TextBookLoaded) {
      final currentState = state as TextBookLoaded;
      emit(
        currentState.copyWith(
          highlightText: event.highlightText,
          highlightRange: event.highlightRange,
          clearHighlightRange: event.highlightRange == null,
          permanentHighlightLine: event.permanentHighlightLine,
          clearPermanentHighlight: event.permanentHighlightLine == null,
          searchText: '',
          searchOrigin: InBookSearchOrigin.inBook,
        ),
      );
      _setHighlightRequest(const SearchEngineRequest(query: '', facets: []));
    } else {
      // Initial או Loading — שומרים כ-pending, יוחל ב-_onLoadContent
      _pendingPinpoint = (
        text: event.highlightText,
        range: event.highlightRange,
        sectionIndex: event.permanentHighlightLine,
      );
    }
  }

  void _onUpdateSearchText(
    UpdateSearchText event,
    Emitter<TextBookState> emit,
  ) {
    if (state is TextBookLoaded) {
      final currentState = state as TextBookLoaded;
      // בניית החלונית אינה בקשת חיפוש חדשה; שדות null באירוע משמרים תצורה.
      final requestChanged =
          event.text != currentState.searchText ||
          (event.searchMode != null &&
              event.searchMode != currentState.searchMode) ||
          (event.searchDistance != null &&
              event.searchDistance != currentState.searchDistance) ||
          (event.matchPolicy != null &&
              event.matchPolicy != currentState.matchPolicy) ||
          (event.searchOptions != null &&
              !mapEquals(event.searchOptions, currentState.searchOptions)) ||
          (event.spacingValues != null &&
              !mapEquals(event.spacingValues, currentState.spacingValues)) ||
          (event.alternativeWords != null &&
              !mapEquals(
                event.alternativeWords,
                currentState.alternativeWords,
              ));
      // חיפוש ידני חדש מנקה הדגשה ממוקדת קודמת מ‑deep link, אחרת ההדגשה
      // הממוקדת הייתה ממשיכה לחסום את החיפוש החדש בשאר הסעיפים.
      emit(
        currentState.copyWith(
          searchText: event.text,
          searchTextSource: event.textSource ?? Object(),
          searchOptions: event.searchOptions,
          alternativeWords: event.alternativeWords,
          spacingValues: event.spacingValues,
          searchMode: event.searchMode,
          searchDistance: event.searchDistance,
          matchPolicy: event.matchPolicy,
          searchOrigin: event.searchOrigin,
          searchTemplate: event.searchTemplate,
          searchWholeWord: event.searchWholeWord,
          selectedIndex: currentState.selectedIndex,
          clearPinpointHighlight: requestChanged,
          // שורות התוצאה תקפות לצירוף השאילתה והתצורה, גם לפני פתיחת החלונית.
          clearSearchResultLines: requestChanged,
          clearSearchResultNavigation:
              requestChanged ||
              (event.searchWholeWord != null &&
                  event.searchWholeWord != currentState.searchWholeWord),
          // ניקוי הטקסט והעוגן יחד מונע השארת רקע קבוע במקום ההדגשה.
          clearHighlightText: requestChanged,
          clearPermanentHighlight: requestChanged,
        ),
      );
      if (requestChanged) {
        final updated = state as TextBookLoaded;
        _setHighlightRequest(
          SearchEngineRequest(
            query: updated.searchText,
            facets: const [],
            searchMode: updated.searchMode,
            distance: updated.searchDistance,
            customSpacing: updated.spacingValues,
            alternativeWords: updated.alternativeWords,
            searchOptions: updated.searchOptions,
            anyOrder: updated.matchPolicy.anyOrder,
          ),
          querySemantics: updated.matchPolicy.querySemantics,
        );
      }
    }
  }

  void _onUpdateSearchResultLines(
    UpdateSearchResultLines event,
    Emitter<TextBookState> emit,
  ) {
    final currentState = state;
    if (currentState is! TextBookLoaded) return;
    if (setEquals(currentState.searchResultLines, event.lines)) return;
    emit(currentState.copyWith(searchResultLines: event.lines));
  }

  void _onApplyFullBookContent(
    ApplyFullBookContent event,
    Emitter<TextBookState> emit,
  ) {
    if (state is! TextBookLoaded) {
      return;
    }

    final currentState = state as TextBookLoaded;
    if (currentState.book.title != event.bookTitle) {
      return;
    }

    final nextLoadedFlags = List<bool>.filled(event.content.length, true);
    final hasLoadedFlagsChanged =
        _loadedContentFlags.length != event.content.length ||
        _loadedContentFlags.any((loaded) => !loaded);
    if (listEquals(currentState.content, event.content) &&
        !hasLoadedFlagsChanged) {
      return;
    }

    _setLoadedContentFlags(currentState.book, nextLoadedFlags);

    final updatedState = _withInlineNotesCommentator(
      currentState.copyWith(
        content: event.content,
        contentVersion: currentState.contentVersion + 1,
        loadedLineFlags: _loadedContentFlags,
      ),
    );
    // אחרי שסרקנו את התוכן המלא, אין יותר טעם בסריקה נוספת על הרחבות
    // טווח עתידיות — או שכבר הוסף 'הערות' ל-availableCommentators (ואז
    // early-return שומר עלינו), או שאין הערות בכלל בספר.
    _inlineNotesFullScanDone = true;
    emit(updatedState);
    _markLoadedContentRange(
      currentState.book,
      0,
      event.content.isEmpty ? 0 : event.content.length - 1,
      totalLines: event.content.length,
    );
    _applyPendingHighlight(emit);
  }

  void _onApplyBookContentRange(
    ApplyBookContentRange event,
    Emitter<TextBookState> emit,
  ) {
    _applyContentRanges(
      event.bookTitle,
      [
        (
          startLine: event.startLine,
          totalLines: event.totalLines,
          lines: event.lines,
        ),
      ],
      emit,
    );
  }

  void _onApplyBookContentRanges(
    ApplyBookContentRanges event,
    Emitter<TextBookState> emit,
  ) {
    // אצוות חימום שהוכנסו לתור לפני שהטאב הוסתר — החלתן הייתה מחזירה
    // לזיכרון תוכן שזה עתה שוחרר.
    if (!_isTabVisible) {
      return;
    }
    _applyContentRanges(event.bookTitle, event.ranges, emit);
  }

  void _applyContentRanges(
    String bookTitle,
    List<BookContentRangeChunk> ranges,
    Emitter<TextBookState> emit,
  ) {
    if (state is! TextBookLoaded) {
      return;
    }

    final currentState = state as TextBookLoaded;
    final applicable = ranges.where((range) => range.lines.isNotEmpty).toList();
    if (currentState.book.title != bookTitle || applicable.isEmpty) {
      return;
    }

    // טווח שהוחל בפועל = טעינת-טווחים עובדת לספר הזה (תנאי לשחרור תוכן).
    _ensureLoadedContentTrackingBook(currentState.book);
    _supportsContentRangeLoading = true;

    // Repeating an already-loaded range in a full-book List must not copy the
    // entire book. A no-op still records range coverage for tab suspension.
    // Keep the regular path for missing flags, extensions, or changed lines.
    final content = currentState.content;
    final flags = _loadedContentFlags;
    if (flags.length >= content.length &&
        applicable.every((range) {
          final end = range.startLine + range.lines.length;
          if (end > content.length) return false;
          for (var index = max(0, range.startLine); index < end; index++) {
            if (!flags[index] ||
                content[index] != range.lines[index - range.startLine]) {
              return false;
            }
          }
          return true;
        })) {
      for (final range in applicable) {
        _markLoadedContentRange(
          currentState.book,
          range.startLine,
          range.startLine + range.lines.length - 1,
          totalLines: range.totalLines,
        );
      }
      return;
    }

    final nextContent = List<String>.of(currentState.content);
    final hasTrackedFlags = identical(
      currentState.loadedLineFlags,
      _loadedContentFlags,
    );
    final nextLoadedFlags = List<bool>.of(_loadedContentFlags);
    var hasContentChanged = false;
    var hasLoadedFlagsChanged = false;

    for (final range in applicable) {
      final targetLength = range.startLine + range.lines.length;
      if (nextContent.length < targetLength) {
        hasContentChanged = true;
        nextContent.addAll(
          List<String>.filled(targetLength - nextContent.length, ''),
        );
      }
      if (nextLoadedFlags.length < targetLength) {
        hasLoadedFlagsChanged = true;
        nextLoadedFlags.addAll(
          List<bool>.filled(targetLength - nextLoadedFlags.length, false),
        );
      }

      for (var offset = 0; offset < range.lines.length; offset++) {
        final targetIndex = range.startLine + offset;
        if (targetIndex >= 0 && targetIndex < nextContent.length) {
          if (nextContent[targetIndex] != range.lines[offset]) {
            hasContentChanged = true;
          }
          if (!nextLoadedFlags[targetIndex]) {
            hasLoadedFlagsChanged = true;
          }
          nextContent[targetIndex] = range.lines[offset];
          nextLoadedFlags[targetIndex] = true;
        }
      }
    }

    void markAllRanges() {
      for (final range in applicable) {
        _markLoadedContentRange(
          currentState.book,
          range.startLine,
          range.startLine + range.lines.length - 1,
          totalLines: range.totalLines,
        );
      }
    }

    if (!hasContentChanged && !hasLoadedFlagsChanged) {
      markAllRanges();
      return;
    }

    _setLoadedContentFlags(currentState.book, nextLoadedFlags);
    markAllRanges();

    final previousContinuousState = currentState.continuousReadingMode
        ? currentState
        : null;
    emit(
      _withInlineNotesCommentator(
        currentState.copyWith(
          content: nextContent,
          contentVersion: currentState.contentVersion + 1,
          loadedLineFlags: _loadedContentFlags,
          contentChanges: ContentLineChanges(
            fromVersion: currentState.contentVersion,
            previousContent: previousContinuousState?.content,
            previousLoadedLineFlags: previousContinuousState?.loadedLineFlags,
            ranges: [
              if ((!hasTrackedFlags || flags.length < content.length) &&
                  nextContent.isNotEmpty)
                (first: 0, last: nextContent.length - 1)
              else
                for (final range in applicable)
                  if (range.startLine + range.lines.length > 0)
                    (
                      first: range.startLine.clamp(0, nextContent.length - 1),
                      last: (range.startLine + range.lines.length - 1).clamp(
                        0,
                        nextContent.length - 1,
                      ),
                    ),
            ],
          ),
        )..reuseNegativeNikudScan(currentState),
        // סורקים הערות רק בטווחים החדשים, בלי לחזור על כל הספר.
        scanOnly: [for (final range in applicable) ...range.lines],
      ),
    );
    _applyPendingHighlight(emit);
  }

  /// בודק אם בתוכן העדכני יש הערות inline. אם כן ועדיין לא הוסף המפרש
  /// הוירטואלי 'הערות' ל-availableCommentators - מוסיף אותו ובוחר אותו
  /// אוטומטית רק אם המשתמש עדיין לא נגע ידנית בבחירת המפרשים.
  ///
  /// נדרש כי בעת `_loadCommentatorsInBackground` ה-content עלול להיות
  /// חלון חלקי בלבד, וההערות יכולות להיות מחוץ לחלון. ההרחבה הבאה של
  /// התוכן (ApplyBookContentRange / ApplyFullBookContent) חייבת לרענן.
  ///
  /// [scanOnly] - אם ניתן, סורקים רק את השורות האלו (אופטימיזציה: על
  /// הרחבת טווח אנחנו מקבלים רק את השורות החדשות, אין סיבה לסרוק שוב
  /// את כל ה-content).
  TextBookLoaded _withInlineNotesCommentator(
    TextBookLoaded state, {
    List<String>? scanOnly,
  }) {
    if (state.availableCommentators.contains(kNotesCommentatorTitle)) {
      return state;
    }
    // ספר מהמסד: גוף ההערות אינו בשורות, ולכן הסריקה לא תמצא אותן.
    if (!state.bookNotes.isEmpty) return _attachInlineNotesCommentator(state);
    if (_inlineNotesFullScanDone) {
      return state;
    }
    final linesToScan = scanOnly ?? state.content;
    if (!notes.hasInlineNotes(linesToScan)) {
      return state;
    }
    return _attachInlineNotesCommentator(state);
  }

  /// מצרף את מפרש ההערות הוירטואלי ל-availableCommentators ולקבוצת "שאר
  /// מפרשים", ובוחר אותו אוטומטית אם המשתמש עוד לא נגע ידנית בבחירה.
  /// משותף לסריקה הסינכרונית ב-_onLoadContent ולסריקות ההדרגתיות
  /// ב-_withInlineNotesCommentator (מסלולי preview/range).
  TextBookLoaded _attachInlineNotesCommentator(TextBookLoaded state) {
    if (state.availableCommentators.contains(kNotesCommentatorTitle)) {
      return state;
    }
    final updatedAvailable = [
      ...state.availableCommentators,
      kNotesCommentatorTitle,
    ];
    final updatedGroups = _addNotesToOtherCommentatorsGroup(
      state.commentatorGroups,
    );
    final shouldAutoSelect =
        state.activeCommentators.isEmpty && !state.hasExplicitCommentators;
    return state.copyWith(
      availableCommentators: updatedAvailable,
      commentatorGroups: updatedGroups,
      activeCommentators: shouldAutoSelect
          ? const [kNotesCommentatorTitle]
          : state.activeCommentators,
    );
  }

  List<CommentatorGroup> _addNotesToOtherCommentatorsGroup(
    List<CommentatorGroup> groups,
  ) {
    const otherGroupTitle = 'שאר מפרשים';
    var inserted = false;
    final next = groups.map((group) {
      if (group.title == otherGroupTitle &&
          !group.commentators.contains(kNotesCommentatorTitle)) {
        inserted = true;
        return group.copyWith(
          commentators: [...group.commentators, kNotesCommentatorTitle],
        );
      }
      return group;
    }).toList();
    if (!inserted) {
      next.add(
        const CommentatorGroup(
          title: otherGroupTitle,
          commentators: [kNotesCommentatorTitle],
        ),
      );
    }
    return next;
  }

  void _onUpdateSelectedTextForNote(
    UpdateSelectedTextForNote event,
    Emitter<TextBookState> emit,
  ) {
    if (state is TextBookLoaded) {
      final currentState = state as TextBookLoaded;
      emit(
        currentState.copyWith(
          selectedTextForNote: event.text,
          selectedTextSectionIndex: event.sectionIndex,
          selectedTextStart: event.start,
          selectedTextEnd: event.end,
          clearSelectedText: event.text == null,
        ),
      );
    }
  }

  @override
  Future<void> close() async {
    _debounceTimer?.cancel();
    _highlightTimer?.cancel();
    _initialLinksWaitTimer?.cancel();
    _openAttempt?.finish(BookOpenOutcome.closed);
    _highlightRequest = null;
    _releaseHighlightPattern?.call();
    _releaseHighlightPattern = null;
    final hiddenSelectionCancellation = _hiddenSelectionSubscription?.cancel();
    final bookSortOrderCancellation = _bookSortOrderSubscription?.cancel();

    readingPosition?.removeListener(_onReadingPosition);

    final blocClosure = super.close();
    await Future.wait<void>([
      ?hiddenSelectionCancellation,
      ?bookSortOrderCancellation,
      blocClosure,
    ]);
  }

  // אורך הרשימה חייב להיות אורך הספר המלא (totalLines) ולא רק עד endLine,
  // אחרת itemCount של הרשימה/פס-הגלילה קטן מדי בפתיחה באמצע הספר, ופס
  // הגלילה מתחיל קרוב לתחתית ו"גולש" למקומו רק כשהתוכן המלא נטען ברקע.
  // השורות שמעבר לחלון הטעון נשארות placeholders ריקים — בדיוק כמו השורות
  // שלפני תחילת החלון.
  int _fullContentLength(BookContentRange range) =>
      range.totalLines > range.endLine + 1
      ? range.totalLines
      : range.endLine + 1;

  /// במצב רציף שורת הפתיחה מוצגת בתוך פסקה שלמה; טוענים את כל שורותיה לפני
  /// הציור הראשון, כדי שהקורא ייפתח בשורה עצמה ולא במקום שמור.
  Future<void> _loadInitialItemRange(
    TextBook book,
    List<String> content,
    List<bool> loadedLineFlags,
    List<TocEntry> tableOfContents,
    Set<int> hiddenLines,
    int line,
  ) async {
    if (content.isEmpty || loadedLineFlags.length < content.length) return;
    final layout = continuousReadingLayout(
      lineCount: content.length,
      tableOfContents: tableOfContents,
      hiddenLines: hiddenLines,
    );
    final item = layout.itemForLine(line);
    final first = layout.firstLineOf(item);
    final last = layout.lastLineOf(item);
    if (!loadedLineFlags.sublist(first, last + 1).contains(false)) return;
    // כישלון כאן אינו מכשיל את הפתיחה: הפסקה תיטען כמו כל פריט שלא נטען.
    final BookContentRange? range;
    try {
      range = await repository.getBookContentRange(
        book,
        startLine: first,
        endLine: last,
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint(
          '⚠️ TextBookBloc::loadInitialItemRange failed for ${book.title}: $e',
        );
      }
      return;
    }
    if (range == null) return;
    for (var offset = 0; offset < range.lines.length; offset++) {
      final target = range.startLine + offset;
      if (target < 0 || target >= content.length) continue;
      content[target] = range.lines[offset];
      loadedLineFlags[target] = true;
    }
    _setLoadedContentFlags(book, loadedLineFlags);
    _markLoadedContentRange(
      book,
      range.startLine,
      range.endLine,
      totalLines: range.totalLines,
    );
  }

  List<String> _contentWithAppliedRange(BookContentRange range) {
    final content = List<String>.filled(_fullContentLength(range), '');
    for (var offset = 0; offset < range.lines.length; offset++) {
      final targetIndex = range.startLine + offset;
      if (targetIndex >= 0 && targetIndex < content.length) {
        content[targetIndex] = range.lines[offset];
      }
    }
    return content;
  }

  List<bool> _loadedContentFlagsWithAppliedRange(BookContentRange range) {
    final loadedFlags = List<bool>.filled(_fullContentLength(range), false);
    for (var offset = 0; offset < range.lines.length; offset++) {
      final targetIndex = range.startLine + offset;
      if (targetIndex >= 0 && targetIndex < loadedFlags.length) {
        loadedFlags[targetIndex] = true;
      }
    }
    return loadedFlags;
  }

  List<bool> _buildPreviewLoadedLineFlags(
    String previewContent,
    int previewStartLine,
  ) {
    final previewLineCount = previewContent.isEmpty
        ? 0
        : previewContent.split('\n').length;
    final loadedFlags = List<bool>.filled(
      previewStartLine + previewLineCount,
      false,
    );
    for (var index = previewStartLine; index < loadedFlags.length; index++) {
      loadedFlags[index] = true;
    }
    return loadedFlags;
  }

  void _ensureLoadedContentTrackingBook(TextBook book) {
    if (_loadedContentBookTitle == book.title) {
      return;
    }

    _loadedContentBookTitle = book.title;
    _loadedContentRanges = const [];
    _loadedContentFlags = const [];
    _loadedContentTotalLines = null;
    _supportsContentRangeLoading = false;
  }

  void _setLoadedContentFlags(TextBook book, List<bool> loadedFlags) {
    _ensureLoadedContentTrackingBook(book);
    _loadedContentFlags = List<bool>.unmodifiable(loadedFlags);
  }

  void _markLoadedContentRange(
    TextBook book,
    int startLine,
    int endLine, {
    int? totalLines,
  }) {
    _ensureLoadedContentTrackingBook(book);

    _loadedContentTotalLines = totalLines ?? _loadedContentTotalLines;
    _loadedContentRanges = mergeLoadedContentRanges(
      _loadedContentRanges,
      startLine: startLine,
      endLine: endLine,
    );
  }

  bool _isContentWindowSufficient(TextBook book, int startLine, int endLine) {
    if (_loadedContentBookTitle != book.title || _loadedContentRanges.isEmpty) {
      return false;
    }

    return isContentWindowSufficient(
      loadedRanges: _loadedContentRanges,
      startLine: startLine,
      endLine: endLine,
      reloadThresholdLines: _contentReloadThresholdLines,
      totalLines: _loadedContentTotalLines,
    );
  }

  /// החלון כולל את כל שורות הפריטים הגלויים: פריט חלקי מוצג כמקום שמור
  /// עד שכל שורותיו נטענות.
  ({int startLine, int endLine, int firstVisible, int lastVisible})
  _calculateContentWindow(
    TextBookLoaded? state,
    List<int> visibleIndices,
  ) {
    var firstVisible = visibleIndices.isEmpty ? 0 : visibleIndices.first;
    var lastVisible = visibleIndices.isEmpty
        ? firstVisible
        : visibleIndices.last;
    // פריט חלקי בשולי התצוגה מסונן מ-visibleIndices אך עדיין מוצג.
    final measured = readingPosition?.value;
    if (measured != null &&
        visibleIndices.isNotEmpty &&
        measured.topLine == firstVisible) {
      firstVisible = min(firstVisible, measured.windowFirstLine);
      lastVisible = max(lastVisible, measured.windowLastLine);
    }
    if (state != null) {
      final layout = readingLayoutOf(state);
      if (layout.isNotEmpty) {
        firstVisible = layout.firstLineOf(layout.itemForLine(firstVisible));
        lastVisible = layout.lastLineOf(layout.itemForLine(lastVisible));
      }
    }

    return (
      startLine: firstVisible - _contentLookBehindLines,
      endLine: lastVisible + _contentLookAheadLines,
      firstVisible: firstVisible,
      lastVisible: lastVisible,
    );
  }

  /// השורות הגלויות נטענות במלואן, והשוליים עד [_contentMarginCharBudget] לכל
  /// צד מהשורה הקרובה לגלויות והלאה.
  Future<BookContentRange?> _loadContentWindow(
    TextBook book, {
    required int startLine,
    required int firstVisible,
    required int lastVisible,
    required int endLine,
  }) async {
    final coreStart = max(0, firstVisible);
    final core = await repository.getBookContentRange(
      book,
      startLine: coreStart,
      endLine: max(coreStart, lastVisible),
    );
    if (core == null || core.lines.isEmpty) return core;
    final coreEnd = core.startLine + core.lines.length - 1;

    final behindStart = max(0, startLine);
    BookContentRange? behind;
    if (core.startLine > behindStart) {
      behind = await repository.getBookContentRange(
        book,
        startLine: behindStart,
        endLine: core.startLine - 1,
        maxChars: _contentMarginCharBudget,
        budgetFromEnd: true,
      );
      if (behind != null &&
          behind.startLine + behind.lines.length != core.startLine) {
        behind = null;
      }
    }

    final aheadEnd = min(endLine, core.totalLines - 1);
    BookContentRange? ahead;
    if (coreEnd < aheadEnd) {
      ahead = await repository.getBookContentRange(
        book,
        startLine: coreEnd + 1,
        endLine: aheadEnd,
        maxChars: _contentMarginCharBudget,
      );
      if (ahead != null && ahead.startLine != coreEnd + 1) ahead = null;
    }

    final start = behind?.startLine ?? core.startLine;
    final end = coreEnd + (ahead?.lines.length ?? 0);
    _budgetedContentWindow = (
      startLine: start,
      endLine: end,
      startTrimmed: start > behindStart,
      endTrimmed: end < aheadEnd,
    );
    return BookContentRange(
      startLine: start,
      endLine: end,
      totalLines: core.totalLines,
      lines: [...?behind?.lines, ...core.lines, ...?ahead?.lines],
    );
  }

  /// צד קטוע מספיק כל עוד נשארה מעבר לגלויות שורה טעונה, וצד שלם עד שהגלויות
  /// מתקרבות לקצהו; אחרת כל גלילה טוענת שוב את אותו חלון.
  bool _isBudgetedWindowSufficient(
    TextBook book,
    ({int startLine, int endLine, int firstVisible, int lastVisible}) window,
  ) {
    final loaded = _budgetedContentWindow;
    if (loaded == null ||
        !(loaded.startTrimmed || loaded.endTrimmed) ||
        _loadedContentBookTitle != book.title ||
        !_loadedContentRanges.any(
          (range) =>
              range.startLine <= loaded.startLine &&
              range.endLine >= loaded.endLine,
        )) {
      return false;
    }
    final startOk = loaded.startTrimmed
        ? max(0, window.firstVisible) > loaded.startLine
        : loaded.startLine == 0 ||
              max(0, window.firstVisible) - loaded.startLine >=
                  _contentReloadThresholdLines;
    final totalLines = _loadedContentTotalLines;
    final endOk = loaded.endTrimmed
        ? window.lastVisible < loaded.endLine
        : (totalLines != null && loaded.endLine >= totalLines - 1) ||
              loaded.endLine - window.lastVisible >=
                  _contentReloadThresholdLines;
    return startOk && endOk;
  }

  Future<void> _loadContentRangeInBackground(
    TextBook book,
    List<int> visibleIndices, {
    bool force = false,
  }) async {
    if (_requiresWholeBookContent(book)) return;

    final loadedState = state;
    final window = _calculateContentWindow(
      loadedState is TextBookLoaded && loadedState.book.title == book.title
          ? loadedState
          : null,
      visibleIndices,
    );
    if (!force &&
        (_isContentWindowSufficient(book, window.startLine, window.endLine) ||
            _isBudgetedWindowSufficient(book, window))) {
      return;
    }

    if (_isLoadingContentRange) {
      _pendingContentRangeReload = true;
      return;
    }

    _isLoadingContentRange = true;
    try {
      final range = await _loadContentWindow(
        book,
        startLine: window.startLine,
        firstVisible: window.firstVisible,
        lastVisible: window.lastVisible,
        endLine: window.endLine,
      );
      if (range != null && !isClosed) {
        add(
          ApplyBookContentRange(
            bookTitle: book.title,
            startLine: range.startLine,
            totalLines: range.totalLines,
            lines: range.lines,
          ),
        );
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint(
          '⚠️ TextBookBloc::loadContentRange failed for ${book.title}: $e',
        );
      }
    } finally {
      _isLoadingContentRange = false;
      if (_pendingContentRangeReload && !isClosed) {
        _pendingContentRangeReload = false;
        final currentState = state;
        if (currentState is TextBookLoaded &&
            currentState.book.title == book.title) {
          _loadContentRangeInBackground(
            book,
            currentState.visibleIndices,
            force: true,
          );
        }
      }
    }
  }

  Future<void> _warmContentCacheInBackground(TextBook book) async {
    if (_requiresWholeBookContent(book)) return;

    if (_isWarmingContentCache || !_allowBackgroundWarming) {
      return;
    }

    _isWarmingContentCache = true;

    // chunks שנטענו וטרם נשלחו ל-state. שליחה פר-chunk גררה rebuild מלא של
    // ה-viewport עשרות פעמים לספר — לכן צוברים ושולחים באצוות.
    final pendingChunks = <BookContentRangeChunk>[];
    // הטווחים שהחימום כבר טען (כולל אלו שבהמתנה) — _loadedContentRanges
    // מתעדכן רק כשה-chunk מוחל בפועל, ולכן לבדו היה גורר טעינה חוזרת.
    var warmedRanges = <({int startLine, int endLine})>[];

    void flushPendingChunks() {
      if (pendingChunks.isEmpty || isClosed) {
        return;
      }
      // טאב שהוסתר בינתיים, או חלונית שהחימום בה כובה: אין טעם להחיל
      // chunks שישוחררו מיד — _loadedContentRanges מתעדכן רק בהחלה,
      // כך שהוויתור בטוח.
      if (!_isTabVisible || !_allowBackgroundWarming) {
        pendingChunks.clear();
        return;
      }
      add(
        ApplyBookContentRanges(
          bookTitle: book.title,
          ranges: List.of(pendingChunks),
        ),
      );
      pendingChunks.clear();
    }

    try {
      final startState = state;
      var charBudget = _contentWarmCharBudget;
      if (startState is TextBookLoaded) {
        for (final line in startState.content) {
          charBudget -= line.length;
        }
      }
      List<int> lastWarmVisible = const [];
      while (!isClosed && charBudget > 0) {
        final currentState = state;
        if (currentState is! TextBookLoaded ||
            currentState.book.title != book.title) {
          return;
        }

        // טאב רקע או חלונית בטאב מפוצל אינם מחממים — החימום מתחדש
        // ב-SetTabVisibility כשהטאב חוזר לחזית או כשנותרה חלונית אחת.
        if (!_isTabVisible || !_allowBackgroundWarming) {
          return;
        }

        // השהיית warming בזמן גלילה: אם החלון הנראה זז המשתמש גולל (warming
        // לא מזיזו), ונותנים קדימות לטעינה האינטראקטיבית במקום להתחרות עליה.
        if (!_listsEqual(lastWarmVisible, currentState.visibleIndices)) {
          lastWarmVisible = currentState.visibleIndices;
          await Future<void>.delayed(_visibleIndicesDebounceDuration);
          continue;
        }

        final totalLines = _loadedContentTotalLines;
        if (totalLines == null) {
          return;
        }

        var effectiveRanges = _loadedContentRanges;
        for (final range in warmedRanges) {
          effectiveRanges = mergeLoadedContentRanges(
            effectiveRanges,
            startLine: range.startLine,
            endLine: range.endLine,
          );
        }
        final nextStart = nextWarmContentStartNearViewportForTesting(
          loadedRanges: effectiveRanges,
          totalLines: totalLines,
          visibleIndices: currentState.visibleIndices,
          chunkLines: _contentWarmChunkLines,
        );
        if (nextStart == null || nextStart >= totalLines) {
          return;
        }

        final range = await repository.getBookContentRange(
          book,
          startLine: nextStart,
          endLine: nextStart + _contentWarmChunkLines - 1,
          maxChars: charBudget,
        );
        if (range == null || range.lines.isEmpty) {
          return;
        }
        for (final line in range.lines) {
          charBudget -= line.length;
        }

        if (isClosed) {
          return;
        }

        pendingChunks.add((
          startLine: range.startLine,
          totalLines: range.totalLines,
          lines: range.lines,
        ));
        warmedRanges = mergeLoadedContentRanges(
          warmedRanges,
          startLine: range.startLine,
          endLine: range.startLine + range.lines.length - 1,
        );
        if (pendingChunks.length >= _warmFlushChunkCount) {
          flushPendingChunks();
        }

        await SchedulerBinding.instance.endOfFrame;
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint(
          '⚠️ TextBookBloc::warmContentCache failed for ${book.title}: $e',
        );
      }
    } finally {
      flushPendingChunks();
      _isWarmingContentCache = false;
    }
  }

  bool _requiresWholeBookContent(TextBook book) =>
      isMarkdownBook(fileType: book.fileType, filePath: book.filePath);

  Future<void> _loadFullBookInBackground(TextBook book) async {
    try {
      final fullContent = await repository.getBookContent(book);

      if (fullContent.isEmpty) {
        return;
      }

      if (isClosed || state is! TextBookLoaded) {
        return;
      }

      final currentState = state as TextBookLoaded;
      if (currentState.book.title != book.title) {
        return;
      }

      final lines = await splitContentLines(fullContent);
      if (isClosed) {
        return;
      }
      add(
        ApplyFullBookContent(
          bookTitle: book.title,
          content: lines,
        ),
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint(
          '⚠️ TextBookBloc::loadFullBook failed for ${book.title}: $e',
        );
      }
    }
  }

  /// השורות (0-based) במסך הראשון מ-[firstLine] שיש בהן ציון מפרש, מכל
  /// המפרשים ומקישורי המשתמש. כשל — אין המתנה (issue #6610).
  Future<Set<int>> _anchorLinesNear(TextBook book, int firstLine) async {
    try {
      return await repository
          .getBookAnchorLinesInRange(
            book,
            startIndex: firstLine,
            endIndex: firstLine + _initialAnchorLookAheadLines,
          )
          .timeout(_initialLinksWaitLimit);
    } catch (_) {
      return const {};
    }
  }

  bool _matchesOpeningSelection(
    TextBookLoaded current,
    String? targetBookTitlesSignature,
  ) =>
      _openingSelectionResolved &&
      targetBookTitlesSignature ==
          _targetBookTitlesSignature(
            _normalizeCommentaryTargets(current.activeCommentators),
          );

  void _onInitialLinksSettled(
    InitialLinksSettled event,
    Emitter<TextBookState> emit,
  ) {
    final current = state;
    if (current is! TextBookLoaded || !current.awaitingInitialLinks) return;
    final signature = event.targetBookTitlesSignature;
    if (signature != null && !_matchesOpeningSelection(current, signature)) {
      return;
    }
    _initialLinksWaitTimer?.cancel();
    emit(current.copyWith(awaitingInitialLinks: false));
  }

  Future<void> _loadLinksInBackground(
    TextBook book,
    List<int> visibleIndices, {
    bool force = false,
    Iterable<String>? targetBookTitlesOverride,
    bool forceLoadAll = false,
  }) async {
    final loadGeneration = _linksLoadGeneration;
    void settleInitialWait(String signature) {
      final current = state;
      if (!isClosed &&
          current is TextBookLoaded &&
          current.awaitingInitialLinks &&
          _matchesOpeningSelection(current, signature)) {
        add(InitialLinksSettled(targetBookTitlesSignature: signature));
      }
    }

    final runtimeStateBeforeWindowCheck = state;
    if (!force &&
        runtimeStateBeforeWindowCheck is TextBookLoaded &&
        !_shouldLoadLinksForState(runtimeStateBeforeWindowCheck)) {
      return;
    }

    // נועלים גם את פתרון היעדים; הבקשה הממתינה האחרונה שומרת את ההקשר שלה.
    if (_isLoadingLinks) {
      if (forceLoadAll) {
        _pendingForceLoadIndices = List<int>.of(visibleIndices);
      } else {
        _pendingLinksReload = (
          force: force,
          targetBookTitlesOverride: targetBookTitlesOverride,
        );
      }
      return;
    }
    _isLoadingLinks = true;
    final window = _calculateLinksWindow(visibleIndices);
    var loadedLinks = false;
    var targetBookTitlesSignature = _allTargetBookTitlesSignature;

    try {
      // בחירת כותרת נשארת מלאה גם אחרי שינוי מפרשים או רענון החלון.
      final loadAllTargets =
          forceLoadAll ||
          (runtimeStateBeforeWindowCheck is TextBookLoaded &&
              runtimeStateBeforeWindowCheck.selectedHeadingSectionEnd != null &&
              runtimeStateBeforeWindowCheck.selectedIndices.length > 1);
      final runtimeState = state;
      var shownTargets = _normalizeTargetBookTitles(targetBookTitlesOverride);
      if (shownTargets == null && runtimeState is TextBookLoaded) {
        try {
          shownTargets = await _resolveTargetBookTitlesForLinks(
            runtimeState,
            _linksWorkspaceId,
          );
        } catch (error) {
          if (!loadAllTargets) rethrow;
          // בירור ברירות המחדל של צורת הדף יכול להיכשל בנפרד משליפת
          // הקישורים. הקטע המלא עדיין דרוש לחלונית ולתפריט הכותרת.
          debugPrint('⚠️ Failed to resolve displayed commentators: $error');
          shownTargets =
              runtimeState.shownCommentators?.toList() ??
              _normalizeCommentaryTargets(runtimeState.activeCommentators);
        }
      }
      if (isClosed || loadGeneration != _linksLoadGeneration) return;
      // גם כשנטען הקטע כולו: אותיות גוף הספר נשארות של המפרשים המוצגים.
      if (shownTargets != null) {
        add(UpdateShownCommentators(shownTargets.toSet()));
      }
      final targetBookTitles = loadAllTargets ? null : shownTargets;
      targetBookTitlesSignature = _targetBookTitlesSignature(targetBookTitles);

      if (!force &&
          _isLinksWindowSufficient(
            book.title,
            window.start,
            window.end,
            targetBookTitlesSignature,
          )) {
        if (_appliedLinks?.signature == targetBookTitlesSignature) {
          settleInitialWait(targetBookTitlesSignature);
        }
        return;
      }
      add(const SetLinksLoading(true));

      final links = await repository.getBookLinksInRange(
        book,
        startIndex: window.start,
        endIndex: window.end,
        targetBookTitles: targetBookTitles,
      );

      if (loadGeneration != _linksLoadGeneration) return;
      if (isClosed || state is! TextBookLoaded) return;
      final currentState = state as TextBookLoaded;
      if (currentState.book.title != book.title) return;

      final replaceExistingLinks =
          currentState.links.isNotEmpty &&
          _appliedLinks?.signature != targetBookTitlesSignature;
      final loaded = force || forceLoadAll || replaceExistingLinks
          ? window
          : _withRetainedLinks(book.title, window, targetBookTitlesSignature);
      _loadedLinksBookTitle = book.title;
      _loadedLinksStart = loaded.start;
      _loadedLinksEnd = loaded.end;
      _loadedLinksTargetBookTitlesSignature = targetBookTitlesSignature;
      loadedLinks = true;
      add(
        _ApplyLinksWindow(
          links,
          window: loaded,
          targetBookTitles: targetBookTitles,
          generation: loadGeneration,
          replaceExisting: replaceExistingLinks,
          targetBookTitlesSignature: targetBookTitlesSignature,
          // טעינת אינדקסים מפורשת (כרטיסיית המפרשים) צוברת קטעים רחוקים בכוונה.
          retainLines: forceLoadAll
              ? null
              : (
                  start: max(0, window.start - linksRetainMarginLines),
                  end: window.end + linksRetainMarginLines,
                ),
        ),
      );
    } catch (e, stackTrace) {
      if (loadGeneration != _linksLoadGeneration) return;
      // אחרי כשל, חלון ישן לאותה בחירה לא צריך למנוע ניסיון נוסף.
      if (force &&
          _loadedLinksTargetBookTitlesSignature == targetBookTitlesSignature) {
        _loadedLinksTargetBookTitlesSignature = null;
      }
      if (!isClosed) {
        add(const SetLinksLoading(false));
      }
      // כשל: הטקסט מוצג בלי הציונים.
      settleInitialWait(targetBookTitlesSignature);
      try {
        ErrorLogFile.appendInBackground(
          title: 'כשל בטעינת קישורי ספר',
          error: e,
          stackTrace: stackTrace,
          details: {
            'book': book.title,
            'window': '${window.start}-${window.end}',
          },
        );
      } catch (_) {}
    } finally {
      if (loadGeneration == _linksLoadGeneration) {
        _isLoadingLinks = false;
        final pending = _pendingLinksReload;
        final pendingIndices = _pendingForceLoadIndices;
        _pendingLinksReload = null;
        _pendingForceLoadIndices = null;
        final currentState = state;
        if (!isClosed &&
            currentState is TextBookLoaded &&
            currentState.book.title == book.title) {
          if (pendingIndices != null) {
            unawaited(
              _loadLinksInBackground(
                currentState.book,
                pendingIndices,
                force: true,
                forceLoadAll: true,
              ),
            );
          } else if (pending != null) {
            // לאחר טעינה מלאה שומרים את הטווח שכבר נטען, ומחשבים שוב
            // את המפרשים המוצגים אם השתנו בזמן טעינת הקישורים.
            final reuseFullWindow = forceLoadAll && loadedLinks;
            unawaited(
              _loadLinksInBackground(
                currentState.book,
                reuseFullWindow ? visibleIndices : currentState.visibleIndices,
                // הצלחה מספקת בקשות זהות; כשל חייב לשמר רענון מאולץ.
                force: pending.force && !loadedLinks,
                targetBookTitlesOverride: pending.targetBookTitlesOverride,
                forceLoadAll: reuseFullWindow,
              ),
            );
          } else if (loadedLinks && !forceLoadAll) {
            final latestWindow = _calculateLinksWindow(
              currentState.visibleIndices,
            );
            if (!_isLinksWindowSufficient(
              currentState.book.title,
              latestWindow.start,
              latestWindow.end,
              targetBookTitlesSignature,
            )) {
              unawaited(
                _loadLinksInBackground(
                  currentState.book,
                  currentState.visibleIndices,
                ),
              );
            }
          }
        }
      }
    }
  }

  Future<void> _onUpdateLinks(
    UpdateLinks event,
    Emitter<TextBookState> emit,
  ) async {
    final batch = event is _ApplyLinksWindow ? event : null;
    final generation = batch?.generation ?? _linksLoadGeneration;
    if (generation != _linksLoadGeneration || state is! TextBookLoaded) return;
    final stateBeforeAwait = state as TextBookLoaded;
    final retain = event.retainLines;
    final existingLinks = retain == null || event.replaceExisting
        ? stateBeforeAwait.links
        : retainLinksNearLines(
            stateBeforeAwait.links,
            first: retain.start + 1,
            last: retain.end + 1,
            keepLines: {
              for (final i in stateBeforeAwait.selectedIndices) i + 1,
              for (final i in stateBeforeAwait.visibleIndices) i + 1,
            },
          );
    var processedLinks = await processLinksForState(
      existingLinks: existingLinks,
      incomingLinks: event.links.cast<Link>(),
      replaceExisting: event.replaceExisting,
      visibleIndices: stateBeforeAwait.visibleIndices,
      selectedIndices: stateBeforeAwait.selectedIndices,
    );

    if (generation != _linksLoadGeneration || state is! TextBookLoaded) return;
    final currentState = state as TextBookLoaded;
    if (currentState.book.title != stateBeforeAwait.book.title) return;

    // הבחירה והחלון יכולים להשתנות גם במהלך טעינת טווח כותרת שלם.
    if (!setEquals(
          currentState.selectedIndices,
          stateBeforeAwait.selectedIndices,
        ) ||
        !listEquals(
          currentState.visibleIndices,
          stateBeforeAwait.visibleIndices,
        )) {
      var links = processedLinks.links;
      var linksByLine = processedLinks.linksByLine;
      final newlyProtected =
          {
              ...currentState.selectedIndices,
              ...currentState.visibleIndices,
            }
            ..removeAll(stateBeforeAwait.selectedIndices)
            ..removeAll(stateBeforeAwait.visibleIndices);
      if (retain != null &&
          !event.replaceExisting &&
          newlyProtected.any((i) => i < retain.start || i > retain.end)) {
        links = mergeLinksByIdentity(
          retainLinksNearLines(
            currentState.links,
            first: retain.start + 1,
            last: retain.end + 1,
            keepLines: {for (final i in newlyProtected) i + 1},
          ),
          links,
        );
        linksByLine = buildLinksByLineMap(links);
      }
      processedLinks = (
        links: links,
        linksByLine: linksByLine,
        visibleLinks: computeVisibleLinks(
          links: links,
          visibleIndices: currentState.visibleIndices,
          selectedIndices: currentState.selectedIndices,
          linksByLine: linksByLine,
        ),
      );
    }

    final settlesInitialWait =
        currentState.awaitingInitialLinks &&
        _matchesOpeningSelection(currentState, event.targetBookTitlesSignature);
    _appliedLinks = (
      signature:
          event.targetBookTitlesSignature ?? _allTargetBookTitlesSignature,
      bounds: batch?.window,
      targetBookTitles: batch?.targetBookTitles,
    );
    emit(
      currentState.copyWith(
        links: processedLinks.links,
        linksByLine: processedLinks.linksByLine,
        visibleLinks: processedLinks.visibleLinks,
        linksLoading: false,
        awaitingInitialLinks:
            currentState.awaitingInitialLinks && !settlesInitialWait,
      ),
    );
    if (settlesInitialWait) _initialLinksWaitTimer?.cancel();

    // טעינת דורות הספרים מראש למטמון, כדי שתפריט ההקשר יוכל למיין סינכרונית.
    // רק החלון החדש: הקישורים שנצברו נטענו באירועים קודמים.
    _preloadLinkEras(event.links.cast<Link>());
  }

  /// טוען מראש את דורות ספרי היעד של הקישורים הרגילים (לא מפרשים)
  void _preloadLinkEras(List<Link> links) {
    final eraLinks = [
      for (final link in links)
        if (!LinkTypes.isDependentTextLink(link.connectionType)) link,
    ];
    if (eraLinks.isEmpty) return;
    CommentaryService.preloadErasForLinks(eraLinks);
  }

  void _onUpdateShownCommentators(
    UpdateShownCommentators event,
    Emitter<TextBookState> emit,
  ) {
    final current = state;
    if (current is! TextBookLoaded ||
        setEquals(current.shownCommentators, event.titles)) {
      return;
    }
    emit(current.copyWith(shownCommentators: event.titles));
  }

  void _onSetLinksLoading(
    SetLinksLoading event,
    Emitter<TextBookState> emit,
  ) {
    if (state is! TextBookLoaded) return;
    final currentState = state as TextBookLoaded;
    if (currentState.linksLoading == event.isLoading) return;
    emit(currentState.copyWith(linksLoading: event.isLoading));
  }

  void _onUpdateAvailableCommentators(
    UpdateAvailableCommentators event,
    Emitter<TextBookState> emit,
  ) {
    if (state is TextBookLoaded) {
      final currentState = state as TextBookLoaded;

      final restoredSelection = currentState.hasExplicitCommentators
          ? null
          : event.restoredSelection;
      if (restoredSelection != null) _openingSelectionResolved = true;
      final refreshedState = currentState.copyWith(
        availableCommentators: _withoutHiddenCommentators(
          event.availableCommentators,
        ),
        unresolvedCommentators: event.unresolvedCommentators,
        commentatorsLoaded: true,
        commentatorsLoadSucceeded: event.loadSucceeded,
        activeCommentators: _withoutHiddenCommentators(
          restoredSelection ?? currentState.activeCommentators,
        ),
        hasExplicitCommentators:
            currentState.hasExplicitCommentators || restoredSelection != null,
        commentatorGroups: _withoutHiddenGroups(
          event.commentatorGroups.cast<CommentatorGroup>(),
        ),
        rareCommentators: event.rareCommentators.difference(
          _hiddenCommentatorTitlesCache,
        ),
      );
      final updatedState =
          currentState.availableCommentators.contains(kNotesCommentatorTitle)
          ? _attachInlineNotesCommentator(refreshedState)
          : _withInlineNotesCommentator(refreshedState);
      emit(updatedState);

      if (updatedState.isPagedView || restoredSelection != null) {
        _loadLinksInBackground(
          updatedState.book,
          _targetIndicesForCommentaryRefresh(updatedState),
        );
      }
    }
  }

  List<String> _withoutHiddenCommentators(List<String> titles) =>
      _hiddenCommentatorTitlesCache.isEmpty
      ? titles
      : titles
            .where((title) => !_hiddenCommentatorTitlesCache.contains(title))
            .toList();

  List<CommentatorGroup> _withoutHiddenGroups(
    List<CommentatorGroup> groups,
  ) => _hiddenCommentatorTitlesCache.isEmpty
      ? groups
      : groups
            .map(
              (group) => group.copyWith(
                commentators: _withoutHiddenCommentators(group.commentators),
              ),
            )
            .where((group) => group.commentators.isNotEmpty)
            .toList();

  Future<void> _onRefreshCommentatorVisibility(
    RefreshCommentatorVisibility event,
    Emitter<TextBookState> emit,
  ) async {
    final current = state;
    if (current is! TextBookLoaded) return;
    final generation = ++_visibilityRefreshGeneration;
    final hiddenTitles = await currentHiddenBookTitles();
    if (isClosed || generation != _visibilityRefreshGeneration) return;
    final latest = state;
    if (latest is! TextBookLoaded || latest.book != current.book) return;
    final previousHiddenTitles = _hiddenCommentatorTitlesCache;
    if (setEquals(previousHiddenTitles, hiddenTitles)) return;
    _hiddenCommentatorTitlesCache = hiddenTitles;
    emit(
      latest.copyWith(
        activeCommentators: _withoutHiddenCommentators(
          latest.activeCommentators,
        ),
        availableCommentators: _withoutHiddenCommentators(
          latest.availableCommentators,
        ),
        commentatorGroups: _withoutHiddenGroups(latest.commentatorGroups),
        rareCommentators: latest.rareCommentators.difference(hiddenTitles),
      ),
    );
    if (previousHiddenTitles.difference(hiddenTitles).isEmpty) return;
    _loadCommentatorsInBackground(latest.book, restoreSelection: false);
  }

  void _onRefreshLinksForCurrentWindow(
    RefreshLinksForCurrentWindow event,
    Emitter<TextBookState> emit,
  ) {
    if (state is! TextBookLoaded) {
      return;
    }

    _linksWorkspaceId = event.workspaceId;
    _pageShapeTargets = event.pageShapeTargets;
    final currentState = state as TextBookLoaded;
    _loadLinksInBackground(
      currentState.book,
      currentState.visibleIndices,
      force: event.force,
    );
  }

  void _onLoadAllLinksForIndices(
    LoadAllLinksForIndices event,
    Emitter<TextBookState> emit,
  ) {
    if (state is! TextBookLoaded) return;
    final currentState = state as TextBookLoaded;
    // לחיצה נוספת באותו פרק: קישורי כל היעדים של החלון כבר מוחלים.
    if (!currentState.linksLoading &&
        !currentState.awaitingInitialLinks &&
        event.indices.isNotEmpty &&
        _holdsAllTargetLinksFor(
          currentState.book.title,
          _calculateLinksWindow(event.indices),
        )) {
      return;
    }
    _loadLinksInBackground(
      currentState.book,
      event.indices,
      force: true,
      forceLoadAll: true,
    );
  }

  Future<void> _loadCommentatorsInBackground(
    TextBook book, {
    bool restoreSelection = true,
  }) async {
    final groupsGeneration = ++_commentatorGroupsLoadGeneration;
    final openingGeneration = restoreSelection
        ? ++_openingCommentatorsLoadGeneration
        : null;
    final ready = restoreSelection ? Completer<void>() : null;
    if (ready != null) _openingCommentatorsReady = ready;
    final openingReady = _openingCommentatorsReady?.future;

    bool isCurrentBook() {
      final current = state;
      return !isClosed &&
          current is TextBookLoaded &&
          current.book.title == book.title &&
          current.book.source == book.source;
    }

    bool groupsCurrent() =>
        groupsGeneration == _commentatorGroupsLoadGeneration && isCurrentBook();
    bool openingCurrent() =>
        openingGeneration == _openingCommentatorsLoadGeneration &&
        isCurrentBook();

    void reportFailure(Object error, StackTrace stackTrace) {
      debugPrint('⚠️ Failed to load commentators in background: $error');
      _logCommentatorsFailure(book, error, stackTrace);
      if (!groupsCurrent()) return;
      final current = state as TextBookLoaded;
      // אחרת טור צורת הדף ממתין לרשימה שלא תגיע.
      if (!current.commentatorsLoaded) {
        add(
          UpdateAvailableCommentators(
            current.availableCommentators,
            current.commentatorGroups,
            rareCommentators: current.rareCommentators,
            unresolvedCommentators: current.unresolvedCommentators,
            loadSucceeded: false,
          ),
        );
      }
    }

    try {
      final sortOrder = BookSortOrder.fromName(
        Settings.getValue<String>(SettingsRepository.keyBookSortOrder),
      );
      final detailed = await repository.getCommentatorsDetailed(book);
      final commentatorsData = (
        all: [for (final item in detailed.commentators) item.title],
        rare: detailed.rare,
        unresolved: {
          for (final item in detailed.commentators)
            if (!item.hasResolvedLinks) item.title,
        },
      );
      if (book.source.isOfficial &&
          commentatorsData.all.isEmpty &&
          !repository.isLibraryConnectionOpen) {
        _logCommentatorsFailure(
          book,
          StateError('commentators list empty: library connection closed'),
        );
      }
      // מפרש שהמשתמש הסתיר יורד מרשימות הבחירה ומהתצוגה (issue #1448).
      // גשר התוספים קורא לאותה שאילתה ומסנן בעצמו.
      final hiddenTitles = await currentHiddenBookTitles();
      if (!groupsCurrent() && !openingCurrent()) return;
      if (groupsCurrent()) _hiddenCommentatorTitlesCache = hiddenTitles;
      final availableCommentators = hiddenTitles.isEmpty
          ? commentatorsData.all
          : commentatorsData.all
                .where((title) => !hiddenTitles.contains(title))
                .toList();
      final rareCommentators = commentatorsData.rare.difference(hiddenTitles);
      final baseCommentators = await DefaultCommentators.getBaseCommentators(
        book,
      );

      final commentatorSources = <String, BookSource>{
        if (sortOrder == BookSortOrder.chronological)
          for (final item in detailed.commentators)
            if (item.source case final BookSource source) item.title: source,
      };
      final groups = await groupCommentatorsByEra(
        availableCommentators,
        source: book.source,
        sourceByTitle: await repository.getExternalCommentatorSources(book),
        baseCommentators: baseCommentators,
        targetsByTitle: {
          for (final item in detailed.commentators)
            if (item.targets.isNotEmpty) item.title: item.targets,
        },
      );
      if (!groupsCurrent() && !openingCurrent()) return;
      final unresolved = commentatorsData.unresolved.difference(hiddenTitles);

      void publishGroups(
        List<CommentatorGroup> groups, {
        List<String>? restoredSelection,
      }) {
        add(
          UpdateAvailableCommentators(
            availableCommentators,
            groups,
            rareCommentators: rareCommentators,
            restoredSelection: restoredSelection,
            unresolvedCommentators: unresolved,
          ),
        );
      }

      Future<void> publishChronology() async {
        try {
          final years = await _chronologyRepository.forCommentators(
            availableCommentators,
            sourceByTitle: commentatorSources,
          );
          await openingReady;
          if (!groupsCurrent()) return;
          publishGroups([
            for (final group in groups) group.copyWith(deathYears: years),
          ]);
        } catch (error, stackTrace) {
          await openingReady;
          reportFailure(error, stackTrace);
        }
      }

      if (groupsCurrent() && sortOrder == BookSortOrder.chronological) {
        unawaited(publishChronology());
      }
      if (!restoreSelection) {
        await openingReady;
        if (groupsCurrent() && sortOrder != BookSortOrder.chronological) {
          publishGroups(groups);
        }
        return;
      }
      if (!openingCurrent()) return;
      final loaded = state as TextBookLoaded;

      // מפרסמים זמינות יחד עם הבחירה השמורה, כדי שלא לפתוח על בחירה זמנית.
      final saved = !loaded.hasExplicitCommentators
          ? await TextBookPerBookSettings.load(book)
                .onError<Object>((error, stackTrace) {
                  _logCommentatorsFailure(book, error, stackTrace);
                  return null;
                })
          : null;
      if (!openingCurrent()) return;
      final restoredSelection = saved?.activeCommentators;
      publishGroups(groups, restoredSelection: restoredSelection);
      if (restoredSelection != null) return;
      if (loaded.hasExplicitCommentators) {
        _loadLinksAfterCommentatorsResolved(book);
        return;
      }

      // בחירה אוטומטית של מפרשי ברירת המחדל בפתיחה — מוחלת רק אם המשתמש
      // עוד לא בחר ידנית ואין מפרשים פעילים (נאכף ב-_onUpdateCommentators).
      final initialSelection = await DefaultCommentators.getInitialSelection(
        book,
        availableCommentators: availableCommentators,
        baseCommentators: baseCommentators,
      );
      if (!openingCurrent()) return;
      if (initialSelection.isNotEmpty) {
        add(UpdateCommentators(initialSelection, isUserAction: false));
        return;
      }
      _loadLinksAfterCommentatorsResolved(book);
    } catch (error, stackTrace) {
      if (!restoreSelection) await openingReady;
      reportFailure(error, stackTrace);
      if (openingCurrent()) _loadLinksAfterCommentatorsResolved(book);
    } finally {
      ready?.complete();
    }
  }

  /// כשל כאן משאיר את חלונית המפרשים ריקה בלי שום סימן, ולכן נרשם ל-errors.txt.
  void _logCommentatorsFailure(
    TextBook book,
    Object error, [
    StackTrace? stackTrace,
  ]) {
    if (kDebugMode && !logCommentatorsFailuresInDebug) return;
    final key = '${book.source}|${book.title}|${error.runtimeType}';
    if (_loggedCommentatorsFailure == key) return;
    _loggedCommentatorsFailure = key;
    try {
      ErrorLogFile.appendInBackground(
        title: 'כשל בטעינת רשימת המפרשים',
        error: error,
        stackTrace: stackTrace,
        details: {
          'book': book.title,
          'categoryId': book.categoryId?.toString(),
          'source': book.source.toString(),
          'errorType': error.runtimeType.toString(),
          'libraryConnectionOpen': repository.isLibraryConnectionOpen
              .toString(),
        },
      );
    } catch (_) {}
  }

  /// טעינת הקישורים שנדחתה ב-[_onLoadContent] עד לפתרון בחירת המפרשים,
  /// במסלולים שבהם לא נשלח UpdateCommentators (ואיתו הטעינה).
  void _loadLinksAfterCommentatorsResolved(TextBook book) {
    final current = state;
    if (isClosed || current is! TextBookLoaded) return;
    if (current.book.title != book.title) return;
    _openingSelectionResolved = true;
    _loadLinksInBackground(book, current.visibleIndices);
  }

  /// שומר את בחירת המפרשים פר-ספר (תמיד, ללא תלות ב-enablePerBookSettings),
  /// כדי שתיטען בכל פתיחה. בחירה ריקה נשמרת אף היא (המשתמש ביטל את הכל).
  Future<void> _saveActiveCommentatorsPerBook(
    Book book,
    List<String> commentators,
  ) async {
    try {
      await TextBookPerBookSettings.mutate(
        book,
        (existing) => (existing ?? TextBookPerBookSettings()).copyWith(
          activeCommentators: List<String>.from(commentators),
        ),
      );
    } catch (e) {
      debugPrint('⚠️ Failed to save active commentators per book: $e');
    }
  }

  static Future<BookNotes> _loadBookNotes(TextBook book) =>
      BookNotesRepository.instance.notesFor(
        book.title,
        categoryId: book.categoryId,
        source: book.source,
        fileType: book.fileType,
        versionTitle: book.versionTitle,
      );

  Future<void> _loadDivineNamesInBackground(TextBook book) async {
    final spans = await DivineNamesRepository.instance.spansFor(
      book.title,
      categoryId: book.categoryId,
      source: book.source,
      fileType: book.fileType,
      versionTitle: book.versionTitle,
    );
    if (isClosed || spans.isEmpty) return;
    add(
      UpdateDivineNames(
        bookTitle: book.title,
        versionTitle: book.versionTitle,
        spans: spans,
      ),
    );
  }

  void _onUpdateDivineNames(
    UpdateDivineNames event,
    Emitter<TextBookState> emit,
  ) {
    final current = state;
    if (current is! TextBookLoaded) return;
    // מעבר מהיר בין ספרים — המופעים שייכים לספר הקודם.
    if (current.book.title != event.bookTitle ||
        current.book.versionTitle != event.versionTitle) {
      return;
    }
    emit(current.copyWith(divineNames: event.spans));
  }

  /// [started] — העשרה שכבר רצה בטעינה (לזיהוי המזהה), כדי לא לשאול שוב.
  Future<void> _enrichHeCategoriesInBackground(
    TextBook book, [
    Future<EnrichedBookData>? started,
  ]) async {
    final enriched = await (started ?? enrichHeCategories(book));
    if (isClosed) return;

    final heCategoriesChanged =
        enriched.heCategories != null &&
        enriched.heCategories != book.heCategories;
    final authorChanged =
        enriched.author != null && enriched.author != book.author;
    final heEraChanged = enriched.heEra != null && enriched.heEra != book.heEra;

    // ה-enrichment רץ ברקע; אם ה-bloc נסגר בינתיים אסור להוסיף event.
    if (isClosed) return;

    if ((book.id == null && enriched.resolvedId != null) ||
        heCategoriesChanged ||
        authorChanged ||
        heEraChanged) {
      if (isClosed) return;
      add(
        UpdateResolvedBookId(
          bookTitle: book.title,
          resolvedId: enriched.resolvedId,
          heCategories: heCategoriesChanged ? enriched.heCategories : null,
          author: authorChanged ? enriched.author : null,
          heEra: heEraChanged ? enriched.heEra : null,
        ),
      );
    }
  }

  void _onUpdateResolvedBookId(
    UpdateResolvedBookId event,
    Emitter<TextBookState> emit,
  ) {
    final current = state;
    if (current is! TextBookLoaded) return;
    if (current.book.title != event.bookTitle) return;

    final needsIdUpdate = current.book.id == null && event.resolvedId != null;
    final needsCategoriesUpdate =
        event.heCategories != null &&
        event.heCategories != current.book.heCategories;
    final needsAuthorUpdate =
        event.author != null && event.author != current.book.author;
    final needsHeEraUpdate =
        event.heEra != null && event.heEra != current.book.heEra;

    if (!needsIdUpdate &&
        !needsCategoriesUpdate &&
        !needsAuthorUpdate &&
        !needsHeEraUpdate) {
      return;
    }

    final updatedBook = current.book.copyWith(
      id: needsIdUpdate ? event.resolvedId : null,
      heCategories: needsCategoriesUpdate ? event.heCategories : null,
      author: needsAuthorUpdate ? event.author : null,
      heEra: needsHeEraUpdate ? event.heEra : null,
    );
    emit(current.copyWith(book: updatedBook));
  }
}
