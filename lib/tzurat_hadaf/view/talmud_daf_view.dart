import 'package:otzaria/navigation/side_panels/content_covered.dart';
import 'package:otzaria/widgets/navigation/book_view_fit_action.dart';
import 'package:flutter/foundation.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/pdf_book/view/book_view_turn_button.dart';
import 'package:otzaria/pdf_book/view/page_turn_geometry.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_bloc.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_event.dart';
import 'package:otzaria/tzurat_hadaf/bloc/talmud_daf_state.dart';
import 'package:otzaria/tzurat_hadaf/models/talmud_daf_ref.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/widgets/feedback/otzaria_error_state.dart';
import 'package:otzaria/widgets/misc/ctrl_wheel_zoom.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';
import 'package:otzaria/core/focus_repository.dart';

import '../models/daf_reader_actions.dart';
import '../repository/daf_divine_names.dart';
import '../repository/daf_selection_sources.dart';
import '../repository/fixed_page_layout_export.dart';
import '../repository/talmud_daf_repository.dart';
import '../utils/daf_page_text_profile.dart';

import 'package:otzaria/divine_names/repository/divine_names_repository.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';

import 'daf_selection_actions.dart';
import 'daf_highlights.dart';
import 'daf_layout_action.dart';
import 'daf_toolbar_labels.dart';
import 'fixed_page_unavailable.dart';

import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/core/messages/text_book_messages.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_fonts.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/text_book/view/selection/selected_text_drag.dart';
import 'package:otzaria/tzurat_hadaf/models/daf_reader_geometry.dart';
import 'package:otzaria/widgets/layout/floating_panel.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/navigation/responsive_action_bar.dart';
import 'package:otzaria/utils/text/numeral_formats.dart';
import 'package:otzaria/widgets/text/rtl_selection_shortcuts.dart';

/// עמוד מסכת בצורת הדף כמו PDF הש"ס: התאמה לרוחב, הגדלה, גרירה ודפדוף (חצים,
/// PageUp/PageDown, רווח, Home/End, החלקה). העמוד ושכניו מוכנים מראש.
class TalmudDafView extends StatelessWidget {
  const TalmudDafView({
    super.key,
    required this.dbPath,
    required this.tract,
    this.initialStem,
    this.onPageChanged,
    this.navigator,
    this.prefetchRadius = 1,
    this.focusKey,
    this.settingsKey,
    this.onTextSources,
    this.onSegmentTap,
    this.onTargetTap,
    this.requireCoveredSources = false,
    this.onVisiblePagesChanged,
    this.onPrint,
    this.copyText,
    this.commands,
    this.textProfile,
    this.divineNames,
    this.selectionHost,
    this.pageLabel,
    this.highlights,
    this.onBackToText,
  }) : createBloc = null;

  /// עם bloc חיצוני (בדיקות, רתמת מדידה).
  const TalmudDafView.withBloc({
    super.key,
    required TalmudDafBloc Function() this.createBloc,
    this.onPageChanged,
    this.navigator,
    this.prefetchRadius = 1,
    this.focusKey,
    this.settingsKey,
    this.onTextSources,
    this.onSegmentTap,
    this.onTargetTap,
    this.requireCoveredSources = false,
    this.onVisiblePagesChanged,
    this.onPrint,
    this.copyText,
    this.commands,
    this.textProfile,
    this.divineNames,
    this.selectionHost,
    this.pageLabel,
    this.highlights,
    this.onBackToText,
  }) : dbPath = '',
       tract = '',
       initialStem = null;

  final String dbPath;
  final String tract;
  final String? initialStem;
  final ValueChanged<TalmudDafRef>? onPageChanged;

  /// בקשות מבחוץ לעבור לעמוד (תוכן עניינים, חיפוש, קישור).
  final TalmudDafNavigator? navigator;

  /// כמה עמודים מכל צד מוכנים מראש. 1 מספיק לקצב קריאה (נמדד: כל הדפים מוכנים
  /// בדפדוף כל 300ms, כמו ב-2), וחוסך כ-30MB בשיא מול 2 (עמוד מוכן כ-5–6MB).
  final int prefetchRadius;
  final Object? focusKey;
  final String? settingsKey;
  final ValueChanged<List<DafTextSource>>? onTextSources;
  final DafSegmentTap? onSegmentTap;

  /// לחיצה על ריצה שמפנה ליעד ([DafRun.target]); קודמת ל-[onSegmentTap].
  final ValueChanged<DafTextSource>? onTargetTap;

  /// פעולות הספרייה דורשות זהות ספר מאומתת, לרבות כשכתובות ref זהות.
  final bool requireCoveredSources;
  final void Function(TalmudDafRef, List<TalmudDafRef>)? onVisiblePagesChanged;
  final Future<bool> Function(DafPrintJob)? onPrint;
  final Future<String> Function(DafSelectionController)? copyText;
  final DafReaderCommands? commands;
  final DafSelectionHost? selectionHost;
  final DafHighlightController? highlights;

  /// פרופיל התצוגה של גוף הספר; null מצייר את העמודים כפי שנשמרו.
  final TextDisplayProfile? textProfile;

  /// מקור שאר שמות הקודש, כשהפרופיל מחליף אותם.
  final DafDivineNamesRepository? divineNames;

  /// כותרת העמוד ממפת המסכת (לתווית הנגישות), או null לפענוח מהגזע.
  final String? Function(DafPageRef ref)? pageLabel;

  final TalmudDafBloc Function()? createBloc;

  /// מחזיר את הלשונית לתצוגת טקסט כשנתוני צורת הדף חסרים.
  final VoidCallback? onBackToText;

  @override
  Widget build(BuildContext context) {
    final view = BlocBuilder<TalmudDafBloc, TalmudDafState>(
      buildWhen: (a, b) =>
          a.runtimeType != b.runtimeType ||
          (a is TalmudDafReady &&
              b is TalmudDafReady &&
              (a.source != b.source || a.pages != b.pages)),
      builder: (context, state) => switch (state) {
        TalmudDafLoading() => const FixedPageLoading(),
        TalmudDafUpdating() => const OtzariaEmptyState(
          icon: FluentIcons.arrow_sync_24_regular,
          title: kFixedPageLibraryUpdating,
        ),
        TalmudDafMissing() => FixedPageUnavailable(
          title: FixedPageUnavailable.missingDataTitle,
          onBackToText: onBackToText,
          offerLibraryUpdate: true,
        ),
        TalmudDafFailure(:final details) => OtzariaErrorState(
          title: 'לא ניתן לפתוח את נתוני צורת הדף',
          details: details,
        ),
        TalmudDafReady(:final pages) => TalmudDafPager(
          key: ObjectKey(pages),
          prefetchRadius: prefetchRadius,
          focusKey: focusKey,
          settingsKey: settingsKey,
          onTextSources: onTextSources,
          onSegmentTap: onSegmentTap,
          onTargetTap: onTargetTap,
          requireCoveredSources: requireCoveredSources,
          onVisiblePagesChanged: onVisiblePagesChanged,
          onPrint: onPrint,
          copyText: copyText,
          commands: commands,
          textProfile: textProfile,
          divineNames: divineNames,
          selectionHost: selectionHost,
          pageLabel: pageLabel,
          highlights: highlights,
          onPageChanged: onPageChanged,
        ),
      },
    );
    final nav = navigator;
    return BlocProvider<TalmudDafBloc>(
      key: ValueKey((dbPath, tract)),
      create: (_) =>
          (createBloc?.call() ??
                TalmudDafBloc.forDatabase(
                  dbPath: dbPath,
                  tract: tract,
                  initialStem: initialStem,
                ))
            ..add(const TalmudDafOpened()),
      child: nav == null ? view : _NavigatorBridge(navigator: nav, child: view),
    );
  }
}

/// לחיצה בלי גרירה על קטע: מקורות הקטע, והאם נלחץ סימן הפניה (`mk`).
typedef DafSegmentTap = void Function(
  List<DafTextSource> sources, {
  required bool isMark,
});

/// מקור הגמרא של סימן ההפניה [hit]. לסימן אין `src` (DAF-FORMAT), ולכן נלקח
/// המקור של הקטע הסמוך באותו אלמנט, קודם שאחריו (הסימן קודם למילה שהוא מסמן).
DafTextSource? dafMarkSegmentSource(DafPage page, DafHit hit) {
  final start = hit.offset - hit.runOffset, end = start + hit.runText.length;
  DafSourceSpan? best;
  var distance = 1 << 30;
  for (final span
      in DafTextIndex(page).fragments[hit.element]?.sources ??
          const <DafSourceSpan>[]) {
    final d = span.start >= end ? span.start - end : start - span.end;
    if (d >= 0 && (d < distance || (d == distance && span.start >= end))) {
      best = span;
      distance = d;
    }
  }
  return best?.source;
}

/// בקשה מבחוץ לעבור לעמוד במסכת. בקשה שמגיעה לפני שהמסכת נפתחה ממתינה עד
/// הפתיחה; כל בקשה מבוצעת גם אם היא לאותו עמוד כמו הקודמת.
class TalmudDafNavigator extends ChangeNotifier {
  String? _stem;

  /// העמוד שממתין, אם יש.
  String? get pendingStem => _stem;

  void goTo(String stem) {
    _stem = stem;
    notifyListeners();
  }

  String? _take() {
    final stem = _stem;
    _stem = null;
    return stem;
  }
}

class _NavigatorBridge extends StatefulWidget {
  const _NavigatorBridge({required this.navigator, required this.child});

  final TalmudDafNavigator navigator;
  final Widget child;

  @override
  State<_NavigatorBridge> createState() => _NavigatorBridgeState();
}

class _NavigatorBridgeState extends State<_NavigatorBridge> {
  @override
  void initState() {
    super.initState();
    widget.navigator.addListener(_apply);
  }

  @override
  void didUpdateWidget(_NavigatorBridge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.navigator != widget.navigator) {
      oldWidget.navigator.removeListener(_apply);
      widget.navigator.addListener(_apply);
      _apply();
    }
  }

  @override
  void dispose() {
    widget.navigator.removeListener(_apply);
    super.dispose();
  }

  void _apply() {
    final bloc = context.read<TalmudDafBloc>();
    final state = bloc.state;
    if (state is! TalmudDafReady || widget.navigator.pendingStem == null) {
      return;
    }
    final stem = widget.navigator._take();
    final index = state.pages.indexWhere((p) => p.page == stem);
    if (index >= 0) bloc.add(TalmudDafPageRequested(index));
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<TalmudDafBloc, TalmudDafState>(
      listenWhen: (a, b) => a is! TalmudDafReady && b is TalmudDafReady,
      listener: (_, _) => _apply(),
      child: widget.child,
    );
  }
}

/// הדף עצמו, אחרי שהמקור והגופנים מוכנים. קורא את המצב מ-[TalmudDafBloc].
class TalmudDafPager extends StatefulWidget {
  const TalmudDafPager({
    super.key,
    this.prefetchRadius = 1,
    this.focusKey,
    this.settingsKey,
    this.onTextSources,
    this.onSegmentTap,
    this.onTargetTap,
    this.requireCoveredSources = false,
    this.onVisiblePagesChanged,
    this.onPrint,
    this.copyText,
    this.commands,
    this.textProfile,
    this.divineNames,
    this.selectionHost,
    this.pageLabel,
    this.highlights,
    this.onPageChanged,
  });

  final int prefetchRadius;
  final Object? focusKey;
  final String? settingsKey;
  final ValueChanged<List<DafTextSource>>? onTextSources;
  final DafSegmentTap? onSegmentTap;
  final ValueChanged<DafTextSource>? onTargetTap;
  final bool requireCoveredSources;
  final void Function(TalmudDafRef, List<TalmudDafRef>)? onVisiblePagesChanged;
  final Future<bool> Function(DafPrintJob)? onPrint;
  final Future<String> Function(DafSelectionController)? copyText;
  final DafReaderCommands? commands;
  final TextDisplayProfile? textProfile;
  final DafDivineNamesRepository? divineNames;
  final DafSelectionHost? selectionHost;

  /// כותרת העמוד ממפת המסכת (לתווית הנגישות), או null לפענוח מהגזע.
  final String? Function(DafPageRef ref)? pageLabel;
  final DafHighlightController? highlights;

  final ValueChanged<TalmudDafRef>? onPageChanged;

  @override
  State<TalmudDafPager> createState() => TalmudDafPagerState();
}

/// גלוי לבדיקות ולרתמת המדידה ([cache], [transformationController]).
class TalmudDafPagerState extends State<TalmudDafPager> {
  static const double maxScale = 10;
  static double pageMargin(double width) => math.max(8, width * .025);
  late TalmudDafReady _ready;
  DafPageCache? _cacheOrNull, _pendingCache;
  DafPageCache get cache => _cacheOrNull!;
  DafPageCache get _cache => cache;
  final _transform = TransformationController();
  final _continuous = DafContinuousController();
  final _bookTurn = DafBookTurnController();
  final _scrollRequests = <int>{};
  int _navigationRevision = 0;
  int? _scrollTarget;
  List<int> _continuousVisible = [];
  static const _maxContinuousPages = 32;

  /// כ-16 עמודים טיפוסיים (כ-6MB לעמוד מוכן); עמודים קטנים מקבלים יותר, עד התקרה.
  static const continuousBytesBudget = 96 << 20;

  /// כמה עמודים מותר להציג יחד בגלילה הרציפה, לפי הזיכרון של העמודים המוכנים.
  int get continuousBudget {
    final cache = _cacheOrNull;
    final prepared = cache?.preparedCount ?? 0;
    final perPage = prepared == 0 ? 6 << 20 : cache!.estimatedBytes ~/ prepared;
    return (continuousBytesBudget ~/ math.max(1, perPage))
        .clamp(_minContinuousPages, _pageCap)
        .toInt();
  }

  int get _minContinuousPages => 2 * widget.prefetchRadius + 3;

  /// תקרת העמודים במטמון; לעולם לא פחות מהחלון שהגלילה הרציפה צריכה.
  int get _pageCap => math.max(_maxContinuousPages, _minContinuousPages);

  List<int> get _visiblePages => _mode == DafBookLayout.single
      ? (_continuousVisible.isEmpty ? [_ready.index] : _continuousVisible)
      : _spread.whereType<int>().toList();
  TransformationController get transformationController => _transform;
  DafContinuousController get continuousController => _continuous;
  late final _dafViewport = DafViewport(controller: _transform);
  DafViewport get viewport => _viewports[_ready.index] ?? _dafViewport;
  final _focusNode = FocusNode(debugLabel: 'TalmudDafPager');
  final _readerKey = GlobalKey();
  final _pageKeys = <int, GlobalKey>{};
  final _viewports = <int, DafViewport>{};
  final _contextMenu = ContextMenuController();
  late DafSelectionController selection;
  final _menuRegion = GlobalKey<AppContextMenuRegionState>();
  final _cursor = ValueNotifier<MouseCursor>(MouseCursor.defer);
  (Duration, Offset, int)? _lastClick;
  ({int page, String stream})? _lastStream;
  FocusRepository? _focusRepository;
  Timer? _styleTimer, _edgeTimer, _sourceTimer, _zoomSaveTimer;
  double? _restoreScale;
  DafTextSource? _tapMarkSource, _tapTarget;
  (int, DafHit)? _tapMarkHit, _menuMark;
  int _sourceRevision = 0, _menuRequest = 0;
  DafMenuTarget? _preparedMenuTarget;
  String? _reportedPages;
  Size _viewport = Size.zero;
  double? _lastAspect, _continuousBaseAspect;
  final _pageAspects = <int, double>{};
  final _fontsChecked = <int>{};
  DafBookLayout _mode = DafBookLayout.single,
      _preferredMode = DafBookLayout.single;
  bool _dragging = false,
      _movingAnchor = false,
      _fitPageMode = false,
      _fitPending = true,
      _manualZoom = false;
  int? _mousePointer, _pressOnSelection;
  Offset? _dragGlobal, _pressAt;
  DateTime _lastTurn = DateTime.fromMillisecondsSinceEpoch(0);
  int? _pendingEdge, _pendingEdgeTarget;
  _Edge? _hoveredEdge;

  List<int?> get _spread => _spreadOf(_ready, _ready.index);

  List<int?> _spreadOf(TalmudDafReady state, int page) => dafSpread(
    page,
    state.pages.length,
    _mode,
    firstSide: state.source.firstSideOf(state.pages[page].tract),
  );

  DafReaderGeometry? get _geometry {
    if (_viewport.isEmpty) return null;
    final pages = _spread
        .whereType<int>()
        .map(_cache.peek)
        .whereType<DafPreparedPage>();
    if (pages.isEmpty && _lastAspect == null) return null;
    final aspect = pages.isEmpty
        ? _lastAspect!
        : pages.map((p) => p.page.aspect).reduce(math.max);
    _lastAspect = aspect;
    return DafReaderGeometry(
      viewport: _viewport,
      aspect: aspect,
      columns: _spread.length,
    );
  }

  String? get _preferenceKey => widget.settingsKey == null
      ? null
      : 'key-daf-layout-${widget.settingsKey}';

  /// `width`, `page` או קנה מידה ידני, לפי ספר.
  String? get _zoomKey =>
      widget.settingsKey == null ? null : 'key-daf-zoom-${widget.settingsKey}';

  void _restoreZoom() {
    final key = _zoomKey;
    final saved = key == null ? null : Settings.getValue<String>(key);
    if (saved == 'page') _fitPageMode = true;
    final scale = double.tryParse(saved ?? '');
    if (scale != null && scale.isFinite && scale > 0) {
      _manualZoom = true;
      _restoreScale = scale;
    }
  }

  void _scheduleZoomSave() {
    if (!mounted || _zoomKey == null || !Settings.isInitialized) return;
    _zoomSaveTimer?.cancel();
    _zoomSaveTimer = Timer(const Duration(milliseconds: 500), _saveZoom);
  }

  void _saveZoom() {
    _zoomSaveTimer?.cancel();
    _zoomSaveTimer = null;
    final key = _zoomKey;
    if (key == null || !Settings.isInitialized) return;
    final value = _manualZoom
        ? _scale.toStringAsFixed(3)
        : (_fitPageMode ? 'page' : 'width');
    unawaited(Settings.setValue<String>(key, value));
  }

  @override
  void initState() {
    super.initState();
    _ready = context.read<TalmudDafBloc>().state as TalmudDafReady;
    selection = _createSelection(() => _cache);
    DivineNamesRepository.instance.generation.addListener(_namesCleared);
    widget.highlights?.addListener(_highlightsChanged);
    HardwareKeyboard.instance.addHandler(_trackRepeat);
    if (Settings.isInitialized) {
      final saved = _preferenceKey == null
          ? null
          : Settings.getValue<String>(_preferenceKey!);
      _mode = _preferredMode =
          DafBookLayout.values.where((m) => m.name == saved).firstOrNull ??
          // 'pairs' הוא ערך שמור של תצוגת ספר בזיווג הפוך, שאינה מוצעת עוד.
          (saved == 'pairs' ||
                  (Settings.getValue<bool>(
                        SettingsRepository.keyPdfBookViewByDefault,
                      ) ??
                      false)
              ? DafBookLayout.cover
              : DafBookLayout.single);
      _restoreZoom();
    }
    widget.commands?.attachNavigation(
      first: () => _go(0),
      previous: _previous,
      next: _next,
      last: () => _go(_ready.pages.length - 1),
      step: _stepBy,
      reportCurrentPage: _reportCurrentPage,
      hasDafPages: _ready.pages.any(
        (ref) => TalmudDafPosition.fromStem(ref.page) != null,
      ),
    );
    _transform.addListener(_syncViewports);
    _continuous.addListener(_syncViewports);
    widget.commands?.attach(_requestPrint);
    widget.commands?.attachViewport(
      zoomIn: () => _zoomBy(1.2),
      zoomOut: () => _zoomBy(1 / 1.2),
      fitWidth: () => _fit(false),
      fitHeight: () => _fit(true),
      setLayout: (mode) => unawaited(_setMode(mode)),
    );
  }

  final _loadTokens = Map<Object, DafLoadToken>.identity();
  final _retired = <ChangeNotifier>[];
  final _pageNikud = <int, bool>{};
  bool? _reportedNikud;

  DafPageLoader _pageLoader(DafLoadToken token) {
    final profile = widget.textProfile;
    final names = widget.divineNames;
    return (i) async {
      final source = _ready.source, ref = _ready.pages[i];
      final page = await source.load(ref);
      if (_pageNikud[i] == null && mounted) {
        _pageNikud[i] = dafPageHasNikud(page);
        _reportNikud();
      }
      if (profile == null) return page;
      final displayed = await prepareDafPageText(
        page,
        profile,
        names: names,
        token: token,
        apply: source is DafProfiledPages
            ? (profile, divine) => (source as DafProfiledPages).profiledPage(
                ref,
                profile,
                divine,
              )
            : null,
      );
      if (source is DafSourceIndexedPages) {
        (source as DafSourceIndexedPages).coverage?.rememberDisplay(
          page,
          displayed,
        );
      }
      return displayed;
    };
  }

  /// האם יש ניקוד בעמודים הגלויים, לכפתור תצוגת הטקסט בסרגל.
  void _reportNikud() {
    final found = _visiblePages.any((i) => _pageNikud[i] ?? false);
    if (found == _reportedNikud) return;
    _reportedNikud = found;
    widget.commands?.reportVisibleNikud(found);
  }

  // העתקה ובחירה קוראות את העמוד המוצג במטמון, לא חישוב חדש שעלול להיות שונה.
  DafSelectionController _createSelection(DafPageCache Function() cache) {
    final token = DafLoadToken();
    final load = _pageLoader(token);
    final selection = DafSelectionController(
      length: _ready.pages.length,
      loader: (i) async => cache().peek(i)?.page ?? await load(i),
    )..addListener(_selectionChanged);
    widget.commands?.attachSelection(selection);
    widget.commands?.verifiedSources = () => _selectedSources(
      pointer: selection.hasSelection || selection.anchor == null
          ? null
          : _menuMark,
    );
    widget.commands?.completeReportSources = () => _selectedSources(
      requireComplete: true,
    );
    _loadTokens[selection] = token;
    return selection;
  }

  DafPageCache _createCache(DafStyle style) {
    final token = DafLoadToken();
    final cache = DafPageCache(
      length: _ready.pages.length,
      loader: _pageLoader(token),
      style: style,
      // הכפולה הבאה היא שני עמודים, ובלי שניהם הדפדוף מחכה להכנה.
      radius: math.max(2, widget.prefetchRadius),
      taskRunner: _prepareSlice,
      maxPages: _pageCap,
    );
    _loadTokens[cache] = token;
    return cache;
  }

  Future<void> _turnSlices = Future.value();

  /// פרוסת הכנה של עמוד. כשהדף נע רצה אחת לפריים, כי כמה ברצף מעכבות את
  /// ההנפשה; לפני שהוא נע אין מה לעכב, והוא מחכה לעמודים האלה.
  Future<void> _prepareSlice(void Function() task) async {
    if (_bookTurn.isAnimating) {
      await (_turnSlices = _turnSlices.then((_) => _turnFrame()));
    }
    await Future<void>(task);
  }

  /// סוף הפריים הבא של הדפדוף; בחלון מוסתר אין פריימים, ולכן ההמתנה מוגבלת.
  Future<void> _turnFrame() async {
    if (!mounted || !_bookTurn.isAnimating) return;
    final done = Completer<void>();
    void complete([Object? _]) {
      if (!done.isCompleted) done.complete();
    }

    final limit = Timer(const Duration(milliseconds: 100), complete);
    unawaited(SchedulerBinding.instance.endOfFrame.then(complete));
    await done.future;
    limit.cancel();
  }

  /// מבטל את הטעינות של מטמון או בחירה ומשחרר אותם עם העמודים שהוכנו.
  void _discard(ChangeNotifier owner) {
    _loadTokens.remove(owner)?.cancel();
    owner.dispose();
  }

  void _discardRetired() {
    final retired = List.of(_retired);
    _retired.clear();
    retired.forEach(_discard);
  }

  @override
  void didUpdateWidget(TalmudDafPager oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((!sameDafText(oldWidget.textProfile, widget.textProfile) ||
            oldWidget.divineNames != widget.divineNames) &&
        _cacheOrNull != null) {
      _replaceForTextProfile();
    }
  }

  void _namesCleared() {
    if (widget.divineNames != null &&
        (widget.textProfile?.substituteDivineNames ?? false) &&
        _cacheOrNull != null) {
      _replaceForTextProfile();
    }
  }

  // העמודים הקודמים נשארים מוצגים עד שהעמודים הגלויים מוכנים בפרופיל החדש.
  void _replaceForTextProfile() {
    final pending = _pendingCache;
    if (pending != null) _discard(pending);
    _pendingCache = _createCache(_cache.style)..addListener(_pendingProgress);
    _focusVisibleCache();
  }

  /// מחליף כשכל עמוד גלוי מוכן במטמון החדש או נכשל בו בטעינה.
  void _pendingProgress() {
    final next = _pendingCache;
    if (next == null || !mounted) return;
    if (_visiblePages.every(
      (i) => next.peek(i) != null || next.errors.containsKey(i),
    )) {
      _swapCache(next);
    }
  }

  void _swapCache(DafPageCache next) {
    if (!mounted || !identical(_pendingCache, next)) return;
    _pendingCache = null;
    final oldCache = _cache, oldSelection = selection;
    next.removeListener(_pendingProgress);
    oldCache.removeListener(_prepared);
    oldSelection.removeListener(_selectionChanged);
    _retired.addAll([oldCache, oldSelection]);
    final kept = _keptSelection(oldCache, oldSelection, next);
    setState(() {
      _cacheOrNull = next..addListener(_prepared);
      selection = _createSelection(() => next);
    });
    if (kept != null) {
      for (final (page, data) in kept.pages) {
        selection.register(page, data);
      }
      if (oldSelection.selectedPage case final page?) {
        selection.selectPage(page);
      } else {
        selection
          ..begin(kept.anchor.page, kept.anchor.element, kept.anchor.offset)
          ..extend(kept.extent.page, kept.extent.element, kept.extent.offset);
      }
    }
    // הדף הישן עדיין מצויר בפריים הזה; משחררים אחריו.
    WidgetsBinding.instance.addPostFrameCallback((_) => _discardRetired());
    _focusVisibleCache();
    _selectionChanged();
    _prepared();
  }

  /// הבחירה נשמרת רק כשאורכי הריצות בעמודי קצותיה לא השתנו; אחרת מתבטלת.
  ({
    DafTextPosition anchor,
    DafTextPosition extent,
    List<(int, DafPage)> pages,
  })?
  _keptSelection(
    DafPageCache from,
    DafSelectionController old,
    DafPageCache to,
  ) {
    final anchor = old.anchor, extent = old.extent;
    if (!old.hasSelection || anchor == null || extent == null) return null;
    final pages = <(int, DafPage)>[];
    for (final page in {anchor.page, extent.page}) {
      final before = from.peek(page)?.page, after = to.peek(page)?.page;
      if (before == null || after == null) return null;
      for (var e = 0; e < before.elements.length; e++) {
        final a = before.elements[e].runs, b = after.elements[e].runs;
        for (var r = 0; r < a.length; r++) {
          if (a[r].text.length != b[r].text.length) return null;
        }
      }
      pages.add((page, after));
    }
    return (anchor: anchor, extent: extent, pages: pages);
  }

  /// ממתין לעמודים הגלויים; מטמון שהוחלף בזמן ההמתנה אינו נחשב כשל.
  Future<void> _visibleReady() async {
    while (mounted) {
      final cache = _cache;
      try {
        await Future.wait([for (final i in _visiblePages) cache.get(i)]);
        return;
      } catch (_) {
        if (identical(cache, _cacheOrNull)) rethrow;
      }
    }
  }

  void _highlightsChanged() {
    if (mounted) setState(() {});
  }

  void _selectionChanged() {
    if (mounted) setState(() {});
    _sourceTimer?.cancel();
    final revision = ++_sourceRevision;
    if (widget.onTextSources == null) return;
    _sourceTimer = Timer(const Duration(milliseconds: 150), () async {
      try {
        final sources = await _selectedSources();
        if (mounted && revision == _sourceRevision) {
          widget.onTextSources?.call(sources);
        }
      } catch (_) {
        if (mounted && revision == _sourceRevision) {
          widget.onTextSources?.call(const []);
        }
      }
    });
  }

  Future<List<DafTextSource>> _selectedSources({
    (int, DafHit)? pointer,
    bool requireComplete = false,
  }) {
    if (!widget.requireCoveredSources) return selection.selectedSources();
    final source = _ready.source;
    final coverage = source is DafSourceIndexedPages
        ? (source as DafSourceIndexedPages).coverage
        : null;
    if (coverage == null) {
      return Future.error(StateError('Reviewed source mapping unavailable'));
    }
    return coveredDafSelectionSources(
      selection,
      fixedPageSnapshotLoader(source, _ready.pages),
      coverage,
      pointer: pointer,
      requireComplete: requireComplete,
    );
  }

  void _requestFocus() {
    if (!mounted || isContentCovered(context)) return;
    _focusNode.requestFocus();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.focusKey != null && _focusRepository == null) {
      _focusRepository = FocusRepository.of(context);
      _focusRepository!.registerTabContentFocusRequester(
        widget.focusKey!,
        _requestFocus,
      );
    }
    final style = DafStyle(
      fonts: _ready.fonts.fonts,
      faces: _ready.fonts.faces,
      paper: AppSurfaces.readerBackground(context),
      ink: Theme.of(context).colorScheme.onSurface,
    );
    if (_cacheOrNull != null) {
      _styleTimer?.cancel();
      _styleTimer = Timer(kThemeAnimationDuration, () {
        _cache.style = style;
        _pendingCache?.style = style;
      });
      return;
    }
    _cacheOrNull = _createCache(style)
      ..addListener(_prepared)
      ..focus(_ready.index);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_trackRepeat);
    DivineNamesRepository.instance.generation.removeListener(_namesCleared);
    if (widget.focusKey != null) {
      _focusRepository?.unregisterTabContentFocusRequester(widget.focusKey!);
    }
    _styleTimer?.cancel();
    _edgeTimer?.cancel();
    _sourceTimer?.cancel();
    if (_zoomSaveTimer != null) _saveZoom();
    widget.commands?.detachViewport();
    widget.commands?.detachNavigation();
    widget.commands?.detach(_requestPrint);
    _contextMenu.remove();
    widget.commands?.detachSelection(selection);
    widget.commands?.verifiedSources = null;
    widget.commands?.completeReportSources = null;
    selection.removeListener(_selectionChanged);
    widget.highlights?.removeListener(_highlightsChanged);
    _discard(selection);
    _cursor.dispose();
    _cacheOrNull?.removeListener(_prepared);
    final cache = _cacheOrNull, pending = _pendingCache;
    if (cache != null) _discard(cache);
    if (pending != null) _discard(pending);
    _pendingCache = null;
    _discardRetired();
    _continuous.removeListener(_syncViewports);
    _continuous.dispose();
    _transform.removeListener(_syncViewports);
    for (final v in _viewports.values) {
      v.dispose();
    }
    _dafViewport.dispose();
    _transform.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<bool> _requestPrint(DafPrintKind kind, [(int, int?)? lines]) async {
    final print = widget.onPrint;
    if (print == null) return false;
    try {
      return await print(
        DafPrintJob(
          pages: _ready.pages,
          current: _ready.index,
          spread: List.unmodifiable(_spread),
          style: _cache.style,
          layout: _mode,
          kind: kind,
          lines: lines,
        ),
      );
    } catch (_) {
      // בקשת שורות מגיעה מהגשר, שממפה את השגיאה לתוסף.
      if (lines != null) rethrow;
      if (mounted) UiSnack.showError(CommonMessages.loadFailed);
      return false;
    }
  }

  bool _reportCurrentPage(TalmudDafRef page) {
    final state = context.read<TalmudDafBloc>().state;
    if (_ready.current != page ||
        state is! TalmudDafReady ||
        state.current != page) {
      return false;
    }
    _reportedPages = null;
    _reportVisiblePages();
    WidgetsBinding.instance.ensureVisualUpdate();
    return true;
  }

  void _reportVisiblePages() {
    final indices = _visiblePages;
    final signature = '${_ready.index}:${indices.join(',')}';
    if (_reportedPages == signature) return;
    _reportedPages = signature;
    final current = _ready.current;
    final refs = [
      for (final i in indices)
        TalmudDafRef(_ready.pages[i].tract, _ready.pages[i].page),
    ];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _reportedPages == signature) {
        widget.onVisiblePagesChanged?.call(current, refs);
      }
    });
  }

  void _prepared() {
    for (final i in _visiblePages) {
      for (
        var n = math.max(0, i - widget.prefetchRadius);
        n <= math.min(_ready.pages.length - 1, i + widget.prefetchRadius);
        n++
      ) {
        final page = _cache.peek(n);
        if (page != null) {
          _pageAspects[n] = page.page.aspect;
          _continuousBaseAspect ??= page.page.aspect;
        }
      }
    }
    _reportVisiblePages();
    _reportNikud();
    for (final i in _visiblePages) {
      final page = _cache.peek(i);
      if (page == null) continue;
      if (selection.indexOf(i) == null) {
        selection.register(i, page.page);
      }
      if (_fontsChecked.add(i) &&
          TalmudDafFontLoader.reportMissingFaces(
            page.page.tract,
            _cache.style.missingFaces(page.page),
          )) {
        UiSnack.showWarning(TextBookMessages.fixedPageFontsMissing);
      }
    }
    if (_dragging &&
        _pendingEdge != null &&
        _pendingEdgeTarget == _ready.index) {
      final page = _cache.peek(_ready.index);
      if (page != null) {
        final index = DafTextIndex(page.page);
        final fragments = index.streams[selection.stream];
        if (fragments != null && fragments.isNotEmpty) {
          final f = _pendingEdge! > 0 ? fragments.first : fragments.last;
          selection.extend(
            _ready.index,
            f.element,
            _pendingEdge! > 0 ? 0 : f.text.length,
            moveAnchor: _movingAnchor,
          );
        }
        _cancelPendingEdge();
      }
    }
    // ההתאמה הראשונה (כולל זו ששוחזרה) ממתינה למידות העמוד הראשון.
    if (_fitPending) _applyFit();
    if (mounted) setState(() {});
  }

  void _focusVisibleCache() {
    final indices = _visiblePages;
    _cache.focusRange(indices.first, indices.last, current: _ready.index);
    _pendingCache?.focusRange(
      indices.first,
      indices.last,
      current: _ready.index,
    );
    _pendingProgress();
  }

  void _onState(BuildContext context, TalmudDafState state) {
    if (state is! TalmudDafReady) return;
    final repeat = _repeatTarget == state.index;
    _repeatTarget = null;
    final revision = ++_navigationRevision;
    final previous = _ready.index;
    final moved = state.index != previous;
    final fromScroll = _scrollRequests.remove(state.index);
    Future<void> update() async {
      if (!mounted || revision != _navigationRevision) return;
      setState(() {
        _ready = state;
        if (_mode == DafBookLayout.single && !fromScroll) {
          _continuousVisible = [state.index];
        }
      });
      if (!moved) return;
      _lastStream = null;
      _focusVisibleCache();
      if (_mode != DafBookLayout.single) {
        try {
          await _visibleReady();
        } catch (_) {
          // עמוד שכבר לא מבוקש נזרק מהמטמון, וזו לא תקלה.
          if (revision == _navigationRevision) rethrow;
        }
        if (!mounted || revision != _navigationRevision) return;
      }
      _prepared();
      widget.onPageChanged?.call(state.current);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || revision != _navigationRevision) return;
        if (_mode == DafBookLayout.single && !fromScroll) {
          _continuous.jumpToPage(state.index);
          _scrollTarget = null;
        }
        if (_mode == DafBookLayout.single && !fromScroll) _applyFit();
      });
    }

    // כל עוד הדף לא נע, הכפולה שרואים היא זו שההיפוך יצא ממנה.
    if (!_bookTurn.isTurning || _bookTurn.isAnimating) _turnFrom = previous;
    final from = _turnFrom;
    final leaves = !listEquals(
      _spreadOf(state, from),
      _spreadOf(state, state.index),
    );
    void failed(Object error) {
      if (mounted) UiSnack.showError(CommonMessages.loadFailed);
    }

    if (moved && _mode != DafBookLayout.single && leaves) {
      // מחווה שהתחילה לפני ההיפוך כבר הזיזה את הדף, ורק המשכה מנחית אותו.
      _interactionFrom = _transform.value;
      unawaited(
        _bookTurn
            .turn(
              forward: state.index > from,
              update: update,
              // מקש מוחזק מדפדף בקצב קבוע, ולכן ההיפוך שלו קצר.
              duration: repeat ? AppMotion.pageTurn : null,
              interrupt: true,
            )
            .then((_) {
              if (mounted && revision == _navigationRevision) _applyFit();
            })
            .catchError(failed),
      );
    } else {
      // חזרה לכפולה המוצגת לפני שהדף זז: אין לאן להפוך.
      if (!leaves && !_bookTurn.isAnimating) _bookTurn.finish();
      unawaited(update().catchError(failed));
    }
  }

  int _turnFrom = 0;

  /// היעד של היפוך שביקש מקש מוחזק.
  int? _repeatTarget;

  void _go(int target, {bool fromScroll = false}) {
    final state = context.read<TalmudDafBloc>().state;
    if (target < 0 ||
        target >= _ready.pages.length ||
        (state is TalmudDafReady && target == state.index)) {
      return;
    }
    if (fromScroll) {
      if (_scrollTarget != null && target != _scrollTarget) return;
      _scrollRequests.add(target);
    } else {
      _scrollTarget = _mode == DafBookLayout.single ? target : null;
      _scrollRequests.clear();
    }
    _repeatTarget = _keyRepeats ? target : null;
    context.read<TalmudDafBloc>().add(TalmudDafPageRequested(target));
  }

  List<int?> get _navigationSpread {
    final state = context.read<TalmudDafBloc>().state;
    return state is TalmudDafReady ? _spreadOf(state, state.index) : _spread;
  }

  /// בקשה בזמן היפוך: לחיצה כשהדף כבר נע מסיימת אותו ועוברת לבא. לפני כן,
  /// ובמקש מוחזק, היא נבלעת, כדי שלא יצטברו היפוכים.
  bool get _turnBlocked =>
      _mode != DafBookLayout.single &&
      _bookTurn.isTurning &&
      (_keyRepeats || !_bookTurn.isAnimating);

  /// הבקשה באה מחזרה של מקש מוחזק. נבדק כאן ולא ב-[_onKey], כי Enter מוחזק
  /// על לחצן בסרגל מגיע כלחיצות רגילות.
  bool _keyRepeats = false;

  bool _trackRepeat(KeyEvent event) {
    _keyRepeats = event is KeyRepeatEvent;
    // שחרור המקש לא מגיע כשהחלון מאבד פוקוס, ולכן הסימון חי רק באירוע עצמו.
    if (_keyRepeats) scheduleMicrotask(() => _keyRepeats = false);
    return false;
  }

  void _next() {
    if (_turnBlocked) return;
    _go(_navigationSpread.whereType<int>().last + 1);
  }

  void _previous() {
    if (_turnBlocked) return;
    _go(_navigationSpread.whereType<int>().first - 1);
  }

  /// רווח (Shift+רווח לאחור): מסך בגלילה רציפה, וכפולה בתצוגת ספר.
  void _screenStep({required bool forward}) {
    if (_mode != DafBookLayout.single) return forward ? _next() : _previous();
    final step = _viewport.height * 0.9;
    _panBy(Offset(0, forward ? -step : step));
  }

  void _stepBy(int delta) {
    if (_turnBlocked) return;
    final state = context.read<TalmudDafBloc>().state;
    final index = state is TalmudDafReady ? state.index : _ready.index;
    if (_ready.pages.isEmpty) return;
    // רק עמודי דף (`ב-א`) באים בזוגות; במהדורה אחרת דף הוא עמוד אחד.
    final paired = TalmudDafPosition.fromStem(_ready.current.stem) != null;
    // בתצוגת ספר עמוד אחד קדימה נשאר לפעמים באותה כפולה; כאן דף הוא כפולה.
    if (!paired && _mode != DafBookLayout.single) {
      return delta > 0 ? _next() : _previous();
    }
    _go(
      (index + (paired ? delta : delta.sign)).clamp(0, _ready.pages.length - 1),
    );
  }

  void _changeMode(DafBookLayout mode) {
    if (mode == _mode) return;
    _mode = mode;
    // העברת עמוד קיים בין התצוגות בזמן שתפריט פתוח מעליו שוברת את עץ הנגישות.
    _pageKeys.clear();
  }

  Future<void> _setMode(DafBookLayout mode) async {
    final latest = context.read<TalmudDafBloc>().state;
    final moved = latest is TalmudDafReady && latest.index != _ready.index;
    _bookTurn.finish();
    _navigationRevision++;
    _scrollTarget = null;
    _preferredMode = mode;
    setState(() {
      if (latest is TalmudDafReady) _ready = latest;
      _changeMode(_spreadsAllowed ? mode : DafBookLayout.single);
      _continuousVisible = [_ready.index];
      _reportedPages = null;
      _manualZoom = false;
    });
    _focusVisibleCache();
    _prepared();
    _applyFit();
    _reportCommands();
    _scheduleZoomSave();
    if (moved) widget.onPageChanged?.call(_ready.current);
    _requestFocus();
    final key = _preferenceKey;
    if (key != null && Settings.isInitialized) {
      await Settings.setValue<String>(key, mode.name);
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (bookViewMatchesFitShortcut(event)) {
      final g = _geometry;
      if (g == null) return KeyEventResult.ignored;
      _fit(bookViewNextFitIsPage(zoom: _scale, widthZoom: g.fitWidth));
      return KeyEventResult.handled;
    }
    final keyboard = HardwareKeyboard.instance;
    final key = event.logicalKey;
    // חזרה אוטומטית של מקש פעולה נבלעת בלי לפתוח שוב הדפסה או העתקה.
    final repeat = event is KeyRepeatEvent;
    if (_command(event, LogicalKeyboardKey.keyP) && widget.onPrint != null) {
      if (!repeat) unawaited(_printShortcut());
      return KeyEventResult.handled;
    }
    if (_command(event, LogicalKeyboardKey.keyC) && selection.hasSelection) {
      if (!repeat) unawaited(_copy());
      return KeyEventResult.handled;
    }
    if (_command(event, LogicalKeyboardKey.keyA)) {
      if (!repeat) _selectAll();
      return KeyEventResult.handled;
    }
    final move = _selectionMove(event);
    if (move != null && selection.anchor != null) {
      selection.moveFocus(move.by, forward: move.forward, extend: move.extend);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape && selection.anchor != null) {
      selection.clear();
      _contextMenu.remove();
      return KeyEventResult.handled;
    }
    if (keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed) {
      return KeyEventResult.ignored;
    }
    // רווח על לחצן בסרגל מפעיל אותו; רק בעמוד עצמו הוא מדפדף.
    if (key == LogicalKeyboardKey.space && node.hasPrimaryFocus) {
      _screenStep(forward: !keyboard.isShiftPressed);
      return KeyEventResult.handled;
    }
    if (keyboard.isShiftPressed) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.home || key == LogicalKeyboardKey.end) {
      _go(key == LogicalKeyboardKey.home ? 0 : _ready.pages.length - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.pageDown) {
      _next();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.pageUp) {
      _previous();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      _panBy(Offset(0, key == LogicalKeyboardKey.arrowDown ? -40 : 40));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Ctrl+[key] (Cmd ב-mac) בדיוק, בלי מקשי שינוי נוספים.
  static bool _command(KeyEvent event, LogicalKeyboardKey key) {
    final apple = usesAltForWordNavigation();
    return SingleActivator(
      key,
      control: !apple,
      meta: apple,
    ).accepts(event, HardwareKeyboard.instance);
  }

  /// מקשי הבחירה של הקורא הרגיל ([RtlSelectionShortcuts]); חץ שמאלה מתקדם
  /// בסדר הקריאה. ב-mac, Cmd+Shift+חצים לקצה השורה או הזרם כברירת המחדל שם.
  static ({DafTextGranularity by, bool forward, bool extend})? _selectionMove(
    KeyEvent event,
  ) {
    const left = LogicalKeyboardKey.arrowLeft,
        down = LogicalKeyboardKey.arrowDown;
    final m = RtlSelectionShortcuts.match(event);
    if (m != null) {
      final horizontal =
          m.key == left || m.key == LogicalKeyboardKey.arrowRight;
      final vertical = m.key == down || m.key == LogicalKeyboardKey.arrowUp;
      return (
        by: horizontal
            ? (m.word ? DafTextGranularity.word : DafTextGranularity.character)
            : vertical
            ? DafTextGranularity.line
            : m.control
            ? DafTextGranularity.stream
            : DafTextGranularity.lineBoundary,
        forward:
            m.key == left || m.key == down || m.key == LogicalKeyboardKey.end,
        extend: !m.collapse,
      );
    }
    if (!usesAltForWordNavigation()) return null;
    for (final key in const [
      left,
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.arrowUp,
      down,
    ]) {
      if (SingleActivator(
        key,
        meta: true,
        shift: true,
      ).accepts(event, HardwareKeyboard.instance)) {
        final horizontal = key == left || key == LogicalKeyboardKey.arrowRight;
        return (
          by: horizontal
              ? DafTextGranularity.lineBoundary
              : DafTextGranularity.stream,
          forward: key == left || key == down,
          extend: true,
        );
      }
    }
    return null;
  }

  /// Ctrl+A: הזרם שבו היתה הלחיצה האחרונה, ובלעדיה כל העמוד.
  void _selectAll() {
    _contextMenu.remove();
    final last = _lastStream;
    if (last != null &&
        _visiblePages.contains(last.page) &&
        selection.indexOf(last.page) != null) {
      selection.selectAll(last.page, stream: last.stream);
    } else if (selection.indexOf(_ready.index) != null) {
      selection.selectPage(_ready.index);
    }
  }

  Future<void> _printShortcut() =>
      widget.commands?.printCurrent() ?? _requestPrint(DafPrintKind.page);

  Future<void> _copy() async {
    final host = widget.selectionHost;
    if (host != null) {
      _contextMenu.remove();
      return host.copy(selection);
    }
    try {
      final text =
          await (widget.copyText?.call(selection) ??
              selection.selectedText(includeMarks: true));
      if (text.isNotEmpty) {
        await Clipboard.setData(
          ClipboardData(text: dafCopiedText(text)),
        );
      }
    } catch (_) {
      if (mounted) UiSnack.showError(CommonMessages.loadFailed);
    }
    _contextMenu.remove();
  }

  SelectedTextDragPreparation? _captureSelectedTextDrag(PointerDownEvent e) {
    if (_pressOnSelection != e.pointer) return null;
    final revision = _sourceRevision;
    final copyText = widget.copyText;
    final host = widget.selectionHost;
    return () async {
      if (revision != _sourceRevision) return null;
      if (host != null) return host.dragContent(selection);
      try {
        final text = dafCopiedText(
          await (copyText?.call(selection) ??
              selection.selectedText(includeMarks: true)),
        );
        if (text.trim().isEmpty) return null;
        return (
          plainText: text,
          htmlText: const HtmlEscape(HtmlEscapeMode.element).convert(text),
          fontFamily:
              Settings.getValue<String>(SettingsRepository.keyFontFamily) ??
              AppFonts.defaultFont,
          fontSize:
              Settings.getValue<double>(SettingsRepository.keyFontSize) ??
              AppFonts.defaultReadingSize,
        );
      } catch (_) {
        if (mounted) UiSnack.showError(CommonMessages.loadFailed);
        return null;
      }
    };
  }

  bool _onSelection(Offset global) {
    if (!selection.hasSelection) return false;
    final hit = _hit(global);
    if (hit == null) return false;
    final (index, glyph) = hit;
    final range = selection.ranges(index)[glyph.element];
    if (range == null) return false;
    final page = _cache.peek(index);
    final box = _pageKeys[index]?.currentContext?.findRenderObject();
    if (page == null || box is! RenderBox) return false;
    final point = page.toPage(box.globalToLocal(global), box.size);
    return page
        .boxesForRange(glyph.element, range.$1, range.$2)
        .any((rect) => rect.contains(point));
  }

  void _pointerDown(PointerDownEvent e) {
    _requestFocus();
    if (e.kind != PointerDeviceKind.mouse ||
        e.buttons != kPrimaryMouseButton ||
        HardwareKeyboard.instance.isControlPressed) {
      return;
    }
    final clicks = _clickCount(e);
    // לחיצה על הבחירה שומרת אותה: אולי זו תחילת גרירה החוצה. כפולה ומשולשת
    // בוחרות מילה ופסקה גם על בחירה קיימת.
    if (clicks == 1 &&
        !kIsWeb &&
        supportsSelectedTextDrag(Theme.of(context).platform) &&
        _onSelection(e.position) &&
        !_nearHandle(e.position, hitBoxOnly: true)) {
      _pressAt = e.position;
      setState(() => _pressOnSelection = e.pointer);
    } else if (!_nearHandle(e.position) &&
        (_begin(e.position, clicks: clicks) || _tapTarget != null)) {
      _mousePointer = e.pointer;
    }
  }

  /// 1, 2 או 3 לחיצות רצופות באותו מקום (מילה, ואז פסקה).
  int _clickCount(PointerDownEvent e) {
    final last = _lastClick;
    final repeated =
        last != null &&
        e.timeStamp - last.$1 <= kDoubleTapTimeout &&
        (e.position - last.$2).distance <= kDoubleTapSlop;
    final count = repeated ? last.$3 % 3 + 1 : 1;
    _lastClick = (e.timeStamp, e.position, count);
    return count;
  }

  void _pointerMove(PointerMoveEvent e) {
    // גרירה אינה לחיצה: הלחיצה הבאה מתחילה ספירה חדשה.
    final last = _lastClick;
    if (last != null && (e.position - last.$2).distance > kTouchSlop) {
      _lastClick = null;
      _tapTarget = null;
    }
    if (_mousePointer == e.pointer && _dragging) _extend(e.position);
    final start = _pressAt;
    if (_pressOnSelection == e.pointer &&
        start != null &&
        (e.position - start).distance >= kTouchSlop) {
      _pressAt = null;
    }
  }

  void _pointerEnd(PointerEvent e) {
    if (_pressOnSelection == e.pointer) {
      final start = _pressAt;
      _pressAt = null;
      // מחוות הדפדוף מקבלת את השחרור אחרי ה-Listener.
      scheduleMicrotask(() {
        if (mounted && _pressOnSelection == e.pointer) {
          setState(() => _pressOnSelection = null);
        }
      });
      if (e is PointerUpEvent &&
          start != null &&
          (e.position - start).distance < kTouchSlop &&
          _begin(e.position)) {
        _finish(mouse: true);
      }
    }
    if (_mousePointer == e.pointer) {
      _finish(mouse: true, tap: e is! PointerCancelEvent);
    }
  }

  /// אחרי גרירה בעכבר לא נפתח תפריט, כמו בקורא הרגיל; לחיצה ימנית פותחת.
  void _showCopyMenu(Offset point, {bool mouse = false}) {
    if (!mounted) return;
    final region = _menuRegion.currentState;
    if (widget.selectionHost != null && region != null) {
      if (!mouse && selection.hasSelection) unawaited(region.openMenuAt(point));
      return;
    }
    if (!selection.hasSelection) return;
    _contextMenu.show(
      context: context,
      contextMenuBuilder: (context) => AdaptiveTextSelectionToolbar.buttonItems(
        anchors: TextSelectionToolbarAnchors(primaryAnchor: point),
        buttonItems: [
          ContextMenuButtonItem(
            type: ContextMenuButtonType.copy,
            onPressed: () => unawaited(_copy()),
          ),
        ],
      ),
    );
  }

  /// [unstreamed] כולל אלמנט שאין לו זרם בחירה (כותרת), שריצה בו יכולה לשאת יעד.
  (int, DafHit)? _hit(
    Offset global, {
    bool nearest = false,
    bool unstreamed = false,
  }) {
    (int, DafHit)? result;
    var distance = double.infinity;
    for (final i in _visiblePages) {
      final box = _pageKeys[i]?.currentContext?.findRenderObject();
      final page = _cache.peek(i);
      if (box is! RenderBox || page == null || !box.hasSize) continue;
      final local = box.globalToLocal(global);
      if (!nearest && !(Offset.zero & box.size).contains(local)) continue;
      final p = page.toPage(local, box.size);
      final hit = page.hitTest(
        p,
        stream: nearest ? selection.stream : null,
        nearest: nearest,
      );
      if (hit == null || (!unstreamed && !_isSelectable((i, hit)))) continue;
      final r = page.elementRect(hit.element)!;
      final d = (r.center - p).distanceSquared;
      if (d < distance) {
        distance = d;
        result = (i, hit);
      }
    }
    return result;
  }

  bool _isSelectable((int, DafHit) hit) =>
      _cache.peek(hit.$1)?.page.elements[hit.$2.element].selectionStream !=
      null;

  /// היעד שלחיצה ב-[hit] פותחת: רק על אות או ציון, לא במקום הריק שלידם.
  DafTextSource? _targetOf(DafHit hit) =>
      widget.onTargetTap != null && hit.isOverText ? hit.target : null;

  bool _nearHandle(Offset global, {bool hitBoxOnly = false}) {
    if (!selection.hasSelection) return false;
    for (final pos in [selection.anchor, selection.extent]) {
      if (pos == null) continue;
      final box = _pageKeys[pos.page]?.currentContext?.findRenderObject();
      final page = _cache.peek(pos.page);
      if (box is! RenderBox || page == null) continue;
      final ends = selection.ordered;
      final isStart = ends != null && identical(pos, ends.$1);
      final caret = page.caretRect(
        pos.element,
        pos.offset,
        affinity: isStart ? TextAffinity.downstream : TextAffinity.upstream,
      );
      if (caret == null) continue;
      final point = box.localToGlobal(
        page.fromPage(Offset(caret.left, caret.bottom), box.size),
      );
      final delta = global - point;
      // מידות אזור הלחיצה של DafSelectablePage ביחידות מסך.
      const handleHitBox = Rect.fromLTWH(-12, -2, 24, 28);
      if (hitBoxOnly ? handleHitBox.contains(delta) : delta.distance < 28) {
        return true;
      }
    }
    return false;
  }

  void _cancelPendingEdge() {
    _pendingEdge = null;
    _pendingEdgeTarget = null;
  }

  bool _begin(Offset point, {int clicks = 1}) {
    _cancelPendingEdge();
    _requestFocus();
    _contextMenu.remove();
    final h = _hit(point, unstreamed: true);
    _tapTarget = h == null || clicks != 1 ? null : _targetOf(h.$2);
    if (h == null || !_isSelectable(h)) {
      selection.clear();
      return false;
    }
    final (page, hit) = h;
    final loaded = _cache.peek(page)?.page;
    final stream = loaded?.elements[hit.element].selectionStream;
    if (stream != null) _lastStream = (page: page, stream: stream);
    _menuMark = _tapMarkHit = hit.isMark ? h : null;
    _tapMarkSource =
        !widget.requireCoveredSources && hit.isMark && loaded != null
        ? dafMarkSegmentSource(loaded, hit)
        : null;
    switch (clicks) {
      case 2:
        selection.selectWordAt(page, hit.element, hit.offset);
      case 3:
        selection.selectParagraphAt(page, hit.element, hit.offset);
        _dragging = false;
        setState(() {});
        return true;
      default:
        selection.begin(page, hit.element, hit.offset);
    }
    _dragging = true;
    _movingAnchor = false;
    _dragGlobal = point;
    _edgeTimer?.cancel();
    _edgeTimer = Timer.periodic(
      const Duration(milliseconds: 100),
      (_) => _edgeScroll(),
    );
    setState(() {});
    return true;
  }

  void _extend(Offset point, {bool moveAnchor = false}) {
    _dragGlobal = point;
    _movingAnchor = moveAnchor;
    final h = _hit(point, nearest: true);
    if (h != null) {
      selection.extendGlyph(
        h.$1,
        h.$2.element,
        h.$2.offset,
        moveAnchor: moveAnchor,
      );
    }
  }

  /// [tap] — false כשהמחווה בוטלה: היא אינה לחיצה.
  void _finish({bool mouse = false, bool tap = true}) {
    _edgeTimer?.cancel();
    _cancelPendingEdge();
    _dragging = false;
    _mousePointer = null;
    if (mounted) setState(() {});
    final point = _dragGlobal;
    if (point != null) _showCopyMenu(point, mouse: mouse);
    if (!tap) _tapTarget = null;
    if (!tap || selection.hasSelection) return;
    if (selection.anchor != null || _tapTarget != null) _reportTap();
  }

  /// דיווח המקורות המושהה של הבחירה מבוטל: הלחיצה היא שקובעת את הקטע.
  void _reportTap() {
    if (_tapTarget case final target?) {
      _tapTarget = null;
      _sourceTimer?.cancel();
      ++_sourceRevision;
      widget.onTargetTap?.call(target);
      return;
    }
    final tap = widget.onSegmentTap;
    if (tap == null) return;
    _sourceTimer?.cancel();
    final revision = ++_sourceRevision;
    final mark = _tapMarkSource;
    if (!widget.requireCoveredSources && mark != null) {
      tap([mark], isMark: true);
      return;
    }
    final markHit = widget.requireCoveredSources ? _tapMarkHit : null;
    unawaited(
      _selectedSources(pointer: markHit).then(
        (sources) {
          if (mounted && revision == _sourceRevision) {
            tap(sources, isMark: markHit != null);
          }
        },
        onError: (Object _) {
          if (mounted && revision == _sourceRevision) {
            if (widget.requireCoveredSources) {
              tap(const [], isMark: markHit != null);
            } else {
              widget.onTextSources?.call(const []);
            }
          }
        },
      ),
    );
  }

  DafMenuTarget _menuTarget((int, DafHit)? found) {
    final page = found == null ? null : _cache.peek(found.$1);
    if (found == null || page == null) {
      return (
        selection: selection,
        sources: const [],
        word: null,
        sourceWord: null,
      );
    }
    final hit = found.$2;
    // בלי בחירה, הקליק הימני מציב סמן כדי שמקור הנקודה יאומת כמו בלחיצה.
    if (!selection.hasSelection) {
      selection.begin(found.$1, hit.element, hit.offset);
      _menuMark = hit.isMark ? found : null;
    }
    final element = page.page.elements[hit.element];
    final text = element.text;
    final at = hit.offset.clamp(0, text.length);
    final range = wordRanges(
      text,
    ).where((w) => w.$1 <= at && at <= w.$2).firstOrNull;
    final word = range == null
        ? ''
        : dafCopiedText(dafTextWithoutMarks(element, range.$1, range.$2));
    final source = hit.source;
    final hasSource = source != null && source.ref.isNotEmpty;
    return (
      selection: selection,
      sources: [if (hasSource) source],
      word: word.isEmpty ? null : word,
      // ריצה שהדפוס בה שונה מהמקור: אין התאמה בין מילה למילה.
      sourceWord: hasSource && !(hit.runSource?.differs ?? false)
          ? hit.sourceWord
          : null,
    );
  }

  Future<bool> _prepareMenu(DafSelectionHost host, Offset position) async {
    final request = ++_menuRequest;
    final pointer = _hit(position);
    final target = _menuTarget(pointer);
    final revision = _sourceRevision;
    final ready = await host.prepareContextMenu(target.selection);
    if (!ready ||
        !mounted ||
        request != _menuRequest ||
        revision != _sourceRevision ||
        !identical(selection, target.selection)) {
      return false;
    }
    var sources = target.sources;
    if (widget.requireCoveredSources) {
      sources = const [];
      if (pointer != null && (pointer.$2.isOverText || pointer.$2.isMark)) {
        try {
          sources = await _selectedSources(pointer: pointer);
        } catch (_) {
          // תפריט כללי נשאר זמין גם כשאין מקור מאומת לנקודה.
        }
      }
    }
    if (!mounted ||
        request != _menuRequest ||
        revision != _sourceRevision ||
        !identical(selection, target.selection)) {
      return false;
    }
    _preparedMenuTarget = (
      selection: target.selection,
      sources: sources,
      word: target.word,
      sourceWord: sources.isEmpty ? null : target.sourceWord,
    );
    return true;
  }

  MouseCursor _cursorAt(Offset global) {
    final hit = _hit(global, unstreamed: true);
    if (hit == null || !hit.$2.isOverText) return MouseCursor.defer;
    if (_targetOf(hit.$2) != null) return SystemMouseCursors.click;
    return _isSelectable(hit) ? SystemMouseCursors.text : MouseCursor.defer;
  }

  Widget _menuArea(Widget scene) {
    final host = widget.selectionHost;
    final area = ValueListenableBuilder<MouseCursor>(
      valueListenable: _cursor,
      builder: (context, cursor, child) => MouseRegion(
        cursor: cursor,
        onHover: (e) => _cursor.value = _cursorAt(e.position),
        onExit: (_) => _cursor.value = MouseCursor.defer,
        child: child,
      ),
      child: scene,
    );
    if (host == null) return area;
    return AppContextMenuRegion(
      key: _menuRegion,
      openOnLongPress: false,
      prepareMenu: (position) => _prepareMenu(host, position),
      menuBuilder: (context, position) {
        final target = _preparedMenuTarget;
        _preparedMenuTarget = null;
        return target == null
            ? const []
            : host.contextMenu(context, position, target);
      },
      child: area,
    );
  }

  void _onTapUp(TapUpDetails details) {
    final hit = _hit(details.globalPosition);
    final page = hit == null ? null : _cache.peek(hit.$1);
    if (!selection.hasSelection &&
        hit != null &&
        hit.$2.isOverText &&
        !hit.$2.isMark &&
        // יעד קודם להערה, כמו שהוא קודם למפרשי הקטע.
        _targetOf(hit.$2) == null &&
        page != null &&
        (widget.highlights?.tapped(page.page, hit.$2) ?? false)) {
      _sourceTimer?.cancel();
      ++_sourceRevision;
      return;
    }
    if (details.kind == PointerDeviceKind.touch) {
      _begin(details.globalPosition);
      _finish();
    }
  }

  void _edgeScroll() {
    final box = _readerKey.currentContext?.findRenderObject();
    final global = _dragGlobal;
    if (!_dragging || box is! RenderBox || global == null) return;
    // הגלילה כבר נמדדת לפי הכפולה הבאה, וכל הזזה תקטע את ההיפוך אליה.
    if (_mode != DafBookLayout.single && _bookTurn.isTurning) return;
    final p = box.globalToLocal(global);
    final before = _mode == DafBookLayout.single
        ? _continuous.offset
        : _transform.value.getTranslation().y;
    final top = p.dy < 28, bottom = p.dy > _viewport.height - 28;
    if (top || bottom) _panBy(Offset(0, top ? 20 : -20));
    final after = _mode == DafBookLayout.single
        ? _continuous.offset
        : _transform.value.getTranslation().y;
    if (before != after) {
      _extend(global, moveAnchor: _movingAnchor);
      return;
    }
    if (_mode == DafBookLayout.single) return;
    final forward = p.dx < 20 || bottom;
    final backward = p.dx > _viewport.width - 20 || top;
    if ((!forward && !backward) ||
        DateTime.now().difference(_lastTurn).inMilliseconds < 900) {
      return;
    }
    final target = forward
        ? _spread.whereType<int>().last + 1
        : _spread.whereType<int>().first - 1;
    if (target < 0 || target >= _ready.pages.length) return;
    _lastTurn = DateTime.now();
    _pendingEdge = forward ? 1 : -1;
    _pendingEdgeTarget = target;
    _go(target);
  }

  double get _scale {
    final m = _transform.value.storage;
    return math.sqrt(m[0] * m[0] + m[1] * m[1]);
  }

  void _setTransform(double scale, Offset translation) {
    final g = _geometry;
    if (g == null) return;
    final t = g.constrain(translation, scale);
    final before = _transform.value;
    _transform.value = Matrix4.identity()
      ..setTranslationRaw(t.dx, _mode == DafBookLayout.single ? 0 : t.dy, 0)
      ..scaleByDouble(scale, scale, scale, 1);
    _landIfMoved(before);
  }

  /// הדף המתהפך הוא תמונה, ולכן הזזה או זום לא נראים עד שהוא נוחת.
  void _landIfMoved(Matrix4 before) {
    if (!_bookTurn.isAnimating) return;
    final a = before.storage, b = _transform.value.storage;
    // הקנה המידה נגזר משורש, ולכן ערך זהה חוזר עם הפרש עיגול.
    for (var i = 0; i < 16; i++) {
      if ((a[i] - b[i]).abs() > .001) return _bookTurn.finish();
    }
  }

  /// המקום שממנו נמדדת ההזזה של המחווה הנוכחית.
  Matrix4 _interactionFrom = Matrix4.identity();

  void _applyFit() {
    final g = _geometry;
    if (g == null) return;
    _fitPending = false;
    if (_manualZoom) {
      final t = _transform.value.getTranslation();
      final scale = _restoreScale ?? _scale;
      _restoreScale = null;
      _setTransform(scale.clamp(_minimumScale(g), maxScale), Offset(t.x, t.y));
      return;
    }
    final target = math.max(
      _minimumScale(g),
      _fitPageMode ? g.fitPage : g.fitWidth,
    );
    _setTransform(target, Offset(0, _transform.value.getTranslation().y));
  }

  void _fit(bool page) {
    _manualZoom = false;
    _restoreScale = null;
    _fitPageMode = page;
    _applyFit();
    _requestFocus();
    _scheduleZoomSave();
  }

  double _minimumScale(DafReaderGeometry g) => _mode == DafBookLayout.single
      ? math.max(
          math.min(.1, g.fitPage),
          _viewport.height / (g.scene.height * (continuousBudget - 2)),
        )
      : math.min(.1, g.fitPage);

  void _zoomBy(double factor) =>
      _zoomAt(_transform.toScene(_viewport.center(Offset.zero)), factor);

  void _zoomAt(Offset scenePoint, double factor) {
    final g = _geometry;
    if (g == null) return;
    _manualZoom = true;
    _restoreScale = null;
    _scheduleZoomSave();
    final s = _scale,
        next = (_scale * factor).clamp(_minimumScale(g), maxScale).toDouble();
    final t = _transform.value.getTranslation();
    final screen = Offset(t.x, t.y) + scenePoint * s;
    if (_mode == DafBookLayout.single && next != s) {
      _continuous.anchorResizeAt(screen.dy.clamp(0, _viewport.height));
    }
    _setTransform(next, screen - scenePoint * next);
  }

  void _panBy(Offset delta) {
    if (_mode == DafBookLayout.single) _continuous.scrollBy(-delta.dy);
    final t = _transform.value.getTranslation();
    _setTransform(_scale, Offset(t.x, t.y) + delta);
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent ||
        event.kind == PointerDeviceKind.trackpad) {
      return;
    }
    if (_mode == DafBookLayout.single &&
        !HardwareKeyboard.instance.isControlPressed) {
      return;
    }
    GestureBinding.instance.pointerSignalResolver.register(event, (e) {
      final scroll = e as PointerScrollEvent;
      if (HardwareKeyboard.instance.isControlPressed) {
        _zoomAt(
          _transform.toScene(scroll.localPosition),
          math.exp(-scroll.scrollDelta.dy / 200),
        );
      } else {
        _panBy(-scroll.scrollDelta);
      }
    });
  }

  bool get _spreadsAllowed => !WindowClass.fromWidth(_viewport.width).isCompact;

  /// נקרא בבניית הפריסה, לפני בניית העמודים, כדי שכפולה לא תצויר בחלון צר.
  void _fitModeToViewport() {
    final mode = _spreadsAllowed ? _preferredMode : DafBookLayout.single;
    if (mode == _mode) return;
    _navigationRevision++;
    _scrollTarget = null;
    _changeMode(mode);
    _continuousVisible = [_ready.index];
    _reportedPages = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusVisibleCache();
      _prepared();
      _reportCommands();
    });
  }

  void _reportCommands() {
    final g = _geometry;
    widget.commands?.report(
      layout: _mode,
      spreadsAllowed: _spreadsAllowed,
      scale: _scale,
      nextFitIsPage:
          g != null &&
          bookViewNextFitIsPage(zoom: _scale, widthZoom: g.fitWidth),
    );
  }

  void _syncViewports() {
    final g = _geometry;
    if (g == null) return;
    _reportCommands();
    if (_mode == DafBookLayout.single) {
      final x = _transform.value.getTranslation().x + g.margin * _scale;
      for (final i in _visiblePages) {
        final y =
            _continuous.pageOffset(i) + g.margin * _scale - _continuous.offset;
        _viewports.putIfAbsent(i, DafViewport.new).viewportSize = _viewport;
        _viewports[i]!.update(
          visibleRect: (Offset.zero & _viewport).shift(-Offset(x, y)),
        );
      }
      return;
    }
    final visible = MatrixUtils.inverseTransformRect(
      _transform.value,
      Offset.zero & _viewport,
    );
    final spread = _spread;
    for (var slot = 0; slot < spread.length; slot++) {
      final i = spread[slot];
      if (i == null) continue;
      final x =
          g.margin + (spread.length - 1 - slot) * (g.pageWidth + g.margin);
      _viewports.putIfAbsent(i, DafViewport.new).viewportSize = _viewport;
      _viewports[i]!.update(
        visibleRect: visible.shift(-Offset(x, g.margin)),
        scale: _scale,
      );
    }
    // Lazy page widgets may remain alive off screen; their viewports live until dispose.
  }

  @override
  Widget build(BuildContext context) =>
      BlocListener<TalmudDafBloc, TalmudDafState>(
        listener: _onState,
        child: Focus(
          focusNode: _focusNode,
          autofocus: widget.focusKey == null,
          onKeyEvent: _onKey,
          child: ColoredBox(
            color: AppSurfaces.readerBackground(context),
            child: Column(
              children: [
                if (widget.focusKey == null)
                  ListenableBuilder(
                    listenable: _transform,
                    builder: (context, _) => _toolbar(),
                  ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      if (_viewport != constraints.biggest) {
                        _viewport = constraints.biggest;
                        _fitModeToViewport();
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted) _applyFit();
                        });
                      }
                      return Stack(
                        key: _readerKey,
                        children: [
                          Positioned.fill(
                            child: DafBookTurn(
                              controller: _bookTurn,
                              spreadBounds: _bookSpreadBounds,
                              enabled: _mode != DafBookLayout.single,
                              duration: AppMotion.bookPageTurn,
                              curve: AppTokens.curveStandard,
                              paper: AppSurfaces.readerBackground(context),
                              shadow: Theme.of(context).colorScheme.shadow,
                              edge: Theme.of(context)
                                  .colorScheme
                                  .outlineVariant,
                              // הרקע בתוך התמונה של ההנפשה: משבצת ריקה (ליד
                              // העמוד הראשון) שקופה בה, והעמוד החדש נראה דרכה
                              // לפני שהדף מתהפך (#8608).
                              child: ColoredBox(
                                color: AppSurfaces.readerBackground(context),
                                child: SelectedTextDragRegion.customSelection(
                                  capture: _captureSelectedTextDrag,
                                  child: _menuArea(_buildScene()),
                                ),
                              ),
                            ),
                          ),
                          if (_mode != DafBookLayout.single)
                            ..._buildTurnButtons(context),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  Rect? _bookSpreadBounds() {
    final geometry = _geometry;
    if (geometry == null) return null;
    return MatrixUtils.transformRect(
      _transform.value,
      Rect.fromLTWH(
        geometry.margin,
        geometry.margin,
        geometry.scene.width - 2 * geometry.margin,
        geometry.pageWidth * geometry.aspect,
      ).inflate(
        _cache.style.showPageBorder
            ? DafPageView.borderPaddingFor(geometry.pageWidth)
            : 0,
      ),
    );
  }

  Widget _toolbar() {
    final compact = AppDensity.of(context).isCompact;
    String t(String hebrew) => context.settingsText(hebrew);
    ActionButtonData action(
      IconData icon,
      String tip,
      VoidCallback? callback,
      ToolbarActionId id, {
      bool selected = false,
    }) => ActionButtonData.simple(
      icon: icon,
      tooltip: tip,
      onPressed: callback == null
          ? null
          : () {
              callback();
              _requestFocus();
            },
      compact: compact,
      actionId: id,
      selected: selected,
    );
    return FloatingPanel(
      child: ResponsiveActionBar(
        alwaysInMenu: const [],
        actions: [
          buildDafLayoutAction(
            context,
            layout: _mode,
            onSelected: (layout) {
              unawaited(_setMode(layout));
              _requestFocus();
            },
            spreadsAllowed: _spreadsAllowed,
          ),
          action(
            FluentIcons.zoom_out_24_regular,
            t('הקטנה'),
            () => _zoomAt(
              _transform.toScene(_viewport.center(Offset.zero)),
              1 / 1.2,
            ),
            ToolbarActionId.zoomOut,
          ),
          action(
            FluentIcons.zoom_in_24_regular,
            t('הגדלה'),
            () =>
                _zoomAt(_transform.toScene(_viewport.center(Offset.zero)), 1.2),
            ToolbarActionId.zoomIn,
          ),
          buildBookViewFitAction(
            nextIsPage:
                _geometry != null &&
                bookViewNextFitIsPage(
                  zoom: _scale,
                  widthZoom: _geometry!.fitWidth,
                ),
            onPressed: () => _fit(
              _geometry != null &&
                  bookViewNextFitIsPage(
                    zoom: _scale,
                    widthZoom: _geometry!.fitWidth,
                  ),
            ),
            compact: compact,
            translate: context.settingsText,
          ),
          if (widget.onPrint != null)
            ActionButtonData.split(
              icon: FluentIcons.print_24_regular,
              tooltip: t(DafToolbarLabels.print),
              onPressed: () => unawaited(_requestPrint(DafPrintKind.page)),
              compact: compact,
              actionId: ToolbarActionId.print,
              menuItems: [
                for (final kind in DafPrintKind.values)
                  action(
                    DafToolbarLabels.printIcon(kind),
                    t(DafToolbarLabels.printKind(kind)),
                    () => unawaited(_requestPrint(kind)),
                    ToolbarActionId.print,
                  ),
              ],
            ),
          if (selection.hasSelection)
            action(
              FluentIcons.copy_24_regular,
              t(DafToolbarLabels.copy),
              () => unawaited(_copy()),
              ToolbarActionId.copy,
            ),
        ],
      ),
    );
  }

  Widget _buildScene() => ListenableBuilder(
    listenable: Listenable.merge([_cache, _transform]),
    builder: (context, _) {
      final g = _geometry;
      if (g == null) {
        final error = _cache.errors[_ready.index];
        return error == null
            ? const _DelayedLoading()
            : OtzariaErrorState(title: 'טעינת הדף נכשלה', details: error);
      }
      _syncViewports();
      if (_mode == DafBookLayout.single) return _buildContinuous(g);
      final spread = _spread;
      final scene = SizedBox(
        width: g.scene.width,
        height: g.scene.height,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: g.margin),
            for (var slot = 0; slot < spread.length; slot++) ...[
              SizedBox(
                width: g.pageWidth,
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: g.margin),
                  child: _pageSlot(spread[slot], g),
                ),
              ),
              SizedBox(width: g.margin),
            ],
          ],
        ),
      );
      return CtrlWheelZoomOptOut(
        child: Listener(
          onPointerDown: _pointerDown,
          onPointerMove: _pointerMove,
          onPointerUp: _pointerEnd,
          onPointerCancel: _pointerEnd,
          onPointerSignal: _onPointerSignal,
          child: GestureDetector(
            onTapUp: _onTapUp,
            onSecondaryTapUp: widget.selectionHost == null
                ? (d) => _showCopyMenu(d.globalPosition)
                : null,
            onLongPressStart: (d) => _begin(d.globalPosition, clicks: 2),
            onLongPressMoveUpdate: (d) => _extend(d.globalPosition),
            onLongPressEnd: (_) => _finish(),
            child: InteractiveViewer(
              transformationController: _transform,
              constrained: false,
              minScale: _minimumScale(g),
              maxScale: maxScale,
              panEnabled: !_dragging && _pressOnSelection == null,
              scaleEnabled: !_dragging && _pressOnSelection == null,
              scaleFactor: double.maxFinite,
              onInteractionStart: (_) => _interactionFrom = _transform.value,
              onInteractionUpdate: (d) {
                _landIfMoved(_interactionFrom);
                if (d.scale == 1) return;
                _manualZoom = true;
                _scheduleZoomSave();
              },
              onInteractionEnd: (d) {
                if (_dragging ||
                    _pressOnSelection != null ||
                    d.pointerCount > 1 ||
                    _scale > 1.01) {
                  return;
                }
                final v = d.velocity.pixelsPerSecond;
                if (v.dx.abs() <= v.dy.abs()) return;
                if (shouldCommitPageTurn(velocity: v.dx, progress: 0)) {
                  _next();
                } else if (shouldCommitPageTurn(velocity: -v.dx, progress: 0)) {
                  _previous();
                }
              },
              child: scene,
            ),
          ),
        ),
      );
    },
  );

  double _continuousExtent(DafReaderGeometry g, int page) =>
      (g.pageWidth * (_pageAspects[page] ?? _continuousBaseAspect ?? g.aspect) +
          2 * g.margin) *
      _scale;

  List<double> _continuousExtents(DafReaderGeometry g) => [
    for (var i = 0; i < _ready.pages.length; i++) _continuousExtent(g, i),
  ];

  Widget _buildContinuous(DafReaderGeometry g) => CtrlWheelZoomOptOut(
    child: CtrlWheelZoom(
      onZoom: (zoomIn) => _zoomBy(zoomIn ? 1.2 : 1 / 1.2),
      child: Listener(
        onPointerDown: _pointerDown,
        onPointerMove: _pointerMove,
        onPointerUp: _pointerEnd,
        onPointerCancel: _pointerEnd,
        onPointerSignal: _onPointerSignal,
        child: GestureDetector(
          onTapUp: _onTapUp,
          onSecondaryTapUp: widget.selectionHost == null
              ? (d) => _showCopyMenu(d.globalPosition)
              : null,
          onLongPressStart: (d) => _begin(d.globalPosition, clicks: 2),
          onLongPressMoveUpdate: (d) => _extend(d.globalPosition),
          onLongPressEnd: (_) => _finish(),
          onHorizontalDragUpdate: (d) {
            if (!_dragging &&
                _pressOnSelection == null &&
                !_continuous.isPinching) {
              _panBy(Offset(d.delta.dx, 0));
            }
          },
          child: DafContinuousView(
            controller: _continuous,
            pageCount: _ready.pages.length,
            initialPage: _ready.index,
            pageExtent: g.scene.height * _scale,
            pageExtents: _continuousExtents(g),
            onPinchUpdate: (point, factor) {
              if (!_dragging) _zoomAt(_transform.toScene(point), factor);
            },
            onPageChanged: (index) => _go(index, fromScroll: true),
            onVisiblePagesChanged: (indices) {
              if (!mounted || listEquals(indices, _continuousVisible)) return;
              if (indices.length > continuousBudget) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) _applyFit();
                });
                return;
              }
              _continuousVisible = indices;
              _focusVisibleCache();
              _syncViewports();
              _prepared();
            },
            pageBuilder: (context, index) => Transform.translate(
              offset: Offset(_transform.value.getTranslation().x, 0),
              child: OverflowBox(
                // ui-lint: allow UIL-021 — מערכת הציור משתמשת בקואורדינטות דף פיזיות משמאל לימין, גם בממשק RTL
                alignment: Alignment.topLeft,
                minWidth: g.scene.width * _scale,
                maxWidth: g.scene.width * _scale,
                child: SizedBox(
                  width: g.scene.width * _scale,
                  height: _continuousExtent(g, index),
                  child: Padding(
                    padding: EdgeInsets.all(g.margin * _scale),
                    child: _pageSlot(index, g, displayScale: _scale),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _pageSlot(int? i, DafReaderGeometry g, {double displayScale = 1}) {
    if (i == null) {
      return SizedBox(height: g.pageWidth * g.aspect * displayScale);
    }
    final page = _cache.peek(i);
    if (page == null) {
      final error = _cache.errors[i];
      return SizedBox(
        height: g.pageWidth * g.aspect * displayScale,
        child: error == null
            ? const _DelayedLoading()
            : OtzariaErrorState(title: 'טעינת הדף נכשלה', details: error),
      );
    }
    selection.register(i, page.page);
    final key = _pageKeys.putIfAbsent(i, GlobalKey.new);
    return SizedBox(
      key: key,
      height: g.pageWidth * page.page.aspect * displayScale,
      child: DafSelectablePage(
        page: page,
        index: i,
        semanticsLabel: _pageLabel(_ready.pages[i]),
        selection: selection,
        decorations: widget.highlights?.decorationsFor(page.page) ?? const [],
        viewport: _viewports[i],
        screenScale: _mode == DafBookLayout.single ? 1 : _scale,
        onHandleDrag: (point, anchor) {
          if (!_dragging) {
            _dragging = true;
            _edgeTimer?.cancel();
            _edgeTimer = Timer.periodic(
              const Duration(milliseconds: 100),
              (_) => _edgeScroll(),
            );
            setState(() {});
          }
          _extend(point, moveAnchor: anchor);
        },
        onHandleEnd: _finish,
      ),
    );
  }

  String _pageLabel(DafPageRef ref) {
    final volume = fixedPageEditionOf(ref.tract).volume;
    final mapped = widget.pageLabel?.call(ref);
    if (mapped != null) return '$volume, $mapped';
    final position = TalmudDafPosition.fromStem(ref.page);
    if (position == null) return '$volume ${ref.page}';
    final amud = position.isAmudBet ? 'ב' : 'א';
    return '$volume, דף ${toHebrewNumeral(position.daf)} עמוד $amud';
  }

  List<Widget> _buildTurnButtons(BuildContext context) {
    final size = (_viewport.shortestSide * .1).clamp(
      AppTokens.iconXL,
      AppTokens.iconXL * 1.5,
    );
    Widget edge(_Edge side, VoidCallback? callback, IconData icon, String tip) {
      final visible =
          !_dragging &&
          (Platform.isAndroid || Platform.isIOS || _hoveredEdge == side);
      return PositionedDirectional(
        top: 0,
        bottom: 0,
        start: side == _Edge.right ? 0 : null,
        end: side == _Edge.left ? 0 : null,
        width: size + AppTokens.spaceMD * 2,
        child: MouseRegion(
          opaque: false,
          onEnter: (_) => setState(() => _hoveredEdge = side),
          onExit: (_) => setState(() => _hoveredEdge = null),
          child: Center(
            child: IgnorePointer(
              ignoring: !visible,
              child: AnimatedOpacity(
                opacity: visible ? 1 : 0,
                duration: AppMotion.duration(context, AppTokens.animFast),
                child: BookViewTurnButton(
                  icon: icon,
                  tooltip: tip,
                  size: size,
                  onPressed: callback == null
                      ? () {}
                      : () {
                          callback();
                          _requestFocus();
                        },
                ),
              ),
            ),
          ),
        ),
      );
    }

    return [
      if (_spread.whereType<int>().first > 0)
        edge(
          _Edge.right,
          _previous,
          FluentIcons.chevron_left_24_regular,
          'הפוך דף אחורה',
        ),
      if (_spread.whereType<int>().last < _ready.pages.length - 1)
        edge(
          _Edge.left,
          _next,
          FluentIcons.chevron_right_24_regular,
          'הפוך דף קדימה',
        ),
    ];
  }
}

/// צד הלחצן במסך: ימין אחורה, שמאל קדימה, כמו בספר עברי וב-PDF.
enum _Edge { right, left }

/// מחוון טעינה שמופיע רק אם העמוד לא הוכן תוך זמן קצר, כדי שעמוד שמוכן
/// כעבור עשרות מילישניות יופיע בלי הבהוב של ספינר.
class _DelayedLoading extends StatefulWidget {
  const _DelayedLoading();

  @override
  State<_DelayedLoading> createState() => _DelayedLoadingState();
}

class _DelayedLoadingState extends State<_DelayedLoading> {
  Timer? _timer;
  bool _show = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(AppTokens.animNormal, () => setState(() => _show = true));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _show ? const LoadingIndicator() : const SizedBox.expand();
}
