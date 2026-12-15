import 'dart:convert';

/// The editorial crosswalk from exact catalog author names to biography IDs.
abstract final class AuthorBiographyLinks {
  static const fileName = 'author_biographies.json';
  static const assetKey = 'assets/bio/$fileName';
  static const downloadUrl =
      'https://raw.githubusercontent.com/Otzaria/otzaria-library/main/$fileName';

  /// Larger content is rejected rather than read into memory.
  static const maxBytes = 16 << 20;

  /// Marks a drive copy: biographies tag, bundled copy it beat, own sha256.
  /// May hold several records; only the one of the installed content counts.
  static const markerFileName = '$fileName.version';

  static String encodeMarker(
    String tag,
    String? bundledSha256,
    String contentSha256,
  ) => '$tag\n${bundledSha256 ?? ''}\n$contentSha256\n';

  /// The marker after installing new content: its record, then the record of
  /// the copy it replaces ([replaced]), so a crash keeps that copy's version.
  static String encodeMarkerReplacing(
    String tag,
    String? bundledSha256,
    String contentSha256,
    ({String tag, String? bundledSha256, String contentSha256})? replaced,
  ) =>
      encodeMarker(tag, bundledSha256, contentSha256) +
      (replaced == null
          ? ''
          : encodeMarker(
              replaced.tag,
              replaced.bundledSha256,
              replaced.contentSha256,
            ));

  /// The first record, or with [contentSha256] the record of that content.
  static ({String tag, String? bundledSha256, String contentSha256})?
  decodeMarker(String text, {String? contentSha256}) {
    final lines = text.split('\n');
    String line(int i) => i < lines.length ? lines[i].trim() : '';
    for (var i = 0; line(i).isNotEmpty; i += 3) {
      final tag = line(i);
      final content = line(i + 2);
      if (content.isEmpty) return null;
      if (contentSha256 != null && content != contentSha256) continue;
      final bundled = line(i + 1);
      return (
        tag: tag,
        bundledSha256: bundled.isEmpty ? null : bundled,
        contentSha256: content,
      );
    }
    return null;
  }

  static Map<String, String> decode(String text) {
    final json = jsonDecode(text);
    if (json is! Map<String, dynamic> ||
        json['version'] != 1 ||
        json['authors'] is! Map<String, dynamic>) {
      throw const FormatException('Unsupported author biography mapping');
    }
    final authors = json['authors'] as Map<String, dynamic>;
    return Map.unmodifiable(
      authors.map((name, id) {
        if (name.isEmpty ||
            name != name.trim() ||
            id is! String ||
            id.isEmpty ||
            id != id.trim()) {
          throw const FormatException('Invalid author biography mapping');
        }
        return MapEntry(name, id);
      }),
    );
  }
}
