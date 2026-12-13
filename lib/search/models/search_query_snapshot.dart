import 'package:otzaria/search/models/search_configuration.dart';

/// ספירת הערות בכל הספרים, משויכת לשאילתה שהופעלה בפועל.
typedef PersonalNotesSearchCount = ({SearchQuerySnapshot snapshot, int total});

/// הקלט שאושר להרצה, כולל האפשרויות שהיו באירוע. עריכת הדיאלוג או מפות
/// הטאב בזמן חיפוש אינה משנה אותו, וגם דפדוף אינו קורא אותן מחדש.
class SearchQuerySnapshot {
  SearchQuerySnapshot({
    required this.query,
    required SearchConfiguration configuration,
    this.negativeQuery = '',
    Map<String, String> customSpacing = const {},
    Map<int, List<String>> alternativeWords = const {},
    Map<String, Map<String, bool>> searchOptions = const {},
    Map<String, String> negativeCustomSpacing = const {},
    Map<int, List<String>> negativeAlternativeWords = const {},
    Map<String, Map<String, bool>> negativeSearchOptions = const {},
  }) : configuration = configuration.copyWith(
         currentFacets: List.unmodifiable(configuration.currentFacets),
         searchScopeFacets: List.unmodifiable(configuration.searchScopeFacets),
         pluginSearchSelections: Map.unmodifiable(
           configuration.pluginSearchSelections,
         ),
       ),
       customSpacing = Map.unmodifiable(customSpacing),
       alternativeWords = _alternatives(alternativeWords),
       searchOptions = _options(searchOptions),
       negativeCustomSpacing = Map.unmodifiable(negativeCustomSpacing),
       negativeAlternativeWords = _alternatives(negativeAlternativeWords),
       negativeSearchOptions = _options(negativeSearchOptions);

  final String query;
  final String negativeQuery;
  final SearchConfiguration configuration;
  final Map<String, String> customSpacing;
  final Map<int, List<String>> alternativeWords;
  final Map<String, Map<String, bool>> searchOptions;
  final Map<String, String> negativeCustomSpacing;
  final Map<int, List<String>> negativeAlternativeWords;
  final Map<String, Map<String, bool>> negativeSearchOptions;

  static Map<int, List<String>> _alternatives(Map<int, List<String>> values) =>
      Map.unmodifiable({
        for (final entry in values.entries)
          entry.key: List<String>.unmodifiable(entry.value),
      });

  static Map<String, Map<String, bool>> _options(
    Map<String, Map<String, bool>> values,
  ) => Map.unmodifiable({
    for (final entry in values.entries)
      entry.key: Map<String, bool>.unmodifiable(entry.value),
  });
}
