import 'dart:async';

import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/find_ref/bloc/find_ref_event.dart';
import 'package:otzaria/find_ref/find_ref_personal_books_setting.dart';
import 'package:otzaria/find_ref/find_ref_preference_store.dart';
import 'package:otzaria/find_ref/repository/find_ref_db_isolate.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/plugins/models/plugin_library_book_provider.dart';
import 'package:otzaria/plugins/services/plugin_find_ref_service.dart';
import 'package:otzaria/find_ref/bloc/find_ref_state.dart';
import 'package:otzaria/find_ref/repository/db_reference_result.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/utils/text/text_manipulation.dart';

class FindRefBloc extends Bloc<FindRefEvent, FindRefState> {
  final FindRefRepository findRefRepository;
  final PluginFindRefService externalService;

  /// השהיית debounce לפני שחיפוש מתחיל בפועל. כל הקלדה ב-UI שולחת
  /// `SearchRefRequested` מיידית, וה-handler ממתין כאן לפני שמתחיל ב-fetch
  /// הכבד. הקלדה חדשה תוך כדי ההמתנה תפעיל את `restartable()` ותבטל את
  /// ה-handler באותה נקודת await — כך שאף חיפוש לא יורץ מתחת ל-debounce.
  static const Duration _searchDebounce = Duration(milliseconds: 250);

  /// הנרמול שקובע אם שתי שאילתות זהות — משותף לבלוק ולמסך.
  static String normalizeQuery(String query) {
    final normalized = normalizeForFindRefMatch(query);
    // הגרשיים קובעים אם ציון הפרק וההלכה יתפרש כקיצור.
    return FindRefRepository.namedLawsCitation(query) == null
        ? normalized
        : '$normalized|הלכות';
  }

  /// השאילתה שהניבה את התוצאות המוצגות, יחד עם מצב הטוגל.
  String? _shownNormalizedQuery;
  bool? _shownIncludePersonalBooks;
  HiddenLibrarySelection? _shownVisibility;

  /// גרסת ההעדפות האישיות שלפיה התבקשו התוצאות המוצגות; null = בקשה
  /// שאינה מותאמת אישית (קישור, סיור).
  (int, bool)? _shownPreferenceVersion;

  (int, bool) get _preferenceVersion =>
      (FindRefPreferenceStore.revision, FindRefPreferenceStore.isEnabled);

  /// בקשה לא-מותאמת (קישור, סיור) שתוצאותיה טרם הוצגו.
  (String, bool, HiddenLibrarySelection)? _pendingPlainRequest;

  /// הסדר המותאם שמוצג דורג לפני שינוי בהעדפות.
  bool get shownOrderIsStale =>
      _shownPreferenceVersion != null &&
      _shownPreferenceVersion != _preferenceVersion;

  /// ספקי האיתור החיצוניים שמאחורי התוצאות המוצגות.
  List<PluginLibraryBookProvider>? _shownProviders;

  bool get _shownProvidersAreCurrent {
    final shown = _shownProviders;
    final current = externalService.referenceProviders;
    if (shown == null || shown.length != current.length) return false;
    for (var i = 0; i < shown.length; i++) {
      if (!shown[i].sameAs(current[i])) return false;
    }
    return true;
  }

  /// התוצאות המוצגות אינן עדכניות: הסדר המותאם או ספקי האיתור השתנו מאז.
  bool get shownResultsAreStale =>
      shownOrderIsStale ||
      (state is FindRefSuccess &&
          _shownNormalizedQuery != null &&
          !_shownProvidersAreCurrent);
  int _requestGeneration = 0;
  int _externalGeneration = 0;
  _FindRefDelay? _externalDelay;
  bool _closing = false;
  SearchRefRequested? _lastRequest;
  late final StreamSubscription<void> _userBooksChanges;

  /// השאילתה שכבר קיבלה ניסיון חוזר אחרי ביטול זר. מונעת לולאת ניסיונות
  /// כשהביטול חוזר על עצמו.
  String? _retriedQuery;

  FindRefBloc({
    required this.findRefRepository,
    PluginFindRefService? externalService,
  }) : externalService = externalService ?? PluginFindRefService.instance,
       super(FindRefInitial()) {
    // restartable: כל SearchRefRequested חדש מבטל handler קודם שעדיין רץ.
    // הביטול חל בנקודת ה-await הבאה — בין אם זו השהיית ה-debounce, ובין
    // אם זו שאילתה בתוך `findRefs`. כך הקלדה חדשה מבטלת מיידית גם handlers
    // שעדיין בהמתנה וגם כאלה שכבר התחילו fetch.
    on<SearchRefRequested>(_onSearchRefRequested, transformer: restartable());
    on<ClearSearchRequested>(_onClearSearchRequested);
    on<_ExternalRefsUpdated>((event, emit) {
      final current = state;
      if (event.generation != _externalGeneration ||
          current is! FindRefSuccess) {
        return;
      }
      emit(
        FindRefSuccess(
          current.refs,
          query: current.query,
          includePersonalBooks: current.includePersonalBooks,
          externalRefs: event.hits,
          externalPending: event.pending,
        ),
      );
    });
    on<_UserBooksChanged>(_onUserBooksChanged, transformer: restartable());
    _userBooksChanges = findRefRepository.userBooksChanges.listen(
      (_) => add(const _UserBooksChanged()),
    );
    _liveBlocs.add(this);
  }

  static final Set<FindRefBloc> _liveBlocs = <FindRefBloc>{};

  /// אחרי החלפת ספרייה התוצאות המוצגות מצביעות על ספרים של הספרייה הקודמת.
  static void clearAllSearches() {
    for (final bloc in _liveBlocs) {
      bloc.add(ClearSearchRequested());
    }
  }

  @override
  Future<void> close() async {
    _closing = true;
    _requestGeneration++;
    _externalGeneration++;
    _externalDelay?.cancel();
    externalService.cancel(this);
    _liveBlocs.remove(this);
    await _userBooksChanges.cancel();
    findRefRepository.dispose();
    await super.close();
  }

  Future<void> _onUserBooksChanged(
    _UserBooksChanged event,
    Emitter<FindRefState> emit,
  ) async {
    if (_shownIncludePersonalBooks == true) _shownNormalizedQuery = null;
    final request = _lastRequest;
    if (request == null || request.includePersonalBooks != true) return;
    await _onSearchRefRequested(request, emit);
  }

  Future<void> _onSearchRefRequested(
    SearchRefRequested event,
    Emitter<FindRefState> emit,
  ) async {
    final normalized = normalizeQuery(event.refText);
    if (_closing) return;
    final includePersonalBooks =
        event.includePersonalBooks ?? FindRefPersonalBooksSetting.load();
    final visibility = findRefRepository.respectHiddenLibrary
        ? const HiddenLibraryStore().load()
        : const HiddenLibrarySelection();
    // הדיאלוג שנפתח על קישור או סיור שולח שוב את אותה שאילתה ומבטל אותם
    // ב-debounce; הבקשה שלו יורשת מהם את הסדר הלא-מותאם.
    final requestKey = (normalized, includePersonalBooks, visibility);
    final personalized =
        event.personalized && _pendingPlainRequest != requestKey;
    _pendingPlainRequest = null;
    _lastRequest = event.refText.length < 2
        ? null
        : SearchRefRequested(
            event.refText,
            includePersonalBooks: includePersonalBooks,
            personalized: personalized,
          );
    final preferenceVersion = personalized ? _preferenceVersion : null;
    // גם שימוש בתוצאה קיימת מבטל רענון אישי שהתחיל בבקשה אחרת.
    final requestGeneration = ++_requestGeneration;
    findRefRepository.cancelPendingSearch();
    if (event.refText.length >= 2 &&
        state is FindRefSuccess &&
        normalized == _shownNormalizedQuery &&
        includePersonalBooks == _shownIncludePersonalBooks &&
        visibility == _shownVisibility &&
        _shownProvidersAreCurrent &&
        // סדר לא-מותאם תקף לכל בקשה; סדר מותאם רק לבקשה מותאמת מאותה גרסה.
        (_shownPreferenceVersion == null ||
            _shownPreferenceVersion == preferenceVersion)) {
      _retryEmptyExternal(event.refText, emit);
      return;
    }
    // רענון של אותה שאילתה רק בגלל הסדר המותאם: תוצאות הספקים, שאינן
    // מושפעות ממנו, נשארות ואינן מתבקשות שוב (#8038).
    final shown = state;
    final keptExternal =
        shown is FindRefSuccess &&
            !shown.externalPending &&
            normalized == _shownNormalizedQuery &&
            includePersonalBooks == _shownIncludePersonalBooks &&
            visibility == _shownVisibility &&
            _shownProvidersAreCurrent
        ? shown.externalRefs
        : null;

    final externalGeneration = ++_externalGeneration;
    _externalDelay?.cancel();
    externalService.cancel(this);

    if (event.refText.length < 2) {
      _shownNormalizedQuery = null;
      _shownIncludePersonalBooks = null;
      _shownVisibility = null;
      _shownPreferenceVersion = null;
      _shownProviders = null;
      _retriedQuery = null;
      emit(const FindRefSuccess([]));
      return;
    }

    if (!personalized) _pendingPlainRequest = requestKey;

    // debounce: ממתינים לפני שמתחילים ב-fetch. אם המשתמש מקליד שוב לפני
    // שהדיליי מסתיים — restartable יבטל את ה-handler הזה כאן בלי שיתחיל
    // לטעון נתונים.
    await Future.delayed(_searchDebounce);
    if (emit.isDone || requestGeneration != _requestGeneration) return;

    // ברענון התוצאות הקיימות נשארות מוצגות עד שהחדשות מגיעות.
    if (keptExternal == null) emit(FindRefLoading());
    try {
      final searchedPreferenceVersion = personalized
          ? _preferenceVersion
          : null;
      final preferences = personalized
          ? FindRefPreferenceStore.snapshot()
          : null;
      final List<DbReferenceResult> refs = await findRefRepository.findRefs(
        event.refText,
        includePersonalBooks: includePersonalBooks,
        preferences: preferences,
      );
      // emit.isDone יהיה true אם ה-handler בוטל ע"י restartable
      // (event חדש הגיע באמצע ה-fetch). במצב כזה לא נכתוב את התוצאות
      // המיושנות.
      if (emit.isDone || requestGeneration != _requestGeneration) return;
      _shownNormalizedQuery = normalized;
      _shownIncludePersonalBooks = includePersonalBooks;
      _shownVisibility = visibility;
      _shownPreferenceVersion = searchedPreferenceVersion;
      _shownProviders = externalService.referenceProviders;
      _retriedQuery = null;
      final searchExternal =
          (keptExternal == null || keptExternal.isEmpty) &&
          event.refText.trim().length >= 3 &&
          externalService.hasProviders;
      emit(
        FindRefSuccess(
          refs,
          query: event.refText,
          includePersonalBooks: includePersonalBooks,
          externalRefs: keptExternal ?? const [],
          externalPending: searchExternal,
        ),
      );
      // A provider is optional. Its failure must never block native results.
      if (searchExternal) {
        // ממתינים להפסקת ההקלדה לפני שמשגרים שאילתה לספק החיצוני.
        unawaited(_searchExternal(event.refText, externalGeneration));
      }
    } on ReferenceLibraryNotReadyException {
      if (emit.isDone || requestGeneration != _requestGeneration) return;
      emit(const FindRefNotReady());
    } on ReferenceLibraryMissingException {
      if (emit.isDone || requestGeneration != _requestGeneration) return;
      emit(const FindRefLibraryMissing());
    } on FindRefQueryCancelled {
      // הקלדה חדשה זרקה את השאילתה מתור ה-worker. ה-handler של אותה הקלדה
      // יעדכן את המצב — אין להציג כאן שגיאה ואין לכתוב תוצאות חלקיות.
      if (emit.isDone || requestGeneration != _requestGeneration) return;
      // אף בקשה חדשה לא באה אחרינו, ולכן הביטול הגיע ממקור אחר (מרוץ epoch
      // מול ה-worker). בלי ניסיון חוזר ה-state נשאר Loading לנצח.
      if (_retriedQuery != event.refText) {
        _retriedQuery = event.refText;
        add(
          SearchRefRequested(
            event.refText,
            includePersonalBooks: includePersonalBooks,
            personalized: personalized,
          ),
        );
        return;
      }
      emit(const FindRefError(FindRefErrorKind.cancelled));
    } catch (e, stackTrace) {
      if (emit.isDone || requestGeneration != _requestGeneration) return;
      debugPrint('[FindRef] search failed: $e\n$stackTrace');
      emit(const FindRefError(FindRefErrorKind.failed));
    } finally {
      // גם חיפוש שנכשל מסיים את הירושה, אחרת "נסה שוב" נשאר לא-מותאם.
      if (!emit.isDone && requestGeneration == _requestGeneration) {
        _pendingPlainRequest = null;
      }
    }
  }

  void _onClearSearchRequested(
    ClearSearchRequested event,
    Emitter<FindRefState> emit,
  ) {
    _lastRequest = null;
    _requestGeneration++;
    _externalGeneration++;
    _externalDelay?.cancel();
    externalService.cancel(this);
    findRefRepository.cancelPendingSearch();
    _shownNormalizedQuery = null;
    _shownIncludePersonalBooks = null;
    _shownVisibility = null;
    _shownPreferenceVersion = null;
    _shownProviders = null;
    _pendingPlainRequest = null;
    _retriedQuery = null;
    emit(FindRefInitial());
  }

  /// ספק שלא החזיר דבר אולי לא ענה (תוסף שעוד לא עלה, זמן שעבר), ולכן נשאל
  /// שוב. התוצאות המוצגות נשארות.
  void _retryEmptyExternal(String query, Emitter<FindRefState> emit) {
    final shown = state;
    if (shown is! FindRefSuccess ||
        shown.externalPending ||
        shown.externalRefs.isNotEmpty ||
        query.trim().length < 3 ||
        !externalService.hasProviders) {
      return;
    }
    emit(
      FindRefSuccess(
        shown.refs,
        query: shown.query,
        includePersonalBooks: shown.includePersonalBooks,
        externalPending: true,
      ),
    );
    unawaited(_searchExternal(query, ++_externalGeneration));
  }

  Future<void> _searchExternal(String query, int generation) async {
    final delay = _FindRefDelay(const Duration(milliseconds: 650));
    _externalDelay = delay;
    final elapsed = await delay.done;
    if (identical(_externalDelay, delay)) _externalDelay = null;
    if (!elapsed || isClosed || generation != _externalGeneration) return;
    final hits = await externalService.search(
      query,
      owner: this,
      onUpdate: (hits) {
        if (!isClosed) add(_ExternalRefsUpdated(generation, hits, true));
      },
    );
    if (!isClosed) add(_ExternalRefsUpdated(generation, hits, false));
  }
}

class _UserBooksChanged extends FindRefEvent {
  const _UserBooksChanged();
}

class _ExternalRefsUpdated extends FindRefEvent {
  const _ExternalRefsUpdated(this.generation, this.hits, this.pending);
  final int generation;
  final List<PluginFindRefHit> hits;
  final bool pending;
}

class _FindRefDelay {
  _FindRefDelay(Duration duration) {
    _timer = Timer(duration, () => _complete(true));
  }
  final _completion = Completer<bool>.sync();
  late final Timer _timer;
  Future<bool> get done => _completion.future;

  void cancel() {
    _complete(false);
  }

  void _complete(bool elapsed) {
    _timer.cancel();
    if (!_completion.isCompleted) _completion.complete(elapsed);
  }
}
