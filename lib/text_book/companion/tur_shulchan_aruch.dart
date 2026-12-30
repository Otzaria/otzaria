/// The Tur and the four parts of the Shulchan Arukh share their simanim: the
/// toolbar button opens the other book at the siman and seif being read.
library;

import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/services/plugin_ref_line_resolver.dart';
import 'package:otzaria/text_book/utils/reading_position.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/utils/text/ref_helper.dart';
import 'package:otzaria/utils/text/ref_key.dart';

const String _tur = 'טור';
const String _shulchanAruch = 'שולחן ערוך';
const List<String> _parts = ['אורח חיים', 'יורה דעה', 'אבן העזר', 'חושן משפט'];

bool isOfficialTur(TextBook book) =>
    book.title == _tur && book.source.isOfficial;

// "הקדמה" and other words are not simanim; the longest siman (תקפח) has four letters.
final RegExp _siman = RegExp(r'^[א-ת]{1,4}$');

final RegExp _seifMarker = RegExp(
  r'\[סעיף ([א-ת]{1,4})[\] ]|\[(סעיפים ([א-ת]{1,4}(?:, ?[א-ת]{1,4})+))\]',
);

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

/// סעיף מהסמן האחרון שהופיע עד [fraction] בשורה [rawLine], או מהסמן הראשון.
/// בסמן משותף מוחזר הסעיף הראשון שמופיע בו.
String? turSeifAt(String rawLine, double fraction, {double tolerance = 0}) =>
    _seifAt(_seifMarkersIn(rawLine).markers, fraction, tolerance);

typedef _SeifMarker = ({double fraction, String seif});
typedef _SeifMarkers = ({int cleanLength, List<_SeifMarker> markers});

// מספר עוגנים בתפריט עשויים להפנות לאותו סימן ארוך.
final _recentSeifMarkers = <String, _SeifMarkers>{};
const _retainedSimanim = 8;
const _retainedSimanMaxLength = 64 * 1024;

_SeifMarkers _seifMarkersIn(String rawLine) {
  final cached = _recentSeifMarkers.remove(rawLine);
  if (cached != null) {
    _recentSeifMarkers[rawLine] = cached;
    return cached;
  }
  final clean = cleanLineForSearch(rawLine);
  final result = (
    cleanLength: clean.length,
    markers: [
      for (final marker in _seifMarker.allMatches(clean))
        (
          fraction: marker.start / clean.length,
          seif: marker[1] ?? marker[3]!.split(',').first,
        ),
    ],
  );
  if (rawLine.length <= _retainedSimanMaxLength) {
    if (_recentSeifMarkers.length == _retainedSimanim) {
      _recentSeifMarkers.remove(_recentSeifMarkers.keys.first);
    }
    _recentSeifMarkers[rawLine] = result;
  }
  return result;
}

String? _seifAt(List<_SeifMarker> markers, double fraction, double tolerance) {
  _SeifMarker? selected;
  for (final marker in markers) {
    final distance = marker.fraction - fraction;
    if (selected != null && distance > 0) {
      // ליד גבול, נצמדים רק לסמן הבא ורק אם הוא קרוב מהסמן שכבר עברנו.
      if (distance <= tolerance && distance < fraction - selected.fraction) {
        selected = marker;
      }
      break;
    }
    selected = marker;
    if (distance > 0) break;
  }
  return selected?.seif;
}

/// הסעיף שבו נמצא [anchor] בטור: בטור כל סימן הוא שורה אחת, והסעיפים
/// מסומנים בתוכה (#7848). null בכל ספר אחר, או כשטקסט השורה לא נטען.
String? turSeifAtAnchor(
  TextBook book,
  ReadingAnchor anchor,
  String? Function(int line) lineContent,
) {
  if (!isOfficialTur(book)) return null;
  final content = lineContent(anchor.line);
  if (content == null) return null;
  final siman = _seifMarkersIn(content);
  if (siman.markers.isEmpty) return null;
  // המדידה הגאומטרית יכולה לנחות מעט לפני שבר הסמן. מעגלים עד חצי תו נקי.
  return _seifAt(
    siman.markers,
    anchor.intraLineFraction,
    0.5 / siman.cleanLength,
  );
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
  final siman = reference.indexOf(' סימן ');
  final seif = reference.indexOf(' סעיף ', siman + 1);
  return repository.getAltTocLineAtPath(
    id,
    'ShulchanArukhSeifim',
    reference.substring(0, siman),
    reference.substring(siman + 1, seif),
    reference.substring(seif + 1),
  );
}

// המסד מאנדקס סמנים יחידים בלבד. לסמן משותף קוראים רק את שורות הסימן.
Future<({int index, String markerReference})?> _sharedTurMarker(
  TextBook tur,
  int simanStart,
  String reference,
) async {
  final id = tur.id;
  final dbPath = SqliteDataProvider.instance.dbPath;
  if (id == null || dbPath.isEmpty) return null;
  final seif = reference.split(' ').last;
  final lines = await DbReadWorker.refSectionLines(dbPath, id, simanStart)
      .onError<DbReadWorkerBusy>((_, _) => const [])
      .onError<DbReadWorkerSuspended>((_, _) => const []);
  for (final line in lines) {
    if (!line.content.contains('סעיפים')) continue;
    for (final marker in _seifMarker.allMatches(
      cleanLineForSearch(line.content),
    )) {
      final list = marker[3];
      if (list != null && list.split(',').any((part) => part.trim() == seif)) {
        return (index: line.lineIndex, markerReference: marker[2]!);
      }
    }
  }
  return null;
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
  double anchorTolerance = 0,
}) async {
  ({String title, String? refKey, String? seifRef})? target;
  var atSourceLine = false;
  for (var i = index; i <= index + _headingLinesToSkip && target == null; i++) {
    final heRef = await heRefFromDbLine(book, i);
    if (heRef == null) continue;
    atSourceLine = i == index;
    final content = atSourceLine && book.title == _tur
        ? lineContent?.call(i)
        : null;
    final currentAnchor = anchor?.line == i ? anchor : null;
    target = turShulchanAruchTarget(
      book.title,
      heRef,
      turSeif: content == null
          ? null
          : turSeifAt(
              content,
              currentAnchor?.intraLineFraction ?? 0,
              tolerance: currentAnchor == null ? 0 : anchorTolerance,
            ),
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
  final seifRef = atSourceLine ? target.seifRef : null;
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
  if (title == _tur && line != null && seifRef != null) {
    final marker = await _sharedTurMarker(targetBook, line, seifRef);
    if (marker != null) {
      return (
        book: targetBook,
        index: marker.index,
        markerReference: marker.markerReference,
      );
    }
  }
  return (book: targetBook, index: line ?? 0, markerReference: null);
}
