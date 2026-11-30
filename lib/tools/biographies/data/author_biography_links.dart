import 'dart:convert';

import 'package:otzaria/tools/biographies/models/catalog_author.dart';

class AuthorBiographyCatalog {
  const AuthorBiographyCatalog({
    this.biographyIds = const {},
    this.displayDetails = const {},
  });

  final Map<String, String> biographyIds;
  final Map<String, AuthorDisplayDetails> displayDetails;
}

/// The editorial crosswalk from exact catalog author names to biography IDs.
abstract final class AuthorBiographyLinks {
  static const fileName = 'author_biographies.json';
  static const assetKey = 'assets/bio/$fileName';
  static const downloadUrl =
      'https://raw.githubusercontent.com/Otzaria/otzaria-library/main/$fileName';

  static Map<String, String> decode(String text) =>
      decodeCatalog(text).biographyIds;

  /// Optional display records extend v1 without changing the existing ID map.
  /// An incomplete optional record leaves the original biography available.
  static AuthorBiographyCatalog decodeCatalog(String text) {
    final json = jsonDecode(text);
    if (json is! Map<String, dynamic> ||
        json['version'] != 1 ||
        json['authors'] is! Map<String, dynamic>) {
      throw const FormatException('Unsupported author biography mapping');
    }
    final authors = json['authors'] as Map<String, dynamic>;
    final ids = Map<String, String>.unmodifiable(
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
    final details = <String, AuthorDisplayDetails>{};
    final rawDetails = json['displayDetails'];
    if (rawDetails is Map<String, dynamic>) {
      for (final MapEntry(:key, :value) in rawDetails.entries) {
        if (key.isEmpty ||
            key != key.trim() ||
            value is! Map<String, dynamic>) {
          continue;
        }
        final fullName = value['fullName'];
        final sourceKey = value['sourceKey'];
        final years = value['years'];
        if (fullName is! String ||
            fullName.trim().isEmpty ||
            sourceKey is! String ||
            sourceKey.trim().isEmpty ||
            (years != null && years is! String)) {
          continue;
        }
        details[key] = AuthorDisplayDetails(
          fullName: fullName.trim(),
          sourceKey: sourceKey,
          years: years is String && years.trim().isNotEmpty
              ? years.trim()
              : null,
        );
      }
    }
    return AuthorBiographyCatalog(
      biographyIds: ids,
      displayDetails: Map.unmodifiable(details),
    );
  }
}
