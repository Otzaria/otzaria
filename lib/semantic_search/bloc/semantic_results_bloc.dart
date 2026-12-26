import 'package:otzaria/semantic_search/models/semantic_plugin_types.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/diagnostics/developer_diagnostics.dart';
import 'package:otzaria/search/models/search_result_pages.dart';
import 'package:otzaria/search/search_paint_trace.dart';
import 'package:otzaria/core/messages/semantic_search_messages.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search_feedback/search_feedback_api.dart';
import 'package:otzaria/search_feedback/search_feedback_service.dart';
import 'package:otzaria/semantic_search/bloc/semantic_results_event.dart';
import 'package:otzaria/semantic_search/bloc/semantic_results_state.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/models/semantic_feedback_snapshots.dart';
import 'package:otzaria/semantic_search/models/semantic_result_item.dart';
import 'package:otzaria/semantic_search/repository/semantic_results_source.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_types.dart'
    show MergedSibling, SemanticPassageHighlight;

export 'semantic_results_event.dart';
export 'semantic_results_state.dart';

/// האם התוצאה מספר אישי (או מקור שאינו הספרייה); בספק — כן.
typedef SemanticUserBookResolver = Future<bool> Function(SemanticResultItem);

/// הפסקה המלאה של התוצאה; `null` כשלא נמצאה.
typedef SemanticPassageResolver = Future<String?> Function(SemanticResultItem);

/// רק תוצאה בעלת זהות ספרייה רשמית נחשבת ציבורית.
bool semanticResultIsPrivate(Book? book) =>
    !(book?.hasOfficialSemanticIdentity ?? false);

/// תלויות הטלמטריה; ברירת המחדל [SearchFeedbackService.instance], בגישה הראשונה.
class SemanticFeedbackPorts {
  SemanticFeedbackPorts({
    SearchFeedbackRecorder Function()? recorder,
    SearchFeedbackConsentStore Function()? consent,
    String Function()? newId,
    Future<void> Function()? whenQueued,
  }) : _recorder = recorder ?? (() => SearchFeedbackService.instance),
       _consent = consent ?? (() => SearchFeedbackService.instance),
       _newId = newId ?? (() => SearchFeedbackService.instance.newId()),
       _whenQueued =
           whenQueued ?? (() => SearchFeedbackService.instance.whenQueued());

  final SearchFeedbackRecorder Function() _recorder;
  final SearchFeedbackConsentStore Function() _consent;
  final String Function() _newId;
  final Future<void> Function() _whenQueued;

  SearchFeedbackRecorder get recorder => _recorder();
  SearchFeedbackConsentStore get consent => _consent();
  String newId() => _newId();

  /// מסתיים כשהאירועים שנרשמו נכתבו לתור.
  Future<void> whenQueued() => _whenQueued();
}

class _PageFeedback {
  _PageFeedback(this.offset, this.length);

  final int offset;
  final int length;
  final ready = Completer<List<bool>>();
}

typedef _ConsentStamp = ({int observed, int? service});

class _SearchFeedback {
  _SearchFeedback(this.consentEpoch);

  final _ConsentStamp consentEpoch;
  final pages = <_PageFeedback>[];
  final votes = <int, SearchFeedbackVote>{};
  SemanticSearchContext? context;
  int pendingActions = 0;

  Future<bool> isUserBook(int index) async {
    for (final page in pages.reversed) {
      final local = index - page.offset;
      if (local >= 0 && local < page.length) {
        return (await page.ready.future)[local];
      }
    }
    return true;
  }
}

/// תוצאות החיפוש הסמנטי של כרטיסייה אחת, והטלמטריה שלהן.
class SemanticResultsBloc
    extends Bloc<SemanticResultsEvent, SemanticResultsState> {
  SemanticResultsBloc({
    SemanticSourceResolver? resolveSource,
    SemanticFeedbackPorts? feedback,
    SemanticUserBookResolver? isUserBook,
    SemanticPassageResolver? resolvePassage,
    DateTime Function()? clock,
    this.afterResultsFrame,
    this.pageSize = 30,
  }) : _resolveSource = resolveSource ?? resolveSemanticResultsSource,
       _feedback = feedback ?? SemanticFeedbackPorts(),
       _isUserBook = isUserBook ?? ((item) async => true),
       _resolvePassage = resolvePassage ?? resolveSemanticPassage,
       _clock = clock ?? DateTime.now,
       super(const SemanticResultsState()) {
    on<SemanticSearchSubmitted>(_onSubmitted);
    on<SemanticMoreResultsRequested>(_onMoreRequested);
    on<SemanticSearchCancelRequested>(_onCancelRequested);
    on<SemanticVoteToggled>(_onVoteToggled);
    on<SemanticHighlightsRequested>(
      _onHighlightsRequested,
      transformer: sequential(),
    );
  }

  /// כמה תוצאות בכל קריאה לסימון — כך חיפוש חדש לא ממתין לרשימה ארוכה.
  static const int highlightBatchSize = 6;

  // מגבילים בדיקות מקור במקביל כדי שלא להתחיל את כל העמוד לפני שאפשר לבטלו.
  static const int _maxUserBookChecksInFlight = 8;

  /// The UI supplies its next frame boundary; headless callers need no frame.
  final Future<void> Function()? afterResultsFrame;
  final int pageSize;
  final SemanticSourceResolver _resolveSource;
  final SemanticFeedbackPorts _feedback;
  final SemanticUserBookResolver _isUserBook;
  final SemanticPassageResolver _resolvePassage;
  final DateTime Function() _clock;

  SemanticResultsSource? _source;
  _SearchFeedback? _searchFeedback;
  StreamSubscription<SearchFeedbackConsent>? _consentSubscription;
  int _consentEpoch = 0;
  late final SearchFeedbackConsentStore _consent = _feedback.consent;
  final _contextConsentEpoch = Expando<_ConsentStamp>();
  _ConsentStamp get _consentStamp {
    final consent = _consent;
    return (
      observed: _consentEpoch,
      service: consent is SearchFeedbackService ? consent.consentEpoch : null,
    );
  }

  bool _canRecord(_SearchFeedback run) =>
      !isClosed && run.consentEpoch == _consentStamp && _isCollecting;

  String? _executedMode;
  Future<void>? _pageFeedback;
  int _votesWaitingForClassification = 0;

  /// Captures the current list for a user action made before its metadata arrived.
  Future<SemanticSearchContext?> feedbackContextFor(int searchId) async {
    if (searchId != state.searchId) return null;
    await _pageFeedback;
    return !isClosed && searchId == state.searchId ? searchContext : null;
  }

  final List<bool> _userBookFlags = [];
  final _publicVotes = <({String filePath, BigInt id}), SearchFeedbackVote>{};
  int _generation = 0;
  SemanticSearchPaintTrace? _paintTrace;
  SemanticSearchPaintTrace? get paintTrace => _paintTrace;
  SemanticCancelHandle? _highlightCancel;

  /// ההקשר של החיפוש האחרון שהוצג; `null` לפני חיפוש.
  SemanticSearchContext? get searchContext => _searchFeedback?.context;

  /// האם התוצאה במיקום [index] מספר אישי (בספק — כן).
  bool isUserBookAt(int index) =>
      index < 0 || index >= _userBookFlags.length || _userBookFlags[index];

  bool get _isCollecting {
    try {
      return _consent.consent == SearchFeedbackConsent.granted &&
          _feedback.recorder.isCollecting;
    } catch (error) {
      debugPrint('[SemanticResults] consent: $error');
      return false;
    }
  }

  Future<void> _onSubmitted(
    SemanticSearchSubmitted event,
    Emitter<SemanticResultsState> emit, {
    bool refresh = false,
  }) async {
    final generation = ++_generation;
    _paintTrace?.cancel();
    final diagnosticsSession = DeveloperDiagnostics.instance.collectionSession;
    final trace = _paintTrace = diagnosticsSession == null
        ? null
        : SemanticSearchPaintTrace(generation, diagnosticsSession);
    _source?.cancel();
    unawaited(_source?.endSession());
    _source = null;
    _executedMode = null;
    _pageFeedback = null;
    _votesWaitingForClassification = 0;
    _highlightCancel?.cancel();
    _highlightCancel = SemanticCancelHandle();
    _searchFeedback = null;
    _userBookFlags.clear();
    if (!refresh) _publicVotes.clear();
    final options = event.options;
    emit(
      SemanticResultsState(
        status: SemanticResultsStatus.loading,
        options: options,
        searchId: generation,
      ),
    );
    if (_consent.consent != SearchFeedbackConsent.granted) {
      emit(
        state.copyWith(
          status: SemanticResultsStatus.unavailable,
          message: SemanticSearchMessages.consentRequired,
        ),
      );
      return;
    }
    _consentSubscription ??= _consent.changes.listen((consent) {
      if (consent != SearchFeedbackConsent.granted) _consentEpoch++;
    }, onError: (Object _) => _consentEpoch++);
    final feedbackRun = _searchFeedback = _SearchFeedback(_consentStamp);
    SemanticResultsSource? source;
    try {
      source = await _resolveSource();
    } catch (error, stackTrace) {
      debugPrint('[SemanticResults] source: $error\n$stackTrace');
    }
    if (generation != _generation) return;
    if (source == null) {
      emit(
        state.copyWith(
          status: SemanticResultsStatus.unavailable,
          message: SemanticSearchMessages.notReady,
        ),
      );
      return;
    }
    final resolvedSource = source;
    _source = resolvedSource;
    final startedAt = _clock();
    trace?.fetching();
    final page = await _fetch(source, options, 0, generation, emit);
    if (generation != _generation) return;
    if (page == null) {
      unawaited(source.endSession());
      return;
    }
    trace?.received(
      engineLatencyMs: source.isDebugPreview ? null : page.latencyMs,
    );
    _executedMode = page.executedMode;

    // בלי זה כשל של החלק הסמנטי נראה כ"אין תוצאות".
    final semanticFailed = page.fallbackKind != null;
    final failedEmpty = semanticFailed && page.items.isEmpty;
    emit(
      state.copyWith(
        status: failedEmpty
            ? SemanticResultsStatus.failed
            : SemanticResultsStatus.loaded,
        items: page.items,
        morePages: page.hasMore,
        isDebugPreview: source.isDebugPreview,
        message: failedEmpty
            ? SemanticSearchMessages.semanticPartFailed
            : refresh
            ? SemanticSearchMessages.resultsRefreshed
            : null,
        onlyLexical: semanticFailed && !failedEmpty,
        candidateWindowTruncated: page.candidateWindowTruncated,
      ),
    );
    add(SemanticHighlightsRequested(generation, 0, page.items.length));
    if (!page.hasMore) unawaited(source.endSession());
    await (_pageFeedback = _preparePageFeedback(
      page,
      0,
      feedbackRun,
      emit,
      createContext: () async => SemanticSearchContext(
        searchSessionId: _feedback.newId(),
        query: options.query,
        startedAt: startedAt,
        params: buildSemanticParamsSnapshot(
          options,
          pageSize: pageSize,
          ranking: resolvedSource.ranking,
        ),
        response: buildSemanticResponseSnapshot(page),
        engine: await _engineSnapshot(resolvedSource),
      ),
    ));
  }

  Future<void> _onMoreRequested(
    SemanticMoreResultsRequested event,
    Emitter<SemanticResultsState> emit,
  ) async {
    final source = _source;
    final options = state.options;
    final feedbackRun = _searchFeedback;
    if (source == null ||
        feedbackRun == null ||
        options == null ||
        state.isLoadingMore ||
        !state.hasMore) {
      return;
    }
    final generation = _generation;
    final searchId = state.searchId;
    final offset = state.items.length;
    emit(state.copyWith(isLoadingMore: true, clearMessage: true));
    if (_votesWaitingForClassification > 0) {
      // A vote made before source classification must still affect this page.
      await feedbackContextFor(searchId);
      if (generation != _generation) return;
    }
    final page = await _fetch(source, options, offset, generation, emit);
    if (generation != _generation) return;
    if (page == null) {
      emit(state.copyWith(isLoadingMore: false));
      return;
    }
    // עמוד מסדר חדש מחליף את הרשימה ומתחיל הקשר משוב חדש.
    if (page.sessionRestarted || page.executedMode != _executedMode) {
      await _onSubmitted(SemanticSearchSubmitted(options), emit, refresh: true);
      return;
    }
    emit(
      state.copyWith(
        isLoadingMore: false,
        clearMessage: true,
        items: SearchResultPages.append(state.items, page.items),
        // עמוד ריק אומר שאין עוד, גם כשהמקור דיווח אחרת.
        morePages: page.items.isNotEmpty && page.hasMore,
        candidateWindowTruncated:
            state.candidateWindowTruncated || page.candidateWindowTruncated,
      ),
    );
    add(
      SemanticHighlightsRequested(searchId, offset, offset + page.items.length),
    );
    if (!state.morePages) unawaited(source.endSession());
    await (_pageFeedback = _preparePageFeedback(
      page,
      offset,
      feedbackRun,
      emit,
      previous: _pageFeedback,
    ));
  }

  /// Prepare feedback in display order, after the frame containing this page.
  /// Until its flags arrive, every item in the page is private.
  Future<void> _preparePageFeedback(
    SemanticResultsPage page,
    int offset,
    _SearchFeedback run,
    Emitter<SemanticResultsState> emit, {
    Future<SemanticSearchContext> Function()? createContext,
    Future<void>? previous,
  }) async {
    final feedback = _PageFeedback(offset, page.items.length);
    run.pages.add(feedback);
    bool current() =>
        !emit.isDone && !isClosed && identical(run, _searchFeedback);
    bool needed() => current() || (run.pendingActions > 0 && _canRecord(run));
    try {
      await previous;
      if (!needed()) return;
      await afterResultsFrame?.call();
      if (!needed()) return;
      final context = createContext == null
          ? run.context
          : await createContext();
      if (context == null || !needed()) return;
      final flags = await _userFlags(page.items, needed);
      if (!needed()) return;
      run.context = context;
      _contextConsentEpoch[context] = run.consentEpoch;
      if (current()) {
        _userBookFlags.addAll(flags);
        final restored = _votesForPage(page.items, offset);
        if (restored.isNotEmpty) {
          run.votes.addAll(restored);
          emit(state.copyWith(votes: Map.of(run.votes)));
        }
      }
      if (_canRecord(run)) {
        if (offset == 0) _feedback.recorder.recordSearch(context);
        if (offset == 0 || page.items.isNotEmpty) {
          _recordShown(context, offset, page.items, flags);
        }
      }
      feedback.ready.complete(flags);
    } catch (_) {
      debugPrint('[SemanticResults] Feedback preparation failed');
    } finally {
      if (!feedback.ready.isCompleted) {
        feedback.ready.complete(List<bool>.filled(page.items.length, true));
      }
    }
  }

  /// מסמן ברקע, לפי סדר התצוגה, את התוצאות שנמצאו לפי עניין בלבד. כשל משאיר
  /// את הקטע המקורי; תשובה של חיפוש קודם נזרקת.
  Future<void> _onHighlightsRequested(
    SemanticHighlightsRequested event,
    Emitter<SemanticResultsState> emit,
  ) async {
    final source = _source;
    final cancel = _highlightCancel;
    final query = state.options?.query;
    if (source == null || cancel == null || query == null) return;
    bool isCurrent() =>
        !cancel.isCancelled &&
        event.searchId == state.searchId &&
        state.status == SemanticResultsStatus.loaded;
    if (!isCurrent()) return;
    final end = math.min(event.end, state.items.length);
    final pending = [
      for (var i = event.start; i < end; i++)
        if (state.items[i].wantsPassageHighlight &&
            !state.passageHighlights.containsKey(i))
          i,
    ];
    for (var from = 0; from < pending.length; from += highlightBatchSize) {
      final indices = pending.sublist(
        from,
        math.min(from + highlightBatchSize, pending.length),
      );
      final items = [for (final i in indices) state.items[i]];
      final List<SemanticPassageHighlight> marked;
      try {
        marked = await source.passageHighlights(query, items, cancel);
      } catch (error) {
        if (!cancel.isCancelled) debugPrint('[SemanticResults] mark: $error');
        return;
      }
      if (!isCurrent()) return;
      final highlights = Map<int, String>.of(state.passageHighlights);
      for (var k = 0; k < indices.length && k < marked.length; k++) {
        final highlight = marked[k];
        final item = items[k];
        if (highlight.isHighlighted &&
            highlight.snippetHtml.isNotEmpty &&
            highlight.filePath == item.filePath &&
            highlight.id == item.id) {
          highlights[indices[k]] = highlight.snippetHtml;
        }
      }
      if (highlights.length != state.passageHighlights.length) {
        emit(state.copyWith(passageHighlights: highlights));
      }
    }
  }

  void _onCancelRequested(
    SemanticSearchCancelRequested event,
    Emitter<SemanticResultsState> emit,
  ) {
    if (state.status != SemanticResultsStatus.loading && !state.isLoadingMore) {
      return;
    }
    _generation++;
    _source?.cancel();
    if (state.status == SemanticResultsStatus.loading) {
      unawaited(_source?.endSession());
    }
    emit(
      state.status == SemanticResultsStatus.loading
          ? state.copyWith(status: SemanticResultsStatus.cancelled)
          : state.copyWith(isLoadingMore: false),
    );
  }

  Future<void> _onVoteToggled(
    SemanticVoteToggled event,
    Emitter<SemanticResultsState> emit,
  ) async {
    final index = event.index;
    if (index < 0 ||
        index >= state.items.length ||
        (event.searchId != null && event.searchId != state.searchId)) {
      return;
    }
    final run = _searchFeedback;
    if (run == null) return;
    final item = state.items[index];
    bool current() => identical(run, _searchFeedback) && !emit.isDone;
    run.pendingActions++;
    try {
      bool isUserBook;
      if (index < _userBookFlags.length) {
        isUserBook = _userBookFlags[index];
      } else {
        _votesWaitingForClassification++;
        try {
          isUserBook = await run.isUserBook(index);
        } finally {
          if (identical(run, _searchFeedback)) {
            _votesWaitingForClassification--;
          }
        }
      }
      final SearchFeedbackVote recorded;
      if (run.votes[index] == event.vote) {
        run.votes.remove(index);
        recorded = SearchFeedbackVote.cleared;
      } else {
        run.votes[index] = event.vote;
        recorded = event.vote;
      }
      if (current()) {
        if (!isUserBook) {
          final key = (filePath: item.filePath, id: item.id);
          if (recorded == SearchFeedbackVote.cleared) {
            _publicVotes.remove(key);
          } else {
            _publicVotes[key] = recorded;
          }
        }
        emit(state.copyWith(votes: Map.of(run.votes)));
      }
      final context = run.context;
      if (context == null || isUserBook || !_canRecord(run)) return;
      final snapshot = await _fullSnapshot(item, index, isUserBook: false);
      if (_canRecord(run)) {
        _feedback.recorder.recordVote(context, snapshot, recorded);
      }
    } finally {
      run.pendingActions--;
    }
  }

  /// רושם פתיחה של התוצאה [index] (או של [sibling] שבכרטיס שלה) ומחזיר את
  /// ה-openId למעקב העיון; `null` כשאין מה לרשום (ספר אישי, אין הסכמה).
  Future<String?> recordOpen(
    int index,
    SearchFeedbackOpenVia via, {
    MergedSibling? sibling,
    SemanticSearchContext? expectedContext,
    SemanticResultItem? expectedItem,
  }) async => (await recordOpenWithContext(
    index,
    via,
    sibling: sibling,
    expectedContext: expectedContext,
    expectedItem: expectedItem,
  ))?.openId;

  /// Captures the result at the start of the user action. [opened] confirms
  /// navigation succeeded, even when it has already hidden the results screen.
  Future<({SemanticSearchContext context, String openId})?>
  recordOpenWithContext(
    int index,
    SearchFeedbackOpenVia via, {
    MergedSibling? sibling,
    SemanticSearchContext? expectedContext,
    SemanticResultItem? expectedItem,
    Future<bool>? opened,
  }) async {
    final run = _searchFeedback;
    if (run == null ||
        !_canRecord(run) ||
        index < 0 ||
        index >= state.items.length ||
        (expectedContext != null && !identical(expectedContext, run.context))) {
      return null;
    }
    final parent = state.items[index];
    if (expectedItem != null && parent != expectedItem) return null;
    final item = sibling == null ? parent : parent.forSibling(sibling);
    run.pendingActions++;
    try {
      if (opened != null && !await opened) return null;
      if (!_canRecord(run)) return null;
      final parentIsPrivate = await run.isUserBook(index);
      final context = run.context;
      if (context == null || !_canRecord(run)) return null;
      if (sibling == null) {
        if (parentIsPrivate) return null;
      } else {
        try {
          if (await _isUserBook(item)) return null;
        } catch (_) {
          return null;
        }
      }
      if (!_canRecord(run)) return null;
      final snapshot = await _fullSnapshot(item, index, isUserBook: false);
      if (!_canRecord(run)) return null;
      return (
        context: context,
        openId: _feedback.recorder.recordOpen(context, snapshot, via),
      );
    } finally {
      run.pendingActions--;
    }
  }

  /// מדווח על זמן העיון בתוצאה שנפתחה ב-[recordOpen]; מסתיים כשנכתב לתור.
  Future<void> recordDwell(
    SemanticSearchContext context,
    String openId,
    Duration dwell,
    SearchFeedbackDwellEnd end,
  ) async {
    if (isClosed ||
        _contextConsentEpoch[context] != _consentStamp ||
        !_isCollecting) {
      return;
    }
    _feedback.recorder.recordDwell(context, openId, dwell, end);
    await _feedback.whenQueued();
  }

  Map<int, SearchFeedbackVote> _votesForPage(
    List<SemanticResultItem> items,
    int offset,
  ) {
    final votes = <int, SearchFeedbackVote>{};
    if (_publicVotes.isEmpty) return votes;
    for (var i = 0; i < items.length; i++) {
      if (isUserBookAt(offset + i)) continue;
      final item = items[i];
      final vote = _publicVotes[(filePath: item.filePath, id: item.id)];
      if (vote != null) votes[offset + i] = vote;
    }
    return votes;
  }

  Future<SemanticResultsPage?> _fetch(
    SemanticResultsSource source,
    SemanticQueryOptions options,
    int offset,
    int generation,
    Emitter<SemanticResultsState> emit,
  ) async {
    String? failure;
    try {
      final page = await source.fetch(
        options,
        offset: offset,
        limit: pageSize,
        votes: [
          if (!source.isDebugPreview && !state.onlyLexical)
            for (final entry in _publicVotes.entries)
              SemanticVote(
                filePath: entry.key.filePath,
                id: entry.key.id,
                relevant: entry.value == SearchFeedbackVote.like,
              ),
        ],
        onSearching: offset == 0
            ? () {
                if (generation == _generation && !emit.isDone) {
                  emit(state.copyWith(stage: SemanticSearchStage.searching));
                }
              }
            : null,
      );
      if (page != null || generation != _generation) return page;
      // הוחלף בלי חיפוש חדש — כלומר בוטל.
      if (offset == 0) {
        emit(state.copyWith(status: SemanticResultsStatus.cancelled));
      }
      return null;
    } on SemanticFailure catch (error) {
      // several kinds share one message on screen: the kind and detail here
      debugPrint('[SemanticResults] fetch at $offset: $error');
      failure = SemanticSearchMessages.failure(error.kind);
    } catch (error, stackTrace) {
      debugPrint('[SemanticResults] fetch: $error\n$stackTrace');
      failure = SemanticSearchMessages.internal;
    }
    if (generation != _generation) return null;
    emit(
      offset == 0
          ? state.copyWith(
              status: SemanticResultsStatus.failed,
              message: failure,
            )
          : state.copyWith(isLoadingMore: false, message: failure),
    );
    return null;
  }

  Future<SemanticEngineSnapshot> _engineSnapshot(
    SemanticResultsSource source,
  ) async {
    try {
      return await source.engineSnapshot();
    } catch (error) {
      debugPrint('[SemanticResults] engineSnapshot: $error');
      return const SemanticEngineSnapshot();
    }
  }

  Future<List<bool>> _userFlags(
    List<SemanticResultItem> items,
    bool Function() needed,
  ) async {
    // Defaults to private for failures and work abandoned by a newer search.
    final flags = List<bool>.filled(items.length, true);
    var next = 0;

    Future<void> worker() async {
      while (next < items.length && needed()) {
        final index = next++;
        try {
          flags[index] = await _isUserBook(items[index]);
        } catch (_) {
          // An unknown source must never be treated as a public book.
        }
      }
    }

    final workerCount = math.min(items.length, _maxUserBookChecksInFlight);
    await Future.wait([
      for (var i = 0; i < workerCount; i++) worker(),
    ]);
    return flags;
  }

  void _recordShown(
    SemanticSearchContext context,
    int offset,
    List<SemanticResultItem> items,
    List<bool> flags,
  ) {
    _feedback.recorder.recordResultsShown(context, offset, [
      for (var i = 0; i < items.length; i++)
        buildSemanticResultSnapshot(
          items[i],
          rank: semanticResultRank(offset, i),
          isUserBook: flags[i],
        ),
    ]);
  }

  Future<SemanticResultSnapshot> _fullSnapshot(
    SemanticResultItem item,
    int index, {
    required bool isUserBook,
  }) async {
    String? passage;
    try {
      passage = await _resolvePassage(item);
    } catch (error) {
      debugPrint('[SemanticResults] passage: $error');
    }
    return buildSemanticResultSnapshot(
      item,
      rank: semanticResultRank(0, index),
      isUserBook: isUserBook,
      passageText: passage == null || passage.trim().isEmpty ? null : passage,
    );
  }

  @override
  Future<void> close() async {
    _generation++;
    _source?.cancel();
    _paintTrace?.cancel();
    final ended = _source?.endSession();
    _highlightCancel?.cancel();
    await Future.wait<void>([
      super.close(),
      ?ended,
      ?_consentSubscription?.cancel(),
    ]);
  }
}
