import 'dart:convert';

import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/services/marker_locator.dart';
import 'package:otzaria/marker/services/marker_text_format.dart';
import 'package:otzaria/plugins/models/plugin_reader_selection.dart';
import 'package:otzaria/plugins/services/text_source_map_service.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';

/// כמה פסקאות לכל צד נבדקות לפני כל הספר, כמו בהערות האישיות.
const int markerRelocateWindow = 5;

/// סימון לבדיקה, כנתונים פשוטים שעוברים ל-isolate.
typedef MarkerRelocateInput = ({
  String id,
  int version,
  List<Map<String, dynamic>> segments,
});

/// סימון שהבדיקה שינתה: המקטעים החדשים, לשמירה אם [version] לא השתנה.
typedef MarkerRelocated = ({
  String id,
  int version,
  List<MarkerSegment> segments,
});

/// בודק את [marks] מול [content] (כל הספר) ב-isolate, ומחזיר רק מה שהשתנה.
/// [relink] — מוחזרים כשכל טקסטם נמצא, ורק אז; [settings] — עיצוב לרשימות.
List<MarkerRelocated> relocateMarkerBook(
  List<MarkerRelocateInput> marks,
  String content, {
  Set<String> relink = const {},
  RenderSettings? settings,
  String bookId = '',
}) {
  final paragraphs = MarkerParagraphs(
    content.isEmpty ? const [] : content.split('\n'),
  );
  final result = <MarkerRelocated>[];
  for (final mark in marks) {
    final segments = [
      for (final json in mark.segments) MarkerSegment.fromJson(json),
    ];
    final next = relocateMarkerSegments(segments, paragraphs);
    final linking = relink.contains(mark.id);
    final checked = next ?? segments;
    // סימון שאינו נמצא כולו נשאר בספרו: אולי הוא שייך לספר אחר.
    if (linking && checked.any((s) => s.status != MarkerAnchorStatus.active)) {
      continue;
    }
    final formatted = settings == null
        ? null
        : _withHtml(checked, paragraphs, settings, bookId);
    if (next == null && formatted == null && !linking) continue;
    result.add((
      id: mark.id,
      version: mark.version,
      segments: formatted ?? checked,
    ));
  }
  return result;
}

/// [segments] עם עיצוב לרשימות למקטע שנמצא ואין לו; null כשלא נוסף דבר.
List<MarkerSegment>? _withHtml(
  List<MarkerSegment> segments,
  MarkerParagraphs paragraphs,
  RenderSettings settings,
  String bookId,
) {
  List<MarkerSegment>? formatted;
  for (var i = 0; i < segments.length; i++) {
    final segment = segments[i];
    if (segment.html != null ||
        segment.status != MarkerAnchorStatus.active ||
        segment.sectionIndex >= paragraphs.length) {
      continue;
    }
    final raw = paragraphs.raw(segment.sectionIndex);
    final html = markerSegmentHtml(
      bookId: bookId,
      sectionIndex: segment.sectionIndex,
      rawText: raw,
      processedHtml: TextRendererService.processText(raw, settings),
      range: segment.range,
      holyNames: TextSourceMapService.holyNamesFor(raw, settings),
    );
    if (html == null) continue;
    (formatted ??= [...segments])[i] = segment.copyWith(html: html);
  }
  return formatted;
}

/// שורות הספר כפי שהקורא מחלק אותן, עם טקסט המקור של כל אחת לפי בקשה.
class MarkerParagraphs {
  MarkerParagraphs(this._lines)
    : _sources = List.filled(_lines.length, null),
      _letters = List.filled(_lines.length, null);

  final List<String> _lines;
  final List<String?> _sources;
  final List<String?> _letters;

  int get length => _lines.length;

  /// השורה כפי שהיא בקובץ, עם התגיות.
  String raw(int index) => _lines[index];

  /// הטקסט שהקורא מאתר בו סימונים: `stripHtml` של השורה.
  String source(int index) =>
      _sources[index] ??= TextRendererService.stripHtml(_lines[index]);

  /// האותיות בלבד, לסינון מהיר של פסקאות שאין בהן את הטקסט כלל.
  String letters(int index) =>
      _letters[index] ??= markerLetters(source(index)).join();

  /// אותיות כל הספר ברצף, ותחילת כל שורה בו; נבנה רק כשמחפשים בכל הספר.
  late final ({String text, List<int> starts}) _book = () {
    final text = StringBuffer();
    final starts = <int>[];
    for (var i = 0; i < length; i++) {
      starts.add(text.length);
      // מפריד שאינו אות: טקסט אינו נמצא על גבול של שתי שורות.
      text
        ..write(letters(i))
        ..write('\n');
    }
    return (text: text.toString(), starts: starts);
  }();

  /// השורות שיש בהן את האותיות [needle], בסדר עולה.
  Iterable<int> linesContaining(String needle) sync* {
    if (needle.isEmpty) return;
    final book = _book;
    var last = -1;
    for (
      var at = book.text.indexOf(needle);
      at >= 0;
      at = book.text.indexOf(needle, at + 1)
    ) {
      final line = _lineAt(book.starts, at);
      if (line != last) yield last = line;
    }
  }

  static int _lineAt(List<int> starts, int offset) {
    var low = 0;
    var high = starts.length - 1;
    while (low < high) {
      final mid = (low + high + 1) >> 1;
      if (starts[mid] <= offset) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    return low;
  }
}

/// המקטעים אחרי בדיקה מול [paragraphs] (null — לא השתנה דבר): במקום, בחלון
/// ואז בכל הספר; בכל שלב רק מקום יחיד שבו הסימון כולו נמצא, עם הקשר מלא.
List<MarkerSegment>? relocateMarkerSegments(
  List<MarkerSegment> segments,
  MarkerParagraphs paragraphs,
) {
  final count = paragraphs.length;
  final inPlace = [
    for (final segment in segments)
      segment.sectionIndex < count
          ? locateMarkerSegment(
              segment,
              paragraphs.source(segment.sectionIndex),
            )
          : MarkerLocation.notFound,
  ];
  List<MarkerSegment> placed() => [
    for (var i = 0; i < segments.length; i++)
      _foundAt(segments[i], segments[i].sectionIndex, inPlace[i].range!),
  ];
  final List<MarkerSegment> next;
  if (inPlace.every((location) => location.found)) {
    // נמצא במקום בלי ההקשר המלא, ופסקה סמוכה מחזיקה אותו עם ההקשר המלא:
    // שני מקומות אפשריים, וספק אינו ניחוש — דורש תיקון, והעוגן נשמר.
    final full = [
      for (var i = 0; i < segments.length; i++)
        // אותו עוגן בדיוק: הטקסט סביבו לא השתנה.
        identical(inPlace[i].range, segments[i].range) ||
            locateMarkerSegment(
              segments[i],
              paragraphs.source(segments[i].sectionIndex),
              fullContext: true,
            ).found,
    ];
    next =
        full.every((ok) => ok) ||
            _moved(segments, paragraphs, nearOnly: true) == null
        ? placed()
        : [
            for (final segment in segments)
              segment.copyWith(status: MarkerAnchorStatus.stale),
          ];
  } else {
    next =
        _moved(segments, paragraphs) ??
        [
          for (var i = 0; i < segments.length; i++)
            inPlace[i].found
                ? _foundAt(
                    segments[i],
                    segments[i].sectionIndex,
                    inPlace[i].range!,
                  )
                : segments[i].copyWith(status: MarkerAnchorStatus.stale),
        ];
  }
  return _sameJson(segments, next) ? null : next;
}

/// המיקום שנמצא זהה למיקום השמור.
bool _unchanged(MarkerSegment segment, PluginTextRangeAnchor range) =>
    segment.range.start.grapheme == range.start.grapheme &&
    segment.range.end.grapheme == range.end.grapheme;

/// המקטע כשנמצא ב-[range] של פסקה [section]: מיקום שזז, גם בתוך אותה פסקה,
/// נשמר לצד העוגן המקורי, כדי שהמקום השמור יתאים למקום שנצבע.
MarkerSegment _foundAt(
  MarkerSegment segment,
  int section,
  PluginTextRangeAnchor range,
) {
  if (section == segment.sectionIndex && _unchanged(segment, range)) {
    return _active(segment);
  }
  final home =
      section == segment.originalSection &&
      segment.originalRange.start.grapheme == range.start.grapheme &&
      segment.originalRange.end.grapheme == range.end.grapheme;
  return MarkerSegment(
    sectionIndex: segment.originalSection,
    range: segment.originalRange,
    moved: home ? null : (sectionIndex: section, range: range),
    legacyId: segment.legacyId,
    html: segment.html,
  );
}

MarkerSegment _active(MarkerSegment segment) =>
    segment.status == MarkerAnchorStatus.active
    ? segment
    : segment.copyWith(status: MarkerAnchorStatus.active);

/// המקום שהסימון כולו עבר אליו, בפריסה שלו; null כשאין מקום יחיד.
List<MarkerSegment>? _moved(
  List<MarkerSegment> segments,
  MarkerParagraphs paragraphs, {
  bool nearOnly = false,
}) {
  final count = paragraphs.length;
  final firstOriginal = segments.first.originalSection;
  final now = segments.first.sectionIndex;
  final span = segments.last.originalSection - firstOriginal;
  final needles = [
    for (final segment in segments)
      markerLetters(segment.originalRange.exactText).join(),
  ];

  List<MarkerSegment>? placeAt(int first) {
    if (first < 0 || first + span >= count) return null;
    final placed = <MarkerSegment>[];
    for (var i = 0; i < segments.length; i++) {
      final segment = segments[i];
      final at = first + segment.originalSection - firstOriginal;
      if (needles[i].isEmpty || !paragraphs.letters(at).contains(needles[i])) {
        return null;
      }
      final home = at == segment.originalSection;
      final location = locateMarkerSegment(
        segment.original,
        paragraphs.source(at),
        fullContext: !home,
      );
      if (!location.found) return null;
      placed.add(
        MarkerSegment(
          sectionIndex: segment.originalSection,
          range: segment.originalRange,
          moved: home ? null : (sectionIndex: at, range: location.range!),
          legacyId: segment.legacyId,
          // אותו טקסט מסומן, ולכן אותו עיצוב לרשימות.
          html: segment.html,
        ),
      );
    }
    return placed;
  }

  List<MarkerSegment>? unique(Iterable<int> firsts) {
    List<MarkerSegment>? found;
    for (final first in firsts) {
      final placed = placeAt(first);
      if (placed == null) continue;
      if (found != null) return const [];
      found = placed;
    }
    return found;
  }

  final window = [
    for (var d = 1; d <= markerRelocateWindow; d++) ...[now - d, now + d],
  ];
  final near = unique(window);
  if (near != null) return near.isEmpty ? null : near;
  if (nearOnly) return null;
  // כל הספר: רק שורות שיש בהן את אותיות המקטע הראשון.
  final far = unique([
    for (final first in paragraphs.linesContaining(needles.first))
      if ((first - now).abs() > markerRelocateWindow) first,
  ]);
  return far == null || far.isEmpty ? null : far;
}

bool _sameJson(List<MarkerSegment> a, List<MarkerSegment> b) =>
    jsonEncode([for (final s in a) s.toJson()]) ==
    jsonEncode([for (final s in b) s.toJson()]);
