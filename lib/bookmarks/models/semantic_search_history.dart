import 'dart:convert';

import 'package:otzaria/semantic_search/models/semantic_result_item.dart';

/// השאילתה הסמנטית שהוגשה, בלי תוצאות או הפעלה אוטומטית בשחזור האחסון.
class SemanticSearchHistory {
  SemanticSearchHistory({
    required SemanticQueryOptions options,
    this.lockedBookFacet,
  }) : options = options.copyWith(facets: List.unmodifiable(options.facets));

  final SemanticQueryOptions options;
  final String? lockedBookFacet;

  String get historyKey {
    final facets = options.facets.isEmpty
        ? ['/']
        : (options.facets.toSet().toList()..sort());
    return 'semantic-search:${jsonEncode({
      ...options.copyWith(facets: facets).toJson(),
      'lockedBookFacet': lockedBookFacet,
    })}';
  }

  factory SemanticSearchHistory.fromJson(Map<String, dynamic> json) =>
      SemanticSearchHistory(
        options: SemanticQueryOptions.fromJson(json),
        lockedBookFacet: json['lockedBookFacet'] as String?,
      );

  Map<String, dynamic> toJson() => {
    ...options.toJson(),
    if (lockedBookFacet != null) 'lockedBookFacet': lockedBookFacet,
  };
}
