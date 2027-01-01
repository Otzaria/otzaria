part of 'db_read_worker.dart';

/// תוכן קישור משורות [bookId]: שורה [index2], או כל הטווח עד [index2End]
/// (1-based, כולל). משותף ל-worker ולמסלול הישיר, כדי שהפלט יהיה זהה.
Future<String> linkContentFromDbLines(
  SeforimRepository repository,
  int bookId,
  int index2,
  int? index2End,
) async => (await linkSourceLinesFromDb(
  repository,
  bookId,
  index2,
  index2End,
)).map((line) => line.content).join('<br>');

/// שורות היעד בשאילתת טווח אחת, גם כשכל אחת מכילה מעברי שורה פנימיים.
Future<List<LinkContentLine>> linkSourceLinesFromDb(
  SeforimRepository repository,
  int bookId,
  int index2,
  int? index2End,
) async {
  final end0 = (index2End ?? index2) - 1;
  if (end0 <= index2 - 1) {
    final line = await repository.getLineByIndex(bookId, index2 - 1);
    return [
      (
        lineIndex: index2 - 1,
        content: line?.content ?? 'שגיאה: אינדקס מחוץ לטווח',
      ),
    ];
  }
  final lines = await repository.getLines(bookId, index2 - 1, end0);
  return lines.isEmpty || lines.first.lineIndex != index2 - 1
      ? [(lineIndex: index2 - 1, content: 'שגיאה: אינדקס מחוץ לטווח')]
      : lines
            .map((line) => (lineIndex: line.lineIndex, content: line.content))
            .toList(growable: false);
}

Future<Map<String, Object?>> _officialLinkContent(
  SeforimRepository repository,
  db_models.Book? book,
  Map<String, Object?> args,
) async {
  if (book == null) return const {'fallback': true};
  final format = documentFormatOf(fileType: book.fileType, path: book.filePath);
  final missingFileBookId = args['missingFileBookId'] as int?;
  if (missingFileBookId != null) {
    if (book.id != missingFileBookId ||
        !await repository.hasStoredLines(
          book.id,
          uniqueTitle: args['checkUniqueTitle'] == true ? book.title : null,
          categoryId: args['categoryId'] as int?,
        )) {
      return const {'fallback': true};
    }
  } else if (book.isFileBacked &&
      book.filePath != null &&
      (format?.isTextual ?? false)) {
    return const {'fallback': true};
  }
  final lines = await linkSourceLinesFromDb(
    repository,
    book.id,
    args['index2'] as int,
    args['index2End'] as int?,
  );
  return args['includeLines'] == true
      ? {'lines': lines}
      : {'content': lines.map((line) => line.content).join('<br>')};
}

/// שורה של ספר שכבר נפתר ב-seforim.db, כפי ש-[DbReadWorker.lines] מחזיר.
typedef BookLineText = ({String content, String? heRef});

Future<DefaultCommentatorRows?> _readDefaultCommentators(
  SeforimRepository repo,
  String title,
  int? categoryId,
) async {
  final book = await BookDatabaseResolver.findBookInRepository(
    repo,
    title,
    categoryId: categoryId,
    includeRelations: false,
  );
  if (book == null) return null;
  final linkDao = repo.database.linkDao;
  return (
    commentators: await linkDao.selectDefaultCommentators(book.id),
    targums: await linkDao.selectDefaultTargums(book.id),
  );
}

/// קריאות שורות לפי `bookId`; רצות ב-worker כדי שהפענוח לא יחסום את ה-UI.
Future<Object?> _readBookLines(
  SeforimRepository repository,
  String method,
  Map<String, Object?> args,
) async {
  final bookId = args['bookId'] as int;
  if (method == 'lineContents') return repository.getLineContents(bookId);
  if (method == 'refSectionLines') {
    return repository.getRefSectionLines(bookId, args['firstLine'] as int);
  }
  final lines = await repository.getLines(
    bookId,
    args['startIndex'] as int,
    args['endIndex'] as int,
  );
  return <BookLineText>[
    for (final line in lines) (content: line.content, heRef: line.heRef),
  ];
}

const _bookLineMethods = {'lineContents', 'lines', 'refSectionLines'};

/// כתובת שורה אחת: נתיב הכותרות (`breadcrumb`) או ה-heRef המלא (`heRef`).
Future<String?> _readLineRef(
  SeforimRepository repository,
  String method,
  Map<String, Object?> args,
) {
  final bookId = args['bookId'] as int;
  final lineIndex = args['lineIndex'] as int;
  return method == 'heRef'
      ? repository.getLineHeRef(bookId, lineIndex)
      : repository.getLineBreadcrumb(bookId, lineIndex);
}

const _lineRefMethods = {'breadcrumb', 'heRef'};

Future<List<Map<String, dynamic>>> _readSiblingCommentaryRows(
  SeforimRepository repository,
  Map<String, Object?> args,
) => repository.getSiblingCommentaryLinkRowsForLine(
  bookId: args['bookId'] as int,
  bookTitle: args['bookTitle'] as String,
  lineIndex: args['lineIndex'] as int,
  excludeBookId: args['excludeBookId'] as int,
);

Future<Object?> _readBooks(
  SeforimRepository repository,
  Map<String, Object?> args,
) {
  final dao = repository.database.bookDao;
  final arguments = args['arguments'] as List;
  final includeRelations = args['includeRelations'] == true;
  return switch (args['operation'] as BookReadOperation) {
    BookReadOperation.allBooks => dao.getAllBooks(),
    BookReadOperation.allLocalBooks => dao.getAllLocalBooks(),
    BookReadOperation.localBooksSlim => dao.selectAllLocalBooksSlim(),
    BookReadOperation.allBooksWithRelations => dao.getAllBooksWithRelations(),
    BookReadOperation.byId =>
      includeRelations
          ? repository.getBook(arguments[0] as int)
          : dao.getBookById(arguments[0] as int),
    BookReadOperation.byCategory =>
      includeRelations
          ? repository.getBooksByCategory(arguments[0] as int)
          : dao.getBooksByCategory(arguments[0] as int),
    BookReadOperation.byTitle =>
      includeRelations
          ? repository.getBookByTitle(arguments[0] as String)
          : dao.getBookByTitle(arguments[0] as String),
    BookReadOperation.byTitleAndCategory =>
      includeRelations
          ? repository.getBookByTitleAndCategory(
              arguments[0] as String,
              arguments[1] as int,
            )
          : dao.getBookByTitleAndCategory(
              arguments[0] as String,
              arguments[1] as int,
            ),
    BookReadOperation.byTitleCategoryAndFileType =>
      includeRelations
          ? repository.getBookByTitleCategoryAndFileType(
              arguments[0] as String,
              arguments[1] as int,
              arguments[2] as String,
            )
          : dao.getBookByTitleCategoryAndFileType(
              arguments[0] as String,
              arguments[1] as int,
              arguments[2] as String,
            ),
    BookReadOperation.byFilePath => dao.getBookByFilePath(
      arguments[0] as String,
    ),
    BookReadOperation.defaultCommentators => _readDefaultCommentators(
      repository,
      arguments[0] as String,
      arguments[1] as int?,
    ),
    BookReadOperation.count => dao.countAllBooks(),
  };
}

Future<List<Map<String, Object?>>> _readBatchOnFreshConnection(
  List<Map<String, Object?>> items,
  Map<String, Map<String, String>> queryCache,
) async {
  QueryLoader.seedCache(queryCache);
  MyDatabase? database;
  SeforimRepository? repository;
  String? openPath;
  final resolvedBooks = <(String, int?), db_models.Book?>{};
  Future<SeforimRepository> repoFor(String path) async {
    if (repository != null && openPath == path) return repository!;
    database?.close();
    openPath = null;
    resolvedBooks.clear();
    database = MyDatabase.withPath(path, readOnly: true, official: true);
    repository = SeforimRepository(database!);
    await repository!.ensureInitialized();
    openPath = path;
    return repository!;
  }

  try {
    final results = <Map<String, Object?>>[];
    for (final item in items) {
      try {
        final method = item['method'] as String;
        final args = (item['args'] as Map).cast<String, Object?>();
        final repo = await repoFor(args['dbPath'] as String);
        if (method == 'bookRead') {
          results.add({'result': await _readBooks(repo, args)});
          continue;
        }
        if (_lineRefMethods.contains(method)) {
          results.add({'result': await _readLineRef(repo, method, args)});
          continue;
        }
        if (_bookLineMethods.contains(method)) {
          results.add({'result': await _readBookLines(repo, method, args)});
          continue;
        }
        if (method == 'bookCatalog') {
          results.add({
            'result': (
              books: await repo.getAllBooksLean(),
              categories: await repo.getAllCategories(),
            ),
          });
          continue;
        }
        if (method == 'commentatorsByBook') {
          results.add({
            'result': await repo.database.linkDao.selectCommentatorsByBook(
              args['bookId'] as int,
            ),
          });
          continue;
        }
        if (method == 'siblingCommentaryRows') {
          results.add({'result': await _readSiblingCommentaryRows(repo, args)});
          continue;
        }
        if (method != 'linkContent') {
          throw StateError('Unknown DbReadWorker method: $method');
        }
        final key = (args['title'] as String, args['categoryId'] as int?);
        if (!resolvedBooks.containsKey(key)) {
          final resolved = await BookDatabaseResolver.resolveBookInCandidates(
            title: key.$1,
            candidates: [
              ResolvedBookRepositoryCandidate(
                repository: repo,
                source: BookSource.official,
              ),
            ],
            categoryId: key.$2,
            allowLegacyOfficialTitle: false,
          );
          resolvedBooks[key] = resolved?.book;
        }
        results.add({
          'result': await _officialLinkContent(repo, resolvedBooks[key], args),
        });
      } catch (error, stackTrace) {
        results.add({'error': error.toString(), 'stack': '$stackTrace'});
      }
    }
    return results;
  } finally {
    database?.close();
  }
}
