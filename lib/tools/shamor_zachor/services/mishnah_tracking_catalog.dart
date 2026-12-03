import 'dart:convert';

import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;
import 'package:otzaria/utils/text/numeral_formats.dart';
import 'package:otzaria/migration/database/db_capabilities.dart';

import '../models/book_model.dart';

/// אותו מקור נתונים במסלול האתחול ובטעינה המאוחרת של ספר בודד.
/// אין פענוח טקסט, הוספת TOC או כתיבה למסד הספרים.
Map<String, dynamic>? loadMishnahTrackingCatalog(
  sqlite3.Database db,
  Map<String, dynamic> book,
  List<BookSection> chapters, {
  DbCapabilities? capabilities,
}) {
  final reference = book['heRef'];
  if (book['isBaseBook'] != 1 && book['isBaseBook'] != true) return null;
  if (book['isPersonal'] == 1 || book['isPersonal'] == true) return null;
  if (reference is! String ||
      !reference.startsWith('משנה ') ||
      reference.contains(',')) {
    return null;
  }
  final sourceId = book['sourceId'];
  if (sourceId is! int || sourceId <= 0) return null;
  final bookId = book['id'];
  if (bookId is! int || bookId <= 0) return null;
  final schema = capabilities ?? DbCapabilities.probe(db);
  if (!['id', 'name'].every((column) => schema.hasColumn('source', column)) ||
      !['id', 'bookId', 'lineIndex', 'heRef'].every(
        (column) => schema.hasColumn('line', column),
      ) ||
      !['bookId', 'lineId'].every(
        (column) => schema.hasColumn('tocEntry', column),
      )) {
    return null;
  }
  final source = db.select('SELECT name FROM source WHERE id = ?', [sourceId]);
  if (source.length != 1 || source.single['name'] != 'Sefaria') return null;
  final rows = db.select(
    'SELECT id, bookId, lineIndex, heRef FROM line '
    'WHERE bookId = ? AND (trim(heRef) <> ? OR NOT EXISTS ('
    'SELECT 1 FROM tocEntry WHERE tocEntry.bookId = line.bookId '
    'AND tocEntry.lineId = line.id)) ORDER BY lineIndex, id',
    [bookId, ''],
  );
  return buildMishnahTrackingCatalog(
    bookId: bookId,
    bookReference: reference,
    chapters: chapters,
    lines: rows.map((row) => Map<String, dynamic>.from(row)).toList(),
  );
}

/// כתובות הגנרטור הן "משנה ברכות, א, א". נדרשים שני מפלסים מלאים,
/// פרקים קיימים וכתובת יחידה לכל שורה: ספר לא מזוהה נשאר במעקב הקיים.
Map<String, dynamic>? buildMishnahTrackingCatalog({
  required int bookId,
  required String bookReference,
  required List<BookSection> chapters,
  required List<Map<String, dynamic>> lines,
}) {
  // The generator keeps the book title as a parent heading. Legacy progress
  // addresses the leaves in DFS order, so use that exact chapter order here.
  final chapterLeaves = <BookSection>[];
  void collect(BookSection section) {
    if (section.isLeaf) {
      chapterLeaves.add(section);
    } else {
      section.children.forEach(collect);
    }
  }

  chapters.forEach(collect);
  if (bookId <= 0 ||
      !bookReference.startsWith('משנה ') ||
      chapterLeaves.isEmpty ||
      lines.isEmpty) {
    return null;
  }
  final grouped = <int, List<BookSection>>{};
  final references = <String, String>{};
  var previousLine = -1;
  for (final line in lines) {
    final id = line['id'];
    final index = line['lineIndex'];
    final raw = line['heRef'];
    if (line['bookId'] != bookId ||
        id is! int ||
        id <= 0 ||
        index is! int ||
        index <= previousLine ||
        raw is! String) {
      return null;
    }
    previousLine = index;
    final address = raw.split(',').map((part) => part.trim()).toList();
    if (address.length != 3 || address.first != bookReference.trim()) {
      return null;
    }
    final chapterNumber = _number(address[1]);
    final mishnahNumber = _number(address[2]);
    if (chapterNumber == null ||
        mishnahNumber == null ||
        chapterNumber > chapterLeaves.length) {
      return null;
    }
    final chapter = chapterLeaves[chapterNumber - 1];
    if (chapter.title != 'פרק ${toHebrewNumeral(chapterNumber)}' ||
        index < chapter.startPage ||
        index > chapter.endPage) {
      return null;
    }
    final units = grouped.putIfAbsent(chapterNumber, () => []);
    final key = 'mishnah:$id';
    if (mishnahNumber != units.length + 1 || references.containsKey(key)) {
      return null;
    }
    references[key] = address.join(', ');
    units.add(
      BookSection(
        id: key,
        title: 'משנה ${toHebrewNumeral(mishnahNumber)}',
        level: chapter.level + 1,
        startPage: index,
        endPage: index,
      ),
    );
  }
  if (grouped.length != chapterLeaves.length) return null;
  return {
    'source': jsonEncode([bookId, 'Sefaria', bookReference.trim()]),
    'references': references,
    'sections': [
      for (var index = 0; index < chapterLeaves.length; index++)
        BookSection(
          id: chapterLeaves[index].id,
          title: chapterLeaves[index].title,
          level: chapterLeaves[index].level,
          startPage: chapterLeaves[index].startPage,
          endPage: chapterLeaves[index].endPage,
          children: grouped[index + 1]!,
        ).toJson(),
    ],
  };
}

int? _number(String value) {
  final bare = value.replaceAll(RegExp('[\u05f3\u05f4"\x27]'), '');
  final number = gematriaToNumber(bare);
  return number > 0 && number <= 499 && toHebrewNumeral(number) == bare
      ? number
      : null;
}
