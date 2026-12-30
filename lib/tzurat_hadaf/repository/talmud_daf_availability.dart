import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import 'integrated_page_database.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/widgets.dart';
import 'package:otzaria/models/books.dart';

import 'talmud_daf_repository.dart';

import '../utils/talmud_daf_locator.dart';

class TalmudDafAvailability {
  static final changes = ValueNotifier<int>(0);
  static Set<(int, String)> _sourceBooks = const {};
  static Map<String, Set<(int, String)>> _booksByEdition = const {};
  static final _rejectedEditions = <String>{};
  static Map<(int, String), String> _groups = const {};
  static Map<String, String>? _savedGroups;
  static bool _groupsRead = false;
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
    _savedGroups = null;
    _groupsRead = false;
    _loading = null;
    _loaded = false;
    _rejectedEditions.clear();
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

  /// כיסוי שנפסל בטעינה עצלה מסיר ספרים שאף מהדורה תקינה אחרת אינה מציעה.
  static void rejectEdition(String path, String edition) {
    final current = _path;
    if (current == null ||
        File(current).absolute.path != File(path).absolute.path) {
      return;
    }
    if (_rejectedEditions.add(edition) && _loaded) _publishEditions();
  }

  static void _publishEditions() => _publish({
    for (final MapEntry(:key, :value) in _booksByEdition.entries)
      if (!_rejectedEditions.contains(key)) ...value,
  });

  /// גודל ומועדי שינוי הנתונים והמטא־נתונים של הספרייה וה-WAL.
  static Future<String?> _fileStamp(String path) async {
    try {
      final stats = await Future.wait([
        FileStat.stat(path),
        FileStat.stat('$path-wal'),
      ]);
      return [for (final s in stats) '${s.size}:${s.modified}:${s.changed}']
          .join('|');
    } catch (_) {
      return null;
    }
  }

  /// חזרה לאפליקציה: הספרים נקראים שוב רק אם קובץ הספרייה השתנה בינתיים.
  static Future<void> refreshIfChanged() async {
    final path = _path;
    if (path == null || !_loaded || TalmudDafRepository.libraryWriting) return;
    final generation = _generation;
    final stamp = await _fileStamp(path);
    if (stamp == _stamp ||
        path != _path ||
        generation != _generation ||
        TalmudDafRepository.libraryWriting) {
      return;
    }
    await TalmudDafRepository.withLibraryReadHold(() async {
      await waitForReads();
      invalidate();
    });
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
      _groupsRead = false;
      _booksByEdition = const {};
      _publish(const {});
      return;
    }
    if (TalmudDafRepository.libraryWriting) return;
    if (_path != path) {
      // ספרייה אחרת: הספרים הקודמים אינם שלה.
      invalidate();
      _path = path;
      _groups = const {};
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
        _booksByEdition = result.booksByEdition;
        _groups = result.groups;
        _groupsRead = true;
        _saveGroups();
        _publishEditions();
      } catch (_) {
        if (generation != _generation || _path != path) return;
        _stamp = stamp;
        _groupsRead = false;
        _booksByEdition = const {};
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

  /// המיפוי נשמר כדי שהעדפת התצוגה של הקבוצה תחול כבר בפתיחה הראשונה,
  /// לפני שהמסד נקרא.
  static const groupsSettingsKey = 'fixed-page-book-groups';

  /// בלי מטמון (למשל אחרי שחזור) קוראים את הקבוצות לפני החלת ברירת הקורא.
  static Future<void>? loadGroupsForReader(Book book) {
    if (!isCandidate(book) || !Settings.isInitialized) return null;
    final currentPath = DatabaseConstants.getDatabasePath();
    if (_loaded && _path == currentPath) return null;
    if (_path == null && Settings.getValue<String>(groupsSettingsKey) != null) {
      return null;
    }
    return ensureLoaded();
  }

  static String _groupKey((int, String) book) => '${book.$1}:${book.$2}';

  static void _saveGroups() {
    if (!Settings.isInitialized) return;
    final groups = {
      for (final MapEntry(:key, :value) in _groups.entries)
        _groupKey(key): value,
    };
    final encoded = jsonEncode(groups);
    if (Settings.getValue<String>(groupsSettingsKey) == encoded) return;
    _savedGroups = groups;
    unawaited(Settings.setValue<String>(groupsSettingsKey, encoded));
  }

  /// מזהה קבוצת המהדורות של [book], או null. ספר בלי מזהה (מקישור, לפי שם)
  /// נמצא לפי שמו, כשכל הספרים בשם הזה באותה קבוצה.
  static String? groupIdOf(Book book) {
    if (!isCandidate(book)) return null;
    final fresh = _loaded && _groupsRead;
    if (fresh && book.id != null) return _groups[(book.id!, book.title)];
    final Map<String, String> groups;
    if (fresh) {
      groups = {
        for (final MapEntry(:key, :value) in _groups.entries)
          _groupKey(key): value,
      };
    } else {
      if (!Settings.isInitialized) return null;
      groups = _savedGroups ??= switch (Settings.getValue<String>(
        groupsSettingsKey,
      )) {
        final String raw => _decodeGroups(raw),
        _ => const {},
      };
    }
    if (book.id case final id?) return groups[_groupKey((id, book.title))];
    final named = {
      for (final MapEntry(:key, :value) in groups.entries)
        if (key.substring(key.indexOf(':') + 1) == book.title) value,
    };
    return named.length == 1 ? named.single : null;
  }

  static Map<String, String> _decodeGroups(String raw) {
    try {
      return Map<String, String>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return const {};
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
