import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/models/books.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../repository/daf_source_coverage.dart';
import '../repository/fixed_page_layout_export.dart';
import '../repository/talmud_daf_repository.dart';
import '../utils/talmud_daf_locator.dart';
import 'talmud_daf_ref.dart';

/// עמוד ברשימת העמודים של הכרך הפתוח.
typedef FixedPageEntry = ({int index, String stem, String label});

/// מהדורת הכרך הפתוח.
typedef FixedPageEdition = ({String? id, String? name, String volume});

/// מקורות העמודים וההגנה של כרך אחד בצורת הדף, כפי שהקורא פתח אותו.
class FixedPageVolume {
  const FixedPageVolume({
    required this.tract,
    required this.pages,
    required this.source,
    required this.labelOf,
    required this.style,
    required this.baseProtection,
    this.coverage,
    this.selectedBook,
    this.editionName,
    this.resolveSource,
  });

  final String tract;
  final List<DafPageRef> pages;
  final TalmudDafPageSource source;
  final DafSourceCoverage? coverage;
  final String Function(String stem) labelOf;
  final Future<DafStyle> Function() style;

  /// ההגנה של הספר הפתוח בקורא, ברגע הבקשה.
  final BookProtection Function() baseProtection;
  final TextBook? selectedBook;
  final String? editionName;
  final DafSourceProtectionResolver? resolveSource;

  /// הכרך שהקורא איתר ב-[repository], עם הגופנים של הקורא עצמו.
  factory FixedPageVolume.ofRepository(
    TalmudDafRepository repository,
    TalmudDafLocation location, {
    required TextBook book,
    required BookProtection Function() baseProtection,
  }) {
    final map = location.map;
    final tract = location.tract;
    return FixedPageVolume(
      tract: tract,
      pages: repository.pages(tract),
      source: repository,
      coverage: repository.coverage,
      selectedBook: book,
      baseProtection: baseProtection,
      labelOf: map.labelForStem,
      editionName: repository.editionTitle(tract),
      style: () async {
        final fonts = await loadTalmudDafFontsFor(repository, tract);
        return DafStyle(fonts: fonts.fonts, faces: fonts.faces);
      },
    );
  }
}

/// מה שתוסף רואה מקורא צורת הדף בלשונית אחת: הכרך, העמודים הגלויים והניווט.
/// נרשם לפי הלשונית כל עוד התצוגה פתוחה, ומשוחרר בסגירתה.
class FixedPageReaderSession extends ChangeNotifier {
  FixedPageReaderSession(this.tab);

  final Object tab;

  static final Map<Object, FixedPageReaderSession> _sessions = Map.identity();

  /// הקורא הפעיל של [tab], אם התצוגה פתוחה בו.
  static FixedPageReaderSession? forTab(Object? tab) =>
      tab == null ? null : _sessions[tab];

  /// מאזין יחיד לכל הלשוניות; שכבת התוספים מפיצה ממנו אירוע.
  static void Function(FixedPageReaderSession session, String reason)?
  onChanged;

  FixedPageVolume? _volume;
  FixedPageEdition? _edition;
  int _current = -1;
  List<int> _visible = const [];
  ValueChanged<String>? _goTo;
  VoidCallback? _next, _previous;
  bool _disposed = false;

  bool get isReady => _volume != null && _current >= 0;
  FixedPageVolume? get volume => _volume;
  FixedPageEdition? get edition => _edition;
  int get currentIndex => _current;
  List<int> get visibleIndices => _visible;

  FixedPageEntry entry(int index) {
    final stem = _volume!.pages[index].page;
    return (index: index, stem: stem, label: _volume!.labelOf(stem));
  }

  int indexOfStem(String stem) =>
      _volume?.pages.indexWhere((p) => p.page == stem) ?? -1;

  void register() {
    _sessions[tab] = this;
  }

  /// כרך חדש: מנקה את הפריסות השמורות ומדווח על המהדורה.
  void attachVolume(
    FixedPageVolume volume, {
    required ValueChanged<String> goTo,
    required VoidCallback next,
    required VoidCallback previous,
  }) {
    final changed = _volume?.tract != volume.tract;
    _volume = volume;
    _goTo = goTo;
    _next = next;
    _previous = previous;
    if (!changed) return;
    _clearLayouts();
    _current = -1;
    _visible = const [];
    final parsed = fixedPageEditionOf(volume.tract);
    _edition = (
      id: parsed.editionId,
      name: volume.editionName,
      volume: parsed.volume,
    );
  }

  /// העמודים שעל המסך, בכל דפדוף.
  void reportVisible(TalmudDafRef current, List<TalmudDafRef> refs) {
    final volume = _volume;
    if (volume == null || current.tract != volume.tract) return;
    final index = indexOfStem(current.stem);
    if (index < 0) return;
    final visible = [
      for (final r in refs)
        if (r.tract == volume.tract) indexOfStem(r.stem),
    ].where((i) => i >= 0).toList();
    final first = _current < 0;
    if (index == _current && listEquals(visible, _visible)) return;
    _current = index;
    _visible = List.unmodifiable(visible);
    _changed(first ? 'edition' : 'pages');
  }

  void goTo(String stem) => _goTo?.call(stem);
  void next() => _next?.call();
  void previous() => _previous?.call();

  void _changed(String reason) {
    if (_disposed || !isReady) return;
    notifyListeners();
    onChanged?.call(this, reason);
  }

  // ---- פריסה ----

  static const _maxLayouts = 2;
  final _layouts =
      <
        (String, String, FixedPageLayoutBoxes),
        Future<FixedPageLayoutGeometry>
      >{};

  void _clearLayouts() => _layouts.clear();

  /// פריסת עמוד [index], עם הטקסט שמותר למסור לפי הגנת המקורות.
  Future<Map<String, dynamic>> layout(
    int index, {
    FixedPageLayoutBoxes boxes = FixedPageLayoutBoxes.words,
  }) async {
    final volume = _volume;
    if (volume == null) throw StateError('Fixed page is not ready');
    final ref = volume.pages[index];
    final key = (volume.tract, ref.page, boxes);
    final pending = _layouts.remove(key) ?? _buildGeometry(volume, ref, boxes);
    _layouts[key] = pending;
    while (_layouts.length > _maxLayouts) {
      _layouts.remove(_layouts.keys.first);
    }
    final FixedPageLayoutGeometry geometry;
    try {
      geometry = await pending;
    } catch (_) {
      if (identical(_layouts[key], pending)) _layouts.remove(key);
      rethrow;
    }
    final release = await fixedPageTextRelease(
      geometry.page,
      coverage: volume.coverage,
      baseProtection: volume.baseProtection(),
      selectedBook: volume.selectedBook,
      resolve: volume.resolveSource,
    );
    if (_disposed || !identical(_volume, volume)) {
      throw StateError('Fixed page changed');
    }
    return geometry.withText(release);
  }

  static Future<FixedPageLayoutGeometry> _buildGeometry(
    FixedPageVolume volume,
    DafPageRef ref,
    FixedPageLayoutBoxes boxes,
  ) async {
    final page = await volume.source.load(ref);
    final style = await volume.style();
    // מחוץ לפריים: משימה בעדיפות סרק, והעמוד המוכן משוחרר מיד אחרי הייצוא.
    return SchedulerBinding.instance.scheduleTask(() {
      final prepared = DafPreparedPage.prepare(page, style: style);
      try {
        return FixedPageLayoutGeometry(page, prepared.exportLayout(), boxes);
      } finally {
        prepared.dispose();
      }
    }, Priority.idle);
  }

  @override
  void dispose() {
    final wasReady = isReady;
    if (wasReady) onChanged?.call(this, 'closed');
    _disposed = true;
    if (identical(_sessions[tab], this)) _sessions.remove(tab);
    _clearLayouts();
    _goTo = _next = _previous = null;
    super.dispose();
  }
}
