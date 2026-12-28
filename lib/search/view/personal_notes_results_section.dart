import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/personal_notes/search/personal_notes_search.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_changes.dart';
import 'package:otzaria/personal_notes/utils/personal_note_source_link.dart';
import 'package:otzaria/personal_notes/utils/personal_notes_book_key.dart';
import 'package:otzaria/search/models/personal_notes_query_plan.dart';
import 'package:otzaria/search/models/search_query_snapshot.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/search/utils/personal_notes_book_filter.dart';
import 'package:otzaria/search/utils/personal_notes_result_actions.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/layout/result_card_frame.dart';

/// מדור עצמאי ברשימת התוצאות. מזהה התוצאה הוא מזהה ההערה, ואינו מתערבב
/// עם מזהי מקטעים, דירוגים או ספירות של מנוע הספרים.
class PersonalNotesResultsSection extends StatefulWidget {
  const PersonalNotesResultsSection({
    super.key,
    required this.snapshot,
    this.repository,
    this.onCountChanged,
  });

  final SearchQuerySnapshot? snapshot;
  final PersonalNotesRepository? repository;

  /// מקבל את מספר ההערות התואמות לטקסט, בלי תלות בסינון הקטגוריות, כדי שעץ
  /// הסינון יציג אותן כתיקייה.
  final void Function(PersonalNotesSearchCount?)? onCountChanged;

  @override
  State<PersonalNotesResultsSection> createState() =>
      _PersonalNotesResultsSectionState();
}

class _PersonalNotesResultsSectionState
    extends State<PersonalNotesResultsSection> {
  late PersonalNotesRepository _repository;
  late PersonalNotesSearch _search;
  late PersonalNotesResultActions _actions;
  late StreamSubscription<String> _changes;
  StreamSubscription<LibraryState>? _libraryChanges;
  LibraryBloc? _libraryBloc;
  Library? _library;
  Timer? _refreshTimer;
  PersonalNotesSearchCancellation? _cancellation;
  PersonalNotesQueryPlan? _plan;
  PersonalNotesSearchRevision? _revision;
  Set<String>? _books;
  final List<PersonalNotesSearchHit> _hits = [];
  int _generation = 0;
  int? _total;
  bool _busy = false;
  String? _error;
  bool _foreground = false;
  bool _refreshPending = true;

  bool get _active => widget.snapshot?.query.trim().isNotEmpty ?? false;

  @override
  void initState() {
    super.initState();
    _createClients();
    _changes = PersonalNotesChanges.stream.listen((_) => _scheduleRefresh());
  }

  void _createClients() {
    _repository = widget.repository ?? PersonalNotesRepository();
    _search = _repository.createSearch();
    _actions = PersonalNotesResultActions(
      repository: _repository,
      refresh: _scheduleRefresh,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final wasForeground = _foreground;
    _foreground = TickerMode.valuesOf(context).enabled;
    final bloc = context.read<LibraryBloc?>();
    if (!identical(_libraryBloc, bloc)) {
      unawaited(_libraryChanges?.cancel());
      _libraryBloc = bloc;
      _library = bloc?.state.library;
      _libraryChanges = bloc?.stream.listen((state) {
        final changed =
            !identical(_library, state.library) ||
            state.userContentChanged ||
            state.newBooksToIndex != null ||
            state.changedBooksToIndex != null;
        _library = state.library;
        if (changed) _scheduleRefresh();
      });
      if (wasForeground && _foreground) {
        _scheduleRefresh();
      } else {
        _refreshPending = true;
      }
    }
    if (wasForeground && !_foreground) {
      _refreshPending |= _busy && _revision == null;
      _busy = false;
      _refreshTimer?.cancel();
      _cancellation?.cancel();
    } else if (!wasForeground && _foreground) {
      if (_refreshPending) {
        unawaited(_read(reset: true));
      } else if (_revision case final revision?) {
        unawaited(_read(reset: false, verify: revision));
      }
    }
  }

  @override
  void didUpdateWidget(PersonalNotesResultsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.repository, oldWidget.repository)) {
      unawaited(_search.dispose());
      unawaited(_actions.dispose());
      _createClients();
    }
    if (!identical(widget.snapshot, oldWidget.snapshot) ||
        !identical(widget.repository, oldWidget.repository) ||
        widget.onCountChanged != oldWidget.onCountChanged) {
      _actions.invalidate();
      _refreshTimer?.cancel();
      _refreshPending = true;
      if (_foreground) unawaited(_read(reset: true));
    }
  }

  void _scheduleRefresh() {
    if (!mounted || !_active) return;
    _refreshPending = true;
    _refreshTimer?.cancel();
    if (!_foreground) return;
    _refreshTimer = Timer(const Duration(milliseconds: 120), () {
      if (mounted) unawaited(_read(reset: true));
    });
  }

  bool _current(int generation, PersonalNotesSearchCancellation token) =>
      mounted && generation == _generation && !token.isCancelled;

  Future<void> _read({
    required bool reset,
    PersonalNotesSearchRevision? verify,
  }) async {
    // אלה נרשמים לפני ה-await הראשון, כולל טעינת נרמול ומטא־נתונים.
    final generation = ++_generation;
    _cancellation?.cancel();
    final token = _cancellation = PersonalNotesSearchCancellation();
    final snapshot = widget.snapshot;
    if (reset) _refreshPending = false;
    if (!_active || snapshot == null) {
      setState(() {
        _hits.clear();
        _total = null;
        _busy = false;
        _error = null;
        _plan = null;
      });
      return;
    }
    if (verify == null) {
      setState(() {
        _busy = true;
        _error = null;
        if (reset) {
          _hits.clear();
          _total = null;
          _revision = null;
          _plan = null;
        }
      });
    }
    try {
      if (verify != null) {
        await _search.checkRevision(verify, cancellation: token);
        return;
      }
      final plan = reset ? await planPersonalNotesQuery(snapshot) : _plan!;
      if (!_current(generation, token)) return;
      if (plan.unsupported.isNotEmpty) {
        widget.onCountChanged?.call(null);
        setState(() => _plan = plan);
        return;
      }
      final books = reset
          ? await personalNotesBooksForFacets(
              snapshot.configuration.currentFacets,
              _library,
              cancellation: token,
            )
          : _books;
      if (!_current(generation, token)) return;
      final page = await _search.query(
        snapshot.query,
        textQuery: plan.query!,
        bookFilter: books,
        includeTotalWithoutBookFilter: reset && widget.onCountChanged != null,
        offset: reset ? 0 : _hits.length,
        limit: reset ? 5 : 20,
        expectedRevision: reset ? null : _revision,
        cancellation: token,
      );
      if (!_current(generation, token)) return;
      if (page.totalWithoutBookFilter case final total?) {
        widget.onCountChanged?.call((snapshot: snapshot, total: total));
      }
      setState(() {
        _plan = plan;
        _books = books;
        _revision = page.revision;
        _hits.addAll(page.hits);
        _total = page.total;
      });
    } on PersonalNotesSearchCancelled {
      // לכל מדור token משלו; תוצאה מאוחרת אינה מתפרסמת.
    } on PersonalNotesSearchStale {
      if (_current(generation, token)) {
        _refreshTimer?.cancel();
        unawaited(_read(reset: true));
      }
    } on PersonalNotesFilterUnavailable {
      if (_current(generation, token)) {
        if (reset) widget.onCountChanged?.call(null);
        setState(() => _error = 'לא ניתן לטעון את מסנני הספרייה להערות.');
      }
    } catch (error, stack) {
      debugPrint('[PersonalNotesResults] $error\n$stack');
      if (_current(generation, token)) {
        if (reset) widget.onCountChanged?.call(null);
        setState(() => _error = 'לא ניתן לטעון את תוצאות ההערות.');
      }
    } finally {
      if (verify == null && _current(generation, token)) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  void dispose() {
    _generation++;
    _cancellation?.cancel();
    _refreshTimer?.cancel();
    unawaited(_changes.cancel());
    unawaited(_libraryChanges?.cancel());
    unawaited(_search.dispose());
    unawaited(_actions.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_active) return const SliverToBoxAdapter(child: SizedBox.shrink());
    final settings = context.watch<SettingsBloc>().state;
    final theme = Theme.of(context);
    final unsupported = _plan?.unsupported ?? const <String>[];
    final notesOnly =
        widget.snapshot?.configuration.currentFacets.contains(
          FacetHelper.personalNotesFacet,
        ) ??
        false;
    final showSectionHint = _plan?.noteIsSection == true && _hits.isNotEmpty;
    final showEmpty = notesOnly && _total == 0 && !_busy;
    final hasNotice =
        showSectionHint ||
        unsupported.isNotEmpty ||
        showEmpty ||
        _error != null;
    return SliverMainAxisGroup(
      slivers: [
        if (hasNotice)
          SliverToBoxAdapter(
            child: Padding(
              padding: AppTokens.listRowPadding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (showSectionHint)
                    Text(
                      context.settingsText(
                        'בחיפוש באותו סעיף, כל הערה נבדקת כיחידה אחת.',
                      ),
                      style: theme.textTheme.bodySmall,
                    ),
                  if (unsupported.isNotEmpty)
                    Text(
                      context.settingsText(
                        'אפשרויות אלו אינן נתמכות בחיפוש בהערות: {options}',
                        args: {
                          'options': unsupported
                              .map(context.settingsText)
                              .join(', '),
                        },
                      ),
                    ),
                  if (showEmpty)
                    Text(context.settingsText('לא נמצאו הערות מתאימות.')),
                  if (_error != null) ...[
                    Text(
                      context.settingsText(_error!),
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                    ActionButton.ghost(
                      text: context.settingsText('נסה שוב'),
                      onPressed: _busy
                          ? null
                          : () => unawaited(_read(reset: _hits.isEmpty)),
                    ),
                  ],
                ],
              ),
            ),
          ),
        SliverPadding(
          padding: EdgeInsetsDirectional.symmetric(
            horizontal: AppDensity.of(context).spacing(AppTokens.spaceMD),
          ),
          sliver: SliverList.builder(
            itemCount: _hits.length,
            itemBuilder: (context, index) =>
                _card(context, _hits[index], settings),
          ),
        ),
        if (_total != null && _hits.length < _total!)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(bottom: AppTokens.spaceSM),
              child: Center(
                child: ActionButton.ghost(
                  key: const ValueKey('personal-notes-search-more'),
                  text: context.settingsText('הצג עוד הערות'),
                  isLoading: _busy,
                  onPressed: _busy
                      ? null
                      : () => unawaited(_read(reset: false)),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _card(
    BuildContext context,
    PersonalNotesSearchHit hit,
    SettingsState settings,
  ) {
    final note = hit.note;
    final cs = Theme.of(context).colorScheme;
    final title = note.isGeneralNote
        ? context.settingsText('הערה כללית')
        : personalNotesBookDisplayTitle(note.bookId);
    final location = note.isGeneralNote ? null : _location(context, note);
    final style = AppFonts.taamimSafeStyle(
      TextStyle(
        fontSize: settings.searchResultsFontSize,
        fontFamily: AppFonts.renderFontFamily(settings.fontFamily),
        color: cs.onSurface,
        height: 1.5,
      ),
      hit.snippet,
    );
    return ResultCardFrame(
      key: ValueKey('personal-note-result-${note.id}'),
      child: Semantics(
        key: ValueKey('personal-note-action-${note.id}'),
        button: true,
        child: InkWell(
          // הדיאלוג נשאר פעיל גם כשהכרטיס מוחלף ברענון התוצאות.
          onTap: () => unawaited(_actions.view(this.context, note)),
          child: Padding(
            padding: AppDensity.of(context).cardPadding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  location == null ? title : '$title · $location',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                SizedBox(
                  height: AppDensity.of(context).spacing(AppTokens.spaceXS),
                ),
                Text.rich(
                  TextSpan(
                    style: style,
                    children: _spans(
                      hit,
                      style.copyWith(
                        color: cs.error,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  key: ValueKey('personal-note-snippet-${note.id}'),
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _location(BuildContext context, PersonalNote note) {
    if (_library != null && personalNoteSourceBook(_library!, note) == null) {
      return context.settingsText('המקור אינו זמין');
    }
    if (note.isBookNote) return context.settingsText('הערה על הספר');
    if (!note.hasLocation) return context.settingsText('הערה ללא מיקום');
    if (note.pdfAnchor != null) {
      return context.settingsText(
        'עמוד {number}',
        args: {'number': note.pdfAnchor!.pageNumber},
      );
    }
    return context.settingsText(
      'שורה {number}',
      args: {'number': note.lineNumber},
    );
  }

  List<InlineSpan> _spans(PersonalNotesSearchHit hit, TextStyle highlighted) {
    final spans = <InlineSpan>[];
    var offset = 0;
    for (final range in hit.highlights) {
      if (range.start < offset || range.end > hit.snippet.length) continue;
      if (range.start > offset) {
        spans.add(TextSpan(text: hit.snippet.substring(offset, range.start)));
      }
      spans.add(
        TextSpan(
          text: hit.snippet.substring(range.start, range.end),
          style: highlighted,
        ),
      );
      offset = range.end;
    }
    if (offset < hit.snippet.length) {
      spans.add(TextSpan(text: hit.snippet.substring(offset)));
    }
    return spans;
  }
}
