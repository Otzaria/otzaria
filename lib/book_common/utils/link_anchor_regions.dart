import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/book_common/utils/link_anchor_markers.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';

typedef LinkAnchorSelection = ({int line, String text, int column});
typedef SectionLinkPriorities = ({Set<Link> sections, Set<Link> preferred});

/// בחירת טקסט עם עמודה ידועה בשורת מקור אחת.
LinkAnchorSelection? linkAnchorSelection(int? line, String? text, int? column) {
  if (line == null || text == null || column == null || text.contains('\n')) {
    return null;
  }
  final afterLeading = text.trimLeft();
  final trimmed = afterLeading.trimRight();
  return trimmed.isEmpty
      ? null
      : (
          line: line,
          text: trimmed,
          column: column + text.length - afterLeading.length,
        );
}

final _sectionMarker = RegExp(
  r'(<b data-otzaria-tur-seif="true">)(\[[^\]]+\])(</b>)',
);
const _sectionMarkerAttribute = 'data-otzaria-tur-seif="true"';
final _whitespace = RegExp(r'\s+');

/// האם השורה נושאת תג סעיף של גנרטור הספרייה.
bool hasSectionMarkerAt(List<String> content, int? line) =>
    line != null &&
    line >= 0 &&
    line < content.length &&
    content[line].contains(_sectionMarkerAttribute);

/// קדימות לסעיפים שסומנו בגנרטור הספרייה, ובפרט לסעיפים שבבחירה.
SectionLinkPriorities sectionLinkPriorities(
  List<Link> links,
  TextBookLoaded state, {
  LinkAnchorSelection? selection,
}) {
  final linksByLine = <int, List<Link>>{};
  for (final link in links) {
    final line = link.index1 - 1;
    if (line < 0 ||
        line >= state.content.length ||
        link.anchorOffsetsAreRaw ||
        (link.anchorEnd == null && link.anchorSpans.isEmpty) ||
        LinkTypes.normalize(link.connectionType) != LinkTypes.linker) {
      continue;
    }
    linksByLine.putIfAbsent(line, () => []).add(link);
  }

  final sections = <Link>{};
  final preferred = <Link>{};
  for (final MapEntry(key: line, value: lineLinks) in linksByLine.entries) {
    if (!hasSectionMarkerAt(state.content, line)) continue;
    final rawLine = state.content[line];
    final markers = _sectionMarkers(rawLine);
    final notes = state.bookNotes.notesAt(line);
    final anchored = <(Link, List<LinkAnchorSpan>)>[
      for (final link in lineLinks)
        (link, projectAnchorSpans(linkAnchorSpans(link), notes)),
    ];
    late final rendered = selection?.line == line
        ? renderSelectionLineWithMarkers(
            rawText: rawLine,
            settings: RenderSettings.fromProfile(state.bodyDisplayProfile),
            structuralMarkerPattern: _sectionMarker,
          )
        : null;
    late final selected =
        // אותו דפוס קושר בין סדר הסמנים בשורת המסד לבין סדרם בתצוגה.
        rendered != null && rendered.structural.length == markers.length
        ? const ReaderSelectionService().locateRenderedRange(
            renderedText: rendered.text,
            selectedText: selection!.text.replaceAll(_whitespace, ' ').trim(),
            startHint: selection.column,
          )
        : null;
    for (var index = 0; index < markers.length; index++) {
      final marker = markers[index];
      late final isSelected =
          selected != null &&
          rendered!.structural[index].$1 < selected.end &&
          (index + 1 == markers.length ||
              selected.start < rendered.structural[index + 1].$1);
      for (final (link, spans) in anchored) {
        if (spans.any(
          (span) =>
              span.start >= marker.start &&
              span.end != null &&
              span.end! > span.start &&
              span.end! <= marker.end,
        )) {
          sections.add(link);
          if (isSelected) preferred.add(link);
        }
      }
    }
  }
  return (
    sections: sections.isEmpty ? const {} : sections,
    preferred: preferred.isEmpty ? const {} : preferred,
  );
}

List<({int start, int end})> _sectionMarkers(String rawLine) {
  final markers = <({int start, int end})>[];
  var rawEnd = 0;
  var visible = 0;
  for (final match in _sectionMarker.allMatches(rawLine)) {
    final gap = rawLine.substring(rawEnd, match.start);
    final markup = match.group(0)!;
    final markerLength = visibleCharCount(markup);
    visible += visibleCharCount(gap);
    markers.add((start: visible, end: visible + markerLength));
    visible += markerLength;
    rawEnd = match.end;
  }
  return markers;
}

/// קובע אחרי איזה סעיף לדחות הפניה כללית שמכסה אותו באותו ספר ובאותו קטע.
Map<Link, Link> lastSectionsByCoveringRange(
  List<Link> links,
  Set<Link> sections,
) {
  if (sections.isEmpty) return const {};
  final byTarget = <String, List<Link>>{};
  for (final link in links) {
    if (sections.contains(link)) {
      byTarget.putIfAbsent(link.targetIdentityKey, () => []).add(link);
    }
  }
  final lastSections = <Link, Link>{};
  for (final general in links) {
    final end = general.index2End;
    if (end == null ||
        LinkTypes.normalize(general.connectionType) != LinkTypes.related) {
      continue;
    }
    final sameTarget = byTarget[general.targetIdentityKey];
    if (sameTarget == null || linkAnchorSpans(general).isNotEmpty) continue;
    for (final section in sameTarget.reversed) {
      if (section.index2 >= general.index2 &&
          section.index2 <= end &&
          general.overlapsSourceLines(section.index1, section.index1)) {
        lastSections[general] = section;
        break;
      }
    }
  }
  return lastSections;
}

/// מסדר קישורי פסקה בתפריט אחרי המיון הרגיל לפי דורות ויעד.
List<Link> prioritizeParagraphSectionLinks(
  List<Link> sorted,
  TextBookLoaded state,
  LinkAnchorSelection? selection,
) {
  final priorities = sectionLinkPriorities(sorted, state, selection: selection);
  return withPreferredFirst(
    withSectionLinksFirst(sorted, priorities.sections),
    priorities.preferred,
  );
}

/// דוחה הפניה כללית עד אחרי קישור הסעיף האחרון שהיא מכסה.
List<Link> withSectionLinksFirst(List<Link> sorted, Set<Link> sections) {
  final lastSections = lastSectionsByCoveringRange(sorted, sections);
  if (lastSections.isEmpty) return sorted;
  final visited = <Link>{};
  final delayed = <Link>{};
  final afterSection = <Link, List<Link>>{};
  for (final link in sorted) {
    final section = lastSections[link];
    if (section != null && !visited.contains(section)) {
      delayed.add(link);
      afterSection.putIfAbsent(section, () => []).add(link);
    }
    visited.add(link);
  }
  return [
    for (final link in sorted)
      if (!delayed.contains(link)) ...[link, ...?afterSection[link]],
  ];
}

/// [sorted] כשהקישורים שב-[preferred] קודמים, כל קבוצה בסדרה המקורי.
List<Link> withPreferredFirst(List<Link> sorted, Set<Link> preferred) {
  if (preferred.isEmpty) return sorted;
  return [
    ...sorted.where(preferred.contains),
    ...sorted.where((link) => !preferred.contains(link)),
  ];
}
