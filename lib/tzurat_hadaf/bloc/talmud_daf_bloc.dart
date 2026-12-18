import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_event.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_state.dart';
import 'package:otzaria/tzurat_hadaf/repository/fixed_page_layout_export.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_fonts.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';

typedef TalmudDafSourceOpener = Future<TalmudDafPageSource> Function();
typedef TalmudDafFontsLoader = Future<TalmudDafFontSet> Function();

/// מצב תצוגת מסכת אחת: פתיחת המקור והגופנים, והעמוד הנוכחי.
class TalmudDafBloc extends Bloc<TalmudDafEvent, TalmudDafState> {
  TalmudDafBloc({
    required this.tract,
    required this._openSource,
    required this._loadFonts,
    this.initialStem,
    this.releaseSource,
  }) : super(const TalmudDafLoading()) {
    on<TalmudDafOpened>(_onOpened);
    on<TalmudDafPageRequested>(_onPageRequested);
    on<TalmudDafNextPage>((_, emit) => _move(1, emit));
    on<TalmudDafPreviousPage>((_, emit) => _move(-1, emit));
  }

  /// מסכת במסד ב-[dbPath], בגופנים של האפליקציה.
  factory TalmudDafBloc.forDatabase({
    required String dbPath,
    required String tract,
    String? initialStem,
  }) {
    Future<TalmudDafRepository>? opening;
    return TalmudDafBloc(
      tract: tract,
      initialStem: initialStem,
      openSource: () =>
          opening ??= TalmudDafRepository.acquire(dbPath).onError<Object>((
            error,
            stackTrace,
          ) {
            opening = null;
            Error.throwWithStackTrace(error, stackTrace);
          }),
      // סגירה בזמן פתיחה ממתינה לחיבור כדי לשחרר אותו.
      releaseSource: () async {
        final o = opening;
        opening = null;
        if (o == null) return;
        final TalmudDafRepository repository;
        try {
          repository = await o;
        } on Object {
          return; // הפתיחה נכשלה: אין מה לשחרר.
        }
        await repository.release();
      },
      // סגירה בין הפתיחה לגופנים מאפסת את הפתיחה: אין לטעון גופני ברירת מחדל.
      loadFonts: () async {
        final o = opening;
        if (o == null) throw StateError('Fixed-page source was released');
        return loadTalmudDafFontsFor(await o, tract);
      },
    );
  }

  final String tract;
  final String? initialStem;
  final TalmudDafSourceOpener _openSource;
  final TalmudDafFontsLoader _loadFonts;
  final Future<void> Function()? releaseSource;

  Future<void> _onOpened(
    TalmudDafOpened event,
    Emitter<TalmudDafState> emit,
  ) async {
    if (state is TalmudDafReady) return;
    emit(const TalmudDafLoading());
    try {
      final source = await _openSource();
      if (emit.isDone) return;
      final pages = source.pages(tract);
      if (pages.isEmpty) {
        emit(const TalmudDafMissing());
        return;
      }
      final fonts = await _loadFonts();
      if (emit.isDone) return;
      final start = pages.indexWhere((p) => p.page == initialStem);
      emit(
        TalmudDafReady(
          source: source,
          fonts: fonts,
          pages: pages,
          index: start < 0 ? 0 : start,
        ),
      );
    } on TalmudDafLibraryUpdatingException {
      emit(const TalmudDafUpdating());
    } on TalmudDafMissingDataException {
      emit(const TalmudDafMissing());
    } catch (e, st) {
      debugPrint('[TalmudDaf] open failed: $e\n$st');
      emit(TalmudDafFailure(e));
    }
  }

  void _onPageRequested(
    TalmudDafPageRequested event,
    Emitter<TalmudDafState> emit,
  ) {
    final s = state;
    if (s is! TalmudDafReady) return;
    final index = event.index.clamp(0, s.pages.length - 1);
    if (index != s.index) emit(s.copyWith(index: index));
  }

  void _move(int delta, Emitter<TalmudDafState> emit) {
    final s = state;
    if (s is! TalmudDafReady) return;
    _onPageRequested(TalmudDafPageRequested(s.index + delta), emit);
  }

  @override
  Future<void> close() async {
    await super.close();
    await releaseSource?.call();
  }
}
