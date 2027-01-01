import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import 'daf_reader_geometry.dart';
import 'fixed_page_session.dart';
import 'talmud_daf_ref.dart';

enum DafPrintKind { page, spread, range }

class DafPrintJob {
  const DafPrintJob({
    required this.pages,
    required this.current,
    required this.spread,
    required this.style,
    required this.layout,
    required this.kind,
    this.lines,
  });
  final List<DafPageRef> pages;
  final int current;
  final List<int?> spread;
  final DafStyle style;
  final DafBookLayout layout;
  final DafPrintKind kind;

  /// שורות הספר [start, end) שהעמודים שלהן יודפסו, בלי לשאול על הטווח.
  final (int, int?)? lines;
}

/// פקודות הקורא הפעיל, לשימוש בסרגל ובקיצורי המקלדת של הלשונית.
class DafReaderCommands extends ChangeNotifier {
  static final ValueNotifier<int> registry = ValueNotifier(0);
  static final Map<Object, DafReaderCommands> _readers = Map.identity();
  static bool _registryPending = false;

  static DafReaderCommands? forTab(Object tab) => _readers[tab];

  /// מה שתוסף רואה מהקורא הזה.
  late final fixedPage = FixedPageReaderSession(this);

  static void _registryChanged() {
    if (_registryPending) return;
    _registryPending = true;
    scheduleMicrotask(() {
      _registryPending = false;
      registry.value++;
    });
  }

  Object? _tab;
  Object? get tab => _tab;
  bool _disposed = false, _reportPending = false;
  Future<bool> Function(DafPrintKind, [(int, int?)?])? _print;
  VoidCallback? _zoomIn, _zoomOut, _fitWidth, _fitHeight;
  ValueChanged<DafBookLayout>? _setLayout;
  DafBookLayout _layout = DafBookLayout.single;
  double _scale = 1;
  bool _nextFitIsPage = false, _spreadsAllowed = true;
  VoidCallback? _first, _previous, _next, _last;
  ValueChanged<int>? _step;
  bool Function(TalmudDafRef)? _reportCurrentPage;
  int? _sidebarTab;
  int? get sidebarTab => _sidebarTab;

  /// שורות הספר של העמוד הנוכחי, ממוינות.
  List<int> pageLines = const [];
  void attachNavigation({
    required VoidCallback first,
    required VoidCallback previous,
    required VoidCallback next,
    required VoidCallback last,
    ValueChanged<int>? step,
    bool Function(TalmudDafRef)? reportCurrentPage,
    bool hasDafPages = true,
  }) {
    _first = first;
    _previous = previous;
    _next = next;
    _last = last;
    _step = step;
    _reportCurrentPage = reportCurrentPage;
    if (_hasDafPages == hasDafPages) return;
    _hasDafPages = hasDafPages;
    _registryChanged();
  }

  void detachNavigation() {
    _first = null;
    _previous = null;
    _next = null;
    _last = null;
    _step = null;
    _reportCurrentPage = null;
  }

  void firstPage() => _first?.call();
  void previousPage() => _previous?.call();
  void nextPage() => _next?.call();
  void lastPage() => _last?.call();

  bool reportCurrentPage(TalmudDafRef page) =>
      _reportCurrentPage?.call(page) ?? false;

  bool _hasDafPages = true;

  /// האם במהדורה יש עמודי דף (`ב-א`). בלעדיהם [nextDaf] עובר עמוד, או כפולה
  /// בתצוגת ספר, כמו [nextPage], וכך גם שם הכפתור (#8632).
  bool get hasDafPages => _hasDafPages;

  /// דף שלם: שני עמודים.
  void previousDaf() => _step?.call(-2);
  void nextDaf() => _step?.call(2);
  void reportSidebar(int? tab) {
    if (_sidebarTab == tab) return;
    _sidebarTab = tab;
    _scheduleReport();
  }

  bool _visibleNikud = false;

  /// האם היה ניקוד או טעמים בעמוד גלוי; נשאר כך, כדי שהסרגל לא יקפוץ בדפדוף.
  bool get visibleNikud => _visibleNikud;

  void reportVisibleNikud(bool found) {
    if (!found || _visibleNikud) return;
    _visibleNikud = true;
    _scheduleReport();
  }

  bool get ready => _setLayout != null;
  DafBookLayout get layout => _layout;
  double get scale => _scale;
  bool get nextFitIsPage => _nextFitIsPage;

  /// בחלון צר הכפולות אינן זמינות, והקורא מציג גלילה רציפה.
  bool get spreadsAllowed => _spreadsAllowed;

  void register(Object tab) {
    unregister();
    _tab = tab;
    _readers[tab] = this;
    _registryChanged();
  }

  void unregister() {
    final tab = _tab;
    if (tab != null && identical(_readers[tab], this)) {
      _readers.remove(tab);
      _registryChanged();
    }
    _tab = null;
  }

  void attach(Future<bool> Function(DafPrintKind, [(int, int?)?]) action) =>
      _print = action;

  DafSelectionController? _selection;
  Future<bool> Function()? _printSelection;

  /// הבחירה בקורא הפעיל, לפעולות הלשונית (הדפסה, קיצורי העתקה).
  DafSelectionController? get selection => _selection;

  void attachSelection(DafSelectionController selection) =>
      _selection = selection;

  void detachSelection(DafSelectionController selection) {
    if (identical(_selection, selection)) _selection = null;
  }

  /// מעדכן מיד את הלשונית בבחירה שעוד ממתינה לדיווח, לפני קיצור גלובלי.
  Future<bool> Function()? flushSelection;

  /// המקורות המאומתים של הבחירה, או של הנקודה שנלחצה כשאין בחירה.
  Future<List<DafTextSource>> Function()? verifiedSources;

  void attachSelectionPrint(Future<bool> Function() action) =>
      _printSelection = action;

  void detachSelectionPrint(Future<bool> Function() action) {
    if (_printSelection == action) _printSelection = null;
  }

  /// מדפיס את הטקסט המסומן; false כשאין בחירה להדפסה.
  Future<bool> printSelection() async =>
      _selection?.hasSelection == true &&
      await (_printSelection?.call() ?? Future.value(false));

  void detach(Future<bool> Function(DafPrintKind, [(int, int?)?]) action) {
    if (_print == action) _print = null;
  }

  void attachViewport({
    required VoidCallback zoomIn,
    required VoidCallback zoomOut,
    required VoidCallback fitWidth,
    required VoidCallback fitHeight,
    required ValueChanged<DafBookLayout> setLayout,
  }) {
    _zoomIn = zoomIn;
    _zoomOut = zoomOut;
    _fitWidth = fitWidth;
    _fitHeight = fitHeight;
    _setLayout = setLayout;
    _registryChanged();
  }

  void detachViewport() {
    _zoomIn = _zoomOut = _fitWidth = _fitHeight = null;
    _setLayout = null;
    _registryChanged();
  }

  void report({
    required DafBookLayout layout,
    required double scale,
    bool? nextFitIsPage,
    bool? spreadsAllowed,
  }) {
    final nextFit = nextFitIsPage ?? _nextFitIsPage;
    final spreads = spreadsAllowed ?? _spreadsAllowed;
    // קנה המידה משתנה בכל צעד זום, ואף לחצן בסרגל אינו תלוי בו.
    _scale = scale;
    if (_layout == layout &&
        _nextFitIsPage == nextFit &&
        _spreadsAllowed == spreads) {
      return;
    }
    _nextFitIsPage = nextFit;
    _spreadsAllowed = spreads;
    _layout = layout;
    _scheduleReport();
  }

  void _scheduleReport() {
    if (_reportPending) return;
    _reportPending = true;
    scheduleMicrotask(() {
      _reportPending = false;
      if (!_disposed) notifyListeners();
    });
  }

  void zoomIn() => _zoomIn?.call();
  void zoomOut() => _zoomOut?.call();
  void toggleFit() => _nextFitIsPage ? fitHeight() : fitWidth();
  void fitWidth() => _fitWidth?.call();
  void fitHeight() => _fitHeight?.call();
  void setLayout(DafBookLayout layout) => _setLayout?.call(layout);

  /// הדפסת הבחירה, ובהיעדרה העמוד הנוכחי.
  Future<void> printCurrent() async {
    if (!await printSelection() && _print != null) await print();
  }

  Future<void> print([DafPrintKind kind = DafPrintKind.page]) async {
    final action = _print;
    if (action == null) throw StateError('Reader is not ready');
    await action(kind);
  }

  /// מדפיס את עמודי שורות הספר [start, end) (end חסר: עמוד השורה start).
  /// זורק [RangeError] כש-start מחוץ לספר.
  Future<bool> printLines(int start, int? end) async {
    final action = _print;
    if (action == null) throw StateError('Reader is not ready');
    return action(DafPrintKind.range, (start, end));
  }

  @override
  void dispose() {
    _disposed = true;
    fixedPage.dispose();
    unregister();
    super.dispose();
  }
}
