part of 'shamor_zachor_data_provider.dart';

/// בניית פרקי הספר (BookSection) מרשימת השורות השטוחה של תוכן העניינים במסד.
extension _TocSections on ShamorZachorDataProvider {
  List<BookSection> _buildSectionsFromToc(
    List<db_models.TocEntry> entries,
    int totalLines,
  ) {
    // DB entries are a flat list; the tree is rebuilt by parentId.
    final childMap = <int, List<db_models.TocEntry>>{};

    for (var e in entries) {
      if (e.parentId != null) {
        childMap.putIfAbsent(e.parentId!, () => []);
        childMap[e.parentId]!.add(e);
      }
    }

    final roots = entries.where((e) => e.parentId == null).toList()
      ..sort((a, b) => (a.lineIndex ?? 0).compareTo(b.lineIndex ?? 0));

    final List<BookSection> result = [];
    for (int i = 0; i < roots.length; i++) {
      final current = roots[i];
      final next = (i + 1 < roots.length) ? roots[i + 1] : null;
      // nextStart is next sibling's startPage or book's totalLines
      final nextStart = next?.lineIndex ?? totalLines;
      final currentEnd =
          (next != null && (next.lineIndex ?? 0) > (current.lineIndex ?? 0))
          ? (next.lineIndex! - 1)
          : nextStart;
      result.add(
        _convertToSection(
          current,
          childMap,
          currentEnd > 0 ? currentEnd : totalLines,
        ),
      );
    }
    return result;
  }

  BookSection _convertToSection(
    db_models.TocEntry entry,
    Map<int, List<db_models.TocEntry>> childMap,
    int parentEndPage,
  ) {
    final children = childMap[entry.id] ?? [];
    children.sort((a, b) => (a.lineIndex ?? 0).compareTo(b.lineIndex ?? 0));

    final List<BookSection> childSections = [];
    final entryStart = entry.lineIndex ?? 0;

    for (int i = 0; i < children.length; i++) {
      final current = children[i];
      final next = (i + 1 < children.length) ? children[i + 1] : null;

      final nextStart = next?.lineIndex ?? parentEndPage;
      final currentEnd =
          (next != null && (next.lineIndex ?? 0) > (current.lineIndex ?? 0))
          ? (next.lineIndex! - 1)
          : nextStart;

      childSections.add(_convertToSection(current, childMap, currentEnd));
    }

    return BookSection(
      id: entry.id.toString(),
      title: entry.text,
      level: entry.level,
      startPage: entryStart,
      endPage: parentEndPage > entryStart ? parentEndPage : entryStart,
      children: childSections,
    );
  }
}
