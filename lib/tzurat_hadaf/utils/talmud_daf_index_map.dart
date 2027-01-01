import 'package:otzaria/models/books.dart';
import 'package:otzaria/tzurat_hadaf/models/talmud_daf_ref.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';

/// המסכת במסד צורת הדף שמתאימה ל-[book], או null.
///
/// רק מסכת בבלי (טקסט או ה-PDF הנלווה) שכותרתה היא שם מסכת ב-[tracts].
String? talmudDafTractFor(Book book, Iterable<String> tracts) {
  if (!book.isOfficialLibraryBook || !isTalmudBavliBook(book)) return null;
  final title = book.title.trim();
  return tracts.contains(title) ? title : null;
}

/// יעד במעבר מעמוד לשורה: [exact] false כשלעמוד אין כותרת בתוכן העניינים
/// והשורה היא של העמוד הקודם שיש לו כותרת.
typedef TalmudDafTextTarget = ({int index, bool exact});

/// מיפוי בין שורות ספר הטקסט של מסכת לבין עמודיה במסד צורת הדף.
///
/// העוגנים הם כותרות "דף X." / "דף X:" בתוכן העניינים, כמו במיפוי ה-PDF
/// (`page_converter.dart`); בין עוגנים שורה שייכת לעמוד של העוגן שלפניה.
class TalmudDafIndexMap {
  TalmudDafIndexMap._(
    this.stems,
    this._anchorIndices,
    this._anchorPages, [
    this._sourceRanges,
    this._pageLabels = const {},
  ]);

  factory TalmudDafIndexMap.fromSourceRanges(
    List<String> stems,
    Map<int, List<(int, int)>> ranges, {
    List<TocEntry> toc = const [],
  }) {
    final anchors = [
      for (final entry in ranges.entries)
        if (entry.value.isNotEmpty)
          (
            page: entry.key,
            index: entry.value.map((r) => r.$1).reduce((a, b) => a < b ? a : b),
          ),
    ]..sort((a, b) => a.index.compareTo(b.index));
    final orderedToc = flattenToc(toc).toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    final labels = <int, String>{};
    for (final anchor in anchors) {
      for (final entry in orderedToc) {
        if (entry.index <= anchor.index) labels[anchor.page] = entry.text;
      }
    }
    return TalmudDafIndexMap._(
      List.unmodifiable(stems),
      [for (final a in anchors) a.index],
      [for (final a in anchors) a.page],
      Map.unmodifiable({
        for (final e in ranges.entries)
          e.key: List<(int, int)>.unmodifiable(e.value),
      }),
      Map.unmodifiable(labels),
    );
  }

  final Map<int, List<(int, int)>>? _sourceRanges;
  final Map<int, String> _pageLabels;
  String? labelForPage(int page) {
    final label = _pageLabels[page];
    if (label == null || !hasSourceRanges) return label;
    return '$label · ${stems[page]}';
  }

  /// הכותרת שהקורא מציג לעמוד [stem].
  String labelForStem(String stem) {
    final i = stems.indexOf(stem);
    return (i < 0 ? null : labelForPage(i)) ??
        TalmudDafPosition.fromStem(stem)?.tocLabel ??
        stem;
  }

  /// הכותרת של העמודים [pages] לפי מה שיש עליהם מהספר: טווח הכתובות
  /// ([refOf]) של שורותיו, ו"הקדמות" לעמוד שלפני השורה הראשונה של הספר.
  /// עמוד בלי שורה של הספר אחרי תחילתו (עמוד פירושים) שייך לשורה שלפניו.
  /// null כשאין כתובת לשורות (ספר בלי heRef), ואז נשארת התווית של העמוד.
  Future<String?> titleForPages(
    Iterable<int> pages,
    Future<String?> Function(int line) refOf,
  ) async {
    int? first, last;
    var introduction = false;
    for (final page in pages) {
      final lines = sourceLinesOf(page) ?? const <int>[];
      final from = lines.firstOrNull ?? _lastLineBefore(page);
      final to = lines.lastOrNull ?? from;
      if (from == null || to == null) {
        introduction = true;
        continue;
      }
      if (first == null || from < first) first = from;
      if (last == null || to > last) last = to;
    }
    if (first == null || last == null) return introduction ? 'הקדמות' : null;
    final start = await refOf(first);
    final end = last == first ? start : await refOf(last);
    if (start == null || end == null) return null;
    final range = end == start
        ? start
        : '$start–${_withoutSharedHead(start, end)}';
    return introduction ? 'הקדמות–$range' : range;
  }

  int? _lastLineBefore(int page) {
    for (var p = page - 1; p >= 0; p--) {
      final line = sourceLinesOf(p)?.lastOrNull;
      if (line != null) return line;
    }
    return null;
  }

  bool get hasSourceRanges => _sourceRanges != null;

  /// null במסלול תוכן העניינים; רשימה ריקה לעמוד ללא מקור הספר הנבחר.
  List<int>? sourceLinesOf(int page) {
    final ranges = _sourceRanges;
    if (ranges == null) return null;
    final lines = <int>{};
    for (final (first, last) in ranges[page] ?? <(int, int)>[]) {
      for (var i = first; i <= last; i++) {
        lines.add(i);
      }
    }
    return lines.toList()..sort();
  }

  /// [stems] - עמודי המסכת במסד, בסדר. [toc] - שורשי תוכן העניינים של הספר.
  factory TalmudDafIndexMap.fromToc(List<String> stems, List<TocEntry> toc) {
    final pageByKey = <int, int>{};
    for (var i = 0; i < stems.length; i++) {
      final pos = TalmudDafPosition.fromStem(stems[i]);
      if (pos != null) pageByKey.putIfAbsent(pos.order, () => i);
    }
    final anchors = <({int index, int page})>[];
    final seenPages = <int>{};
    for (final entry in flattenToc(toc)) {
      final pos = TalmudDafPosition.fromTocLabel(entry.text);
      if (pos == null) continue;
      final page = pageByKey[pos.order];
      if (page == null || !seenPages.add(page)) continue;
      anchors.add((index: entry.index, page: page));
    }
    anchors.sort((a, b) => a.index.compareTo(b.index));
    final orderedToc = flattenToc(toc).toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    final labels = <int, String>{};
    for (final anchor in anchors) {
      for (final entry in orderedToc) {
        if (entry.index <= anchor.index) labels[anchor.page] = entry.text;
      }
    }
    return TalmudDafIndexMap._(
      List.unmodifiable(stems),
      [for (final a in anchors) a.index],
      [for (final a in anchors) a.page],
      null,
      Map.unmodifiable(labels),
    );
  }

  /// עמודי המסכת במסד, בסדר.
  final List<String> stems;
  final List<int> _anchorIndices;
  final List<int> _anchorPages;

  /// האם יש לפחות עוגן אחד, כלומר המיפוי שמיש.
  bool get isUsable => _anchorIndices.isNotEmpty;

  /// מספר העמודים שיש להם כותרת בתוכן העניינים.
  int get anchorCount => _anchorIndices.length;

  /// מספר העמוד (במסכת, מ-0) שבו נמצאת השורה [textIndex]; null בלי עוגנים.
  int? pageAt(int textIndex) {
    final ranges = _sourceRanges;
    if (ranges != null) {
      for (var page = 0; page < stems.length; page++) {
        if ((ranges[page] ?? <(int, int)>[]).any(
          (r) => r.$1 <= textIndex && textIndex <= r.$2,
        )) {
          return page;
        }
      }
      return null;
    }
    if (_anchorIndices.isEmpty) return null;
    var lo = 0, hi = _anchorIndices.length - 1, found = 0;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (_anchorIndices[mid] <= textIndex) {
        found = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return _anchorPages[found];
  }

  /// השורה שבה מתחיל העמוד [page]; null בלי עוגנים.
  TalmudDafTextTarget? textIndexOf(int page) {
    if (_sourceRanges != null) {
      final lines = sourceLinesOf(page)!;
      return lines.isEmpty ? null : (index: lines.first, exact: true);
    }
    if (_anchorIndices.isEmpty || page < 0 || page >= stems.length) return null;
    var best = -1;
    for (var k = 0; k < _anchorPages.length; k++) {
      final p = _anchorPages[k];
      if (p == page) return (index: _anchorIndices[k], exact: true);
      if (p < page && (best < 0 || p > _anchorPages[best])) best = k;
    }
    // לפני העוגן הראשון אין עמוד קודם — תחילת הספר.
    return (
      index: best < 0 ? _anchorIndices.first : _anchorIndices[best],
      exact: false,
    );
  }

  /// העוגן הראשון אחרי [index], או null אם זה סוף הספר.
  int? nextTextIndexAfter(int index) {
    for (final anchor in _anchorIndices) {
      if (anchor > index) return anchor;
    }
    return null;
  }
}

/// הפרק הבא אחרי [last] או הקודם ל-[first] (שורות העמוד הנוכחי) מתוך [chapterLines].
/// פרק שמתחיל באמצע העמוד כבר גלוי ולכן מדולג.
int? talmudChapterLine(
  List<int> chapterLines, {
  required int first,
  required int last,
  required bool forward,
}) {
  final lines = chapterLines.toList()..sort();
  return forward
      ? lines.where((i) => i > last).firstOrNull
      : lines.where((i) => i < first).lastOrNull;
}

/// [end] בלי החלקים שבראשו ששווים ל-[start] ("בראשית, א, ב" אחרי
/// "בראשית, א, א" הוא "ב"); החלק האחרון נשאר תמיד.
String _withoutSharedHead(String start, String end) {
  final a = start.split(', ');
  final b = end.split(', ');
  var shared = 0;
  while (shared < a.length && shared < b.length - 1 && a[shared] == b[shared]) {
    shared++;
  }
  return b.skip(shared).join(', ');
}
