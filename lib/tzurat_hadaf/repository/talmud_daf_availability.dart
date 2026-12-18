import 'package:otzaria/data/constants/database_constants.dart';

import 'integrated_page_database.dart';

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/widgets.dart';
import 'package:otzaria/models/books.dart';

import 'talmud_daf_repository.dart';

import '../utils/talmud_daf_locator.dart';

class TalmudDafAvailability {
  static final changes = ValueNotifier<int>(0);
  static Set<(int, String)> _sourceBooks = const {};
  static String? _path;
  static Future<void>? _loading;
  static final _pendingReads = <Future<void>>{};
  static bool _loaded = false, _observing = false;
  static int _generation = 0;
  static String? _stamp;
  static final _lifecycle = _AvailabilityLifecycle();

  static Future<String> databasePath() async =>
      DatabaseConstants.getDatabasePath();

  static void _signal() => scheduleMicrotask(() => changes.value++);

  /// הספרייה השתנתה: הספרים נקראים שוב, והקודמים נשארים עד שהחדשים מוכנים.
  static void invalidate() {
    _generation++;
    _loading = null;
    _loaded = false;
    // אחרי הכתיבה הספרים נקראים מיד, כדי שכפתור צורת הדף יתעדכן בלי פתיחת ספר.
    if (TalmudDafRepository.libraryWriting) {
      _reloadAfterWrite = true;
    } else {
      _scheduleReload();
    }
  }

  /// טעינה מחדש ברקע; בזמן כתיבה היא מתחילה בסיומה ([_onWriting]).
  static void _scheduleReload() {
    if (_path == null || _loaded) return;
    final reload = Future.microtask(ensureLoaded);
    _pendingReads.add(reload);
    unawaited(reload.whenComplete(() => _pendingReads.remove(reload)));
  }

  static bool _watchingWrites = false, _reloadAfterWrite = false;

  /// ביטול שקרה בזמן כתיבה (איפוס הספרייה) נקרא מחדש כשהכתיבה מסתיימת.
  static void _onWriting() {
    if (TalmudDafRepository.writing.value || !_reloadAfterWrite) return;
    _reloadAfterWrite = false;
    _scheduleReload();
  }

  static void _publish(Set<(int, String)> books) {
    final changed =
        books.length != _sourceBooks.length || !books.containsAll(_sourceBooks);
    _sourceBooks = books;
    _loaded = true;
    if (changed) _signal();
  }

  /// גודל ושעת השינוי של קובץ הספרייה וה-WAL שלו.
  static Future<String?> _fileStamp(String path) async {
    try {
      final stats = await Future.wait([
        FileStat.stat(path),
        FileStat.stat('$path-wal'),
      ]);
      return [for (final s in stats) '${s.size}:${s.modified}'].join('|');
    } catch (_) {
      return null;
    }
  }

  /// חזרה לאפליקציה: הספרים נקראים שוב רק אם קובץ הספרייה השתנה בינתיים.
  static Future<void> refreshIfChanged() async {
    final path = _path;
    if (path == null || !_loaded || TalmudDafRepository.libraryWriting) return;
    final stamp = await _fileStamp(path);
    if (stamp == _stamp || path != _path) return;
    invalidate();
    await ensureLoaded();
  }

  static Future<void> ensureLoaded() async {
    if (!_watchingWrites) {
      _watchingWrites = true;
      TalmudDafRepository.writing.addListener(_onWriting);
    }
    if (TalmudDafRepository.libraryWriting) return;
    final String path;
    try {
      path = await databasePath();
    } catch (_) {
      _publish(const {});
      return;
    }
    if (TalmudDafRepository.libraryWriting) return;
    if (_path != path) {
      // ספרייה אחרת: הספרים הקודמים אינם שלה.
      invalidate();
      _path = path;
      if (_sourceBooks.isNotEmpty) {
        _sourceBooks = const {};
        _signal();
      }
    }
    if (_loaded) return;
    if (_loading != null) return _loading!;
    final generation = _generation;
    final job = () async {
      final stamp = await _fileStamp(path);
      try {
        final result = await Isolate.run(() => readIntegratedSourceBooks(path));
        TalmudDafRepository.reportInvalidEditions(result.invalidEditions);
        if (generation != _generation || _path != path) return;
        _stamp = stamp;
        _publish(Set.unmodifiable(result.books));
      } catch (_) {
        if (generation != _generation || _path != path) return;
        _stamp = stamp;
        _publish(const {});
      }
    }();
    _pendingReads.add(job);
    _loading = job;
    try {
      await job;
    } finally {
      _pendingReads.remove(job);
      if (identical(_loading, job)) _loading = null;
    }
  }

  static Future<void> waitForReads() async {
    // קריאה שהסתיימה עשויה להתחיל קריאה נוספת (נתיב שהתחלף).
    while (_pendingReads.isNotEmpty) {
      await Future.wait(_pendingReads.toList());
    }
  }

  static bool isCandidate(Book book) =>
      book is TextBook &&
      book.isOfficialLibraryBook &&
      book.versionTitle == null;

  static bool supports(Book book) {
    if (!isCandidate(book)) {
      return false;
    }
    if (!_observing) {
      WidgetsBinding.instance.addObserver(_lifecycle);
      _observing = true;
    }
    final current = DatabaseConstants.getDatabasePath();
    if (!_loaded || _path != current) unawaited(ensureLoaded());
    if (_path != current) return false;
    return book is TextBook &&
        book.id != null &&
        _sourceBooks.contains((book.id!, book.title));
  }

  static Future<bool> canOpen(TextBook book, List<TocEntry> toc) async {
    if (!isCandidate(book)) {
      return false;
    }
    await ensureLoaded();
    if (!supports(book)) return false;
    TalmudDafRepository? repository;
    try {
      repository = await TalmudDafRepository.acquire(await databasePath());
      return await locateTalmudDaf(book, 0, repository, toc: toc) != null;
    } on TalmudDafLibraryUpdatingException {
      // התצוגה תמתין לסיום העדכון במקום לעבור לטקסט.
      return true;
    } catch (_) {
      return false;
    } finally {
      await repository?.release();
    }
  }
}

class _AvailabilityLifecycle extends WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(TalmudDafAvailability.refreshIfChanged());
    }
  }
}
