import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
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

  static MarkerPendingChecks _store = MarkerPendingChecks();
  static Future<void>? _restored;
  static bool _sawLibraryLoad = false;

  @visibleForTesting
  static set pendingStore(MarkerPendingChecks store) {
    _store = store;
    _restored = null;
    _pendingKeys = {};
    _pendingAll = false;
    _sawLibraryLoad = false;
  }

  /// הבדיקות שרצות, בזו אחר זו, כדי ששתיים לא יכתבו על אותו סימון.
  static Future<void> _queue = Future.value();

  /// אחרי עדכון ספרייה או שינוי ספר: הספרים שהשתנו ([BookIdentity.keyOf]),
  /// או [all] בהורדה מלאה. הבדיקה רצה ב-[runPending], אחרי טעינת הספרייה.
  static void recordLibraryUpdate(
    Iterable<String> changedBookKeys, {
    required bool all,
  }) {
    final before = (_pendingKeys.length, _pendingAll);
    _pendingAll = _pendingAll || all;
    if (!_pendingAll) _pendingKeys.addAll(changedBookKeys);
    // ספרייה חדשה כולה: כל הספרים המסומנים, בלי לשמור אלפי מפתחות.
    if (_pendingKeys.length > _maxPendingKeys) _pendingAll = true;
    if (_pendingAll) _pendingKeys = {};
    if ((_pendingKeys.length, _pendingAll) != before) _persist();
  }

  static const int _maxPendingKeys = 1000;

  static bool get hasPending => _pendingAll || _pendingKeys.isNotEmpty;

  static void _persist() =>
      unawaited(_store.write((keys: Set.of(_pendingKeys), all: _pendingAll)));

  /// מצרף את מה שנשמר בהפעלה קודמת, פעם אחת.
  static Future<void> _restore() => _restored ??= _store.read().then((saved) {
    _pendingAll = _pendingAll || saved.all;
    if (_pendingAll) {
      _pendingKeys = {};
    } else {
      _pendingKeys.addAll(saved.keys);
    }
  });

  /// אחרי שהספרייה נטענה. הטעינה הראשונה (עליית התוכנה) אינה קוראת את הקובץ:
  /// בדיקה שנקטעה רצה בטעינה הבאה, או כשמסד המרקר נפתח לצורך אחר.
  static void afterLibraryReload() {
    if (!_sawLibraryLoad) {
      _sawLibraryLoad = true;
      MarkerDatabase.instance.whenOpened(() => unawaited(runPending()));
      if (!hasPending) return;
    }
    unawaited(runPending());
  }

  /// מריץ את מה שנרשם ב-[recordLibraryUpdate]. בלי עבודה — אינו נוגע בדבר.
  /// מה שלא נבדק (אין קטלוג, כשל) נשאר לפעם הבאה.
  static Future<void> runPending({MarkerLibraryCheck? check}) async {
    await _restore();
    if (!hasPending) return;
    final all = _pendingAll;
    final keys = _pendingKeys;
    _pendingAll = false;
    _pendingKeys = {};
    final done = await (check ?? MarkerLibraryCheck()).schedule(
      (_, book) => all || keys.contains(BookIdentity.keyOf(book)),
    );
    if (!done) {
      _pendingAll = _pendingAll || all;
      if (!_pendingAll) _pendingKeys.addAll(keys);
    }
    _persist();
  }

  /// אחרי ייבוא מהתוסף הישן: הספרים של הסימונים שיובאו.
  Future<void> afterLegacyImport(Iterable<MarkerHighlight> imported) {
    final books = {
      for (final mark in imported)
        if (!mark.pdf && mark.segments.any((s) => s.legacyId != null))
          (title: mark.bookTitle, uid: mark.bookUid),
    };
    if (books.isEmpty) return Future.value();
    return schedule((marked, _) => books.contains(marked));
  }

  /// מריץ את הבדיקה אחרי הבדיקות שכבר בתור. false — לא נבדק: אין קטלוג, או
  /// כשל שנרשם בלוג.
  Future<bool> schedule(
    bool Function(MarkerBookRef marked, TextBook book) include,
  ) {
    final run = _queue
        .then((_) => _verify(include))
        .then<bool>(
          (result) => result.checked,
          onError: (Object error, StackTrace stackTrace) {
            debugPrint('MarkerLibraryCheck: checking marks failed: $error');
            debugPrintStack(stackTrace: stackTrace, maxFrames: 5);
            return false;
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

  Future<({bool checked, List<MarkerHighlight> saved})> _verify(
    bool Function(MarkerBookRef marked, TextBook book) include,
  ) async {
    const none = <MarkerHighlight>[];
    final marked = await _repository.markedTextBooks();
    if (marked.isEmpty) return (checked: true, saved: none);
    final catalog = await _catalog();
    if (catalog == null) return (checked: false, saved: none);
    final relocated = <MarkerRelocated>[];
    final relink = <String, ({String title, String uid})>{};
    final done = <String>{};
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
      relocated.addAll(await _verifyBook(book, uid, catalog, relink));
    }
    return (
      checked: true,
      saved: await _repository.saveRelocated(relocated, relink: relink),
    );
  }

  /// הסימונים של [book] מול הטקסט שלו. סימון שמזהה ספרו התחלף או ששם ספרו
  /// השתנה נבדק רק כשהקטלוג מאשר, ומקושר ([relink]) רק כשכל הטקסט שלו נמצא.
  Future<List<MarkerRelocated>> _verifyBook(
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
    if (content.trim().isEmpty) return const [];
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
