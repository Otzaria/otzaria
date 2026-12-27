part of 'file_sync_service.dart';

/// Result of processing a single file
class _FileProcessResult {
  final bool wasAdded;
  final bool wasUpdated;
  final int categoriesCreated;

  /// מזהה הספר הקיים שעודכן (כאשר [wasUpdated] פעיל).
  final int? updatedBookId;

  const _FileProcessResult({
    required this.wasAdded,
    required this.wasUpdated,
    this.categoriesCreated = 0,
    this.updatedBookId,
  });
}

/// קאשים לסריקת תיקייה אחת: תמונת-מצב של הספרים מה-DB, שמות source ופתרונות
/// שרשרת קטגוריות — במקום כמה שאילתות DB לכל קובץ.
class _FolderScanCaches {
  _FolderScanCaches(List<Book> books)
    : booksByKey = {
        for (final book in books)
          '${book.categoryId}|${book.title}|'
                  '${(book.fileType ?? '').toLowerCase()}':
              book,
      };

  /// מפתח: `categoryId|title|fileType` — זהה לבדיקת הקיום המקורית.
  final Map<String, Book> booksByKey;

  final Map<int, String?> _sourceNamesById = {};
  final Map<String, int> _sourceIdsByName = {};

  Future<int> sourceIdFor(String name, SeforimRepository repo) async =>
      _sourceIdsByName[name] ??= await repo.insertSource(name, -1);

  final Map<String, ({int categoryId, int categoriesCreated})> categoryChains =
      {};

  Future<String?> sourceNameById(int sourceId, SeforimRepository repo) async {
    if (_sourceNamesById.containsKey(sourceId)) {
      return _sourceNamesById[sourceId];
    }
    return _sourceNamesById[sourceId] = (await repo.getSourceById(sourceId))
        ?.name;
  }
}

typedef _ScanFailureSignature = ({
  int size,
  int modified,
  int changed,
  String version,
});

String _scanConverterVersion(DocumentFormat format) => [
  const String.fromEnvironment('OTZARIA_BUILD_COMMIT'),
  converterVersionFor(format),
  // מנוע ההמרה ל-WBK תלוי בתוכן הקובץ.
  if (format == DocumentFormat.wbk) ...[
    converterVersionFor(DocumentFormat.doc),
    converterVersionFor(DocumentFormat.docx),
  ],
].join(':');

_ScanFailureSignature _scanFailureSignature(FileStat stat, String version) => (
  size: stat.size,
  modified: stat.modified.millisecondsSinceEpoch,
  changed: stat.changed.millisecondsSinceEpoch,
  version: version,
);

/// כשלים שכבר דווחו, עם עדכון אטומי בסוף הסריקה.
class _ScanFailures {
  _ScanFailures(this._db, {required this.rememberNew});

  final sqlite3.Database _db;
  final bool rememberNew;
  late final Map<String, _ScanFailureSignature> _failures = {
    for (final row in _db.select(
      'SELECT path, fileSize, lastModified, fileChanged, converterVersion '
      'FROM user_scan_failure',
    ))
      row['path'] as String: (
        size: row['fileSize'] as int,
        modified: row['lastModified'] as int,
        changed: row['fileChanged'] as int,
        version: row['converterVersion'] as String,
      ),
  };
  final _pending = <String, _ScanFailureSignature?>{};

  Iterable<String> get paths => _failures.keys;
  _ScanFailureSignature? operator [](String path) => _failures[path];

  void set(String path, _ScanFailureSignature? state) {
    if (_failures[path] == state) return;
    if (state == null) {
      _failures.remove(path);
    } else {
      _failures[path] = state;
    }
    _pending[path] = state;
  }

  void save() {
    if (_pending.isEmpty) return;
    withTransaction(_db, () {
      for (final MapEntry(key: path, value: state) in _pending.entries) {
        if (state == null) {
          _db.execute('DELETE FROM user_scan_failure WHERE path = ?', [path]);
        } else {
          _db.execute(
            'INSERT OR REPLACE INTO user_scan_failure '
            '(path, fileSize, lastModified, fileChanged, converterVersion) '
            'VALUES (?, ?, ?, ?, ?)',
            [path, state.size, state.modified, state.changed, state.version],
          );
        }
      }
    });
  }
}

typedef _PersonalFolderBook = ({int order, Book book, bool legacy});

/// תמונת-מצב של עץ הספרים האישיים לסנכרון אחד — נבנית פעם אחת ומשותפת לכל
/// ה-prune-ים של התיקיות, במקום סריקת עץ נפרדת לכל תיקייה.
class _PersonalBooksSnapshot {
  final int? personalCategoryId;
  final Map<String, List<_PersonalFolderBook>> _booksBySource;

  const _PersonalBooksSnapshot({
    required this.personalCategoryId,
    required this._booksBySource,
  });

  Iterable<_PersonalFolderBook> booksForSource(String sourceName) sync* {
    final direct = _booksBySource[sourceName] ?? const <_PersonalFolderBook>[];
    final legacy = _booksBySource[CustomFolderSource.legacyExternalSourceName];
    if (legacy == null) {
      yield* direct;
      return;
    }

    // שתי הרשימות נבנו בסדר הקטגוריות והספרים המקורי.
    var nextDirect = 0;
    for (final candidate in legacy) {
      while (nextDirect < direct.length &&
          direct[nextDirect].order < candidate.order) {
        yield direct[nextDirect++];
      }
      yield candidate;
    }
    while (nextDirect < direct.length) {
      yield direct[nextDirect++];
    }
  }
}
