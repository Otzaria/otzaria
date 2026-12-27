import 'package:otzaria/core/app_paths.dart';
import 'package:path/path.dart' as p;
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/data/book_identity.dart';

/// מפתח הספר של הערות אישיות. ספר רשמי ממופתח לפי הכותרת, כמו בהערות שכבר
/// נשמרו; ספר אישי מקבל `title|user` וספר ממסד מצורף `title|db:<slug>`.
String personalNotesBookKey(Book book) =>
    personalNotesBookKeyFor(book.title, book.source);

/// מפתחות ההערות של כל הספרים ב-[category] ובתתי-הקטגוריות שלה.
/// Set ולא List: הסינון בודק כל הערה מול הקטגוריה, שעשויה להכיל אלפי ספרים.
Set<String> personalNotesBookKeysInCategory(Category category) {
  final keys = <String>{};
  void collect(Category cat) {
    for (final book in cat.books) {
      keys.add(personalNotesBookKey(book));
    }
    cat.subCategories.forEach(collect);
  }

  collect(category);
  return keys;
}

/// מספר ההערות של כל קטגוריה בעץ [root], במעבר אחד. ספר כפול (טקסט + PDF)
/// נספר פעם אחת בתוך הקטגוריה שלו.
Map<Category, int> personalNotesCategoryCounts(
  Category root,
  int Function(String bookKey) countForBook,
) {
  final counts = <Category, int>{};
  int visit(Category category) {
    var count = 0;
    final seenKeys = <String>{};
    for (final book in category.books) {
      final key = personalNotesBookKey(book);
      if (seenKeys.add(key)) count += countForBook(key);
    }
    for (final sub in category.subCategories) {
      count += visit(sub);
    }
    return counts[category] = count;
  }

  visit(root);
  return counts;
}

/// ספרים עם הערות שהספרייה הגדירה כלא מוצגים, ולכן אין להם שורה בעץ.
Iterable<Book> unlistedBooksWithNotes(
  Library library,
  int Function(String bookKey) countForBook,
) {
  final books = {
    for (final book in library.offTreeBooks)
      if (!book.listing.isListed &&
          countForBook(personalNotesBookKey(book)) > 0)
        personalNotesBookKey(book): book,
  };
  if (books.isNotEmpty) {
    library.getAllBooks().map(personalNotesBookKey).forEach(books.remove);
  }
  return books.values;
}

/// כמו [personalNotesBookKey], מכותרת ומקור.
String personalNotesBookKeyFor(String title, BookSource source) =>
    switch (source) {
      AttachedBookSource(:final slug) => '$title|db:$slug',
      UserBookSource() => '$title$_userKeySuffix',
      OfficialBookSource() => title,
    };

const _userKeySuffix = '|user';

/// מפרק מפתח שנבנה ב-[personalNotesBookKeyFor] לכותרת ולמקור. מפתח בלי
/// סיומת מחזיר מקור null — ספר רשמי.
({String title, BookSource? source}) parsePersonalNotesBookKey(String key) {
  if (key.length > _userKeySuffix.length && key.endsWith(_userKeySuffix)) {
    return (
      title: key.substring(0, key.length - _userKeySuffix.length),
      source: BookSource.user,
    );
  }
  final marker = key.lastIndexOf('|db:');
  if (marker > 0) {
    final slug = key.substring(marker + 4);
    if (BookSource.isValidSlug(slug)) {
      return (
        title: key.substring(0, marker),
        source: BookSource.attached(slug),
      );
    }
  }
  return (title: key, source: null);
}

/// שם קבוצת ההערות של המפתח [key] לתצוגה.
String personalNotesBookDisplayTitle(String key) =>
    key == PersonalNote.generalBookId
    ? 'הערות כלליות'
    : parsePersonalNotesBookKey(key).title;

/// הספר בקטלוג שאליו שייך מפתח ההערות [key]. מפתח כותרת בלבד נפתר רק לספר
/// רשמי, לעולם לא לספר אישי או מצורף בכותרת זהה.
Book? findBookForPersonalNotesKey(Library library, String key) {
  final text = findTextBookForPersonalNotesKey(library, key);
  if (text != null) return text;
  final parsed = parsePersonalNotesBookKey(key);
  return _candidates(library, parsed.title, parsed.source).firstOrNull;
}

/// כמו [findBookForPersonalNotesKey], רק ספר שנפתח בקורא הטקסט.
TextBook? findTextBookForPersonalNotesKey(Library library, String key) {
  final parsed = parsePersonalNotesBookKey(key);
  final candidates = _candidates(library, parsed.title, parsed.source);
  final direct = candidates.where((b) => b.runtimeType == TextBook).firstOrNull;
  if (direct is TextBook) return direct;
  final document = candidates.whereType<ConvertibleDocumentBook>().firstOrNull;
  return document?.toTextBook();
}

/// מזהה PDF נייד: מזהה קטלוג יציב, או נתיב יחסית לשורש הספרייה/הנתונים.
/// קובץ מחוץ לספרייה נשאר מזוהה לפי נתיבו המוחלט.
String pdfPersonalNoteDocumentId(PdfBook book) {
  if ((book.externalLibraryId ?? '').isNotEmpty ||
      (book.source.isAttached && book.id != null)) {
    return _legacyPdfDocumentId(book);
  }
  final libraryRoot = Settings.isInitialized
      ? Settings.getValue<String>(SettingsRepository.keyLibraryPath)
      : null;
  ({String scope, String path, int depth})? nearest;
  for (final (scope, root) in [
    ('library', libraryRoot),
    ('data', AppPaths.cachedDataRootPath),
  ]) {
    if (root == null || root.isEmpty) continue;
    final paths = p.Context(
      style: p.windows.isAbsolute(root) && !p.windows.isRootRelative(root)
          ? p.Style.windows
          : p.Style.posix,
    );
    if (!paths.isAbsolute(root) ||
        !paths.isAbsolute(book.path) ||
        !paths.isWithin(root, book.path)) {
      continue;
    }
    final segments = paths.split(paths.relative(book.path, from: root));
    // השורש הקרוב הוא בעל הקובץ, גם כששורש הספרייה ושורש הנתונים מקוננים.
    if (nearest == null || segments.length < nearest.depth) {
      nearest = (
        scope: scope,
        path: segments.join('/'),
        depth: segments.length,
      );
    }
  }
  if (nearest != null) {
    return '${book.source.wireKey}|v2:${nearest.scope}:${Uri.encodeComponent(nearest.path)}';
  }
  return _legacyPdfDocumentId(book);
}

String _legacyPdfDocumentId(PdfBook book) =>
    '${book.source.wireKey}|${Uri.encodeComponent(BookIdentity.indexedFilePath(book))}';

/// זהויות קודמות מתקבלות רק בנתיב הנוכחי, בלי לנחש מהדורה לפי שם קובץ.
Set<String> pdfPersonalNoteDocumentIds(PdfBook book) => {
  pdfPersonalNoteDocumentId(book),
  _legacyPdfDocumentId(book),
};

/// מהדורת ה-PDF מאותו מקור. בלי מזהה מסמך מותר להסיק רק התאמה יחידה.
PdfBook? findPdfBookForPersonalNotesKey(
  Library library,
  String key, {
  String? documentId,
}) {
  final parsed = parsePersonalNotesBookKey(key);
  final byIdentity = <String, PdfBook>{};
  for (final book in _candidates(
    library,
    parsed.title,
    parsed.source,
  ).whereType<PdfBook>()) {
    final identity = pdfPersonalNoteDocumentId(book);
    if (documentId == null ||
        (documentId == identity || documentId == _legacyPdfDocumentId(book))) {
      byIdentity.putIfAbsent(identity, () => book);
    }
  }
  return byIdentity.length == 1 ? byIdentity.values.single : null;
}

bool pdfPersonalNoteAnchorMatchesBook(
  PdfNoteAnchor anchor,
  PdfBook book, {
  Library? library,
}) {
  if (anchor.documentId != null) {
    return pdfPersonalNoteDocumentIds(book).contains(anchor.documentId);
  }
  if (library == null) return false;
  final identity = pdfPersonalNoteDocumentId(book);
  final unique = findPdfBookForPersonalNotesKey(
    library,
    personalNotesBookKey(book),
  );
  return unique != null && pdfPersonalNoteDocumentId(unique) == identity;
}

/// תוכן העניינים של ספר הטקסט ש-[key] מצביע עליו, או null כשאינו בספרייה.
Future<List<TocEntry>?> personalNotesBookToc(Library? library, String key) {
  final book = library == null
      ? null
      : findTextBookForPersonalNotesKey(library, key);
  return book?.tableOfContents ?? Future.value(null);
}

Iterable<Book> _candidates(
  Library library,
  String title,
  BookSource? source,
) => source == null && title == PersonalNote.generalBookId
    ? const []
    : library.getIndexableBooks().where(
        (b) =>
            b.title == title &&
            (source == null ? b.source.isOfficial : b.source == source),
      );
