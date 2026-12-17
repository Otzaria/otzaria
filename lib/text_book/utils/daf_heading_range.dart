import 'package:flutter/foundation.dart';
import 'package:otzaria/data/data_providers/book_database_resolver.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/repository/book_toc_loader.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;

/// גישה לספרייה; מוחלפת בבדיקות.
class DafHeadingSources {
  const DafHeadingSources({
    this.tractateOf = _tractateOf,
    this.tocOf = loadBookToc,
    this.lineCountOf = _lineCountOf,
  });

  /// מסכת הבבלי שאליה [Link] מוביל, או null כשהיעד אינו מסכת.
  final Future<TextBook?> Function(Link link) tractateOf;
  final Future<List<TocEntry>> Function(TextBook tractate) tocOf;
  final Future<int?> Function(TextBook tractate) lineCountOf;
}

/// המקורות שהקוראים משתמשים בהם; בדיקות הקוראים מחליפות אותם.
@visibleForTesting
DafHeadingSources debugDafHeadingSources = const DafHeadingSources();

Future<TextBook?> _tractateOf(Link link) async {
  final book = findTextBookByExactCategory(
    await DataRepository.instance.library,
    utils.getTitleFromPath(link.path2),
    link.targetCategoryId,
  );
  return book != null &&
          book.source == link.targetSource &&
          isTalmudBavliBook(book)
      ? book
      : null;
}

Future<int?> _lineCountOf(TextBook tractate) async {
  final id = tractate.id;
  if (id != null) {
    final record = await BookDatabaseResolver.resolveBookById(
      id,
      source: tractate.source,
    );
    final book = record?.book;
    if (book != null &&
        book.title == tractate.title &&
        book.categoryId == tractate.categoryId &&
        !book.isFileBacked &&
        book.totalLines > 0) {
      return book.totalLines;
    }
  }
  final text = await LibraryProviderManager.instance.getBookText(
    tractate.title,
    categoryId: tractate.categoryId,
    fileType: tractate.fileType,
    preferSource: tractate.source,
  );
  return text?.split('\n').length;
}

final _dafHeading = RegExp(r'^דף\s');

/// כותרת "דף ב." במפרש על הבבלי מקשרת לכל העמוד במסכת: מהשורה שאחרי כותרת
/// העמוד בתוכן העניינים של המסכת ועד לפני הכותרת הבאה (או סוף המסכת).
/// כל מקרה אחר — כותרת אחרת, יעד שאינו מסכת, עמוד שאינו בתוכן העניינים
/// או שמופיע בו יותר מפעם אחת — מחזיר את [source] כמו שהוא.
Future<Link> dafHeadingSourceRange(
  Link source,
  String? headingHtml, {
  DafHeadingSources sources = const DafHeadingSources(),
}) async {
  final heading = _normalized(headingHtml ?? '');
  if (!_dafHeading.hasMatch(heading)) return source;
  try {
    final tractate = await sources.tractateOf(source);
    if (tractate == null) return source;
    final entries = _flatten(await sources.tocOf(tractate)).toList();
    final matches = [
      for (var i = 0; i < entries.length; i++)
        if (_normalized(entries[i].text) == heading) i,
    ];
    if (matches.length != 1) return source;
    final page = entries[matches.single];
    final next = entries
        .skip(matches.single + 1)
        .where((entry) => entry.index > page.index)
        .firstOrNull;
    final last = next != null
        ? next.index - 1
        : (await sources.lineCountOf(tractate) ?? 0) - 1;
    final first = page.index + 1;
    if (last < first) return source;
    return source.withTargetRange(first + 1, last + 1);
  } catch (_) {
    return source;
  }
}

String _normalized(String text) =>
    utils.stripHtmlIfNeeded(text).replaceAll(RegExp(r'\s+'), ' ').trim();

Iterable<TocEntry> _flatten(List<TocEntry> entries) sync* {
  for (final entry in entries) {
    yield entry;
    yield* _flatten(entry.children);
  }
}

/// רק התשובה לבקשה האחרונה נמסרת; [cancel] מבטל גם אותה.
class LatestDafHeadingSource {
  LatestDafHeadingSource({DafHeadingSources? sources})
    : sources = sources ?? debugDafHeadingSources;

  final DafHeadingSources sources;
  int _generation = 0;

  void cancel() => _generation++;

  /// כותרת שאינה כותרת דף נמסרת מיד, כמו קודם.
  void resolve(
    Link source,
    String? headingHtml,
    void Function(Link link) onResolved,
  ) {
    final generation = ++_generation;
    if (!_dafHeading.hasMatch(_normalized(headingHtml ?? ''))) {
      onResolved(source);
      return;
    }
    dafHeadingSourceRange(source, headingHtml, sources: sources).then((link) {
      if (generation == _generation) onResolved(link);
    });
  }
}
