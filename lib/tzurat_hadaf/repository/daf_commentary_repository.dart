import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/models/book.dart' as db show Book;
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/widgets/commentary/links_list_view.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import 'daf_selection_sources.dart';
import 'daf_source_coverage.dart';

typedef DafResolvedSource = ({TextBook book, int line});

/// ספר היעד של ריצה; [line] null כשהכתובת אינה בו, או שהיא בו יותר מפעם אחת.
typedef DafResolvedTarget = ({TextBook book, int? line});
typedef DafExactLinkLoader = Future<List<Link>> Function(
  TextBook book,
  int first,
  int last,
);

typedef DafSourceResolver = Future<DafResolvedSource?> Function(
  DafTextSource source,
);

typedef DafTargetResolver = Future<DafResolvedTarget?> Function(
  DafTextSource target,
);

/// טוען מפרשים דרך שירות הספרים הרגיל; מקור קטע מאומת לפי כתובתו המדויקת.
class DafCommentaryRepository {
  DafCommentaryRepository(
    this.repository,
    this.mainBook, {
    DafSourceResolver? resolve,
    DafExactLinkLoader? loadExact,
  }) : _resolve = resolve ?? resolveOfficialSource,
       _loadExact = loadExact ?? loadOfficialExact,
       _usesOfficialLibrary = resolve == null && loadExact == null;
  final TextBookRepository repository;
  final TextBook mainBook;
  final DafSourceResolver _resolve;
  final DafExactLinkLoader _loadExact;
  final bool _usesOfficialLibrary;

  static Future<DafResolvedSource?> resolveOfficialSource(
    DafTextSource source, {
    SeforimRepository? officialRepository,
  }) async {
    final repo = officialRepository ?? SqliteDataProvider.instance.repository;
    final title = source.title;
    if (repo == null || title == null || title.isEmpty) {
      return null;
    }
    final assertVersion = await repo.captureDataVersion();
    int bookId;
    int? line;
    if (source is DafCoveredTextSource) {
      // זהות מפורשת מהמניפסט: לעולם לא לחפש שוב לפי שם או ref.
      bookId = source.bookId;
      line = source.lineIndex;
      if (line == null ||
          line < source.covered.firstLine ||
          line > source.covered.lastLine) {
        return null;
      }
      await resolveDafSourceProtection(
        source.covered,
        officialRepository: repo,
      );
      if ((await repo.getLineHeRef(bookId, line) ?? '') != source.ref) {
        return null;
      }
    } else {
      if (source.ref.isEmpty) return null;
      final db = await repo.database.database;
      final books = db.select(
        'SELECT DISTINCT b.id AS id FROM book b JOIN line l ON l.bookId=b.id WHERE b.title=? AND l.heRef=? LIMIT 2',
        [title, source.ref],
      );
      if (books.length != 1) return null;
      bookId = books.single['id'] as int;
      if (source.lineIndex != null &&
          await repo.getLineHeRef(bookId, source.lineIndex!) == source.ref) {
        line = source.lineIndex;
      } else {
        final rows = db.select(
          'SELECT lineIndex FROM line WHERE bookId = ? AND heRef = ? LIMIT 2',
          [bookId, source.ref],
        );
        if (rows.length == 1) line = rows.single['lineIndex'] as int;
      }
    }
    if (line == null) return null;
    final record = await repo.getBook(bookId);
    if (record == null || record.title != title) return null;
    assertVersion();
    if (officialRepository == null &&
        !identical(SqliteDataProvider.instance.repository, repo)) {
      return null;
    }
    return (book: _officialBook(record), line: line);
  }

  static TextBook _officialBook(db.Book record) => TextBook(
    id: record.id,
    title: record.title,
    categoryId: record.categoryId,
    fileType: record.fileType,
    filePath: record.filePath,
    externalLibraryId: record.externalLibraryId,
    source: BookSource.official,
  );

  /// היעד של ריצה לפי שם הספר והכתובת; `lineIndex` הוא רמז בלבד. כתובת שאינה
  /// נמצאת במדויק מחזירה את הספר לבדו; null כשאין ספר אחד בשם הזה.
  static Future<DafResolvedTarget?> resolveOfficialTarget(
    DafTextSource target, {
    SeforimRepository? officialRepository,
  }) async {
    final repo = officialRepository ?? SqliteDataProvider.instance.repository;
    final title = target.title;
    if (repo == null || title == null || title.isEmpty) return null;
    final assertVersion = await repo.captureDataVersion();
    DafResolvedTarget? found = await resolveOfficialSource(
      target,
      officialRepository: repo,
    );
    if (found == null) {
      final books = (await repo.database.database).select(
        'SELECT id FROM book WHERE title=? LIMIT 2',
        [title],
      );
      if (books.length != 1) return null;
      final record = await repo.getBook(books.single['id'] as int);
      if (record == null || record.title != title) return null;
      found = (book: _officialBook(record), line: null);
    }
    assertVersion();
    if (officialRepository == null &&
        !identical(SqliteDataProvider.instance.repository, repo)) {
      return null;
    }
    return found;
  }

  static Future<List<Link>> loadOfficialExact(
    TextBook book,
    int first,
    int last,
  ) {
    if (book.id == null || book.categoryId == null || !book.source.isOfficial) {
      throw StateError('Exact official source identity is unavailable');
    }
    return DatabaseLibraryProvider.instance.getLinksForBookRange(
      book.title,
      book.categoryId!,
      book.fileType ?? 'txt',
      exactBookId: book.id,
      startLineIndex: first,
      endLineIndex: last,
    );
  }

  Future<List<Link>> page(List<int> lines) => _load(mainBook, lines);

  Future<List<Link>> segment(List<DafTextSource> sources) async {
    if (sources.isEmpty) throw StateError('No exact source address');
    final assertVersion = _usesOfficialLibrary
        ? await captureDafLibraryVersion()
        : null;
    final grouped =
        <
          (String, int?, int?, String?, String),
          ({TextBook book, Set<int> lines})
        >{};
    for (final source in sources) {
      final resolved = await _resolve(source);
      assertVersion?.call();
      if (resolved == null) throw StateError('Source address unavailable');
      final group = grouped.putIfAbsent((
        resolved.book.source.wireKey,
        resolved.book.id,
        resolved.book.categoryId,
        resolved.book.fileType,
        resolved.book.title,
      ), () => (book: resolved.book, lines: <int>{}));
      group.lines.add(resolved.line);
    }
    final result = <Link>[];
    for (final group in grouped.values) {
      result.addAll(await _load(group.book, group.lines.toList(), exact: true));
      assertVersion?.call();
    }
    return dedupeLinksByTarget(result);
  }

  Future<List<Link>> _load(
    TextBook book,
    List<int> lines, {
    bool exact = false,
  }) async {
    if (lines.isEmpty) return const [];
    final sorted = lines.toSet().toList()..sort();
    final result = <Link>[];
    var first = sorted.first, last = first;
    Future<void> load() async {
      final links = exact
          ? await _loadExact(book, first, last)
          : await repository.getBookLinksInRange(
              book,
              startIndex: first,
              endIndex: last,
            );
      result.addAll(
        links.where(
          (l) =>
              LinkTypes.isDependentTextLink(l.connectionType) &&
              sorted.any((i) => l.overlapsSourceLines(i + 1, i + 1)),
        ),
      );
    }

    for (final line in sorted.skip(1)) {
      if (line > last + 1) {
        await load();
        first = line;
      }
      last = line;
    }
    await load();
    return dedupeLinksByTarget(result);
  }
}
