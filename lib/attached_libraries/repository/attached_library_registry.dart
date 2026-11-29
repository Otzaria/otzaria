import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_store.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_portability.dart';
import 'package:otzaria/find_ref/repository/attached_find_ref_worker.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/database/untrusted_database.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart'
    show configureAttachedLineSource;

class _OpenLibrary {
  _OpenLibrary(this.path, this.repository);

  final String path;
  final SeforimRepository repository;
  DateTime lastUsed = DateTime.now();
}

/// החיבורים למסדים המצורפים: חיבור read-only מוקשח לכל מסד, נפתח בגישה
/// הראשונה ונסגר אחרי [idleTimeout] בלי שימוש — כדי לא לנעול את הקובץ.
///
/// הרשימה נטענת מ-[AttachedLibraryStore] בגישה הראשונה, ומוחלפת ב-[update].
class AttachedLibraryRegistry {
  AttachedLibraryRegistry({
    this._store = const AttachedLibraryStore(),
    this.idleTimeout = const Duration(minutes: 5),
    @visibleForTesting Future<void> Function(MyDatabase)? closeIdleDatabase,
  }) : _closeIdleDatabase = closeIdleDatabase ?? _closeInBackground;

  /// ניתן להחלפה בבדיקות.
  static AttachedLibraryRegistry instance = AttachedLibraryRegistry();

  /// מונע פתיחת SQLite סינכרונית לפני חשיפת החלון הראשי.
  static Future<void> Function() startupGate = _noGate;
  static Future<void> _noGate() async {}

  static bool get pathsPending => AttachedLibraryPortability.instance.hasPending;

  /// ממתין לשמירה ולפרסום לפני שקורא לוכד נתיב לפתיחה ברקע.
  static Future<void> waitForPortablePaths() async {
    if (!pathsPending) return;
    await startupGate();
    if (pathsPending) {
      throw StateError('Attached library paths are awaiting relocation');
    }
  }

  /// בדיקת פתיחה ב-isolate לפני החיבור ב-main isolate: פתיחה של קובץ מת
  /// חוסמת את ה-thread, ו-timeout של Dart אינו עוזר שם.
  static Duration openTimeout = const Duration(seconds: 5);

  final AttachedLibraryStore _store;
  final Future<void> Function(MyDatabase) _closeIdleDatabase;

  static Future<void> _closeInBackground(MyDatabase database) =>
      database.closeInBackground();

  /// null — בלי סגירה אוטומטית.
  final Duration? idleTimeout;

  /// ניתן להחלפה בבדיקות שאינן טוענות את המנוע.
  @visibleForTesting
  static Future<void> Function({
    required String slug,
    String? dbPath,
    required bool immutable,
  })
  configureEngineSource = configureAttachedLineSource;

  /// מה שהוגדר במנוע לכל slug. המנוע מחזיק את הקובץ פתוח אחרי קריאה ממנו.
  final Map<String, (String, bool)> _engineSources = {};
  bool _engineSyncEnabled = false;
  Future<void> _engineQueue = Future.value();

  /// null — המנוע לא נגע במסדים מאז ששוחררו.
  DateTime? _lastEngineUse;

  List<AttachedLibrary>? _libraries;
  final Map<String, _OpenLibrary> _open = {};
  final Map<String, Future<SeforimRepository?>> _opening = {};
  Timer? _idleTimer;

  /// סגירות סרק שעוד רצות ב-isolate; סגירה מפורשת ממתינה להן לפני שחרור הקובץ.
  final Map<String, Future<void>> _idleClosing = {};

  /// כל המסדים הרשומים, לפי [AttachedLibrary.priority].
  List<AttachedLibrary> get libraries => _libraries ??= _load();

  /// הרשימה, או null כשהערך השמור פגום ולא הוחלף מאז ב-[update].
  List<AttachedLibrary>? get librariesIfKnown {
    if (pathsPending) return null;
    final list = libraries;
    return _storeUnreadable ? null : list;
  }

  bool _storeUnreadable = false;

  List<AttachedLibrary> _load() {
    final loaded = _store.loadLibrariesOrNull();
    _storeUnreadable = loaded == null;
    return _sorted(loaded ?? const []);
  }

  /// המסדים שספריהם מוצגים בעץ הספרייה, לפי הסדר.
  List<AttachedLibrary> get visibleLibraries => [
    if (!pathsPending)
      for (final library in libraries)
        if (library.isVisibleInLibrary) library,
  ];

  /// המסד התקין שה-slug שלו [slug].
  AttachedLibrary? libraryFor(String slug) => libraries
      .where((library) => library.isOk && library.slug == slug)
      .firstOrNull;

  /// נתיב הקובץ של מסד [source], או null כשאינו מסד מצורף רשום.
  String? pathFor(BookSource source) =>
      !pathsPending && source is AttachedBookSource
      ? libraryFor(source.slug)?.path
      : null;

  /// מחליף את הרשימה. חיבור למסד שנתיבו או מצבו השתנה נסגר.
  void update(List<AttachedLibrary> libraries) {
    _libraries = _sorted(libraries);
    _storeUnreadable = false;
    AttachedFindRefWorker.instance.reset();
    for (final slug in _open.keys.toList()) {
      final library = libraryFor(slug);
      if (library == null || library.path != _open[slug]!.path) {
        _closeEntry(slug);
      }
    }
    if (_engineSyncEnabled) unawaited(syncEngineSources());
  }

  /// האם ספרי [slug] נקראים במנוע מהמסד (מקור שורות מוגדר).
  bool isEngineSourceConfigured(String slug) =>
      _engineSources.containsKey(slug);

  /// נקרא כשהמנוע נטען: מכאן והלאה [update] ו-[syncEngineSources] מגדירים
  /// בו את המסדים. זול — המנוע פותח את הקובץ רק בקריאה הראשונה ממנו.
  Future<void> enableEngineSources() {
    _engineSyncEnabled = true;
    return syncEngineSources();
  }

  /// מגדיר במנוע את מקור השורות של כל מסד תקין ומבטל את השאר.
  Future<void> syncEngineSources() {
    if (!_engineSyncEnabled) return Future.value();
    return _enqueueEngine(() async {
      final wanted = {
        if (!pathsPending)
          for (final library in libraries)
            if (library.isOk) library.slug: (library.path, library.immutable),
      };
      for (final slug in _engineSources.keys.toList()) {
        if (wanted[slug] != _engineSources[slug]) await _unconfigure(slug);
      }
      for (final MapEntry(key: slug, value: source) in wanted.entries) {
        if (_engineSources.containsKey(slug)) continue;
        try {
          await configureEngineSource(
            slug: slug,
            dbPath: source.$1,
            immutable: source.$2,
          );
          _engineSources[slug] = source;
        } catch (e) {
          debugPrint('[AttachedLibraryRegistry] engine source $slug: $e');
        }
      }
      if (_lastEngineUse != null && _engineSources.isNotEmpty) {
        _scheduleIdleCheck();
      }
    });
  }

  Future<void> _unconfigure(String slug) async {
    if (!_engineSources.containsKey(slug)) return;
    try {
      await configureEngineSource(slug: slug, dbPath: null, immutable: false);
    } catch (e) {
      debugPrint('[AttachedLibraryRegistry] engine source $slug close: $e');
    }
    _engineSources.remove(slug);
  }

  /// נקרא בכל גישה למנוע. מסד שהמנוע לא נגע בו [idleTimeout] משוחרר בו,
  /// ונשאר מוגדר — המנוע יפתח אותו שוב בקריאה הבאה.
  void noteEngineUse() {
    _lastEngineUse = DateTime.now();
    if (_engineSources.isNotEmpty) _scheduleIdleCheck();
  }

  /// מסתיים אחרי כל שינוי שכבר נשלח למנוע — חיפוש שממתין לו לא יקרא מסד
  /// באמצע שחרור.
  Future<void> get engineSourcesSettled => _engineQueue;

  // הגדרה מחדש של אותו נתיב אינה סוגרת חיבור פתוח במנוע — רק null ואז הנתיב.
  Future<void> _releaseEngineFiles() => _enqueueEngine(() async {
    for (final MapEntry(key: slug, value: source)
        in _engineSources.entries.toList()) {
      try {
        await configureEngineSource(slug: slug, dbPath: null, immutable: false);
        await configureEngineSource(
          slug: slug,
          dbPath: source.$1,
          immutable: source.$2,
        );
      } catch (e) {
        debugPrint('[AttachedLibraryRegistry] engine source $slug release: $e');
        _engineSources.remove(slug);
      }
    }
  });

  /// הקורא מקבל את תוצאת הפעולה שלו; כשלה אינו עוצר את הפעולות שאחריה.
  Future<void> _enqueueEngine(Future<void> Function() action) {
    final result = _engineQueue.then((_) => action());
    _engineQueue = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  /// המאגר של מסד [slug], או null כשהמסד אינו תקין או שהקובץ אינו נגיש.
  Future<SeforimRepository?> repositoryFor(String slug) async {
    await startupGate();
    await waitForPortablePaths();
    final library = libraryFor(slug);
    if (library == null) return null;
    final open = _open[slug];
    if (open != null && open.path == library.path) {
      open.lastUsed = DateTime.now();
      _scheduleIdleCheck();
      return open.repository;
    }
    // גוף בלוק: callback שמחזיר את ה-Future שהוסר היה ממתין לעצמו לנצח.
    return _opening[slug] ??= _openLibrary(library).whenComplete(() {
      _opening.remove(slug);
    });
  }

  Future<SeforimRepository?> repositoryForSource(BookSource source) =>
      source is AttachedBookSource
      ? repositoryFor(source.slug)
      : Future.value();

  Future<SeforimRepository?> _openLibrary(AttachedLibrary library) async {
    if (!await _preflight(library)) return null;
    final database = MyDatabase.untrusted(
      library.path,
      immutable: library.immutable,
    );
    final repository = SeforimRepository(database);
    try {
      await repository.ensureInitialized();
      // ensureInitialized בולע כשלי קריאה — שאילתה מפורשת מאמתת שהקובץ נפתח.
      await database.capabilities;
    } catch (e) {
      debugPrint('[AttachedLibraryRegistry] open ${library.slug} failed: $e');
      database.retire();
      return null;
    }
    _closeEntry(library.slug);
    _open[library.slug] = _OpenLibrary(library.path, repository);
    _scheduleIdleCheck();
    return repository;
  }

  static Future<bool> _preflight(AttachedLibrary library) async {
    final path = library.path;
    try {
      return await openCheck(
        path,
        library.immutable,
      ).timeout(openTimeout, onTimeout: () => false);
    } catch (e) {
      debugPrint('[AttachedLibraryRegistry] preflight $path failed: $e');
      return false;
    }
  }

  @visibleForTesting
  static Future<bool> Function(String path, bool immutable) openCheck =
      _openCheckInIsolate;

  static Future<bool> _openCheckInIsolate(String path, bool immutable) =>
      Isolate.run(() {
        if (!File(path).existsSync()) return false;
        final db = openUntrustedReadOnlyDatabase(path, immutable: immutable);
        try {
          db.select('PRAGMA schema_version');
          return true;
        } finally {
          db.close();
        }
      });

  void _scheduleIdleCheck() {
    final timeout = idleTimeout;
    if (timeout == null || _idleTimer != null) return;
    _idleTimer = Timer.periodic(
      timeout ~/ 2,
      (_) => unawaited(closeIdle()),
    );
  }

  /// סוגר חיבורים שלא נוגעו בהם [idleTimeout]. המאגר נשאר רשום, והחיבור
  /// ייפתח מחדש בשאילתה הבאה. מסתיים כשהחיבורים שנסגרו כאן שחררו את הקבצים.
  @visibleForTesting
  Future<void> closeIdle({DateTime? now}) async {
    final timeout = idleTimeout;
    if (timeout == null) return;
    final closing = <Future<void>>[];
    final cutoff = (now ?? DateTime.now()).subtract(timeout);
    for (final MapEntry(key: slug, value: entry) in _open.entries) {
      if (entry.lastUsed.isBefore(cutoff) && entry.repository.database.isOpen) {
        final done = _closeIdleDatabase(entry.repository.database).catchError((
          Object e,
        ) {
          debugPrint('[AttachedLibraryRegistry] idle close: $e');
        });
        final previous = _idleClosing[slug];
        final allDone = previous == null
            ? done
            : Future.wait([previous, done]).then((_) {});
        _idleClosing[slug] = allDone;
        closing.add(done);
        unawaited(
          allDone.whenComplete(() {
            if (identical(_idleClosing[slug], allDone)) {
              _idleClosing.remove(slug);
            }
          }),
        );
      }
    }
    if (_lastEngineUse?.isBefore(cutoff) ?? false) {
      _lastEngineUse = null;
      unawaited(_releaseEngineFiles());
    }
    if (_lastEngineUse == null &&
        _open.values.every((e) => !e.repository.database.isOpen)) {
      _idleTimer?.cancel();
      _idleTimer = null;
    }
    await Future.wait(closing);
  }

  /// משחרר את הקובץ של [slug] — החיבור נסגר ונשכח. גישה הבאה פותחת מחדש.
  /// גם המנוע משחרר את הקובץ, עד הסנכרון הבא ([update] או [syncEngineSources]).
  Future<void> close(String slug) async {
    final workerClosed = AttachedFindRefWorker.instance.reset();
    _closeEntry(slug);
    await workerClosed;
    await _idleClosing[slug];
    if (_engineSyncEnabled) await _enqueueEngine(() => _unconfigure(slug));
  }

  /// סוגר את כל החיבורים (איפוס runtime, יציאה).
  Future<void> closeAll() async {
    final workerClosed = AttachedFindRefWorker.instance.reset();
    for (final slug in _open.keys.toList()) {
      _closeEntry(slug);
    }
    await workerClosed;
    await Future.wait(_idleClosing.values.toList());
    if (_engineSyncEnabled) {
      await _enqueueEngine(() async {
        for (final slug in _engineSources.keys.toList()) {
          await _unconfigure(slug);
        }
      });
    }
    _lastEngineUse = null;
    _idleTimer?.cancel();
    _idleTimer = null;
  }

  /// סוגר הכל ושוכח את הרשימה — הגישה הבאה קוראת אותה מחדש מההגדרות.
  Future<void> reset() async {
    await closeAll();
    _libraries = null;
    // המנוע אינו מאותחל מחדש באיפוס; בלי זה ספרי המסדים לא זמינים עד שינוי ברשימה.
    await syncEngineSources();
  }

  /// המאגרים שהחיבור שלהם פתוח כרגע — בלי לפתוח מסד שעדיין סגור.
  List<SeforimRepository> get openRepositories => [
    for (final entry in _open.values)
      if (entry.repository.database.isOpen) entry.repository,
  ];

  @visibleForTesting
  bool isOpen(String slug) => _open[slug]?.repository.database.isOpen ?? false;

  void _closeEntry(String slug) {
    final entry = _open.remove(slug);
    entry?.repository.database.retire();
  }

  static List<AttachedLibrary> _sorted(List<AttachedLibrary> libraries) =>
      [...libraries]..sort((a, b) => a.priority.compareTo(b.priority));
}
