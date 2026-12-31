import 'package:flutter/foundation.dart';
import 'package:otzaria/models/links.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

/// מה שלשונית המפרשים מציגה בצורת הדף: מפרשי העמוד, או מפרשי הקטע שנלחץ.
class DafCommentaryScope extends ChangeNotifier {
  DafCommentaryScope({
    required this.isOwnLine,
    required this.loadLinks,
    required this.selectLine,
    required this.onSourcesChanged,
  });

  /// האם המקור הוא שורה של הספר הפתוח, גם כשעמודה כבר לא גלוי.
  final bool Function(DafTextSource source) isOwnLine;
  final Future<List<Link>> Function(List<DafTextSource> sources) loadLinks;

  /// בוחר שורה בספר הפתוח, או מבטל את הבחירה.
  final ValueChanged<int?> selectLine;
  final ValueChanged<List<DafTextSource>> onSourcesChanged;

  bool _bySegment = false;

  /// הבחירה המפורשת של המשתמש; לחיצה על קטע לא דורסת אותה.
  bool? _chosen;
  List<int> _pageLines = const [];
  List<DafTextSource> _sources = const [];
  Future<List<Link>>? _foreignLinks;

  bool get bySegment => _bySegment;
  List<int> get pageLines => _pageLines;
  List<DafTextSource> get sources => _sources;

  List<int> get segmentLines => [
    for (final source in _sources)
      if (isOwnLine(source)) source.lineIndex!,
  ];

  List<DafTextSource> get foreignSources => [
    for (final source in _sources)
      if (!isOwnLine(source)) source,
  ];

  /// המפרשים של המקורות מספרים אחרים, בטעינה אחת לכל קבוצת מקורות.
  /// טעינה שנכשלה חוזרת בהצגה הבאה.
  Future<List<Link>> get foreignLinks {
    if (_foreignLinks case final links?) return links;
    final links = _foreignLinks = loadLinks(foreignSources);
    links.then<void>(
      (_) {},
      onError: (_) {
        if (identical(_foreignLinks, links)) _foreignLinks = null;
      },
    );
    return links;
  }

  void _reload() {
    _foreignLinks = null;
    notifyListeners();
  }

  void showPageLines(List<int> lines) {
    _pageLines = lines;
    notifyListeners();
  }

  void setSources(List<DafTextSource> sources) {
    _sources = sources;
    onSourcesChanged(sources);
    if (sources.isEmpty) selectLine(null);
    _reload();
  }

  /// הקורא עבר לכרך אחר: העמוד והקטע הקודמים אינם שייכים לו.
  void clear() {
    _pageLines = const [];
    _sources = const [];
    onSourcesChanged(_sources);
    _reload();
  }

  void show({required bool bySegment}) {
    _bySegment = bySegment;
    selectLine(bySegment ? segmentLines.firstOrNull : null);
    _reload();
  }

  void choose({required bool bySegment}) {
    _chosen = bySegment;
    show(bySegment: bySegment);
  }

  /// מציג את הקטע שנלחץ, אלא אם המשתמש בחר להישאר במפרשי העמוד.
  void showTapped(List<DafTextSource> sources) {
    setSources(sources);
    if (_chosen == false) {
      selectLine(segmentLines.firstOrNull);
    } else {
      show(bySegment: true);
    }
  }
}
