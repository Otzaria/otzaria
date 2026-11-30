import 'package:otzaria/models/books.dart';
import 'package:otzaria/tzurat_hadaf/models/talmud_daf_ref.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';

/// המסכת במסד צורת הדף שמתאימה ל-[book], או null.
///
/// רק מסכת בבלי (טקסט או ה-PDF הנלווה) שכותרתה היא שם מסכת ב-[tracts].
String? talmudDafTractFor(Book book, Iterable<String> tracts) {
  if (!isTalmudBavliBook(book)) return null;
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
  TalmudDafIndexMap._(this.stems, this._anchorIndices, this._anchorPages);

  /// [stems] - עמודי המסכת במסד, בסדר. [toc] - שורשי תוכן העניינים של הספר.
  factory TalmudDafIndexMap.fromToc(List<String> stems, List<TocEntry> toc) {
    final pageByKey = <int, int>{};
    final positions = <TalmudDafPosition?>[];
    for (var i = 0; i < stems.length; i++) {
      final pos = TalmudDafPosition.fromStem(stems[i]);
      positions.add(pos);
      if (pos != null) pageByKey.putIfAbsent(pos.order, () => i);
    }
    final anchors = <({int index, int page})>[];
    final seenPages = <int>{};
    for (final entry in flattenToc(toc)) {
      final pos = TalmudDafPosition.fromTocLabel(entry.text);
      if (pos == null) continue;
      final page = pageByKey[pos.order] ?? _pageBefore(positions, pos);
      if (page == null || !seenPages.add(page)) continue;
      anchors.add((index: entry.index, page: page));
    }
    anchors.sort((a, b) => a.index.compareTo(b.index));
    return TalmudDafIndexMap._(
      List.unmodifiable(stems),
      [for (final a in anchors) a.index],
      [for (final a in anchors) a.page],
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

  static int? _pageBefore(
    List<TalmudDafPosition?> positions,
    TalmudDafPosition pos,
  ) {
    int? best;
    for (var i = 0; i < positions.length; i++) {
      final p = positions[i];
      if (p != null && p.order <= pos.order) best = i;
    }
    return best;
  }
}
