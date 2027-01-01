import 'package:otzaria/text_book/view/tabbed_commentary_panel.dart';
import 'package:otzaria/text_book/view/commentary_pane/commentary_pane_controller.dart';
import 'package:otzaria/text_book/view/commentary_pane/reader_commentary_pane.dart';
import 'package:otzaria/text_book/utils/per_book_display_settings.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/search/models/search_configuration.dart';

import 'dart:async';
import 'dart:convert';

import '../repository/daf_source_coverage.dart';
import '../repository/daf_selection_sources.dart';
import '../utils/fixed_page_source_index.dart';

import 'package:otzaria/book_protection/models/book_protection.dart';

import '../models/talmud_daf_ref.dart';

import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/messages/pdf_messages.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_content_view.dart';
import 'package:otzaria/personal_notes/widgets/personal_notes_sidebar.dart'
    show openNoteLink;
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria/personal_notes/utils/open_personal_notes_target.dart';
import 'package:otzaria/personal_notes/utils/personal_notes_book_key.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';
import 'package:otzaria/utils/text/ref_helper.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/printing/reader_print_delegate.dart';
import 'package:otzaria/printing/pdf_export_cancellation.dart';
import 'package:otzaria/printing/view/printing_screen.dart';
import 'package:otzaria/text_book/view/reader_export_actions.dart'
    show readerExportProfile;
import 'package:otzaria/text_book/view/reader_print_actions.dart'
    show showPrintingScreen;
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/divine_names/repository/divine_names_repository.dart';

import '../models/daf_commentary_scope.dart';
import '../models/daf_reader_actions.dart';
import '../models/fixed_page_session.dart';
import '../models/daf_reader_geometry.dart';
import '../repository/daf_commentary_repository.dart';
import '../repository/daf_divine_names.dart';
import '../utils/daf_page_text_profile.dart';
import 'daf_commentary_content.dart';
import 'daf_highlights.dart';
import 'daf_print.dart';
import 'daf_print_range.dart';
import 'daf_selection_actions.dart';

import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_book/view/strategies/text_book_view_strategy.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/view/widgets/book_source_banner.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/tzurat_hadaf/repository/fixed_page_layout_export.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_repository.dart';
import 'package:otzaria/tzurat_hadaf/utils/talmud_daf_index_map.dart';
import 'package:otzaria/tzurat_hadaf/utils/talmud_daf_locator.dart';
import 'package:otzaria/tzurat_hadaf/view/talmud_daf_view.dart';
import 'package:otzaria/tzurat_hadaf/view/fixed_page_unavailable.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/widgets/feedback/otzaria_error_state.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';

/// מצב תצוגה של ספר טקסט: מסכת בבלי בצורת הדף.
class TalmudDafStrategyImpl extends TextBookViewStrategy {
  TalmudDafStrategyImpl({required this.dbPath});

  final String dbPath;

  @override
  Widget buildView(BuildContext context, TextBookViewConfig config) {
    final state = config.tab.bloc.state;
    return TalmudDafBookView(
      key: ValueKey((dbPath, config.tab.book)),
      dbPath: dbPath,
      // הספר שבמצב כולל את המזהה שנמצא בטעינה; של הלשונית נשאר כפי שנפתח.
      book: state is TextBookLoaded ? state.book : config.tab.book,
      tableOfContents: state is TextBookLoaded ? state.tableOfContents : null,
      textIndex: config.tab.index,
      lineCount: config.content.length,
      lines: config.tab.lines,
      tab: config.tab,
      openBookCallback: config.openBookCallback,
      focusKey: config.tab,
      settingsKey: PerBookSettings.bookKey(config.tab.book),
      onSelectedTextChanged: config.onSelectedTextChanged,
      openLeftPaneTab: config.openLeftPaneTab,
    );
  }
}

/// ספר טקסט של מסכת בצורת הדף: ממפה את השורה לעמוד ופותח אותו.
/// [onVisibleLinesChanged] מקבל בכל דפדוף את שורות הטקסט של העמוד.
class TalmudDafBookView extends StatefulWidget {
  const TalmudDafBookView({
    super.key,
    required this.dbPath,
    required this.book,
    required this.textIndex,
    required this.lineCount,
    this.lines,
    this.tab,
    this.openBookCallback,
    this.resolveTarget = DafCommentaryRepository.resolveOfficialTarget,
    this.focusKey,
    this.settingsKey,
    this.onVisibleLinesChanged,
    this.tableOfContents,
    this.onSelectedTextChanged,
    this.openLeftPaneTab,
  });

  /// תוכן העניינים שכבר נטען בלשונית.
  final List<TocEntry>? tableOfContents;

  final String dbPath;
  final TextBook book;
  final int textIndex;
  final int lineCount;

  /// הניווט של הלשונית. כל עוד התצוגה פתוחה, ניווט לשורה (תוכן עניינים,
  /// חיפוש, קישור, היסטוריה) עובר לעמוד שלה, ודפדוף מדווח בו את מקום הקריאה.
  final LineScrollController? lines;
  final TextBookTab? tab;
  final void Function(OpenedTab)? openBookCallback;

  /// איתור הספר והשורה של יעד שנלחץ בעמוד.
  final DafTargetResolver resolveTarget;
  final Object? focusKey;
  final String? settingsKey;
  final ValueChanged<List<int>>? onVisibleLinesChanged;

  /// הבחירה בעמוד, כמו בקורא הרגיל: טקסט ושורת הספר הנוכחי שבה היא מתחילה.
  final void Function(String? text, int? lineIndex, int? column)?
  onSelectedTextChanged;
  final void Function(int, {String? searchText})? openLeftPaneTab;

  @override
  State<TalmudDafBookView> createState() => _TalmudDafBookViewState();
}

class _TalmudDafBookViewState extends State<TalmudDafBookView> {
  late Future<TalmudDafLocation?> _location = _locate();

  /// החיבור שנפתח לאיתור העמוד נשמר עד שהמסך נסגר, כך ש-[TalmudDafView]
  /// מקבל את אותו חיבור פתוח ואינו קורא ומאמת את המסד שוב.
  TalmudDafRepository? _held;
  bool _disposed = false;
  TalmudDafLocation? _found;
  int? _locatedEpoch;
  final _navigator = TalmudDafNavigator();
  final _commands = DafReaderCommands();
  DafCommentaryRepository? _commentaries;
  final _pane = CommentaryPaneController()..rememberOpenState = true;
  late final _scope = DafCommentaryScope(
    // שורה של הספר הפתוח שייכת לו גם כשעמודה כבר לא גלוי.
    isOwnLine: (source) =>
        source is DafCoveredTextSource &&
        matchesFixedPageSource(widget.book, source.covered),
    loadLinks: (sources) =>
        _commentaries?.segment(sources) ?? Future.value(const <Link>[]),
    selectLine: _selectLine,
    onSourcesChanged: (sources) => _highlights?.focus = sources,
  );
  String? _visibleTitle;
  int _visibleRequest = 0, _navigationRequest = 0;
  DafSelectionActions? _actions;
  BookProtection _pagesProtection = BookProtection.none;
  final _pageProtection =
      <(SeforimRepository?, String, String), Future<BookProtection>>{};
  int _protectionRequest = 0;
  DafHighlightBinding? _highlights;
  Timer? _noteHoverTimer;
  AppWindowKeys? _noteWindow;

  @override
  void initState() {
    super.initState();
    final tab = widget.tab;
    if (tab != null) {
      _commands.register(tab);
      _commentaries = DafCommentaryRepository(tab.bloc.repository, widget.book);
      _pane.attach(tab);
      _actions = DafSelectionActions(
        tab: tab,
        settings: () => context.read<SettingsBloc>().state,
        coveredText: _coveredText,
        fallbackLine: () => _scope.pageLines.firstOrNull ?? widget.textIndex,
        showSegmentCommentary: _showSegmentCommentary,
        openSidebarTab: _pane.open,
        onSelectedTextChanged: widget.onSelectedTextChanged,
        openLeftPaneTab: widget.openLeftPaneTab,
        currentSelection: () => _commands.selection,
        verifiedSources: () async =>
            await _commands.verifiedSources?.call() ?? const [],
        completeReportSources: () async =>
            await _commands.completeReportSources?.call() ?? const [],
      );
      _commands.attachSelectionPrint(_printSelection);
      _commands.flushSelection = () async {
        final selection = _commands.selection;
        final actions = _actions;
        return selection != null &&
            actions != null &&
            await actions.flush(selection);
      };
      tab.dynamicCopyRequestNotifier.addListener(_onDynamicCopy);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _actions?.reset();
      });
      final highlights = _highlights = DafHighlightBinding(
        bloc: tab.bloc,
        notes: context.read<PersonalNotesBloc?>(),
        loadPageLinks: _commentaries?.page,
      );
      highlights.controller
        ..onNoteTap = _openNote
        ..onNoteHover = _hoverNotes
        ..coverageFor = (page) => _held?.coverage.highlightRecords(page);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _highlights?.palette = DafHighlightPalette.of(
      Theme.of(context).colorScheme,
    );
  }

  void _openNote(int line) {
    final notes = context.read<PersonalNotesBloc?>();
    if (notes == null) return;
    widget.tab?.bloc
      ?..add(UpdateSelectedIndex(line))
      ..add(HighlightLine(line));
    openPersonalNotesTarget(
      notes,
      bookId: personalNotesBookKey(widget.book),
      categoryId: widget.book.categoryId,
      lineNumber: line + 1,
      visibleLineIndices: _scope.pageLines,
    );
    _pane.showBookNotes();
  }

  /// ריחוף על הערה אישית: אותה חלונית ואותו השהיה של תצוגת הטקסט (#8191).
  void _hoverNotes(List<String> ids, Offset globalPosition) {
    _noteHoverTimer?.cancel();
    final window = AppWindowKeys.of(context);
    if (ids.isEmpty) {
      LinkPreviewOverlay.scheduleHide(window);
      return;
    }
    LinkPreviewOverlay.cancelScheduledHide(window);
    _noteHoverTimer = Timer(AppTokens.hoverPreviewDelay, () {
      final bloc = mounted ? context.read<PersonalNotesBloc?>() : null;
      if (bloc == null) return;
      final notes = [
        for (final note in bloc.state.locatedNotes)
          if (ids.contains(note.id)) note,
      ];
      if (notes.isEmpty) return;
      _noteWindow = window;
      showPersonalNotesPreview(
        context,
        notes: notes,
        globalPosition: globalPosition,
        hoverMode: true,
        onLinkTap: (url) => openNoteLink(
          context,
          url,
          personalNotesBookKey(widget.book),
          (line, {note}) => widget.tab?.lines.scrollToLine(line - 1),
        ),
      );
    });
  }

  Future<void> _printCurrent() async {
    try {
      await _commands.printCurrent();
    } catch (_) {
      if (mounted) UiSnack.showError(CommonMessages.loadFailed);
    }
  }

  Future<bool> _printSelection() async {
    final selection = _commands.selection;
    final actions = _actions;
    if (selection == null || actions == null || !mounted) return false;
    return actions.printSelection(context, selection);
  }

  void _onDynamicCopy() {
    final notifier = widget.tab?.dynamicCopyRequestNotifier;
    final request = notifier?.value;
    if (request == null || _actions == null) return;
    notifier!.value = null;
    unawaited(_actions!.handleDynamicCopy(request, _commands.selection));
  }

  Future<void> _showSegmentCommentary(List<DafTextSource> sources) async {
    if (sources.any((s) => s is! DafCoveredTextSource)) {
      final verify = _commands.verifiedSources;
      try {
        sources = verify == null ? const [] : await verify();
      } catch (_) {
        sources = const [];
      }
      if (!mounted) return;
    }
    if (sources.isEmpty || sources.any((s) => s is! DafCoveredTextSource)) {
      return;
    }
    _scope
      ..setSources(sources)
      ..show(bySegment: true);
    _pane.open(kCommentaryTabIndex);
  }

  void _selectLine(int? line) {
    final tab = widget.tab;
    final state = tab?.bloc.state;
    if (tab == null || state is! TextBookLoaded) return;
    if (state.selectedIndex != line) tab.bloc.add(UpdateSelectedIndex(line));
  }

  /// לחיצה על קטע בוחרת אותו ופותחת את החלונית; סימן הפניה פותח את לשונית המפרשים.
  void _segmentTapped(List<DafTextSource> sources, {required bool isMark}) {
    if (widget.tab == null) return;
    if (sources.isEmpty || sources.any((s) => s is! DafCoveredTextSource)) {
      _scope.setSources(const []);
      return;
    }
    _scope.showTapped(sources);
    _pane.open(isMark ? kCommentaryTabIndex : null);
  }

  /// לחיצה על ריצה עם יעד פותחת אותו כמו כל קישור. כשהכתובת אינה בספר נפתח הספר
  /// מתחילתו, וכשהספר אינו בספרייה רק מוצגת הודעה.
  Future<void> _openTarget(DafTextSource target) async {
    DafResolvedTarget? found;
    try {
      found = await widget.resolveTarget(target);
    } catch (error) {
      debugPrint('[TalmudDaf] target not resolved: $error');
    }
    if (!mounted) return;
    final title = target.title ?? target.ref;
    if (found == null) {
      UiSnack.show(CommonMessages.cannotOpenBook(title));
      return;
    }
    await openLinkTarget(
      dafTargetLink(target, found),
      (tab) => widget.openBookCallback!(tab),
    );
    if (found.line == null && mounted) {
      UiSnack.show(
        CommonMessages.headerNotFoundOpeningStart(target.ref, title),
      );
    }
  }

  Future<void> _visiblePages(
    TalmudDafRef current,
    List<TalmudDafRef> refs,
  ) async {
    _commands.fixedPage.reportVisible(current, refs);
    final request = ++_visibleRequest;
    final location = _found;
    final epoch = widget.lines?.navigationEpoch.value;
    if (location == null ||
        epoch != _locatedEpoch ||
        current.tract != location.tract ||
        refs.any((r) => r.tract != location.tract)) {
      return;
    }
    unawaited(_refreshPagesProtection(refs));
    final lines = <int>{};
    var currentLines = const <int>[];
    String? sourceTitle;
    if (location.map.hasSourceRanges) {
      final held = _held;
      if (held == null) return;
      try {
        for (final ref in refs) {
          final pages = held.pages(ref.tract);
          final page = pages.where((p) => p.page == ref.stem).firstOrNull;
          if (page == null) throw StateError('Visible source page unavailable');
          final verified = await verifiedFixedPageSourceLines(
            widget.book,
            page,
            held,
          );
          if (ref == current) currentLines = verified;
          lines.addAll(verified);
        }
        sourceTitle = await location.map.titleForPages(
          [for (final ref in refs) location.map.stems.indexOf(ref.stem)],
          (line) => heRefFromDbLine(widget.book, line),
        );
      } catch (_) {
        if (mounted && request == _visibleRequest) {
          UiSnack.showError(CommonMessages.loadFailed);
        }
        return;
      }
      if (!mounted ||
          request != _visibleRequest ||
          _disposed ||
          epoch != widget.lines?.navigationEpoch.value ||
          !identical(_found, location)) {
        return;
      }
    }
    for (final ref in refs) {
      final i = location.map.stems.indexOf(ref.stem);
      if (i >= 0 && !location.map.hasSourceRanges) {
        final mapped = talmudDafPageLines(
          location.map,
          i,
          lineCount: widget.lineCount,
          maxLines: widget.lineCount,
        );
        if (ref == current) currentLines = mapped;
        lines.addAll(mapped);
      }
    }
    final ordered = lines.toList()..sort();
    final title =
        sourceTitle ??
        refs.map((ref) => location.map.labelForStem(ref.stem)).join('–');
    final currentLine = currentLines.firstOrNull;
    if (currentLine != null) widget.tab?.lastFixedPage = current;
    if (ordered.isNotEmpty) {
      widget.lines?.reportExternalLine(
        currentLine ?? ordered.first,
        visibleLines: ordered,
        viewHint: currentLine == null ? null : current.viewHint,
      );
    }
    _commands.pageLines = currentLines;
    if (listEquals(_scope.pageLines, ordered) && _visibleTitle == title) return;
    _visibleTitle = title;
    _highlights?.pageLines = ordered;
    _scope.showPageLines(ordered);
    if (ordered.isNotEmpty) {
      widget.tab?.bloc.add(UpdateVisibleIndecies(ordered, currentTitle: title));
      widget.onVisibleLinesChanged?.call(ordered);
    } else if (sourceTitle != null) {
      // עמוד בלי שורה של הספר (הקדמות, פירושים): רק הכותרת מתעדכנת.
      final bloc = widget.tab?.bloc;
      final state = bloc?.state;
      if (state is TextBookLoaded) {
        bloc!.add(
          UpdateVisibleIndecies(state.visibleIndices, currentTitle: title),
        );
      }
    }
  }

  void _textSources(List<DafTextSource> sources) {
    final covered = sources.every((s) => s is DafCoveredTextSource)
        ? sources
        : const <DafTextSource>[];
    final selection = _commands.selection;
    if (selection != null) {
      unawaited(_actions?.selectionChanged(selection, covered));
    }
    _scope.setSources(covered);
    if (_pane.isOpen && _scope.bySegment) _scope.show(bySegment: true);
  }

  /// כיתוב המקור כולל את הספרים המוגנים שעל העמודים המוצגים, כמו בהדפסת עמוד.
  /// האימות כבד, ולכן נשמר לכל עמוד במסד הפתוח.
  Future<void> _refreshPagesProtection(List<TalmudDafRef> refs) async {
    final request = ++_protectionRequest;
    final held = _held;
    final coverage = held?.coverage;
    if (held == null || coverage == null) return;
    var protection = BookProtection.none;
    final library = SqliteDataProvider.instance.repository;
    if (!identical(_pageProtection.keys.firstOrNull?.$1, library)) {
      _pageProtection.clear();
    }
    try {
      for (final ref in refs) {
        final key = (library, ref.tract, ref.stem);
        final page = await (_pageProtection[key] ??= held
            .load(
              held.pages(ref.tract).firstWhere((p) => p.page == ref.stem),
            )
            .then((page) => dafPageProtection(page, coverage)));
        protection = combineDafOutputProtection(protection, page);
      }
    } catch (_) {
      // בלי אימות המקורות נשאר כיתוב ספר הבסיס בלבד.
      _pageProtection.clear();
      protection = BookProtection.none;
    }
    if (!mounted || request != _protectionRequest) return;
    setState(() => _pagesProtection = protection);
  }

  Future<bool> _print(DafPrintJob job, TalmudDafLocation location) async {
    final map = location.map;
    if (!listEquals(map.stems, [for (final page in job.pages) page.page]) ||
        job.pages.any((page) => page.tract != location.tract)) {
      throw StateError('Print location changed');
    }
    final source = _held!;
    bool sourceChanged() => !mounted || _disposed || !identical(source, _held);
    String tractLabel(String tract) => (jsonDecode(tract) as List)[1] as String;
    // בקשה לפי שורות נשארת במהדורה הפתוחה; רק בחירת טווח מציעה את כל הקבוצה.
    final pages = job.kind == DafPrintKind.range
        ? await dafPrintEditionPages(
            source,
            location.tract,
            wholeGroup: job.lines == null,
          )
        : job.pages;
    if (!mounted || sourceChanged()) return false;
    final offset = pages.indexWhere((p) => p.tract == location.tract);
    if (offset < 0 ||
        !listEquals(
          pages.sublist(offset, offset + job.pages.length),
          job.pages,
        )) {
      throw StateError('Print location changed');
    }
    var selected = switch (job.kind) {
      DafPrintKind.page => [offset + job.current],
      DafPrintKind.spread => [
        for (final i in job.spread.whereType<int>()) offset + i,
      ],
      DafPrintKind.range => <int>[],
    };
    if (job.lines case (final start, final end)?) {
      RangeError.checkValidIndex(start, null, 'start', widget.lineCount);
      final stop = end ?? start + 1;
      if (map.hasSourceRanges) {
        final refs = {
          for (final entry in source.sourceIndex.forBook(widget.book))
            if (entry.source.firstLine < stop && entry.source.lastLine >= start)
              entry.page,
        };
        selected = [
          for (var i = 0; i < pages.length; i++)
            if (refs.contains(pages[i])) i,
        ];
      } else {
        selected = [
          for (final i in talmudDafPagesForLines(
            map,
            start,
            stop,
            lineCount: widget.lineCount,
          ))
            offset + i,
        ];
      }
      if (selected.isEmpty) return false;
    } else if (job.kind == DafPrintKind.range) {
      final range = await showDafPrintRange(
        context,
        pages,
        offset + job.current,
        tractLabel: tractLabel,
        groupTitle: source.presentation(location.tract).group?.title,
        labelForPage: (i) => pages[i].tract == location.tract
            ? map.labelForPage(i - offset)
            : null,
      );
      if (range == null || sourceChanged()) {
        return false;
      }
      selected = [for (var i = range.$1; i <= range.$2; i++) i];
    }
    final state = widget.tab?.bloc.state;
    if (widget.tab != null && state is! TextBookLoaded) {
      throw StateError('Base book protection unavailable');
    }
    final protection = state is TextBookLoaded ? state.protection : null;
    final printProfile = state is TextBookLoaded
        ? readerExportProfile(state)
        : null;
    final limit = protection?.maxPrintSegments;
    final local = _localPages(pages, selected, location.tract, offset);
    if (limit != null &&
        (local.length != selected.length ||
            !talmudDafPrintRangeFitsLimit(
              map,
              local,
              widget.lineCount,
              limit,
            ))) {
      UiSnack.show(PdfMessages.printLimitedByPublisher(limit));
      return false;
    }
    final DafOutputPolicy sourcePolicy;
    try {
      sourcePolicy = await _printPolicy(
        pages,
        selected,
        map: map,
        tract: location.tract,
        offset: offset,
        isCancelled: sourceChanged,
      );
    } on PdfExportCancelledException {
      return false;
    }
    if (!mounted || sourceChanged()) return false;
    final combinedProtection = combineDafOutputProtection(
      protection ?? BookProtection.none,
      sourcePolicy.protection,
    );
    final dbPath = widget.dbPath;
    final layout = job.kind == DafPrintKind.page
        ? DafBookLayout.single
        : job.layout;
    final printCache = DafPrintPdfCache();
    final printed = await showPrintingScreen(
      context,
      PrintingScreen(
        data: Future.value(''),
        bookId: widget.book.title,
        book: widget.book,
        protection: combinedProtection,
        pdfOverrideCache: PrintPdfOverrideCache.perRequest,
        capturePdfOutputValidity: captureDafLibraryVersion,
        createPdfOverrideWithMargin: (format, margin, isCancelled) {
          bool cancelled() => sourceChanged() || isCancelled();
          final loaded = DafPrintPageCache();
          Future<DafPage> load(TalmudDafRepository repository, int i) =>
              loaded.load(
                i,
                () => repository.load(pages[i]),
                isCancelled: cancelled,
              );
          return dafPrintPdfChecked<TalmudDafRepository>(
            acquire: () => TalmudDafRepository.acquire(dbPath),
            release: (repository) => repository.release(),
            check: (repository) => _printPolicy(
              pages,
              selected,
              map: map,
              tract: location.tract,
              offset: offset,
              repository: repository,
              load: (i) => load(repository, i),
              isCancelled: cancelled,
            ),
            isCancelled: cancelled,
            shown: combinedProtection,
            cache: printCache,
            key: (
              selected.join(','),
              layout,
              format.width,
              format.height,
              margin,
              identityHashCode(job.style),
              printProfile,
              DivineNamesRepository.instance.generation.value,
            ),
            build: (repository, checked) => buildDafPrintPdf(
              pages: pages,
              selected: selected,
              loader: (i) async {
                final page = await load(repository, i);
                // ייתכן שהעמוד נטען מחדש לאחר איסוף זיכרון.
                repository.coverage.verify(page);
                return page;
              },
              transformPage: dafPrintTransform(printProfile),
              style: job.style,
              styleFor: dafPrintStyles(repository, location.tract, job.style),
              layout: layout,
              firstSide: repository.firstSideOf,
              format: format,
              pageMargin: margin,
              tractLabel: tractLabel,
              pageLabel: (ref) => ref.tract == location.tract
                  ? map.labelForPage(map.stems.indexOf(ref.page))
                  : null,
              sourceAttribution: checked.protection.bannerText,
              isCancelled: cancelled,
            ),
          );
        },
      ),
    );
    printCache.clear();
    return printed;
  }

  static List<int> _localPages(
    List<DafPageRef> pages,
    List<int> selected,
    String tract,
    int offset,
  ) => [
    for (final i in selected)
      if (pages[i].tract == tract) i - offset,
  ];

  Future<DafOutputPolicy> _printPolicy(
    List<DafPageRef> pages,
    List<int> selected, {
    required TalmudDafIndexMap map,
    required String tract,
    required int offset,
    TalmudDafRepository? repository,
    Future<DafPage> Function(int)? load,
    bool Function()? isCancelled,
  }) async {
    void checkCancelled() {
      if (isCancelled?.call() ?? false) {
        throw const PdfExportCancelledException();
      }
    }

    checkCancelled();
    final source = repository ?? _held!;
    final policy = DafOutputPolicy(source.coverage);
    await policy.includeSelectedBook(widget.book);
    checkCancelled();
    final local = _localPages(pages, selected, tract, offset);
    final selectedLimit = policy.selectedProtection.maxPrintSegments;
    if (selectedLimit != null &&
        (local.length != selected.length ||
            !talmudDafPrintRangeFitsLimit(
              map,
              local,
              widget.lineCount,
              selectedLimit,
            ))) {
      throw StateError('Print exceeds current selected book limit');
    }
    for (final i in selected.toSet()) {
      checkCancelled();
      await policy.include(
        load == null ? await source.load(pages[i]) : await load(i),
      );
    }
    checkCancelled();
    final state = widget.tab?.bloc.state;
    if (widget.tab != null && state is! TextBookLoaded) {
      throw StateError('Base book protection unavailable');
    }
    final baseProtection = state is TextBookLoaded
        ? state.protection
        : BookProtection.none;
    if (baseProtection.maxPrintSegments != null &&
        local.length != selected.length) {
      throw StateError('Print across tractates exceeds base book limit');
    }
    checkCancelled();
    policy.requirePrint(
      baseProtection: baseProtection,
      selectedBookSegments: {
        for (final page in local)
          ...talmudDafPageLines(
            map,
            page,
            lineCount: widget.lineCount,
            maxLines: widget.lineCount,
          ),
      }.length,
    );
    policy.protection = combineDafOutputProtection(
      baseProtection,
      policy.protection,
    );
    return policy;
  }

  Future<DafCoveredText> _coveredText(
    DafSelectionController selection, {
    bool forPrint = false,
  }) {
    final location = _found;
    if (location == null) throw StateError('Fixed page location unavailable');
    return _copyText(selection, location, forPrint: forPrint);
  }

  Future<DafCoveredText> _copyText(
    DafSelectionController selection,
    TalmudDafLocation location, {
    bool forPrint = false,
  }) async {
    final source = _held!;
    final coverage = source.coverage;
    final state = widget.tab?.bloc.state;
    if (widget.tab != null && state is! TextBookLoaded) {
      throw StateError('Base book protection unavailable');
    }
    final loader = fixedPageSnapshotLoader(
      source,
      source.pages(location.tract),
    );
    final covered = await coveredDafSelection(
      selection,
      loader,
      coverage,
      selectedBook: widget.book,
      baseProtection: state is TextBookLoaded
          ? state.protection
          : BookProtection.none,
      forPrint: forPrint,
    );
    return (
      text: dafCopiedText(covered.text),
      protection: covered.protection,
      exclusiveBookLines: covered.exclusiveBookLines,
    );
  }

  bool _fallBackToText(int line) {
    final tab = widget.tab;
    if (!mounted || _disposed || tab == null || tab.bloc.isClosed) return false;
    final state = tab.bloc.state;
    if (state is! TextBookLoaded || !state.showFixedPageView) return false;
    final lines = tab.lines;
    ++_visibleRequest;
    if (!lines.hasPendingTarget) lines.scrollToLineOnNextAttach(line);
    tab.bloc.add(FallbackFromFixedPageView(lines.navigationEpoch.value));
    return true;
  }

  /// לשורה שנפרשת על כמה עמודים: העמוד של היעד בשורה, לפי המיקום שבקר השורות
  /// מפרסם לפני הניווט; [initial] — פתיחה מתוצאת חיפוש, בהתאמה הראשונה.
  FutureOr<bool> Function(DafPage page)? _landing(
    int line, {
    bool initial = false,
  }) {
    final state = widget.tab?.bloc.state;
    final highlights = _highlights;
    if (state is! TextBookLoaded ||
        highlights == null ||
        line < 0 ||
        line >= state.content.length) {
      return null;
    }
    final target = widget.lines?.position.value;
    final landing = dafLandingFor(
      state,
      line,
      target != null && target.isTarget && target.topLine == line
          ? target.intraLineFraction
          : 0,
      firstMatch: initial && state.searchResultNavigation?.line == line,
    );
    final match = landing?.match;
    highlights.currentSearch = match == null
        ? null
        : (line: line, match: match);
    if (landing == null) return null;
    final title = state.book.title;
    final stored = state.content[line];
    return (page) => highlights.controller.landsOn(
      page,
      title,
      line,
      landing.words,
      stored: stored,
    );
  }

  /// ניווט לשורת טקסט: לעמוד שבו היא נמצאת.
  Future<void> _navigate(int line) async {
    final request = ++_navigationRequest;
    final held = _held;
    if (held == null) return;
    final epoch = widget.lines?.navigationEpoch.value;
    // חיבור הנווט מוסר שוב את היעד שכבר שימש לפתיחת העמוד, בלי ניווט חדש.
    if (epoch == _locatedEpoch) return;
    final target = widget.lines?.position.value;
    final location = await locateTalmudDaf(
      widget.book,
      line,
      held,
      toc: widget.tableOfContents,
      // ניווט מפורש: רק עמוד היעד, אחרת המקום בתוך השורה קובע.
      preferredPage: TalmudDafRef.fromViewHint(target?.viewHint),
      intraLineFraction: target?.intraLineFraction ?? 0,
      landsOn: _landing(line),
    );
    if (_disposed ||
        !mounted ||
        request != _navigationRequest ||
        epoch != widget.lines?.navigationEpoch.value) {
      return;
    }
    if (location == null) {
      _fallBackToText(line);
      return;
    }
    _locatedEpoch = epoch;
    if (location.tract != _found?.tract) {
      ++_visibleRequest;
      _visibleTitle = null;
      _actions?.reset();
      _scope.clear();
      setState(() {
        _found = location;
        _location = Future.value(location);
      });
      _attachSession(location);
    } else {
      _found = location;
      if (!_commands.reportCurrentPage(location.ref)) {
        _navigator.goTo(location.ref.stem);
      }
    }
  }

  double _openingFraction(int line) {
    final tab = widget.tab;
    final state = tab?.bloc.state;
    if (state is! TextBookLoaded ||
        line < 0 ||
        line >= state.content.length ||
        !state.isContentLineLoaded(line)) {
      return 0;
    }
    final marker = tab?.markerReference;
    if (marker != null) {
      return bracketMarkerFractionForReference(state.content[line], marker);
    }
    final query = state.searchText.isNotEmpty
        ? state.searchText
        : state.isHighlightYellowBackground(line)
        ? state.highlightText
        : '';
    if (query.isEmpty) return 0;
    return matchFractionInLine(
      state.content[line],
      query,
      wholeWord: state.searchWholeWord,
      searchOptions: state.searchOptions,
      alternativeWords: state.alternativeWords,
      spacingValues: state.spacingValues,
      isFuzzy: state.searchMode == SearchMode.fuzzy,
      searchDistance: state.searchDistance,
      matchPolicy: state.matchPolicy,
    );
  }

  Future<TalmudDafLocation?> _locate() async {
    final TalmudDafRepository repository;
    try {
      repository = await TalmudDafRepository.acquire(widget.dbPath);
    } on Exception catch (error) {
      if (error is TalmudDafInvalidDataException &&
          _fallBackToText(widget.textIndex)) {
        return null;
      }
      rethrow;
    }
    if (_disposed) {
      await repository.release();
      return null;
    }
    _held = repository;
    TalmudDafLocation? location;
    int? epoch;
    {
      final lines = widget.lines;
      do {
        epoch = lines?.navigationEpoch.value;
        final position = lines?.position.value;
        final target = position?.isTarget == true ? position : null;
        final line = position?.topLine ?? widget.textIndex;
        location = await locateTalmudDaf(
          widget.book,
          line,
          repository,
          toc: widget.tableOfContents,
          // העמוד האחרון שהוצג, כל עוד הוא מכיל את השורה.
          preferredPage:
              TalmudDafRef.fromViewHint(position?.viewHint) ??
              (target == null ? widget.tab?.lastFixedPage : null),
          intraLineFraction:
              position?.intraLineFraction ?? _openingFraction(line),
          landsOn: _landing(line, initial: true),
        );
      } while (!_disposed && mounted && epoch != lines?.navigationEpoch.value);
    }
    if (location == null) {
      if (identical(_held, repository)) {
        _held = null;
        if (repository.sourceIndex.openingsOf(widget.book).isNotEmpty) {
          _fallBackToText(widget.textIndex);
        }
        await repository.release();
      }
      return null;
    }
    if (!_disposed && mounted) {
      _found = location;
      _locatedEpoch = epoch;
      final tab = widget.tab;
      if (tab != null) {
        ReaderPrintDelegate.register(tab, _printCurrent);
      }
      _attachSession(location);
      // ניווט שממתין (למשל מקום הקריאה של הלשונית) מגיע כאן מיד.
      widget.lines?.externalNavigator = _navigate;
    }
    return location;
  }

  void _attachSession(TalmudDafLocation location) {
    final held = _held, tab = widget.tab;
    if (held == null || tab == null) return;
    _commands.fixedPage.attachVolume(
      FixedPageVolume.ofRepository(
        held,
        location,
        book: widget.book,
        displayProfile: () => switch (tab.bloc.state) {
          TextBookLoaded(:final bodyDisplayProfile) => bodyDisplayProfile,
          _ => throw StateError('Fixed page reader is not loaded'),
        },
        // בלי מצב טעון אין הגנה ידועה, ולכן ההגבלה המחמירה.
        baseProtection: () => switch (tab.bloc.state) {
          TextBookLoaded(:final protection) => protection,
          _ => const BookProtection(level: BookProtection.maxKnownLevel),
        },
      ),
      goTo: _navigator.goTo,
    );
  }

  @override
  void dispose() {
    final lines = widget.lines;
    if (lines != null && lines.externalNavigator == _navigate) {
      lines.externalNavigator = null;
    }
    final tab = widget.tab;
    if (tab != null) {
      tab.dynamicCopyRequestNotifier.removeListener(_onDynamicCopy);
      ReaderPrintDelegate.unregister(tab, _printCurrent);
    }
    _commands.detachSelectionPrint(_printSelection);
    _noteHoverTimer?.cancel();
    final noteWindow = _noteWindow;
    if (noteWindow != null) LinkPreviewOverlay.dismiss(window: noteWindow);
    _actions?.dispose();
    _commands.dispose();
    _highlights?.dispose();
    _navigator.dispose();
    _pane.dispose();
    _scope.dispose();
    _disposed = true;
    _held?.release();
    _held = null;
    super.dispose();
  }

  /// החזרה ממסך ריק אינה משנה את העדפת התצוגה של הספר.
  void _backToText() {
    final tab = widget.tab;
    final state = tab?.bloc.state;
    if (tab != null && state is TextBookLoaded) {
      tab.switchFixedPageView(state, fixed: false, remember: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<TalmudDafLocation?>(
      future: _location,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const FixedPageLoading();
        }
        final back = widget.tab == null ? null : _backToText;
        final error = snapshot.error;
        if (error is TalmudDafLibraryUpdatingException) {
          return const OtzariaEmptyState(
            icon: FluentIcons.arrow_sync_24_regular,
            title: kFixedPageLibraryUpdating,
          );
        }
        if (error is TalmudDafMissingDataException) {
          return FixedPageUnavailable(
            title: FixedPageUnavailable.missingDataTitle,
            onBackToText: back,
            offerLibraryUpdate: true,
          );
        }
        if (error is TalmudDafInvalidDataException) {
          return OtzariaErrorState(
            title: 'לא ניתן לפתוח את נתוני צורת הדף',
            details: error,
          );
        }
        if (error != null) {
          return OtzariaErrorState(
            title: 'לא ניתן לטעון את צורת הדף',
            details: error,
          );
        }
        final location = snapshot.data;
        if (location == null) {
          return FixedPageUnavailable(
            title: FixedPageUnavailable.noFixedPageTitle,
            onBackToText: back,
          );
        }
        Widget readerWith(TextDisplayProfile? profile) => TalmudDafView(
          dbPath: widget.dbPath,
          tract: location.tract,
          initialStem: location.ref.stem,
          navigator: _navigator,
          focusKey: widget.focusKey,
          settingsKey: widget.settingsKey,
          commands: _commands,
          onPrint: widget.tab == null ? null : (job) => _print(job, location),
          onBackToText: back,
          copyText: (selection) async =>
              (await _copyText(selection, location)).text,
          onTextSources: _textSources,
          onSegmentTap: widget.tab == null ? null : _segmentTapped,
          onTargetTap: widget.openBookCallback == null ? null : _openTarget,
          requireCoveredSources: true,
          onVisiblePagesChanged: _visiblePages,
          textProfile: profile,
          divineNames: DafDivineNamesRepository.instance,
          selectionHost: _actions,
          pageLabel: (ref) {
            final page = location.map.stems.indexOf(ref.page);
            return page < 0 ? null : location.map.labelForPage(page);
          },
          highlights: _highlights?.controller,
        );
        final tab = widget.tab;
        if (tab == null) return readerWith(null);
        // מצב שאינו טעון אינו מחליף פרופיל: הבונה מקבל את המצב הטעון האחרון.
        final reader = BlocBuilder<TextBookBloc, TextBookState>(
          bloc: tab.bloc,
          buildWhen: (previous, current) =>
              current is TextBookLoaded &&
              (previous is! TextBookLoaded ||
                  previous.bodyDisplayProfile != current.bodyDisplayProfile),
          builder: (_, state) => readerWith(
            state is TextBookLoaded ? state.bodyDisplayProfile : null,
          ),
        );
        final settings = context.read<SettingsBloc>().state;
        return ReaderCommentaryPane(
          controller: _pane,
          openBookCallback: widget.openBookCallback!,
          fontSize: commentatorsFontSizeOf(context, settings),
          autoOpen: true,
          commentaryBuilder: (context, buildList) => DafCommentaryContent(
            scope: _scope,
            isPaneOpen: _pane.isOpen,
            buildList: buildList,
            openBookCallback: widget.openBookCallback!,
          ),
          reader: Listener(
            onPointerDown: (_) => _pane.focusBookNotes(),
            child: BlocSelector<TextBookBloc, TextBookState, BookProtection>(
              bloc: tab.bloc,
              selector: (state) => state is TextBookLoaded
                  ? state.protection
                  : BookProtection.none,
              builder: (context, protection) {
                final banner = combineDafOutputProtection(
                  protection,
                  _pagesProtection,
                ).bannerText;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (banner != null) BookSourceBanner(text: banner),
                    Expanded(
                      key: const ValueKey('daf-reader'),
                      child: reader,
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}

/// הקישור שפותח את [found], ספר היעד של ריצה; בלי שורה — תחילת הספר.
@visibleForTesting
Link dafTargetLink(DafTextSource target, DafResolvedTarget found) => Link(
  heRef: target.ref,
  index1: 1,
  path2: found.book.title,
  index2: (found.line ?? 0) + 1,
  connectionType: LinkTypes.reference,
  targetBookId: found.book.id,
  targetCategoryId: found.book.categoryId,
  targetFileType: found.book.fileType,
);

/// עמודי המסכת ולצידה הכרכים הסמוכים באותה מהדורה, ועם [wholeGroup] כל הכרכים
/// של הקבוצה שהמהדורה מוצגת בה.
@visibleForTesting
Future<List<DafPageRef>> dafPrintEditionPages(
  TalmudDafRepository source,
  String tract, {
  bool wholeGroup = true,
}) async {
  final group = wholeGroup ? await source.groupTracts(tract) : null;
  if (group != null) return [for (final name in group) ...source.pages(name)];
  final tracts = source.tracts.map((t) => t.name).toList();
  final edition = (jsonDecode(tract) as List).first;
  bool same(String other) => (jsonDecode(other) as List).first == edition;
  var first = tracts.indexOf(tract), last = first;
  if (first < 0) return source.pages(tract);
  while (first > 0 && same(tracts[first - 1])) {
    first--;
  }
  while (last + 1 < tracts.length && same(tracts[last + 1])) {
    last++;
  }
  return [
    for (final name in tracts.sublist(first, last + 1)) ...source.pages(name),
  ];
}

/// הסגנון של כל עמוד בהדפסה: [style] של הכרך הפתוח [tract], ולמהדורה אחרת
/// בקבוצה אותו סגנון בגופנים שלה.
@visibleForTesting
Future<DafStyle> Function(DafPageRef page) dafPrintStyles(
  TalmudDafRepository source,
  String tract,
  DafStyle style,
) {
  final edition = fixedPageEditionOf(tract).editionId;
  final others = <String, Future<DafStyle>>{};
  return (page) {
    if (fixedPageEditionOf(page.tract).editionId == edition) {
      return Future.value(style);
    }
    return others[page.tract] ??= () async {
      final set = await loadTalmudDafFontsFor(source, page.tract);
      return style.copyWith(fonts: set.fonts, faces: set.faces);
    }();
  };
}

/// ההדפסה עוברת את המרת הטקסט של הקורא (ניקוד, טעמים, פיסוק ושמות הקודש).
@visibleForTesting
DafPageTransform? dafPrintTransform(TextDisplayProfile? profile) =>
    profile == null
    ? null
    : (page) => prepareDafPageText(
        page,
        profile,
        names: DafDivineNamesRepository.instance,
      );

/// בודק את מדיניות המקורות לפני יצירת ה-PDF (או שליפתו מ-[cache]) ושוב אחריה,
/// ונכשל אם ההגנה השתנתה בינתיים.
@visibleForTesting
Future<Uint8List> dafPrintPdfChecked<R extends Object>({
  required Future<R> Function() acquire,
  required Future<void> Function(R source) release,
  required Future<DafOutputPolicy> Function(R source) check,
  required BookProtection shown,
  required DafPrintPdfCache cache,
  required Object key,
  required Future<Uint8List> Function(R source, DafOutputPolicy checked) build,
  Future<void Function()> Function() captureValidity = captureDafLibraryVersion,
  bool Function()? isCancelled,
}) async {
  void checkCancelled() {
    if (isCancelled?.call() ?? false) throw const PdfExportCancelledException();
  }

  checkCancelled();
  final source = await acquire();
  final Uint8List bytes;
  final DafOutputPolicy checked;
  final DafOutputPolicy current;
  try {
    checkCancelled();
    checked = await check(source);
    checkCancelled();
    if (!checked.protection.allowsPdfExport && shown.allowsPdfExport) {
      throw StateError('Source export policy changed');
    }
    bytes = await cache.obtain(
      key: key,
      owner: source,
      protection: checked.protection,
      captureValidity: captureValidity,
      build: () => build(source, checked),
    );
    checkCancelled();
    checked.assertCurrentLibrary();
    current = await check(source);
    checkCancelled();
    if (current.protection != checked.protection) {
      throw StateError('Output protection changed during PDF generation');
    }
  } finally {
    await release(source);
  }
  checkCancelled();
  checked.assertCurrentLibrary();
  current.assertCurrentLibrary();
  return bytes;
}

/// העמודים במסכת שיש בהם שורה מ-[start, end) של הספר.
List<int> talmudDafPagesForLines(
  TalmudDafIndexMap map,
  int start,
  int end, {
  required int lineCount,
}) => [
  for (var page = 0; page < map.stems.length; page++)
    if (talmudDafPageLines(
      map,
      page,
      lineCount: lineCount,
      maxLines: lineCount,
    ).any((line) => line >= start && line < end))
      page,
];

/// טווח מוגן דורש מיפוי של כל עמוד לשורות מקור בתוך המכסה.
@visibleForTesting
bool talmudDafPrintRangeFitsLimit(
  TalmudDafIndexMap map,
  Iterable<int> pages,
  int lineCount,
  int limit,
) {
  if (map.hasSourceRanges) {
    final selected = <int>{};
    for (final page in pages) {
      final lines = map.sourceLinesOf(page)!;
      if (lines.isEmpty || lines.any((i) => i < 0 || i >= lineCount)) {
        return false;
      }
      selected.addAll(lines);
    }
    return selected.length <= limit;
  }
  var remaining = limit;
  for (final page in pages) {
    final start = map.textIndexOf(page);
    if (start == null || !start.exact || start.index >= lineCount) return false;
    final end = map.nextTextIndexAfter(start.index) ?? lineCount;
    remaining -= end.clamp(start.index, lineCount) - start.index;
    if (remaining < 0) return false;
  }
  return true;
}

/// שורות הטקסט של העמוד [page], עד העוגן הבא או סוף הספר (עד [maxLines]).
/// לעמוד בלי כותרת משלו מוחזרת שורת העוגן הקודם בלבד.
@visibleForTesting
List<int> talmudDafPageLines(
  TalmudDafIndexMap map,
  int page, {
  required int lineCount,
  int maxLines = 200,
}) {
  final explicit = map.sourceLinesOf(page);
  if (explicit != null) {
    return explicit
        .where((i) => i >= 0 && i < lineCount)
        .take(maxLines)
        .toList();
  }
  final start = map.textIndexOf(page);
  if (start == null || start.index < 0 || start.index >= lineCount) {
    return const [];
  }
  if (!start.exact) return [start.index];
  final next = map.nextTextIndexAfter(start.index);
  final end = (next ?? lineCount).clamp(start.index, lineCount);
  return [
    for (var i = start.index; i < end && i < start.index + maxLines; i++) i,
  ];
}
