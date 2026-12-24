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
import 'package:otzaria/models/books.dart';

/// ספר כפי שנשמר בסימונים: כותרת ומזהה.
typedef MarkerBookRef = ({String title, String? uid});

/// בודק סימונים מול הטקסט החדש של ספריהם, אחרי עדכון ספרייה או ייבוא מהתוסף
/// הישן, ושומר מיקום חדש לפסקה שזזה. ההתאמה רצה ב-isolate.
class MarkerLibraryCheck {
  MarkerLibraryCheck({
    MarkerRepository? repository,
    Future<MarkerBookIndex?> Function()? catalog,
    Future<String> Function(TextBook book)? readText,
  }) : _repository = repository ?? MarkerRepository(),
       _catalog = catalog ?? _libraryCatalog,
       _readText = readText ?? _readBookText;

  final MarkerRepository _repository;
  final Future<MarkerBookIndex?> Function() _catalog;
  final Future<String> Function(TextBook book) _readText;

  static Future<MarkerBookIndex?> _libraryCatalog() async =>
      MarkerBookIndex.of(await DataRepository.instance.library);

  static Future<String> _readBookText(TextBook book) =>
      TextBookRepository(fileSystem: FileSystemData.instance)
          .getBookContent(book);

  /// מה שעדכון ספרייה שינה, עד שהספרייה נטענת מחדש. בזיכרון בלבד.
  static Set<String> _pendingKeys = {};
  static bool _pendingAll = false;

  /// הבדיקות שרצות, בזו אחר זו, כדי ששתיים לא יכתבו על אותו סימון.
  static Future<void> _queue = Future.value();

  /// אחרי עדכון ספרייה: הספרים שהשתנו ([BookIdentity.keyOf]), או [all]
  /// בהורדה מלאה. הבדיקה רצה ב-[runPending], אחרי שהספרייה נטענה מחדש.
  static void recordLibraryUpdate(
    Iterable<String> changedBookKeys, {
    required bool all,
  }) {
    _pendingAll = _pendingAll || all;
    if (!_pendingAll) _pendingKeys.addAll(changedBookKeys);
  }

  static bool get hasPending => _pendingAll || _pendingKeys.isNotEmpty;

  /// מריץ את מה שנרשם ב-[recordLibraryUpdate]. בלי עבודה — אינו נוגע בדבר.
  static Future<void> runPending({MarkerLibraryCheck? check}) {
    if (!hasPending) return Future.value();
    final all = _pendingAll;
    final keys = _pendingKeys;
    _pendingAll = false;
    _pendingKeys = {};
    return (check ?? MarkerLibraryCheck()).schedule(
      (_, book) => all || keys.contains(BookIdentity.keyOf(book)),
    );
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

  /// מריץ את [verify] אחרי הבדיקות שכבר בתור. כשל נרשם בלוג ואינו עוצר דבר.
  Future<void> schedule(
    bool Function(MarkerBookRef marked, TextBook book) include,
  ) {
    final run = _queue
        .then((_) => verify(include))
        .then<void>(
          (_) {},
          onError: (Object error, StackTrace stackTrace) {
            debugPrint('MarkerLibraryCheck: checking marks failed: $error');
            debugPrintStack(stackTrace: stackTrace, maxFrames: 5);
          },
        );
    return _queue = run;
  }

  /// הבדיקות שבתור הסתיימו.
  @visibleForTesting
  static Future<void> get settled => _queue;

  /// בודק את סימוני הספרים ש-[include] בוחר, ומחזיר את מה שנשמר.
  Future<List<MarkerHighlight>> verify(
    bool Function(MarkerBookRef marked, TextBook book) include,
  ) async {
    final marked = await _repository.markedTextBooks();
    if (marked.isEmpty) return const [];
    final catalog = await _catalog();
    if (catalog == null) return const [];
    final relocated = <MarkerRelocated>[];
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
      relocated.addAll(await _verifyBook(book, uid));
    }
    return _repository.saveRelocated(relocated);
  }

  Future<List<MarkerRelocated>> _verifyBook(TextBook book, String uid) async {
    final marks = [
      for (final mark in await _repository.loadBook(
        bookTitle: book.title,
        bookUid: uid,
      ))
        // רק סימון של הספר הזה בוודאות; מזהה שהתחלף נבדק בקורא.
        if (markerBookMatch(
              mark.bookUid,
              uid,
              markSource: mark.bookSource,
              bookSource: markerBookSourceOf(book),
              markTitle: mark.bookTitle,
              bookTitle: book.title,
            ) ==
            MarkerBookMatch.same)
          (
            id: mark.id,
            version: mark.version,
            segments: [for (final s in mark.segments) s.toJson()],
          ),
    ];
    if (marks.isEmpty) return const [];
    final content = await _readText(book);
    // טקסט ריק הוא קריאה שנכשלה, ולא ספר שכל סימוניו אבדו.
    if (content.trim().isEmpty) return const [];
    return _relocate(marks, content);
  }

  /// סטטית, כדי שה-isolate יקבל רק את הנתונים ולא את המאגר.
  static Future<List<MarkerRelocated>> _relocate(
    List<MarkerRelocateInput> marks,
    String content,
  ) => Isolate.run(
    () => relocateMarkerBook(marks, content),
    debugName: 'MarkerRelocate',
  );
}
