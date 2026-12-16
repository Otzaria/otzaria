import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/models/books.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import 'package:otzaria/divine_names/repository/divine_names_repository.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';

import '../repository/daf_divine_names.dart';
import '../repository/daf_source_coverage.dart';
import '../repository/fixed_page_layout_export.dart';
import '../repository/talmud_daf_repository.dart';
import '../utils/daf_page_text_profile.dart';
import '../utils/talmud_daf_locator.dart';
import 'daf_reader_actions.dart';
import 'daf_reader_geometry.dart';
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
    this.displayProfile,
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
  final TextDisplayProfile? Function()? displayProfile;

  /// הכרך שהקורא איתר ב-[repository], עם הגופנים של הקורא עצמו.
  factory FixedPageVolume.ofRepository(
    TalmudDafRepository repository,
    TalmudDafLocation location, {
    required TextBook book,
    required BookProtection Function() baseProtection,
    required TextDisplayProfile? Function() displayProfile,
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
      displayProfile: displayProfile,
      labelOf: map.labelForStem,
      editionName: repository.editionTitle(tract),
      style: () async {
        final fonts = await loadTalmudDafFontsFor(repository, tract);
        return DafStyle(fonts: fonts.fonts, faces: fonts.faces);
      },
    );
  }
}

/// מה שתוסף רואה מקורא צורת הדף: הכרך, העמודים הגלויים והפריסות.
/// שייך ל-[DafReaderCommands], וממנה הלשונית והניווט.
class FixedPageReaderSession {
  FixedPageReaderSession(this._commands);

  final DafReaderCommands _commands;

  /// מאזין יחיד לכל הלשוניות; שכבת התוספים מפיצה ממנו אירוע.
  static void Function(FixedPageReaderSession session, String reason)?
  onChanged;

  FixedPageVolume? _volume;
  FixedPageEdition? _edition;
  int _current = -1;
  List<int> _visible = const [];
  ValueChanged<String>? _goTo;
  bool _disposed = false;

  Object? get tab => _commands.tab;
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

  /// כרך חדש: מנקה את הפריסות השמורות ומדווח על המהדורה.
  void attachVolume(
    FixedPageVolume volume, {
    required ValueChanged<String> goTo,
  }) {
    final changed = _volume?.tract != volume.tract;
    if (!identical(_volume, volume)) _layouts.clear();
    _volume = volume;
    _goTo = goTo;
    if (!changed) return;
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
    onChanged?.call(this, first ? 'edition' : 'pages');
  }

  void goTo(String stem) => _goTo?.call(stem);
  bool step(int direction) {
    final volume = _volume!;
    final count = volume.pages.length;
    final spread = dafSpread(
      _current,
      count,
      _commands.layout,
      firstSide: volume.source.firstSideOf(volume.tract),
    ).whereType<int>();
    if (direction == 1) {
      if (spread.last == count - 1) return false;
      _commands.nextPage();
    } else {
      if (spread.first == 0) return false;
      _commands.previousPage();
    }
    return true;
  }

  static const _maxLayouts = 2;
  final _layouts = <String, Future<FixedPageLayoutGeometry>>{};
  Future<void> _building = Future.value();
  int _pendingBuilds = 0;
  TextDisplayProfile? _cachedProfile;
  int? _cachedNamesGeneration;

  /// פריסת עמוד [index], עם הטקסט שמותר למסור לפי הגנת המקורות.
  Future<Map<String, dynamic>> layout(
    int index, {
    FixedPageLayoutBoxes boxes = FixedPageLayoutBoxes.words,
  }) async {
    final volume = _volume;
    if (volume == null) throw StateError('Fixed page is not ready');
    final ref = volume.pages[index];
    final profile = volume.displayProfile?.call();
    int? namesGeneration() => (profile?.substituteDivineNames ?? false)
        ? DivineNamesRepository.instance.generation.value
        : null;
    final generation = namesGeneration();
    if (!sameDafText(profile, _cachedProfile) ||
        generation != _cachedNamesGeneration) {
      _layouts.clear();
      _cachedProfile = profile;
      _cachedNamesGeneration = generation;
    }
    var pending = _layouts.remove(ref.page);
    if (pending == null) {
      if (_pendingBuilds >= _maxLayouts) {
        throw StateError('Fixed page layout queue is full');
      }
      pending = _buildGeometry(volume, ref, profile);
    }
    _layouts[ref.page] = pending;
    while (_layouts.length > _maxLayouts) {
      _layouts.remove(_layouts.keys.first);
    }
    final FixedPageLayoutGeometry geometry;
    try {
      geometry = await pending;
    } catch (_) {
      if (identical(_layouts[ref.page], pending)) _layouts.remove(ref.page);
      rethrow;
    }
    _assertCurrent(volume);
    final release = await fixedPageTextRelease(
      geometry.page,
      coverage: volume.coverage,
      baseProtection: volume.baseProtection(),
      selectedBook: volume.selectedBook,
      resolve: volume.resolveSource,
    );
    _assertCurrent(volume);
    if (!sameDafText(profile, volume.displayProfile?.call()) ||
        generation != namesGeneration()) {
      throw StateError('Fixed page text profile changed');
    }
    return geometry.withText(release, boxes: boxes);
  }

  void _assertCurrent(FixedPageVolume volume) {
    if (_disposed || !identical(_volume, volume)) {
      throw StateError('Fixed page changed');
    }
  }

  /// עמוד אחד בכל פעם, מחוץ לפריים; העמוד המוכן משוחרר מיד אחרי הייצוא.
  Future<FixedPageLayoutGeometry> _buildGeometry(
    FixedPageVolume volume,
    DafPageRef ref,
    TextDisplayProfile? profile,
  ) async {
    _pendingBuilds++;
    final previous = _building;
    final done = Completer<void>();
    _building = done.future;
    try {
      await previous;
      _assertCurrent(volume);
      final page = await volume.source.load(ref);
      _assertCurrent(volume);
      final shown = profile == null
          ? page
          : await prepareDafPageText(
              page,
              profile,
              names: DafDivineNamesRepository.instance,
            );
      final style = await volume.style();
      // עדיפות idle מורעבת כל עוד יש אנימציה. חריגה בתוך המשימה לא מגיעה
      // ל-Future שלה, ולכן התוצאה עוברת ב-Completer.
      final out = Completer<FixedPageLayoutGeometry>();
      unawaited(
        SchedulerBinding.instance.scheduleTask(() {
          try {
            _assertCurrent(volume);
            final prepared = DafPreparedPage.prepare(shown, style: style);
            try {
              out.complete(
                FixedPageLayoutGeometry(page, shown, prepared.exportLayout()),
              );
            } finally {
              prepared.dispose();
            }
          } catch (error, stack) {
            out.completeError(error, stack);
          }
        }, Priority.animation),
      );
      return await out.future;
    } finally {
      _pendingBuilds--;
      done.complete();
    }
  }

  void dispose() {
    if (_disposed) return;
    if (isReady) onChanged?.call(this, 'closed');
    _disposed = true;
    _layouts.clear();
    _goTo = null;
  }
}
