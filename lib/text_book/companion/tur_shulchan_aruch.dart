/// The Tur and the four parts of the Shulchan Arukh share their simanim: the
/// toolbar button opens the other book at the siman and seif being read.
library;

import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/services/plugin_ref_line_resolver.dart';
import 'package:otzaria/text_book/utils/reading_position.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/utils/text/find_ref_text_matching.dart';
import 'package:otzaria/utils/text/ref_helper.dart';
import 'package:otzaria/utils/text/ref_key.dart';

const String _tur = 'טור';
const String _shulchanAruch = 'שולחן ערוך';
const List<String> _parts = ['אורח חיים', 'יורה דעה', 'אבן העזר', 'חושן משפט'];

// "הקדמה" and other words are not simanim; the longest siman (תקפח) has four letters.
final RegExp _siman = RegExp(r'^[א-ת]{1,4}$');

final RegExp _seifMarker = RegExp(r'\[סעיף ([א-ת]{1,4})[\] ]');

String _shulchanAruchPart(String part) => '$_shulchanAruch, $part';

/// The books [book] switches to: the Shulchan Arukh parts for the Tur, the Tur
/// for a Shulchan Arukh part, and nothing for any other or unofficial book.
List<String> turShulchanAruchPairTitles(TextBook book) {
  if (!book.source.isOfficial) return const [];
  if (book.title == _tur) {
    return [for (final p in _parts) _shulchanAruchPart(p)];
  }
  return _parts.any((p) => book.title == _shulchanAruchPart(p))
      ? const [_tur]
      : const [];
}

/// The books of [turShulchanAruchPairTitles] for [book] that are in the
/// library.
Future<List<TextBook>> findTurShulchanAruchPairs(TextBook book) async {
  final titles = turShulchanAruchPairTitles(book);
  if (titles.isEmpty) return const [];
  final library = await DataRepository.instance.library;
  return library
      .getAllBooks()
      .whereType<TextBook>()
      .where((b) => b.source.isOfficial && titles.contains(b.title))
      .toList();
}

/// The seif of the last `[סעיף X]` marker in Tur line [rawLine] at or before
/// [fraction] (0..1), else of its first marker; `null` without markers.
String? turSeifAt(String rawLine, double fraction) {
  final clean = cleanLineForSearch(rawLine);
  String? seif;
  for (final match in _seifMarker.allMatches(clean)) {
    if (seif != null && match.start / clean.length > fraction) break;
    seif = match.group(1);
  }
  return seif;
}

/// The book and siman that line [heRef] of [title] points to in the other
/// book: its title, the ref key of the siman's first seif there (`null`
/// outside a siman, e.g. an introduction), and [seifRef] for the seif being
/// read: its ref key in the Shulchan Arukh (from [turSeif], the seif read in
/// the Tur), or its marker's reference in the Tur's seif table. `null` when
/// [heRef] is not a line of the Tur or the Shulchan Arukh.
({String title, String? refKey, String? seifRef})? turShulchanAruchTarget(
  String title,
  String heRef, {
  String? turSeif,
}) {
  // אבן העזר כתוב לפעמים עם רווח כפול אחרי הפסיק.
  final parts = [
    for (final p in heRef.split(',')) p.trim().replaceAll(RegExp(r'\s+'), ' '),
  ];
  if (parts.length < 2 || !_parts.contains(parts[1])) return null;
  final part = parts[1];
  final siman = parts.length > 2 && _siman.hasMatch(parts[2]) ? parts[2] : null;
  if (title == _tur && parts[0] == _tur) {
    return (
      title: _shulchanAruchPart(part),
      refKey: siman == null ? null : buildRefKey('$siman א'),
      seifRef: siman == null || turSeif == null
          ? null
          : buildRefKey('$siman $turSeif'),
    );
  }
  if (title == _shulchanAruchPart(part) && parts[0] == _shulchanAruch) {
    final seif = parts.length > 3 && _siman.hasMatch(parts[3])
        ? parts[3]
        : null;
    return (
      title: _tur,
      refKey: siman == null ? null : buildRefKey('$part $siman א'),
      seifRef: siman == null || seif == null
          ? null
          : '$part סימן $siman סעיף $seif',
    );
  }
  return null;
}

/// Headings above a siman have no heRef; the siman is in the lines under them.
const int _headingLinesToSkip = 4;

/// The line of the marker [reference] in the Tur's seif table, if it has one.
Future<int?> _turSeifLine(TextBook tur, String reference) async {
  final id = tur.id;
  final repository = SqliteDataProvider.instance.repository;
  if (id == null || repository == null) return null;
  final rows = await repository.getAltTocEntriesForReference(
    id,
    tur.title,
    queryTokens: normalizeForFindRefMatch(reference).split(' '),
  );
  final row = rows.where((r) => r['reference'] == reference).firstOrNull;
  return row?['segment'] as int?;
}

/// Where [book] at line [index] switches to among [targets] (the books from
/// [turShulchanAruchPairTitles] that are in the library): the book, the line
/// to open and the seif marker to scroll to in it, or `null` when the line's
/// part is not among [targets]. In the Tur, the seif is the one read at
/// [anchor] in the text from [lineContent].
Future<({TextBook book, int index, String? markerReference})?>
resolveTurShulchanAruchTarget(
  TextBook book,
  int index,
  List<TextBook> targets, {
  String? Function(int line)? lineContent,
  ReadingAnchor? anchor,
}) async {
  ({String title, String? refKey, String? seifRef})? target;
  for (var i = index; i <= index + _headingLinesToSkip && target == null; i++) {
    final heRef = await heRefFromDbLine(book, i);
    if (heRef == null) continue;
    final content = lineContent?.call(i);
    final fraction = anchor?.line == i ? anchor!.intraLineFraction : 0.0;
    target = turShulchanAruchTarget(
      book.title,
      heRef,
      turSeif: content == null ? null : turSeifAt(content, fraction),
    );
  }
  if (target == null) {
    // בלי מיקום (כותרת הספר): ספר יעד יחיד נפתח מתחילתו.
    return targets.length == 1
        ? (book: targets.single, index: 0, markerReference: null)
        : null;
  }
  final title = target.title;
  final targetBook = targets.where((b) => b.title == title).firstOrNull;
  if (targetBook == null) return null;
  final resolver = PluginRefLineResolver();
  final seifRef = target.seifRef;
  if (seifRef != null) {
    final toTur = title == _tur;
    final line = toTur
        ? await _turSeifLine(targetBook, seifRef)
        : await resolver.resolve(book: targetBook, ref: seifRef);
    if (line != null) {
      return (
        book: targetBook,
        index: line,
        markerReference: toTur ? seifRef : null,
      );
    }
  }
  final refKey = target.refKey;
  final line = refKey == null
      ? null
      : await resolver.resolve(book: targetBook, ref: refKey);
  if (refKey != null && line == null) return null;
  return (book: targetBook, index: line ?? 0, markerReference: null);
}
