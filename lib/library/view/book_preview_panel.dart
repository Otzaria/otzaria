import 'dart:async';
import 'dart:io';
import 'dart:math' show max, min;

import 'package:otzaria/pdf_book/utils/pdf_font_fallback.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/theme/app_colors.dart';

import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter/foundation.dart' show precisionErrorTolerance;
import 'package:flutter/gestures.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:collection/collection.dart';
import 'package:otzaria/core/messages/messages_exports.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/services/plugin_library_books_registry.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/reader_highlight_pattern.dart';
import 'package:otzaria/search/search_engine_gateway.dart'
    show SearchEngineRequest;
import 'package:otzaria/search/utils/cross_line_result.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/reader_build_policy.dart';
import 'package:otzaria/text_book/utils/reading_segment_navigation.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart'
    show matchFractionInLine;
import 'package:otzaria/settings/settings_exports.dart' hide UpdateFontSize;
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:otzaria/utils/file/page_converter.dart';
import 'package:otzaria/utils/navigation/open_book.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';
import 'package:otzaria/widgets/dialogs/password_dialog.dart';
import 'package:otzaria/pdf_book/utils/pdf_image_budget.dart';
import 'package:otzaria/pdf_book/view/pdf_scrollbar.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text_utils;
import 'package:otzaria/theme/app_shadows.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';

/// פאנל תצוגה מקדימה של ספר בספרייה
/// מציג את תוכן הספר בלי כרטיסיות, בדומה לחלון העיון
class BookPreviewPanel extends StatefulWidget {
  final Book? book;

  /// נקרא בפתיחת הספר בעיון: המיקום הנוכחי, ובמסכת בבלי גם פורמט הפתיחה
  /// שנבחר נקודתית בתצוגה המקדימה (null = לפי ההגדרה).
  final void Function(int index, {bool? forcePdf})? onOpenInReader;

  /// סגירת התוצאה המוצגת, בלי לשנות את העדפת התצוגה המקדימה.
  final VoidCallback? onClose;

  /// מיקום פתיחה בספר טקסט (אינדקס סעיף) — לתצוגה מקדימה של תוצאת חיפוש.
  /// כשמסופק, גם מסכת בבלי מוצגת כטקסט (ולא במהדורת ה-PDF הנלווית), כדי
  /// שהתצוגה תראה את הקטע שנמצא.
  final int? initialTextIndex;

  /// הביטוי שבתוצאה נמשך מ-[initialTextIndex] אל השורה הבאה.
  final bool initialTextContinuesToNextLine;

  /// האם [initialTextIndex] הוא התאמה מילולית; כבוי בתוצאה לפי עניין בלבד.
  final bool initialTextIsSearchResult;

  /// עמוד פתיחה בספר PDF (1-based) — לתצוגה מקדימה של תוצאת חיפוש.
  final int? initialPdfPage;

  /// טקסט להדגשה בסעיף היעד (שאילתת החיפוש שבוצעה).
  final String? searchText;

  /// פרמטרי החיפוש שהניבו את התוצאה. בלעדיהם ההדגשה מכירה רק את השאילתה
  /// המילולית, ותוצאה שהותאמה דרך קידומת או מרחק מוצגת בלי הדגשה (issue #1147).
  final Map<String, Map<String, bool>> searchOptions;
  final Map<int, List<String>> alternativeWords;
  final Map<String, String> spacingValues;
  final SearchMode searchMode;
  final int searchDistance;
  final SearchMatchPolicy matchPolicy;

  /// האם החלונית פתוחה. התוכן שלה יכול להישאר בעץ גם בסגירה.
  final bool isOpen;

  /// הכיתוב כשלא נבחר דבר.
  final String emptyMessage;

  const BookPreviewPanel({
    super.key,
    this.book,
    this.onOpenInReader,
    this.onClose,
    this.initialTextIndex,
    this.initialTextContinuesToNextLine = false,
    this.initialTextIsSearchResult = true,
    this.initialPdfPage,
    this.searchText,
    this.searchOptions = const {},
    this.alternativeWords = const {},
    this.spacingValues = const {},
    this.searchMode = SearchMode.exact,
    this.searchDistance = 0,
    this.matchPolicy = SearchMatchPolicy.standard,
    this.isOpen = true,
    this.emptyMessage = 'בחר ספר לתצוגה מקדימה',
  });

  @override
  State<BookPreviewPanel> createState() => _BookPreviewPanelState();
}

/// גודל הסמל במצב הריק: רוב הרוחב הפנוי, אך לא יותר ממחצית הגובה — כדי שיישאר
/// מקום לכיתוב גם בחלונית נמוכה.
@visibleForTesting
double emptyPreviewIconSize(BoxConstraints constraints) {
  final byHeight = constraints.hasBoundedHeight
      ? constraints.maxHeight / 2
      : double.infinity;
  return min(constraints.maxWidth * 0.6, byHeight).clamp(0.0, 220.0);
}

/// האם פרמטרי החיפוש של התצוגה המקדימה השתנו. ההשוואה עמוקה: המפות נבנות
/// מחדש בכל רינדור, והשוואת זהות הייתה בונה את הטאב מחדש בלי סוף.
@visibleForTesting
bool previewSearchParametersChanged(
  BookPreviewPanel oldWidget,
  BookPreviewPanel newWidget,
) {
  const equality = DeepCollectionEquality();
  return oldWidget.searchText != newWidget.searchText ||
      oldWidget.searchMode != newWidget.searchMode ||
      oldWidget.searchDistance != newWidget.searchDistance ||
      oldWidget.matchPolicy != newWidget.matchPolicy ||
      !equality.equals(oldWidget.searchOptions, newWidget.searchOptions) ||
      !equality.equals(
        oldWidget.alternativeWords,
        newWidget.alternativeWords,
      ) ||
      !equality.equals(oldWidget.spacingValues, newWidget.spacingValues);
}

/// טאב הטקסט שהתצוגה המקדימה מרנדרת. חשוף לבדיקה כדי לנעול את העברת
/// פרמטרי החיפוש — הם קובעים אילו תוצאות מודגשות, ולא רק מה נמצא.
@visibleForTesting
TextBookTab buildPreviewTextTab({
  required TextBook book,
  required int? targetIndex,
  bool continuesToNextLine = false,
  bool markResultLine = true,
  String? searchText,
  Map<String, Map<String, bool>> searchOptions = const {},
  Map<int, List<String>> alternativeWords = const {},
  Map<String, String> spacingValues = const {},
  SearchMode searchMode = SearchMode.exact,
  int searchDistance = 0,
  SearchMatchPolicy matchPolicy = SearchMatchPolicy.standard,
  bool isVisible = true,
  @visibleForTesting TextBookBloc? blocOverride,
}) {
  final hasTarget = targetIndex != null;
  final tab = TextBookTab(
    book: book,
    index: targetIndex ?? 0,
    // התצוגה המקדימה תמיד רציפה.
    showFixedPageView: false,
    searchText: hasTarget ? (searchText ?? '') : '',
    searchOptions: hasTarget ? searchOptions : const {},
    alternativeWords: hasTarget ? alternativeWords : const {},
    spacingValues: hasTarget ? spacingValues : const {},
    searchMode: hasTarget ? searchMode : SearchMode.exact,
    searchDistance: hasTarget ? searchDistance : 0,
    matchPolicy: hasTarget ? matchPolicy : SearchMatchPolicy.standard,
    initialSearchResultLines: hasTarget && markResultLine
        ? searchResultLinesFor(
            targetIndex,
            continuesToNextLine: continuesToNextLine,
          )
        : null,
    openLeftPane: false,
    splitedView: Settings.getValue<bool>('key-splited-view') ?? true,
    // ignore: invalid_use_of_visible_for_testing_member
    blocOverride: blocOverride,
  );
  // התצוגה המקדימה טוענת רק סביב המיקום הנראה: חימום היה טוען את כל הספר
  // ומחזיק אותו בזיכרון גם כשהתצוגה מוסתרת. נשלח לפני LoadContent.
  tab.bloc.add(
    SetTabVisibility(
      isVisible || tab.searchText.trim().isEmpty,
      allowBackgroundWarming: false,
    ),
  );
  return tab;
}

class _BookPreviewPanelState extends State<BookPreviewPanel> {
  TextBookTab? _currentTextTab;
  PdfBook? _companionPdfBook;

  /// פורמט פתיחה שנבחר נקודתית למסכת המוצגת, גובר על ההגדרה (null = ההגדרה).
  bool? _formatOverride;
  PdfViewerController? _pdfController;
  final _pdfFontReloadViewport = PdfFontReloadViewport();
  Completer<void>? _pdfHighlightRequest;
  VoidCallback? _releasePdfHighlightPattern;
  List<PdfTextSearchResult> _pdfHighlights = const [];
  bool _isPdfViewerReady = false;
  bool _pdfFileExists = true;
  double _fontSize = 18.0; // ברירת מחדל לגודל פונט
  DateTime? _lastPdfPrimaryClickAt;
  Offset? _lastPdfPrimaryClickPosition;
  bool? _tabVisible;
  bool get _previewVisible => widget.isOpen && _tabVisible == true;

  final GlobalKey _pdfPreviewToolbarKey = GlobalKey();
  final GlobalKey _pdfVerticalScrollbarKey = GlobalKey();
  final GlobalKey _pdfHorizontalScrollbarKey = GlobalKey();

  @override
  void didUpdateWidget(BookPreviewPanel oldWidget) {
    super.didUpdateWidget(oldWidget);

    // ספר אחר — נצור tab חדש
    if (widget.book != oldWidget.book) {
      _formatOverride = null;
      _disposeCurrentTab();
      if (widget.book != null) {
        _createNewTab();
      }
      return;
    }

    // אותה תוצאה, פרמטרי חיפוש אחרים: שינוי מצב/מרחק/אפשרויות והרצה חוזרת
    // של אותה שאילתה אינם סוגרים את החלונית, והטאב היה מדגיש לפי הישנים.
    final searchChanged = previewSearchParametersChanged(oldWidget, widget);
    if (searchChanged && _pdfController == null) {
      _disposeCurrentTab();
      _createNewTab();
      return;
    }

    // אותו ספר, מיקום יעד אחר (מעבר בין תוצאות חיפוש) — גלילה בלבד,
    // בלי לבנות את הספר מחדש.
    if ((widget.initialTextIndex != oldWidget.initialTextIndex ||
            widget.initialTextContinuesToNextLine !=
                oldWidget.initialTextContinuesToNextLine ||
            widget.initialTextIsSearchResult !=
                oldWidget.initialTextIsSearchResult) &&
        widget.initialTextIndex != null) {
      if (_currentTextTab != null) {
        _scrollPreviewToIndex(widget.initialTextIndex!);
      } else {
        _disposeCurrentTab();
        _createNewTab();
      }
    }
    if (widget.initialPdfPage != oldWidget.initialPdfPage &&
        widget.initialPdfPage != null &&
        _pdfController != null &&
        _pdfController!.isReady) {
      _pdfController!.goToPage(pageNumber: widget.initialPdfPage!);
    }
    final visibilityChanged =
        widget.isOpen != oldWidget.isOpen && _tabVisible == true;
    if (visibilityChanged) _syncTextPreviewVisibility();
    if (searchChanged ||
        widget.initialPdfPage != oldWidget.initialPdfPage ||
        widget.initialTextIsSearchResult !=
            oldWidget.initialTextIsSearchResult) {
      unawaited(_updatePdfHighlights());
    } else if (visibilityChanged) {
      _syncPdfHighlightPattern();
    }
  }

  /// גלילת התצוגה המקדימה הקיימת אל קטע יעד חדש באותו ספר, כולל העברת
  /// סימון שורת התוצאה. אם התוכן עוד לא נטען — נופלים לבנייה מחדש.
  void _scrollPreviewToIndex(int index) {
    final tab = _currentTextTab!;
    final state = tab.bloc.state;
    if (state is! TextBookLoaded) {
      _disposeCurrentTab();
      _createNewTab();
      return;
    }
    tab.bloc.add(
      UpdateSearchResultLines(
        widget.initialTextIsSearchResult
            ? searchResultLinesFor(
                index,
                continuesToNextLine: widget.initialTextContinuesToNextLine,
              )
            : const {},
      ),
    );
    final query = widget.searchText ?? '';
    final revealMatch = widget.initialTextIsSearchResult && query.isNotEmpty;
    double? resolveMatch(int line) {
      final loaded = tab.bloc.state;
      if (loaded is! TextBookLoaded ||
          line >= loaded.content.length ||
          !loaded.isContentLineLoaded(line)) {
        return null;
      }
      if (widget.initialTextContinuesToNextLine) return 1.0;
      return matchFractionInLine(
        loaded.content[line],
        query,
        wholeWord: loaded.searchWholeWord,
        searchOptions: loaded.searchOptions,
        alternativeWords: loaded.alternativeWords,
        spacingValues: loaded.spacingValues,
        isFuzzy: loaded.searchMode == SearchMode.fuzzy,
        searchDistance: loaded.searchDistance,
        matchPolicy: loaded.matchPolicy,
      );
    }

    unawaited(
      tab.lines.scrollToLine(
        index,
        alignment: revealMatch
            ? kSearchResultAnchorAlignment
            : kReadingAnchorAlignment,
        resolveFraction: revealMatch ? resolveMatch : null,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeInOut,
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    text_utils.highlightPatternRevision.addListener(_onHighlightPatternChanged);
    // קבלת גודל הפונט מההגדרות
    _fontSize = Settings.getValue<double>('key-font-size', defaultValue: 18.0)!;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final previous = _tabVisible;
    _tabVisible = TickerMode.valuesOf(context).enabled;
    if (previous == null) {
      _createNewTab();
    } else if (previous != _tabVisible && widget.isOpen) {
      _syncTextPreviewVisibility();
      _syncPdfHighlightPattern();
    }
  }

  void _syncTextPreviewVisibility() {
    final tab = _currentTextTab;
    if (tab != null && tab.searchText.trim().isNotEmpty) {
      tab.bloc.add(
        SetTabVisibility(_previewVisible, allowBackgroundWarming: false),
      );
    }
  }

  @override
  void dispose() {
    text_utils.highlightPatternRevision.removeListener(
      _onHighlightPatternChanged,
    );
    _disposeCurrentTab();
    super.dispose();
  }

  void _disposeCurrentTab() {
    _releasePdfHighlightPattern?.call();
    _releasePdfHighlightPattern = null;
    _clearPdfHighlights();
    _currentTextTab?.dispose();
    _currentTextTab = null;
    _companionPdfBook = null;
    _pdfFontReloadViewport.detach();
    _pdfController = null;
    _isPdfViewerReady = false;
  }

  void _clearPdfHighlights() {
    _pdfHighlightRequest?.complete();
    _pdfHighlightRequest = null;
    _pdfHighlights = const [];
  }

  void _onHighlightPatternChanged() {
    if (_pdfController?.isReady == true &&
        widget.searchText?.trim().isNotEmpty == true) {
      unawaited(_updatePdfHighlights(retainPattern: false));
    }
  }

  void _syncPdfHighlightPattern() {
    final previous = _releasePdfHighlightPattern;
    _releasePdfHighlightPattern =
        _previewVisible &&
            _pdfController?.isReady == true &&
            widget.initialPdfPage != null
        ? retainReaderHighlightPattern(
            SearchEngineRequest(
              query: widget.searchText ?? '',
              facets: const [],
              searchMode: widget.searchMode,
              searchOptions: widget.searchOptions,
              alternativeWords: widget.alternativeWords,
              customSpacing: widget.spacingValues,
              distance: widget.searchDistance,
              anyOrder:
                  widget.matchPolicy.anyOrder &&
                  widget.searchMode != SearchMode.fuzzy,
            ),
            widget.matchPolicy.querySemantics,
          )
        : null;
    previous?.call();
  }

  /// Only the selected result page is needed in the preview. Loading it through
  /// pdfrx's shared cache avoids scanning the book and retaining page geometry.
  Future<void> _updatePdfHighlights({bool retainPattern = true}) async {
    final controller = _pdfController;
    final query = widget.searchText ?? '';
    final pageNumber = widget.initialPdfPage;
    if (retainPattern) _syncPdfHighlightPattern();
    _clearPdfHighlights();
    final request = _pdfHighlightRequest = Completer<void>();
    if (controller == null || !controller.isReady) return;
    controller.invalidate();
    if (query.trim().isEmpty || pageNumber == null) return;
    final parameters = widget;
    final matches = await controller.useDocument((document) async {
      if (pageNumber < 1 || pageNumber > document.pages.length) {
        return const <PdfTextSearchResult>[];
      }
      final page = await document.pages[pageNumber - 1].waitForLoaded(
        cancelLoading: request.future,
      );
      if (page == null || request.isCompleted) {
        return const <PdfTextSearchResult>[];
      }
      final text = await PdfPageTextCache.forDocument(document).load(page);
      if (request.isCompleted) return const <PdfTextSearchResult>[];
      final spans = text_utils.computeHighlightSpans(
        text.fullText,
        query,
        searchOptions: parameters.searchOptions,
        alternativeWords: parameters.alternativeWords,
        spacingValues: parameters.spacingValues,
        isFuzzy: parameters.searchMode == SearchMode.fuzzy,
        searchDistance: parameters.searchDistance,
        matchPolicy: parameters.matchPolicy,
        isSearchResultLine: parameters.initialTextIsSearchResult,
      );
      return [
        for (final span in spans)
          PdfTextSearchResult.fromRange(
            PdfPageTextRange(pageText: text, start: span[0], end: span[1]),
            contextLength: 0,
          ),
      ];
    }, cancelLoading: request);
    if (!mounted || request.isCompleted) return;
    _pdfHighlights = matches ?? const [];
    controller.invalidate();
  }

  void _paintPdfHighlights(Canvas canvas, Rect pageRect, PdfPage page) {
    final paint = Paint()
      ..color =
          _pdfController?.params.matchTextColor ?? AppColors.pdfSearchHighlight;
    for (final match in _pdfHighlights) {
      if (match.pageNumber != page.pageNumber) continue;
      for (final bounds in match.rects) {
        canvas.drawRect(
          bounds
              .toRect(page: page, scaledPageSize: pageRect.size)
              .translate(pageRect.left, pageRect.top),
          paint,
        );
      }
    }
  }

  /// ה-PDF שמוצג בפועל: הספר עצמו, או מהדורת ה-PDF הנלווית של מסכת בבלי.
  PdfBook? get _displayedPdfBook =>
      widget.book is PdfBook ? widget.book as PdfBook : _companionPdfBook;

  void _createNewTab() {
    if (widget.book == null) return;

    // ספרי מסמך יורשים מ-FileBook ולא מ-TextBook — העטיפה דרך
    // toTextBook משמרת id/categoryId/externalLibraryId שדרושים
    // ל-LibraryProviderManager (בלעדיהם getBookContent יחזיר תוכן ריק).
    final book = widget.book;
    final TextBook? textBook = book is TextBook
        ? book
        : book is ConvertibleDocumentBook
        ? book.toTextBook()
        : null;

    if (textBook != null) {
      // מסכת בבלי כשהגדרת הפורמט היא PDF — התצוגה המקדימה מציגה את
      // מהדורת ה-PDF הנלווית, בהתאם לאופן שבו הספר ייפתח בעיון.
      if (widget.initialTextIndex == null &&
          textBook.source.isOfficial &&
          (_formatOverride ?? talmudBavliOpensInPdf()) &&
          isTalmudBavliBook(textBook)) {
        setState(() => _isPdfViewerReady = false);
        _resolveTalmudCompanionPdf(textBook);
        return;
      }
      _createTextTab(textBook);
    } else if (book is PdfBook) {
      final fileExists = File(book.path).existsSync();
      setState(() {
        _isPdfViewerReady = false;
        _pdfFileExists = fileExists;
        _pdfController = PdfViewerController();
      });
    }
  }

  void _createTextTab(TextBook textBook) {
    setState(() {
      _isPdfViewerReady = false;
      _currentTextTab = buildPreviewTextTab(
        book: textBook,
        targetIndex: widget.initialTextIndex,
        continuesToNextLine: widget.initialTextContinuesToNextLine,
        markResultLine: widget.initialTextIsSearchResult,
        searchText: widget.searchText,
        searchOptions: widget.searchOptions,
        alternativeWords: widget.alternativeWords,
        spacingValues: widget.spacingValues,
        searchMode: widget.searchMode,
        searchDistance: widget.searchDistance,
        matchPolicy: widget.matchPolicy,
        isVisible: _previewVisible,
      );
    });
  }

  Future<void> _resolveTalmudCompanionPdf(TextBook textBook) async {
    final requested = widget.book;
    final target = await resolveTalmudBavliPdfBook(
      textBook,
      forcePdf: _formatOverride,
    );
    if (!mounted || !identical(widget.book, requested)) return;
    if (target == null) {
      if (_formatOverride == true) {
        _formatOverride = null;
        UiSnack.showError(
          LibraryMessages.talmudPdfEditionMissing(textBook.title),
        );
      }
      _createTextTab(textBook);
      return;
    }
    setState(() {
      _isPdfViewerReady = false;
      _pdfFileExists = File(target.pdfBook.path).existsSync();
      _companionPdfBook = target.pdfBook;
      _pdfController = PdfViewerController();
    });
  }

  /// האם התצוגה המקדימה מציעה בחירת פורמט — מסכת בבלי רשמית שמוצגת
  /// במלואה (תצוגה מקדימה של תוצאת חיפוש מוצמדת לקטע שנמצא, ואינה מתחלפת).
  bool get _offersFormatChoice {
    final book = widget.book;
    return widget.initialTextIndex == null &&
        book is TextBook &&
        book.source.isOfficial &&
        isTalmudBavliBook(book);
  }

  void _toggleTalmudPreviewFormat() {
    _formatOverride = _companionPdfBook == null;
    _disposeCurrentTab();
    _createNewTab();
  }

  Future<void> _openCurrentPreviewInReader() async {
    final pdfBook = _displayedPdfBook;
    if (pdfBook != null) {
      final currentPage = (_pdfController != null && _pdfController!.isReady)
          ? (_pdfController!.pageNumber ?? 1)
          : 1;
      // מהדורה נלווית: הקולבק מצפה לאינדקס טקסט, והפתיחה בעיון תמפה אותו
      // חזרה לדף ה-PDF לפי הגדרת פורמט הבבלי.
      if (_companionPdfBook != null) {
        final textIndex = await pdfToTextPage(pdfBook, const [], currentPage);
        if (!mounted) return;
        widget.onOpenInReader?.call(textIndex ?? 0, forcePdf: _formatOverride);
        return;
      }
      widget.onOpenInReader?.call(currentPage);
      return;
    }

    // ספר מסמך עובר ל-TextBookTab דרך _createNewTab, ולכן _currentTextTab
    // קיים גם עבורו. בלי הבדיקה הזו לחיצה כפולה על ה-preview הייתה נופלת
    // ל-fallback של 0 ומאבדת את מיקום הגלילה הנוכחי.
    if (_currentTextTab != null) {
      widget.onOpenInReader?.call(
        _currentTextTab!.index,
        forcePdf: _formatOverride,
      );
      return;
    }

    widget.onOpenInReader?.call(0, forcePdf: _formatOverride);
  }

  bool _isPointerInsideWidget(GlobalKey key, Offset globalPosition) {
    final context = key.currentContext;
    if (context == null) return false;

    final renderObject = context.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) {
      return false;
    }

    final widgetOrigin = renderObject.localToGlobal(Offset.zero);
    final widgetRect = widgetOrigin & renderObject.size;
    return widgetRect.contains(globalPosition);
  }

  bool _isPdfPreviewDoubleTapCandidate(PointerDownEvent event) {
    return event.kind == PointerDeviceKind.mouse &&
        event.buttons == kPrimaryMouseButton;
  }

  bool _isPointerInsidePdfChrome(Offset globalPosition) {
    return _isPointerInsideWidget(_pdfPreviewToolbarKey, globalPosition) ||
        _isPointerInsideWidget(_pdfVerticalScrollbarKey, globalPosition) ||
        _isPointerInsideWidget(_pdfHorizontalScrollbarKey, globalPosition);
  }

  void _handlePdfPreviewPointerDown(PointerDownEvent event) {
    if (!_isPdfPreviewDoubleTapCandidate(event)) {
      return;
    }

    if (_isPointerInsidePdfChrome(event.position)) {
      _lastPdfPrimaryClickAt = null;
      _lastPdfPrimaryClickPosition = null;
      return;
    }

    final now = DateTime.now();
    if (_lastPdfPrimaryClickAt != null &&
        _lastPdfPrimaryClickPosition != null &&
        now.difference(_lastPdfPrimaryClickAt!) <= kDoubleTapTimeout &&
        (event.position - _lastPdfPrimaryClickPosition!).distance <=
            kDoubleTapSlop) {
      _lastPdfPrimaryClickAt = null;
      _lastPdfPrimaryClickPosition = null;
      _openCurrentPreviewInReader();
      return;
    }

    _lastPdfPrimaryClickAt = now;
    _lastPdfPrimaryClickPosition = event.position;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.book == null) {
      final empty = LayoutBuilder(
        builder: (context, constraints) => OtzariaEmptyState(
          customIcon: Icon(
            OtzariaIcons.dependent_library_24_regular,
            size: emptyPreviewIconSize(constraints),
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
          title: widget.emptyMessage,
        ),
      );
      if (widget.onClose == null) return empty;
      return Stack(
        children: [
          empty,
          PositionedDirectional(
            top: AppTokens.spaceSM,
            end: AppTokens.spaceMD,
            child: _PreviewCloseButton(onClose: widget.onClose!),
          ),
        ],
      );
    }

    // אם זה ספר חיצוני
    if (widget.book is ExternalLibraryBook) {
      final provider = PluginLibraryBooksRegistry.instance.providerOf(
        widget.book!,
      );
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              OtzariaIcons.link_24_regular,
              size: AppTokens.iconXL,
              color: Theme.of(
                context,
              ).colorScheme.secondary.withValues(alpha: 0.3),
            ),
            const SizedBox(height: 16),
            Text(
              widget.book!.title,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              provider == null
                  ? 'ספר חיצוני - לחץ פעמיים לפתיחה'
                  : 'ספר מ-${provider.title} - ייפתח ב-${provider.title}',
              style: TextStyle(
                fontSize: 14,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            ActionButton.recommended(
              text: provider == null ? 'פתח בעיון' : 'פתח ב-${provider.title}',
              icon: FluentIcons.open_24_regular,
              onPressed: () => widget.onOpenInReader?.call(0),
            ),
          ],
        ),
      );
    }

    // תצוגת ספר PDF (או מהדורת ה-PDF הנלווית של מסכת בבלי)
    final displayedPdf = _displayedPdfBook;
    if (displayedPdf != null && _pdfController != null) {
      return Builder(
        builder: (context) {
          final compact = AppDensity.of(context).isCompact;
          return LayoutBuilder(
            builder: (context, constraints) => Stack(
              children: [
                _buildPdfViewer(displayedPdf.path),
                Positioned(
                  top: compact ? 6 : 8,
                  left: compact ? 20 : 24,
                  child: _PreviewToolbar(
                    key: _pdfPreviewToolbarKey,
                    compact: compact,
                    maxWidth: constraints.maxWidth - (compact ? 20 : 24),
                    onZoomIn: () => _pdfController?.zoomUp(),
                    onZoomOut: () => _pdfController?.zoomDown(),
                    onOpen: _openCurrentPreviewInReader,
                    onClose: widget.onClose,
                    showingPdf: true,
                    onToggleFormat: _companionPdfBook != null
                        ? _toggleTalmudPreviewFormat
                        : null,
                  ),
                ),
              ],
            ),
          );
        },
      );
    }

    // תצוגת ספר טקסט
    if (_currentTextTab == null) {
      return const Center(child: CircularProgressIndicator());
    }

    return BlocBuilder<SettingsBloc, SettingsState>(
      buildWhen: (p, c) => p.textDisplayPolicy != c.textDisplayPolicy,
      builder: (context, settingsState) {
        final compact = AppDensity.of(context).isCompact;
        return LayoutBuilder(
          builder: (context, constraints) => Stack(
            children: [
              GestureDetector(
                onDoubleTap: _openCurrentPreviewInReader,
                child: BlocProvider.value(
                  value: _currentTextTab!.bloc,
                  child: BlocBuilder<TextBookBloc, TextBookState>(
                    bloc: _currentTextTab!.bloc,
                    // גלילה משדרת visibleIndices; בלי הסינון כל הקורא נבנה מחדש.
                    buildWhen: shouldRebuildReader,
                    builder: (context, state) {
                      if (state is TextBookInitial) {
                        _currentTextTab!.bloc.add(
                          LoadContent(
                            fontSize: _fontSize,
                            showSplitView: false,
                            removeNikud: settingsState.defaultRemoveNikud,
                            loadCommentators: false,
                          ),
                        );
                        return _buildSkeletonLoading();
                      }
                      if (state is TextBookLoading) {
                        return _buildSkeletonLoading();
                      }
                      if (state is TextBookError) {
                        return Center(
                          child: Text(
                            'שגיאה: ${state.message}',
                          ),
                        );
                      }
                      if (state is TextBookLoaded) {
                        // key לפי הטאב: החלפת יעד (ספר/מיקום) בונה רשימה
                        // טרייה שנפתחת ב-initialScrollIndex של היעד החדש.
                        return CombinedView(
                          key: ObjectKey(_currentTextTab),
                          data: state.content,
                          textSize: _fontSize,
                          openBookCallback: (tab) =>
                              openPreparedTab(context, tab),
                          openLeftPaneTab: (index, {String? searchText}) {},
                          showCommentaryAsExpansionTiles: false,
                          tab: _currentTextTab!,
                          isPreviewMode: true,
                        );
                      }
                      return const SizedBox.shrink();
                    },
                  ),
                ),
              ),
              Positioned(
                top: compact ? 10 : 14,
                left: compact ? 16 : 20,
                child: _PreviewToolbar(
                  compact: compact,
                  maxWidth: constraints.maxWidth - (compact ? 16 : 20),
                  onZoomIn: () {
                    setState(() {
                      _fontSize = (_fontSize + 2).clamp(10.0, 50.0);
                    });
                    _currentTextTab!.bloc.add(UpdateFontSize(_fontSize));
                  },
                  onZoomOut: () {
                    setState(() {
                      _fontSize = (_fontSize - 2).clamp(10.0, 50.0);
                    });
                    _currentTextTab!.bloc.add(UpdateFontSize(_fontSize));
                  },
                  onOpen: () => widget.onOpenInReader?.call(
                    _currentTextTab?.index ?? 0,
                    forcePdf: _formatOverride,
                  ),
                  onClose: widget.onClose,
                  onToggleFormat: _offersFormatChoice
                      ? _toggleTalmudPreviewFormat
                      : null,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  final GlobalKey<AppContextMenuRegionState> _pdfContextMenuKey = GlobalKey();

  static double _initialPdfPreviewZoom(
    PdfDocument _,
    PdfViewerController controller,
    double _,
    double coverScale,
  ) {
    final view = controller.viewSize;
    final document = controller.documentSize;
    if (view.width <= AppTokens.scrollbarGutter ||
        document.height * coverScale <= view.height + precisionErrorTolerance) {
      return coverScale;
    }
    // כשהפס יופיע, הצופה ישמר את הזום. מתאימים מראש לרוחב שיישאר.
    return max(
      view.height / document.height,
      (view.width - AppTokens.scrollbarGutter) / document.width,
    );
  }

  /// בניית PDF viewer דרך נתיב הקובץ
  Widget _buildPdfViewer(String filePath) {
    if (!_pdfFileExists) {
      return const Center(
        child: Text('הספר איננו קיים'),
      );
    }
    final controller = _pdfController!;
    void forwardScrollbarPanZoom(PointerEvent event) {
      if (controller.isReady) controller.handlePointerPanZoomEvent(event);
    }

    final viewer = AppContextMenuRegion(
      key: _pdfContextMenuKey,
      // לחיצה ארוכה נתפסת ב-onGeneralTap, אחרת pdfrx פותח עליה תפריט Flutter.
      openOnLongPress: false,
      menuBuilder: (_, _) {
        final selection = controller.isReady
            ? controller.textSelectionDelegate
            : null;
        return [
          AppContextMenuEntry(
            label: 'העתק',
            icon: FluentIcons.copy_24_regular,
            enabled:
                selection != null &&
                selection.hasSelectedText &&
                selection.isCopyAllowed,
            onTap: () => selection?.copyTextSelection(),
          ),
        ];
      },
      child: PdfViewer(
        PdfFontFallback.documentRef(
          filePath,
          initialPageNumber: widget.initialPdfPage ?? 1,
          passwordProvider: () async =>
              mounted && identical(_pdfController, controller)
              ? passwordDialog(context)
              : null,
        ),
        key: ValueKey('pdf_${widget.book!.title}'),
        initialPageNumber: widget.initialPdfPage ?? 1,
        controller: controller,
        params: PdfViewerParams(
          calculateInitialPageNumber: _pdfFontReloadViewport.initialPage,
          backgroundColor: Theme.of(context).colorScheme.surface,
          maxImageBytesCachedOnMemory: kPdfPreviewImageBudgetBytes,
          imageCacheBudget: pdfSharedImageBudget,
          zoomStepsDelegateProvider:
              const PdfViewerZoomStepsDelegateProviderSmart(),
          sizeDelegateProvider: const PdfViewerSizeDelegateProviderLegacy(
            maxScale: 10,
            calculateInitialZoom: _initialPdfPreviewZoom,
          ),
          horizontalCacheExtent: 0,
          verticalCacheExtent: 1,
          pageAnchor: PdfPageAnchor.top,
          layoutStrategy: const SequentialPagesLayout(margin: 4, spacing: 4),
          // כמו בקורא: ברירת המחדל של pdfrx (0.2) איטית פי 5 מגלגלת בטקסט.
          scrollByMouseWheel: 1.0,
          pagePaintCallbacks: [_paintPdfHighlights],
          onGeneralTap: (tapContext, _, details) {
            if (details.type == PdfViewerGeneralTapType.secondaryTap) {
              return true;
            }
            if (details.type != PdfViewerGeneralTapType.longPress) {
              return false;
            }
            final box = tapContext.findRenderObject();
            _pdfContextMenuKey.currentState?.openMenuAt(
              box is RenderBox
                  ? box.localToGlobal(details.localPosition)
                  : details.localPosition,
              kind: PointerDeviceKind.touch,
            );
            return true;
          },
          onDocumentChanged: (document) {
            if (!mounted || !identical(_pdfController, controller)) return;
            _clearPdfHighlights();
            if (document == null) _pdfFontReloadViewport.detach();
            // מסמך חדש מאפס את הפריסה עד onViewerReady, ו-documentSize זורק בלעדיה.
            if (!_isPdfViewerReady) return;
            setState(() => _isPdfViewerReady = false);
          },
          onViewerReady: (document, controller) {
            if (!mounted || !identical(controller, _pdfController)) return;
            _pdfFontReloadViewport.restore(document, controller);
            if (!_isPdfViewerReady) setState(() => _isPdfViewerReady = true);
            unawaited(_updatePdfHighlights());
          },
          viewerOverlayBuilder: (context, size, handleLinkTap) => [
            if (_isPdfViewerReady)
              KeyedSubtree(
                key: _pdfHorizontalScrollbarKey,
                child: PdfHorizontalScrollbar(
                  controller: controller,
                  trackThickness: 10.0,
                ),
              ),
          ],
        ),
      ),
    );
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _handlePdfPreviewPointerDown,
      child: LayoutBuilder(
        builder: (context, constraints) => ListenableBuilder(
          listenable: controller,
          child: viewer,
          builder: (context, child) {
            final showScrollbar =
                _isPdfViewerReady &&
                controller.isReady &&
                constraints.maxWidth > AppTokens.scrollbarGutter &&
                constraints.maxHeight > 0 &&
                controller.documentSize.height * controller.currentZoom >
                    constraints.maxHeight + precisionErrorTolerance;
            return Row(
              textDirection: TextDirection.ltr,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: child!),
                if (showScrollbar)
                  SizedBox(
                    key: _pdfVerticalScrollbarKey,
                    width: AppTokens.scrollbarGutter,
                    child: Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerSignal: (event) {
                        if (event is PointerScrollEvent && controller.isReady) {
                          GestureBinding.instance.pointerSignalResolver
                              .register(
                                event,
                                controller.handlePointerSignalEvent,
                              );
                        }
                      },
                      onPointerPanZoomStart: forwardScrollbarPanZoom,
                      onPointerPanZoomUpdate: forwardScrollbarPanZoom,
                      onPointerPanZoomEnd: forwardScrollbarPanZoom,
                      onPointerCancel: (event) {
                        if (event.kind == PointerDeviceKind.trackpad) {
                          forwardScrollbarPanZoom(event);
                        }
                      },
                      child: Stack(
                        children: [
                          PdfScrollbar(
                            controller: controller,
                            orientation: ScrollbarOrientation.right,
                            trackThickness: AppTokens.scrollbarThickness,
                            thumbMinSize: min(50.0, constraints.maxHeight / 2),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildSkeletonLoading() {
    return const SingleChildScrollView(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 24.0, vertical: 16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SkeletonLines(widths: [0.25], lineHeight: 36, spacing: 16),
            SkeletonLines(widths: [0.2], lineHeight: 28, spacing: 20),
            SkeletonLines(
              widths: [0.95, 0.92, 0.88, 0.94, 0.85],
              lineHeight: 18,
              spacing: 10,
            ),
            SizedBox(height: 24),
            SkeletonLines(widths: [0.18], lineHeight: 28, spacing: 20),
            SkeletonLines(
              widths: [0.93, 0.89, 0.96, 0.87, 0.91, 0.82],
              lineHeight: 18,
              spacing: 10,
            ),
            SizedBox(height: 24),
            SkeletonLines(widths: [0.22], lineHeight: 28, spacing: 20),
            SkeletonLines(
              widths: [0.94, 0.88, 0.92, 0.86],
              lineHeight: 18,
              spacing: 10,
            ),
          ],
        ),
      ),
    );
  }
}

class _PreviewToolbar extends StatelessWidget {
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onOpen;
  final VoidCallback? onClose;
  final bool compact;

  /// הרוחב שנשאר לסרגל עד קצה התצוגה; מעבר לו הכפתורים יורדים לשורה נוספת.
  final double maxWidth;

  /// החלפת פורמט התצוגה של מסכת בבלי (טקסט/PDF); null = אין בחירה כזו.
  final VoidCallback? onToggleFormat;
  final bool showingPdf;

  const _PreviewToolbar({
    super.key,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onOpen,
    this.onClose,
    this.compact = false,
    required this.maxWidth,
    this.onToggleFormat,
    this.showingPdf = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // כשאין לסרגל מקום בשורה אחת (חלונית צרה) הכפתורים יורדים לשורה נוספת,
    // ולא נחתכים מחוץ לתצוגה (issue #6080).
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth < 0 ? 0 : maxWidth),
      child: Material(
        color: cs.surfaceContainerHigh,
        shape: AppTokens.roundedShape,
        elevation: AppTokens.elevation1,
        shadowColor: AppShadows.color(cs),
        child: Wrap(
          children: [
            SquareIconButton.toolbar(
              slim: compact,
              tooltip: 'הגדל טקסט',
              icon: FluentIcons.zoom_in_24_regular,
              onPressed: onZoomIn,
            ),
            SquareIconButton.toolbar(
              slim: compact,
              tooltip: 'הקטן טקסט',
              icon: FluentIcons.zoom_out_24_regular,
              onPressed: onZoomOut,
            ),
            if (onToggleFormat != null)
              SquareIconButton.toolbar(
                slim: compact,
                tooltip: showingPdf ? 'הצג כטקסט' : 'הצג כ-PDF',
                icon: showingPdf
                    ? OtzariaIcons.book_alef_24_regular
                    : OtzariaIcons.book_pdf_24_regular,
                onPressed: onToggleFormat,
              ),
            SquareIconButton.toolbar(
              slim: compact,
              tooltip: 'פתח בעיון (או לחץ פעמיים על הספר)',
              icon: FluentIcons.open_24_regular,
              onPressed: onOpen,
            ),
            if (onClose != null) _PreviewCloseButton(onClose: onClose!),
          ],
        ),
      ),
    );
  }
}

class _PreviewCloseButton extends StatelessWidget {
  const _PreviewCloseButton({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => SquareIconButton.toolbar(
    tooltip: context.settingsText('סגור תצוגה מקדימה'),
    icon: FluentIcons.dismiss_24_regular,
    onPressed: onClose,
  );
}
