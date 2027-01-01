import 'dart:io';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/data/data_providers/book_database_resolver.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/database/query_loader.dart';
import 'package:otzaria/migration/database/untrusted_database.dart';
import 'package:otzaria/migration/models/toc_entry.dart';
import 'package:otzaria/utils/file/text_encoding.dart';
import 'package:otzaria/utils/file/document_format.dart';
import 'package:otzaria/utils/text/numeral_formats.dart';

/// יעד סריקה יחיד עבור ה-isolate: נתיב DB ומזהי הספרים שבתוכו.
/// מכיל ערכים ניתנים-להעברה בלבד, כדי שיוכל לחצות את גבול ה-isolate.
class _ScanTarget {
  final ReadOnlyDbTarget db;
  final List<int> bookIds;

  const _ScanTarget(this.db, this.bookIds);
}

class SearchResult {
  final String file;
  final int line;
  final String text;
  final String path; // הנתיב ההיררכי (כותרות)
  final String verseNumber; // מספר הפסוק
  final String contextBefore; // מילים לפני התוצאה
  final String contextAfter; // מילים אחרי התוצאה

  const SearchResult({
    required this.file,
    required this.line,
    required this.text,
    this.path = '',
    this.verseNumber = '',
    this.contextBefore = '',
    this.contextAfter = '',
  });
}

class GimatriaSearch {
  // גימטריה קטנה
  static const Map<String, int> _smallValues = {
    'א': 1,
    'ב': 2,
    'ג': 3,
    'ד': 4,
    'ה': 5,
    'ו': 6,
    'ז': 7,
    'ח': 8,
    'ט': 9,
    'י': 1,
    'כ': 2,
    'ך': 2,
    'ל': 3,
    'מ': 4,
    'ם': 4,
    'נ': 5,
    'ן': 5,
    'ס': 6,
    'ע': 7,
    'פ': 8,
    'ף': 8,
    'צ': 9,
    'ץ': 9,
    'ק': 1,
    'ר': 2,
    'ש': 3,
    'ת': 4,
  };

  // גימטריה עם אותיות סופיות שונות
  static const Map<String, int> _finalLettersValues = {
    'א': 1,
    'ב': 2,
    'ג': 3,
    'ד': 4,
    'ה': 5,
    'ו': 6,
    'ז': 7,
    'ח': 8,
    'ט': 9,
    'י': 10,
    'כ': 20,
    'ך': 500,
    'ל': 30,
    'מ': 40,
    'ם': 600,
    'נ': 50,
    'ן': 700,
    'ס': 60,
    'ע': 70,
    'פ': 80,
    'ף': 800,
    'צ': 90,
    'ץ': 900,
    'ק': 100,
    'ר': 200,
    'ש': 300,
    'ת': 400,
  };

  // RegExp לשימוש חוזר: קומפילציה חד-פעמית במקום פר-שורה בלולאת הסריקה החמה.
  static final RegExp _headerTagRe = RegExp(r'<h[1-6][^>]*>');
  static final RegExp _leadingVerseCaptureRe = RegExp(r'^\(([^\)]+)\)');
  static final RegExp _leadingVersePrefixRe = RegExp(r'^\([^\)]+\)\s*');
  static final RegExp _curlyBracesRe = RegExp(r'\{[^\}]*\}');
  static final RegExp _whitespaceRe = RegExp(r'\s+');
  // מקף ופסק מפרידים בין מילים, כמו בשאילתה ובהדגשה (removeVolwels).
  static final RegExp _wordSeparatorRe = RegExp(r'[\s־׀|]+');
  static final RegExp _htmlTagRe = RegExp(r'<[^>]*>');
  static final RegExp _namedEntityRe = RegExp(r'&[a-zA-Z]+;');
  static final RegExp _decimalEntityRe = RegExp(r'&#\d+;');
  static final RegExp _hexEntityRe = RegExp(r'&#x[0-9a-fA-F]+;');

  static const int _alef = 0x05D0;

  // טבלה לפי קוד האות: נקראת על כל מילה בסריקה, בלי הקצאת מחרוזת לכל תו.
  static List<int> _tableOf(Map<String, int> values) {
    final table = List<int>.filled(0x05EA - _alef + 1, 0);
    values.forEach((ch, v) => table[ch.codeUnitAt(0) - _alef] = v);
    return table;
  }

  static final List<int> _regularTable = _tableOf(hebrewLetterValues);
  static final List<int> _smallTable = _tableOf(_smallValues);
  static final List<int> _finalLettersTable = _tableOf(_finalLettersValues);

  static int gimatria(String text, {String method = 'regular'}) {
    final table = switch (method) {
      'small' => _smallTable,
      'finalLetters' => _finalLettersTable,
      _ => _regularTable,
    };

    var sum = 0;
    for (var i = 0; i < text.length; i++) {
      final index = text.codeUnitAt(i) - _alef;
      if (index >= 0 && index < table.length) sum += table[index];
    }
    return sum;
  }

  /// Search in SQLite database for phrases whose gimatria equals [targetGimatria].
  /// Falls back to file search across all [folders] if database is not available
  /// or fails mid-query. [maxPhraseWords] bounds phrase length to avoid explosion.
  static Future<List<SearchResult>> searchInFiles(
    List<String> folders,
    int targetGimatria, {
    int maxPhraseWords = 8,
    int fileLimit = 1000,
    bool wholeVerseOnly = false,
    bool debug = false,
    String gematriaMethod = 'regular',
    bool useWithKolel = false,
    List<String>? bookTitles,
  }) async {
    // initialize אקטיבי (לא isInitialized פסיבי): חיפוש בזמן שה-DB לא מאותחל
    // (למשל sync פעיל) חייב להמתין ולא ליפול ל-fallback ריק = "אין תוצאות".
    final dbProvider = SqliteDataProvider.instance;
    try {
      await dbProvider.initialize();
      if (dbProvider.isInitialized) {
        return await _searchInDatabase(
          targetGimatria,
          maxPhraseWords: maxPhraseWords,
          fileLimit: fileLimit,
          wholeVerseOnly: wholeVerseOnly,
          debug: debug,
          gematriaMethod: gematriaMethod,
          useWithKolel: useWithKolel,
          bookTitles: bookTitles,
        );
      }
    } catch (e) {
      if (debug) {
        debugPrint('Database search failed, falling back to file search: $e');
      }
      // Fall through to file search across all folders
    }

    // Fallback to file search across all folders.
    // חלוקת ה-budget בין התיקיות כדי לכבד את fileLimit כסך כולל,
    // ולא להשקיע עבודה מיותרת בתיקיות הבאות אחרי שכבר נצברו תוצאות.
    final List<SearchResult> all = [];
    for (final folder in folders) {
      final remaining = fileLimit - all.length;
      if (remaining <= 0) break;
      final results = await _searchInFilesLegacy(
        folder,
        targetGimatria,
        maxPhraseWords: maxPhraseWords,
        fileLimit: remaining,
        wholeVerseOnly: wholeVerseOnly,
        debug: debug,
        gematriaMethod: gematriaMethod,
        useWithKolel: useWithKolel,
      );
      all.addAll(results);
    }
    // אין ספרייה: אין מסד ואין תיקיות לחפש בהן. לא "לא נמצאו תוצאות".
    if (all.isEmpty &&
        !File(DatabaseConstants.getDatabasePath()).existsSync() &&
        !folders.any((folder) => Directory(folder).existsSync())) {
      throw LibraryMissingError();
    }
    return all;
  }

  /// Search in SQLite database for phrases whose gimatria equals [targetGimatria]
  static Future<List<SearchResult>> _searchInDatabase(
    int targetGimatria, {
    int maxPhraseWords = 8,
    int fileLimit = 1000,
    bool wholeVerseOnly = false,
    bool debug = false,
    String gematriaMethod = 'regular',
    bool useWithKolel = false,
    List<String>? bookTitles,
  }) async {
    final dbProvider = SqliteDataProvider.instance;
    final repository = dbProvider.repository;

    if (repository == null) {
      throw Exception('Database repository not initialized');
    }

    // פתרון הספרים נשען על ה-singletons של הספרייה ולכן חייב לרוץ כאן;
    // ל-isolate מועברים רק נתיבי DB ומזהי ספרים.
    final bookIdsByDbPath = <ReadOnlyDbTarget, List<int>>{};
    if (bookTitles != null && bookTitles.isNotEmpty) {
      for (final title in bookTitles) {
        final resolvedBook = await BookDatabaseResolver.resolveBook(
          title: title,
        );
        if (resolvedBook != null) {
          bookIdsByDbPath
              .putIfAbsent(
                resolvedBook.repository.database.readOnlyTarget,
                () => <int>[],
              )
              .add(resolvedBook.book.id);
        }
      }
    } else {
      // ⚠️ ללא bookTitles - סריקת כל הספרים בספרייה (כבד מאוד!).
      // המסך אמור תמיד להעביר bookTitles כדי לתחום לתנ"ך.
      final allBooks = await repository.getAllBooksLean();
      bookIdsByDbPath[repository.database.readOnlyTarget] = allBooks
          .map((b) => b.id)
          .toList();
    }

    if (debug) {
      final totalBooks = bookIdsByDbPath.values.fold<int>(
        0,
        (sum, ids) => sum + ids.length,
      );
      debugPrint('Searching in $totalBooks books from database');
    }

    return _scanInIsolate(
      [
        for (final entry in bookIdsByDbPath.entries)
          _ScanTarget(entry.key, entry.value),
      ],
      targetGimatria,
      maxPhraseWords: maxPhraseWords,
      fileLimit: fileLimit,
      wholeVerseOnly: wholeVerseOnly,
      gematriaMethod: gematriaMethod,
      useWithKolel: useWithKolel,
    );
  }

  /// עוטף את [Isolate.run] במתודה נפרדת: ה-closure לוכד את כל ה-scope שבו
  /// נוצר, ולכן הוא חייב לחיות במקום שכל המשתנים בו ניתנים להעברה.
  static Future<List<SearchResult>> _scanInIsolate(
    List<_ScanTarget> targets,
    int targetGimatria, {
    required int maxPhraseWords,
    required int fileLimit,
    required bool wholeVerseOnly,
    required String gematriaMethod,
    required bool useWithKolel,
  }) {
    // חייב להיבנות כאן: rootBundle אינו זמין ב-isolate, ולכן ה-SQL נשלח
    // כ-snapshot מוכן במקום להיטען שם מחדש.
    final queryCache = QueryLoader.cacheSnapshot;
    return Isolate.run(
      () => _scanTargets(
        targets,
        targetGimatria,
        queryCache: queryCache,
        maxPhraseWords: maxPhraseWords,
        fileLimit: fileLimit,
        wholeVerseOnly: wholeVerseOnly,
        gematriaMethod: gematriaMethod,
        useWithKolel: useWithKolel,
      ),
    );
  }

  /// הסריקה עצמה — רצה ב-isolate נפרד ופותחת חיבור read-only משלה לכל DB,
  /// מכיוון שחיבור sqlite אינו ניתן להעברה בין isolates.
  static Future<List<SearchResult>> _scanTargets(
    List<_ScanTarget> targets,
    int targetGimatria, {
    required Map<String, Map<String, String>> queryCache,
    required int maxPhraseWords,
    required int fileLimit,
    required bool wholeVerseOnly,
    required String gematriaMethod,
    required bool useWithKolel,
  }) async {
    // ה-statics אינם עוברים ל-isolate חדש; בלי זה ה-DAOs נכשלים על
    // QueryLoader לא-מאותחל.
    QueryLoader.seedCache(queryCache);

    final List<SearchResult> found = [];

    for (final target in targets) {
      final database = target.db.untrusted
          ? MyDatabase.untrusted(target.db.path, immutable: target.db.immutable)
          : MyDatabase.withPath(target.db.path, readOnly: true);
      final searchRepository = SeforimRepository(database);

      try {
        // חיבור טרי מתחיל עם ברירות המחדל של SQLite; בלי זה אין mmap
        // והמטמון קטן פי-25 מזה שה-main isolate מקבל.
        await searchRepository.ensureInitialized();

        // Search in each book
        for (final bookId in target.bookIds) {
          if (found.length >= fileLimit) break;

          final book = await searchRepository.getBook(bookId);
          if (book == null) continue;

          final lines = await database.lineDao
              .selectIndexedContentByBookIdRange(
                bookId,
                0,
                book.totalLines - 1,
              );

          // Get TOC entries for path extraction
          final tocEntries = await searchRepository.getBookTocs(bookId);

          late final tocPaths = _TocPaths(book.title, tocEntries);
          String pathAt(int lineIndex) => tocPaths.pathAt(lineIndex);

          for (final line in lines) {
            final reachedLimit = _scanLine(
              found,
              line.content,
              targetGimatria,
              file: book.title,
              lineIndex: line.lineIndex,
              pathAt: pathAt,
              maxPhraseWords: maxPhraseWords,
              fileLimit: fileLimit,
              wholeVerseOnly: wholeVerseOnly,
              gematriaMethod: gematriaMethod,
              useWithKolel: useWithKolel,
            );
            if (reachedLimit) return found;
          }
        }
      } finally {
        database.close();
      }
    }
    return found;
  }

  /// סורק שורה אחת — מה-DB או מקובץ — ומוסיף ל-[found] כל צירוף שערכו
  /// [targetGimatria]. מחזיר true כשהתוצאות הגיעו ל-[fileLimit].
  static bool _scanLine(
    List<SearchResult> found,
    String content,
    int targetGimatria, {
    required String file,
    required int lineIndex,
    required String Function(int lineIndex) pathAt,
    required int maxPhraseWords,
    required int fileLimit,
    required bool wholeVerseOnly,
    required String gematriaMethod,
    required bool useWithKolel,
  }) {
    // דילוג על שורות כותרות (h1-h6)
    if (_headerTagRe.hasMatch(content)) return false;

    // מספר הפסוק מהסוגריים בתחילת השורה; הוא והסוגריים המסולסלים מוסרים.
    final verseNumber =
        _leadingVerseCaptureRe.firstMatch(content)?.group(1) ?? '';
    var cleanLine = content.replaceFirst(_leadingVersePrefixRe, '');
    if (cleanLine.contains('{')) {
      cleanLine = cleanLine.replaceAll(_curlyBracesRe, '');
    }

    final words = lineWords(cleanLine);
    if (words.isEmpty) return false;

    if (wholeVerseOnly) {
      var totalValue = words
          .map((w) => gimatria(w, method: gematriaMethod))
          .fold(0, (a, b) => a + b);
      if (useWithKolel) totalValue += words.length;

      if (totalValue == targetGimatria) {
        found.add(
          SearchResult(
            file: file,
            line: lineIndex + 1,
            text: _cleanHtml(words.join(' ')),
            path: pathAt(lineIndex),
            verseNumber: verseNumber,
          ),
        );
        if (found.length >= fileLimit) return true;
      }
      return false;
    }

    late final path = pathAt(lineIndex);
    final wordValues = words
        .map((w) => gimatria(w, method: gematriaMethod))
        .toList();
    for (int start = 0; start < words.length; start++) {
      int acc = 0;
      for (
        int offset = 0;
        offset < maxPhraseWords && start + offset < words.length;
        offset++
      ) {
        acc += wordValues[start + offset];

        // הכולל: מספר המילים בקטע הנוכחי
        var finalValue = acc;
        if (useWithKolel) {
          finalValue += (offset + 1);
        }

        if (finalValue == targetGimatria) {
          final end = start + offset + 1;
          // ההקשר: עד 3 מילים לפני הקטע ואחריו
          const contextWordsCount = 3;
          final contextStart = start > contextWordsCount
              ? start - contextWordsCount
              : 0;
          final contextEnd = end + contextWordsCount < words.length
              ? end + contextWordsCount
              : words.length;

          found.add(
            SearchResult(
              file: file,
              line: lineIndex + 1,
              text: _cleanHtml(words.sublist(start, end).join(' ')),
              path: path,
              verseNumber: verseNumber,
              contextBefore: contextStart < start
                  ? words.sublist(contextStart, start).join(' ')
                  : '',
              contextAfter: end < contextEnd
                  ? words.sublist(end, contextEnd).join(' ')
                  : '',
            ),
          );
          if (found.length >= fileLimit) return true;
        } else if (finalValue > targetGimatria) {
          break;
        }
      }
    }
    return false;
  }

  /// Extract hierarchical path from TOC entries using the line index.
  ///
  /// This avoids relying on a direct line_toc lookup, which may resolve to the
  /// root book entry and omit the chapter heading for Tanach books.
  @visibleForTesting
  static String extractPathFromTocEntries({
    required int currentLineIndex,
    required String bookTitle,
    required List<TocEntry> tocEntries,
  }) {
    return _TocPaths(bookTitle, tocEntries).pathAt(currentLineIndex);
  }

  /// Legacy file-based search (fallback)
  static Future<List<SearchResult>> _searchInFilesLegacy(
    String folder,
    int targetGimatria, {
    int maxPhraseWords = 8,
    int fileLimit = 1000,
    bool wholeVerseOnly = false,
    bool debug = false,
    String gematriaMethod = 'regular',
    bool useWithKolel = false,
  }) async {
    final List<SearchResult> found = [];
    final dir = Directory(folder);
    if (!await dir.exists()) return found;

    final files = dir
        .list(recursive: true, followLinks: false)
        .where(
          (e) =>
              e is File &&
              documentFormatFromExtension(e.path)?.isPlainText == true,
        )
        .cast<File>();

    await for (final file in files) {
      try {
        // זיהוי קידוד: ספר שנשמר ב-ANSI עברית זרק כאן שגיאת פענוח ודולג בשקט.
        final String content = await readTextFileSmart(file);
        final lines = const LineSplitter().convert(content);

        if (debug) {
          // הדפס קובץ ונקודות בדיקה מהירות
          debugPrint('Scanning file: ${file.path} (lines: ${lines.length})');
        }

        late final headingPaths = _LegacyHeadingPaths(lines);
        String pathAt(int lineIndex) => headingPaths.pathAt(lineIndex);

        for (int i = 0; i < lines.length; i++) {
          final reachedLimit = _scanLine(
            found,
            lines[i],
            targetGimatria,
            file: file.path,
            lineIndex: i,
            pathAt: pathAt,
            maxPhraseWords: maxPhraseWords,
            fileLimit: fileLimit,
            wholeVerseOnly: wholeVerseOnly,
            gematriaMethod: gematriaMethod,
            useWithKolel: useWithKolel,
          );
          if (reachedLimit) return found;
        }
      } catch (e) {
        if (debug) {
          debugPrint('Skipped file ${file.path} due to read error: $e');
        }
        continue;
      }
      if (found.length >= fileLimit) break;
    }
    return found;
  }

  /// מילות השורה לסריקה, אחרי הסרת HTML. הפיצול מדלג על רווחים כפולים, ולכן
  /// אין צורך לכווץ אותם קודם.
  @visibleForTesting
  static List<String> lineWords(String line) =>
      _splitWords(_stripHtml(line).trim());

  /// פיצול ב-[_wordSeparatorRe] במעבר אחד על יחידות הקוד. תו שאינו עברית או
  /// ASCII גלוי (רווח מיוחד, טאב) מעביר את השורה לפיצול ב-RegExp עצמו.
  static List<String> _splitWords(String line) {
    final words = <String>[];
    var start = 0;
    for (var i = 0; i < line.length; i++) {
      final c = line.codeUnitAt(i);
      if (c == 0x20 || c == 0x7C || c == 0x05BE || c == 0x05C0) {
        if (i > start) words.add(line.substring(start, i));
        start = i + 1;
      } else if (c < 0x21 || (c > 0x7E && (c < 0x0590 || c > 0x05FF))) {
        return line
            .split(_wordSeparatorRe)
            .where((w) => w.trim().isNotEmpty)
            .toList();
      }
    }
    if (start < line.length) words.add(line.substring(start));
    return words;
  }

  static String _cleanHtml(String s) =>
      _stripHtml(s).replaceAll(_whitespaceRe, ' ').trim();

  /// ניקוי תגיות HTML ו-HTML entities
  static String _stripHtml(String s) {
    // בלי '<' ו-'&' (רוב השורות) אף החלפה כאן אינה משנה דבר.
    if (!s.contains('<') && !s.contains('&')) return s;
    // הסרת תגיות HTML
    var cleaned = s.replaceAll(_htmlTagRe, '');

    // הסרת HTML entities נפוצות
    cleaned = cleaned.replaceAll('&nbsp;', ' ');
    cleaned = cleaned.replaceAll('&thinsp;', ' ');
    cleaned = cleaned.replaceAll('&ensp;', ' ');
    cleaned = cleaned.replaceAll('&emsp;', ' ');
    cleaned = cleaned.replaceAll('&lt;', '<');
    cleaned = cleaned.replaceAll('&gt;', '>');
    cleaned = cleaned.replaceAll('&amp;', '&');
    cleaned = cleaned.replaceAll('&quot;', '"');
    cleaned = cleaned.replaceAll('&#39;', "'");

    // הסרת כל HTML entities שנשארו (פורמט &#xxxx; או &name;)
    cleaned = cleaned.replaceAll(_namedEntityRe, '');
    cleaned = cleaned.replaceAll(_decimalEntityRe, '');
    return cleaned.replaceAll(_hexEntityRe, '');
  }
}

class _LegacyHeadingPaths {
  static final _headingCaptureRe = RegExp(
    r'<h([1-6])[^>]*>(.*?)</h\1>',
    dotAll: true,
  );

  final List<String> _lines;
  final _headingLines = List<int>.filled(6, -1);
  final _headingTitles = List<String>.filled(6, '');
  int _previousLine = -1;
  String _path = '';

  _LegacyHeadingPaths(this._lines);

  int get _oldestPrimaryHeadingLine =>
      math.min(_headingLines[0], math.min(_headingLines[1], _headingLines[2]));

  String pathAt(int lineIndex) {
    assert(lineIndex >= _previousLine);
    var headingsChanged = false;
    // הכותרות עד ההתאמה הקודמת כבר ידועות. בודקים רק שורות חדשות.
    for (var i = lineIndex; i > _previousLine; i--) {
      final line = _lines[i];
      if (!line.contains('<h')) continue;
      for (final match in _headingCaptureRe.allMatches(line)) {
        final level = int.parse(match.group(1)!) - 1;
        if (_headingLines[level] > _previousLine) continue;
        final title = GimatriaSearch._cleanHtml(match.group(2)!);
        if (title.isEmpty) continue;
        _headingLines[level] = i;
        _headingTitles[level] = title;
        headingsChanged = true;
      }
      if (_oldestPrimaryHeadingLine > _previousLine) break;
    }
    _previousLine = lineIndex;

    if (headingsChanged) {
      // הסריקה לאחור נעצרת אחרי שנמצאו רמות 1–3. כותרת ישנה יותר לא מוצגת.
      final cutoff = math.max(0, _oldestPrimaryHeadingLine);
      _path = [
        for (var level = 0; level < _headingLines.length; level++)
          if (_headingLines[level] >= cutoff) _headingTitles[level],
      ].join(', ');
    }
    return _path;
  }
}

class _TocPaths {
  final String _bookTitle;
  final _entriesById = <int, TocEntry>{};
  final _pathsByHeading = <int, String>{};
  late final List<TocEntry> _headings;

  _TocPaths(this._bookTitle, List<TocEntry> entries) {
    final bestByLine = <int, TocEntry>{};
    var isOrdered = true;
    int? previousLine;
    for (final entry in entries) {
      _entriesById[entry.id] = entry;
      final lineIndex = entry.lineIndex;
      if (lineIndex == null) continue;
      if (previousLine != null && lineIndex < previousLine) isOrdered = false;
      previousLine = lineIndex;

      final previous = bestByLine[lineIndex];
      // ברמות שוות נשמרת הכותרת הראשונה כמו בסריקה של ה-TOC.
      if (previous == null || entry.level > previous.level) {
        bestByLine[lineIndex] = entry;
      }
    }
    _headings = bestByLine.values.toList();
    if (!isOrdered) {
      _headings.sort((a, b) => a.lineIndex!.compareTo(b.lineIndex!));
    }
  }

  String pathAt(int lineIndex) {
    var low = 0;
    var high = _headings.length;
    while (low < high) {
      final middle = low + ((high - low) >> 1);
      if (_headings[middle].lineIndex! <= lineIndex) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    if (low == 0) return '';

    final headingIndex = low - 1;
    return _pathsByHeading.putIfAbsent(
      headingIndex,
      () => _formatPath(_headings[headingIndex]),
    );
  }

  String _formatPath(TocEntry heading) {
    final parts = <String>[];
    TocEntry? current = heading;
    while (current != null) {
      final text = GimatriaSearch._cleanHtml(current.text);
      if (text.isNotEmpty && text != _bookTitle) {
        parts.add(text);
      }

      final parentId = current.parentId;
      current = parentId == null ? null : _entriesById[parentId];
    }

    parts.add(_bookTitle);
    return parts.reversed.join(', ');
  }
}
