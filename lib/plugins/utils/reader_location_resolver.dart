import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/utils/text/ref_helper.dart';
import 'package:otzaria/plugins/models/plugin_book_identity.dart';

/// Snapshot של מיקום הקריאה הנוכחי
///
/// מכיל את כל המידע הדרוש כדי לזהות את המיקום המדויק בקורא
class ReaderLocationSnapshot {
  final String? currentBook;
  final String? currentBookId;

  /// מזהה ספר יציב חוצה-ספקים ([PluginBookIdentity.uidOf]). מומלץ לתוספים
  /// לאחסן אותו במקום כותרת, שאינה מובטחת ייחודית או יציבה.
  final String? bookUid;
  final int? currentId;
  final String? currentType;
  final String? currentSource;
  final int currentIndex;
  final String? currentRef;

  const ReaderLocationSnapshot({
    required this.currentBook,
    required this.currentBookId,
    this.bookUid,
    required this.currentId,
    required this.currentType,
    this.currentSource,
    required this.currentIndex,
    required this.currentRef,
  });

  /// יוצר signature ייחודי למיקום זה.
  /// כולל currentId ו-currentType כדי ששני ספרים בעלי אותו שם לא יתנגשו.
  String signature() =>
      '${currentId ?? ''}|${currentType ?? ''}|'
      '${currentBook ?? ''}|$currentIndex|${currentRef ?? ''}';

  /// ממיר ל-JSON לשליחה לתוספים
  Map<String, dynamic> toJson() => {
    'currentBook': currentBook,
    'currentBookId': currentBookId,
    'bookUid': bookUid,
    'currentId': currentId,
    'currentType': currentType,
    'currentSource': currentSource,
    'currentIndex': currentIndex,
    'currentRef': currentRef,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReaderLocationSnapshot &&
          runtimeType == other.runtimeType &&
          signature() == other.signature();

  @override
  int get hashCode => signature().hashCode;
}

/// פותר את מיקום הקריאה הנוכחי מטאב נתון
///
/// פונקציה מרכזית אחת שמשמשת גם את reader.getCurrentRef
/// וגם את האירוע reader.current_ref_changed
Future<ReaderLocationSnapshot?> resolveReaderLocation(
  OpenedTab? currentTab,
) async {
  if (currentTab == null) {
    return null;
  }

  if (currentTab is TextBookTab) {
    return await _resolveTextBookLocation(currentTab);
  }

  if (currentTab is PdfBookTab) {
    return _resolvePdfBookLocation(currentTab);
  }

  return null;
}

/// פותר מיקום עבור ספר טקסט
Future<ReaderLocationSnapshot> _resolveTextBookLocation(
  TextBookTab tab,
) async {
  // מקפיאים את המיקום ואת הזהות לפני ההמתנה לקטלוג: listener של ה-bloc
  // יכול לעדכן בינתיים את ה-notifier, וגם נתיב הספר עשוי להשתנות.
  final title = tab.title;
  final type = PluginBookIdentity.typeOf(tab.book);
  final source = PluginBookIdentity.sourceOf(tab.book);
  final state = tab.bloc.state;
  final index = _textReaderIndex(tab, state);
  final ref = _resolveTextReaderRef(state, index, tab.currentTitle.value);
  final (:id, :uid) = await _resolveReaderTextBookIdentity(tab.book);
  return ReaderLocationSnapshot(
    currentBook: title,
    currentBookId: title,
    bookUid: uid,
    currentId: id,
    currentType: type,
    currentSource: source,
    currentIndex: index,
    currentRef: await ref,
  );
}

/// פותר את ההפניה הנוכחית בלי להמתין לקטלוג הספרייה.
Future<String?> resolveTextReaderRef(TextBookTab tab) {
  final state = tab.bloc.state;
  return _resolveTextReaderRef(
    state,
    _textReaderIndex(tab, state),
    tab.currentTitle.value,
  );
}

int _textReaderIndex(TextBookTab tab, TextBookState state) =>
    (state is TextBookLoaded ? state.selectedIndex : null) ?? tab.index;

Future<String?> _resolveTextReaderRef(
  TextBookState state,
  int index,
  String notifierTitle,
) async {
  final title = notifierTitle.trim();
  if (title.isNotEmpty) return title;
  if (state is! TextBookLoaded) return null;

  final stateTitle = state.currentTitle?.trim() ?? '';
  if (stateTitle.isNotEmpty) return stateTitle;

  try {
    final ref = await refFromIndex(index, Future.value(state.tableOfContents));
    final normalizedRef = ref.trim();
    return normalizedRef.isEmpty ? null : normalizedRef;
  } catch (_) {
    return null;
  }
}

typedef _ReaderBookKey = ({
  String? filePath,
  String? categoryPath,
  String type,
});

typedef _ReaderBookResolution = ({
  WeakReference<Object> catalogGeneration,
  _ReaderBookKey key,
  int? id,
});

// רשומה אחת לכל ספר קורא חי; סגירת הכרטיסייה אינה משאירה מפת כותרות גדלה.
final _readerBooks = Expando<_ReaderBookResolution>();

/// מזהה שנמסר לתוסף מהקורא צריך להתאים לחלונית גם אם ה-id טרם נשמר בה.
Future<bool> matchesReaderBookUid(
  TextBook book,
  String uid, {
  required Future<Book?> Function() findCatalogBook,
}) async {
  final originalUid = PluginBookIdentity.uidOf(book);
  if (originalUid == uid) return true;
  if (book.id != null) return false;
  final generation = _catalogGeneration(DataRepository.instance);
  if (generation == null) return false;
  final key = _readerBookKey(book);
  final cached = _cachedReaderBook(book, generation, key);
  if (cached != null) {
    final id = cached.id;
    return id != null && _uidWithId(book, id) == uid;
  }

  final candidate = await findCatalogBook();
  if (candidate == null ||
      candidate.title != book.title ||
      candidate.source != book.source ||
      PluginBookIdentity.typeOf(candidate) != key.type) {
    return false;
  }
  return (await _resolveReaderTextBookIdentity(book)).uid == uid;
}

/// ה-uid של ספר בקורא כפי שנמסר לתוספים: עם ה-id שבקטלוג כשהספר נפתח בלי id.
Future<String> resolveReaderTextBookUid(TextBook book) async =>
    (await _resolveReaderTextBookIdentity(book)).uid;

Future<({int? id, String uid})> _resolveReaderTextBookIdentity(
  TextBook book,
) async {
  final originalUid = PluginBookIdentity.uidOf(book);
  final id = await _resolveReaderBookId(book);
  return (
    id: id,
    uid: id == null || id == book.id ? originalUid : _uidWithId(book, id),
  );
}

String _uidWithId(TextBook book, int id) =>
    PluginBookIdentity.uidOf(book.copyWith(id: id));

Object? _catalogGeneration(DataRepository repository) =>
    repository.libraryCacheIdentity ?? repository.lastSuccessfulLibrary;

_ReaderBookKey _readerBookKey(TextBook book) => (
  filePath: book.filePath,
  categoryPath: book.category?.path ?? book.categoryPath,
  type: PluginBookIdentity.typeOf(book),
);

_ReaderBookResolution? _cachedReaderBook(
  TextBook book,
  Object generation,
  _ReaderBookKey key,
) {
  final cached = _readerBooks[book];
  return cached != null &&
          identical(cached.catalogGeneration.target, generation) &&
          cached.key == key
      ? cached
      : null;
}

Future<int?> _resolveReaderBookId(TextBook book) async {
  if (book.id != null) return book.id;

  final repository = DataRepository.instance;
  final generation = _catalogGeneration(repository);
  if (generation == null) return null;
  final key = _readerBookKey(book);
  final cached = _cachedReaderBook(book, generation, key);
  if (cached != null) return cached.id;

  // טעינת התוכן אינה משלימה את ה-id של כרטיסייה שנפתחה בכותרת בלבד.
  // משתמשים רק בקטלוג קיים או בטעינה שכבר התחילה, בלי IO חדש בכל גלילה.
  final library = await repository.librarySnapshotForRefresh();
  if (library == null ||
      !identical(generation, _catalogGeneration(repository)) ||
      _readerBookKey(book) != key) {
    return null;
  }

  final (:filePath, :categoryPath, :type) = key;
  Book? match;
  for (final candidate in library.getIndexableBooks()) {
    final candidatePath =
        candidate.filePath ?? (candidate is FileBook ? candidate.path : null);
    if (candidate.source != book.source ||
        !PluginBookIdentity.matches(
          candidate,
          bookId: book.title,
          type: type,
        ) ||
        (candidate.externalLibraryId ?? '') != (book.externalLibraryId ?? '') ||
        (book.categoryId != null && candidate.categoryId != book.categoryId) ||
        (categoryPath != null &&
            categoryPath.isNotEmpty &&
            (candidate.category?.path ?? candidate.categoryPath) !=
                categoryPath) ||
        (filePath != null &&
            filePath.isNotEmpty &&
            candidatePath != filePath) ||
        (candidate is TextBook &&
            candidate.versionTitle != null &&
            candidate.versionTitle != book.versionTitle)) {
      continue;
    }
    // כפילות של אותה זהות מותרת; מזהים שונים או חסרים אינם התאמה חד-משמעית.
    if (match != null && (candidate.id == null || match.id != candidate.id)) {
      match = null;
      break;
    }
    match = candidate;
  }

  final id = match?.id;
  _readerBooks[book] = (
    catalogGeneration: WeakReference(generation),
    key: key,
    id: id,
  );
  return id;
}

/// פותר מיקום עבור PDF
ReaderLocationSnapshot _resolvePdfBookLocation(PdfBookTab tab) {
  final currentTitle = tab.currentTitle.value.trim();
  final currentRef = currentTitle.isNotEmpty
      ? currentTitle
      : (tab.pageNumber > 0 ? 'עמוד ${tab.pageNumber}' : null);

  return ReaderLocationSnapshot(
    currentBook: tab.title,
    currentBookId: tab.title,
    bookUid: PluginBookIdentity.uidOf(tab.book),
    currentId: tab.book.id,
    currentType: PluginBookIdentity.typeOf(tab.book),
    currentSource: PluginBookIdentity.sourceOf(tab.book),
    currentIndex: tab.pageNumber,
    currentRef: currentRef,
  );
}
