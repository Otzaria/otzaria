import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'daf_source_coverage.dart';
import 'integrated_page_database.dart';
import 'integrated_page_reader.dart';
import 'talmud_daf_availability.dart';
import 'talmud_daf_fonts.dart';
import '../models/daf_reader_geometry.dart';
import '../models/fixed_page_presentation.dart';
import '../utils/daf_page_text_profile.dart';
import '../utils/fixed_page_source_index.dart';

import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';

import 'package:flutter/foundation.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

/// אין נתוני צורת דף בספרייה שבנתיב שהתבקש.
class TalmudDafMissingDataException implements Exception {
  const TalmudDafMissingDataException(this.path);

  final String path;

  @override
  String toString() => 'TalmudDafMissingDataException: $path';
}

/// ההודעה שצורת הדף מציגה בזמן עדכון הספרייה.
const kFixedPageLibraryUpdating =
    'הספרייה מתעדכנת. צורת הדף תחזור בסיום העדכון.';

/// הספרייה מתעדכנת עכשיו; הנתונים יחזרו בסיום העדכון.
class TalmudDafLibraryUpdatingException extends TalmudDafMissingDataException {
  const TalmudDafLibraryUpdatingException(super.path);

  @override
  String toString() => 'TalmudDafLibraryUpdatingException: $path';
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

/// מקור שמחיל את פרופיל התצוגה על עמוד בלי להעביר אותו שוב בין isolates.
abstract interface class DafProfiledPages {
  Future<DafPage> profiledPage(
    DafPageRef ref,
    TextDisplayProfile profile,
    Map<int, List<DafDivineWord>> divineNames,
  );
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

/// קורא את מהדורות צורת הדף שב־seforim.db דרך [IntegratedPageReader] אחד.
/// acquire/release משתפים קורא, שנשאר פתוח [idleRetention] אחרי השחרור האחרון.
class TalmudDafRepository
    implements
        TalmudDafPageSource,
        DafSourceIndexedPages,
        DafPresentedPages,
        DafProfiledPages {
  TalmudDafRepository._(this.path, this._reader, this.integrated)
    : tracts = integrated.tracts;

  final String path;
  final IntegratedPageReader _reader;
  final IntegratedPageIndex integrated;
  static int _libraryEpoch = 0;
  static bool _libraryWriting = false;
  static int _temporaryHolds = 0;
  static bool get libraryWriting => _libraryWriting || _temporaryHolds > 0;

  /// [libraryWriting] כמאזין, לתצוגות שמחכות לסיום עדכון הספרייה.
  static final writing = ValueNotifier<bool>(false);

  /// עולה בכל סיום כתיבה לספרייה, ובשינוי שהתגלה בקורא פתוח: תצוגות נבנות מחדש.
  static final libraryChanges = ValueNotifier<int>(0);
  static int get librarySerial => libraryChanges.value;

  static void _syncWriting() {
    if (!libraryWriting && writing.value) libraryChanges.value++;
    writing.value = libraryWriting;
  }

  /// כמה זמן קורא בלי משתמשים נשאר פתוח, כדי שפתיחה חוזרת לא תקרא שוב את האינדקס.
  @visibleForTesting
  static Duration idleRetention = const Duration(seconds: 60);

  @override
  final DafSourceCoverage coverage = DafSourceCoverage(
    <String, List<DafCoveredRun>>{},
    anchored: <String, List<DafCoveredSource>>{},
    sources: <String, List<DafCoveredSource>>{},
  );
  FixedPageSourceIndex? _sourceIndex;

  @override
  FixedPageSourceIndex get sourceIndex => _sourceIndex ??= FixedPageSourceIndex(
    coverage,
    [
      for (final MapEntry(key: tract, value: refs) in integrated.pages.entries)
        if (_loadedEditions.contains(_editionOf(tract))) ...refs,
    ],
    isPrimary: (tract, bookId) =>
        integrated.presentations[tract]!.isPrimary(bookId),
  );

  @override
  final List<DafTract> tracts;
  int _users = 0;
  bool _closed = false;
  Timer? _idle;
  Future<void>? _closing;
  final _editionLoads = <String, Future<void>>{};
  final _loadedEditions = <String>{};
  final _invalidEditions = <String>{};
  bool _stale = false;

  /// עמודים מפוענחים ומאומתים, משותפים למטמון התצוגה, לאיתור ולאימות המקורות.
  final _pageCache = <String, Future<DafPage>>{};
  Future<void>? _checkingVersion;
  static const _cachedPages = 8;

  /// כמה פעמים עמוד נקרא מהמסד (לא מהמטמון); לבדיקות.
  @visibleForTesting
  int debugPageReads = 0;

  static final Map<String, Future<TalmudDafRepository>> _open = {};

  /// פותח את [path] או מחזיר את הקורא הפתוח; כל קריאה מחייבת [release] אחת.
  /// זורק Missing (בעדכון: [TalmudDafLibraryUpdatingException]) או Invalid.
  static Future<TalmudDafRepository> acquire(String path) async {
    if (libraryWriting) throw TalmudDafLibraryUpdatingException(path);
    final key = File(path).absolute.path;
    final future = _open.putIfAbsent(key, () => open(key));
    final TalmudDafRepository repository;
    try {
      repository = await future;
    } catch (_) {
      if (identical(_open[key], future)) _open.remove(key);
      rethrow;
    }
    if (libraryWriting) throw TalmudDafLibraryUpdatingException(path);
    // הקורא נסגר בזמן ההמתנה: פותחים מחדש.
    if (repository._closed) {
      if (identical(_open[key], future)) _open.remove(key);
      return acquire(path);
    }
    repository._idle?.cancel();
    repository._idle = null;
    repository._users++;
    return repository;
  }

  /// פתיחה עצמאית, בלי שיתוף; הקורא סוגר ב-[close]. ספרייה בלי טבלאות צורת
  /// הדף (לפני סכמה 8): [TalmudDafMissingDataException].
  static Future<TalmudDafRepository> open(String path) async {
    if (libraryWriting) throw TalmudDafLibraryUpdatingException(path);
    final epoch = _libraryEpoch;
    if (!await File(path).exists()) throw TalmudDafMissingDataException(path);
    if (epoch != _libraryEpoch || libraryWriting) {
      throw TalmudDafLibraryUpdatingException(path);
    }
    final IntegratedPageReader reader;
    try {
      reader = await IntegratedPageReader.spawn(path);
    } on Object catch (error) {
      throw TalmudDafInvalidDataException('$error');
    }
    final IntegratedPageIndex? index;
    try {
      index = await reader.index();
    } on Object catch (error) {
      await reader.close();
      throw TalmudDafInvalidDataException('$error');
    }
    if (epoch != _libraryEpoch || libraryWriting) {
      await reader.close();
      throw TalmudDafLibraryUpdatingException(path);
    }
    if (index == null) {
      await reader.close();
      throw TalmudDafMissingDataException(path);
    }
    index.presentations.forEach(_reportIgnoredPresentation);
    reportInvalidEditions(index.invalidEditions);
    return TalmudDafRepository._(path, reader, index);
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

  static String _editionOf(String tract) =>
      (jsonDecode(tract) as List).first as String;

  bool get isClosed => _closed;

  /// מספר העמודים בכל המסד.
  int get pageCount =>
      integrated.pages.values.fold(0, (sum, p) => sum + p.length);

  @override
  List<DafPageRef> pages(String tract) => integrated.pages[tract] ?? const [];

  /// הגופן המרובע שהמהדורה של [tract] נבנתה בו.
  DafSquareFace squareFace(String tract) =>
      integrated.squareFaces[tract] ?? DafSquareFace.vilna;

  @override
  FixedPagePresentation presentation(String tract) =>
      integrated.presentations[tract] ?? const FixedPagePresentation();

  /// השם שהמהדורה של [tract] מוצגת בו: שם הקבוצה, ובלעדיה שם המהדורה עצמה.
  String? editionTitle(String tract) =>
      presentation(tract).group?.title ?? integrated.editionTitles[tract];

  /// כרכי הקבוצה של [tract] לפי סדרה, מהמהדורות הזמינות בלבד; null בלי קבוצה.
  Future<List<String>?> groupTracts(String tract) async {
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
    await Future.wait(
      {
        for (final member in members) _editionOf(member.tract),
      }.map(_ensureEdition),
    );
    return [
      for (final member in members)
        if (!_invalidEditions.contains(_editionOf(member.tract))) member.tract,
    ];
  }

  /// הגופנים שהמהדורה של [tract] נושאת במסד, לפי השם שעמודיה מבקשים.
  Map<String, IntegratedFontFace> editionFonts(String tract) =>
      integrated.fonts[tract] ?? const {};

  void _requireReadable() {
    if (_closed || libraryWriting) {
      throw StateError('Fixed-page library is not readable');
    }
  }

  /// קורא ומאמת קובץ גופן של מהדורה מחוץ ל-UI isolate.
  Future<Uint8List> readEditionFont(
    String editionId,
    String name,
    String sha256,
  ) async {
    _requireReadable();
    return _guard(_reader.loadFont(editionId, name, sha256));
  }

  /// קורא את מקורות המהדורות שבהן [book] מופיע, לפני שהאינדקס מחפש אותו.
  /// בספרייה בלי `fixed_page_source_book` נקראות כל המהדורות.
  Future<void> prepareFor(TextBook book) async {
    final id = book.id;
    await Future.wait([
      for (final MapEntry(key: edition, value: info)
          in integrated.editions.entries)
        if (info.books == null || (id != null && info.books!.contains(id)))
          _ensureEdition(edition),
    ]);
  }

  Future<void> _ensureEdition(String edition) {
    final pending = _editionLoads[edition];
    if (pending != null) return pending;
    final info = integrated.editions[edition];
    if (info == null) return Future.value();
    final load = _editionLoads[edition] = () async {
      _requireReadable();
      final Map<String, List<DafCoveredSource>> sources;
      try {
        sources = await _guard(_reader.editionSources(edition, info.format));
      } on FormatException {
        if (_closed || libraryWriting) return;
        // כיסוי פגום: המהדורה אינה זמינה, והספר נפתח כטקסט.
        _invalidEditions.add(edition);
        TalmudDafAvailability.rejectEdition(path, edition);
        reportInvalidEditions({edition: 'Invalid fixed-page coverage'});
        return;
      }
      if (_closed) return;
      (info.format == 2 ? coverage.anchored : coverage.sources).addAll(
        sources,
      );
      _loadedEditions.add(edition);
      _sourceIndex = null;
    }();
    load.ignore();
    load.then<void>(
      (_) {},
      onError: (Object _) {
        if (identical(_editionLoads[edition], load)) {
          _editionLoads.remove(edition);
        }
      },
    );
    return load;
  }

  @override
  Future<DafPage> load(DafPageRef ref) {
    if (_closed) return Future.error(StateError('tzurat hadaf db is closed'));
    if (libraryWriting) {
      return Future.error(StateError('Official library is being updated'));
    }
    final key = DafSourceCoverage.pageKey(ref.tract, ref.page);
    final cached = _pageCache.remove(key);
    if (cached != null) {
      _pageCache[key] = cached;
      return _checkCachedPage(cached);
    }
    final future = _loadVerified(ref, key);
    _pageCache[key] = future;
    while (_pageCache.length > _cachedPages) {
      _pageCache.remove(_pageCache.keys.first);
    }
    future.ignore();
    future.then<void>(
      (_) {},
      onError: (Object _) {
        if (identical(_pageCache[key], future)) _pageCache.remove(key);
      },
    );
    return future;
  }

  Future<DafPage> _checkCachedPage(Future<DafPage> cached) async {
    final page = await cached;
    _requireReadable();
    await (_checkingVersion ??= _guard(_reader.checkVersion()).whenComplete(
      () => _checkingVersion = null,
    ));
    _requireReadable();
    return page;
  }

  Future<DafPage> _loadVerified(DafPageRef ref, String key) async {
    final epoch = _libraryEpoch;
    final edition = _editionOf(ref.tract);
    await _ensureEdition(edition);
    if (_invalidEditions.contains(edition)) {
      throw const TalmudDafInvalidDataException('Invalid fixed-page coverage');
    }
    _requireReadable();
    debugPageReads++;
    final loaded = await _guard(_reader.loadPage(ref));
    if (_closed || epoch != _libraryEpoch || libraryWriting) {
      throw StateError('Official library changed while loading a fixed page');
    }
    final page = loaded.page;
    if (page.tract != ref.tract || page.page != ref.page) {
      throw DafFormatException('page data does not match tract and page key');
    }
    final indexed = coverage.anchored[key];
    if (loaded.sources case final sources?) {
      if (indexed != null && !_sameSources(indexed, sources)) {
        throw StateError('Fixed-page coverage changed during reading');
      }
      coverage.anchored[key] ??= sources;
    }
    coverage.remember(page, loaded.records);
    return page;
  }

  static bool _sameSources(List<DafCoveredSource> a, List<DafCoveredSource> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final x = a[i], y = b[i];
      if (x.bookId != y.bookId ||
          x.title != y.title ||
          x.firstLine != y.firstLine ||
          x.lastLine != y.lastLine ||
          x.contentSha256 != y.contentSha256) {
        return false;
      }
    }
    return true;
  }

  @override
  Future<DafPage> profiledPage(
    DafPageRef ref,
    TextDisplayProfile profile,
    Map<int, List<DafDivineWord>> divineNames,
  ) async {
    _requireReadable();
    return _guard(_reader.profiledPage(ref, profile, divineNames));
  }

  /// הספרייה השתנתה מתחת לקורא (כתיבה בלי [holdForLibraryWrite]): הקורא נסגר,
  /// והפתיחה הבאה בונה קורא חדש.
  Future<T> _guard<T>(Future<T> request) async {
    try {
      return await request;
    } on IntegratedLibraryChangedError {
      if (!_stale) {
        _stale = true;
        unawaited(_retire());
        scheduleMicrotask(() => libraryChanges.value++);
      }
      rethrow;
    }
  }

  /// משחרר שימוש של [acquire]; הקורא נסגר [idleRetention] אחרי המשתמש האחרון.
  Future<void> release() async {
    if (_closed) return;
    if (_users > 0) _users--;
    if (_users > 0) return;
    _idle?.cancel();
    if (idleRetention == Duration.zero) return _retire();
    // טיימר אמיתי: גם בבדיקות הוא אינו טיימר ממתין של הבדיקה.
    _idle = Zone.root.createTimer(idleRetention, () {
      _idle = null;
      if (_users == 0) unawaited(_retire());
    });
  }

  Future<void> _retire() {
    final key = File(path).absolute.path;
    final current = _open[key];
    if (current != null) {
      // רק הקורא הזה מוסר; פתיחה חדשה שכבר החליפה אותו נשארת.
      unawaited(
        current.then(
          (repository) {
            if (identical(repository, this) && identical(_open[key], current)) {
              _open.remove(key);
            }
          },
          onError: (Object _) {},
        ),
      );
    }
    return close();
  }

  /// מוותר על העמודים השמורים, ועל קוראים שאין להם משתמשים (לחץ זיכרון).
  static Future<void> trimMemory() async {
    for (final entry in _open.entries.toList()) {
      final TalmudDafRepository repository;
      try {
        repository = await entry.value;
      } catch (_) {
        continue;
      }
      repository._pageCache.clear();
      if (repository._users > 0 && !repository._closed) {
        try {
          await repository._reader.trim();
        } catch (_) {}
      }
      if (repository._users == 0 && !repository._closed) {
        repository._idle?.cancel();
        repository._idle = null;
        if (identical(_open[entry.key], entry.value)) _open.remove(entry.key);
        await repository.close();
      }
    }
  }

  /// קוראים שנסגרים עכשיו; כתיבה לספרייה ממתינה גם להם.
  static final _closingReaders = <Future<void>>{};

  /// סוגר את הקורא; מסתיים כשקובץ הספרייה שוחרר.
  Future<void> close() {
    _closed = true;
    _idle?.cancel();
    _idle = null;
    _pageCache.clear();
    final pending = _closing;
    if (pending != null) return pending;
    final closing = _closing = _reader.close();
    _closingReaders.add(closing);
    closing.whenComplete(() => _closingReaders.remove(closing)).ignore();
    return closing;
  }

  static Future<void> holdForLibraryWrite() async {
    _libraryWriting = true;
    _syncWriting();
    await withLibraryReadHold(() async {});
  }

  static Future<T> withLibraryReadHold<T>(Future<T> Function() action) async {
    _temporaryHolds++;
    _libraryEpoch++;
    _syncWriting();
    try {
      await _retireIntegratedReaders();
      return await action();
    } finally {
      _temporaryHolds--;
      _syncWriting();
    }
  }

  static Future<int> _retireIntegratedReaders() async {
    var closed = 0;
    for (final entry in _open.entries.toList()) {
      try {
        final repository = await entry.value;
        if (identical(_open[entry.key], entry.value)) _open.remove(entry.key);
        if (!repository._closed) closed++;
        await repository.close();
      } catch (_) {
        if (identical(_open[entry.key], entry.value)) _open.remove(entry.key);
      }
    }
    // קורא ששוחרר לפני הכתיבה עוד מסיים את הקריאות שכבר נשלחו אליו.
    await Future.wait(_closingReaders.toList());
    return closed;
  }

  /// סוגר את כל הקוראים, למשל לפני מחיקה או החלפה של קובץ הספרייה; תצוגות
  /// פתוחות נבנות מחדש עם קורא חדש.
  static Future<void> closeAllReaders() async {
    if (await _retireIntegratedReaders() > 0) libraryChanges.value++;
  }

  static void resumeAfterLibraryWrite() {
    _libraryWriting = false;
    _libraryEpoch++;
    _syncWriting();
  }

  @visibleForTesting
  static Future<void> debugCloseAll() async {
    final all = List.of(_open.values);
    _open.clear();
    for (final f in all) {
      try {
        await (await f).close();
      } catch (_) {}
    }
    await Future.wait(_closingReaders.toList());
  }
}
