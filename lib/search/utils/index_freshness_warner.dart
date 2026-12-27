import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';

/// אזהרה לא-חוסמת על דריפט תוכן בין ספר לאינדקס החיפוש.
///
/// תוצאת חיפוש נפתחת תמיד (הזהות כבר אומתה במסלול הפתיחה); אם חתימת
/// הטקסט באינדקס אינה תואמת את תוכן הספר, מוצגת הצעה לעדכן את האינדקס —
/// בלי לחסום דבר. ההשוואה היא מול חתימת הטקסט-בלבד (`textHash`), שאינה
/// נפסלת משינויי metadata כמו הסדר הקטלוגי (issue #828).
///
/// The signature is the user index's stamp of the book (an official book
/// is updated from seforim.db by the engine itself and is never checked).
class IndexFreshnessWarner {
  IndexFreshnessWarner._();

  static final IndexFreshnessWarner instance = IndexFreshnessWarner._();

  /// הספק שמולו רצים — מוחלף בבדיקות בספק מזויף.
  @visibleForTesting
  TantivyDataProvider Function() providerResolver = () =>
      TantivyDataProvider.instance;

  /// השוואת ספר-מול-חתימה, מוזרקת בבדיקות שאין להן DB חי לטעינת הטקסט.
  /// מסלול קריאת החתימה, ה-revision והמטמון נשאר אמיתי גם אז.
  @visibleForTesting
  Future<bool> Function(Book book, BigInt indexHash)? debugBookVerifier;

  /// הצגת האזהרה, מוזרקת בבדיקות. null = UiSnack.
  @visibleForTesting
  void Function(String message)? debugNotifier;

  @visibleForTesting
  void Function({
    required String message,
    required String actionLabel,
    required VoidCallback onAction,
    required UiSnackActionPlacement actionPlacement,
    AppWindowKeys? window,
  })?
  debugActionNotifier;

  /// הבדיקה האחרונה לכל מפתח, כולל דריפט שטרם נמסר למנהל האינדוקס.
  final Map<String, _CheckedRevision> _checkedRevisionByKey = {};

  /// בדיקות שכבר רצות, לפי מפתח+revision+דור — שתי פתיחות של אותו ספר
  /// חולקות ריצה אחת במקום לגבב אותו פעמיים ולהזהיר פעמיים.
  final Map<String, Future<void>> _inFlightByKey = {};
  ValueNotifier<bool>? _hookedIsIndexing;
  int? _engineGeneration;
  Future<Library>? _libraryGeneration;

  /// מונה שעולה בכל פסילת מטמון. זהויות ה-Future אינן מספיקות: מעבר
  /// isIndexing מאפס את המטמון בלי לשנות אף אחת מהן.
  int _invalidationToken = 0;

  /// ראה [SeforimBackend.leavesOutBooksOf]; מוחלף בבדיקות.
  @visibleForTesting
  String? Function() leftOutResolver = _leftOutOfBackend;

  static String? _leftOutOfBackend() =>
      SeforimBackend.instance.leavesOutBooksOf;

  /// גרסת הספרייה שההודעה עליה כבר הוצגה.
  String? _shownLeftOut;

  /// כשהעדכון האוטומטי כבוי, ספרים שהשתנו בעדכון ספרייה חסרים בתוצאות עד
  /// שהמשתמש מעדכן. ההודעה מוצגת פעם אחת לכל עדכון ספרייה.
  void warnIfBooksLeftOut({
    IndexingBloc? indexingBloc,
    AppWindowKeys? window,
  }) {
    final leftOut = leftOutResolver();
    if (leftOut == null ||
        leftOut == _shownLeftOut ||
        indexingBloc == null ||
        providerResolver().isIndexing.value) {
      return;
    }
    _shownLeftOut = leftOut;
    (debugActionNotifier ?? UiSnack.showWithAction)(
      message: LibraryMessages.booksLeftOutOfSearch,
      actionLabel: LibraryMessages.updateSearchIndex,
      actionPlacement: UiSnackActionPlacement.belowMessage,
      window: window ?? AppWindowKeys.current,
      onAction: () async {
        final library = await DataRepository.instance.library;
        if (!indexingBloc.isClosed) indexingBloc.add(StartIndexing(library));
      },
    );
  }

  @visibleForTesting
  void resetForTesting() {
    leftOutResolver = _leftOutOfBackend;
    _shownLeftOut = null;
    _checkedRevisionByKey.clear();
    _inFlightByKey.clear();
    _hookedIsIndexing?.removeListener(_invalidate);
    _hookedIsIndexing = null;
    _engineGeneration = null;
    _libraryGeneration = null;
    _invalidationToken = 0;
    providerResolver = () => TantivyDataProvider.instance;
    debugBookVerifier = null;
    debugIndexHash = null;
    debugNotifier = null;
    debugActionNotifier = null;
  }

  void _invalidate() {
    _invalidationToken++;
    _checkedRevisionByKey.clear();
  }

  /// reopen reloads the provider's indexed books, ורענון ספרייה את
  /// `DataRepository.instance.library` — התחלפות של אחד מהם פוסלת את כל
  /// מה שנבדק מול הדור הקודם.
  void _invalidateOnGenerationChange(
    int engineGeneration,
    Future<Library> libraryGeneration,
  ) {
    if (engineGeneration == _engineGeneration &&
        identical(libraryGeneration, _libraryGeneration)) {
      return;
    }
    _engineGeneration = engineGeneration;
    _libraryGeneration = libraryGeneration;
    _invalidate();
  }

  /// בודק ספר פעם אחת לכל שילוב של מפתח-אינדקס ו-revision של המקור,
  /// ומזהיר על אי-התאמה ודאית. לעולם אינו זורק — כשל אימות אינו מפריע
  /// לפתיחת התוצאה, ואינו נצרב כדי שהבדיקה תנוסה שוב בפתיחה הבאה.
  /// עם [indexingBloc], אי־התאמה גם נשמרת להחלפה ומרעננת את החיווי בלי
  /// להתחיל אינדוקס.
  Future<void> warnIfContentDrifted(
    Book book, {
    IndexingBloc? indexingBloc,
    AppWindowKeys? window,
  }) async {
    final notificationWindow = window ?? AppWindowKeys.current;
    final provider = providerResolver();
    _hookIndexingInvalidation(provider);
    // אינדקס שנמצא באמצע בנייה אינו בסיס להשוואה: חלק מהמסמכים כבר
    // הוחלפו וחלק לא. אין בדיקה ואין כתיבה למטמון — הפתיחה הבאה, אחרי
    // סיום האינדוקס, תבדוק מחדש.
    if (provider.isIndexing.value) return;

    // צילום הדור *לפני* כל await: אינדקס שנפתח מחדש, ספרייה שהתרעננה או
    // ריצת אינדוקס בזמן ההמתנה הופכים את התוצאה הזו ללא-רלוונטית, גם אם
    // שום בדיקה אחרת לא נכנסה בינתיים כדי להבחין בכך.
    final engineGeneration = provider.indexedFilePathsGeneration;
    final libraryGeneration = DataRepository.instance.library;
    _invalidateOnGenerationChange(engineGeneration, libraryGeneration);
    final token = _invalidationToken;

    final key = BookIdentity.indexedFilePath(book);
    try {
      // ה-revision מזהה שינוי בקובץ המקור עצמו: ספר file-backed נקרא
      // ישירות מהדיסק, ואין רענון ספרייה שיסמן עריכה חיצונית שלו.
      final revision = await _sourceRevision(book);
      if (_checkedRevisionByKey[key]?.revision != revision) {
        final runKey = '$key|$revision|$token';
        final running = _inFlightByKey[runKey];
        if (running != null) {
          // גם הקורא המצטרף ממתין בתוך ה-try, כדי שכשל בריצה המשותפת
          // יטופל כאן ולא יהפוך לשגיאה אסינכרונית לא מטופלת.
          await running;
        } else {
          final run = _checkAndWarn(
            book: book,
            key: key,
            revision: revision,
            token: token,
            provider: provider,
            engineGeneration: engineGeneration,
            libraryGeneration: libraryGeneration,
            indexingBloc: indexingBloc,
            window: notificationWindow,
          );
          _inFlightByKey[runKey] = run;
          try {
            await run;
          } finally {
            if (identical(_inFlightByKey[runKey], run)) {
              _inFlightByKey.remove(runKey);
            }
          }
        }
      }

      await _deferIfNeeded(
        book: book,
        key: key,
        revision: revision,
        token: token,
        provider: provider,
        engineGeneration: engineGeneration,
        libraryGeneration: libraryGeneration,
        indexingBloc: indexingBloc,
      );
    } catch (error) {
      debugPrint('אימות טריות האינדקס נכשל עבור "${book.title}": $error');
    }
  }

  Future<void> _checkAndWarn({
    required Book book,
    required String key,
    required String revision,
    required int token,
    required TantivyDataProvider provider,
    required int engineGeneration,
    required Future<Library> libraryGeneration,
    required IndexingBloc? indexingBloc,
    required AppWindowKeys window,
  }) async {
    final indexHash = await (debugIndexHash ?? _indexTextHash)(key);
    if (indexHash == null) return;
    final matches = await (debugBookVerifier ?? _bookMatches)(book, indexHash);
    final library = !matches && indexingBloc != null && !indexingBloc.isClosed
        ? await libraryGeneration
        : null;

    // קובץ מקור שנערך בזמן האימות: התוצאה שייכת לתוכן שכבר איננו — לא
    // נצרבת ולא מוצגת; הפתיחה הבאה תבדוק את ה-revision החדש.
    if (await _sourceRevision(book) != revision) return;

    // אין await בין הבדיקה הזו לבין ההצגה/הכתיבה למטמון.
    if (!_generationUnchanged(
      provider,
      token,
      engineGeneration,
      libraryGeneration,
    )) {
      return;
    }
    final checked = _CheckedRevision(
      revision,
      needsReindex: !matches,
    );
    _checkedRevisionByKey[key] = checked;
    if (!matches) {
      if (debugNotifier != null) {
        debugNotifier!(LibraryMessages.searchResultContentDrifted);
      } else if (library == null ||
          indexingBloc == null ||
          indexingBloc.isClosed) {
        UiSnack.show(
          LibraryMessages.searchResultContentDrifted,
          window: window,
        );
      } else {
        var requested = false;
        bool isCurrent() =>
            !indexingBloc.isClosed &&
            identical(
              DataRepository.instance.libraryCacheIdentity,
              libraryGeneration,
            ) &&
            provider.indexedFilePathsGeneration == engineGeneration;

        Future<bool> stillNeedsUpdate() async {
          try {
            final hash = await (debugIndexHash ?? _indexTextHash)(key);
            if (!isCurrent()) return false;
            if (hash == null) return false;
            final matches = await (debugBookVerifier ?? _bookMatches)(
              book,
              hash,
            );
            return !matches;
          } catch (error) {
            debugPrint('אימות חוזר של טריות האינדקס נכשל: $error');
            return true;
          }
        }

        FutureOr<bool> shouldRun() =>
            token == _invalidationToken ? true : stillNeedsUpdate();

        (debugActionNotifier ?? UiSnack.showWithAction)(
          message: LibraryMessages.searchResultContentDrifted,
          actionLabel: LibraryMessages.updateSearchIndex,
          actionPlacement: UiSnackActionPlacement.belowMessage,
          window: window,
          onAction: () {
            if (requested || !isCurrent()) return;
            requested = true;
            // הבקשה תחומה לספר שהשתנה; המאגר מצרף גם החלפות שכבר ממתינות.
            indexingBloc.add(
              RunIndexing(
                library,
                books: const [],
                changedBooks: [book],
                isCurrent: isCurrent,
                shouldRun: shouldRun,
              ),
            );
            checked.needsReindex = false;
          },
        );
      }
    }
  }

  Future<void> _deferIfNeeded({
    required Book book,
    required String key,
    required String revision,
    required int token,
    required TantivyDataProvider provider,
    required int engineGeneration,
    required Future<Library> libraryGeneration,
    required IndexingBloc? indexingBloc,
  }) async {
    if (indexingBloc == null || indexingBloc.isClosed) return;
    final checked = _checkedRevisionByKey[key];
    if (checked == null ||
        checked.revision != revision ||
        !checked.needsReindex) {
      return;
    }

    final library = await libraryGeneration;
    if (await _sourceRevision(book) != revision) return;
    if (!_generationUnchanged(
          provider,
          token,
          engineGeneration,
          libraryGeneration,
        ) ||
        indexingBloc.isClosed ||
        !identical(_checkedRevisionByKey[key], checked) ||
        !checked.needsReindex) {
      return;
    }

    // בלי await בין המסירה לסימונה: קורא אחר לא ישלח אותה שוב.
    indexingBloc.add(DeferIndexing(library, changedBooks: [book]));
    checked.needsReindex = false;
  }

  /// חתימת המקור של הספר: נתיב + זמן שינוי + גודל, כשיש קובץ מקור.
  /// מחרוזת ריקה לספר שכל תוכנו ב-DB — שינוי בו מגיע דרך רענון ספרייה,
  /// שממילא מאפס את המטמון.
  Future<String> _sourceRevision(Book book) async {
    final path = book is TextBook
        ? book.filePath
        : (book is FileBook ? book.path : null);
    if (path == null || path.isEmpty) return '';
    try {
      final stat = await File(path).stat();
      if (stat.type == FileSystemEntityType.notFound) return '';
      return '$path|${stat.modified.millisecondsSinceEpoch}|${stat.size}';
    } on FileSystemException {
      return '';
    }
  }

  bool _generationUnchanged(
    TantivyDataProvider provider,
    int token,
    int engineGeneration,
    Future<Library> libraryGeneration,
  ) =>
      token == _invalidationToken &&
      // אינדוקס שהתחיל בזמן ההמתנה אינו מנפיק מעבר שה-token יתפוס אם הוא
      // עדיין פעיל — הערך עצמו הוא התנאי.
      !provider.isIndexing.value &&
      provider.indexedFilePathsGeneration == engineGeneration &&
      identical(DataRepository.instance.library, libraryGeneration);

  /// סוף ריצת אינדוקס משנה את תוכן האינדקס; המאזין מאפס על כל מעבר, כך
  /// שגם ספר "לא ניתן לאימות" נבדק מחדש אחרי בנייה חדשה.
  void _hookIndexingInvalidation(TantivyDataProvider provider) {
    if (identical(_hookedIsIndexing, provider.isIndexing)) return;
    _hookedIsIndexing?.removeListener(_invalidate);
    _hookedIsIndexing = provider.isIndexing..addListener(_invalidate);
  }

  /// The text hash the user index stamped for [key]; null for an official
  /// book or one without a stamp (nothing to compare).
  Future<BigInt?> _indexTextHash(String key) async =>
      (await providerResolver().indexWriter()).getBookTextHash(key);

  /// The index's text hash of a key, injected in tests.
  @visibleForTesting
  Future<BigInt?> Function(String key)? debugIndexHash;

  Future<bool> _bookMatches(Book book, BigInt indexHash) => IndexingRepository(
    providerResolver(),
  ).textBookContentMatchesIndex(book, indexHash);
}

class _CheckedRevision {
  _CheckedRevision(this.revision, {required this.needsReindex});

  final String revision;
  bool needsReindex;
}
