// The heading path of a personal document's line, as the old engine built it
// while indexing: a text book's `<h…>` lines, a PDF's bookmark and page.
import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:otzaria_search/seforim_db.dart';

import 'noted_line.dart' show pageText, personalLineOf;

/// [doc] with each line's locator = the line of the heading above it (0 before
/// the first one): a section's lines share it, and the headings can be listed.
UserDocument withHeadingLocators(UserDocument doc) {
  var heading = 0;
  return UserDocument(doc.key, doc.stamp, [
    for (final (i, line) in doc.lines.indexed)
      UserDocumentLine(
        line.text,
        locator: line.noCross ? heading = i : heading,
        sectionId: line.sectionId,
        noCross: line.noCross,
      ),
  ]);
}

/// The PDF [doc] with each page as one line, since a PDF's lines are where the
/// layout wrapped: a page is one result, and its words are one paragraph.
/// A page that is missing between two others leaves an empty line, so no
/// phrase continues across it.
UserDocument withWholePages(UserDocument doc) {
  final pages = <UserDocumentLine>[];
  for (final lines in doc.lines.splitBetween(
    (a, b) => a.locator != b.locator,
  )) {
    final page = lines.first.locator;
    final next = pages.isEmpty ? page : pages.last.locator + 1;
    if (page != next) {
      pages.add(UserDocumentLine('', locator: next, sectionId: next + 1));
    }
    pages.add(
      UserDocumentLine(
        pageText([
          for (final line in lines)
            if (line.text.isNotEmpty) line.text,
        ]),
        locator: page,
        sectionId: page + 1,
      ),
    );
  }
  return UserDocument(doc.key, doc.stamp, pages);
}

const _bookmarksTag = '<bookmarks data="';

/// The PDF [doc] with its pages' bookmarks in a tag that opens its first
/// line: the index and every reader of the text skip a tag. A page's
/// reference in [bytes] and [ends] (`addPdfBookBytes`) is
/// `title, bookmark, עמוד N`, or `title, עמוד N`.
UserDocument withBookmarks(
  UserDocument doc,
  String title,
  List<int> bytes,
  List<int> ends,
  List<int> pageIndexes,
) {
  final runs = <List<Object>>[];
  for (final (i, page) in pageIndexes.indexed) {
    final reference = utf8.decode(
      bytes.sublist(i == 0 ? 0 : ends[2 * i - 1], ends[2 * i]),
      allowMalformed: true,
    );
    final start = title.length + 2;
    final end = reference.length - ', עמוד ${page + 1}'.length;
    final bookmark = start < end ? reference.substring(start, end) : '';
    if ((runs.lastOrNull?.last ?? '') != bookmark) runs.add([page, bookmark]);
  }
  if (doc.isEmpty || runs.isEmpty) return doc;
  final first = doc.lines.first;
  final data = base64.encode(utf8.encode(jsonEncode(runs)));
  return UserDocument(doc.key, doc.stamp, [
    UserDocumentLine(
      '$_bookmarksTag$data">${first.text}',
      locator: first.locator,
      sectionId: first.sectionId,
      noCross: first.noCross,
    ),
    ...doc.lines.skip(1),
  ]);
}

/// Headings of the user index's documents, read once per document.
class UserHeadings {
  UserHeadings(this._lib);
  final SeforimLibrary _lib;

  static final _byLibrary = Expando<UserHeadings>();
  static UserHeadings of(SeforimLibrary lib) =>
      _byLibrary[lib] ??= UserHeadings(lib);

  /// Book id -> its stamp and (first line or page, heading path), ascending.
  final _cache = <int, (String, List<(int, String)>)>{};

  /// The reference of each user line of [lines], by line id. [bookOf] names
  /// a document and says whether it is a PDF.
  Future<Map<int, String>> references(
    Map<int, UserLineSource> lines,
    ({String title, bool isPdf}) Function(int bookId, UserLineSource) bookOf,
  ) async {
    if (lines.isEmpty) return const {};
    final books = {
      for (final e in lines.entries)
        userBookOf(e.key): bookOf(userBookOf(e.key), e.value),
    };
    await _load(books.map((id, book) => MapEntry(id, book.isPdf)));
    return {
      for (final MapEntry(key: id, value: source) in lines.entries)
        id: _reference(
          books[userBookOf(id)]!,
          _cache[userBookOf(id)]?.$2 ?? const [],
          source,
        ),
    };
  }

  static String _reference(
    ({String title, bool isPdf}) book,
    List<(int, String)> headings,
    UserLineSource source,
  ) {
    final at = book.isPdf ? source.locator : source.line;
    final next = headings.lowerBound((at + 1, ''), (a, b) => a.$1 - b.$1);
    final heading = next == 0 ? '' : headings[next - 1].$2;
    if (!book.isPdf) return heading;
    return [
      book.title,
      if (heading.isNotEmpty) heading,
      'עמוד ${source.locator + 1}',
    ].join(', ');
  }

  Future<void> _load(Map<int, bool> books) async {
    final wanted = <int, List<int>>{};
    final stamps = <int, String>{};
    for (final doc in await _lib.documents()) {
      final isPdf = books[doc.bookId];
      if (isPdf == null || _cache[doc.bookId]?.$1 == doc.stamp) continue;
      stamps[doc.bookId] = doc.stamp;
      wanted[doc.bookId] = doc.lines == 0
          ? const []
          : isPdf
          ? [_lineId(doc.bookId, 0)]
          : await _headingLines(doc);
    }
    if (wanted.isEmpty) return;
    final ids = [for (final lines in wanted.values) ...lines];
    final texts = {
      for (final (i, text) in (await _lib.userLineTexts(ids)).indexed)
        ids[i]: text == null ? null : personalLineOf(text),
    };
    for (final MapEntry(key: book, value: lines) in wanted.entries) {
      _cache[book] = (
        stamps[book]!,
        books[book]!
            ? _bookmarks(lines.isEmpty ? null : texts[lines.single])
            : _paths(book, lines, texts),
      );
    }
  }

  static int _lineId(int bookId, int line) =>
      userIdBase + ((bookId - userIdBase) << userLineBits) + line;

  /// The heading lines of a document fed [withHeadingLocators], from its end.
  Future<List<int>> _headingLines(UserDocumentInfo doc) async {
    final out = <int>[];
    var line = doc.lines - 1;
    while (line >= 0) {
      final source = (await _lib.lineSources([_lineId(doc.bookId, line)]))
          .first;
      final heading = source?.locator ?? 0;
      out.add(_lineId(doc.bookId, heading));
      line = heading - 1;
    }
    return out.reversed.toList();
  }

  /// The old engine's trail: a heading replaces the entry of its own level
  /// (the first four characters, `<h2>`) and everything after it.
  static List<(int, String)> _paths(
    int book,
    List<int> lines,
    Map<int, String?> texts,
  ) {
    final out = <(int, String)>[];
    final trail = <String>[];
    for (final id in lines) {
      final text = texts[id];
      if (text == null || text.length < 4 || !text.startsWith('<h')) continue;
      final level = text.substring(0, 4);
      final same = trail.indexWhere((entry) => entry.startsWith(level));
      if (same >= 0) trail.length = same;
      trail.add(text);
      out.add((id - _lineId(book, 0), trail.map(_headingText).join(', ')));
    }
    return out;
  }

  static final _spaces = RegExp(r'&(?:nbsp|thinsp|ensp|emsp);|<br\s*/?>|\s+');
  static final _markup = RegExp(r'<[^>]*>|&[^;]+;');
  static String _headingText(String html) => html
      .replaceAll(_spaces, ' ')
      .replaceAll(_markup, '')
      .replaceAll(RegExp(' +'), ' ')
      .trim();

  static List<(int, String)> _bookmarks(String? line) {
    if (line == null || !line.startsWith(_bookmarksTag)) return const [];
    final data = line.substring(_bookmarksTag.length, line.indexOf('">'));
    return [
      for (final run in jsonDecode(utf8.decode(base64.decode(data))) as List)
        ((run as List)[0] as int, run[1] as String),
    ];
  }
}
