import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'daf_source_coverage.dart';
import 'integrated_page_database.dart';
import 'talmud_daf_fonts.dart';
import '../models/daf_reader_geometry.dart';
import '../models/fixed_page_presentation.dart';
import '../utils/fixed_page_source_index.dart';

import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/utils/file/native_sha256.dart';

import 'package:flutter/foundation.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

/// שם קובץ המסד של צורת הדף.
const String kTalmudDafDbFileName = 'tzurat_hadaf.db';

/// אין קובץ מסד בנתיב שהתבקש.
class TalmudDafMissingDataException implements Exception {
  const TalmudDafMissingDataException(this.path);

  final String path;

  @override
  String toString() => 'TalmudDafMissingDataException: $path';
}

/// הקובץ קיים אבל אינו מסד צורת הדף בגרסה שהחבילה קוראת.
class TalmudDafInvalidDataException implements Exception {
  const TalmudDafInvalidDataException(this.reason);

  final String reason;

  @override
  String toString() => 'TalmudDafInvalidDataException: $reason';
}

/// מקור העמודים שהתצוגה צריכה; [TalmudDafRepository] בפועל, וזיוף בבדיקות.
abstract interface class TalmudDafPageSource {
  List<DafTract> get tracts;

  /// עמודי [tract] בסדר; רשימה ריקה למסכת שאינה במסד.
  List<DafPageRef> pages(String tract);

  /// טוען ומפענח עמוד. קריאת ה-JSON נעשית מחוץ ל-UI isolate.
  Future<DafPage> load(DafPageRef ref);
}

/// מקפיא את הפניות העמודים לפני המתנה, כדי שניווט לכרך אחר לא ישנה את הפלט.
DafPageLoader fixedPageSnapshotLoader(
  TalmudDafPageSource source,
  List<DafPageRef> pages,
) {
  final snapshot = List<DafPageRef>.unmodifiable(pages);
  return (index) => source.load(snapshot[index]);
}

/// מיפוי מקורות מאושר נוסף לממשק העמודים; מקורות בדיקה ישנים אינם נדרשים לו.
abstract interface class DafSourceIndexedPages {
  DafSourceCoverage? get coverage;
  FixedPageSourceIndex? get sourceIndex;
}

/// נתוני התצוגה של המהדורות; מקור שאינו נושא אותם מוצג לפי ברירת המחדל.
abstract interface class DafPresentedPages {
  FixedPagePresentation presentation(String tract);
}

extension DafPagePresentation on TalmudDafPageSource {
  DafFirstSide firstSideOf(String tract) => switch (this) {
    final DafPresentedPages source => source.presentation(tract).firstSide,
    _ => DafFirstSide.left,
  };
}

typedef _DafIndex = ({
  List<DafTract> tracts,
  Map<String, List<DafPageRef>> pages,
  DafSourceCoverage? coverage,
  FixedPageSourceIndex? sourceIndex,
});

/// קורא מהדורות משולבות ב־seforim.db או מסד עמודים עצמאי.
/// acquire/release משתפים קורא; קריאת הספרייה אינה מחזיקה חיבור מתמשך.
class TalmudDafRepository
    implements TalmudDafPageSource, DafSourceIndexedPages, DafPresentedPages {
  TalmudDafRepository._(this.path, this._db, _DafIndex index, {this.integrated})
    : tracts = index.tracts,
      _pages = index.pages,
      coverage = index.coverage,
      sourceIndex = index.sourceIndex;

  final String path;
  final DafDatabase? _db;
  final IntegratedPageIndex? integrated;
  static int _libraryEpoch = 0;
  static bool _libraryWriting = false;
  static int _temporaryHolds = 0;
  static bool get libraryWriting => _libraryWriting || _temporaryHolds > 0;
  @override
  final DafSourceCoverage? coverage;
  @override
  final FixedPageSourceIndex? sourceIndex;
  @override
  final List<DafTract> tracts;
  final Map<String, List<DafPageRef>> _pages;
  int _users = 0;
  bool _closed = false;
  static final _pendingIntegratedLoads = <Future<Object>>{};

  @visibleForTesting
  static Map<String, DafSourceCoverage>? debugApprovedCoverage;
  static Map<String, DafSourceCoverage> get trustedCoverage => kDebugMode
      ? debugApprovedCoverage ?? approvedDafCoverage
      : approvedDafCoverage;

  static final Map<String, Future<TalmudDafRepository>> _open = {};
  static final _replacing = <String, Completer<void>>{};

  static bool isInUse(String path) =>
      _open.containsKey(File(path).absolute.path);

  /// Prevent new acquisitions while an idle database is atomically replaced.
  static Future<bool> replaceWhenIdle(
    String path,
    Future<void> Function() replace,
  ) async {
    final key = File(path).absolute.path;
    if (_open.containsKey(key) || _replacing.containsKey(key)) return false;
    final done = Completer<void>();
    _replacing[key] = done;
    try {
      await replace();
      return true;
    } finally {
      _replacing.remove(key);
      done.complete();
    }
  }

  /// פותח את המסד ב-[path], או מחזיר את החיבור הפתוח אליו. כל קריאה מחייבת
  /// [release] אחת. זורק [TalmudDafMissingDataException] או
  /// [TalmudDafInvalidDataException].
  static Future<TalmudDafRepository> acquire(
    String path, {
    DafDecompressor? decompressor,
  }) async {
    if (libraryWriting) throw TalmudDafMissingDataException(path);
    final key = File(path).absolute.path;
    while (_replacing.containsKey(key)) {
      await _replacing[key]!.future;
    }
    final future = _open.putIfAbsent(
      key,
      () => open(key, decompressor: decompressor),
    );
    final TalmudDafRepository repository;
    try {
      repository = await future;
    } catch (_) {
      if (identical(_open[key], future)) _open.remove(key);
      rethrow;
    }
    if (libraryWriting) throw TalmudDafMissingDataException(path);
    // המשתמש האחרון שחרר בזמן ההמתנה והחיבור נסגר: פותחים מחדש.
    if (repository._closed) return acquire(path, decompressor: decompressor);
    repository._users++;
    return repository;
  }

  /// פתיחה עצמאית, בלי שיתוף; הקורא סוגר ב-[close].
  static Future<TalmudDafRepository> open(
    String path, {
    DafDecompressor? decompressor,
  }) async {
    if (libraryWriting) throw TalmudDafMissingDataException(path);
    final epoch = _libraryEpoch;
    if (!await File(path).exists() ||
        epoch != _libraryEpoch ||
        libraryWriting) {
      throw TalmudDafMissingDataException(path);
    }
    final IntegratedPageIndex? integrated;
    try {
      integrated = await Isolate.run(() => readIntegratedPageIndex(path));
    } on Exception catch (error) {
      throw TalmudDafInvalidDataException('$error');
    }
    if (epoch != _libraryEpoch || libraryWriting) {
      throw TalmudDafMissingDataException(path);
    }
    if (integrated != null) {
      final presentations = integrated.presentations;
      presentations.forEach(_reportIgnoredPresentation);
      reportInvalidEditions(integrated.invalidEditions);
      return TalmudDafRepository._(path, null, (
        tracts: integrated.tracts,
        pages: integrated.pages,
        coverage: integrated.coverage,
        sourceIndex: FixedPageSourceIndex(
          integrated.coverage,
          [for (final refs in integrated.pages.values) ...refs],
          isPrimary: (tract, bookId) => presentations[tract]!.isPrimary(bookId),
        ),
      ), integrated: integrated);
    }
    final _DafIndex index;
    try {
      final trusted = Map<String, DafSourceCoverage>.unmodifiable(
        trustedCoverage,
      );
      index = await Isolate.run(() => _readIndex(path, trusted));
    } on DafFormatException catch (e) {
      throw TalmudDafInvalidDataException(e.message);
    } catch (e) {
      throw TalmudDafInvalidDataException('$e');
    }
    final DafDatabase db;
    try {
      db = DafDatabase.open(path, decompressor: decompressor);
    } on DafFormatException catch (e) {
      throw TalmudDafInvalidDataException(e.message);
    }
    return TalmudDafRepository._(path, db, index);
  }

  static final _reportedPresentations = <String>{};

  /// נתוני תצוגה שהושמטו נרשמים ביומן פעם אחת לכל מהדורה.
  static void _reportIgnoredPresentation(
    String tract,
    FixedPagePresentation presentation,
  ) {
    if (presentation.ignored.isEmpty) return;
    final edition = (jsonDecode(tract) as List).first as String;
    final keys = presentation.ignored.join(', ');
    if (!_reportedPresentations.add('$edition|$keys')) return;
    ErrorLogFile.appendInBackground(
      title: '[TalmudDaf] edition presentation ignored',
      error: StateError('Invalid or unknown presentation keys: $keys'),
      details: {'Edition': edition},
    );
  }

  static final _reportedInvalid = <String>{};

  /// מהדורה שהוסתרה בגלל נתונים פגומים נרשמת ביומן פעם אחת, גם כשהזמינות והפתיחה
  /// מצאו אותה בנפרד.
  static void reportInvalidEditions(Map<String, String> editions) {
    for (final MapEntry(key: edition, value: reason) in editions.entries) {
      if (!_reportedInvalid.add(edition)) continue;
      ErrorLogFile.appendInBackground(
        title: '[TalmudDaf] invalid edition hidden',
        error: StateError(reason),
        details: {'Edition': edition},
      );
    }
  }

  static Future<_DafIndex> _readIndex(
    String path,
    Map<String, DafSourceCoverage> trusted,
  ) async {
    final coverage = trusted.isEmpty
        ? null
        : trusted[await sha256OfFileFast(path)];
    final db = DafDatabase.open(path);
    try {
      final tracts = db.tracts;
      final pages = <String, List<DafPageRef>>{};
      for (final ref in db.allPages()) {
        (pages[ref.tract] ??= []).add(ref);
      }
      if (tracts.isEmpty) throw DafFormatException('no tracts');
      for (final t in tracts) {
        if ((pages[t.name]?.length ?? 0) != t.pages) {
          throw DafFormatException('page count mismatch in tract ${t.ord}');
        }
      }
      return (
        tracts: tracts,
        coverage: coverage,
        sourceIndex: coverage == null
            ? null
            : FixedPageSourceIndex(coverage, [
                for (final refs in pages.values) ...refs,
              ]),
        pages: {
          for (final e in pages.entries)
            e.key: List<DafPageRef>.unmodifiable(e.value),
        },
      );
    } finally {
      db.close();
    }
  }

  bool get isClosed => _closed;

  /// מספר העמודים בכל המסד.
  int get pageCount => _pages.values.fold(0, (sum, p) => sum + p.length);

  @override
  List<DafPageRef> pages(String tract) => _pages[tract] ?? const [];

  /// הגופן המרובע שהמהדורה של [tract] נבנתה בו.
  DafSquareFace squareFace(String tract) =>
      integrated?.squareFaces[tract] ?? DafSquareFace.vilna;

  @override
  FixedPagePresentation presentation(String tract) =>
      integrated?.presentations[tract] ?? const FixedPagePresentation();

  /// השם שהמהדורה של [tract] מוצגת בו: שם הקבוצה, ובלעדיה שם המהדורה עצמה.
  /// null במסד עמודים עצמאי.
  String? editionTitle(String tract) =>
      presentation(tract).group?.title ?? integrated?.editionTitles[tract];

  /// כרכי הקבוצה של [tract] לפי סדרה, מהמהדורות הזמינות בלבד; null בלי קבוצה.
  List<String>? groupTracts(String tract) {
    final id = presentation(tract).group?.id;
    if (id == null) return null;
    final members =
        [
          for (final (i, t) in tracts.indexed)
            if (presentation(t.name).group case final group?
                when group.id == id)
              (order: group.order, index: i, tract: t.name),
        ]..sort((a, b) {
          final byOrder = a.order.compareTo(b.order);
          return byOrder != 0 ? byOrder : a.index.compareTo(b.index);
        });
    return [for (final member in members) member.tract];
  }

  /// הגופנים שהמהדורה של [tract] נושאת במסד, לפי השם שעמודיה מבקשים.
  Map<String, IntegratedFontFace> editionFonts(String tract) =>
      integrated?.fonts[tract] ?? const {};

  /// קורא ומאמת קובץ גופן של מהדורה מחוץ ל-UI isolate.
  Future<Uint8List> readEditionFont(
    String editionId,
    String name,
    String sha256,
  ) async {
    if (_closed || libraryWriting) {
      throw StateError('Fixed-page library is not readable');
    }
    // גישה ישירה לשדה ב־isolate מעתיקה גם את כל אינדקס העמודים.
    final dbPath = path;
    final job = Isolate.run(
      () => loadIntegratedFont(dbPath, editionId, name, sha256),
    );
    _pendingIntegratedLoads.add(job);
    try {
      return await job;
    } finally {
      _pendingIntegratedLoads.remove(job);
    }
  }

  @override
  Future<DafPage> load(DafPageRef ref) async {
    if (_closed) throw StateError('tzurat hadaf db is closed');
    final epoch = _libraryEpoch;
    final data = integrated;
    if (data != null && libraryWriting) {
      throw StateError('Official library is being updated');
    }
    final job = data == null
        ? _db!.load(ref)
        : _readIntegratedPage(
            path,
            ref,
            data.hashes[DafSourceCoverage.pageKey(ref.tract, ref.page)]!,
          );
    if (data != null) _pendingIntegratedLoads.add(job);
    final DafPage page;
    try {
      page = await job;
    } finally {
      if (data != null) _pendingIntegratedLoads.remove(job);
    }
    if (_closed ||
        (data != null && (epoch != _libraryEpoch || libraryWriting))) {
      throw StateError('Official library changed while loading a fixed page');
    }
    if (data != null) data.coverage.verify(page);
    if (page.tract != ref.tract || page.page != ref.page) {
      throw DafFormatException('page data does not match tract and page key');
    }
    return page;
  }

  static Future<DafPage> _readIntegratedPage(
    String path,
    DafPageRef ref,
    String hash,
  ) => Isolate.run(() => loadIntegratedPage(path, ref, hash));

  /// משחרר שימוש של [acquire]; החיבור נסגר עם המשתמש האחרון.
  Future<void> release() async {
    if (_closed) return;
    if (_users > 0) _users--;
    if (_users > 0 || _closed) return;
    final key = File(path).absolute.path;
    _open.remove(key);
    close();
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _db?.close();
  }

  static Future<void> holdForLibraryWrite() async {
    _libraryWriting = true;
    await withLibraryReadHold(() async {});
  }

  static Future<T> withLibraryReadHold<T>(Future<T> Function() action) async {
    _temporaryHolds++;
    _libraryEpoch++;
    try {
      await _retireIntegratedReaders();
      return await action();
    } finally {
      _temporaryHolds--;
    }
  }

  static Future<void> _retireIntegratedReaders() async {
    final pending = _open.entries.toList();
    for (final entry in pending) {
      try {
        final repository = await entry.value;
        if (repository.integrated != null) {
          repository.close();
          if (identical(_open[entry.key], entry.value)) _open.remove(entry.key);
        }
      } catch (_) {
        if (identical(_open[entry.key], entry.value)) _open.remove(entry.key);
      }
    }
    // A widget may release and evict its reader while SQLite is still open.
    await Future.wait(
      _pendingIntegratedLoads.toList().map((job) async {
        try {
          await job;
        } catch (_) {
          // The caller of load receives the error.
        }
      }),
    );
  }

  static void resumeAfterLibraryWrite() {
    _libraryWriting = false;
    _libraryEpoch++;
  }

  @visibleForTesting
  static Future<void> debugCloseAll() async {
    final all = List.of(_open.values);
    _open.clear();
    for (final f in all) {
      try {
        (await f).close();
      } catch (_) {}
    }
  }
}
