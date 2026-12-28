import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/marker/models/marker_book_uid.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/repository/marker_repository.dart';
import 'package:otzaria/marker/services/marker_book_index.dart';
import 'package:otzaria/marker/services/marker_relocate.dart';
import 'package:otzaria/marker/storage/marker_database.dart';
import 'package:otzaria/marker/storage/marker_pending_checks.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/text_display/models/text_display_slot.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';

/// ספר כפי שנשמר בסימונים: כותרת ומזהה.
typedef MarkerBookRef = ({String title, String? uid});

/// בודק סימונים מול הטקסט החדש של ספריהם (עדכון, שינוי ספר, ייבוא): מיקום,
/// קישור לספר ועיצוב לרשימות, ב-isolate. הכתיבה היחידה שאינה של המשתמש.
class MarkerLibraryCheck {
  MarkerLibraryCheck({
    MarkerRepository? repository,
    Future<MarkerBookIndex?> Function()? catalog,
    Future<String> Function(TextBook book)? readText,
    Future<RenderSettings?> Function(TextBook book)? renderSettings,
  }) : _repository = repository ?? MarkerRepository(),
       _catalog = catalog ?? _libraryCatalog,
       _readText = readText ?? _readBookText,
       _renderSettings = renderSettings ?? _bookRenderSettings;

  final MarkerRepository _repository;
  final Future<MarkerBookIndex?> Function() _catalog;
  final Future<String> Function(TextBook book) _readText;
  final Future<RenderSettings?> Function(TextBook book) _renderSettings;

  static Future<MarkerBookIndex?> _libraryCatalog() async =>
      MarkerBookIndex.of(await DataRepository.instance.library);

  static Future<String> _readBookText(TextBook book) =>
      TextBookRepository(fileSystem: FileSystemData.instance)
          .getBookContent(book);

  /// תצוגת גוף הספר בהגדרות הנוכחיות, כמו בקורא; null כשאינה זמינה.
  static Future<RenderSettings?> _bookRenderSettings(TextBook book) async {
    try {
      var tanach = false;
      try {
        tanach = await FileSystemData.instance.isTanachBook(
          book.title,
          categoryId: book.categoryId,
          fileType: book.fileType,
        );
      } catch (_) {
        // בלי קטגוריה — כספר רגיל.
      }
      return RenderSettings.fromProfile(
        SettingsRepository().loadTextDisplayPolicy().resolve(
          TextDisplaySlot.root,
          isTanach: tanach,
        ),
      );
    } catch (error) {
      debugPrint('MarkerLibraryCheck: no display settings: $error');
      return null;
    }
  }

  /// מה שנרשם לבדיקה ועוד לא הסתיים; נשמר גם בקובץ ([MarkerPendingChecks]).
  static Set<String> _pendingKeys = {};
  static bool _pendingAll = false;

  /// מה שבבדיקה עכשיו: נשאר בקובץ עד שהבדיקה מסתיימת, כדי שסגירה באמצע
  /// לא תאבד אותו.
  static Set<String> _runningKeys = {};
  static bool _runningAll = false;

  /// מתוך מה שנרשם: ספרים שהטקסט שלהם לא התחלף, ורק סימון בהם נבדק שוב.
  static final Set<String> _recheckKeys = {};

  static final _WaitingChanges _waiting = _WaitingChanges();

  /// מודיע כשספרים נרשמו לבדיקה או כשהבדיקה שלהם הסתיימה ([isWaiting]).
  static Listenable get waitingChanges => _waiting;

  /// האם הטקסט של הספר [bookUid] אולי התחלף, וסימוניו עוד לא נבדקו מולו. בדיקה
  /// שנכשלה משאירה את הספר בהמתנה. ספר בלי מזהה ממתין עם כל האחרים.
  static bool isWaiting(String? bookUid) {
    if (_pendingAll || _runningAll) return true;
    bool holds(String key) =>
        !_recheckKeys.contains(key) &&
        (_pendingKeys.contains(key) || _runningKeys.contains(key));
    if (bookUid != null) return holds(splitMarkerBookUid(bookUid).uid);
    return _pendingKeys.followedBy(_runningKeys).any(holds);
  }

  /// מה שנשאר מהפעלה קודמת כבר ידוע ל-[isWaiting].
  static Future<void> get restored => _restore();

  static MarkerPendingChecks _store = MarkerPendingChecks();
  static Future<void>? _restored;
  static bool _watchingOpen = false;

  @visibleForTesting
  static set pendingStore(MarkerPendingChecks store) {
    _store = store;
    _restored = null;
    _pendingKeys = {};
    _pendingAll = false;
    _runningKeys = {};
    _runningAll = false;
    _recheckKeys.clear();
    _watchingOpen = false;
  }

  /// הבדיקות שרצות, בזו אחר זו, כדי ששתיים לא יכתבו על אותו סימון.
  static Future<void> _queue = Future.value();

  /// הספרייה נטענה: ספרים שתוכנם השתנה מכל מקור (עדכון, תיקייה אישית, מסד
  /// מצורף) נרשמים, ומה שנרשם נבדק. [startupDone] — בטעינה הראשונה של החלון.
  static void libraryLoaded(LibraryState state, {Future<void>? startupDone}) {
    recordLibraryUpdate({
      for (final book in [
        ...?state.changedBooksToIndex,
        ...?state.newBooksToIndex,
      ])
        BookIdentity.keyOf(book),
    }, all: false);
    if (startupDone == null) {
      afterLibraryReload(firstLoad: false);
    } else {
      // בעלייה — רק אחרי עבודת העלייה, ובלי לקרוא את קובץ הבדיקות.
      unawaited(startupDone.then((_) => afterLibraryReload(firstLoad: true)));
    }
  }

  /// אחרי עדכון ספרייה או שינוי ספר: הספרים שהשתנו ([BookIdentity.keyOf]),
  /// או [all] בהורדה מלאה. הבדיקה רצה ב-[runPending], אחרי טעינת הספרייה.
  static void recordLibraryUpdate(
    Iterable<String> changedBookKeys, {
    required bool all,
  }) {
    final before = (_pendingKeys.length, _pendingAll);
    _recheckKeys.removeAll(changedBookKeys);
    _add(changedBookKeys, all: all);
    if ((_pendingKeys.length, _pendingAll) != before) _persist();
    _waiting.changed();
  }

  static void _add(Iterable<String> keys, {required bool all}) {
    _pendingAll = _pendingAll || all;
    if (!_pendingAll) _pendingKeys.addAll(keys);
    // ספרייה חדשה כולה: כל הספרים המסומנים, בלי לשמור אלפי מפתחות.
    if (_pendingKeys.length > _maxPendingKeys) _pendingAll = true;
    if (_pendingAll) _pendingKeys = {};
  }

  static const int _maxPendingKeys = 1000;

  static bool get hasPending => _pendingAll || _pendingKeys.isNotEmpty;

  /// הקובץ מצורף קודם, כדי שמה שנשמר בהפעלה קודמת לא יידרס לפני שנקרא.
  static void _persist() {
    final store = _store;
    _persisted = _persisted.then((_) => _restore()).then((_) {
      final all = _pendingAll || _runningAll;
      return store.write((
        keys: all ? <String>{} : {..._pendingKeys, ..._runningKeys},
        all: all,
      ));
    });
  }

  static Future<void> _persisted = Future.value();

  /// השמירות לקובץ הסתיימו.
  @visibleForTesting
  static Future<void> get persisted => _persisted;

  /// מצרף את מה שנשמר בהפעלה קודמת, פעם אחת.
  static Future<void> _restore() => _restored ??= _store.read().then((saved) {
    _recheckKeys.removeAll(saved.keys);
    _add(saved.keys, all: saved.all);
    _waiting.changed();
  });

  /// אחרי שהספרייה נטענה. [firstLoad] — טעינת החלון בעליית התוכנה: אינה קוראת
  /// את הקובץ. בדיקה שנקטעה רצה בטעינה הבאה, או כשמסד המרקר נפתח לצורך אחר.
  static void afterLibraryReload({required bool firstLoad}) {
    if (!_watchingOpen) {
      _watchingOpen = true;
      MarkerDatabase.instance.whenOpened(() => unawaited(runPending()));
    }
    if (firstLoad && !hasPending) return;
    unawaited(runPending());
  }

  /// מריץ את מה שנרשם ב-[recordLibraryUpdate]. בלי עבודה — אינו נוגע בדבר.
  /// מה שלא נבדק (אין קטלוג, כשל, סימון שנערך בזמן הבדיקה) נשאר לפעם הבאה.
  static Future<void> runPending({MarkerLibraryCheck? check}) async {
    await _restore();
    // סימון שנערך בזמן הבדיקה נבדק שוב מיד, פעם אחת.
    for (var round = 0; round < 2 && hasPending; round++) {
      if (_runningAll || _runningKeys.isNotEmpty) return;
      _runningAll = _pendingAll;
      _runningKeys = _pendingKeys;
      _pendingAll = false;
      _pendingKeys = {};
      final all = _runningAll;
      final keys = _runningKeys;
      final result = await (check ?? MarkerLibraryCheck())._schedule(
        (_, book) => all || keys.contains(BookIdentity.keyOf(book)),
      );
      _runningAll = false;
      _runningKeys = {};
      if (result == null) {
        _add(keys, all: all);
        _persist();
        return;
      }
      _recheckKeys.removeAll(keys);
      _add(result, all: false);
      _persist();
      _waiting.changed();
    }
  }

  /// אחרי ייבוא (מהתוסף הישן, מגיבוי) או שינוי גבולות: הסימונים אולי נעשו
  /// בספרייה אחרת, ונבדקים מול הטקסט כאן.
  Future<void> afterImport(Iterable<MarkerHighlight> imported) {
    final books = {
      for (final mark in imported)
        if (!mark.pdf) (title: mark.bookTitle, uid: mark.bookUid),
    };
    if (books.isEmpty) return Future.value();
    return schedule((marked, _) => books.contains(marked));
  }

  /// מריץ את הבדיקה אחרי הבדיקות שכבר בתור. false — לא נבדק: אין קטלוג, או
  /// כשל שנרשם בלוג.
  Future<bool> schedule(
    bool Function(MarkerBookRef marked, TextBook book) include,
  ) async {
    final retry = await _schedule(include);
    if (retry == null) return false;
    if (retry.isNotEmpty) {
      // הטקסט לא התחלף, ולכן ספר שלא המתין קודם אינו נכנס להמתנה.
      _recheckKeys.addAll(retry.where((key) => !isWaiting(key)));
      _add(retry, all: false);
      _persist();
    }
    return true;
  }

  /// הספרים שיש לבדוק שוב, או null כשלא נבדק דבר.
  Future<Set<String>?> _schedule(
    bool Function(MarkerBookRef marked, TextBook book) include,
  ) {
    final run = _queue
        .then((_) => _verify(include))
        .then<Set<String>?>(
          (result) => result.checked ? result.retry : null,
          onError: (Object error, StackTrace stackTrace) {
            debugPrint('MarkerLibraryCheck: checking marks failed: $error');
            debugPrintStack(stackTrace: stackTrace, maxFrames: 5);
            return null;
          },
        );
    _queue = run;
    return run;
  }

  /// הבדיקות שבתור הסתיימו.
  @visibleForTesting
  static Future<void> get settled => _queue;

  /// בודק את סימוני הספרים ש-[include] בוחר, ומחזיר את מה שנשמר.
  Future<List<MarkerHighlight>> verify(
    bool Function(MarkerBookRef marked, TextBook book) include,
  ) async => (await _verify(include)).saved;

  Future<({bool checked, List<MarkerHighlight> saved, Set<String> retry})>
  _verify(
    bool Function(MarkerBookRef marked, TextBook book) include,
  ) async {
    const none = <MarkerHighlight>[];
    final marked = await _repository.markedTextBooks();
    if (marked.isEmpty) return (checked: true, saved: none, retry: <String>{});
    final catalog = await _catalog();
    if (catalog == null) {
      return (checked: false, saved: none, retry: <String>{});
    }
    final relocated = <MarkerRelocated>[];
    final relink = <String, ({String title, String uid})>{};
    final done = <String>{};
    final retry = <String>{};
    final bookOf = <String, String>{};
    for (final entry in marked) {
      final book = catalog.find(
        entry.title,
        entry.uid,
        bookSource: entry.source,
      );
      if (book is! TextBook) continue;
      if (!include((title: entry.title, uid: entry.uid), book)) continue;
      final uid = markerBookUidOf(book);
      if (!done.add('${book.title}\u0000$uid')) continue;
      final key = BookIdentity.keyOf(book);
      final found = await _verifyBook(book, uid, catalog, relink);
      if (found == null) {
        retry.add(key);
        continue;
      }
      for (final mark in found) {
        bookOf[mark.id] = key;
      }
      relocated.addAll(found);
    }
    final saved = await _repository.saveRelocated(
      relocated,
      relink: relink,
      onSkipped: (id) => retry.add(bookOf[id]!),
    );
    return (checked: true, saved: saved, retry: retry);
  }

  /// הסימונים של [book] מול הטקסט שלו; null כשהקריאה נכשלה. סימון שמזהה ספרו
  /// התחלף או שמו השתנה נבדק רק כשהקטלוג מאשר, ומקושר רק כשכל הטקסט נמצא.
  Future<List<MarkerRelocated>?> _verifyBook(
    TextBook book,
    String uid,
    MarkerBookIndex catalog,
    Map<String, ({String title, String uid})> relink,
  ) async {
    final source = markerBookSourceOf(book);
    final loaded = [
      ...await _repository.loadBook(bookTitle: book.title, bookUid: uid),
      if (markerStableUid(uid))
        ...await _repository.loadRenamed(bookTitle: book.title, bookUid: uid),
    ];
    final marks = <MarkerRelocateInput>[];
    final linking = <String>{};
    for (final mark in loaded) {
      final match = markerBookMatch(
        mark.bookUid,
        uid,
        markSource: mark.bookSource,
        bookSource: source,
        markTitle: mark.bookTitle,
        bookTitle: book.title,
      );
      final checked = switch (match) {
        MarkerBookMatch.same => true,
        MarkerBookMatch.movedId || MarkerBookMatch.renamed => catalog.confirms(
          mark,
          bookTitle: book.title,
          bookUid: uid,
        ),
        MarkerBookMatch.other => false,
      };
      if (!checked) continue;
      if (match != MarkerBookMatch.same) linking.add(mark.id);
      marks.add((
        id: mark.id,
        version: mark.version,
        segments: [for (final s in mark.segments) s.toJson()],
      ));
    }
    if (marks.isEmpty) return const [];
    final content = await _readText(book);
    // טקסט ריק הוא קריאה שנכשלה, ולא ספר שכל סימוניו אבדו.
    if (content.trim().isEmpty) return null;
    final needsHtml = loaded.any(
      (mark) => mark.segments.any((segment) => segment.html == null),
    );
    final result = await _relocate(
      marks,
      content,
      relink: linking,
      settings: needsHtml ? await _renderSettings(book) : null,
      bookId: book.title,
    );
    for (final mark in result) {
      if (linking.contains(mark.id)) {
        relink[mark.id] = (title: book.title, uid: uid);
      }
    }
    return result;
  }

  /// סטטית, כדי שה-isolate יקבל רק את הנתונים ולא את המאגר.
  static Future<List<MarkerRelocated>> _relocate(
    List<MarkerRelocateInput> marks,
    String content, {
    required Set<String> relink,
    required RenderSettings? settings,
    required String bookId,
  }) => Isolate.run(
    () => relocateMarkerBook(
      marks,
      content,
      relink: relink,
      settings: settings,
      bookId: bookId,
    ),
    debugName: 'MarkerRelocate',
  );
}

class _WaitingChanges extends ChangeNotifier {
  void changed() => notifyListeners();
}
