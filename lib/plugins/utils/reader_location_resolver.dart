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
Future<ReaderLocationSnapshot?> _resolveTextBookLocation(
  TextBookTab tab,
) async {
  // מקפיאים את המיקום ואת הזהות לפני ההמתנה לקטלוג: listener של ה-bloc
  // יכול לעדכן בינתיים את ה-notifier, וגם נתיב הספר עשוי להשתנות.
  final title = tab.title;
  final sourceBook = tab.book;
  final originalUid = PluginBookIdentity.uidOf(sourceBook);
  final type = PluginBookIdentity.typeOf(sourceBook);
  final source = PluginBookIdentity.sourceOf(sourceBook);
  final state = tab.bloc.state;
  final resolvedIndex =
      (state is TextBookLoaded ? state.selectedIndex : null) ?? tab.index;
  final notifierTitle = tab.currentTitle.value.trim();
  final id = await _resolveReaderBookId(sourceBook);
  final identity = (
    id: id,
    uid: id == null || id == sourceBook.id
        ? originalUid
        : PluginBookIdentity.uidOf(sourceBook.copyWith(id: id)),
    type: type,
    source: source,
  );

  // ניסיון ראשון: currentTitle מה-ValueNotifier
  if (notifierTitle.isNotEmpty) {
    return _snapshotFor(title, identity, resolvedIndex, notifierTitle);
  }

  // ניסיון שני: מה-state של ה-bloc
  if (state is TextBookLoaded) {
    final stateTitle = state.currentTitle?.trim() ?? '';
    if (stateTitle.isNotEmpty) {
      return _snapshotFor(title, identity, resolvedIndex, stateTitle);
    }

    // ניסיון שלישי: חישוב מתוך TOC
    try {
      final ref = await refFromIndex(
        resolvedIndex,
        Future.value(state.tableOfContents),
      );
      final normalizedRef = ref.trim();
      return _snapshotFor(
        title,
        identity,
        resolvedIndex,
        normalizedRef.isEmpty ? null : normalizedRef,
      );
    } catch (_) {
      return _snapshotFor(title, identity, resolvedIndex, null);
    }
  }

  return _snapshotFor(title, identity, resolvedIndex, null);
}

typedef _ReaderBookIdentity = ({
  int? id,
  String uid,
  String type,
  String source,
});

typedef _ReaderBookResolution = ({
  Object? catalogGeneration,
  String? filePath,
  String? categoryPath,
  String type,
  int? id,
});

// רשומה אחת לכל ספר קורא חי; סגירת הכרטיסייה אינה משאירה מפת כותרות גדלה.
final _readerBooks = Expando<_ReaderBookResolution>();

Future<int?> _resolveReaderBookId(TextBook book) async {
  if (book.id != null) return book.id;

  final repository = DataRepository.instance;
  final generation =
      repository.libraryCacheIdentity ?? repository.lastSuccessfulLibrary;
  final filePath = book.filePath;
  final categoryPath = book.category?.path ?? book.categoryPath;
  final type = PluginBookIdentity.typeOf(book);
  final cached = _readerBooks[book];
  if (cached != null &&
      identical(cached.catalogGeneration, generation) &&
      cached.filePath == filePath &&
      cached.categoryPath == categoryPath &&
      cached.type == type) {
    return cached.id;
  }

  // טעינת התוכן אינה משלימה את ה-id של כרטיסייה שנפתחה בכותרת בלבד.
  // משתמשים רק בקטלוג קיים או בטעינה שכבר התחילה, בלי IO חדש בכל גלילה.
  final library = await repository.librarySnapshotForRefresh();
  if (library == null ||
      !identical(
        generation,
        repository.libraryCacheIdentity ?? repository.lastSuccessfulLibrary,
      ) ||
      book.filePath != filePath ||
      (book.category?.path ?? book.categoryPath) != categoryPath ||
      PluginBookIdentity.typeOf(book) != type) {
    return null;
  }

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
    catalogGeneration: generation,
    filePath: filePath,
    categoryPath: categoryPath,
    type: type,
    id: id,
  );
  return id;
}

ReaderLocationSnapshot _snapshotFor(
  String title,
  _ReaderBookIdentity identity,
  int index,
  String? currentRef,
) => ReaderLocationSnapshot(
  currentBook: title,
  currentBookId: title,
  bookUid: identity.uid,
  currentId: identity.id,
  currentType: identity.type,
  currentSource: identity.source,
  currentIndex: index,
  currentRef: currentRef,
);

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
