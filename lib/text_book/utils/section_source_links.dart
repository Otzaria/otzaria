import 'dart:convert';

import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_book/utils/inline_section_markers.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show stripHtmlIfNeeded;

final _heading = RegExp(
  r'^(\s*<h([2-6])\b[^>]*>)([\s\S]*)(</h\2>\s*)$',
  caseSensitive: false,
);
final _nestedHeading = RegExp(r'<h[1-6]\b', caseSensitive: false);
final _existingLink = RegExp(r'<a\b', caseSensitive: false);

/// SOURCE לבדו עשוי להיות גם מובאה. רק provenance 2 נכתב עבור
/// base_text_titles מוצהר; 0/1 או ערך לא מוכר אינם ראיה לקישור על תווית סעיף.
Link? _declaredSectionSource(Link? link) =>
    link != null &&
        LinkTypes.isVirtualSource(link.connectionType) &&
        link.baseProvenance == 2
    ? link
    : null;

/// בוחר בסיס מוצהר יחיד מתוך הקישורים של השורה.
Link? declaredSectionSourceForLine(List<Link>? links) {
  if (links == null) return null;
  Link? result;
  for (final link in links) {
    if (_declaredSectionSource(link) == null) continue;
    if (link.path2.isEmpty ||
        link.index2 <= 0 ||
        (link.index2End ?? link.index2) < link.index2) {
      return null;
    }
    if (result != null &&
        result.contentIdentityKey != link.contentIdentityKey) {
      return null;
    }
    result ??= link;
  }
  return result;
}

/// פסקת הסעיף היא השורה המסומנת, או הראשונה אחרי כותרת עצמאית.
/// לא חוצים כותרת נוספת: היא כבר שייכת לסעיף אחר או לחלוקה פנימית.
int? sectionSourceLine(
  List<String> lines,
  int lineIndex, {
  String? marker,
  bool Function(int)? isLineLoaded,
}) {
  if (lineIndex < 0 || lineIndex >= lines.length) return null;
  if (marker != null && marker.isNotEmpty) return lineIndex;
  if (_heading.firstMatch(lines[lineIndex]) == null) return null;
  for (var line = lineIndex + 1; line < lines.length; line++) {
    if (isLineLoaded?.call(line) == false) return null;
    final text = lines[line];
    if (_nestedHeading.hasMatch(text)) return null;
    if (stripHtmlIfNeeded(text).trim().isNotEmpty) return line;
  }
  return null;
}

/// השורה האחרונה של הסעיף שמתחיל ב-[first]: עד הכותרת הבאה או סוף הספר.
/// טווח שטרם נטען אינו מאפשר לדעת היכן הסעיף נגמר.
int? _sectionEndLine(
  List<String> lines,
  int first,
  bool Function(int)? isLineLoaded,
) {
  var last = first;
  for (var line = first + 1; line < lines.length; line++) {
    if (isLineLoaded?.call(line) == false) return null;
    if (_nestedHeading.hasMatch(lines[line])) break;
    last = line;
  }
  return last;
}

/// כותרת מעל כמה פסקאות (למשל דף גמרא מעל דיבורי רש"י) מקשרת לכל הטווח
/// שהפסקאות מצביעות אליו באותו ספר בסיס, ולא רק ליעד של הפסקה הראשונה.
Link? _sectionSourceRange(
  int first,
  int last,
  Link? Function(int lineIndex) sourceAt,
) {
  final source = _declaredSectionSource(sourceAt(first));
  if (source == null) return null;
  var start = source.index2;
  var end = source.index2End ?? source.index2;
  for (var line = first + 1; line <= last; line++) {
    final link = _declaredSectionSource(sourceAt(line));
    if (link == null || link.targetIdentityKey != source.targetIdentityKey) {
      continue;
    }
    if (link.index2 < start) start = link.index2;
    final linkEnd = link.index2End ?? link.index2;
    if (linkEnd > end) end = linkEnd;
  }
  return start == source.index2 && end == (source.index2End ?? source.index2)
      ? source
      : source.withTargetRange(start, end);
}

/// מוסיף קישור רק לתווית החלוקה, אחרי הזרקת העוגנים שמודדים את המקור.
String decorateSectionSource({
  required String html,
  required List<String> lines,
  required int lineIndex,
  required Link? Function(int lineIndex) sourceAt,
  required String sourceBookKey,
  String? marker,
  bool Function(int)? isLineLoaded,
}) {
  final sourceLine = sectionSourceLine(
    lines,
    lineIndex,
    marker: marker,
    isLineLoaded: isLineLoaded,
  );
  final sourceEnd = sourceLine == null || marker?.isNotEmpty == true
      ? sourceLine
      : _sectionEndLine(lines, sourceLine, isLineLoaded);
  final source = sourceLine == null || sourceEnd == null
      ? null
      : _sectionSourceRange(sourceLine, sourceEnd, sourceAt);
  final url = source == null
      ? null
      : Uri(
          scheme: 'otzaria',
          host: 'anchor',
          queryParameters: {
            'sourceBook': sourceBookKey,
            'sourceLine': '$sourceLine',
            if (sourceEnd != sourceLine) 'sourceEnd': '$sourceEnd',
            'sourceTarget': source.contentIdentityKey,
          },
        ).toString();
  if (marker != null && marker.isNotEmpty) {
    return prependSectionMarker(html, marker, sourceUrl: url);
  }
  if (url == null) return html;
  final heading = _heading.firstMatch(html);
  if (heading == null ||
      _nestedHeading.hasMatch(heading.group(3)!) ||
      _existingLink.hasMatch(heading.group(3)!)) {
    return html;
  }
  return '${heading.group(1)}<a class="section-source" '
      'href="${const HtmlEscape().convert(url)}">${heading.group(3)}</a>'
      '${heading.group(4)}';
}

/// פותר שוב מול קישורי הספר הנוכחי, בלי לנתב קישור ישן ליעד שהוחלף.
Link? sectionSourceLinkFromUrl(
  String url,
  Link? Function(int lineIndex) sourceAt, {
  required String sourceBookKey,
}) {
  final uri = Uri.tryParse(url);
  if (uri == null ||
      uri.scheme != 'otzaria' ||
      uri.host != 'anchor' ||
      uri.queryParameters['sourceBook'] != sourceBookKey) {
    return null;
  }
  final line = int.tryParse(uri.queryParameters['sourceLine'] ?? '');
  if (line == null || line < 0) return null;
  final endText = uri.queryParameters['sourceEnd'];
  final end = endText == null ? line : int.tryParse(endText);
  if (end == null || end < line) return null;
  final link = _sectionSourceRange(line, end, sourceAt);
  return link?.contentIdentityKey == uri.queryParameters['sourceTarget']
      ? link
      : null;
}
